"""
Kixou Control Center - Automation Rules
Background rules:
  * idle  -> switch to a lighter profile
  * no hotspot client for N minutes -> screen off + ULTRA_ECO
  * client returns -> screens back on and previous profile restored
Rules are opt-in (disabled by default) and never override a manual action made
in the last 90 seconds.
"""

from __future__ import annotations

import ctypes
import json
import logging
import threading
import time
from pathlib import Path
from typing import Any, Dict, Optional

from core.cpu_optimizer import (
    cpu_optimizer,
    PROFILE_LIGHT_ECO,
    PROFILE_STOCK,
    PROFILE_SUPREME_ECO,
    PROFILE_ULTRA_ECO,
)
from core.gpu_optimizer import gpu_optimizer
from core.hardware_limits import hardware_limits
from core.network_fortress import network_fortress
from core.peripheral_manager import peripheral_manager
from core.night_scheduler import night_scheduler
from core.state_store import get_state_store

logger = logging.getLogger("Kixou.Automation")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "automation_config.json"

MANUAL_GRACE_SECONDS = 90.0
TICK_SECONDS = 10.0


class LASTINPUTINFO(ctypes.Structure):
    _fields_ = [("cbSize", ctypes.c_uint), ("dwTime", ctypes.c_uint)]


def get_idle_seconds() -> float:
    try:
        info = LASTINPUTINFO()
        info.cbSize = ctypes.sizeof(info)
        if not ctypes.windll.user32.GetLastInputInfo(ctypes.byref(info)):
            return 0.0
        millis = ctypes.windll.kernel32.GetTickCount() - info.dwTime
        return max(0.0, millis / 1000.0)
    except Exception:
        return 0.0


class AutomationEngine:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self.last_manual_action = 0.0

        self.config: Dict[str, Any] = {
            "enabled": False,
            "idle": {"enabled": False, "minutes": 15, "profile": PROFILE_LIGHT_ECO},
            "empty_hotspot": {"enabled": False, "minutes": 30, "screen_off": True, "profile": PROFILE_ULTRA_ECO},
            "return_wake": True,
        }
        self._idle_applied = False
        self._idle_previous: Optional[str] = None
        self._idle_target: Optional[str] = None
        self._empty_applied = False
        self._empty_previous: Optional[str] = None
        self._empty_since: Optional[float] = None
        self._last_client_check = 0.0
        self._last_client_count = 1
        self._load()

    # ------------------------------------------------------------------ config
    def _load(self) -> None:
        try:
            data = get_state_store(CONFIG_FILE).load()
            if isinstance(data, dict):
                for key, value in data.items():
                    if isinstance(value, dict) and isinstance(self.config.get(key), dict):
                        self.config[key].update(value)
                    else:
                        self.config[key] = value
        except Exception as exc:
            logger.debug(f"automation config load: {exc}")

    def _save(self) -> None:
        try:
            get_state_store(CONFIG_FILE).save(self.config)
        except Exception as exc:
            logger.error(f"automation config save: {exc}")

    # ------------------------------------------------------------------ public
    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="KixouAutomation", daemon=True)
        self._thread.start()
        logger.info("[+] Automation rules engine started.")

    def stop(self) -> None:
        self._running = False

    def note_manual_action(self) -> None:
        self.last_manual_action = time.monotonic()

    def get_rules(self) -> Dict[str, Any]:
        with self._lock:
            return json.loads(json.dumps(self.config))

    def update_rules(self, updates: Dict[str, Any]) -> Dict[str, Any]:
        with self._lock:
            for key, value in updates.items():
                if key in ("idle", "empty_hotspot") and isinstance(value, dict):
                    self.config[key].update(value)
                elif key in ("enabled", "return_wake"):
                    self.config[key] = bool(value)
            if not self.config["enabled"]:
                self._empty_since = None
            self._save()
            return json.loads(json.dumps(self.config))

    # ----------------------------------------------------------------- helpers
    def _apply_profile(self, profile: str) -> None:
        profile = profile.upper()
        if profile not in (PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK):
            return
        cpu_optimizer.current_profile = profile
        # Automatic profile changes must never cut the connection sharing.
        hotspot_was_running = network_fortress.is_hotspot_running()
        try:
            if profile == PROFILE_SUPREME_ECO:
                cpu_optimizer.apply_supreme_eco_mode()
                gpu_optimizer.apply_p8_lockdown()
                network_fortress.set_secondary_nics_disabled(True)
            elif profile == PROFILE_ULTRA_ECO:
                cpu_optimizer.apply_ultra_eco_mode()
                gpu_optimizer.apply_p8_lockdown()
                network_fortress.set_secondary_nics_disabled(True)
            elif profile == PROFILE_LIGHT_ECO:
                cpu_optimizer.apply_light_eco_mode()
                gpu_optimizer.reset_to_stock()
                network_fortress.set_secondary_nics_disabled(False)
            else:
                cpu_optimizer.apply_stock_mode()
                gpu_optimizer.reset_to_stock()
                network_fortress.set_secondary_nics_disabled(False)
            # Custom limits survive profile switches, except the P8 eco floor.
            hardware_limits.apply_saved(include_gpu=(profile not in (PROFILE_ULTRA_ECO, PROFILE_SUPREME_ECO)))
        finally:
            network_fortress.ensure_hotspot_alive(hotspot_was_running)

    def _hotspot_client_count(self) -> int:
        now = time.monotonic()
        if now - self._last_client_check < 25.0:
            return self._last_client_count
        self._last_client_check = now
        try:
            clients = network_fortress.get_connected_clients()
            self._last_client_count = len(clients)
        except Exception:
            pass
        return self._last_client_count

    def _manual_blocked(self) -> bool:
        return (time.monotonic() - self.last_manual_action) < MANUAL_GRACE_SECONDS

    # -------------------------------------------------------------------- loop
    def _loop(self) -> None:
        while self._running:
            try:
                self._tick()
            except Exception as exc:
                logger.debug(f"Automation tick error: {exc}")
            time.sleep(TICK_SECONDS)

    def _tick(self) -> None:
        rules = self.config
        if not rules.get("enabled"):
            self._empty_since = None
            return
        if self._manual_blocked():
            return

        # ---- Idle rule -----------------------------------------------------
        idle_cfg = rules.get("idle", {})
        idle_seconds = get_idle_seconds()
        if self._idle_applied and idle_seconds < 45.0:
            current = cpu_optimizer.current_profile
            if current == self._idle_target and self._idle_previous:
                self._apply_profile(self._idle_previous)
                logger.info(f"[AUTO] User returned: restored {self._idle_previous}.")
            self._idle_applied = False
        elif idle_cfg.get("enabled") and idle_seconds >= float(idle_cfg.get("minutes", 15)) * 60.0:
            target = str(idle_cfg.get("profile", PROFILE_LIGHT_ECO)).upper()
            if not self._idle_applied and cpu_optimizer.current_profile != target:
                self._idle_previous = cpu_optimizer.current_profile
                self._idle_target = target
                self._apply_profile(target)
                self._idle_applied = True
                logger.info(f"[AUTO] Idle {int(idle_seconds)}s: switched to {target}.")

        # ---- Empty hotspot rule -------------------------------------------
        empty_cfg = rules.get("empty_hotspot", {})
        if empty_cfg.get("enabled"):
            count = self._hotspot_client_count()
            now = time.monotonic()
            if count > 0:
                self._empty_since = None
                if self._empty_applied and rules.get("return_wake", True):
                    peripheral_manager._screen_off = False
                    try:
                        peripheral_manager.turn_on_monitors()
                    except Exception:
                        pass
                    if self._empty_previous:
                        self._apply_profile(self._empty_previous)
                    self._empty_applied = False
                    logger.info("[AUTO] Hotspot client back: screens on and profile restored.")
            else:
                if self._empty_since is None:
                    self._empty_since = now
                elif (
                    (now - self._empty_since) >= float(empty_cfg.get("minutes", 30)) * 60.0
                    and not self._empty_applied
                    and not night_scheduler.is_night_mode_active
                ):
                    self._empty_previous = cpu_optimizer.current_profile
                    target = str(empty_cfg.get("profile", PROFILE_ULTRA_ECO)).upper()
                    self._apply_profile(target)
                    if empty_cfg.get("screen_off", True):
                        peripheral_manager._screen_off = True
                        try:
                            peripheral_manager.turn_off_monitors()
                        except Exception:
                            pass
                    self._empty_applied = True
                    logger.info(
                        f"[AUTO] No hotspot client for {empty_cfg.get('minutes', 30)} min: {target} + screens off."
                    )
        else:
            self._empty_since = None


automation_engine = AutomationEngine()
