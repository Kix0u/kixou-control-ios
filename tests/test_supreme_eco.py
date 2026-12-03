"""SUPREME_ECO profile: the deepest safe CPU clamp and its side effects.

The profile must stay hotspot-safe: parking is capped at 17 % (4 threads) and
the shared ``apply_profile_now`` path keeps the ICS/DHCP stack alive.
"""

from __future__ import annotations

import pytest

cpu_module = pytest.importorskip("core.cpu_optimizer")


def test_apply_supreme_eco_mode_sets_the_deepest_safe_clamp(monkeypatch):
    settings = {}
    commands = []

    monkeypatch.setattr(
        cpu_module, "subprocess", type("Fake", (), {"run": staticmethod(lambda *a, **k: commands.append(a[0]))})
    )
    monkeypatch.setattr(cpu_module.cpu_optimizer, "_unlock_hidden_power_attributes", lambda *_: None)
    monkeypatch.setattr(cpu_module.cpu_optimizer, "quarantine_background_processes", lambda: None)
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
    # The scheme is activated twice around the wireless-adapter setting.
    assert any("/setactive" in command for command in commands)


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
        power_profiles.hardware_limits, "apply_saved", lambda include_gpu=True: calls.append(("limits", include_gpu))
    )

    power_profiles.apply_profile_now("SUPREME_ECO")

    assert "cpu" in calls
    assert "gpu" in calls
    assert ("nics", True) in calls
    assert ("bt", True) in calls
    assert ("cam", True) in calls
    assert ("rgb", True) in calls
    assert ("limits", False) in calls
    # The hotspot is restored even when it was not running before the switch.
    assert ("hotspot", False) in calls
