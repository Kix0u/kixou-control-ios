"""Offline tests for the volatile service and process shedder."""

from __future__ import annotations

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.system_shedder as ss
from core.system_shedder import SystemShedder


def test_shed_stops_services_and_suspends_processes(monkeypatch):
    shedder = SystemShedder()
    monkeypatch.setattr(ss.win_services, "stop_service", lambda name: name == "WSearch")

    class Proc:
        def __init__(self, pid, name):
            self.info = {"pid": pid, "name": name}

    class FakeProcess:
        def __init__(self, pid):
            self.pid = pid
            self.suspended = False

        def suspend(self):
            self.suspended = True

    fake = FakeProcess(4321)
    monkeypatch.setattr(ss.psutil, "process_iter", lambda attrs=None: [Proc(4321, "widgets.exe")])
    monkeypatch.setattr(ss.psutil, "Process", lambda pid: fake)

    result = shedder.shed_services_and_bloat()

    assert result["stopped_services"] == ["WSearch"]
    assert result["suspended_processes"] == ["widgets.exe"]
    assert "WSearch" in shedder.stopped_services
    assert 4321 in shedder.suspended_pids
    assert fake.suspended is True


def test_restore_resumes_processes_and_restarts_services(monkeypatch):
    shedder = SystemShedder()
    shedder.stopped_services = {"WSearch"}
    shedder.suspended_pids = {4321}
    monkeypatch.setattr(ss.win_services, "ensure_running", lambda name: True)

    class FakeProcess:
        def __init__(self, pid):
            self.pid = pid
            self.resumed = False

        def resume(self):
            self.resumed = True

    fake = FakeProcess(4321)
    monkeypatch.setattr(ss.psutil, "Process", lambda pid: fake)

    result = shedder.restore_services_and_bloat()

    assert result["restarted_services"] == ["WSearch"]
    assert result["resumed_pids"] == [4321]
    assert fake.resumed is True
    assert shedder.stopped_services == set()
    assert shedder.suspended_pids == set()
