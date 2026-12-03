"""APNs device registry and JWT signing (skipped when cryptography is absent)."""

from __future__ import annotations

import base64
import json

import pytest

pytest.importorskip("cryptography")

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from core.push_apns import ApnsClient


def _key_file(tmp_path, monkeypatch):
    key = ec.generate_private_key(ec.SECP256R1())
    path = tmp_path / "AuthKey_TEST.p8"
    path.write_bytes(
        key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=serialization.NoEncryption(),
        )
    )
    monkeypatch.setenv("KIXOU_APNS_KEY_PATH", str(path))
    monkeypatch.setenv("KIXOU_APNS_KEY_ID", "ABC123DEFG")
    monkeypatch.setenv("KIXOU_APNS_TEAM_ID", "TEAM123456")
    monkeypatch.setenv("KIXOU_APNS_ENV", "sandbox")
    return path


def test_not_configured_without_key(tmp_path, monkeypatch):
    monkeypatch.delenv("KIXOU_APNS_KEY_PATH", raising=False)
    client = ApnsClient(tmp_path / "devices.json")
    assert client.configured is False
    assert client.send_alert("t", "b")["status"] == "not_configured"


def test_register_and_unregister_device(tmp_path, monkeypatch):
    _key_file(tmp_path, monkeypatch)
    client = ApnsClient(tmp_path / "devices.json")
    token = "a" * 64
    assert client.register(token)["device_count"] == 1
    assert client.status()["device_count"] == 1
    assert client.status()["devices"][0]["token_suffix"] == token[-8:]
    assert client.unregister(token)["device_count"] == 0


def test_register_rejects_bad_tokens(tmp_path, monkeypatch):
    _key_file(tmp_path, monkeypatch)
    client = ApnsClient(tmp_path / "devices.json")
    for bad in ("", "zzzz", "a" * 16, "a" * 400):
        with pytest.raises(ValueError):
            client.register(bad)


def test_register_is_idempotent(tmp_path, monkeypatch):
    _key_file(tmp_path, monkeypatch)
    client = ApnsClient(tmp_path / "devices.json")
    token = "b" * 64
    client.register(token, environment="production")
    client.register(token, environment="production")
    assert client.status()["device_count"] == 1
    assert client.status()["devices"][0]["environment"] == "production"


def test_jwt_header_and_claims(tmp_path, monkeypatch):
    _key_file(tmp_path, monkeypatch)
    client = ApnsClient(tmp_path / "devices.json")
    authorization = client._authorization()
    assert authorization.startswith("bearer ")
    header_b64, claims_b64, signature_b64 = authorization.split(" ")[1].split(".")

    def decode(part: str) -> dict:
        padded = part + "=" * (-len(part) % 4)
        return json.loads(base64.urlsafe_b64decode(padded))

    header = decode(header_b64)
    claims = decode(claims_b64)
    assert header == {"alg": "ES256", "kid": "ABC123DEFG"}
    assert claims["iss"] == "TEAM123456"
    assert isinstance(claims["iat"], int)
    assert len(base64.urlsafe_b64decode(signature_b64 + "=" * (-len(signature_b64) % 4))) == 64
