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

PUBLIC_PATHS = frozenset(
    {
        "/",
        "/index.html",
        "/favicon.ico",
        "/ping",
        "/api/health",
        "/manifest.json",
        "/sw.js",
        "/api/auth/status",
        "/api/auth/login",
    }
)
PUBLIC_PREFIXES = ("/static/", "/d/")

MAX_FAILURES = 8
FAILURE_WINDOW_SECONDS = 60.0

logger = logging.getLogger("Kixou.Auth")

_lock = threading.Lock()
_failures: Dict[str, Deque[float]] = {}
_cached_token: Optional[str] = None

SYSTEM_SID = "*S-1-5-18"
USERS_SID = "*S-1-5-32-545"


def _read_token() -> Optional[str]:
    try:
        value = TOKEN_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return value or None


def _desktop_user() -> str:
    """Best-effort name of the interactive Windows user (when running as SYSTEM)."""
    try:
        import psutil

        for entry in psutil.users():
            name = str(entry.name or "").split("\\")[-1].strip()
            if name and name.upper() not in ("SYSTEM", "LOCAL SERVICE", "NETWORK SERVICE"):
                return name
    except Exception:
        pass
    return ""


def _restrict_permissions(path: Path) -> None:
    """Keep the token readable by the interactive user and the SYSTEM service.

    The always-on server runs as ``NT AUTHORITY\\SYSTEM`` while the visual app
    runs as the desktop user, so both need access. A token created by a service
    account also grants read access to ``BUILTIN\\Users`` so the user can pair.
    """
    try:
        path.chmod(0o600)
    except OSError:
        pass
    if os.name != "nt":
        return
    user = os.environ.get("USERNAME", "")
    if not user or user.upper() in ("SYSTEM", "LOCAL SERVICE", "NETWORK SERVICE") or user.endswith("$"):
        user = _desktop_user()
    grants = [f"{SYSTEM_SID}:F"]
    if user:
        grants.insert(0, f"{user}:F")
    else:
        grants.append(f"{USERS_SID}:R")
    try:
        command = ["icacls", str(path), "/inheritance:r"]
        for grant in grants:
            command += ["/grant:r", grant]
        subprocess.run(
            command,
            capture_output=True,
            timeout=10,
            check=False,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except (OSError, subprocess.SubprocessError):
        pass


def _repair_permissions() -> None:
    """Best-effort ACL repair for a token created by the other account.

    Under SYSTEM, ``takeown`` succeeds on a user-owned file and restores access
    after a legacy version restricted the ACL to the desktop user only.
    """
    if os.name != "nt" or not TOKEN_FILE.exists():
        return
    try:
        subprocess.run(
            ["takeown", "/f", str(TOKEN_FILE)],
            capture_output=True,
            timeout=10,
            check=False,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except (OSError, subprocess.SubprocessError):
        pass
    _restrict_permissions(TOKEN_FILE)


def ensure_token() -> str:
    """Return the access token, creating it on first launch."""
    global _cached_token
    if _cached_token:
        return _cached_token

    token = _read_token()
    if token:
        _cached_token = token
        # Self-heal the ACL once per process: legacy versions granted the
        # desktop user only, which locks the SYSTEM background service out.
        _restrict_permissions(TOKEN_FILE)
        return token

    # The file exists but this account cannot read it (legacy user-only ACL).
    if TOKEN_FILE.exists():
        _repair_permissions()
        token = _read_token()
        if token:
            _cached_token = token
            return token
        logger.error("Access token exists but is unreadable by %s.", os.environ.get("USERNAME", "?"))

    token = secrets.token_urlsafe(24)
    try:
        TOKEN_FILE.write_text(token + "\n", encoding="utf-8")
        _restrict_permissions(TOKEN_FILE)
        logger.info("[+] Access token generated in %s", TOKEN_FILE)
    except OSError as exc:
        logger.warning("Could not persist the access token: %s", exc)
    _cached_token = token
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
