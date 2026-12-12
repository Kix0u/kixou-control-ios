"""
Kixou Control Center - Hardware action audit log.

Every power profile change, limit change and meter configuration writes one
line here: what changed, from where, the previous value and the new one. The
point is simple: when a setting misbehaves, there must be a readable history
instead of a guess.

The file is append-only JSON Lines so a crash can never corrupt the history;
it is trimmed to the newest entries when it grows past ``MAX_LINES``.
"""

from __future__ import annotations

import json
import logging
import threading
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

logger = logging.getLogger("Kixou.AuditLog")

BASE_DIR = Path(__file__).resolve().parent.parent
LOG_FILE = BASE_DIR / "audit_log.jsonl"

MAX_LINES = 400
TRIM_AT = 800

_lock = threading.Lock()


def record(
    source: str,
    action: str,
    detail: str = "",
    before: Optional[Any] = None,
    after: Optional[Any] = None,
) -> None:
    """Appends one entry. Never raises: an audit failure must not break an action."""
    entry = {
        "ts": time.time(),
        "source": str(source or "engine")[:40],
        "action": str(action or "action")[:60],
        "detail": str(detail or "")[:240],
        "before": before,
        "after": after,
    }
    line = json.dumps(entry, ensure_ascii=False, default=str)
    with _lock:
        try:
            LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
            with open(LOG_FILE, "a", encoding="utf-8") as handle:
                handle.write(line + "\n")
            if LOG_FILE.stat().st_size > 512 * 1024:
                _trim_locked()
        except OSError as exc:  # pragma: no cover - disk full, permissions
            logger.debug("Audit log write failed: %s", exc)


def _read_lines_locked() -> List[str]:
    try:
        with open(LOG_FILE, "r", encoding="utf-8") as handle:
            return [line for line in handle if line.strip()]
    except OSError:
        return []


def _trim_locked() -> None:
    lines = _read_lines_locked()
    if len(lines) <= TRIM_AT:
        return
    keep = lines[-MAX_LINES:]
    temp = LOG_FILE.with_suffix(".jsonl.tmp")
    try:
        with open(temp, "w", encoding="utf-8") as handle:
            handle.writelines(keep)
        temp.replace(LOG_FILE)
    except OSError as exc:  # pragma: no cover - defensive
        logger.debug("Audit log trim failed: %s", exc)


def entries(limit: int = 50) -> List[Dict[str, Any]]:
    """Newest first."""
    safe_limit = max(1, min(int(limit or 50), MAX_LINES))
    with _lock:
        lines = _read_lines_locked()
    result: List[Dict[str, Any]] = []
    for line in reversed(lines[-safe_limit:]):
        try:
            item = json.loads(line)
        except ValueError:
            continue
        if isinstance(item, dict):
            result.append(item)
    return result


def clear() -> None:
    with _lock:
        try:
            LOG_FILE.unlink(missing_ok=True)
        except OSError as exc:  # pragma: no cover - defensive
            logger.debug("Audit log clear failed: %s", exc)


def count() -> int:
    with _lock:
        return len(_read_lines_locked())
