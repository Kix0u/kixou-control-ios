"""
Kixou Control Center - Shared power-profile application.

The dashboard (`/api/profile`) and the always-on boot service (remote-wake
profile) must apply exactly the same CPU, GPU, network and peripheral side
effects. Keeping the sequence here avoids the boot path drifting away from
the interactive one.

The Mobile Hotspot / ICS is preserved around every switch: cutting it would
also cut the iPhone connection that asked for the profile.
"""

from __future__ import annotations

import logging

from core.audit_log import record as audit_record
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
from core.system_shedder import system_shedder

logger = logging.getLogger("Kixou.PowerProfiles")

# Maximum processor state allowed by each profile. The profile is a ceiling:
# a saved custom limit can lower it, never raise it.
PROFILE_CPU_CAPS = {
    PROFILE_SUPREME_ECO: 25.0,
    PROFILE_ULTRA_ECO: 40.0,
    PROFILE_LIGHT_ECO: 65.0,
    PROFILE_STOCK: 100.0,
}

# Kept as a module flag so a diagnostic run can disable service shedding
# without changing the profile sequence.
SHED_SERVICES_IN_ECO = True


def _shed_services() -> None:
    if not SHED_SERVICES_IN_ECO:
        return
    try:
        system_shedder.shed_services_and_bloat()
    except Exception as exc:
        logger.debug("Service shedding skipped: %s", exc)


def _restore_services() -> None:
    if not SHED_SERVICES_IN_ECO:
        return
    try:
        system_shedder.restore_services_and_bloat()
    except Exception as exc:
        logger.debug("Service restore skipped: %s", exc)


def _apply_eco_peripherals(supreme: bool) -> None:
    """Locks the power path; SUPREME also sheds Bluetooth, webcam and RGB."""
    peripheral_manager.set_power_button_lock(True)
    peripheral_manager.set_chassis_power_led(True)
    peripheral_manager.set_bluetooth_disabled(supreme)
    peripheral_manager.set_webcam_disabled(supreme)
    peripheral_manager.set_rgb_blackout(supreme)
    # 60 Hz, dimmed monitor and disk idle timer: free watts on every eco tier.
    peripheral_manager.enable_eco_extras()


def _restore_profile_peripherals() -> None:
    """Undoes the eco peripheral shedding when leaving an eco profile."""
    peripheral_manager.set_power_button_lock(False)
    peripheral_manager.set_chassis_power_led(False)
    peripheral_manager.set_bluetooth_disabled(False)
    peripheral_manager.set_webcam_disabled(False)
    peripheral_manager.set_rgb_blackout(False)
    peripheral_manager.disable_eco_extras()


def apply_profile_now(profile: str, *, respect_saved_limits: bool = True, source: str = "engine") -> None:
    """Applies a power profile synchronously (call from a worker thread).

    ``STOCK_GAMING`` is the fallback for any other value, matching the
    dashboard validation. This is the only place that owns the profile
    sequence, so every entry point (dashboard, TUI, automation, night mode,
    thermal watchdog, boot) produces the same hardware state.

    ``respect_saved_limits=False`` is for safety clamps (night mode, thermal
    watchdog): a saved 100 % CPU limit must not undo the eco ceiling.

    ``source`` names the caller in the audit log (dashboard, regulator,
    automation, boot…), so the history says who moved the profile.
    """
    profile = (profile or "").upper()
    if profile not in (PROFILE_SUPREME_ECO, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK):
        profile = PROFILE_STOCK
    previous = cpu_optimizer.current_profile
    cpu_optimizer.current_profile = profile
    hotspot_was_running = network_fortress.is_hotspot_running()
    try:
        if profile == PROFILE_SUPREME_ECO:
            cpu_optimizer.apply_supreme_eco_mode()
            gpu_optimizer.apply_p8_lockdown()
            network_fortress.boost_and_protect_network()
            network_fortress.set_secondary_nics_disabled(True)
            _apply_eco_peripherals(supreme=True)
            _shed_services()
        elif profile == PROFILE_ULTRA_ECO:
            cpu_optimizer.apply_ultra_eco_mode()
            gpu_optimizer.apply_p8_lockdown()
            network_fortress.boost_and_protect_network()
            network_fortress.set_secondary_nics_disabled(True)
            _apply_eco_peripherals(supreme=False)
            _shed_services()
        elif profile == PROFILE_LIGHT_ECO:
            cpu_optimizer.apply_light_eco_mode()
            gpu_optimizer.reset_to_stock()
            network_fortress.set_secondary_nics_disabled(False)
            _restore_profile_peripherals()
            _restore_services()
        else:
            cpu_optimizer.apply_stock_mode()
            gpu_optimizer.reset_to_stock()
            network_fortress.set_secondary_nics_disabled(False)
            _restore_profile_peripherals()
            _restore_services()

        # Custom limits must survive a profile switch. The profile stays the
        # ceiling, and boost stays off in every eco tier.
        if respect_saved_limits:
            hardware_limits.apply_saved(
                include_gpu=(profile not in (PROFILE_ULTRA_ECO, PROFILE_SUPREME_ECO)),
                cpu_cap_percent=PROFILE_CPU_CAPS.get(profile, 100.0),
                allow_cpu_boost=(profile == PROFILE_STOCK),
            )
    finally:
        network_fortress.ensure_hotspot_alive(hotspot_was_running)

    if previous != profile:
        audit_record(source, "profile_change", f"{previous} → {profile}", before=previous, after=profile)


__all__ = ["apply_profile_now", "PROFILE_CPU_CAPS"]
