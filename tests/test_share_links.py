"""Unit tests for signed ephemeral share links (pure Python, CI-safe)."""

from __future__ import annotations

import time

from core.share_links import (
    SHARE_DEFAULT_TTL,
    build_share_link,
    clamp_ttl,
    sign_share_token,
    verify_share_token,
)


def test_roundtrip():
    expires_at = int(time.time()) + 300
    token = sign_share_token("report.pdf", expires_at)
    assert verify_share_token(token) == ("report.pdf", expires_at)


def test_tampered_token_is_rejected():
    expires_at = int(time.time()) + 300
    token = sign_share_token("report.pdf", expires_at)
    payload, signature = token.split(".", 1)
    tampered = payload[:-1] + ("A" if payload[-1] != "A" else "B") + "." + signature
    assert verify_share_token(tampered) is None


def test_bad_signature_is_rejected():
    expires_at = int(time.time()) + 300
    token = sign_share_token("report.pdf", expires_at)
    payload, _ = token.split(".", 1)
    assert verify_share_token(payload + ".deadbeef") is None


def test_garbage_is_rejected():
    assert verify_share_token("not-a-token") is None
    assert verify_share_token("") is None


def test_clamp_ttl_bounds():
    assert clamp_ttl(None) == SHARE_DEFAULT_TTL
    assert clamp_ttl(1) == 60
    assert clamp_ttl(10 ** 9) == 86400


def test_build_share_link_shape():
    link = build_share_link("photo.jpg", 120)
    assert set(link) == {"token", "expires_at", "expires_in"}
    assert link["expires_in"] == 120
    assert verify_share_token(link["token"])[0] == "photo.jpg"
