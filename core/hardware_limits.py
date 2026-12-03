"""
Kixou Control Center - Fine-grained Hardware Limits
Manual GPU board power limit (NVML) and CPU maximum processor state (powercfg),
independent from the master ULTRA_ECO / LIGHT_ECO / STOCK profiles.

Values are persisted in limits_config.json and re-applied after every profile
change (profile switches reset TDP/CPU caps, so we restore the user's intent).
"""

from __future__ import annotations

import logging
import re
import subprocess
import threading
from pathlib import Path
from typing import Any, Dict, Optional

from core.state_store import get_state_store

logger = logging.getLogger("Kixou.HardwareLimits")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "limits_config.json"

SUB_PROCESSOR = "54533251-82be-4824-96c1-47b60b740d00"
PROCTHROTTLEMAX = "bc5038f7-23e0-4960-96da-33abaf5935ec"
PERFBOOSTMODE = "be337238-0d82-4146-a960-4f3749d470c7"

# While the Mobile Hotspot is sharing the link, never let the CPU max state fall
# below this floor: at 5% the ICS/DHCP/DNS stack cannot answer clients in time and
# the "partage de connexion" appears to be cut. 25% is still an extreme power cap.
HOTSPOT_MIN_CPU_PERCENT = 25


def _hotspot_guard_active() -> bool:
    """True when connection sharing is currently active."""
    try:
        from core.network_fortress import network_fortress

        return bool(network_fortress.is_hotspot_running())
    except Exception:
        return False


_AC_INDEX_RE = re.compile(
    r"(?:AC|alternatif|Wechselstrom|corriente alterna|alternata|wisselstroom)[^\n]*?0x([0-9a-fA-F]+)", re.IGNORECASE
)
_GUID_RE = re.compile(r"([0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})")


class HardwareLimits:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self.config: Dict[str, Any] = {
            "gpu_watts": None,
            "cpu_max_percent": None,
            "cpu_boost": None,
        }
        self._load()

    # ------------------------------------------------------------------ config
    def _load(self) -> None:
        try:
            data = get_state_store(CONFIG_FILE).load()
            if isinstance(data, dict):
                self.config.update(data)
        except Exception as exc:
            logger.debug(f"limits config load: {exc}")

    def save_config(self) -> None:
        try:
            get_state_store(CONFIG_FILE).save(self.config)
        except Exception as exc:
            logger.error(f"limits config save: {exc}")

    # --------------------------------------------------------------- GPU (NVML)
    def _gpu_bounds(self) -> Dict[str, float]:
        gpu = None
        try:
            from core.gpu_optimizer import gpu_optimizer

            gpu = gpu_optimizer
        except Exception:
            gpu = None

        minimum = float(getattr(gpu, "_min_power_limit_watts", 50.0) or 50.0)
        default = float(getattr(gpu, "_default_power_limit_watts", 160.0) or 160.0)
        maximum = default
        handle = getattr(gpu, "_nvml_handle", None)
        initialized = bool(getattr(gpu, "_nvml_initialized", False))
        if initialized and handle is not None:
            try:
                import pynvml

                min_mw, max_mw = pynvml.nvmlDeviceGetPowerManagementLimitConstraints(handle)
                minimum = round(min_mw / 1000.0, 1)
                maximum = round(max_mw / 1000.0, 1)
                try:
                    default = round(pynvml.nvmlDeviceGetPowerManagementDefaultLimit(handle) / 1000.0, 1)
                except Exception:
                    current_mw = pynvml.nvmlDeviceGetPowerManagementLimit(handle)
                    default = round(current_mw / 1000.0, 1)
            except Exception as exc:
                logger.debug(f"NVML power bounds: {exc}")
        return {
            "min_watts": minimum,
            "max_watts": maximum,
            "default_watts": default,
            "active": initialized,
        }

    def _gpu_current_watts(self) -> Optional[float]:
        try:
            from core.gpu_optimizer import gpu_optimizer

            if gpu_optimizer._nvml_initialized and gpu_optimizer._nvml_handle is not None:
                import pynvml

                return round(pynvml.nvmlDeviceGetPowerManagementLimit(gpu_optimizer._nvml_handle) / 1000.0, 1)
        except Exception:
            pass
        return None

    def set_gpu_power_limit(self, watts: float) -> Dict[str, Any]:
        bounds = self._gpu_bounds()
        minimum = bounds["min_watts"]
        maximum = bounds["max_watts"]
        target = round(max(minimum, min(maximum, float(watts))), 0)
        applied = False
        try:
            from core.gpu_optimizer import gpu_optimizer

            if gpu_optimizer._nvml_initialized and gpu_optimizer._nvml_handle is not None:
                import pynvml

                pynvml.nvmlDeviceSetPowerManagementLimit(gpu_optimizer._nvml_handle, int(target * 1000))
                applied = True
            else:
                result = subprocess.run(
                    ["nvidia-smi", "-pl", str(int(target))],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                applied = result.returncode == 0
        except Exception as exc:
            logger.warning(f"GPU power limit set failed: {exc}")

        if not applied:
            try:
                result = subprocess.run(
                    ["nvidia-smi", "-pl", str(int(target))],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                applied = result.returncode == 0
            except Exception as exc:
                logger.warning(f"nvidia-smi power limit failed: {exc}")

        with self._lock:
            self.config["gpu_watts"] = float(target) if applied else self.config.get("gpu_watts")
            self.save_config()
        if applied:
            logger.info(f"[+] GPU power limit set to {int(target)} W")
        return {"applied": applied, "watts": target, **bounds}

    # ----------------------------------------------------------------- CPU cap
    def _active_scheme(self) -> Optional[str]:
        try:
            result = subprocess.run(
                ["powercfg", "/getactivescheme"],
                capture_output=True,
                text=True,
                errors="replace",
                check=False,
            )
            match = _GUID_RE.search(result.stdout)
            if match:
                return match.group(1)
        except Exception as exc:
            logger.debug(f"powercfg active scheme: {exc}")
        return None

    def _read_setting_ac(self, setting_guid: str) -> Optional[int]:
        """Reads ACSettingIndex from the registry (locale independent)."""
        scheme = self._active_scheme()
        if not scheme:
            return None
        try:
            import winreg

            path = (
                rf"SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes"
                rf"\{scheme}\{SUB_PROCESSOR}\{setting_guid}"
            )
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, path) as key:
                value, _ = winreg.QueryValueEx(key, "ACSettingIndex")
                return int(value)
        except Exception as exc:
            logger.debug(f"registry ACSettingIndex {setting_guid}: {exc}")
        return None

    def _read_setting_fallback(self, setting_guid: str) -> Optional[int]:
        try:
            result = subprocess.run(
                ["powercfg", "/q", "SCHEME_CURRENT", SUB_PROCESSOR, setting_guid],
                capture_output=True,
                text=True,
                errors="replace",
                check=False,
            )
            match = _AC_INDEX_RE.search(result.stdout)
            if match:
                return int(match.group(1), 16)
        except Exception as exc:
            logger.debug(f"powercfg read: {exc}")
        return None

    def _read_cpu_percent(self) -> Optional[int]:
        value = self._read_setting_ac(PROCTHROTTLEMAX)
        if value is None:
            value = self._read_setting_fallback(PROCTHROTTLEMAX)
        return value

    def set_cpu_max_percent(self, percent: float) -> Dict[str, Any]:
        requested = int(max(5.0, min(100.0, float(percent))))
        guard = _hotspot_guard_active()
        percent = max(requested, HOTSPOT_MIN_CPU_PERCENT) if guard else requested
        if percent != requested:
            logger.info(
                f"[+] Hotspot guard: CPU max state kept at {percent}% "
                f"(requested {requested}%) so connection sharing stays alive."
            )
        applied = True
        for target in ("/setacvalueindex", "/setdcvalueindex"):
            try:
                result = subprocess.run(
                    ["powercfg", target, "SCHEME_CURRENT", SUB_PROCESSOR, PROCTHROTTLEMAX, str(percent)],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                applied = applied and result.returncode == 0
            except Exception as exc:
                logger.warning(f"powercfg {target}: {exc}")
                applied = False
        subprocess.run(["powercfg", "/setactive", "SCHEME_CURRENT"], capture_output=True, check=False)
        with self._lock:
            if applied:
                self.config["cpu_max_percent"] = percent
                self.save_config()
        if applied:
            logger.info(f"[+] CPU maximum processor state set to {percent}%")
        return {
            "applied": applied,
            "max_percent": percent,
            "requested_percent": requested,
            "hotspot_guard": guard,
            "current_percent": self._read_cpu_percent(),
        }

    def _read_boost(self) -> Optional[bool]:
        value = self._read_setting_ac(PERFBOOSTMODE)
        if value is None:
            value = self._read_setting_fallback(PERFBOOSTMODE)
        if value is None:
            return None
        return int(value) != 0

    def set_cpu_boost(self, enabled: bool) -> Dict[str, Any]:
        value = "1" if enabled else "0"
        applied = True
        for target in ("/setacvalueindex", "/setdcvalueindex"):
            try:
                result = subprocess.run(
                    ["powercfg", target, "SCHEME_CURRENT", SUB_PROCESSOR, PERFBOOSTMODE, value],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                applied = applied and result.returncode == 0
            except Exception:
                applied = False
        subprocess.run(["powercfg", "/setactive", "SCHEME_CURRENT"], capture_output=True, check=False)
        with self._lock:
            if applied:
                self.config["cpu_boost"] = bool(enabled)
                self.save_config()
        return {"applied": applied, "boost_enabled": bool(enabled), "current_boost": self._read_boost()}

    # -------------------------------------------------------------------- state
    def get_status(self) -> Dict[str, Any]:
        gpu = self._gpu_bounds()
        current_gpu = self._gpu_current_watts()
        cpu_percent = self._read_cpu_percent()
        boost = self._read_boost()
        return {
            "gpu": {
                **gpu,
                "current_watts": current_gpu,
                "configured_watts": self.config.get("gpu_watts"),
            },
            "cpu": {
                "max_percent": cpu_percent if cpu_percent is not None else self.config.get("cpu_max_percent"),
                "configured_percent": self.config.get("cpu_max_percent"),
                "boost_enabled": boost if boost is not None else self.config.get("cpu_boost"),
                "configured_boost": self.config.get("cpu_boost"),
            },
        }

    def reset_limits(self) -> Dict[str, Any]:
        """Clears the persisted custom limits and restores vendor defaults."""
        bounds = self._gpu_bounds()
        target = bounds.get("default_watts") or bounds.get("max_watts") or 160.0
        gpu = self.set_gpu_power_limit(float(target))
        cpu = self.set_cpu_max_percent(100.0)
        boost = self.set_cpu_boost(True)
        with self._lock:
            self.config = {"gpu_watts": None, "cpu_max_percent": None, "cpu_boost": None}
            self.save_config()
        return {
            "applied": bool(gpu.get("applied")),
            "gpu": gpu,
            "cpu": cpu,
            "boost": boost,
        }

    def apply_saved(self, include_gpu: bool = True, include_cpu: bool = True) -> None:
        """Re-applies persisted limits (called after every profile switch)."""
        watts = self.config.get("gpu_watts")
        percent = self.config.get("cpu_max_percent")
        boost = self.config.get("cpu_boost")
        if include_gpu and watts is not None:
            self.set_gpu_power_limit(float(watts))
        if include_cpu and percent is not None:
            self.set_cpu_max_percent(float(percent))
        if include_cpu and boost is not None:
            self.set_cpu_boost(bool(boost))


hardware_limits = HardwareLimits()
