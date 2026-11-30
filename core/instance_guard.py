"""
Kixou Control Center - Single-instance guard for the always-on server.

The visual dashboard and the boot service can both try to start the web server
(the service after a reboot, the visual launcher when the user opens the app).
Only one process may own port 8080 / the telemetry engines, so server mode takes
an exclusive lock on ``logs/kixou_server.lock``.
"""

from __future__ import annotations

import logging
import os
from pathlib import Path
from typing import IO, Optional

logger = logging.getLogger("Kixou.InstanceGuard")

BASE_DIR = Path(__file__).resolve().parent.parent
LOCK_FILE = BASE_DIR / "logs" / "kixou_server.lock"


class InstanceGuard:
    """Cross-session exclusive lock held for the lifetime of the server."""

    def __init__(self, lock_file: Path = LOCK_FILE) -> None:
        self.lock_file = Path(lock_file)
        self._handle: Optional[IO[bytes]] = None
        self._acquired = False

    @property
    def acquired(self) -> bool:
        return self._acquired

    def acquire(self) -> bool:
        if self._acquired:
            return True
        try:
            self.lock_file.parent.mkdir(parents=True, exist_ok=True)
            handle = open(self.lock_file, "a+b")
            handle.seek(0)
            if not handle.read(1):
                handle.seek(0)
                handle.write(b"0")
                handle.flush()
            handle.seek(0)
            if os.name == "nt":
                import msvcrt

                try:
                    msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
                except OSError:
                    handle.close()
                    return False
            else:
                import fcntl

                try:
                    fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                except OSError:
                    handle.close()
                    return False

            # Keep the PID for diagnostics; the lock is what matters.
            handle.seek(0)
            handle.truncate()
            handle.write(f"{os.getpid()}\n".encode("ascii", "ignore"))
            handle.flush()
            self._handle = handle
            self._acquired = True
            logger.info("[+] Server instance lock acquired (%s).", self.lock_file)
            return True
        except Exception as exc:
            logger.warning("Could not acquire server instance lock: %s", exc)
            return False

    def release(self) -> None:
        handle, self._handle = self._handle, None
        self._acquired = False
        if handle is None:
            return
        try:
            if os.name == "nt":
                import msvcrt

                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                import fcntl

                fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        except Exception:
            pass
        try:
            handle.close()
        except Exception:
            pass
        logger.info("[-] Server instance lock released.")

    def __enter__(self) -> "InstanceGuard":
        self.acquire()
        return self

    def __exit__(self, *_: object) -> None:
        self.release()


def server_is_running_here() -> bool:
    """True when another Kixou server already owns the lock."""
    probe = InstanceGuard()
    if probe.acquire():
        probe.release()
        return False
    return True


__all__ = ["InstanceGuard", "server_is_running_here", "LOCK_FILE"]
