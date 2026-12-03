"""Native PnP, wake-device and monitor-brightness controls.

This replaces the ``Get-PnpDevice`` / ``pnputil`` / ``powercfg /devicequery``
PowerShell pipeline with the Configuration Manager API (``CfgMgr32``) and the
in-process WMI classes already used by the rest of the project.
"""

from __future__ import annotations

import ctypes
import logging
import os
from ctypes import wintypes
from typing import Iterable, List, Optional, Sequence

from core.win_wmi import get_wmi

logger = logging.getLogger("Kixou.WinDevice")

CR_SUCCESS = 0
CM_LOCATE_DEVNODE_NORMAL = 0
CM_DISABLE_UI_NOT_OK = 0x00000004
CM_ENABLE_DEVNODE_DEFAULT = 0

_cfgmgr = None
if os.name == "nt":
    try:
        _cfgmgr = ctypes.WinDLL("cfgmgr32", use_last_error=True)
        _cfgmgr.CM_Locate_DevNodeW.argtypes = [ctypes.POINTER(wintypes.DWORD), wintypes.LPCWSTR, wintypes.DWORD]
        _cfgmgr.CM_Locate_DevNodeW.restype = wintypes.DWORD
        _cfgmgr.CM_Disable_DevNode.argtypes = [wintypes.DWORD, wintypes.DWORD]
        _cfgmgr.CM_Disable_DevNode.restype = wintypes.DWORD
        _cfgmgr.CM_Enable_DevNode.argtypes = [wintypes.DWORD, wintypes.DWORD]
        _cfgmgr.CM_Enable_DevNode.restype = wintypes.DWORD
    except OSError as exc:  # pragma: no cover - Windows always ships cfgmgr32
        logger.debug("CfgMgr32 unavailable: %s", exc)
        _cfgmgr = None


def _text(value) -> str:
    return str(value or "")


def matches_instance(instance_id: str, prefixes: Optional[Sequence[str]] = None) -> bool:
    """True when ``instance_id`` starts with one of the requested prefixes."""
    if not prefixes:
        return True
    upper = _text(instance_id).upper()
    return any(upper.startswith(str(prefix).upper()) for prefix in prefixes)


def find_pnp_devices(
    pnp_class: Optional[str] = None,
    instance_prefixes: Optional[Sequence[str]] = None,
    friendly_contains: Optional[str] = None,
) -> List[object]:
    """Returns matching ``Win32_PnPEntity`` objects (no child process)."""
    try:
        connection = get_wmi()
        devices = connection.Win32_PnPEntity()
    except Exception as exc:
        logger.debug("WMI PnP query failed: %s", exc)
        return []

    result: List[object] = []
    needle = friendly_contains.lower() if friendly_contains else None
    for device in devices:
        if pnp_class and _text(getattr(device, "PNPClass", "")).lower() != pnp_class.lower():
            continue
        instance = _text(getattr(device, "PNPDeviceID", ""))
        if not matches_instance(instance, instance_prefixes):
            continue
        if needle:
            haystack = " ".join(
                _text(getattr(device, field, "")) for field in ("Name", "Description", "Caption", "DeviceID")
            ).lower()
            if needle not in haystack:
                continue
        result.append(device)
    return result


def set_device_enabled(instance_id: str, enabled: bool) -> bool:
    """Enables or disables a PnP device through ``CfgMgr32``."""
    if _cfgmgr is None or not instance_id:
        return False
    devinst = wintypes.DWORD(0)
    rc = _cfgmgr.CM_Locate_DevNodeW(ctypes.byref(devinst), instance_id, CM_LOCATE_DEVNODE_NORMAL)
    if rc != CR_SUCCESS:
        logger.debug("CM_Locate_DevNodeW(%s) rc=%s", instance_id, rc)
        return False
    if enabled:
        rc = _cfgmgr.CM_Enable_DevNode(devinst, CM_ENABLE_DEVNODE_DEFAULT)
    else:
        rc = _cfgmgr.CM_Disable_DevNode(devinst, CM_DISABLE_UI_NOT_OK)
    if rc != CR_SUCCESS:
        logger.debug("CM_%s_DevNode(%s) rc=%s", "Enable" if enabled else "Disable", instance_id, rc)
        return False
    return True


def toggle_devices(devices: Iterable[object], enabled: bool) -> List[str]:
    """Enables/disables each device and returns the instances that succeeded."""
    changed: List[str] = []
    for device in devices:
        instance = _text(getattr(device, "PNPDeviceID", ""))
        if instance and set_device_enabled(instance, enabled):
            changed.append(instance)
    return changed


def get_wake_devices() -> List[dict]:
    """Lists wake-armed devices through ``MSPower_DeviceWakeEnable``."""
    try:
        connection = get_wmi(namespace="root/wmi")
        return [
            {"instance": _text(obj.InstanceName), "enabled": bool(obj.Enable)}
            for obj in connection.MSPower_DeviceWakeEnable()
        ]
    except Exception as exc:
        logger.debug("MSPower_DeviceWakeEnable query failed: %s", exc)
        return []


def _wake_matches(instance_name: str, target: str) -> bool:
    left = _text(instance_name).upper()
    right = _text(target).upper()
    if left.endswith("_0"):
        left = left[:-2]
    if right.endswith("_0"):
        right = right[:-2]
    return bool(left and right) and (left.startswith(right) or right.startswith(left))


def set_wake_enabled(instance_name: str, enabled: bool) -> bool:
    """Arms or disarms wake on one device."""
    try:
        connection = get_wmi(namespace="root/wmi")
        for obj in connection.MSPower_DeviceWakeEnable():
            if _wake_matches(_text(obj.InstanceName), instance_name):
                obj.Enable = bool(enabled)
                obj.Put_()
                return True
    except Exception as exc:
        logger.debug("Wake toggle failed for %s: %s", instance_name, exc)
    return False


def disable_all_wake_devices() -> List[str]:
    """Disarms every wake-armed device and returns the recorded instances."""
    disabled: List[str] = []
    try:
        connection = get_wmi(namespace="root/wmi")
        for obj in connection.MSPower_DeviceWakeEnable():
            if not bool(obj.Enable):
                continue
            instance = _text(obj.InstanceName)
            try:
                obj.Enable = False
                obj.Put_()
                disabled.append(instance)
            except Exception as exc:
                logger.debug("Could not disarm wake on %s: %s", instance, exc)
    except Exception as exc:
        logger.debug("Wake disarm query failed: %s", exc)
    return disabled


def set_power_management_enabled(instance_id: str, enabled: bool) -> bool:
    """Enables/disables the "allow the computer to turn off this device" flag."""
    try:
        connection = get_wmi(namespace="root/wmi")
        changed = False
        for obj in connection.MSPower_DeviceEnable():
            if _wake_matches(_text(obj.InstanceName), instance_id):
                obj.Enable = bool(enabled)
                obj.Put_()
                changed = True
        return changed
    except Exception as exc:
        logger.debug("Power-management toggle failed for %s: %s", instance_id, exc)
        return False


def enable_devices_with_problem(classes: Optional[Sequence[str]] = None) -> List[str]:
    """Re-enables PnP devices disabled by a previous eco profile.

    Mirrors the old ``Get-PnpDevice -Status Error,Disabled | Enable-PnpDevice``
    sweep, restricted to the peripheral classes the app can safely restore.
    """
    wanted = {str(item).lower() for item in classes} if classes else None
    enabled: List[str] = []
    for device in find_pnp_devices():
        pnp_class = _text(getattr(device, "PNPClass", "")).lower()
        if wanted and pnp_class not in wanted:
            continue
        instance = _text(getattr(device, "PNPDeviceID", ""))
        if not instance:
            continue
        status = _text(getattr(device, "Status", ""))
        try:
            code = int(getattr(device, "ConfigManagerErrorCode", 0) or 0)
        except Exception:
            code = 0
        if status == "OK" and code == 0:
            continue
        if code == 22 or status in ("Error", "Disabled", "Unknown", "Degraded"):
            if set_device_enabled(instance, True):
                enabled.append(instance)
    return enabled


def set_monitor_brightness(level_pct: int) -> bool:
    """Sets the internal-panel brightness through ``WmiMonitorBrightnessMethods``."""
    level = max(0, min(100, int(level_pct)))
    try:
        connection = get_wmi(namespace="root/wmi")
        methods = connection.WmiMonitorBrightnessMethods()
        if not methods:
            return False
        for method in methods:
            method.WmiSetBrightness(1, level)
        return True
    except Exception as exc:
        logger.debug("WmiSetBrightness failed: %s", exc)
        return False


def set_nic_power_management(pnp_device_ids: Iterable[str], enabled: bool) -> int:
    """Toggles NIC power management for every provided PNP device id."""
    changed = 0
    for instance in pnp_device_ids:
        if instance and set_power_management_enabled(instance, enabled):
            changed += 1
    return changed


__all__ = [
    "disable_all_wake_devices",
    "enable_devices_with_problem",
    "find_pnp_devices",
    "get_wake_devices",
    "matches_instance",
    "set_device_enabled",
    "set_monitor_brightness",
    "set_nic_power_management",
    "set_power_management_enabled",
    "set_wake_enabled",
    "toggle_devices",
]
