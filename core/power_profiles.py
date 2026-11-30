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

from core.cpu_optimizer import cpu_optimizer, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO
from core.gpu_optimizer import gpu_optimizer
from core.hardware_limits import hardware_limits
from core.network_fortress import network_fortress
from core.peripheral_manager import peripheral_manager

logger = logging.getLogger("Kixou.PowerProfiles")


def apply_profile_now(profile: str) -> None:
    """Applies a power profile synchronously (call from a worker thread).

    ``STOCK_GAMING`` is the fallback for any other value, matching the
    dashboard validation.
    """
    hotspot_was_running = network_fortress.is_hotspot_running()
    try:
        if profile == PROFILE_ULTRA_ECO:
            cpu_optimizer.apply_ultra_eco_mode()
            gpu_optimizer.apply_p8_lockdown()
            network_fortress.boost_and_protect_network()
            network_fortress.set_secondary_nics_disabled(True)
            peripheral_manager.set_power_button_lock(True)
            peripheral_manager.set_chassis_power_led(True)
        elif profile == PROFILE_LIGHT_ECO:
            cpu_optimizer.apply_light_eco_mode()
            gpu_optimizer.reset_to_stock()
            network_fortress.set_secondary_nics_disabled(False)
        else:
            cpu_optimizer.apply_stock_mode()
            gpu_optimizer.reset_to_stock()
            network_fortress.set_secondary_nics_disabled(False)
            peripheral_manager.set_power_button_lock(False)
            peripheral_manager.set_chassis_power_led(False)

        # Custom GPU/CPU limits must survive a profile switch.
        hardware_limits.apply_saved(include_gpu=(profile != PROFILE_ULTRA_ECO))
    finally:
        network_fortress.ensure_hotspot_alive(hotspot_was_running)


__all__ = ["apply_profile_now"]
