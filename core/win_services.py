"""Start Windows services without spawning ``sc``/PowerShell."""

from __future__ import annotations

import logging
from typing import Iterable, List

import psutil

logger = logging.getLogger("Kixou.WinServices")


def is_running(name: str) -> bool:
    try:
        return psutil.win_service_get(name).status() == "running"
    except Exception:
        return False


def ensure_running(name: str) -> bool:
    """Starts a service if needed and returns its running state."""
    try:
        service = psutil.win_service_get(name)
        if service.status() == "running":
            return True
    except Exception as exc:
        logger.debug("Service %s query failed: %s", name, exc)
        return False

    try:
        import win32serviceutil

        win32serviceutil.StartService(name)
        return True
    except Exception as exc:
        logger.debug("Could not start service %s: %s", name, exc)
        return is_running(name)


def stop_service(name: str) -> bool:
    """Stops a running service through psutil; returns True when it was stopped."""
    try:
        service = psutil.win_service_get(name)
        if service.status() != "running":
            return False
        service.stop()
        return True
    except Exception as exc:
        logger.debug("Could not stop service %s: %s", name, exc)
        return False


def ensure_many(names: Iterable[str]) -> List[str]:
    """Starts every requested service and returns the ones now running."""
    running: List[str] = []
    for name in names:
        if ensure_running(name):
            running.append(name)
    return running


__all__ = ["ensure_many", "ensure_running", "is_running", "stop_service"]
