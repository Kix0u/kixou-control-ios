"""Offline tests for the local HTTPS certificate manager."""

from __future__ import annotations

import pytest

pytest.importorskip("cryptography", reason="runtime dependency, not installed in the Linux job")

import core.https_manager as hm


@pytest.fixture
def manager(monkeypatch, tmp_path):
    cert_dir = tmp_path / "certs"
    monkeypatch.setattr(hm, "CERT_DIR", cert_dir)
    monkeypatch.setattr(hm, "CA_CERT_FILE", cert_dir / "kixou-ca.crt")
    monkeypatch.setattr(hm, "CA_KEY_FILE", cert_dir / "kixou-ca.key")
    monkeypatch.setattr(hm, "CERT_FILE", cert_dir / "kixou-server.crt")
    monkeypatch.setattr(hm, "KEY_FILE", cert_dir / "kixou-server.key")
    return hm.HTTPSManager()


def test_generate_creates_certificates_with_sans(manager):
    status = manager.generate("192.168.1.60", "192.168.137.1")

    assert status["enabled"] is True
    assert "kixou.local" in status["sans"]
    assert "192.168.1.60" in status["sans"]
    assert "192.168.137.1" in status["sans"]
    assert status["needs_regeneration"] is False
    for path in (hm.CA_CERT_FILE, hm.CA_KEY_FILE, hm.CERT_FILE, hm.KEY_FILE):
        assert path.exists()


def test_status_flags_new_ip_for_regeneration(manager):
    manager.generate("192.168.1.60", "192.168.137.1")

    status = manager.status("10.0.0.5", "192.168.137.1")

    assert status["needs_regeneration"] is True
    assert status["missing_ips"] == ["10.0.0.5"]


def test_ensure_certificate_generates_when_missing(manager):
    status = manager.ensure_certificate("192.168.1.60", "")

    assert status["enabled"] is True
    assert manager.cert_exists() is True
