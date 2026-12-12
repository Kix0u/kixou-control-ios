"""
Kixou Control Center - Smart Night Mode & Programmable Scheduler
Provides 1-tap silent blackout and 24/7 cross-midnight automated scheduling.
Clamps CPU/GPU to Ultra-Eco, locks monitors off, mutes audio, and sheds peripherals.
"""

import time
import logging
import threading
from datetime import datetime, time as dtime
from pathlib import Path
from typing import Dict, Any, Optional

from core.cpu_optimizer import PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK
from core.idle import get_idle_seconds
from core.peripheral_manager import peripheral_manager
from core.network_fortress import network_fortress
from core.boot_manager import boot_manager
from core.power_profiles import apply_profile_now
from core.state_store import kixou_state_store

logger = logging.getLogger("Kixou.NightScheduler")

BASE_DIR = Path(__file__).resolve().parent.parent
STATE_FILE = BASE_DIR / "kixou_state.json"


class NightScheduler:
    """Orchestrates manual and scheduled Silent Night Mode."""

    def __init__(self):
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self._lock = threading.Lock()

        # State
        self.is_night_mode_active = False
        self._manual_override = False  # Set to True when user manually toggles during an active schedule window
        self._last_evaluated_minute = -1

        # Configuration
        self.config: Dict[str, Any] = {
            "schedule_enabled": True,
            "start_time": "23:30",
            "end_time": "07:00",
            "restore_mode": "STOCK_RESTORE",  # STOCK_RESTORE, LIGHT_ECO, SHUTDOWN, SLEEP
            "days": [0, 1, 2, 3, 4, 5, 6],  # Monday = 0
            "skip_when_active": False,
            "active_grace_minutes": 10,
        }
        self._load_state()

    def _load_state(self) -> None:
        data = kixou_state_store.load()
        schedule = data.get("night_schedule", {})
        if isinstance(schedule, dict):
            self.config.update(schedule)
            self.config["days"] = self._normalize_days(self.config.get("days"))
        self.is_night_mode_active = bool(data.get("night_mode_active", False))

    @staticmethod
    def _normalize_days(value: Any) -> list:
        """Keeps a sorted list of weekdays in 0..6 (empty list = never)."""
        if not isinstance(value, (list, tuple)):
            return [0, 1, 2, 3, 4, 5, 6]
        days = set()
        for item in value:
            try:
                day = int(item)
            except (TypeError, ValueError):
                continue
            if 0 <= day <= 6:
                days.add(day)
        return sorted(days)

    def save_state(self) -> None:
        def _mutate(data: Dict[str, Any]) -> None:
            data["night_schedule"] = dict(self.config)
            data["night_mode_active"] = bool(self.is_night_mode_active)

        kixou_state_store.update(_mutate)

    def update_config(self, new_cfg: Dict[str, Any]) -> None:
        with self._lock:
            if "days" in new_cfg:
                new_cfg = {**new_cfg, "days": self._normalize_days(new_cfg.get("days"))}
            self.config.update(new_cfg)
            self._manual_override = False  # Reset override when schedule changes
            self.save_state()
            logger.info(f"[+] Night scheduler config updated: {self.config}")

    def get_status(self) -> Dict[str, Any]:
        with self._lock:
            return {
                "is_night_mode_active": self.is_night_mode_active,
                "manual_override": self._manual_override,
                "config": self.config.copy(),
            }

    # -------------------------------------------------------------------------
    # Night Mode Activation / Deactivation
    # -------------------------------------------------------------------------
    def activate_night_mode(self, manual: bool = False) -> bool:
        """Enforces complete Silent Night Mode blackout."""
        logger.info("[NIGHT] Activating Silent Night Mode...")
        hotspot_was_running = network_fortress.is_hotspot_running()
        try:
            # 1. Ultra-Eco CPU + P8 GPU clamping through the shared profile path.
            # Night mode is a safety clamp: saved limits must not undo it.
            apply_profile_now(PROFILE_ULTRA_ECO, respect_saved_limits=False)

            # 2. Hard-Lock Monitors Off & D3 Sleep
            peripheral_manager.set_hard_lock_screen(True)

            # 3. Audio & Peripherals Cutoff
            peripheral_manager.set_audio_muted(True)
            peripheral_manager.set_rgb_blackout(True)
            peripheral_manager.set_bluetooth_disabled(True)
            peripheral_manager.set_webcam_disabled(True)
            peripheral_manager.set_input_block_mode1(True)
            peripheral_manager.set_power_button_lock(True)
            peripheral_manager.set_chassis_power_led(True)

            # 4. Keep Hotspot Protected
            network_fortress.boost_and_protect_network()
            network_fortress.ensure_hotspot_alive(hotspot_was_running or network_fortress.hotspot_should_run())

            with self._lock:
                self.is_night_mode_active = True
                if manual:
                    self._manual_override = True
                self.save_state()

            logger.info("[NIGHT] Silent Night Mode ACTIVE (Silicon throttled to ~28W, screens locked off).")
            return True
        except Exception as e:
            logger.error(f"Failed activating night mode: {e}")
            return False

    def exit_night_mode(self, manual: bool = False, restore_mode: Optional[str] = None) -> bool:
        """Exits Night Mode and restores chosen hardware profile."""
        logger.info("[RESTORE] Exiting Night Mode...")
        mode = restore_mode or self.config.get("restore_mode", "STOCK_RESTORE")
        try:
            # 1. Unlock Monitors & Wake Screens
            peripheral_manager.set_hard_lock_screen(False)
            peripheral_manager.turn_on_monitors()

            # 2. Unmute Audio & Re-enable Peripherals
            peripheral_manager.set_audio_muted(False)
            peripheral_manager.set_bluetooth_disabled(False)
            peripheral_manager.set_webcam_disabled(False)
            peripheral_manager.set_input_block_mode1(False)
            peripheral_manager.set_rgb_blackout(False)
            peripheral_manager.set_power_button_lock(False)
            peripheral_manager.set_chassis_power_led(False)

            # 3. Restore hardware performance through the shared profile path.
            if mode == "SHUTDOWN":
                boot_manager.shutdown_pc(0)
            elif mode == "SLEEP":
                boot_manager.sleep_pc()
            elif mode == "LIGHT_ECO":
                apply_profile_now(PROFILE_LIGHT_ECO)
            else:
                apply_profile_now(PROFILE_STOCK)

            with self._lock:
                self.is_night_mode_active = False
                if manual:
                    self._manual_override = True
                self.save_state()

            logger.info(f"[RESTORE] Exited Night Mode. Restored to {mode}.")
            return True
        except Exception as e:
            logger.error(f"Failed exiting night mode: {e}")
            return False

    # -------------------------------------------------------------------------
    # Cross-Midnight Scheduler Engine
    # -------------------------------------------------------------------------
    def _is_in_schedule_window(self) -> bool:
        """Calculates whether now is inside the scheduled window and day."""
        current = datetime.now()
        now = current.time()
        try:
            s_parts = [int(p) for p in self.config["start_time"].split(":")]
            e_parts = [int(p) for p in self.config["end_time"].split(":")]
            start = dtime(s_parts[0], s_parts[1])
            end = dtime(e_parts[0], e_parts[1])
            days = set(self._normalize_days(self.config.get("days")))

            if start <= end:
                # Same-day range, e.g. 01:00 -> 06:00.
                return current.weekday() in days and start <= now < end

            # Cross-midnight range, e.g. 23:30 -> 07:00. The part after midnight
            # belongs to the previous day, so "Wednesday" still covers 01:00
            # on Thursday.
            if now >= start:
                start_day = current.weekday()
            elif now < end:
                start_day = (current.weekday() - 1) % 7
            else:
                return False
            return start_day in days
        except Exception as e:
            logger.debug(f"Schedule parse error: {e}")
            return False

    def _scheduler_loop(self) -> None:
        logger.info("[+] Night Scheduler background thread started.")
        while self._running:
            if self.config.get("schedule_enabled", True):
                try:
                    in_window = self._is_in_schedule_window()
                    cur_minute = datetime.now().minute

                    if in_window:
                        if not self.is_night_mode_active and not self._manual_override:
                            grace = float(self.config.get("active_grace_minutes", 10) or 0) * 60.0
                            user_present = (
                                bool(self.config.get("skip_when_active", False)) and get_idle_seconds() < grace
                            )
                            if not user_present:
                                logger.info("[SCHEDULE] Scheduled Night Mode window reached.")
                                self.activate_night_mode(manual=False)
                    else:
                        # Outside schedule window: reset manual override for next cycle
                        if self._manual_override:
                            self._manual_override = False
                        if self.is_night_mode_active:
                            logger.info("[SCHEDULE] Scheduled Night Mode window ended.")
                            self.exit_night_mode(manual=False)
                except Exception as e:
                    logger.debug(f"Scheduler tick error: {e}")

            time.sleep(15.0)

    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._scheduler_loop, name="KixouNightScheduler", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)


# Singleton instance
night_scheduler = NightScheduler()
