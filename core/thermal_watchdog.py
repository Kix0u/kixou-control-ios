"""
Kixou Control Center - Thermal Protection & Runaway Process Watchdog Engine
Autonomous 24/7 guardian monitoring silicon temperatures, enforcing emergency clamps,
and quarantining/killing rogue background processes.
"""

import os
import sys
import json
import time
import logging
import threading
import subprocess
from pathlib import Path
from typing import Dict, Any, List, Optional
import psutil

from core.telemetry_engine import telemetry_engine
from core.cpu_optimizer import cpu_optimizer, PROFILE_STOCK, PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO
from core.power_profiles import apply_profile_now

logger = logging.getLogger("Kixou.ThermalWatchdog")

BASE_DIR = Path(__file__).resolve().parent.parent
EVENTS_FILE = BASE_DIR / "watchdog_events.json"
CONFIG_FILE = BASE_DIR / "watchdog_config.json"

DEFAULT_WHITELIST = [
    "system",
    "idle",
    "registry",
    "smss.exe",
    "csrss.exe",
    "wininit.exe",
    "services.exe",
    "lsass.exe",
    "svchost.exe",
    "dwm.exe",
    "python.exe",
    "kixou.exe",
    "explorer.exe",
    "taskmgr.exe",
]


class ThermalWatchdog:
    """Monitors hardware thermals and CPU-hogging processes with multi-tiered protective actions."""

    def __init__(self):
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self._lock = threading.Lock()

        # Configurable thresholds
        self.config: Dict[str, Any] = {
            "enabled": True,
            "warn_cpu_c": 70.0,
            "warn_gpu_c": 72.0,
            "crit_cpu_c": 80.0,
            "crit_gpu_c": 82.0,
            "shutdown_cpu_c": 90.0,
            "shutdown_gpu_c": 88.0,
            "shutdown_grace_sec": 60,
            "restore_profile": True,
            "restore_delay_sec": 180.0,
            "restore_cpu_c": 65.0,
            "restore_gpu_c": 67.0,
            "auto_kill_runaway": False,
            "runaway_threshold_pct": 80.0,
            "runaway_duration_sec": 30.0,
            "whitelist": DEFAULT_WHITELIST.copy(),
        }
        self._load_config()

        # State tracking
        self._crit_start_time: Optional[float] = None
        self._shutdown_issued = False
        self._thermal_clamped = False
        self._thermal_previous_profile: Optional[str] = None
        self._restore_since: Optional[float] = None
        self._runaway_tracking: Dict[int, float] = {}  # pid -> first detected high CPU time
        self._active_alert: Optional[Dict[str, Any]] = None
        self.events: List[Dict[str, Any]] = self._load_events()

    def _load_config(self) -> None:
        if CONFIG_FILE.exists():
            try:
                with open(CONFIG_FILE, "r", encoding="utf-8") as f:
                    saved = json.load(f)
                    self.config.update(saved)
            except Exception as e:
                logger.error(f"Error loading watchdog config: {e}")

    def save_config(self, new_cfg: Dict[str, Any]) -> None:
        with self._lock:
            self.config.update(new_cfg)
            try:
                with open(CONFIG_FILE, "w", encoding="utf-8") as f:
                    json.dump(self.config, f, indent=2)
            except Exception as e:
                logger.error(f"Failed to save watchdog config: {e}")

    def _load_events(self) -> List[Dict[str, Any]]:
        if EVENTS_FILE.exists():
            try:
                with open(EVENTS_FILE, "r", encoding="utf-8") as f:
                    return json.load(f)
            except Exception:
                pass
        return []

    def _log_event(self, event_type: str, severity: str, message: str) -> None:
        event = {
            "timestamp": time.time(),
            "formatted_time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "type": event_type,
            "severity": severity,
            "message": message,
        }
        with self._lock:
            self.events.insert(0, event)
            self.events = self.events[:100]  # keep last 100
            try:
                with open(EVENTS_FILE, "w", encoding="utf-8") as f:
                    json.dump(self.events, f, indent=2)
            except Exception:
                pass
        logger.warning(f"Watchdog [{severity}] {message}")

    def clear_events(self) -> None:
        with self._lock:
            self.events.clear()
            if EVENTS_FILE.exists():
                try:
                    EVENTS_FILE.unlink()
                except Exception:
                    pass

    @property
    def is_clamped(self) -> bool:
        """True while the watchdog owns the ULTRA_ECO thermal clamp.

        Public on purpose: the target-power regulator must stand aside while
        this is true, instead of reading ``_thermal_clamped`` from outside.
        """
        return bool(self._thermal_clamped)

    def get_status(self) -> Dict[str, Any]:
        with self._lock:
            return {
                "config": self.config.copy(),
                "active_alert": self._active_alert,
                "thermal_clamped": self._thermal_clamped,
                "previous_profile": self._thermal_previous_profile,
                "event_count": len(self.events),
                "recent_events": self.events[:20],
            }

    # -------------------------------------------------------------------------
    # Background Guardian Loop
    # -------------------------------------------------------------------------
    def _watchdog_loop(self) -> None:
        logger.info("[+] Thermal Watchdog engine started.")
        tick = 0
        while self._running:
            if self.config.get("enabled", True):
                try:
                    self._check_thermals()
                    # Scanning every process is the expensive part; run it every
                    # third tick (~6 s) while temperatures stay at 2 s.
                    tick += 1
                    if tick % 3 == 0:
                        self._check_runaway_processes()
                except Exception as e:
                    logger.debug(f"Watchdog tick exception: {e}")
            time.sleep(2.0)

    def _clear_thermal_clamp(self) -> None:
        self._thermal_clamped = False
        self._thermal_previous_profile = None
        self._restore_since = None

    def cancel_emergency_shutdown(self) -> bool:
        """Aborts a pending thermal shutdown (``shutdown /a``)."""
        try:
            subprocess.run(["shutdown", "/a"], capture_output=True, check=False)
        except Exception:
            pass
        self._shutdown_issued = False
        self._crit_start_time = None
        self._log_event("EMERGENCY_CANCELLED", "INFO", "Emergency shutdown cancelled by the user.")
        return True

    def _check_thermals(self) -> None:
        tel = telemetry_engine.get_latest_telemetry()
        c = tel.get("cpu", {})
        g = tel.get("gpu", {})
        s = tel.get("storage", {})

        cpu_temp = max(
            float(c.get("ccd0_temp_c") or 0.0),
            float(c.get("ccd1_temp_c") or 0.0),
            float(c.get("package_temp_c") or 0.0),
        )
        gpu_temp = float(g.get("hotspot_temp_c") or g.get("core_temp_c") or 0.0)
        nvme_temp = float(s.get("nvme_temp_c") or 0.0)

        # 1. Emergency Protective Shutdown Level (>90C CPU or >88C GPU for 15s)
        shut_cpu = self.config["shutdown_cpu_c"]
        shut_gpu = self.config["shutdown_gpu_c"]
        if (cpu_temp >= shut_cpu or gpu_temp >= shut_gpu) and cpu_temp > 0:
            if not self._crit_start_time:
                self._crit_start_time = time.time()
            elif time.time() - self._crit_start_time >= 15.0:
                if not self._shutdown_issued:
                    grace = max(5, min(300, int(self.config.get("shutdown_grace_sec", 60) or 60)))
                    self._log_event(
                        "EMERGENCY_SHUTDOWN",
                        "DANGER",
                        f"Sustained critical thermals (CPU: {cpu_temp}°C, GPU: {gpu_temp}°C)! "
                        f"Shutdown in {grace}s; cancel with the watchdog button.",
                    )
                    subprocess.run(["shutdown", "/s", "/f", "/t", str(grace)], check=False)
                    self._shutdown_issued = True
                return
        else:
            self._crit_start_time = None
            self._shutdown_issued = False

        # 2. Critical Throttle Level (>80C CPU or >82C GPU) -> Ultra-Eco + P8 Lock
        crit_cpu = self.config["crit_cpu_c"]
        crit_gpu = self.config["crit_gpu_c"]
        if (cpu_temp >= crit_cpu or gpu_temp >= crit_gpu) and cpu_temp > 0:
            if cpu_optimizer.current_profile not in (PROFILE_ULTRA_ECO, PROFILE_SUPREME_ECO):
                self._thermal_previous_profile = cpu_optimizer.current_profile
                self._thermal_clamped = True
                self._restore_since = None
                # A saved 100 % CPU limit must not undo the thermal clamp.
                apply_profile_now(PROFILE_ULTRA_ECO, respect_saved_limits=False)
                self._log_event(
                    "THERMAL_THROTTLE",
                    "WARNING",
                    f"Thermals exceeded critical threshold (CPU: {cpu_temp}°C, GPU: {gpu_temp}°C). Forced ULTRA-ECO & GPU P8 lockdown.",
                )
            self._active_alert = {
                "level": "CRITICAL",
                "message": f"High thermals: CPU {cpu_temp}°C, GPU {gpu_temp}°C. Hardware clamped to Ultra-Eco.",
            }
            return

        # 3. Below the critical threshold: give the machine its profile back
        # once it has stayed cool long enough (no endless eco lock).
        if self._thermal_clamped:
            if cpu_optimizer.current_profile != PROFILE_ULTRA_ECO:
                # The user or another engine changed the profile; stop owning it.
                self._clear_thermal_clamp()
            else:
                try:
                    from core.night_scheduler import night_scheduler

                    night_active = night_scheduler.is_night_mode_active
                except Exception:
                    night_active = False
                if bool(self.config.get("restore_profile", True)) and not night_active:
                    restore_cpu = float(self.config.get("restore_cpu_c", 65.0))
                    restore_gpu = float(self.config.get("restore_gpu_c", 67.0))
                    if cpu_temp <= restore_cpu and gpu_temp <= restore_gpu:
                        if self._restore_since is None:
                            self._restore_since = time.time()
                        if time.time() - self._restore_since >= float(self.config.get("restore_delay_sec", 180.0)):
                            previous = self._thermal_previous_profile or PROFILE_STOCK
                            apply_profile_now(previous)
                            self._log_event(
                                "THERMAL_RESTORE",
                                "INFO",
                                f"Thermals back to normal (CPU: {cpu_temp}°C, GPU: {gpu_temp}°C). Restored {previous}.",
                            )
                            self._clear_thermal_clamp()
                    else:
                        self._restore_since = None

        # 4. Warning Level (>70C CPU or >72C GPU)
        warn_cpu = self.config["warn_cpu_c"]
        warn_gpu = self.config["warn_gpu_c"]
        if (cpu_temp >= warn_cpu or gpu_temp >= warn_gpu) and cpu_temp > 0:
            self._active_alert = {
                "level": "WARNING",
                "message": f"Elevated temperature: CPU {cpu_temp}°C, GPU {gpu_temp}°C.",
            }
        else:
            self._active_alert = None

    def _check_runaway_processes(self) -> None:
        """Demotes or terminates CPU runaway background processes in Eco / Night modes."""
        cur_prof = cpu_optimizer.current_profile
        if cur_prof not in (PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO, "LIGHT_ECO"):
            self._runaway_tracking.clear()
            return

        threshold = self.config.get("runaway_threshold_pct", 80.0)
        max_duration = self.config.get("runaway_duration_sec", 30.0)
        auto_kill = self.config.get("auto_kill_runaway", False)
        whitelist = [w.lower() for w in self.config.get("whitelist", DEFAULT_WHITELIST)]

        now = time.time()
        active_pids = set()

        for proc in psutil.process_iter(["pid", "name", "cpu_percent"]):
            try:
                pid = proc.info["pid"]
                name = (proc.info["name"] or "").lower()
                cpu_p = proc.info.get("cpu_percent") or 0.0

                if pid <= 4 or pid == os.getpid() or name in whitelist:
                    continue

                if cpu_p >= threshold:
                    active_pids.add(pid)
                    first_seen = self._runaway_tracking.get(pid, now)
                    self._runaway_tracking[pid] = first_seen

                    if now - first_seen >= max_duration:
                        # Process has been hogging CPU continuously
                        p = psutil.Process(pid)
                        if auto_kill:
                            p.terminate()
                            self._log_event(
                                "PROCESS_KILLED",
                                "WARNING",
                                f"Terminated runaway process '{name}' (PID {pid}, CPU {cpu_p}%)",
                            )
                        else:
                            p.nice(psutil.IDLE_PRIORITY_CLASS)
                            p.cpu_affinity([0])  # Pin to single thread
                            self._log_event(
                                "PROCESS_THROTTLED",
                                "INFO",
                                f"Throttled runaway process '{name}' (PID {pid}, CPU {cpu_p}%) to IDLE priority on Core 0",
                            )
                        del self._runaway_tracking[pid]
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
            except Exception:
                continue

        # Clean untracked pids
        for pid in list(self._runaway_tracking.keys()):
            if pid not in active_pids:
                del self._runaway_tracking[pid]

    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._watchdog_loop, name="KixouWatchdog", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)


# Singleton instance
thermal_watchdog = ThermalWatchdog()
