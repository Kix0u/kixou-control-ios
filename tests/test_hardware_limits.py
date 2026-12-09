"""Hardware limits now write through PowrProf instead of spawning powercfg."""

from __future__ import annotations

import pytest

hardware_module = pytest.importorskip("core.hardware_limits")


def _prepare(monkeypatch):
    written = []
    activated = []
    manager = hardware_module.hardware_limits
    monkeypatch.setattr(manager, "save_config", lambda: None)
    monkeypatch.setattr(manager, "config", dict(manager.config))
    monkeypatch.setattr(
        hardware_module.win_power,
        "write_ac_dc",
        lambda scheme, subgroup, setting, value: written.append((setting, value)) or True,
    )
    monkeypatch.setattr(hardware_module.win_power, "set_active_scheme", lambda scheme: activated.append(scheme))
    monkeypatch.setattr(manager, "_read_cpu_percent", lambda: 42)
    return manager, written, activated


def test_cpu_cap_uses_powrprof(monkeypatch):
    manager, written, activated = _prepare(monkeypatch)
    monkeypatch.setattr(hardware_module, "_hotspot_guard_active", lambda: False)

    result = manager.set_cpu_max_percent(42)

    assert result["applied"] is True
    assert (hardware_module.PROCTHROTTLEMAX, 42) in written
    assert activated == ["SCHEME_CURRENT"]


def test_hotspot_guard_keeps_the_cpu_floor(monkeypatch):
    manager, written, _activated = _prepare(monkeypatch)
    monkeypatch.setattr(hardware_module, "_hotspot_guard_active", lambda: True)

    result = manager.set_cpu_max_percent(5)

    assert result["requested_percent"] == 5
    assert result["max_percent"] == hardware_module.HOTSPOT_MIN_CPU_PERCENT
    assert (hardware_module.PROCTHROTTLEMAX, hardware_module.HOTSPOT_MIN_CPU_PERCENT) in written


def test_boost_toggle_uses_powrprof(monkeypatch):
    manager, written, _activated = _prepare(monkeypatch)

    result = manager.set_cpu_boost(False)

    assert result["applied"] is True
    assert (hardware_module.PERFBOOSTMODE, 0) in written


def test_saved_limit_cannot_raise_the_profile_cap(monkeypatch):
    """A saved 100 % CPU limit must not cancel an ULTRA/SUPREME clamp."""
    manager, written, _activated = _prepare(monkeypatch)
    monkeypatch.setattr(hardware_module, "_hotspot_guard_active", lambda: False)
    manager.config = {"gpu_watts": None, "cpu_max_percent": 100.0, "cpu_boost": True}

    manager.apply_saved(cpu_cap_percent=25, allow_cpu_boost=False)

    assert (hardware_module.PROCTHROTTLEMAX, 25) in written
    assert (hardware_module.PERFBOOSTMODE, 1) not in written
    # The user setting is kept for the next STOCK switch.
    assert manager.config["cpu_max_percent"] == 100.0


def test_saved_limit_still_lowers_the_cap(monkeypatch):
    manager, written, _activated = _prepare(monkeypatch)
    monkeypatch.setattr(hardware_module, "_hotspot_guard_active", lambda: False)
    manager.config = {"gpu_watts": None, "cpu_max_percent": 30.0, "cpu_boost": True}

    manager.apply_saved(cpu_cap_percent=65)

    assert (hardware_module.PROCTHROTTLEMAX, 30) in written
