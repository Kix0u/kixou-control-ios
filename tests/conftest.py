"""Shared test guards.

Profile switches now touch real hardware (service stop, monitor refresh,
brightness, disk timeout). Tests must never change the machine they run on, so
the singleton side effects are replaced by no-ops for every test. Tests that
check the routing override these patches with their own recorder.
"""

from __future__ import annotations

import importlib

import pytest


@pytest.fixture(autouse=True)
def _isolate_runtime_state(tmp_path, monkeypatch):
    """Keep the runtime state files of the real machine out of the test run.

    Profile changes, meter settings, regulator state and per-app energy all
    persist to JSON files next to the code. Without this guard, a route test
    would write fake hardware values into the repository (an audit line with a
    test profile, a plug pointed at 127.0.0.1, and so on).
    """
    state = tmp_path / "state"
    state.mkdir(exist_ok=True)
    # Imported one by one: the Linux CI job has neither ``psutil`` nor the
    # Windows modules, and a missing runtime dependency must skip its own
    # tests, not break every other test through this fixture.
    targets = (
        ("core.audit_log", "LOG_FILE", "audit_log.jsonl"),
        ("core.app_energy", "STATE_FILE", "app_energy.json"),
        ("core.power_meter", "CONFIG_FILE", "power_meter_config.json"),
        ("core.power_target", "CONFIG_FILE", "power_target.json"),
        ("core.pc_tweaks", "STATE_FILE", "tweaks_state.json"),
    )
    for module_name, attribute, filename in targets:
        try:
            module = importlib.import_module(module_name)
        except ImportError:
            continue
        monkeypatch.setattr(module, attribute, state / filename)


@pytest.fixture(autouse=True)
def _no_real_profile_side_effects(monkeypatch):
    try:
        import core.power_profiles as power_profiles
        import core.system_shedder as system_shedder
    except ImportError:
        # The Linux CI job installs neither ``psutil`` nor the Windows modules,
        # and every test that would reach these engines skips itself. Returning
        # here keeps the pure tests (state store, share links) running instead of
        # erroring on every single test through this autouse fixture.
        return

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
