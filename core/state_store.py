"""
Kixou Control Center - Atomic JSON state store.

Several engines persist settings in the same ``kixou_state.json`` file
(night scheduler, QoS limiter, ...).  Each engine used to perform its own
read-modify-write with a private lock, which could silently drop keys or leave
a truncated file when two actions ran at the same time.

``JsonStateStore`` centralises the file access:

* one re-entrant lock per path (thread-safe read-modify-write);
* BOM-tolerant reads (``utf-8-sig``) and defensive JSON parsing;
* atomic writes through a temporary file + ``os.replace``.
"""

from __future__ import annotations

import json
import logging
import os
import threading
from pathlib import Path
from typing import Any, Callable, Dict, Optional

logger = logging.getLogger("Kixou.StateStore")

BASE_DIR = Path(__file__).resolve().parent.parent


def atomic_write_json(path: Path, data: Any) -> None:
    """Write ``data`` to ``path`` atomically (tmp file + ``os.replace``).

    Accepts any JSON-serialisable root (dict, list, ...), which lets the
    list-based stores (push subscriptions, custom apps) benefit from the same
    crash-safe write as the dict-based ones.
    """
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temp_path = path.with_suffix(path.suffix + ".tmp")
    try:
        with open(temp_path, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2, ensure_ascii=False)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_path, path)
    except OSError as exc:
        logger.error("Could not persist %s: %s", path, exc)
        try:
            temp_path.unlink(missing_ok=True)
        except OSError:
            pass


def atomic_read_json(path: Path, default: Any = None) -> Any:
    """Read JSON tolerantly (BOM, missing/corrupt file) and fall back to ``default``."""
    try:
        with open(path, "r", encoding="utf-8-sig") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return default


class JsonStateStore:
    """Thread-safe JSON document with atomic persistence."""

    def __init__(self, path: Path):
        self.path = Path(path)
        self._lock = threading.RLock()

    # ------------------------------------------------------------------ read
    def _read(self) -> Dict[str, Any]:
        data = atomic_read_json(self.path, default={})
        return data if isinstance(data, dict) else {}

    def load(self) -> Dict[str, Any]:
        """Return a copy of the current document."""
        with self._lock:
            return self._read()

    def get(self, key: str, default: Any = None) -> Any:
        return self.load().get(key, default)

    # ----------------------------------------------------------------- write
    def _write(self, data: Dict[str, Any]) -> None:
        atomic_write_json(self.path, data)

    def save(self, data: Dict[str, Any]) -> Dict[str, Any]:
        """Replace the whole document atomically."""
        with self._lock:
            self._write(dict(data))
            return dict(data)

    def update(self, mutator: Callable[[Dict[str, Any]], None]) -> Dict[str, Any]:
        """Read, mutate and write the document under one lock."""
        with self._lock:
            data = self._read()
            mutator(data)
            self._write(data)
            return dict(data)

    def patch(self, section: str, values: Dict[str, Any]) -> Dict[str, Any]:
        """Merge ``values`` into a top-level object section."""

        def _mutate(data: Dict[str, Any]) -> None:
            current = data.get(section)
            if not isinstance(current, dict):
                current = {}
            current.update(values)
            data[section] = current

        return self.update(_mutate)


# One shared store per resolved path so every engine uses the same lock.
_STORES: Dict[Path, JsonStateStore] = {}
_STORES_LOCK = threading.Lock()


def get_state_store(path: Path) -> JsonStateStore:
    resolved = Path(path).resolve()
    with _STORES_LOCK:
        store = _STORES.get(resolved)
        if store is None:
            store = JsonStateStore(resolved)
            _STORES[resolved] = store
        return store


kixou_state_store = get_state_store(BASE_DIR / "kixou_state.json")
