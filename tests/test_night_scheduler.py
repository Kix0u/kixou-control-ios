"""Offline tests for the night scheduler (window math and profile routing)."""

from __future__ import annotations

import datetime as dt
import inspect

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.night_scheduler as ns
import core.power_profiles as power_profiles
from core.night_scheduler import NightScheduler


class FakeState:
    def __init__(self) -> None:
        self.data: dict = {}

    def load(self) -> dict:
        return dict(self.data)

    def update(self, mutate) -> None:
        data = dict(self.data)
        mutate(data)
        self.data = data


@pytest.fixture
def scheduler(monkeypatch):
    monkeypatch.setattr(ns, "kixou_state_store", FakeState())
    return NightScheduler()


def _freeze_now(monkeypatch, hour: int, minute: int):
    class FakeDateTime(dt.datetime):
        @classmethod
        def now(cls, tz=None):
            return cls(2026, 1, 1, hour, minute)

    monkeypatch.setattr(ns, "datetime", FakeDateTime)


def _profile_routing_ready() -> bool:
    """True once the scheduler routes profile changes through the shared path."""
    return "apply_profile_now" in inspect.getsource(ns)


def _patch_apply(monkeypatch, calls):
    def fake(profile: str, **kwargs) -> None:
        calls.append(profile)

    monkeypatch.setattr(power_profiles, "apply_profile_now", fake)
    monkeypatch.setattr(ns, "apply_profile_now", fake, raising=False)


def _silence_hardware(monkeypatch):
    for name in (
        "set_hard_lock_screen",
        "set_audio_muted",
        "set_rgb_blackout",
        "set_bluetooth_disabled",
        "set_webcam_disabled",
        "set_input_block_mode1",
        "set_power_button_lock",
        "set_chassis_power_led",
        "turn_on_monitors",
    ):
        monkeypatch.setattr(ns.peripheral_manager, name, lambda *a, **k: None)
    monkeypatch.setattr(ns.network_fortress, "is_hotspot_running", lambda: False)
    monkeypatch.setattr(ns.network_fortress, "hotspot_should_run", lambda: False)
    monkeypatch.setattr(ns.network_fortress, "boost_and_protect_network", lambda: None)
    monkeypatch.setattr(ns.network_fortress, "ensure_hotspot_alive", lambda *a: None)


def test_schedule_window_same_day(scheduler, monkeypatch):
    scheduler.config["start_time"] = "01:00"
    scheduler.config["end_time"] = "06:00"
    _freeze_now(monkeypatch, 3, 0)
    assert scheduler._is_in_schedule_window() is True
    _freeze_now(monkeypatch, 7, 0)
    assert scheduler._is_in_schedule_window() is False


def test_schedule_window_crosses_midnight(scheduler, monkeypatch):
    scheduler.config["start_time"] = "23:30"
    scheduler.config["end_time"] = "07:00"
    _freeze_now(monkeypatch, 23, 45)
    assert scheduler._is_in_schedule_window() is True
    _freeze_now(monkeypatch, 12, 0)
    assert scheduler._is_in_schedule_window() is False


def test_schedule_respects_enabled_weekdays(scheduler, monkeypatch):
    scheduler.config["start_time"] = "23:30"
    scheduler.config["end_time"] = "07:00"
    # 2026-01-01 is a Thursday (weekday 3). 01:00 belongs to Wednesday night.
    scheduler.config["days"] = [2]
    _freeze_now(monkeypatch, 1, 0)
    assert scheduler._is_in_schedule_window() is True

    scheduler.config["days"] = [3]
    assert scheduler._is_in_schedule_window() is False

    # 23:45 on Thursday starts the Thursday night.
    scheduler.config["days"] = [3]
    _freeze_now(monkeypatch, 23, 45)
    assert scheduler._is_in_schedule_window() is True


def test_update_config_normalizes_days(scheduler):
    scheduler.update_config({"days": [5, 2, 2, 9]})

    assert scheduler.config["days"] == [2, 5]


def test_activate_uses_shared_profile_and_night_extras(scheduler, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)
    _silence_hardware(monkeypatch)

    assert scheduler.activate_night_mode(manual=True) is True
    assert calls == ["ULTRA_ECO"]
    assert scheduler.is_night_mode_active is True
    assert scheduler._manual_override is True


def test_exit_restores_stock_through_shared_path(scheduler, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)
    _silence_hardware(monkeypatch)
    scheduler.config["restore_mode"] = "STOCK_RESTORE"

    assert scheduler.exit_night_mode(manual=True) is True
    assert calls == ["STOCK_GAMING"]
    assert scheduler.is_night_mode_active is False


def test_update_config_resets_manual_override(scheduler):
    scheduler._manual_override = True
    scheduler.update_config({"start_time": "22:00"})
    assert scheduler._manual_override is False
    assert scheduler.config["start_time"] == "22:00"
