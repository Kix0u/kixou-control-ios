"""Offline tests for the psutil-based Windows service helpers."""

from __future__ import annotations

import pytest

import sys

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.win_services as ws


class FakeService:
    def __init__(self, status: str) -> None:
        self._status = status
        self.stopped = False

    def status(self) -> str:
        return self._status

    def stop(self) -> None:
        self.stopped = True


def test_is_running(monkeypatch):
    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: FakeService("running"))
    assert ws.is_running("X") is True

    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: FakeService("stopped"))
    assert ws.is_running("X") is False


def test_is_running_handles_query_errors(monkeypatch):
    def boom(name):
        raise RuntimeError("nope")

    monkeypatch.setattr(ws.psutil, "win_service_get", boom)
    assert ws.is_running("X") is False


def test_stop_service(monkeypatch):
    service = FakeService("running")
    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: service)
    assert ws.stop_service("X") is True
    assert service.stopped is True

    stopped = FakeService("stopped")
    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: stopped)
    assert ws.stop_service("X") is False


def test_ensure_running_when_already_running(monkeypatch):
    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: FakeService("running"))
    assert ws.ensure_running("X") is True


def test_ensure_running_starts_stopped_service(monkeypatch):
    calls = []

    class FakeWin32:
        @staticmethod
        def StartService(name):
            calls.append(name)

    monkeypatch.setitem(sys.modules, "win32serviceutil", FakeWin32)
    monkeypatch.setattr(ws.psutil, "win_service_get", lambda name: FakeService("stopped"))

    assert ws.ensure_running("X") is True
    assert calls == ["X"]


def test_ensure_many_returns_running_services(monkeypatch):
    monkeypatch.setattr(ws, "ensure_running", lambda name: name != "bad")
    assert ws.ensure_many(["a", "bad", "b"]) == ["a", "b"]
