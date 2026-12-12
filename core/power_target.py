"""
Kixou Control Center - Target wall power regulator.

The user picks a watt ceiling ("stay under 45 W"). A regulator then walks the
profile ladder until the measured wall power passes under it, and climbs back
up when the machine is comfortably below, so a PC is never stuck in an eco
tier it does not need.

Safety rules:
* a step down never happens twice in a row within one tick cycle;
* climbing back needs six quiet cycles (60 s by default) to avoid flapping;
* the regulator stands aside while night mode or the thermal watchdog own the
  profile, so two engines can never fight over the same setting.
"""

from __future__ import annotations

import logging
import threading
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

from core.audit_log import record as audit_record
from core.cpu_optimizer import PROFILE_LIGHT_ECO, PROFILE_STOCK, PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO
from core.state_store import atomic_read_json, atomic_write_json
from core.telemetry_engine import telemetry_engine

logger = logging.getLogger("Kixou.PowerTarget")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "power_target.json"

TICK_SECONDS = 10.0
# Two cycles above the target (20 s) before stepping down, six below before
# stepping up. The asymmetry keeps the machine from oscillating.
STEP_DOWN_CYCLES = 2
STEP_UP_CYCLES = 6
STALE_MEASUREMENT_SECONDS = 45.0
# A profile the user just picked by hand must not be overridden by the
# regulator for ten minutes. ``automation_engine.note_manual_action()`` already
# records that click, so both engines share the same signal.
MANUAL_GRACE_SECONDS = 600.0

# Cheapest first. The regulator only ever moves one rung at a time.
LADDER: List[str] = [PROFILE_STOCK, PROFILE_LIGHT_ECO, PROFILE_ULTRA_ECO, PROFILE_SUPREME_ECO]

DEFAULT_CONFIG: Dict[str, Any] = {
    "enabled": False,
    "target_watts": 45.0,
    "hysteresis_watts": 5.0,
}


def _clamp(value: Any, low: float, high: float, fallback: float) -> float:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return fallback
    if number != number:
        return fallback
    return max(low, min(high, number))


class PowerTargetRegulator:
    """Closed loop between the wall power reading and the profile ladder."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._config: Dict[str, Any] = dict(DEFAULT_CONFIG)
        self._over_cycles = 0
        self._under_cycles = 0
        self._last_change = 0.0
        self._last_step = "none"
        self._last_watts: Optional[float] = None
        self._last_reason = ""
        self._thread: Optional[threading.Thread] = None
        self._running = False
        self._load()

    # ------------------------------------------------------------------ config
    def _load(self) -> None:
        data = atomic_read_json(CONFIG_FILE, {})
        if not isinstance(data, dict):
            return
        with self._lock:
            self._config = {
                "enabled": bool(data.get("enabled", False)),
                "target_watts": _clamp(data.get("target_watts"), 10.0, 600.0, 45.0),
                "hysteresis_watts": _clamp(data.get("hysteresis_watts"), 1.0, 100.0, 5.0),
            }

    def config(self) -> Dict[str, Any]:
        with self._lock:
            return dict(self._config)

    def update(self, values: Dict[str, Any]) -> Dict[str, Any]:
        with self._lock:
            config = dict(self._config)
            if values.get("enabled") is not None:
                config["enabled"] = bool(values.get("enabled"))
            if values.get("target_watts") is not None:
                config["target_watts"] = _clamp(values.get("target_watts"), 10.0, 600.0, 45.0)
            if values.get("hysteresis_watts") is not None:
                config["hysteresis_watts"] = _clamp(values.get("hysteresis_watts"), 1.0, 100.0, 5.0)
            config["enabled"] = bool(config["enabled"])
            self._config = config
            self._over_cycles = 0
            self._under_cycles = 0
        atomic_write_json(CONFIG_FILE, config)
        audit_record(
            "regulator",
            "target_power_config",
            f"Cible {config['target_watts']:.0f} W ± {config['hysteresis_watts']:.0f} W",
            after=config,
        )
        if config["enabled"]:
            self.start()
        return self.config()

    # ------------------------------------------------------------------- loop
    def _watts(self) -> Optional[float]:
        snapshot = telemetry_engine.get_latest_telemetry() or {}
        power = snapshot.get("power") or {}
        stamp = float(snapshot.get("timestamp") or 0.0)
        if stamp and time.time() - stamp > STALE_MEASUREMENT_SECONDS:
            return None
        try:
            value = float(power.get("total_wall_watts") or 0.0)
        except (TypeError, ValueError):
            return None
        return value if value > 0.0 else None

    def _blocked_reason(self) -> str:
        try:
            from core.thermal_watchdog import thermal_watchdog

            if thermal_watchdog.is_clamped:
                return "thermal_clamp"
        except Exception:
            pass
        try:
            from core.night_scheduler import night_scheduler

            if night_scheduler.is_night_mode_active:
                return "night_mode"
        except Exception:
            pass
        try:
            from core.automation_engine import automation_engine

            last_manual = float(getattr(automation_engine, "last_manual_action", 0.0) or 0.0)
            if last_manual and time.monotonic() - last_manual < MANUAL_GRACE_SECONDS:
                return "manual_action"
        except Exception:
            pass
        return ""

    def step(self) -> Optional[str]:
        """One regulation cycle. Returns the profile applied, or ``None``."""
        config = self.config()
        if not config["enabled"]:
            with self._lock:
                self._over_cycles = 0
                self._under_cycles = 0
            return None

        blocked = self._blocked_reason()
        if blocked:
            with self._lock:
                self._over_cycles = 0
                self._under_cycles = 0
                self._last_reason = blocked
            return None

        watts = self._watts()
        if watts is None:
            with self._lock:
                self._last_reason = "no_measurement"
            return None

        try:
            from core.cpu_optimizer import cpu_optimizer

            current = cpu_optimizer.current_profile
        except Exception:
            current = PROFILE_STOCK
        if current not in LADDER:
            current = PROFILE_STOCK
        index = LADDER.index(current)

        target = float(config["target_watts"])
        hysteresis = float(config["hysteresis_watts"])

        with self._lock:
            self._last_watts = watts
            if watts > target + hysteresis:
                self._over_cycles += 1
                self._under_cycles = 0
            elif watts < target - hysteresis:
                self._under_cycles += 1
                self._over_cycles = 0
            else:
                self._over_cycles = 0
                self._under_cycles = 0
            self._last_reason = ""

            new_index = index
            if self._over_cycles >= STEP_DOWN_CYCLES and index < len(LADDER) - 1:
                new_index = index + 1
            elif self._under_cycles >= STEP_UP_CYCLES and index > 0:
                new_index = index - 1
            if new_index == index:
                return None

            target_profile = LADDER[new_index]
            self._over_cycles = 0
            self._under_cycles = 0
            self._last_change = time.time()
            self._last_step = "down" if new_index > index else "up"

        try:
            from core.power_profiles import apply_profile_now

            # ``source`` is carried into the audit log so the history says who
            # moved the profile, not just that it moved.
            apply_profile_now(target_profile, source="regulator")
        except Exception as exc:
            logger.warning("Power target could not apply %s: %s", target_profile, exc)
            return None

        logger.info(
            "[+] Power target: %.1f W %s %.0f W -> %s",
            watts,
            "above" if new_index > index else "below",
            target,
            target_profile,
        )
        audit_record(
            "regulator",
            "target_power_step",
            f"{watts:.1f} W vs cible {target:.0f} W",
            before=current,
            after=target_profile,
        )
        return target_profile

    def _loop(self) -> None:
        logger.info("[+] Target power regulator started.")
        while self._running:
            try:
                self.step()
            except Exception as exc:  # pragma: no cover - defensive
                logger.debug("Power target step failed: %s", exc)
            time.sleep(TICK_SECONDS)
        logger.info("[-] Target power regulator stopped.")

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        if not self.config().get("enabled"):
            return
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="KixouPowerTarget", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)
        self._thread = None

    # ------------------------------------------------------------------- read
    def status(self) -> Dict[str, Any]:
        config = self.config()
        try:
            from core.cpu_optimizer import cpu_optimizer

            profile = cpu_optimizer.current_profile
        except Exception:
            profile = PROFILE_STOCK
        index = LADDER.index(profile) if profile in LADDER else 0
        with self._lock:
            return {
                **config,
                "profile": profile,
                "ladder": LADDER,
                "rung": index,
                "min_rung": index < len(LADDER) - 1,
                "current_w": round(self._last_watts, 1) if self._last_watts is not None else None,
                "last_step": self._last_step,
                "last_change": self._last_change or None,
                "reason": self._last_reason,
                "blocked_by": self._blocked_reason(),
            }


power_target = PowerTargetRegulator()

__all__ = ["PowerTargetRegulator", "power_target", "LADDER"]
