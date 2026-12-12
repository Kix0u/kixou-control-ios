"""Offline tests for the QoS limiter (policy scripts and bandwidth split)."""

from __future__ import annotations

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.qos_limiter as ql
from core.qos_limiter import QosLimiter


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
def limiter(monkeypatch):
    monkeypatch.setattr(ql, "kixou_state_store", FakeState())
    return QosLimiter()


def test_unknown_preset_falls_back_to_uncapped(limiter, monkeypatch):
    runs = []
    monkeypatch.setattr(ql.subprocess, "run", lambda *a, **k: runs.append(a))

    assert limiter.set_background_throttle_cap("bogus") is True
    assert limiter.current_cap_preset == "uncapped"
    # Only the cleanup command runs; no throttle policy is created.
    assert len(runs) == 1


def test_known_preset_creates_throttle_policies(limiter, monkeypatch):
    runs = []
    monkeypatch.setattr(ql.subprocess, "run", lambda *a, **k: runs.append(a))

    assert limiter.set_background_throttle_cap("5mbps") is True
    assert limiter.current_cap_preset == "5mbps"
    assert len(runs) == 2
    script = runs[1][0][-1]
    assert "New-NetQosPolicy" in script
    assert "5000000" in script


def test_qos_priority_toggle(limiter, monkeypatch):
    runs = []
    monkeypatch.setattr(ql.subprocess, "run", lambda *a, **k: runs.append(a))

    assert limiter.set_qos_hotspot_priority(True) is True
    assert limiter.qos_enabled is True
    assert "DSCPAction 46" in runs[0][0][-1]

    assert limiter.set_qos_hotspot_priority(False) is True
    assert limiter.qos_enabled is False


def test_pause_windows_updates_stops_and_starts(limiter, monkeypatch):
    runs = []
    monkeypatch.setattr(ql.subprocess, "run", lambda *a, **k: runs.append(a))

    limiter.set_pause_windows_updates(True)
    commands = [r[0] for r in runs]
    assert ["net", "stop", "DoSvc"] in commands
    assert ["net", "stop", "BITS"] in commands

    runs.clear()
    limiter.set_pause_windows_updates(False)
    commands = [r[0] for r in runs]
    assert ["net", "start", "DoSvc"] in commands
    assert ["net", "start", "BITS"] in commands


def test_bandwidth_split_reports_hotspot_traffic(limiter, monkeypatch):
    class Stats:
        def __init__(self, recv: int, sent: int) -> None:
            self.bytes_recv = recv
            self.bytes_sent = sent

    counters = {"Wi-Fi Direct": Stats(0, 0), "Realtek 2.5GbE": Stats(0, 0)}
    monkeypatch.setattr(ql.psutil, "net_io_counters", lambda pernic=True: counters)
    limiter._last_net_check = ql.time.time() - 1.0
    limiter._last_net_io = {"Wi-Fi Direct": 0, "Realtek 2.5GbE": 0}

    counters["Wi-Fi Direct"] = Stats(1_000_000, 0)
    split = limiter.get_bandwidth_split()

    assert split["hotspot_mbps"] > 0
    assert split["total_wan_mbps"] >= 0
    assert split["cap_preset"] == limiter.current_cap_preset
