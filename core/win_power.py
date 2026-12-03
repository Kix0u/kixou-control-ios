"""Native Windows power-scheme access through ``PowrProf``.

``powercfg`` spawns a fresh process for every AC/DC value written, which made a
single profile switch cost 25-30 process creations. The PowrProf API writes the
same values in-process and also works on hidden settings (the ``-ATTRIB_HIDE``
flag only changes the Control Panel visibility, not the API contract).

Every helper degrades to ``powercfg`` if the native call fails, so an unusual
Windows build or a non-elevated shell cannot leave the machine half-configured.
"""

from __future__ import annotations

import ctypes
import logging
import os
import subprocess
import uuid
from ctypes import wintypes
from typing import Iterable, List, Optional

logger = logging.getLogger("Kixou.WinPower")

ERROR_SUCCESS = 0
ERROR_NO_MORE_ITEMS = 259
ACCESS_SCHEME = 16
SCHEME_CURRENT = "SCHEME_CURRENT"

# Well-known aliases accepted by powercfg.
_SCHEME_ALIASES = {
    "SCHEME_BALANCED": "381b4222-f694-41f0-9685-ff5bb260df2e",
    "SCHEME_MIN": "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
    "SCHEME_MAX": "a1841308-3541-4fab-bc81-f71556f20b4a",
}


class GUID(ctypes.Structure):
    """Windows ``GUID`` structure (16 bytes, little-endian layout)."""

    _fields_ = [
        ("Data1", wintypes.DWORD),
        ("Data2", wintypes.WORD),
        ("Data3", wintypes.WORD),
        ("Data4", ctypes.c_ubyte * 8),
    ]


def guid_from_string(value: str) -> GUID:
    """Builds a ``GUID`` from its canonical ``xxxxxxxx-....`` string."""
    return GUID.from_buffer_copy(uuid.UUID(str(value)).bytes_le)


def guid_to_string(value: GUID) -> str:
    """Returns the canonical lower-case string form of a ``GUID``."""
    return str(uuid.UUID(bytes_le=bytes(value)))


def _load_powrprof():
    if os.name != "nt":
        return None
    try:
        lib = ctypes.WinDLL("powrprof", use_last_error=True)
    except OSError as exc:  # pragma: no cover - Windows always ships powrprof
        logger.debug("PowrProf unavailable: %s", exc)
        return None

    lib.PowerGetActiveScheme.argtypes = [wintypes.HKEY, ctypes.POINTER(ctypes.POINTER(GUID))]
    lib.PowerGetActiveScheme.restype = wintypes.DWORD

    lib.PowerSetActiveScheme.argtypes = [wintypes.HKEY, ctypes.POINTER(GUID)]
    lib.PowerSetActiveScheme.restype = wintypes.DWORD

    for name in ("PowerWriteACValueIndex", "PowerWriteDCValueIndex"):
        fn = getattr(lib, name)
        fn.argtypes = [wintypes.HKEY, ctypes.POINTER(GUID), ctypes.POINTER(GUID), ctypes.POINTER(GUID), wintypes.DWORD]
        fn.restype = wintypes.DWORD

    for name in ("PowerReadACValueIndex", "PowerReadDCValueIndex"):
        fn = getattr(lib, name)
        fn.argtypes = [
            wintypes.HKEY,
            ctypes.POINTER(GUID),
            ctypes.POINTER(GUID),
            ctypes.POINTER(GUID),
            ctypes.POINTER(wintypes.DWORD),
        ]
        fn.restype = wintypes.DWORD

    lib.PowerDuplicateScheme.argtypes = [wintypes.HKEY, ctypes.POINTER(GUID), ctypes.POINTER(ctypes.POINTER(GUID))]
    lib.PowerDuplicateScheme.restype = wintypes.DWORD

    lib.PowerDeleteScheme.argtypes = [wintypes.HKEY, ctypes.POINTER(GUID)]
    lib.PowerDeleteScheme.restype = wintypes.DWORD

    lib.PowerEnumerate.argtypes = [
        wintypes.HKEY,
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        ctypes.c_ubyte,
        wintypes.DWORD,
        ctypes.c_void_p,
        ctypes.POINTER(wintypes.DWORD),
    ]
    lib.PowerEnumerate.restype = wintypes.DWORD

    lib.PowerWriteFriendlyName.argtypes = [
        wintypes.HKEY,
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        wintypes.LPCWSTR,
        wintypes.DWORD,
    ]
    lib.PowerWriteFriendlyName.restype = wintypes.DWORD

    lib.PowerWriteDescription.argtypes = [
        wintypes.HKEY,
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        wintypes.LPCWSTR,
        wintypes.DWORD,
    ]
    lib.PowerWriteDescription.restype = wintypes.DWORD

    lib.PowerReadFriendlyName.argtypes = [
        wintypes.HKEY,
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        ctypes.POINTER(GUID),
        ctypes.c_void_p,
        ctypes.POINTER(wintypes.DWORD),
    ]
    lib.PowerReadFriendlyName.restype = wintypes.DWORD

    return lib


_powrprof = _load_powrprof()
_kernel32 = ctypes.WinDLL("kernel32", use_last_error=True) if os.name == "nt" else None


def _powercfg(args: List[str], timeout: float = 20.0) -> bool:
    """Last-resort fallback used only when the native call failed."""
    try:
        subprocess.run(
            ["powercfg", *args],
            capture_output=True,
            check=False,
            timeout=timeout,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        return True
    except Exception as exc:  # pragma: no cover - defensive
        logger.debug("powercfg fallback %s failed: %s", args, exc)
        return False


def _free_guid(pointer) -> None:
    if _kernel32 is not None and pointer:
        try:
            _kernel32.LocalFree(pointer)
        except Exception:
            pass


def get_active_scheme() -> Optional[str]:
    """Returns the active power-scheme GUID without spawning ``powercfg``."""
    if _powrprof is None:
        return None
    pointer = ctypes.POINTER(GUID)()
    try:
        rc = _powrprof.PowerGetActiveScheme(None, ctypes.byref(pointer))
        if rc == ERROR_SUCCESS and pointer:
            return guid_to_string(pointer.contents)
        logger.debug("PowerGetActiveScheme failed (rc=%s).", rc)
    except Exception as exc:  # pragma: no cover - defensive
        logger.debug("PowerGetActiveScheme exception: %s", exc)
    finally:
        _free_guid(pointer)

    try:
        res = subprocess.run(
            ["powercfg", "/getactivescheme"],
            capture_output=True,
            text=True,
            errors="replace",
            check=False,
            timeout=15,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        for line in (res.stdout or "").splitlines():
            if "GUID:" in line or "GUID du mode" in line:
                raw = line.split(":", 1)[1].split("(")[0].strip()
                candidate = raw.split(" ")[0].strip()
                if len(candidate) == 36:
                    return candidate
    except Exception:
        pass
    return None


def resolve_scheme(scheme: Optional[str]) -> Optional[str]:
    """Resolves ``SCHEME_CURRENT``/aliases to a concrete scheme GUID."""
    if not scheme:
        return get_active_scheme()
    key = str(scheme).upper()
    if key == SCHEME_CURRENT:
        return get_active_scheme()
    if key in _SCHEME_ALIASES:
        return _SCHEME_ALIASES[key]
    return str(scheme)


def enumerate_schemes() -> List[str]:
    """Lists every registered power scheme (in-process)."""
    if _powrprof is None:
        return []
    schemes: List[str] = []
    index = 0
    while True:
        guid = GUID()
        size = wintypes.DWORD(ctypes.sizeof(GUID))
        rc = _powrprof.PowerEnumerate(None, None, None, ACCESS_SCHEME, index, ctypes.byref(guid), ctypes.byref(size))
        if rc == ERROR_NO_MORE_ITEMS:
            break
        if rc != ERROR_SUCCESS:
            logger.debug("PowerEnumerate stopped at index %s (rc=%s).", index, rc)
            break
        schemes.append(guid_to_string(guid))
        index += 1
    return schemes


def get_scheme_name(scheme: str) -> Optional[str]:
    """Returns the friendly name of a scheme (``None`` when unavailable)."""
    resolved = resolve_scheme(scheme)
    if _powrprof is None or not resolved:
        return None
    try:
        guid = guid_from_string(resolved)
        size = wintypes.DWORD(0)
        rc = _powrprof.PowerReadFriendlyName(None, ctypes.byref(guid), None, None, None, ctypes.byref(size))
        if rc != ERROR_SUCCESS or size.value == 0:
            return None
        buffer = ctypes.create_string_buffer(size.value)
        rc = _powrprof.PowerReadFriendlyName(None, ctypes.byref(guid), None, None, buffer, ctypes.byref(size))
        if rc != ERROR_SUCCESS:
            return None
        raw = buffer.raw[: size.value]
        return raw.decode("utf-16-le", errors="replace").split("\x00", 1)[0]
    except Exception as exc:  # pragma: no cover - defensive
        logger.debug("PowerReadFriendlyName(%s) exception: %s", scheme, exc)
    return None


def scheme_exists(scheme: str) -> bool:
    """True when the scheme GUID is registered on this machine."""
    target = str(scheme).lower()
    if _powrprof is not None:
        found = any(item == target for item in enumerate_schemes())
        if found:
            return True
    # Fallback keeps the old behaviour on a build where enumeration fails.
    try:
        res = subprocess.run(
            ["powercfg", "/list"],
            capture_output=True,
            text=True,
            errors="replace",
            check=False,
            timeout=15,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        return target in (res.stdout or "").lower()
    except Exception:
        return False


def write_value(scheme: Optional[str], subgroup: str, setting: str, value: int, ac: bool = True) -> bool:
    """Writes one AC or DC power-setting value in-process."""
    resolved = resolve_scheme(scheme)
    if _powrprof is not None and resolved:
        try:
            scheme_guid = guid_from_string(resolved)
            subgroup_guid = guid_from_string(subgroup)
            setting_guid = guid_from_string(setting)
            payload = wintypes.DWORD(int(value))
            fn = _powrprof.PowerWriteACValueIndex if ac else _powrprof.PowerWriteDCValueIndex
            rc = fn(
                None,
                ctypes.byref(scheme_guid),
                ctypes.byref(subgroup_guid),
                ctypes.byref(setting_guid),
                payload,
            )
            if rc == ERROR_SUCCESS:
                return True
            logger.debug("PowerWrite%sValueIndex(%s/%s) rc=%s", "AC" if ac else "DC", subgroup, setting, rc)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug("PowerWrite%sValueIndex exception: %s", "AC" if ac else "DC", exc)

    flag = "/setacvalueindex" if ac else "/setdcvalueindex"
    return _powercfg([flag, scheme or SCHEME_CURRENT, subgroup, setting, str(int(value))])


def write_ac_dc(scheme: Optional[str], subgroup: str, setting: str, value: int) -> bool:
    """Writes the same value to both the AC and DC slots."""
    ac_ok = write_value(scheme, subgroup, setting, value, ac=True)
    dc_ok = write_value(scheme, subgroup, setting, value, ac=False)
    return ac_ok and dc_ok


def read_value(scheme: Optional[str], subgroup: str, setting: str, ac: bool = True) -> Optional[int]:
    """Reads one AC or DC power-setting value (used by diagnostics/tests)."""
    resolved = resolve_scheme(scheme)
    if _powrprof is None or not resolved:
        return None
    try:
        scheme_guid = guid_from_string(resolved)
        subgroup_guid = guid_from_string(subgroup)
        setting_guid = guid_from_string(setting)
        payload = wintypes.DWORD(0)
        fn = _powrprof.PowerReadACValueIndex if ac else _powrprof.PowerReadDCValueIndex
        rc = fn(
            None,
            ctypes.byref(scheme_guid),
            ctypes.byref(subgroup_guid),
            ctypes.byref(setting_guid),
            ctypes.byref(payload),
        )
        if rc == ERROR_SUCCESS:
            return int(payload.value)
    except Exception as exc:  # pragma: no cover - defensive
        logger.debug("PowerRead%sValueIndex exception: %s", "AC" if ac else "DC", exc)
    return None


def set_active_scheme(scheme: str) -> bool:
    """Activates a power scheme without a child process."""
    resolved = resolve_scheme(scheme)
    if _powrprof is not None and resolved:
        try:
            guid = guid_from_string(resolved)
            rc = _powrprof.PowerSetActiveScheme(None, ctypes.byref(guid))
            if rc == ERROR_SUCCESS:
                return True
            logger.debug("PowerSetActiveScheme(%s) rc=%s", resolved, rc)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug("PowerSetActiveScheme exception: %s", exc)
    return _powercfg(["/setactive", scheme])


def duplicate_scheme(source: str, name: str, description: str = "") -> Optional[str]:
    """Duplicates a scheme and names it, returning the new GUID."""
    if _powrprof is not None:
        pointer = ctypes.POINTER(GUID)()
        try:
            source_guid = guid_from_string(source)
            rc = _powrprof.PowerDuplicateScheme(None, ctypes.byref(source_guid), ctypes.byref(pointer))
            if rc == ERROR_SUCCESS and pointer:
                new_guid = guid_to_string(pointer.contents)
                try:
                    _powrprof.PowerWriteFriendlyName(
                        None,
                        pointer,
                        None,
                        None,
                        name,
                        (len(name) + 1) * ctypes.sizeof(ctypes.c_wchar),
                    )
                    if description:
                        _powrprof.PowerWriteDescription(
                            None,
                            pointer,
                            None,
                            None,
                            description,
                            (len(description) + 1) * ctypes.sizeof(ctypes.c_wchar),
                        )
                except Exception as exc:  # pragma: no cover - naming is cosmetic
                    logger.debug("Could not name duplicated scheme: %s", exc)
                return new_guid
            logger.debug("PowerDuplicateScheme(%s) rc=%s", source, rc)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug("PowerDuplicateScheme exception: %s", exc)
        finally:
            _free_guid(pointer)

    # Fallback: parse the localised powercfg output.
    try:
        res = subprocess.run(
            ["powercfg", "/duplicatescheme", source],
            capture_output=True,
            text=True,
            errors="replace",
            check=False,
            timeout=20,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        for line in (res.stdout or "").splitlines():
            if "GUID:" in line or "GUID du mode" in line:
                raw = line.split(":", 1)[1].split("(")[0].strip()
                candidate = raw.split(" ")[0].strip()
                if len(candidate) == 36:
                    _powercfg(["/changename", candidate, name, description or name])
                    return candidate
    except Exception as exc:
        logger.debug("powercfg duplicate fallback failed: %s", exc)
    return None


def delete_scheme(scheme: str) -> bool:
    """Deletes a power scheme (native call, with powercfg fallback)."""
    if _powrprof is not None:
        try:
            guid = guid_from_string(scheme)
            rc = _powrprof.PowerDeleteScheme(None, ctypes.byref(guid))
            if rc == ERROR_SUCCESS:
                return True
            logger.debug("PowerDeleteScheme(%s) rc=%s", scheme, rc)
        except Exception as exc:  # pragma: no cover - defensive
            logger.debug("PowerDeleteScheme exception: %s", exc)
    return _powercfg(["/delete", scheme])


def iter_scheme_guids() -> Iterable[str]:
    """Convenience iterator over the registered schemes."""
    return iter(enumerate_schemes())


__all__ = [
    "SCHEME_CURRENT",
    "GUID",
    "delete_scheme",
    "duplicate_scheme",
    "enumerate_schemes",
    "get_active_scheme",
    "get_scheme_name",
    "guid_from_string",
    "guid_to_string",
    "iter_scheme_guids",
    "read_value",
    "resolve_scheme",
    "scheme_exists",
    "set_active_scheme",
    "write_ac_dc",
    "write_value",
]
