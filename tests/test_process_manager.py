"""Tests for the process manager API helpers."""

from __future__ import annotations

import contextlib
import sys
import time
import types

import pytest

if sys.platform != "win32":
    pytest.skip("The dashboard process manager imports Windows-only modules.", allow_module_level=True)

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

from ui.routers import system  # noqa: E402


class _FakeProcess:
    def __init__(self, pid: int, name: str, cpu: float, rss_mb: float, threads: int = 4):
        self.pid = pid
        self.info = {"pid": pid, "name": name, "status": "running"}
        self._cpu = cpu
        self._rss_mb = rss_mb
        self._threads = threads

    def oneshot(self):
        return contextlib.nullcontext()

    def cpu_percent(self, interval=None):  # noqa: ARG002
        return self._cpu

    def memory_info(self):
        return types.SimpleNamespace(rss=self._rss_mb * 1024 * 1024)

    def num_threads(self):
        return self._threads

    def create_time(self):
        return time.time() - 100


def test_top_processes_merges_gpu_and_filters_windows(monkeypatch):
    processes = [
        _FakeProcess(10, "game.exe", 5.0, 200.0),
        _FakeProcess(20, "service.exe", 20.0, 50.0),
    ]
    monkeypatch.setattr(system.psutil, "process_iter", lambda attrs: processes)  # noqa: ARG005
    monkeypatch.setattr(
        system,
        "sample_process_gpu",
        lambda: {10: {"gpu_percent": 80.0, "vram_mb": 2048.0, "shared_gpu_mb": 0.0}},
    )
    monkeypatch.setattr(system, "visible_window_pids", lambda: {10})

    rows = system._get_top_processes(10)

    assert rows[0]["name"] == "game.exe"
    assert rows[0]["gpu_percent"] == 80.0
    assert rows[0]["vram_mb"] == 2048.0
    assert rows[0]["has_window"] is True
    assert rows[1]["has_window"] is False

    apps = system._get_top_processes(10, apps_only=True)
    assert [row["name"] for row in apps] == ["game.exe"]


def test_system_usage_falls_back_to_psutil(monkeypatch):
    gigabyte = 1024 * 1024 * 1024
    monkeypatch.setattr(system.telemetry_engine, "get_latest_telemetry", lambda: {})
    monkeypatch.setattr(
        system.psutil,
        "virtual_memory",
        lambda: types.SimpleNamespace(total=16 * gigabyte, available=8 * gigabyte, percent=50.0),
    )
    monkeypatch.setattr(system.psutil, "cpu_percent", lambda interval=None: 12.5)  # noqa: ARG005
    monkeypatch.setattr(system.psutil, "cpu_count", lambda logical=True: 24 if logical else 12)
    monkeypatch.setattr(system.psutil, "pids", lambda: [1, 2, 3])

    usage = system._get_system_usage()

    assert usage["memory"]["percent"] == 50.0
    assert usage["memory"]["total_mb"] == 16384.0
    assert usage["memory"]["used_mb"] == 8192.0
    assert usage["cpu"]["percent"] == 12.5
    assert usage["cpu"]["threads"] == 24
    assert usage["cpu"]["physical_cores"] == 12
    assert usage["process_count"] == 3
