"""
Kixou Control Center - NVIDIA GeForce RTX 4060 Ti Deep P8 & PCIe ASPM Lockdown Engine
Enforces hardware minimum power limits via NVML and clamps Core/Memory clocks
to 210 MHz / 405 MHz (Permanent P8 Idle state) with PCIe ASPM maximum power savings.
"""

import os
import sys
import logging
import subprocess
from typing import Dict, Any, Optional

from core.boot_manager import BootManager

logger = logging.getLogger("Kixou.GpuOptimizer")

# PCIe Link State Power Management GUIDs
SUB_PCIEXPRESS_GUID = "501a4d13-42af-4429-94d4-47c3292dec73"
SETTING_PCI_ASPM_GUIDS = ["ee12f906-d277-404b-b6da-e5fa1a576df5", "ee12f506-d17c-4ba6-9acb-6bb50e2ae2c1"]
# 0 = Off, 1 = Moderate Power Savings, 2 = Maximum Power Savings

# Hardcoded P8 Clock Targets for Ada Lovelace AD106 (RTX 4060 Ti)
LOCKED_CORE_MHZ = 210
LOCKED_MEM_MHZ = 405


class GpuOptimizer:
    """
    Manages NVIDIA GPU power limits, clock locks, and PCIe power states.
    """

    def __init__(self):
        self.boot_mgr = BootManager()
        self._nvml_initialized = False
        self._nvml_handle = None
        self._min_power_limit_watts: Optional[float] = None
        self._default_power_limit_watts: Optional[float] = None
        self.is_locked = False

        self._init_nvml()

    def _init_nvml(self) -> None:
        """Initializes NVML and discovers power constraints."""
        try:
            import pynvml

            pynvml.nvmlInit()
            if pynvml.nvmlDeviceGetCount() > 0:
                self._nvml_handle = pynvml.nvmlDeviceGetHandleByIndex(0)
                self._nvml_initialized = True

                try:
                    min_mw, max_mw = pynvml.nvmlDeviceGetPowerManagementLimitConstraints(self._nvml_handle)
                    self._min_power_limit_watts = round(min_mw / 1000.0, 1)
                    cur_mw = pynvml.nvmlDeviceGetPowerManagementLimit(self._nvml_handle)
                    self._default_power_limit_watts = round(cur_mw / 1000.0, 1)
                    logger.info(
                        f"RTX 4060 Ti Power Constraints: Min={self._min_power_limit_watts}W, Default={self._default_power_limit_watts}W"
                    )
                except Exception as e:
                    logger.debug(f"Could not read power constraints: {e}")
                    self._min_power_limit_watts = 50.0
                    self._default_power_limit_watts = 160.0
        except Exception as e:
            logger.debug(f"NVML unavailable: {e}")
            self._nvml_initialized = False
            self._min_power_limit_watts = 50.0
            self._default_power_limit_watts = 160.0

    # -------------------------------------------------------------------------
    # P8 Deep Lockdown
    # -------------------------------------------------------------------------
    def apply_p8_lockdown(self) -> bool:
        """
        LAYER 3 — NVIDIA GeForce RTX 4060 Ti Deep P8 Lockdown:
        1. Query minimum power constraint via NVML and enforce lowest board wattage.
        2. Dynamically query supported memory clocks and graphics clocks steps to target exact P8 (405 MHz VRAM / 210 MHz Core).
        3. Attempt direct NVML locked clocks with permission-safe fallback.
        4. Pass lowest supported frequencies to nvidia-smi -lgc and -lmc.
        5. Set PCIe Link State Power Management (ASPM) to Maximum Power Savings (2).
        """
        logger.info("[*] Locking RTX 4060 Ti into permanent P8 idle state...")

        # Discover lowest supported frequency steps via NVML
        target_mem_mhz = LOCKED_MEM_MHZ  # 405 MHz default
        target_core_mhz = LOCKED_CORE_MHZ  # 210 MHz default

        if self._nvml_initialized and self._nvml_handle:
            try:
                import pynvml

                mems = pynvml.nvmlDeviceGetSupportedMemoryClocks(self._nvml_handle)
                if mems:
                    target_mem_mhz = min(mems)
                grs = pynvml.nvmlDeviceGetSupportedGraphicsClocks(self._nvml_handle, target_mem_mhz)
                if grs:
                    target_core_mhz = min(grs)
                logger.info(
                    f"[+] NVML queried supported P8 steps: Core={target_core_mhz} MHz, VRAM={target_mem_mhz} MHz."
                )
            except Exception as e:
                logger.debug(f"NVML supported clocks query: {e}")

        # 1. Enforce minimum board power limit
        if self._min_power_limit_watts:
            try:
                if self._nvml_initialized and self._nvml_handle:
                    import pynvml

                    try:
                        pynvml.nvmlDeviceSetPowerManagementLimit(
                            self._nvml_handle, int(self._min_power_limit_watts * 1000)
                        )
                        logger.info(f"[+] NVML set power limit to minimum floor: {self._min_power_limit_watts}W.")
                    except pynvml.NVMLError as nve:
                        logger.debug(f"Direct NVML power limit set: {nve}. Using nvidia-smi fallback.")
                        subprocess.run(
                            ["nvidia-smi", "-pl", str(int(self._min_power_limit_watts))],
                            capture_output=True,
                            check=False,
                        )
                else:
                    subprocess.run(
                        ["nvidia-smi", "-pl", str(int(self._min_power_limit_watts))], capture_output=True, check=False
                    )
            except Exception as e:
                logger.warning(f"Could not set GPU power limit: {e}")

        # 2. Attempt NVML direct lock first
        if self._nvml_initialized and self._nvml_handle:
            try:
                import pynvml

                pynvml.nvmlDeviceSetGpuLockedClocks(self._nvml_handle, target_core_mhz, target_core_mhz)
                pynvml.nvmlDeviceSetMemoryLockedClocks(self._nvml_handle, target_mem_mhz, target_mem_mhz)
                logger.info(f"[+] NVML directly locked Core={target_core_mhz} MHz and VRAM={target_mem_mhz} MHz.")
            except Exception as e:
                logger.debug(f"NVML direct clock lock: {e}. Executing nvidia-smi.")

        # 3. Lock GPU Core Clock via nvidia-smi
        try:
            res_core = subprocess.run(
                ["nvidia-smi", "-lgc", f"{target_core_mhz},{target_core_mhz}"],
                capture_output=True,
                text=True,
                check=False,
            )
            if res_core.returncode == 0:
                logger.info(f"[+] Locked GPU Core Clock to {target_core_mhz} MHz.")
            else:
                logger.debug(f"nvidia-smi -lgc: {res_core.stderr.strip()}")
        except Exception as e:
            logger.error(f"Failed locking core clock: {e}")

        # 4. Lock VRAM Clock via nvidia-smi
        try:
            res_mem = subprocess.run(
                ["nvidia-smi", "-lmc", f"{target_mem_mhz},{target_mem_mhz}"],
                capture_output=True,
                text=True,
                check=False,
            )
            if res_mem.returncode == 0:
                logger.info(f"[+] Locked GPU VRAM Clock to {target_mem_mhz} MHz.")
            else:
                logger.debug(f"nvidia-smi -lmc: {res_mem.stderr.strip()}")
        except Exception as e:
            logger.error(f"Failed locking memory clock: {e}")

        # 5. Set PCIe ASPM to Maximum Power Savings
        for aspm_guid in SETTING_PCI_ASPM_GUIDS:
            try:
                subprocess.run(
                    ["powercfg", "/setacvalueindex", "SCHEME_CURRENT", SUB_PCIEXPRESS_GUID, aspm_guid, "2"],
                    capture_output=True,
                    check=False,
                )
                subprocess.run(
                    ["powercfg", "/setdcvalueindex", "SCHEME_CURRENT", SUB_PCIEXPRESS_GUID, aspm_guid, "2"],
                    capture_output=True,
                    check=False,
                )
            except Exception:
                pass
        subprocess.run(["powercfg", "/setactive", "SCHEME_CURRENT"], capture_output=True, check=False)
        logger.info("[+] PCIe ASPM Link State Power Management set to Maximum Power Savings (2).")

        self.is_locked = True
        return True

    # -------------------------------------------------------------------------
    # Reset / Stock Restore
    # -------------------------------------------------------------------------
    def reset_to_stock(self) -> bool:
        """
        Unlocks GPU core and memory clocks and restores default TDP.
        """
        logger.info("[*] Resetting RTX 4060 Ti clocks and power limit to stock...")

        if self._nvml_initialized and self._nvml_handle:
            try:
                import pynvml

                pynvml.nvmlDeviceResetGpuLockedClocks(self._nvml_handle)
                pynvml.nvmlDeviceResetMemoryLockedClocks(self._nvml_handle)
            except Exception as e:
                logger.debug(f"NVML reset clocks: {e}")

        # Reset Clocks via nvidia-smi
        subprocess.run(["nvidia-smi", "-rgc"], capture_output=True, check=False)
        subprocess.run(["nvidia-smi", "-rmc"], capture_output=True, check=False)

        # Restore Default Power Limit
        def_pl = self._default_power_limit_watts or 160.0
        try:
            if self._nvml_initialized and self._nvml_handle:
                import pynvml

                try:
                    pynvml.nvmlDeviceSetPowerManagementLimit(self._nvml_handle, int(def_pl * 1000))
                except pynvml.NVMLError:
                    subprocess.run(["nvidia-smi", "-pl", str(int(def_pl))], capture_output=True, check=False)
            else:
                subprocess.run(["nvidia-smi", "-pl", str(int(def_pl))], capture_output=True, check=False)
            logger.info(f"[+] Restored default GPU TDP: {def_pl}W.")
        except Exception as e:
            logger.debug(f"Power limit restore: {e}")

        self.is_locked = False
        return True


# Singleton instance
gpu_optimizer = GpuOptimizer()
