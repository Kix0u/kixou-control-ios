"""Native network helpers: adapter control, ARP table and network category.

These replace the PowerShell / ``netsh`` / ``arp`` calls used by the network
fortress. Everything runs in-process through WMI, the Network List Manager COM
object and ``iphlpapi!GetIpNetTable``.
"""

from __future__ import annotations

import ctypes
import logging
import os
import re
import socket
import struct
import winreg
from ctypes import wintypes
from typing import Dict, Iterable, List, Optional, Sequence

import psutil

from core.win_wmi import get_wmi

logger = logging.getLogger("Kixou.WinNet")

HOTSPOT_SUBNET_PREFIX = "192.168.137."
HOTSPOT_GATEWAY_IP = "192.168.137.1"
CLASS_KEY = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"

NLM_CLSID = "{DCB00C01-570F-4A9B-8D69-199FDBA5723B}"
NLM_ENUM_ALL = 3
NLM_CATEGORY_PUBLIC = 0
NLM_CATEGORY_PRIVATE = 1
NLM_CATEGORY_DOMAIN = 2

MIB_IPNET_TYPE_NAMES = {1: "other", 2: "invalid", 3: "dynamic", 4: "static"}

_iphlpapi = None
if os.name == "nt":
    try:
        _iphlpapi = ctypes.WinDLL("iphlpapi", use_last_error=True)
        _iphlpapi.GetIpNetTable.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.ULONG), wintypes.BOOL]
        _iphlpapi.GetIpNetTable.restype = wintypes.DWORD
    except OSError as exc:  # pragma: no cover - Windows always ships iphlpapi
        logger.debug("iphlpapi unavailable: %s", exc)
        _iphlpapi = None


class MIB_IPNETROW(ctypes.Structure):
    _fields_ = [
        ("dwIndex", wintypes.DWORD),
        ("dwPhysAddrLen", wintypes.DWORD),
        ("bPhysAddr", ctypes.c_ubyte * 8),
        ("dwAddr", wintypes.DWORD),
        ("dwType", wintypes.DWORD),
    ]


def _text(value) -> str:
    return str(value or "")


def adapter_description(adapter) -> str:
    return _text(getattr(adapter, "Description", "") or getattr(adapter, "Name", ""))


def list_adapters() -> List[object]:
    try:
        return list(get_wmi().Win32_NetworkAdapter())
    except Exception as exc:
        logger.debug("Win32_NetworkAdapter query failed: %s", exc)
        return []


def find_adapters(
    description_contains: Optional[Sequence[str]] = None,
    physical_only: bool = False,
) -> List[object]:
    """Returns adapters whose description contains one of the fragments."""
    needles = [str(item).lower() for item in (description_contains or [])]
    result: List[object] = []
    for adapter in list_adapters():
        if physical_only and not bool(getattr(adapter, "PhysicalAdapter", False)):
            continue
        description = adapter_description(adapter).lower()
        if needles and not any(needle in description for needle in needles):
            continue
        result.append(adapter)
    return result


def get_realtek_adapter() -> Optional[object]:
    for adapter in find_adapters(("realtek",), physical_only=True):
        description = adapter_description(adapter).lower()
        if "2.5g" in description or "gaming" in description:
            return adapter
    return None


def get_default_route_indices() -> set:
    """Interface indices carrying the IPv4 default route."""
    indices = set()
    try:
        connection = get_wmi()
        for route in connection.Win32_IP4RouteTable(Destination="0.0.0.0", Mask="0.0.0.0"):
            try:
                indices.add(int(route.InterfaceIndex))
            except Exception:
                continue
    except Exception as exc:
        logger.debug("Default-route query failed: %s", exc)
    return indices


def get_hotspot_interface_indices() -> set:
    """Interface indices currently holding a 192.168.137.x address."""
    indices = set()
    try:
        connection = get_wmi()
        for address in connection.Win32_NetworkAdapterConfiguration(IPEnabled=True):
            for value in getattr(address, "IPAddress", None) or []:
                if _text(value).startswith(HOTSPOT_SUBNET_PREFIX):
                    try:
                        indices.add(int(address.InterfaceIndex))
                    except Exception:
                        pass
    except Exception:
        # Fall back to psutil/registry-free matching by connection id below.
        pass
    try:
        for name, addresses in psutil.net_if_addrs().items():
            if any(_text(a.address).startswith(HOTSPOT_SUBNET_PREFIX) for a in addresses):
                for adapter in find_adapters():
                    if _text(getattr(adapter, "NetConnectionID", "")) == name:
                        try:
                            indices.add(int(adapter.InterfaceIndex))
                        except Exception:
                            pass
    except Exception as exc:
        logger.debug("Hotspot interface discovery failed: %s", exc)
    return indices


def interface_ipv4(connection_id: str) -> List[str]:
    try:
        return [
            _text(addr.address)
            for addr in psutil.net_if_addrs().get(connection_id, [])
            if addr.family == socket.AF_INET
        ]
    except Exception:
        return []


def _adapter_method(adapter, method: str) -> bool:
    try:
        result = getattr(adapter, method)()
        # WMI methods return 0 on success (some providers return a tuple).
        if isinstance(result, tuple):
            result = result[0]
        return int(result) == 0
    except Exception as exc:
        logger.debug("Adapter %s failed for %s: %s", method, adapter_description(adapter), exc)
        return False


def disable_idle_secondary_adapters() -> List[str]:
    """Sheds VMware / idle USB Ethernet adapters without touching the uplink.

    An adapter carrying an IPv4 address, the default route or the hotspot
    gateway is always kept up: it may be the shared uplink.
    """
    disabled: List[str] = []
    default_indices = get_default_route_indices()
    hotspot_indices = get_hotspot_interface_indices()
    for adapter in find_adapters(("vmware", "usb 2.0 ethernet", "usb ethernet")):
        description = adapter_description(adapter)
        if "wi-fi" in description.lower() or "wireless" in description.lower():
            continue
        connection_id = _text(getattr(adapter, "NetConnectionID", ""))
        addresses = [ip for ip in interface_ipv4(connection_id) if not ip.startswith("169.254.") and ip != "0.0.0.0"]
        try:
            index = int(adapter.InterfaceIndex)
        except Exception:
            index = 0
        if addresses or index in default_indices or index in hotspot_indices:
            continue
        if _adapter_method(adapter, "Disable"):
            disabled.append(description)
    return disabled


def enable_adapters_by_description(descriptions: Iterable[str]) -> int:
    enabled = 0
    for description in descriptions:
        for adapter in find_adapters((description,)):
            if _adapter_method(adapter, "Enable"):
                enabled += 1
    return enabled


def disable_adapters_matching(pattern: str) -> int:
    regex = re.compile(pattern, re.IGNORECASE)
    changed = 0
    for adapter in list_adapters():
        if regex.search(adapter_description(adapter)) and _adapter_method(adapter, "Disable"):
            changed += 1
    return changed


def enable_adapters_matching(pattern: str) -> int:
    regex = re.compile(pattern, re.IGNORECASE)
    changed = 0
    for adapter in list_adapters():
        if regex.search(adapter_description(adapter)) and _adapter_method(adapter, "Enable"):
            changed += 1
    return changed


def _class_subkey_for_guid(adapter_guid: str) -> Optional[str]:
    target = _text(adapter_guid).strip("{}").lower()
    if not target:
        return None
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, CLASS_KEY) as root:
            index = 0
            while True:
                try:
                    name = winreg.EnumKey(root, index)
                except OSError:
                    break
                index += 1
                if not re.fullmatch(r"\d{4}", name):
                    continue
                try:
                    with winreg.OpenKey(root, name) as sub:
                        instance = _text(winreg.QueryValueEx(sub, "NetCfgInstanceId")[0]).strip("{}").lower()
                except OSError:
                    continue
                if instance == target:
                    return name
    except OSError as exc:
        logger.debug("Could not map adapter GUID to class key: %s", exc)
    return None


def set_adapter_registry_keywords(adapter, values: Dict[str, object]) -> bool:
    """Updates existing driver keywords without creating unknown values."""
    subkey = _class_subkey_for_guid(_text(getattr(adapter, "GUID", "")))
    if not subkey:
        return False
    changed = False
    path = f"{CLASS_KEY}\\{subkey}"
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, path, 0, winreg.KEY_QUERY_VALUE | winreg.KEY_SET_VALUE) as key:
            for keyword, value in values.items():
                try:
                    _current, kind = winreg.QueryValueEx(key, keyword)
                except OSError:
                    # The driver does not expose this keyword: creating it
                    # would be a no-op at best and a surprise at worst.
                    continue
                if kind == winreg.REG_DWORD:
                    payload = int(value)
                elif kind == winreg.REG_BINARY:
                    payload = bytes(value)
                else:
                    payload = str(value)
                winreg.SetValueEx(key, keyword, 0, kind, payload)
                changed = True
    except OSError as exc:
        logger.debug("Adapter registry update failed for %s: %s", path, exc)
    return changed


def get_network_category(alias_prefix: str = "Ethernet") -> str:
    """Reads the Windows NetworkCategory for an interface alias."""
    try:
        connection = get_wmi(namespace="root/StandardCimv2")
        for profile in connection.MSFT_NetConnectionProfile():
            alias = _text(getattr(profile, "InterfaceAlias", ""))
            if alias_prefix and not alias.lower().startswith(alias_prefix.lower()):
                continue
            category = int(getattr(profile, "NetworkCategory", 0) or 0)
            return {0: "Public", 1: "Private", 2: "Domain"}.get(category, "Public")
    except Exception as exc:
        logger.debug("Network category query failed: %s", exc)
    return "Public"


def set_network_category(category: str, alias_prefix: str = "Ethernet") -> bool:
    """Switches the matching network profile between Private and Public.

    ``Set-NetConnectionProfile`` is not exposed as a WMI method on every build,
    so the Network List Manager ``INetwork::SetCategory`` COM API is used.
    """
    target = NLM_CATEGORY_PRIVATE if "priv" in category.lower() else NLM_CATEGORY_PUBLIC
    names = set()
    try:
        connection = get_wmi(namespace="root/StandardCimv2")
        for profile in connection.MSFT_NetConnectionProfile():
            alias = _text(getattr(profile, "InterfaceAlias", ""))
            if alias_prefix and not alias.lower().startswith(alias_prefix.lower()):
                continue
            name = _text(getattr(profile, "Name", ""))
            if name:
                names.add(name)
    except Exception as exc:
        logger.debug("Network profile lookup failed: %s", exc)

    try:
        import win32com.client

        manager = win32com.client.Dispatch(NLM_CLSID)
        changed = False
        for network in manager.GetNetworks(NLM_ENUM_ALL):
            try:
                if not bool(network.IsConnected):
                    continue
                name = _text(network.GetName())
                if names and name not in names:
                    continue
                network.SetCategory(target)
                changed = True
            except Exception as exc:
                logger.debug("SetCategory failed for %s: %s", name, exc)
        return changed
    except Exception as exc:
        logger.warning("Network List Manager unavailable: %s", exc)
        return False


def set_all_public_profiles_private() -> int:
    """Switches every connected Public network to Private (mDNS/discovery)."""
    try:
        import win32com.client

        manager = win32com.client.Dispatch(NLM_CLSID)
        changed = 0
        for network in manager.GetNetworks(NLM_ENUM_ALL):
            try:
                if bool(network.IsConnected) and int(network.GetCategory()) == NLM_CATEGORY_PUBLIC:
                    network.SetCategory(NLM_CATEGORY_PRIVATE)
                    changed += 1
            except Exception:
                continue
        return changed
    except Exception as exc:
        logger.debug("Could not switch Public profiles to Private: %s", exc)
        return 0


def get_arp_table() -> List[dict]:
    """Reads the IPv4 neighbour table through ``GetIpNetTable``."""
    if _iphlpapi is None:
        return []
    size = wintypes.ULONG(0)
    rc = _iphlpapi.GetIpNetTable(None, ctypes.byref(size), False)
    if rc not in (0, 122):  # ERROR_SUCCESS / ERROR_INSUFFICIENT_BUFFER
        logger.debug("GetIpNetTable size probe rc=%s", rc)
        return []
    if size.value <= 4:
        return []
    buffer = ctypes.create_string_buffer(size.value)
    rc = _iphlpapi.GetIpNetTable(buffer, ctypes.byref(size), False)
    if rc != 0:
        logger.debug("GetIpNetTable failed rc=%s", rc)
        return []

    count = wintypes.DWORD.from_buffer(buffer, 0).value
    row_size = ctypes.sizeof(MIB_IPNETROW)
    entries: List[dict] = []
    for index in range(count):
        offset = 4 + index * row_size
        if offset + row_size > len(buffer):
            break
        row = MIB_IPNETROW.from_buffer(buffer, offset)
        if row.dwPhysAddrLen != 6:
            continue
        ip = socket.inet_ntoa(struct.pack("<L", row.dwAddr))
        mac = ":".join(f"{byte:02X}" for byte in row.bPhysAddr[:6])
        entries.append(
            {
                "ip": ip,
                "mac": mac,
                "type": MIB_IPNET_TYPE_NAMES.get(int(row.dwType), "other"),
                "interface_index": int(row.dwIndex),
            }
        )
    return entries


def get_lan_ip_from_wmi() -> Optional[str]:
    """Fallback LAN-IP probe using the adapter configuration table."""
    try:
        connection = get_wmi()
        for adapter in connection.Win32_NetworkAdapterConfiguration(IPEnabled=True):
            description = _text(getattr(adapter, "Description", "")).lower()
            if "vmware" in description or "virtual" in description or "warp" in description:
                continue
            for value in getattr(adapter, "IPAddress", None) or []:
                ip = _text(value)
                if ip.startswith(("169.254.", "127.", HOTSPOT_SUBNET_PREFIX)):
                    continue
                return ip
    except Exception as exc:
        logger.debug("WMI LAN IP fallback failed: %s", exc)
    return None


def get_nic_pnp_ids(descriptions: Optional[Sequence[str]] = None) -> List[str]:
    ids: List[str] = []
    for adapter in find_adapters(descriptions, physical_only=True):
        pnp = _text(getattr(adapter, "PNPDeviceID", ""))
        if pnp:
            ids.append(pnp)
    return ids


__all__ = [
    "adapter_description",
    "disable_adapters_matching",
    "disable_idle_secondary_adapters",
    "enable_adapters_by_description",
    "enable_adapters_matching",
    "find_adapters",
    "get_arp_table",
    "get_default_route_indices",
    "get_hotspot_interface_indices",
    "get_lan_ip_from_wmi",
    "get_network_category",
    "get_nic_pnp_ids",
    "get_realtek_adapter",
    "interface_ipv4",
    "list_adapters",
    "set_adapter_registry_keywords",
    "set_all_public_profiles_private",
    "set_network_category",
]
