"""
Best-effort hardware description used by the dashboard and telemetry.

Everything is optional: a missing sensor, driver or registry key must never
prevent the server from starting.  Results are cached for the process lifetime.
"""

from __future__ import annotations

import functools
import logging
import os
import platform
from typing import Any, Dict, Tuple

import psutil

logger = logging.getLogger("Kixou.SystemProfile")


def _windows_cpu_name() -> str:
    if os.name != "nt":
        return ""
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_LOCAL_MACHINE,
            r"HARDWARE\DESCRIPTION\System\CentralProcessor\0",
        ) as key:
            value, _ = winreg.QueryValueEx(key, "ProcessorNameString")
        return str(value).strip()
    except Exception:
        return ""


def _nvidia_gpu_name() -> str:
    try:
        import warnings

        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            import pynvml

        pynvml.nvmlInit()
        try:
            if pynvml.nvmlDeviceGetCount() <= 0:
                return ""
            handle = pynvml.nvmlDeviceGetHandleByIndex(0)
            name = pynvml.nvmlDeviceGetName(handle)
            return name.decode("utf-8", "replace") if isinstance(name, bytes) else str(name)
        finally:
            try:
                pynvml.nvmlShutdown()
            except Exception:
                pass
    except Exception:
        return ""


def _nic_names() -> Tuple[str, str]:
    wifi = ""
    wan = ""
    try:
        for name in psutil.net_if_addrs():
            low = name.lower()
            if not wifi and any(key in low for key in ("wi-fi", "wifi", "wlan", "wireless", "connexion")):
                wifi = name
            elif not wan and any(key in low for key in ("ethernet", "realtek", "intel", "gbe")):
                wan = name
    except Exception:
        pass
    return wifi or "Wi-Fi", wan or "Ethernet"


@functools.lru_cache(maxsize=1)
def get_system_profile() -> Dict[str, Any]:
    """Return a cached, best-effort description of the current machine."""
    logical = psutil.cpu_count(logical=True) or 24
    physical = psutil.cpu_count(logical=False) or max(1, logical // 2)
    cpu_name = _windows_cpu_name() or platform.processor() or "CPU"
    gpu_name = _nvidia_gpu_name() or "GPU"
    wifi_name, wan_name = _nic_names()
    return {
        "cpu_name": cpu_name,
        "cpu_cores": physical,
        "cpu_threads": logical,
        "gpu_name": gpu_name,
        "wifi_name": wifi_name,
        "wan_name": wan_name,
        "platform": platform.system(),
    }
