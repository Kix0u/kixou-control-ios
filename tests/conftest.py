"""Shared test guards.

Profile switches now touch real hardware (service stop, monitor refresh,
brightness, disk timeout). Tests must never change the machine they run on, so
the singleton side effects are replaced by no-ops for every test. Tests that
check the routing override these patches with their own recorder.
"""

from __future__ import annotations

import pytest


@pytest.fixture(autouse=True)
def _no_real_profile_side_effects(monkeypatch):
    import core.power_profiles as power_profiles
    import core.system_shedder as system_shedder

    monkeypatch.setattr(
        system_shedder.system_shedder,
        "shed_services_and_bloat",
        lambda: {"status": "ok", "stopped_services": [], "suspended_processes": []},
    )
    monkeypatch.setattr(
        system_shedder.system_shedder,
        "restore_services_and_bloat",
        lambda: {"status": "ok", "restarted_services": [], "resumed_pids": []},
    )
    monkeypatch.setattr(power_profiles.peripheral_manager, "enable_eco_extras", lambda: None)
    monkeypatch.setattr(power_profiles.peripheral_manager, "disable_eco_extras", lambda: None)
