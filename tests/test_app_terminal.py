"""Offline tests for the app launcher and web terminal."""

from __future__ import annotations

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.app_terminal as at
from core.app_terminal import AppTerminalManager


@pytest.fixture
def manager(monkeypatch, tmp_path):
    monkeypatch.setattr(at, "CUSTOM_APPS_FILE", tmp_path / "custom_apps.json")
    return AppTerminalManager()


def test_custom_app_lifecycle(manager):
    app = manager.add_custom_app("Test", r"C:\Tools\test.exe")

    assert app["id"].startswith("custom_")
    assert any(item["id"] == app["id"] for item in manager.custom_apps)
    assert manager.delete_custom_app(app["id"]) is True
    assert all(item["id"] != app["id"] for item in manager.custom_apps)


def test_empty_command_is_a_noop(manager):
    result = manager.execute_terminal_command("   ")

    assert result["output"] == ""
    assert result["returncode"] == 0


def test_cd_changes_working_directory(manager, tmp_path):
    result = manager.execute_terminal_command(f'cd "{tmp_path}"')

    assert result["returncode"] == 0
    assert manager.current_working_dir == str(tmp_path.resolve())


def test_cd_missing_directory_fails(manager):
    result = manager.execute_terminal_command("cd Z:\\does\\not\\exist")

    assert result["returncode"] == 1
    assert "not found" in result["output"].lower()


def test_execute_command_captures_output(manager, monkeypatch):
    class FakeProc:
        returncode = 0

        def communicate(self, timeout=None):
            return ("hello", "")

        def kill(self):
            pass

    monkeypatch.setattr(at.subprocess, "Popen", lambda *a, **k: FakeProc())

    result = manager.execute_terminal_command("echo hello")

    assert result["output"] == "hello"
    assert result["returncode"] == 0


def test_execute_command_timeout_kills_process(manager, monkeypatch):
    class FakeProc:
        returncode = -1

        def __init__(self):
            self.killed = False

        def communicate(self, timeout=None):
            if not self.killed:
                raise at.subprocess.TimeoutExpired("cmd", timeout)
            return ("", "")

        def kill(self):
            self.killed = True

    proc = FakeProc()
    monkeypatch.setattr(at.subprocess, "Popen", lambda *a, **k: proc)

    result = manager.execute_terminal_command("sleep", timeout_sec=1)

    assert proc.killed is True
    assert "timed out" in result["output"]


def test_launch_unknown_app_returns_false(manager):
    assert manager.launch_app("does-not-exist") is False


def test_app_status_matches_running_processes(manager, monkeypatch):
    class Memory:
        rss = 10 * 1024 * 1024

    class Proc:
        def __init__(self, pid, name):
            self.info = {"pid": pid, "name": name, "memory_info": Memory()}

    monkeypatch.setattr(at.psutil, "process_iter", lambda attrs=None: [Proc(1, "Spotify.exe")])

    status = manager.get_all_apps_status()
    spotify = next(item for item in status if item["id"] == "spotify")

    assert spotify["is_running"] is True
    assert spotify["ram_mb"] == 10.0
