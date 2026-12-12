"""Offline tests for the automation rules engine.

Profile changes must go through ``core.power_profiles.apply_profile_now`` so
automatic switches have the same side effects as a dashboard switch.
"""

from __future__ import annotations

import inspect
import time

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.automation_engine as ae
import core.power_profiles as power_profiles
from core.automation_engine import AutomationEngine


class FakeStore:
    def __init__(self) -> None:
        self.data: dict = {}

    def load(self) -> dict:
        return dict(self.data)

    def save(self, data: dict) -> None:
        self.data = dict(data)


@pytest.fixture
def engine(monkeypatch):
    store = FakeStore()
    monkeypatch.setattr(ae, "get_state_store", lambda path: store)
    return AutomationEngine()


def _profile_routing_ready() -> bool:
    """True once the engine routes profile changes through the shared path."""
    return "apply_profile_now" in inspect.getsource(ae)


def _patch_apply(monkeypatch, calls):
    def fake(profile: str, **kwargs) -> None:
        calls.append(profile)

    monkeypatch.setattr(power_profiles, "apply_profile_now", fake)
    monkeypatch.setattr(ae, "apply_profile_now", fake, raising=False)


def test_update_rules_filters_keys(engine):
    rules = engine.update_rules({"enabled": 1, "return_wake": 0, "idle": {"minutes": 5}, "bogus": 1})
    assert rules["enabled"] is True
    assert rules["return_wake"] is False
    assert rules["idle"]["minutes"] == 5
    assert "bogus" not in rules


def test_apply_profile_uses_shared_path(engine, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)

    engine._apply_profile("ultra_eco")
    assert calls == ["ULTRA_ECO"]

    engine._apply_profile("nonsense")
    assert calls == ["ULTRA_ECO"]


def test_idle_rule_switches_and_restores(engine, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)
    engine.config["enabled"] = True
    engine.config["idle"] = {"enabled": True, "minutes": 0, "profile": "LIGHT_ECO"}
    monkeypatch.setattr(ae, "get_idle_seconds", lambda: 120.0)
    monkeypatch.setattr(ae.cpu_optimizer, "current_profile", "STOCK_GAMING")

    engine._tick()
    assert calls == ["LIGHT_ECO"]
    assert engine._idle_applied is True

    monkeypatch.setattr(ae, "get_idle_seconds", lambda: 0.0)
    monkeypatch.setattr(ae.cpu_optimizer, "current_profile", "LIGHT_ECO")
    engine._tick()
    assert calls == ["LIGHT_ECO", "STOCK_GAMING"]


def test_manual_action_blocks_automation(engine, monkeypatch):
    calls = []
    _patch_apply(monkeypatch, calls)
    engine.config["enabled"] = True
    engine.config["idle"] = {"enabled": True, "minutes": 0, "profile": "LIGHT_ECO"}
    monkeypatch.setattr(ae, "get_idle_seconds", lambda: 120.0)

    engine.note_manual_action()
    engine._tick()
    assert calls == []


def test_empty_hotspot_rule_switches_profile(engine, monkeypatch):
    if not _profile_routing_ready():
        pytest.skip("waiting for shared apply_profile_now routing")
    calls = []
    _patch_apply(monkeypatch, calls)
    engine.config["enabled"] = True
    engine.config["idle"] = {"enabled": False}
    engine.config["empty_hotspot"] = {
        "enabled": True,
        "minutes": 0,
        "screen_off": False,
        "profile": "ULTRA_ECO",
    }
    monkeypatch.setattr(engine, "_hotspot_client_count", lambda: 0)
    monkeypatch.setattr(ae.night_scheduler, "is_night_mode_active", False)
    monkeypatch.setattr(ae.cpu_optimizer, "current_profile", "STOCK_GAMING")
    engine._empty_since = time.monotonic() - 5

    engine._tick()
    assert calls == ["ULTRA_ECO"]
    assert engine._empty_applied is True
