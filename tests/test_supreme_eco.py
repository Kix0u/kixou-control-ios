"""SUPREME_ECO profile: the deepest safe CPU clamp and its side effects.

The profile must stay hotspot-safe: parking is capped at 17 % (4 threads) and
the shared ``apply_profile_now`` path keeps the ICS/DHCP stack alive.
"""

from __future__ import annotations

import pytest

cpu_module = pytest.importorskip("core.cpu_optimizer")


def test_apply_supreme_eco_mode_sets_the_deepest_safe_clamp(monkeypatch):
    settings = {}
    activated = []

    monkeypatch.setattr(cpu_module.psutil, "cpu_count", lambda logical=True: 24 if logical else 12)
    monkeypatch.setattr(cpu_module.win_power, "write_ac_dc", lambda *a, **k: True)
    monkeypatch.setattr(cpu_module.win_power, "set_active_scheme", lambda scheme: activated.append(scheme))
    monkeypatch.setattr(cpu_module.cpu_optimizer, "quarantine_background_processes", lambda *a, **k: None)
    monkeypatch.setattr(cpu_module.cpu_optimizer, "start_quarantine_watchdog", lambda: None)
    monkeypatch.setattr(
        cpu_module.cpu_optimizer,
        "_apply_subgroup_values",
        lambda _scheme, values: settings.update({guid[0]: value for guid, value in values}),
    )

    assert cpu_module.cpu_optimizer.apply_supreme_eco_mode() is True

    assert cpu_module.cpu_optimizer.current_profile == cpu_module.PROFILE_SUPREME_ECO
    assert settings[cpu_module.GUIDS_PROCFREQMAX[0]] == "1200"
    assert settings[cpu_module.GUIDS_PROCTHROTTLEMAX[0]] == "25"
    assert settings[cpu_module.GUIDS_PROCTHROTTLEMIN[0]] == "5"
    assert settings[cpu_module.GUIDS_CPMINCORES[0]] == "17"
    assert settings[cpu_module.GUIDS_CPMAXCORES[0]] == "17"
    assert settings[cpu_module.GUIDS_PERFEPP[0]] == "100"
    # The scheme is activated after the wireless-adapter setting.
    assert activated


def test_supreme_eco_sheds_peripherals_and_skips_gpu_limits(monkeypatch):
    power_profiles = pytest.importorskip("core.power_profiles")
    calls = []

    monkeypatch.setattr(power_profiles.cpu_optimizer, "apply_supreme_eco_mode", lambda: calls.append("cpu"))
    monkeypatch.setattr(power_profiles.gpu_optimizer, "apply_p8_lockdown", lambda: calls.append("gpu"))
    monkeypatch.setattr(power_profiles.network_fortress, "is_hotspot_running", lambda: False)
    monkeypatch.setattr(power_profiles.network_fortress, "boost_and_protect_network", lambda: calls.append("net"))
    monkeypatch.setattr(
        power_profiles.network_fortress, "set_secondary_nics_disabled", lambda value: calls.append(("nics", value))
    )
    monkeypatch.setattr(
        power_profiles.network_fortress, "ensure_hotspot_alive", lambda value: calls.append(("hotspot", value))
    )
    monkeypatch.setattr(
        power_profiles.peripheral_manager, "set_power_button_lock", lambda value: calls.append(("power", value))
    )
    monkeypatch.setattr(
        power_profiles.peripheral_manager, "set_chassis_power_led", lambda value: calls.append(("led", value))
    )
    monkeypatch.setattr(
        power_profiles.peripheral_manager, "set_bluetooth_disabled", lambda value: calls.append(("bt", value))
    )
    monkeypatch.setattr(
        power_profiles.peripheral_manager, "set_webcam_disabled", lambda value: calls.append(("cam", value))
    )
    monkeypatch.setattr(
        power_profiles.peripheral_manager, "set_rgb_blackout", lambda value: calls.append(("rgb", value))
    )
    monkeypatch.setattr(
        power_profiles.hardware_limits, "apply_saved", lambda **kwargs: calls.append(("limits", kwargs))
    )
    monkeypatch.setattr(
        power_profiles.system_shedder, "shed_services_and_bloat", lambda: calls.append("shed")
    )

    power_profiles.apply_profile_now("SUPREME_ECO")

    assert "cpu" in calls
    assert "gpu" in calls
    assert ("nics", True) in calls
    assert ("bt", True) in calls
    assert ("cam", True) in calls
    assert ("rgb", True) in calls
    assert "shed" in calls
    # The hotspot is restored even when it was not running before the switch.
    assert ("hotspot", False) in calls
    limits = [call[1] for call in calls if isinstance(call, tuple) and call[0] == "limits"]
    assert limits and limits[0]["include_gpu"] is False
    assert limits[0]["cpu_cap_percent"] == 25.0
    assert limits[0]["allow_cpu_boost"] is False


def test_safety_clamp_skips_saved_limits(monkeypatch):
    """Night mode and the thermal watchdog must keep the last word."""
    power_profiles = pytest.importorskip("core.power_profiles")
    calls = []

    monkeypatch.setattr(power_profiles.cpu_optimizer, "apply_ultra_eco_mode", lambda: None)
    monkeypatch.setattr(power_profiles.gpu_optimizer, "apply_p8_lockdown", lambda: None)
    monkeypatch.setattr(power_profiles.network_fortress, "is_hotspot_running", lambda: False)
    monkeypatch.setattr(power_profiles.network_fortress, "boost_and_protect_network", lambda: None)
    monkeypatch.setattr(power_profiles.network_fortress, "set_secondary_nics_disabled", lambda value: None)
    monkeypatch.setattr(power_profiles.network_fortress, "ensure_hotspot_alive", lambda value: None)
    for name in (
        "set_power_button_lock",
        "set_chassis_power_led",
        "set_bluetooth_disabled",
        "set_webcam_disabled",
        "set_rgb_blackout",
    ):
        monkeypatch.setattr(power_profiles.peripheral_manager, name, lambda *a, **k: None)
    monkeypatch.setattr(power_profiles.hardware_limits, "apply_saved", lambda **k: calls.append("limits"))

    power_profiles.apply_profile_now("ULTRA_ECO", respect_saved_limits=False)

    assert calls == []
