"""
Kixou Control Center - Scenes & Automation Rules
One-tap scenes (Gaming, Work, Night, Away, Stream) and background rules:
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
from typing import Any, Dict, List, Optional

from core.cpu_optimizer import cpu_optimizer, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK
from core.gpu_optimizer import gpu_optimizer
from core.hardware_limits import hardware_limits
from core.network_fortress import network_fortress
from core.peripheral_manager import peripheral_manager
from core.night_scheduler import night_scheduler
from core.qos_limiter import qos_limiter

logger = logging.getLogger("Kixou.Automation")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "automation_config.json"

MANUAL_GRACE_SECONDS = 90.0
TICK_SECONDS = 10.0

SCENES: Dict[str, Dict[str, Any]] = {
    "gaming": {
        "label": "Gaming",
        "icon": "gamepad",
        "hint": "Stock complet, 144 Hz, RGB actifs",
    },
    "work": {
        "label": "Travail",
        "icon": "briefcase",
        "hint": "LIGHT-ECO, écrans allumés, réseau prioritaire",
    },
    "night": {
        "label": "Nuit",
        "icon": "moon",
        "hint": "Silence total : écrans, RGB, audio, P8",
    },
    "away": {
        "label": "Absence",
        "icon": "shield",
        "hint": "ULTRA-ECO, écrans coupés, clavier/souris gelés",
    },
    "stream": {
        "label": "Stream",
        "icon": "cast",
        "hint": "Stock, Windows Update en pause, latence minimale",
    },
}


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
        self.last_scene: Optional[str] = None
        self.last_scene_at = 0.0

        self.config: Dict[str, Any] = {
            "enabled": False,
            "idle": {"enabled": False, "minutes": 15, "profile": PROFILE_LIGHT_ECO},
            "empty_hotspot": {"enabled": False, "minutes": 30, "screen_off": True,
                              "profile": PROFILE_ULTRA_ECO},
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
            if CONFIG_FILE.exists():
                with open(CONFIG_FILE, "r", encoding="utf-8") as handle:
                    data = json.load(handle)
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
            with open(CONFIG_FILE, "w", encoding="utf-8") as handle:
                json.dump(self.config, handle, indent=2)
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

    def get_scenes(self) -> List[Dict[str, Any]]:
        active = self.last_scene if (time.time() - self.last_scene_at) < 86400 else None
        return [
            {
                "id": scene_id,
                "label": meta["label"],
                "icon": meta["icon"],
                "hint": meta["hint"],
                "active": scene_id == active,
            }
            for scene_id, meta in SCENES.items()
        ]

    def apply_scene(self, scene_id: str) -> Dict[str, Any]:
        scene_id = (scene_id or "").strip().lower()
        if scene_id not in SCENES:
            return {"status": "error", "error": f"Unknown scene: {scene_id}"}
        self.note_manual_action()
        actions: List[str] = []

        def run(label: str, fn, *args, **kwargs) -> None:
            try:
                fn(*args, **kwargs)
                actions.append(label)
            except Exception as exc:
                logger.warning(f"Scene {scene_id} step '{label}' failed: {exc}")

        if scene_id != "night" and night_scheduler.is_night_mode_active:
            run("night_off", night_scheduler.exit_night_mode, manual=True)

        if scene_id == "gaming":
            run("profile_stock", self._apply_profile, PROFILE_STOCK)
            run("screens_on", peripheral_manager.turn_on_monitors)
            peripheral_manager._screen_off = False
            run("60hz_off", peripheral_manager.set_refresh_rate_60hz, False)
            run("rgb_on", peripheral_manager.set_rgb_blackout, False)
            run("updates_resume", qos_limiter.set_pause_windows_updates, False)
            qos_limiter.windows_update_paused = False
        elif scene_id == "work":
            run("profile_light", self._apply_profile, PROFILE_LIGHT_ECO)
            run("screens_on", peripheral_manager.turn_on_monitors)
            peripheral_manager._screen_off = False
            run("updates_resume", qos_limiter.set_pause_windows_updates, False)
            qos_limiter.windows_update_paused = False
        elif scene_id == "night":
            run("night_mode", night_scheduler.activate_night_mode, True)
        elif scene_id == "away":
            run("profile_ultra", self._apply_profile, PROFILE_ULTRA_ECO)
            peripheral_manager._hard_lock_screen_active = True
            run("hard_lock", peripheral_manager.set_hard_lock_screen, True)
            peripheral_manager._screen_off = True
            run("screens_off", peripheral_manager.turn_off_monitors)
            peripheral_manager._audio_muted = True
            run("audio_mute", peripheral_manager.set_audio_muted, True)
            peripheral_manager._rgb_blackout = True
            run("rgb_off", peripheral_manager.set_rgb_blackout, True)
            peripheral_manager._mouse_mode1_blocked = True
            peripheral_manager._keyboard_mode1_blocked = True
            run("input_gel", peripheral_manager.set_input_block_mode1, True)
        elif scene_id == "stream":
            run("profile_stock", self._apply_profile, PROFILE_STOCK)
            run("screens_on", peripheral_manager.turn_on_monitors)
            peripheral_manager._screen_off = False
            qos_limiter.windows_update_paused = True
            run("updates_paused", qos_limiter.set_pause_windows_updates, True)

        with self._lock:
            self.last_scene = scene_id
            self.last_scene_at = time.time()
        logger.info(f"[+] Scene applied: {scene_id} ({len(actions)} steps)")
        return {"status": "ok", "scene": scene_id, "actions": actions}

    # ----------------------------------------------------------------- helpers
    def _apply_profile(self, profile: str) -> None:
        profile = profile.upper()
        if profile not in (PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK):
            return
        cpu_optimizer.current_profile = profile
        # Automatic scene changes must never cut the connection sharing.
        hotspot_was_running = network_fortress.is_hotspot_running()
        try:
            if profile == PROFILE_ULTRA_ECO:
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
            hardware_limits.apply_saved(include_gpu=(profile != PROFILE_ULTRA_ECO))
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
                elif (now - self._empty_since) >= float(empty_cfg.get("minutes", 30)) * 60.0 \
                        and not self._empty_applied and not night_scheduler.is_night_mode_active:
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
                    logger.info(f"[AUTO] No hotspot client for {empty_cfg.get('minutes', 30)} min: {target} + screens off.")
        else:
            self._empty_since = None


automation_engine = AutomationEngine()
