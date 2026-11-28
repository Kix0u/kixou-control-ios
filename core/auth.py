"""
Kixou Control Center - Shared-token authentication.

One secret protects the whole control surface (REST + WebSocket). It is
generated on first launch, stored in ``auth_token.txt`` (gitignored) and
presented by clients in one of three ways:

* ``X-Kixou-Token`` header (native iOS app, scripts, curl) ;
* ``kixou_token`` cookie set by ``POST /api/auth/login`` (web dashboard) ;
* ``?token=`` query parameter, used once by the pairing QR code / URL and then
  persisted as a cookie.

Only the HTML shell, the static assets and the health probe stay public so the
lock screen can load before the user is authenticated.
"""

from __future__ import annotations

import hmac
import logging
import os
import secrets
import subprocess
import threading
import time
from collections import deque
from pathlib import Path
from typing import Deque, Dict, Optional

BASE_DIR = Path(__file__).resolve().parent.parent
TOKEN_FILE = BASE_DIR / "auth_token.txt"

COOKIE_NAME = "kixou_token"
HEADER_NAME = "X-Kixou-Token"
QUERY_NAME = "token"

PUBLIC_PATHS = frozenset({
    "/",
    "/index.html",
    "/favicon.ico",
    "/ping",
    "/api/health",
    "/manifest.json",
    "/sw.js",
    "/api/auth/status",
    "/api/auth/login",
})
PUBLIC_PREFIXES = ("/static/", "/d/")

MAX_FAILURES = 8
FAILURE_WINDOW_SECONDS = 60.0

logger = logging.getLogger("Kixou.Auth")

_lock = threading.Lock()
_failures: Dict[str, Deque[float]] = {}


def _read_token() -> Optional[str]:
    try:
        value = TOKEN_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return value or None


def _restrict_permissions(path: Path) -> None:
    """Keep the token readable by the current user only (POSIX + NTFS)."""
    try:
        path.chmod(0o600)
    except OSError:
        pass
    if os.name != "nt":
        return
    user = os.environ.get("USERNAME")
    if not user:
        return
    try:
        subprocess.run(
            ["icacls", str(path), "/inheritance:r", "/grant:r", f"{user}:F"],
            capture_output=True,
            timeout=10,
            check=False,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except (OSError, subprocess.SubprocessError):
        pass


def ensure_token() -> str:
    """Return the access token, creating it on first launch."""
    token = _read_token()
    if token:
        return token
    token = secrets.token_urlsafe(24)
    try:
        TOKEN_FILE.write_text(token + "\n", encoding="utf-8")
        _restrict_permissions(TOKEN_FILE)
        logger.info("[+] Access token generated in %s", TOKEN_FILE)
    except OSError as exc:
        logger.warning("Could not persist the access token: %s", exc)
    return token


def current_token() -> str:
    return _read_token() or ensure_token()


def matches(candidate: Optional[str]) -> bool:
    """Constant-time comparison against the stored token."""
    if not candidate:
        return False
    return hmac.compare_digest(candidate.strip(), current_token())


def is_public_path(path: str) -> bool:
    if path in PUBLIC_PATHS:
        return True
    return any(path.startswith(prefix) for prefix in PUBLIC_PREFIXES)


def is_rate_limited(client: str) -> bool:
    now = time.monotonic()
    with _lock:
        hits = _failures.get(client)
        if not hits:
            return False
        while hits and now - hits[0] > FAILURE_WINDOW_SECONDS:
            hits.popleft()
        return len(hits) >= MAX_FAILURES


def register_failure(client: str) -> None:
    now = time.monotonic()
    with _lock:
        hits = _failures.setdefault(client, deque())
        while hits and now - hits[0] > FAILURE_WINDOW_SECONDS:
            hits.popleft()
        hits.append(now)


def clear_failures(client: str) -> None:
    with _lock:
        _failures.pop(client, None)
