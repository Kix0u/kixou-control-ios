"""Offline tests for the per-thread WMI connection cache."""

from __future__ import annotations

import sys
import threading

import core.win_wmi as ww


class FakeWMI:
    calls: list = []

    def __init__(self, namespace=None):
        FakeWMI.calls.append(namespace)


def _install_fake_wmi(monkeypatch):
    FakeWMI.calls = []
    monkeypatch.setitem(sys.modules, "wmi", type("FakeModule", (), {"WMI": FakeWMI}))
    ww.reset_wmi_cache()


def test_get_wmi_caches_per_namespace(monkeypatch):
    _install_fake_wmi(monkeypatch)

    first = ww.get_wmi()
    second = ww.get_wmi()
    assert first is second
    assert FakeWMI.calls == [None]

    other = ww.get_wmi("root/wmi")
    assert other is not first
    assert FakeWMI.calls == [None, "root/wmi"]


def test_reset_wmi_cache_forces_new_connection(monkeypatch):
    _install_fake_wmi(monkeypatch)

    first = ww.get_wmi()
    ww.reset_wmi_cache()
    second = ww.get_wmi()

    assert first is not second
    assert len(FakeWMI.calls) == 2


def test_connections_are_per_thread(monkeypatch):
    _install_fake_wmi(monkeypatch)
    main_connection = ww.get_wmi()
    result = {}

    def worker():
        result["connection"] = ww.get_wmi()

    thread = threading.Thread(target=worker)
    thread.start()
    thread.join()

    assert result["connection"] is not main_connection
