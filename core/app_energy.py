"""
Kixou Control Center - Energy per application.

The Apps tab already shows CPU, RAM, GPU and VRAM per process. This module
turns those shares into watt-hours: every cycle it splits the measured (or
estimated) CPU package power and GPU board power across the running processes,
then accumulates the result per application name.

The result answers the only question that matters on a low-power PC: which
application costs me the most energy today?
"""

from __future__ import annotations

import logging
import threading
import time
from datetime import date
from pathlib import Path
from typing import Any, Dict, List, Optional

import psutil

from core.state_store import atomic_read_json, atomic_write_json
from core.telemetry_engine import telemetry_engine

logger = logging.getLogger("Kixou.AppEnergy")

BASE_DIR = Path(__file__).resolve().parent.parent
STATE_FILE = BASE_DIR / "app_energy.json"

SAMPLE_SECONDS = 10.0
IDLE_SECONDS = 60.0
FLUSH_SECONDS = 60.0
# Keep the table readable and the file small.
MAX_APPS = 60


class AppEnergyTracker:
    """Accumulates watt-hours per application name for the current day."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._wh: Dict[str, float] = {}
        self._cpu_w: Dict[str, float] = {}
        # pid -> last CPU time, used to derive the share of each process.
        self._gpu_w: Dict[str, float] = {}
        self._day = date.today().isoformat()
        # pid -> (cpu seconds, wall clock) for the previous cycle. psutil's
        # ``cpu_percent(interval=None)`` needs a persistent Process object: with
        # fresh objects it always returns 0.0, which is why the first version of
        # this sampler allocated nothing.
        self._proc_cpu: Dict[int, Any] = {}
        self._last_wall = 0.0
        self._samples = 0
        self._started_at = 0.0
        self._last_sample_at = 0.0
        self._last_flush = 0.0
        self._thread: Optional[threading.Thread] = None
        self._running = False
        self._load()

    # ------------------------------------------------------------------ state
    def _load(self) -> None:
        data = atomic_read_json(STATE_FILE, {})
        if not isinstance(data, dict):
            return
        if data.get("date") != self._day:
            return  # new day: start from zero
        apps = data.get("apps")
        if isinstance(apps, dict):
            for name, value in apps.items():
                try:
                    self._wh[str(name)[:80]] = max(0.0, float(value))
                except (TypeError, ValueError):
                    continue

    def _flush(self) -> None:
        with self._lock:
            payload = {"date": self._day, "updated_at": time.time(), "apps": dict(self._wh)}
        try:
            atomic_write_json(STATE_FILE, payload)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug("Could not persist app energy: %s", exc)

    def _roll_day(self) -> None:
        today = date.today().isoformat()
        if today == self._day:
            return
        with self._lock:
            self._day = today
            self._wh.clear()
            self._cpu_w.clear()
            self._gpu_w.clear()
            self._proc_cpu.clear()
            self._samples = 0
            self._started_at = 0.0
        self._flush()

    def _cpu_shares(self, window: float) -> Dict[str, float]:
        """CPU time consumed during the window, per application name.

        ``psutil.Process.cpu_percent()`` is deliberately not used: it needs a
        long-lived Process object per pid and silently returns 0.0 otherwise.
        Reading ``cpu_times()`` and dividing by our own elapsed time is exactly
        the same formula, one syscall per process instead of two.
        """
        weights: Dict[str, float] = {}
        seen = set()
        for proc in psutil.process_iter(["pid", "name"]):
            try:
                info = proc.info
                pid = int(info.get("pid") or 0)
                name = str(info.get("name") or "").lower()
                if pid <= 0 or not name or name in ("system idle process", "idle"):
                    continue
                times = proc.cpu_times()
                total = float(times.user) + float(times.system)
            except (psutil.NoSuchProcess, psutil.AccessDenied, psutil.ZombieProcess):
                continue
            except Exception:
                continue
            seen.add(pid)
            previous = self._proc_cpu.get(pid)
            self._proc_cpu[pid] = (total, time.time())
            if previous is None or window <= 0.0:
                continue
            delta = total - float(previous[0])
            if delta > 0.0:
                weights[name] = weights.get(name, 0.0) + delta / window * 100.0
        for pid in [key for key in self._proc_cpu if key not in seen]:
            self._proc_cpu.pop(pid, None)
        return weights

    # ----------------------------------------------------------------- sample
    @staticmethod
    def _shares(weights: Dict[str, float]) -> Dict[str, float]:
        total = sum(weights.values())
        if total <= 0:
            return {}
        return {name: value / total for name, value in weights.items()}

    def sample_once(self) -> None:
        """Splits the current CPU/GPU power across the running processes."""
        self._roll_day()
        now = time.time()
        with self._lock:
            last_at = self._last_sample_at
            last_wall = self._last_wall
        dt = min(90.0, max(0.0, now - last_at)) if last_at else 0.0
        window = min(90.0, max(0.0, now - last_wall)) if last_wall else 0.0
        self._last_sample_at = now
        self._last_wall = now

        snapshot = telemetry_engine.get_latest_telemetry() or {}
        power = snapshot.get("power") or {}
        try:
            cpu_total_w = max(0.0, float(power.get("cpu_package_watts") or 0.0))
            gpu_total_w = max(0.0, float(power.get("gpu_board_watts") or 0.0))
        except (TypeError, ValueError):
            cpu_total_w, gpu_total_w = 0.0, 0.0

        # PDH gives every process in one query (~60 ms). The per-process
        # ``cpu_times`` sweep stays as the fallback for systems without PDH.
        try:
            from core.gpu_processes import sample_process_cpu

            cpu_weights = sample_process_cpu()
        except Exception as exc:
            logger.debug("Per-process CPU counters unavailable: %s", exc)
            cpu_weights = {}
        if not cpu_weights:
            cpu_weights = self._cpu_shares(window)

        gpu_weights: Dict[str, float] = {}
        try:
            from core.gpu_processes import sample_process_gpu

            gpu_usage = sample_process_gpu() or {}
            for pid, values in gpu_usage.items():
                try:
                    percent = float(values.get("gpu_percent") or 0.0)
                    name = str(psutil.Process(pid).name() or "").lower()
                except Exception:
                    continue
                if percent > 0.0 and name:
                    gpu_weights[name] = gpu_weights.get(name, 0.0) + percent
        except Exception as exc:
            logger.debug("GPU per-process sample unavailable: %s", exc)

        cpu_share = self._shares(cpu_weights)
        gpu_share = self._shares(gpu_weights)

        with self._lock:
            self._samples += 1
            if not self._started_at:
                self._started_at = now
            if dt > 0.0:
                for name, share in cpu_share.items():
                    watts = cpu_total_w * share
                    self._cpu_w[name] = round(watts, 2)
                    self._wh[name] = self._wh.get(name, 0.0) + watts * dt / 3600.0
                for name, share in gpu_share.items():
                    watts = gpu_total_w * share
                    self._gpu_w[name] = round(watts, 2)
                    self._wh[name] = self._wh.get(name, 0.0) + watts * dt / 3600.0
            self._trim()
            if now - self._last_flush >= FLUSH_SECONDS:
                self._last_flush = now

        if now - self._last_flush < 1.0:
            self._flush()

    def _trim(self) -> None:
        if len(self._wh) <= MAX_APPS:
            return
        keep = sorted(self._wh.items(), key=lambda item: item[1], reverse=True)[:MAX_APPS]
        self._wh = dict(keep)

    # ------------------------------------------------------------------- loop
    def _loop(self) -> None:
        logger.info("[+] Per-app energy sampler started.")
        while self._running:
            try:
                self.sample_once()
            except Exception as exc:  # pragma: no cover - defensive
                logger.debug("App energy sample failed: %s", exc)
            # A process sweep costs ~20 ms; nobody watching means 60 s is enough,
            # which mirrors the telemetry engine's own idle cadence.
            watching = getattr(telemetry_engine, "poll_interval", 1.0) <= 2.0
            time.sleep(SAMPLE_SECONDS if watching else IDLE_SECONDS)

    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="KixouAppEnergy", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)
        self._flush()

    # ------------------------------------------------------------------- read
    def top(self, limit: int = 12) -> Dict[str, Any]:
        """Ranked applications with their watt-hours for today."""
        self._roll_day()
        with self._lock:
            apps = sorted(self._wh.items(), key=lambda item: item[1], reverse=True)
            cpu_w = dict(self._cpu_w)
            gpu_w = dict(self._gpu_w)
            samples = self._samples
            started_at = self._started_at
        total = sum(value for _, value in apps) or 0.0
        rows: List[Dict[str, Any]] = []
        for name, wh in apps[: max(1, min(int(limit or 12), MAX_APPS))]:
            rows.append(
                {
                    "name": name,
                    "wh": round(wh, 3),
                    "share_pct": round(wh / total * 100.0, 1) if total > 0 else 0.0,
                    "cpu_w": round(cpu_w.get(name, 0.0), 2),
                    "gpu_w": round(gpu_w.get(name, 0.0), 2),
                }
            )
        return {
            "date": self._day,
            "samples": samples,
            "window_hours": round((time.time() - started_at) / 3600.0, 2) if started_at else 0.0,
            "total_wh": round(total, 3),
            "apps": rows,
        }

    def reset(self) -> None:
        with self._lock:
            self._wh.clear()
            self._cpu_w.clear()
            self._gpu_w.clear()
            self._proc_cpu.clear()
            self._samples = 0
            self._started_at = 0.0
        self._flush()


app_energy = AppEnergyTracker()

__all__ = ["AppEnergyTracker", "app_energy"]
