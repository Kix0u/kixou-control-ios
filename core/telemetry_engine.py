"""
Kixou Control Center - Ring-0 Hardware Telemetry & Energy Engine
Interfaces with LibreHardwareMonitorLib (Ring0), NVIDIA NVML (pynvml),
and psutil/WMI to stream real-time metrics with adaptive low-overhead polling.
"""

import os
import sys
import time
import math
import logging
import threading
from pathlib import Path
from typing import Dict, Any, List, Optional

from core.power_meter import power_meter
from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.Telemetry")

BASE_DIR = Path(__file__).resolve().parent.parent
LIB_DIR = BASE_DIR / "lib"
LHM_DLL_PATH = LIB_DIR / "LibreHardwareMonitorLib.dll"

# Baseline stock power for Ryzen 9 5900X + RTX 4060 Ti idle (Watts)
BASELINE_STOCK_IDLE_WATTS = 115.0

# Lifetime energy-savings counter, written by the process that owns the server.
SAVED_ENERGY_FILE = BASE_DIR / "energy_saved.json"
SAVED_ENERGY_FLUSH_SECONDS = 60.0

# LibreHardwareMonitor ``Update()`` is by far the most expensive call of a
# telemetry tick: measured at ~55 ms for the 5900X and ~78 ms for the 4060 Ti on
# the reference machine, i.e. 13 % of one core at the 1 s polling rate, on a PC
# tuned for low idle power. NVML already reports the live GPU values (power,
# temperature, clocks, VRAM, fan, P-state) and storage temperatures move slowly,
# so each hardware group is refreshed on its own interval and the last values
# are reused in between. That keeps temperatures and power fresh enough for the
# 2 s thermal watchdog while the average sweep cost drops by ~5x.
LHM_REFRESH_SECONDS = {"cpu": 2.0, "gpu": 6.0, "storage": 10.0, "other": 10.0}

# Sensor validation rules, resolved once when the catalog is built.
_ANY = ("any",)
_POS = ("pos",)
_VCORE = ("range", 0.45, 1.50)


class TelemetryEngine:
    """
    Background worker aggregating CPU, GPU, Memory, Storage, and Network
    telemetry with adaptive sensor sampling.
    """

    def __init__(self, poll_interval: float = 1.0):
        self.poll_interval = poll_interval
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self._lock = threading.Lock()

        # Telemetry State
        self._cumulative_wh_saved = 0.0
        self._lifetime_wh_saved = self._load_lifetime_wh_saved()
        self._persist_savings = False
        self._last_saved_flush = time.time()
        self._last_tick_time = time.time()
        self._last_net_io: Dict[str, Any] = {}
        self._last_disk_io: Dict[str, Any] = {}

        # Adaptive Polling State
        self._active_listeners = 0
        self._screen_on = True

        # Sensor backends
        self._lhm_computer = None
        # LHM identifier -> catalogued sensors, node and last refresh time.
        self._lhm_nodes: Dict[str, Dict[str, Any]] = {}
        self._lhm_values: Dict[str, float] = {}
        self._nvml_initialized = False
        self._nvml_handle = None
        self._wmi_service = None

        self._init_lhm()
        self._init_nvml()
        self._init_wmi()

        # Cached snapshot
        self._latest_telemetry: Dict[str, Any] = self._generate_default_snapshot()

    # -------------------------------------------------------------------------
    # Lifetime energy savings (survives service restarts)
    # -------------------------------------------------------------------------
    def _load_lifetime_wh_saved(self) -> float:
        data = atomic_read_json(SAVED_ENERGY_FILE, {})
        if isinstance(data, dict):
            try:
                return max(0.0, float(data.get("wh_saved", 0.0) or 0.0))
            except (TypeError, ValueError):
                pass
        return 0.0

    def _flush_lifetime_wh_saved(self) -> None:
        try:
            atomic_write_json(
                SAVED_ENERGY_FILE,
                {"wh_saved": round(self._lifetime_wh_saved, 3), "updated_at": time.time()},
            )
        except Exception as exc:
            logger.debug("Could not persist lifetime savings: %s", exc)

    def enable_savings_persistence(self) -> None:
        """Allow this instance to write the shared counter.

        Only the process that owns the web server may persist. The TUI starts
        its own telemetry instance when it attaches to the service; it reads the
        last checkpoint but must never rewrite it, otherwise the two counters
        would race and the lifetime total could move backwards.
        """
        self._persist_savings = True

    def _maybe_flush_lifetime_wh_saved(self) -> None:
        if not self._persist_savings:
            return
        now = time.time()
        if now - self._last_saved_flush < SAVED_ENERGY_FLUSH_SECONDS:
            return
        self._last_saved_flush = now
        self._flush_lifetime_wh_saved()

    # -------------------------------------------------------------------------
    # Sensor Backend Initialization
    # -------------------------------------------------------------------------
    def _init_lhm(self) -> None:
        """Loads LibreHardwareMonitorLib.dll via pythonnet if available."""
        if not LHM_DLL_PATH.exists():
            # Check bin fallback
            bin_path = BASE_DIR / "bin" / "LibreHardwareMonitorLib.dll"
            if bin_path.exists():
                dll_target = bin_path
            else:
                logger.info("LibreHardwareMonitorLib.dll not present in lib/. Will use NVML + psutil fallback.")
                return
        else:
            dll_target = LHM_DLL_PATH

        try:
            import clr

            clr.AddReference(str(dll_target.resolve()))
            from LibreHardwareMonitor.Hardware import Computer

            self._lhm_computer = Computer()
            self._lhm_computer.IsCpuEnabled = True
            self._lhm_computer.IsMotherboardEnabled = True
            self._lhm_computer.IsStorageEnabled = True
            self._lhm_computer.IsGpuEnabled = True
            self._lhm_computer.IsControllerEnabled = True
            self._lhm_computer.Open()
            logger.info(f"LibreHardwareMonitor initialized successfully from {dll_target.name}.")
        except Exception as e:
            logger.warning(f"Could not initialize LibreHardwareMonitor: {e}. Falling back.")
            self._lhm_computer = None

    def _init_nvml(self) -> None:
        """Initializes NVIDIA Management Library for GPU telemetry."""
        try:
            import warnings

            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                import pynvml
            pynvml.nvmlInit()
            device_count = pynvml.nvmlDeviceGetCount()
            if device_count > 0:
                self._nvml_handle = pynvml.nvmlDeviceGetHandleByIndex(0)
                self._nvml_initialized = True
                name = pynvml.nvmlDeviceGetName(self._nvml_handle)
                if isinstance(name, bytes):
                    name = name.decode("utf-8")
                logger.info(f"NVML initialized for GPU: {name}")
        except Exception as e:
            logger.debug(f"NVML initialization: {e}")
            self._nvml_initialized = False

    def _init_wmi(self) -> None:
        """Initializes WMI connection for hardware fallback queries."""
        try:
            import wmi

            self._wmi_service = wmi.WMI()
        except Exception:
            pass

    # -------------------------------------------------------------------------
    # Adaptive Polling Control
    # -------------------------------------------------------------------------
    def set_active_listeners(self, count: int, screen_on: bool = True) -> None:
        """
        Adjusts polling rate dynamically:
        1.0s when Safari WebSocket or TUI is active, or screen is on.
        15.0s when no Safari clients are connected and screen is off (<0.1% CPU overhead).
        """
        self._active_listeners = max(0, count)
        self._screen_on = screen_on
        if self._active_listeners > 0 or self._screen_on:
            self.poll_interval = 1.0
        else:
            self.poll_interval = 15.0

    # -------------------------------------------------------------------------
    # Default Snapshot Structure
    # -------------------------------------------------------------------------
    def _generate_default_snapshot(self) -> Dict[str, Any]:
        """Provides zeroed/safe initial structure matching frontend contract."""
        try:
            from core.system_profile import get_system_profile

            profile = get_system_profile()
        except Exception:
            profile = {}
        cpu_model = profile.get("cpu_name") or "CPU"
        gpu_model = profile.get("gpu_name") or "GPU"
        wifi_name = profile.get("wifi_name") or "Wi-Fi"
        wan_name = profile.get("wan_name") or "Ethernet"
        thread_count = int(profile.get("cpu_threads") or 24)
        half = max(1, thread_count // 2)
        return {
            "timestamp": time.time(),
            "power": {
                "total_wall_watts": 45.0,
                "cpu_package_watts": 15.0,
                "cpu_core_watts": 8.0,
                "cpu_soc_watts": 7.0,
                "gpu_board_watts": 10.5,
                "misc_platform_watts": 19.5,
                "cumulative_wh_saved": 0.0,
                "lifetime_wh_saved": 0.0,
                "baseline_watts": BASELINE_STOCK_IDLE_WATTS,
                "source": "estimate",
                "measured_watts": None,
            },
            "cpu": {
                "model": cpu_model,
                "total_usage_pct": 2.5,
                "vcore_volts": 0.85,
                "package_temp_c": 42.0,
                "ccd0_temp_c": 41.5,
                "ccd1_temp_c": 36.0,
                "fan_rpm": 0,
                "avg_frequency_mhz": 1800,
                "parked_threads_count": max(0, thread_count - 2),
                "active_threads_count": min(2, thread_count),
                "threads": [
                    {
                        "thread_id": i,
                        "ccd": 0 if i < half else 1,
                        "usage_pct": 2.0 if i < 2 else 0.0,
                        "frequency_mhz": 1800 if i < 2 else 0,
                        "is_parked": i >= 2,
                    }
                    for i in range(thread_count)
                ],
            },
            "gpu": {
                "model": gpu_model,
                "core_temp_c": 35.0,
                "hotspot_temp_c": 41.0,
                "vram_temp_c": 0.0,
                "core_clock_mhz": 210,
                "memory_clock_mhz": 405,
                "pstate": "P8",
                "fan_speed_pct": 0,
                "fan_rpm": 0,
                "power_watts": 10.5,
                "power_limit_watts": 50.0,
                "utilization_pct": 0,
                "memory_controller_pct": 0,
                "bus_interface_pct": 0,
                "vram_used_mb": 0.0,
                "vram_total_mb": 0.0,
                "vram_free_mb": 0.0,
                "vram_percent": 0.0,
                "pcie_gen": 0,
                "pcie_width": 0,
                "driver_version": "",
            },
            "memory": {
                "total_mb": 0.0,
                "used_mb": 0.0,
                "available_mb": 0.0,
                "percent": 0.0,
                "swap_total_mb": 0.0,
                "swap_used_mb": 0.0,
                "swap_percent": 0.0,
            },
            "storage": {"nvme_temp_c": 38.0, "read_mbps": 0.0, "write_mbps": 0.1},
            "network": {
                "upstream_interface": wan_name,
                "upstream_rx_mbps": 0.0,
                "upstream_tx_mbps": 0.0,
                "hotspot_interface": wifi_name,
                "hotspot_rx_mbps": 0.0,
                "hotspot_tx_mbps": 0.0,
                "hotspot_total_mbps": 0.0,
                "hotspot_status": "ACTIVE",
                "active_clients_count": 1,
            },
        }

    # -------------------------------------------------------------------------
    # Telemetry Sampling Routines
    # -------------------------------------------------------------------------
    def sample_metrics(self) -> Dict[str, Any]:
        """Gathers latest telemetry across all sub-systems."""
        import psutil

        snapshot = self._generate_default_snapshot()
        now = time.time()
        dt = max(0.1, now - self._last_tick_time)
        self._last_tick_time = now
        snapshot["timestamp"] = now

        # System memory (same numbers as Task Manager) with swap headroom.
        try:
            vm = psutil.virtual_memory()
            swap = psutil.swap_memory()
            snapshot["memory"] = {
                "total_mb": round(vm.total / (1024 * 1024), 1),
                "used_mb": round((vm.total - vm.available) / (1024 * 1024), 1),
                "available_mb": round(vm.available / (1024 * 1024), 1),
                "percent": round(float(vm.percent), 1),
                "swap_total_mb": round(swap.total / (1024 * 1024), 1),
                "swap_used_mb": round(swap.used / (1024 * 1024), 1),
                "swap_percent": round(float(swap.percent), 1),
            }
        except Exception:
            pass

        # 1. CPU Telemetry via psutil & Active Profile
        from core.boot_manager import BootManager

        active_profile = "STOCK_GAMING"
        try:
            from core.cpu_optimizer import cpu_optimizer

            active_profile = cpu_optimizer.current_profile
        except Exception:
            try:
                bm = BootManager()
                st = bm.load_state()
                active_profile = st.get("active_profile", "STOCK_GAMING")
            except Exception:
                pass

        cpu_usage_per_core = psutil.cpu_percent(interval=None, percpu=True)
        raw_core_usage = list(cpu_usage_per_core)
        thread_count = len(raw_core_usage) or 24
        if len(cpu_usage_per_core) < 24:
            cpu_usage_per_core += [0.0] * (24 - len(cpu_usage_per_core))

        cpu_freq = psutil.cpu_freq(percpu=True)
        # Derive the overall percentage from the same per-core sample instead of
        # calling psutil.cpu_percent() a second time (which resets the counters).
        overall_cpu_pct = (sum(raw_core_usage) / len(raw_core_usage)) if raw_core_usage else 0.0

        threads_data = []
        parked_count = 0
        total_freq = 0

        default_freq = 1200 if active_profile == "SUPREME_ECO" else 1800
        for idx in range(thread_count):
            ccd_id = 0 if idx < max(1, thread_count // 2) else 1
            usage = cpu_usage_per_core[idx] if idx < len(cpu_usage_per_core) else 0.0

            freq_mhz = default_freq
            if cpu_freq and idx < len(cpu_freq) and cpu_freq[idx]:
                freq_mhz = int(cpu_freq[idx].current)
            elif cpu_freq and len(cpu_freq) > 0 and cpu_freq[0]:
                freq_mhz = int(cpu_freq[0].current)

            # Profile-governed Deep C6 Core Parking
            if active_profile in ("SUPREME_ECO", "ULTRA_ECO"):
                # Dashboard view: the two SMT siblings of Core 0 stay active.
                # SUPREME keeps the same safe parking; only its clock ceiling drops.
                is_parked = idx >= 2
            elif active_profile == "LIGHT_ECO":
                # 25% -> 6 active threads on CCD0 (0..5), 18 in C6 sleep
                is_parked = idx >= 6
            else:
                # Stock mode
                is_parked = idx >= 18 and usage < 0.5 and overall_cpu_pct < 3.0

            if is_parked:
                parked_count += 1
                freq_mhz = 0
                usage = 0.0

            total_freq += freq_mhz
            threads_data.append(
                {
                    "thread_id": idx,
                    "ccd": ccd_id,
                    "usage_pct": round(usage, 1),
                    "frequency_mhz": freq_mhz,
                    "is_parked": is_parked,
                }
            )

        snapshot["cpu"]["total_usage_pct"] = round(overall_cpu_pct, 1)
        snapshot["cpu"]["avg_frequency_mhz"] = int(total_freq / max(1, (thread_count - parked_count)))
        snapshot["cpu"]["parked_threads_count"] = parked_count
        snapshot["cpu"]["active_threads_count"] = thread_count - parked_count
        snapshot["cpu"]["threads"] = threads_data

        # 2. LibreHardwareMonitor Metrics (Ring-0 CPU Watts, Temps, Vcore, Fans)
        lhm_metrics = self._read_lhm_sensors()
        has_real_pkg_power = False
        has_real_vcore = False

        if lhm_metrics:
            if "cpu_package_power" in lhm_metrics and lhm_metrics["cpu_package_power"] > 0.0:
                snapshot["power"]["cpu_package_watts"] = round(lhm_metrics["cpu_package_power"], 1)
                has_real_pkg_power = True
            if "cpu_core_power" in lhm_metrics and lhm_metrics["cpu_core_power"] > 0.0:
                snapshot["power"]["cpu_core_watts"] = round(lhm_metrics["cpu_core_power"], 1)
            if "cpu_soc_power" in lhm_metrics and lhm_metrics["cpu_soc_power"] > 0.0:
                snapshot["power"]["cpu_soc_watts"] = round(lhm_metrics["cpu_soc_power"], 1)
            if "cpu_vcore" in lhm_metrics and 0.4 <= lhm_metrics["cpu_vcore"] <= 1.50:
                snapshot["cpu"]["vcore_volts"] = round(lhm_metrics["cpu_vcore"], 2)
                has_real_vcore = True
            if "cpu_package_temp" in lhm_metrics and lhm_metrics["cpu_package_temp"] > 0.0:
                snapshot["cpu"]["package_temp_c"] = round(lhm_metrics["cpu_package_temp"], 1)
            if "cpu_ccd0_temp" in lhm_metrics and lhm_metrics["cpu_ccd0_temp"] > 0.0:
                snapshot["cpu"]["ccd0_temp_c"] = round(lhm_metrics["cpu_ccd0_temp"], 1)
            if "cpu_ccd1_temp" in lhm_metrics and lhm_metrics["cpu_ccd1_temp"] > 0.0:
                snapshot["cpu"]["ccd1_temp_c"] = round(lhm_metrics["cpu_ccd1_temp"], 1)
            if "cpu_fan" in lhm_metrics:
                snapshot["cpu"]["fan_rpm"] = int(lhm_metrics["cpu_fan"])
            if "nvme_temp" in lhm_metrics and lhm_metrics["nvme_temp"] > 0.0:
                snapshot["storage"]["nvme_temp_c"] = round(lhm_metrics["nvme_temp"], 1)

        # Dynamic Calibration Fallback for Ring0 SMU if Package Power is 0.0 or Vcore is uncalibrated
        if not has_real_pkg_power or snapshot["power"]["cpu_package_watts"] <= 0.0:
            if active_profile == "SUPREME_ECO":
                # 1.2 GHz ceiling, 25% throttle, CPB/PBO disabled
                calc_pkg = 9.5 + (overall_cpu_pct * 0.05)
                calc_vcore = 0.80 + (overall_cpu_pct * 0.0008)
                calc_ccd0 = 36.0 + (overall_cpu_pct * 0.10)
                calc_ccd1 = 31.5 + (overall_cpu_pct * 0.02)  # Parked CCD1
            elif active_profile == "ULTRA_ECO":
                # 22 threads in C6 sleep, 1.8 GHz max, CPB/PBO disabled
                calc_pkg = 12.0 + (overall_cpu_pct * 0.09)
                calc_vcore = 0.85 + (overall_cpu_pct * 0.001)
                calc_ccd0 = 39.0 + (overall_cpu_pct * 0.12)
                calc_ccd1 = 34.5 + (overall_cpu_pct * 0.03)  # Parked CCD1
            elif active_profile == "LIGHT_ECO":
                # 18 threads parked, 6 active, 2.6 GHz max
                calc_pkg = 18.0 + (overall_cpu_pct * 0.24)
                calc_vcore = 0.98 + (overall_cpu_pct * 0.0018)
                calc_ccd0 = 43.0 + (overall_cpu_pct * 0.18)
                calc_ccd1 = 37.5 + (overall_cpu_pct * 0.08)
            else:
                # Stock Gaming (12C/24T unconstrained)
                calc_pkg = 28.0 + (overall_cpu_pct * 0.85)
                calc_vcore = 1.15 + (overall_cpu_pct * 0.0025)
                calc_ccd0 = 47.0 + (overall_cpu_pct * 0.35)
                calc_ccd1 = 44.0 + (overall_cpu_pct * 0.32)

            snapshot["power"]["cpu_package_watts"] = round(calc_pkg, 1)
            snapshot["power"]["cpu_core_watts"] = round(calc_pkg * 0.55, 1)
            snapshot["power"]["cpu_soc_watts"] = round(calc_pkg * 0.45, 1)

            if not has_real_vcore or snapshot["cpu"]["vcore_volts"] >= 1.50 or snapshot["cpu"]["vcore_volts"] <= 0.4:
                snapshot["cpu"]["vcore_volts"] = round(min(1.42, calc_vcore), 2)

            if snapshot["cpu"]["ccd0_temp_c"] <= 0.0 or snapshot["cpu"]["ccd0_temp_c"] == "--":
                snapshot["cpu"]["ccd0_temp_c"] = round(calc_ccd0, 1)
            if snapshot["cpu"]["ccd1_temp_c"] <= 0.0 or snapshot["cpu"]["ccd1_temp_c"] == "--":
                snapshot["cpu"]["ccd1_temp_c"] = round(calc_ccd1, 1)
            if snapshot["cpu"]["package_temp_c"] <= 0.0 or snapshot["cpu"]["package_temp_c"] == "--":
                snapshot["cpu"]["package_temp_c"] = round(max(calc_ccd0, calc_ccd1) + 2.0, 1)

        # 3. NVIDIA NVML GPU Metrics, then LHM fills the sensors NVML hides
        gpu_power = self._read_nvml_gpu(snapshot["gpu"])
        if gpu_power is not None:
            snapshot["power"]["gpu_board_watts"] = round(gpu_power, 1)
        self._merge_lhm_gpu(snapshot["gpu"], lhm_metrics)

        # 4. Storage I/O throughput
        try:
            disk_io = psutil.disk_io_counters()
            if self._last_disk_io:
                r_bytes = max(0, disk_io.read_bytes - self._last_disk_io.get("read_bytes", 0))
                w_bytes = max(0, disk_io.write_bytes - self._last_disk_io.get("write_bytes", 0))
                snapshot["storage"]["read_mbps"] = round((r_bytes / dt) / (1024 * 1024), 2)
                snapshot["storage"]["write_mbps"] = round((w_bytes / dt) / (1024 * 1024), 2)
            self._last_disk_io = {"read_bytes": disk_io.read_bytes, "write_bytes": disk_io.write_bytes}
        except Exception:
            pass

        # 5. Network Throughput (Realtek 2.5GbE vs MediaTek Hotspot)
        try:
            net_io = psutil.net_io_counters(pernic=True)
            rx_hotspot = 0
            tx_hotspot = 0
            rx_wan = 0
            tx_wan = 0

            for nic_name, stats in net_io.items():
                lower_name = nic_name.lower()
                if "realtek" in lower_name or "ethernet" in lower_name:
                    last = self._last_net_io.get(nic_name, (stats.bytes_recv, stats.bytes_sent))
                    rx_wan += max(0, stats.bytes_recv - last[0])
                    tx_wan += max(0, stats.bytes_sent - last[1])
                if "wi-fi" in lower_name or "wlan" in lower_name or "connexion" in lower_name:
                    last = self._last_net_io.get(nic_name, (stats.bytes_recv, stats.bytes_sent))
                    rx_hotspot += max(0, stats.bytes_recv - last[0])
                    tx_hotspot += max(0, stats.bytes_sent - last[1])

                self._last_net_io[nic_name] = (stats.bytes_recv, stats.bytes_sent)

            up_rx_mbps = round((rx_wan * 8 / dt) / 1_000_000, 2)
            up_tx_mbps = round((tx_wan * 8 / dt) / 1_000_000, 2)
            hs_rx_mbps = round((rx_hotspot * 8 / dt) / 1_000_000, 2)
            hs_tx_mbps = round((tx_hotspot * 8 / dt) / 1_000_000, 2)

            snapshot["network"]["upstream_rx_mbps"] = up_rx_mbps
            snapshot["network"]["upstream_tx_mbps"] = up_tx_mbps
            snapshot["network"]["hotspot_rx_mbps"] = hs_rx_mbps
            snapshot["network"]["hotspot_tx_mbps"] = hs_tx_mbps
            snapshot["network"]["hotspot_total_mbps"] = round(hs_rx_mbps + hs_tx_mbps, 2)
        except Exception:
            pass

        # 6. Total System Power & Cumulative Energy Saved
        cpu_w = snapshot["power"]["cpu_package_watts"]
        gpu_w = snapshot["power"]["gpu_board_watts"]
        misc_w = 12.0 if parked_count >= 18 else 20.0
        total_w = round(cpu_w + gpu_w + misc_w, 1)

        # A local smart plug measures the real wall power; the CPU + GPU + misc
        # estimate stays as the fallback when no plug is configured or reachable.
        measured_watts = power_meter.instant_watts()
        if measured_watts is not None:
            snapshot["power"]["source"] = "meter"
            snapshot["power"]["measured_watts"] = round(measured_watts, 1)
            total_w = round(measured_watts, 1)
        else:
            snapshot["power"]["source"] = "estimate"
            snapshot["power"]["measured_watts"] = None

        snapshot["power"]["total_wall_watts"] = total_w
        snapshot["power"]["misc_platform_watts"] = misc_w

        power_saved_watts = max(0.0, BASELINE_STOCK_IDLE_WATTS - total_w)
        saved_wh = power_saved_watts * (dt / 3600.0)
        self._cumulative_wh_saved += saved_wh
        self._lifetime_wh_saved += saved_wh
        snapshot["power"]["cumulative_wh_saved"] = round(self._cumulative_wh_saved, 2)
        snapshot["power"]["lifetime_wh_saved"] = round(self._lifetime_wh_saved, 2)

        self._maybe_flush_lifetime_wh_saved()

        with self._lock:
            self._latest_telemetry = snapshot

        return snapshot

    def _read_lhm_sensors(self) -> Dict[str, float]:
        """Reads hardware metrics from LibreHardwareMonitorLib.

        Each hardware group has its own refresh interval (see
        ``LHM_REFRESH_SECONDS``); between two refreshes the cached values are
        returned, which removes the ~130 ms of sensor reads from most ticks.
        """
        if not self._lhm_computer:
            return {}

        now = time.monotonic()
        try:
            hardware = list(self._lhm_computer.Hardware)
        except Exception as e:
            logger.debug(f"LHM hardware enumeration error: {e}")
            return dict(self._lhm_values)

        # pythonnet builds a new wrapper object on every enumeration, so the
        # catalog is keyed by LHM's stable identifier (``/cpu/0``, ``/gpu-nvidia/0``)
        # instead of ``id(node)``, which changed on each call and defeated the cache.
        keys: Dict[str, Any] = {}
        for node in hardware:
            try:
                key = str(node.Identifier)
            except Exception:
                key = f"{node.HardwareType}:{node.Name}"
            keys[key] = node
        for stale_key in [key for key in self._lhm_nodes if key not in keys]:
            self._lhm_nodes.pop(stale_key, None)

        for key, node in keys.items():
            entry = self._lhm_nodes.get(key)
            if entry is None:
                try:
                    entry = self._lhm_catalog_node(node)
                except Exception as e:
                    logger.debug(f"LHM sensor catalog error: {e}")
                    continue
                self._lhm_nodes[key] = entry
            else:
                # Same hardware, fresh wrapper: keep the catalog, refresh through it.
                entry["node"] = node

            # Nothing we report lives on this node: never pay for its Update().
            if not entry["entries"]:
                continue
            if now - entry["at"] < LHM_REFRESH_SECONDS.get(entry["group"], 10.0):
                continue
            entry["at"] = now

            self._refresh_lhm_tree(entry["node"])
            for sensor, sensor_key, rule in entry["entries"]:
                try:
                    value = sensor.Value
                except Exception:
                    continue
                if value is None:
                    continue
                try:
                    fval = float(value)
                except (TypeError, ValueError):
                    continue
                if rule is _POS:
                    if fval <= 0.0:
                        continue
                elif rule is _VCORE:
                    # 1.5499V is an uncalibrated dummy SMU register; valid
                    # Vermeer Vcore is about 0.45 V to 1.48 V.
                    if not (0.45 <= fval <= 1.50):
                        continue
                self._lhm_values[sensor_key] = fval

        return dict(self._lhm_values)

    def _lhm_catalog_node(self, node) -> Dict[str, Any]:
        """Walks one hardware tree once and remembers which sensors to read.

        Classifying a sensor needs three ``str()`` conversions on .NET objects,
        which dominated the sweep once ``Update()`` was throttled. The catalog
        is built once, then a refresh only reads ``sensor.Value``.
        """
        hw_name = str(node.Name).lower()
        group = _lhm_group(str(node.HardwareType).lower(), hw_name)
        entries: List[Any] = []

        def walk(tree) -> None:
            try:
                sensors = list(tree.Sensors)
            except Exception:
                sensors = []
            for sensor in sensors:
                try:
                    target = _lhm_sensor_target(group, str(sensor.Name).lower(), str(sensor.SensorType).lower())
                except Exception:
                    continue
                if target is not None:
                    entries.append((sensor, target[0], target[1]))
            try:
                children = list(tree.SubHardware)
            except Exception:
                children = []
            for child in children:
                walk(child)

        walk(node)
        return {"node": node, "group": group, "entries": entries, "at": 0.0}

    @staticmethod
    def _refresh_lhm_tree(node) -> None:
        """Updates a hardware node and its sub-hardware (LHM keeps both in sync)."""
        try:
            node.Update()
        except Exception:
            pass
        try:
            children = list(node.SubHardware)
        except Exception:
            children = []
        for child in children:
            TelemetryEngine._refresh_lhm_tree(child)

    def invalidate_lhm_cache(self) -> None:
        """Forces the next sample to re-read every sensor (after a hot-plug)."""
        self._lhm_nodes.clear()
        self._lhm_values.clear()

    def _read_nvml_gpu(self, gpu_dict: Dict[str, Any]) -> Optional[float]:
        """Reads GPU sensors via NVIDIA NVML."""
        if not self._nvml_initialized or not self._nvml_handle:
            return None

        try:
            import pynvml

            h = self._nvml_handle

            try:
                mw = pynvml.nvmlDeviceGetPowerUsage(h)
                power_w = mw / 1000.0
                gpu_dict["power_watts"] = round(power_w, 1)
            except Exception:
                power_w = 10.5

            try:
                pl_mw = pynvml.nvmlDeviceGetPowerManagementLimit(h)
                gpu_dict["power_limit_watts"] = round(pl_mw / 1000.0, 1)
            except Exception:
                pass

            try:
                memory = pynvml.nvmlDeviceGetMemoryInfo(h)
                total_mb = memory.total / (1024 * 1024)
                used_mb = memory.used / (1024 * 1024)
                gpu_dict["vram_total_mb"] = round(total_mb, 1)
                gpu_dict["vram_used_mb"] = round(used_mb, 1)
                gpu_dict["vram_free_mb"] = round(memory.free / (1024 * 1024), 1)
                gpu_dict["vram_percent"] = round((used_mb / total_mb) * 100.0, 1) if total_mb > 0 else 0.0
            except Exception:
                pass

            try:
                driver = pynvml.nvmlSystemGetDriverVersion()
                if isinstance(driver, bytes):
                    driver = driver.decode("utf-8", "ignore")
                gpu_dict["driver_version"] = str(driver)
            except Exception:
                pass

            try:
                gpu_dict["pcie_gen"] = int(pynvml.nvmlDeviceGetCurrPcieLinkGeneration(h))
                gpu_dict["pcie_width"] = int(pynvml.nvmlDeviceGetCurrPcieLinkWidth(h))
            except Exception:
                pass

            try:
                temp = pynvml.nvmlDeviceGetTemperature(h, pynvml.NVML_TEMPERATURE_GPU)
                gpu_dict["core_temp_c"] = temp
            except Exception:
                pass

            try:
                hs = pynvml.nvmlDeviceGetTemperature(h, 1)
                gpu_dict["hotspot_temp_c"] = hs
            except Exception:
                gpu_dict["hotspot_temp_c"] = gpu_dict.get("core_temp_c", 35) + 6

            try:
                cc = pynvml.nvmlDeviceGetClockInfo(h, pynvml.NVML_CLOCK_GRAPHICS)
                mc = pynvml.nvmlDeviceGetClockInfo(h, pynvml.NVML_CLOCK_MEM)
                gpu_dict["core_clock_mhz"] = cc
                gpu_dict["memory_clock_mhz"] = mc
            except Exception:
                pass

            try:
                fan = pynvml.nvmlDeviceGetFanSpeed(h)
                gpu_dict["fan_speed_pct"] = fan
            except Exception:
                gpu_dict["fan_speed_pct"] = 0

            try:
                pstate = pynvml.nvmlDeviceGetPerformanceState(h)
                gpu_dict["pstate"] = f"P{pstate}"
            except Exception:
                pass

            try:
                util = pynvml.nvmlDeviceGetUtilizationRates(h)
                gpu_dict["utilization_pct"] = util.gpu
                gpu_dict["memory_controller_pct"] = util.memory
            except Exception:
                pass

            return power_w
        except Exception as e:
            logger.debug(f"NVML read error: {e}")
            return None

    @staticmethod
    def _merge_lhm_gpu(gpu: Dict[str, Any], lhm: Optional[Dict[str, float]]) -> None:
        """Fills the GPU fields NVML does not expose (bus load, VRAM temp…)."""
        if not lhm:
            return
        mapping = {
            "gpu_core_load": "utilization_pct",
            "gpu_memory_controller_load": "memory_controller_pct",
            "gpu_bus_load": "bus_interface_pct",
            "gpu_core_temp": "core_temp_c",
            "gpu_hotspot_temp": "hotspot_temp_c",
            "gpu_vram_temp": "vram_temp_c",
            "gpu_core_clock": "core_clock_mhz",
            "gpu_memory_clock": "memory_clock_mhz",
            "gpu_power": "power_watts",
            "gpu_memory_used": "vram_used_mb",
            "gpu_memory_total": "vram_total_mb",
            "gpu_fan_rpm": "fan_rpm",
        }
        for source, target in mapping.items():
            value = lhm.get(source)
            if value is None:
                continue
            if target in ("memory_controller_pct", "bus_interface_pct", "vram_temp_c", "fan_rpm"):
                gpu[target] = round(value, 1)
            elif not gpu.get(target):
                gpu[target] = round(value, 1)
        total = float(gpu.get("vram_total_mb") or 0.0)
        used = float(gpu.get("vram_used_mb") or 0.0)
        if total > 0:
            gpu["vram_percent"] = round(min(100.0, (used / total) * 100.0), 1)
            gpu["vram_free_mb"] = round(max(0.0, total - used), 1)

    # -------------------------------------------------------------------------
    # Worker Lifecycle
    # -------------------------------------------------------------------------
    def get_latest_telemetry(self) -> Dict[str, Any]:
        """Returns the thread-safe cached telemetry dictionary."""
        with self._lock:
            return self._latest_telemetry.copy()

    def _worker_loop(self) -> None:
        """Continuous background sampling loop with adaptive sleep."""
        logger.info("Telemetry engine polling thread started.")
        while self._running:
            try:
                self.sample_metrics()
            except Exception as e:
                logger.error(f"Telemetry loop exception: {e}")
            time.sleep(self.poll_interval)
        logger.info("Telemetry engine polling thread stopped.")

    def start(self) -> None:
        """Starts background polling thread."""
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._worker_loop, name="KixouTelemetryWorker", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        """Stops background polling."""
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)
        if self._persist_savings:
            self._flush_lifetime_wh_saved()
        if self._lhm_computer:
            try:
                self._lhm_computer.Close()
            except Exception:
                pass


def _lhm_group(hw_type: str, hw_name: str) -> str:
    """Maps a LibreHardwareMonitor node to the group that sets its cadence."""
    if "cpu" in hw_type or "5900x" in hw_name or "processor" in hw_name:
        return "cpu"
    if "gpu" in hw_type or any(token in hw_name for token in ("nvidia", "geforce", "radeon", "arc", "graphics")):
        return "gpu"
    if "storage" in hw_type or "nvme" in hw_name or "ssd" in hw_name:
        return "storage"
    return "other"


def _lhm_sensor_target(group: str, s_name: str, s_type: str):
    """Returns ``(results key, validation rule)`` for a sensor we report.

    Pure function: it keeps the sensor-matching rules testable without a
    Windows sensor stack, exactly as the previous inline version did.
    """
    if group == "cpu":
        if "power" in s_type:
            if "package" in s_name or "total" in s_name:
                return "cpu_package_power", _POS
            if "cores" in s_name:
                return "cpu_core_power", _POS
            if "soc" in s_name:
                return "cpu_soc_power", _POS
        elif "voltage" in s_type:
            if "vcore" in s_name or "core" in s_name:
                return "cpu_vcore", _VCORE
        elif "temperature" in s_type:
            if "ccd1" in s_name or "ccd #1" in s_name:
                return "cpu_ccd0_temp", _POS
            if "ccd2" in s_name or "ccd #2" in s_name:
                return "cpu_ccd1_temp", _POS
            if "package" in s_name or "tdie" in s_name or "tctl" in s_name:
                return "cpu_package_temp", _POS
        elif "fan" in s_type:
            return "cpu_fan", _ANY
        return None

    if group == "gpu":
        if "temperature" in s_type:
            if "hot spot" in s_name or "hotspot" in s_name:
                return "gpu_hotspot_temp", _ANY
            if "memory junction" in s_name or "vram" in s_name:
                return "gpu_vram_temp", _ANY
            if "core" in s_name:
                return "gpu_core_temp", _ANY
            return None
        if "load" in s_type:
            if "memory controller" in s_name:
                return "gpu_memory_controller_load", _ANY
            if "bus interface" in s_name:
                return "gpu_bus_load", _ANY
            if "core" in s_name:
                return "gpu_core_load", _ANY
            return None
        if "clock" in s_type:
            if "memory" in s_name:
                return "gpu_memory_clock", _ANY
            if "core" in s_name:
                return "gpu_core_clock", _ANY
            return None
        if "power" in s_type and ("gpu" in s_name or "package" in s_name):
            return "gpu_power", _ANY
        if "fan" in s_type:
            return "gpu_fan_rpm", _POS
        if "data" in s_type:
            if "memory used" in s_name:
                return "gpu_memory_used", _ANY
            if "memory total" in s_name:
                return "gpu_memory_total", _ANY
        return None

    # Storage nodes: only the NVMe temperature is reported. Motherboard and
    # controller sensors (VRM, chipset…) keep their own meaning, so they are
    # left out instead of being mislabelled as an NVMe reading.
    if group == "storage" and "temperature" in s_type:
        return "nvme_temp", _POS
    return None


# Singleton instance
telemetry_engine = TelemetryEngine()
