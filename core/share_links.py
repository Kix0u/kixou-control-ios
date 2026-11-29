"""
Kixou Control Center - Signed ephemeral download links.

The token is a URL-safe base64 payload (``filename|expires_at``) followed by an
HMAC-SHA256 signature.  Rotating ``auth_token.txt`` revokes every outstanding
link.  Kept free of FastAPI imports so it can be unit-tested in isolation.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import time
from typing import Optional, Tuple

from core import auth as kixou_auth

SHARE_DEFAULT_TTL = 600
SHARE_MIN_TTL = 60
SHARE_MAX_TTL = 86400


def _share_key() -> bytes:
    """Signing key: rotating the access token revokes every outstanding link."""
    return kixou_auth.current_token().encode("utf-8")


def b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def sign_share_token(filename: str, expires_at: int) -> str:
    payload = b64url(f"{filename}|{expires_at}".encode("utf-8"))
    signature = hmac.new(_share_key(), payload.encode("ascii"), hashlib.sha256).digest()
    return f"{payload}.{b64url(signature)}"


def verify_share_token(token: str) -> Optional[Tuple[str, int]]:
    try:
        payload, signature = token.split(".", 1)
        expected = b64url(hmac.new(_share_key(), payload.encode("ascii"), hashlib.sha256).digest())
        if not hmac.compare_digest(signature, expected):
            return None
        padded = payload + "=" * (-len(payload) % 4)
        filename, expires_raw = base64.urlsafe_b64decode(padded).decode("utf-8").rsplit("|", 1)
        return filename, int(expires_raw)
    except (ValueError, UnicodeDecodeError):
        return None


def clamp_ttl(ttl_seconds: Optional[int]) -> int:
    try:
        value = int(ttl_seconds or SHARE_DEFAULT_TTL)
    except (TypeError, ValueError):
        value = SHARE_DEFAULT_TTL
    return max(SHARE_MIN_TTL, min(value, SHARE_MAX_TTL))


def build_share_link(filename: str, ttl_seconds: Optional[int] = None) -> dict:
    ttl = clamp_ttl(ttl_seconds)
    expires_at = int(time.time()) + ttl
    return {
        "token": sign_share_token(filename, expires_at),
        "expires_at": expires_at,
        "expires_in": ttl,
    }
