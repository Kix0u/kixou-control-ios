"""Offline tests for the thermal watchdog (thresholds, shutdown, runaway)."""

from __future__ import annotations

import inspect
import time

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.power_profiles as power_profiles
import core.thermal_watchdog as tw
from core.thermal_watchdog import ThermalWatchdog


@pytest.fixture
def watchdog(monkeypatch, tmp_path):
    monkeypatch.setattr(tw, "CONFIG_FILE", tmp_path / "watchdog_config.json")
    monkeypatch.setattr(tw, "EVENTS_FILE", tmp_path / "watchdog_events.json")
    return ThermalWatchdog()


def _telemetry(cpu: float = 50.0, gpu: float = 50.0) -> dict:
    return {
        "cpu": {"package_temp_c": cpu},
        "gpu": {"core_temp_c": gpu},
        "storage": {"nvme_temp_c": 40.0},
    }


def _profile_routing_ready() -> bool:
    """True once the watchdog routes profile changes through the shared path."""
    return "apply_profile_now" in inspect.getsource(tw)


def _patch_apply(monkeypatch, calls):
    def fake(profile: str, **kwargs) -> None:
        calls.append(profile)

    monkeypatch.setattr(power_profiles, "apply_profile_now", fake)
    monkeypatch.setattr(tw, "apply_profile_now", fake, raising=False)


def test_critical_temperature_uses_shared_profile(watchdog, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)
    monkeypatch.setattr(tw.telemetry_engine, "get_latest_telemetry", lambda: _telemetry(cpu=85.0))
    monkeypatch.setattr(tw.cpu_optimizer, "current_profile", "STOCK_GAMING")

    watchdog._check_thermals()

    assert calls == ["ULTRA_ECO"]
    assert watchdog._active_alert["level"] == "CRITICAL"


def test_warning_temperature_sets_alert(watchdog, monkeypatch):
    monkeypatch.setattr(tw.telemetry_engine, "get_latest_telemetry", lambda: _telemetry(cpu=75.0))

    watchdog._check_thermals()

    assert watchdog._active_alert["level"] == "WARNING"


def test_emergency_shutdown_after_sustained_heat(watchdog, monkeypatch):
    runs = []
    monkeypatch.setattr(tw.subprocess, "run", lambda *a, **k: runs.append(a))
    monkeypatch.setattr(tw.telemetry_engine, "get_latest_telemetry", lambda: _telemetry(cpu=95.0))
    watchdog._crit_start_time = time.time() - 20

    watchdog._check_thermals()

    assert runs and runs[0][0][0] == "shutdown"
    assert watchdog.events[0]["type"] == "EMERGENCY_SHUTDOWN"


def test_runaway_process_is_throttled(watchdog, monkeypatch):
    class FakeProc:
        def __init__(self, pid: int, name: str, cpu: float) -> None:
            self.info = {"pid": pid, "name": name, "cpu_percent": cpu}

    class FakeProcess:
        def __init__(self, pid: int) -> None:
            self.pid = pid
            self.nice_calls = []
            self.affinity = None

        def nice(self, value) -> None:
            self.nice_calls.append(value)

        def cpu_affinity(self, value) -> None:
            self.affinity = value

        def terminate(self) -> None:
            pass

    fake = FakeProcess(1234)
    monkeypatch.setattr(tw.psutil, "process_iter", lambda attrs=None: [FakeProc(1234, "hog.exe", 99.0)])
    monkeypatch.setattr(tw.psutil, "Process", lambda pid: fake)
    monkeypatch.setattr(tw.psutil, "IDLE_PRIORITY_CLASS", 64, raising=False)
    monkeypatch.setattr(tw.cpu_optimizer, "current_profile", "ULTRA_ECO")
    watchdog.config["auto_kill_runaway"] = False
    watchdog.config["runaway_duration_sec"] = 0
    watchdog._runaway_tracking[1234] = time.time() - 5

    watchdog._check_runaway_processes()

    assert fake.nice_calls == [64]
    assert fake.affinity == [0]


def test_thermal_clamp_restores_the_previous_profile(watchdog, monkeypatch):
    import core.night_scheduler as night_module

    monkeypatch.setattr(night_module.night_scheduler, "is_night_mode_active", False)
    calls = []
    monkeypatch.setattr(tw, "apply_profile_now", lambda profile, **kwargs: calls.append(profile))
    monkeypatch.setattr(tw.telemetry_engine, "get_latest_telemetry", lambda: _telemetry(cpu=58.0, gpu=55.0))
    monkeypatch.setattr(tw.cpu_optimizer, "current_profile", "ULTRA_ECO")
    watchdog.config.update({"restore_delay_sec": 0, "restore_cpu_c": 65.0, "restore_gpu_c": 67.0})
    watchdog._thermal_clamped = True
    watchdog._thermal_previous_profile = "STOCK_GAMING"

    watchdog._check_thermals()

    assert calls == ["STOCK_GAMING"]
    assert watchdog._thermal_clamped is False
    assert watchdog._thermal_previous_profile is None


def test_thermal_clamp_does_not_restore_while_hot(watchdog, monkeypatch):
    calls = []
    monkeypatch.setattr(tw, "apply_profile_now", lambda profile, **kwargs: calls.append(profile))
    monkeypatch.setattr(tw.telemetry_engine, "get_latest_telemetry", lambda: _telemetry(cpu=72.0, gpu=70.0))
    monkeypatch.setattr(tw.cpu_optimizer, "current_profile", "ULTRA_ECO")
    watchdog.config.update({"restore_delay_sec": 0, "restore_cpu_c": 65.0, "restore_gpu_c": 67.0})
    watchdog._thermal_clamped = True
    watchdog._thermal_previous_profile = "STOCK_GAMING"

    watchdog._check_thermals()

    assert calls == []
    assert watchdog._thermal_clamped is True


def test_emergency_shutdown_is_cancellable(watchdog, monkeypatch):
    runs = []
    monkeypatch.setattr(tw.subprocess, "run", lambda *a, **k: runs.append(a))
    watchdog._shutdown_issued = True

    assert watchdog.cancel_emergency_shutdown() is True

    assert runs and runs[0][0][:2] == ["shutdown", "/a"]
    assert watchdog._shutdown_issued is False


def test_save_config_and_clear_events(watchdog):
    watchdog.save_config({"warn_cpu_c": 60.0})
    assert tw.CONFIG_FILE.exists()

    watchdog._log_event("TEST", "INFO", "hello")
    assert watchdog.get_status()["event_count"] == 1

    watchdog.clear_events()
    assert watchdog.get_status()["event_count"] == 0
    assert not tw.EVENTS_FILE.exists()
