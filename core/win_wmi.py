"""Cached in-process WMI connections.

The project already depends on ``WMI``; using it directly avoids the 300-800 ms
PowerShell start-up that dominated peripheral and network tuning. WMI is COM
based, so the connection is cached per thread (the dashboard, the watchdog and
the boot worker each have their own apartment).
"""

from __future__ import annotations

import logging
import threading
from typing import Optional

logger = logging.getLogger("Kixou.WinWmi")

_local = threading.local()


def get_wmi(namespace: Optional[str] = None):
    """Returns a cached WMI connection for the current thread."""
    key = namespace or "root/cimv2"
    cache = getattr(_local, "connections", None)
    if cache is None:
        cache = {}
        _local.connections = cache

    connection = cache.get(key)
    if connection is not None:
        return connection

    try:
        import pythoncom

        pythoncom.CoInitialize()
    except Exception:
        # Already initialised, or pywin32 unavailable; ``wmi`` will report it.
        pass

    import wmi

    connection = wmi.WMI(namespace=namespace) if namespace else wmi.WMI()
    cache[key] = connection
    return connection


def reset_wmi_cache() -> None:
    """Drops the current thread's connections (after a COM failure)."""
    try:
        _local.connections = {}
    except Exception:
        pass


__all__ = ["get_wmi", "reset_wmi_cache"]
