"""Offline tests for the alert hub (config, channels, edge-triggered watches)."""

from __future__ import annotations

import pytest

# ``core.alert_hub`` imports the APNs pusher, which needs ``cryptography``.
pytest.importorskip("cryptography", reason="runtime dependency, not installed in the Linux job")

import core.alert_hub as alert_hub_module
from core.alert_hub import AlertHub


class FakeStore:
    def __init__(self) -> None:
        self.data: dict = {}

    def load(self) -> dict:
        return dict(self.data)

    def save(self, data: dict) -> None:
        self.data = dict(data)


@pytest.fixture
def hub(monkeypatch):
    store = FakeStore()
    monkeypatch.setattr(alert_hub_module, "get_state_store", lambda path: store)
    monkeypatch.setattr(alert_hub_module, "atomic_read_json", lambda path, default=None: [])
    monkeypatch.setattr(alert_hub_module, "atomic_write_json", lambda path, data: None)
    return AlertHub()


def test_update_config_filters_keys_and_coerces(hub):
    cfg = hub.update_config(
        {
            "enabled": 1,
            "telegram_token": "  abc  ",
            "discord_webhook": " https://hook ",
            "unknown": "ignored",
            "events": {"thermal": 0, "boot": 1},
        }
    )
    assert cfg["enabled"] is True
    assert cfg["telegram_token"] == "abc"
    assert cfg["discord_webhook"] == "https://hook"
    assert "unknown" not in cfg
    assert cfg["events"]["thermal"] is False
    assert cfg["events"]["boot"] is True


def test_send_event_disabled_muted_and_cooldown(hub, monkeypatch):
    hub.config["enabled"] = False
    assert hub.send_event("thermal", "t", "m")["status"] == "disabled"

    hub.config["enabled"] = True
    hub.config["events"]["thermal"] = False
    assert hub.send_event("thermal", "t", "m")["status"] == "muted"

    hub.config["events"]["thermal"] = True
    monkeypatch.setattr(hub, "_send_channels", lambda title, message: {"telegram": True})
    monkeypatch.setattr(hub, "_send_push", lambda title, message, url="/": False)
    monkeypatch.setattr(alert_hub_module.apns, "send_alert", lambda *a, **k: {"sent": 0})

    assert hub.send_event("thermal", "t", "m")["status"] == "sent"
    assert hub.send_event("thermal", "t", "m")["status"] == "cooldown"


def test_subscribe_dedupes_and_unsubscribe(hub):
    assert hub.subscribe({})["status"] == "error"
    assert hub.subscribe({"endpoint": "https://push/1"})["subscriptions"] == 1
    assert hub.subscribe({"endpoint": "https://push/1", "keys": {}})["subscriptions"] == 1
    assert hub.unsubscribe("https://push/1")["subscriptions"] == 0


def test_check_thermal_is_edge_triggered(hub, monkeypatch):
    # The telemetry snapshot it reads needs psutil, absent from the Linux job.
    pytest.importorskip("psutil")
    sent = []
    monkeypatch.setattr(hub, "send_event", lambda *a, **k: sent.append(a))

    import core.thermal_watchdog as tw

    monkeypatch.setattr(tw.thermal_watchdog, "_active_alert", {"level": "CRITICAL", "message": "hot"})
    hub._check_thermal()
    hub._check_thermal()

    assert len(sent) == 1
    assert sent[0][0] == "thermal"


def test_check_hotspot_detects_loss_and_recovery(hub, monkeypatch):
    pytest.importorskip("psutil")
    sent = []
    monkeypatch.setattr(hub, "send_event", lambda *a, **k: sent.append(a))

    import psutil

    monkeypatch.setattr(psutil, "net_if_addrs", lambda: {})
    hub._hotspot_present = True
    hub._check_hotspot()
    assert sent and sent[0][0] == "hotspot"
    assert hub._hotspot_present is False

    class Addr:
        family = 2
        address = "192.168.137.1"

    monkeypatch.setattr(psutil, "net_if_addrs", lambda: {"hotspot": [Addr()]})
    hub._check_hotspot()
    assert len(sent) == 2
    assert hub._hotspot_present is True
