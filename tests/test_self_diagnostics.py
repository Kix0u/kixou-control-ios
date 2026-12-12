"""Offline tests for the self-diagnostics report and boot checks."""

from __future__ import annotations

import json

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.self_diagnostics as sd
from core.self_diagnostics import SelfDiagnostics

SUITES = (
    "verify_cpu_power_plan",
    "verify_gpu_nvml",
    "verify_peripherals_and_display",
    "verify_boot_orchestrator",
    "verify_network_hotspot",
)


def _stub_suites(monkeypatch, diag, statuses):
    for name in SUITES:
        status = statuses.get(name, "PASSED")
        monkeypatch.setattr(diag, name, lambda status=status: {"status": status, "details": []})


def test_run_all_verdict_passed(monkeypatch):
    diag = SelfDiagnostics()
    monkeypatch.setattr(diag, "is_admin", lambda: True)
    _stub_suites(monkeypatch, diag, {})

    report = diag.run_all()

    assert report["verdict"] == "PASSED"
    assert report["is_admin"] is True
    assert set(report["suites"]) == {
        "cpu_power",
        "gpu_nvml",
        "peripherals",
        "boot_orchestrator",
        "network_hotspot",
    }


def test_run_all_verdict_warning_then_failed(monkeypatch):
    diag = SelfDiagnostics()
    monkeypatch.setattr(diag, "is_admin", lambda: False)
    _stub_suites(monkeypatch, diag, {"verify_gpu_nvml": "WARNING"})
    assert diag.run_all()["verdict"] == "WARNING"

    _stub_suites(monkeypatch, diag, {"verify_network_hotspot": "FAILED"})
    assert diag.run_all()["verdict"] == "FAILED"


def test_boot_orchestrator_detects_restore_files(monkeypatch, tmp_path):
    restore_commands = (
        "Get-PnpDevice Enable-PnpDevice powercfg /setactive "
        "nvidia-smi -rgc nvidia-smi -rmc TetheringOperationalState "
        "emergency_restore.ps1 "
    )
    (tmp_path / "emergency_restore.bat").write_text(restore_commands * 4, encoding="utf-8")
    (tmp_path / "emergency_restore.ps1").write_text(restore_commands, encoding="utf-8")
    (tmp_path / "state_backup.json").write_text(
        json.dumps({"boot_mode": "STOCK", "original_power_scheme_guid": "abc12345"}),
        encoding="utf-8",
    )

    class Result:
        returncode = 0
        stdout = ""
        stderr = ""

    monkeypatch.setattr(sd, "BASE_DIR", tmp_path)
    monkeypatch.setattr(sd.subprocess, "run", lambda *a, **k: Result())

    result = SelfDiagnostics().verify_boot_orchestrator()

    names = [detail["name"] for detail in result["details"]]
    assert "emergency_restore (bat + ps1)" in names
    assert "state_backup.json" in names
    assert result["status"] == "PASSED"


def test_boot_orchestrator_flags_missing_restore(monkeypatch, tmp_path):
    monkeypatch.setattr(sd, "BASE_DIR", tmp_path)
    monkeypatch.setattr(sd.subprocess, "run", lambda *a, **k: None)

    result = SelfDiagnostics().verify_boot_orchestrator()

    assert result["status"] == "FAILED"
    assert any(detail["status"] == "FAILED" for detail in result["details"])
