"""Per-process GPU usage from the Windows performance counters.

Windows publishes ``GPU Engine`` and ``GPU Process Memory`` counters for every
WDDM adapter. They give the same numbers Task Manager shows, for NVIDIA, AMD and
Intel, without a vendor SDK. PDH is called through ctypes: spawning PowerShell
every few seconds would cost more than the monitoring itself.

The module degrades to an empty mapping on non-Windows systems, on older Windows
builds without the GPU counters, or when a driver refuses access.
"""

from __future__ import annotations

import ctypes
import logging
import re
import shutil
import subprocess
import sys
import time
from typing import Any, Dict, List, Optional, Set, Tuple

logger = logging.getLogger("Kixou.GpuProcesses")

_PID_RE = re.compile(r"pid_(\d+)", re.IGNORECASE)
# PDH_MORE_DATA (0x800007D2) as a signed LONG, which is what PDH returns.
_PDH_MORE_DATA = ctypes.c_int32(0x800007D2).value
_PDH_FMT_DOUBLE = 0x00000200
_SUCCESS = 0
_QUERY_SEPARATOR = 0.10

_GPU_ENGINE_COUNTER = r"\GPU Engine(*)\Utilization Percentage"
_GPU_DEDICATED_COUNTER = r"\GPU Process Memory(*)\Dedicated Usage"


class _PdhCounterValue(ctypes.Structure):
    """PDH_FMT_COUNTERVALUE, reduced to the double member we request."""

    _fields_ = [
        ("status", ctypes.c_ulong),
        ("double_value", ctypes.c_double),
    ]


class _PdhCounterValueItem(ctypes.Structure):
    """PDH_FMT_COUNTERVALUE_ITEM_W for a wildcard counter."""

    _fields_ = [
        ("name", ctypes.c_wchar_p),
        ("value", _PdhCounterValue),
    ]


def _load_pdh() -> Any:
    if sys.platform != "win32":
        return None
    try:
        pdh = ctypes.WinDLL("pdh")
        pdh.PdhOpenQueryW.argtypes = [ctypes.c_wchar_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_void_p)]
        pdh.PdhOpenQueryW.restype = ctypes.c_long
        pdh.PdhAddEnglishCounterW.argtypes = [
            ctypes.c_void_p,
            ctypes.c_wchar_p,
            ctypes.c_size_t,
            ctypes.POINTER(ctypes.c_void_p),
        ]
        pdh.PdhAddEnglishCounterW.restype = ctypes.c_long
        pdh.PdhCollectQueryData.argtypes = [ctypes.c_void_p]
        pdh.PdhCollectQueryData.restype = ctypes.c_long
        pdh.PdhGetFormattedCounterArrayW.argtypes = [
            ctypes.c_void_p,
            ctypes.c_ulong,
            ctypes.POINTER(ctypes.c_ulong),
            ctypes.POINTER(ctypes.c_ulong),
            ctypes.c_void_p,
        ]
        pdh.PdhGetFormattedCounterArrayW.restype = ctypes.c_long
        pdh.PdhCloseQuery.argtypes = [ctypes.c_void_p]
        pdh.PdhCloseQuery.restype = ctypes.c_long
        return pdh
    except (AttributeError, OSError):
        return None


_PDH = _load_pdh()


def _read_array(counter: Any) -> List[Tuple[str, float]]:
    """Reads one wildcard counter from the already-collected query."""
    size = ctypes.c_ulong(0)
    count = ctypes.c_ulong(0)
    status = _PDH.PdhGetFormattedCounterArrayW(counter, _PDH_FMT_DOUBLE, ctypes.byref(size), ctypes.byref(count), None)
    if status != _PDH_MORE_DATA or not size.value:
        return []
    buffer = ctypes.create_string_buffer(size.value)
    status = _PDH.PdhGetFormattedCounterArrayW(
        counter, _PDH_FMT_DOUBLE, ctypes.byref(size), ctypes.byref(count), buffer
    )
    if status != _SUCCESS:
        return []
    items = ctypes.cast(buffer, ctypes.POINTER(_PdhCounterValueItem))
    values: List[Tuple[str, float]] = []
    for index in range(count.value):
        item = items[index]
        if item.value.status != 0:
            continue
        values.append((item.name or "", float(item.value.double_value)))
    return values


def _read_counters(paths: List[str]) -> Dict[str, List[Tuple[str, float]]]:
    """Collects several wildcard counters in one PDH query and one time window."""
    empty = {path: [] for path in paths}
    if _PDH is None or not paths:
        return empty
    query = ctypes.c_void_p()
    try:
        if _PDH.PdhOpenQueryW(None, 0, ctypes.byref(query)) != _SUCCESS:
            return empty
        counters: List[Tuple[str, Any]] = []
        for path in paths:
            counter = ctypes.c_void_p()
            if _PDH.PdhAddEnglishCounterW(query, path, 0, ctypes.byref(counter)) == _SUCCESS:
                counters.append((path, counter))
        if not counters:
            return empty
        if _PDH.PdhCollectQueryData(query) != _SUCCESS:
            return empty
        # Rate counters need two samples; memory gauges are stable across both.
        time.sleep(_QUERY_SEPARATOR)
        if _PDH.PdhCollectQueryData(query) != _SUCCESS:
            return empty
        return {path: _read_array(counter) for path, counter in counters}
    except Exception as exc:  # pragma: no cover - defensive, driver dependent
        logger.debug("GPU counters unavailable: %s", exc)
        return empty
    finally:
        if query:
            try:
                _PDH.PdhCloseQuery(query)
            except Exception:
                pass


def _instance_pid(instance: str) -> Optional[int]:
    match = _PID_RE.search(instance)
    if not match:
        return None
    try:
        return int(match.group(1))
    except ValueError:
        return None


def _nvidia_smi_apps() -> Dict[int, Dict[str, float]]:
    """Fallback for systems where the WDDM counters are missing.

    ``nvidia-smi`` only sees CUDA/compute allocations, so GPU load stays at 0.
    """
    exe = shutil.which("nvidia-smi")
    if not exe:
        return {}
    try:
        result = subprocess.run(
            [exe, "--query-compute-apps=pid,used_memory", "--format=csv,noheader,nounits"],
            capture_output=True,
            text=True,
            timeout=2,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return {}
    apps: Dict[int, Dict[str, float]] = {}
    for line in (result.stdout or "").splitlines():
        parts = [part.strip() for part in line.split(",")]
        if len(parts) < 2:
            continue
        try:
            pid = int(parts[0])
            used_mb = float(parts[1])
        except ValueError:
            continue
        if pid > 0:
            apps[pid] = {"gpu_percent": 0.0, "vram_mb": used_mb, "shared_gpu_mb": 0.0}
    return apps


def _aggregate_gpu_values(values: Dict[str, List[Tuple[str, float]]]) -> Dict[int, Dict[str, float]]:
    """Sums engine and memory instances per PID, then caps GPU load at 100 %."""
    result: Dict[int, Dict[str, float]] = {}
    for instance, value in values.get(_GPU_ENGINE_COUNTER, []):
        pid = _instance_pid(instance)
        if pid is None or not (0.0 <= value <= 10_000.0):
            continue
        entry = result.setdefault(pid, {"gpu_percent": 0.0, "vram_mb": 0.0, "shared_gpu_mb": 0.0})
        entry["gpu_percent"] += value

    for instance, value in values.get(_GPU_DEDICATED_COUNTER, []):
        pid = _instance_pid(instance)
        if pid is None or value <= 0:
            continue
        entry = result.setdefault(pid, {"gpu_percent": 0.0, "vram_mb": 0.0, "shared_gpu_mb": 0.0})
        entry["vram_mb"] += value / (1024.0 * 1024.0)

    for entry in result.values():
        entry["gpu_percent"] = round(min(100.0, entry["gpu_percent"]), 1)
        entry["vram_mb"] = round(entry["vram_mb"], 1)
        entry["shared_gpu_mb"] = round(entry["shared_gpu_mb"], 1)
    return result


_PROCESS_CPU_COUNTER = "\\Process(*)\\% Processor Time"
_INSTANCE_SUFFIX_RE = re.compile(r"#\d+$")


def sample_process_cpu() -> Dict[str, float]:
    """CPU usage per executable name, from the PDH ``Process`` counter.

    ``psutil`` opens one handle per process to read ``cpu_times`` (~700 ms for
    240 processes on the reference machine). The wildcard counter returns every
    instance in one query (~60 ms), and aggregating by name is exactly what the
    energy sampler needs, so no pid mapping is required. Duplicate instances
    (``chrome#3``) are summed.
    """
    values = _read_counters([_PROCESS_CPU_COUNTER]).get(_PROCESS_CPU_COUNTER, [])
    totals: Dict[str, float] = {}
    for instance, value in values:
        name = _INSTANCE_SUFFIX_RE.sub("", str(instance)).strip().lower()
        if not name or name in ("_total", "idle"):
            continue
        if value > 0.0:
            totals[name] = totals.get(name, 0.0) + float(value)
    return totals


def sample_process_gpu() -> Dict[int, Dict[str, float]]:
    """Returns ``pid -> {gpu_percent, vram_mb, shared_gpu_mb}``.

    A process can own several engine and memory counter instances (3D, copy,
    video decode, several adapters), so values are summed per PID.
    """
    if sys.platform != "win32":
        return {}

    try:
        result = _aggregate_gpu_values(_read_counters([_GPU_ENGINE_COUNTER, _GPU_DEDICATED_COUNTER]))
    except Exception as exc:  # pragma: no cover - defensive
        logger.debug("Per-process GPU sampling failed: %s", exc)
        return {}
    if result:
        return result
    return _nvidia_smi_apps()


# -----------------------------------------------------------------------------
# Visible windows (used to tell applications from background services)
# -----------------------------------------------------------------------------
_window_lock = None
_window_cache: Tuple[float, Set[int]] = (0.0, set())


def _window_mutex():
    global _window_lock
    if _window_lock is None:
        import threading

        _window_lock = threading.Lock()
    return _window_lock


def visible_window_pids(max_age: float = 2.0) -> Set[int]:
    """PIDs that own a visible, titled top-level window."""
    global _window_cache
    if sys.platform != "win32":
        return set()
    now = time.monotonic()
    cached_at, cached = _window_cache
    if now - cached_at < max_age:
        return set(cached)
    with _window_mutex():
        cached_at, cached = _window_cache
        if now - cached_at < max_age:
            return set(cached)
        pids: Set[int] = set()
        try:
            import win32gui
            import win32process

            def _visit(hwnd: int, _extra: Any) -> bool:
                try:
                    if win32gui.IsWindowVisible(hwnd) and win32gui.GetWindowTextLength(hwnd) > 0:
                        _thread, pid = win32process.GetWindowThreadProcessId(hwnd)
                        if pid:
                            pids.add(int(pid))
                except Exception:
                    pass
                return True

            win32gui.EnumWindows(_visit, None)
        except Exception:
            pids = set()
        _window_cache = (now, pids)
        return set(pids)
