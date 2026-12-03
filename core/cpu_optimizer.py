"""
Kixou Control Center - AMD Ryzen 9 5900X Silicon, C-States & Core Parking Engine
Unlocks hidden powercfg attributes, configures deep C6 core parking (22/24 threads parked),
and quarantines background processes to Core 0 (CCD0) at idle priority.
"""

import os
import sys
import logging
import subprocess
from typing import Dict, Any, List, Optional
import psutil

from core.boot_manager import BootManager

logger = logging.getLogger("Kixou.CpuOptimizer")

# Subgroup Processor Power Management
SUB_PROCESSOR_GUID = "54533251-82be-4824-96c1-47b60b740d00"

# Processor Power Setting GUIDs (with aliases for cross-build compatibility)
GUIDS_PERFBOOSTMODE = ["be337238-0d82-4146-a960-4f3749d470c7"]  # 0=Disabled, 2=Aggressive
GUIDS_PROCFREQMAX = ["75b0ae3f-bce0-45a7-8c89-c9611c25e100", "75b64e17-9c03-4c67-b5ce-494c223716be"]  # MHz
GUIDS_PROCTHROTTLEMAX = ["bc5038f7-23e0-4960-96da-33abaf5935ec"]  # % (e.g. 40%)
GUIDS_PROCTHROTTLEMIN = ["893dee8e-2bef-41e0-89c6-b55d0929964c"]  # % (e.g. 5%)
GUIDS_CPMINCORES = ["0cc5b647-c1df-4637-891a-dec35c318583", "0cc0ba04-a8ac-4d26-acd5-ed086f435e86"]  # Min cores %
GUIDS_CPMAXCORES = ["ea062031-0e34-4ff1-9b6d-eb1059334028", "ea062031-0e34-4ff1-9b6d-eb10593ac08f"]  # Max cores %
GUIDS_PERFEPP = ["36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "36687f9e-e376-451e-b5fb-1f7f52f86ced"]  # EPP (0-100)
GUIDS_IDLEDISABLE = ["5d76a2ca-e8c0-402f-a133-2158492d58ad", "5d3e9a59-e9da-4742-bccb-7612797015b2"]  # 0=Idle enabled

# Profile Constants
PROFILE_SUPREME_ECO = "SUPREME_ECO"
PROFILE_ULTRA_ECO = "ULTRA_ECO"
PROFILE_LIGHT_ECO = "LIGHT_ECO"
PROFILE_STOCK = "STOCK_GAMING"


class CpuOptimizer:
    """
    Orchestrates AMD Zen 3 Vermeer processor power states, P-states,
    C6 core parking, and thread quarantine.
    """

    def __init__(self):
        self.boot_mgr = BootManager()
        self.current_profile = PROFILE_STOCK
        self._eco_scheme_guid: Optional[str] = None
        self._saved_affinities: Dict[int, List[int]] = {}
        self._saved_priorities: Dict[int, int] = {}
        self._init_eco_scheme()

    def _init_eco_scheme(self) -> None:
        """Finds or creates the isolated Kixou-UltraEco power scheme."""
        state = self.boot_mgr.load_state()
        cached_guid = state.get("eco_power_scheme_guid")

        if cached_guid and self._scheme_exists(cached_guid):
            self._eco_scheme_guid = cached_guid
            return

        active_guid = self.boot_mgr.get_active_power_scheme() or "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
        new_guid = self._duplicate_scheme(active_guid, "Kixou-UltraEco")
        if new_guid:
            self._eco_scheme_guid = new_guid
            self.boot_mgr.update_state_field("eco_power_scheme_guid", new_guid)
            self._unlock_hidden_power_attributes(new_guid)

    @staticmethod
    def _scheme_exists(guid: str) -> bool:
        """Checks if a power scheme GUID is registered."""
        try:
            res = subprocess.run(["powercfg", "/list"], capture_output=True, text=True, errors="replace", check=False)
            return guid.lower() in res.stdout.lower()
        except Exception:
            return False

    @staticmethod
    def _duplicate_scheme(source_guid: str, name: str) -> Optional[str]:
        """Duplicates a power scheme and gives it a friendly name."""
        try:
            res = subprocess.run(
                ["powercfg", "/duplicatescheme", source_guid],
                capture_output=True,
                text=True,
                errors="replace",
                check=False,
            )
            for line in res.stdout.splitlines():
                if "GUID:" in line or "GUID du mode" in line:
                    parts = line.split(":")
                    if len(parts) >= 2:
                        raw = parts[1].split("(")[0].strip()
                        guid_candidate = raw.split(" ")[0].strip()
                        if len(guid_candidate) == 36:
                            subprocess.run(
                                [
                                    "powercfg",
                                    "/changename",
                                    guid_candidate,
                                    name,
                                    "Kixou Control Center Ultra-Low-Power Profile",
                                ],
                                capture_output=True,
                                check=False,
                            )
                            logger.info(f"Created dedicated power scheme: {name} ({guid_candidate})")
                            return guid_candidate
        except Exception as e:
            logger.error(f"Failed duplicating power scheme: {e}")
        return None

    def _unlock_hidden_power_attributes(self, scheme_guid: Optional[str] = None) -> None:
        """Unlocks all hidden processor power attributes using -ATTRIB_HIDE."""
        target_guids = (
            GUIDS_PERFBOOSTMODE
            + GUIDS_PROCFREQMAX
            + GUIDS_PROCTHROTTLEMAX
            + GUIDS_PROCTHROTTLEMIN
            + GUIDS_CPMINCORES
            + GUIDS_CPMAXCORES
            + GUIDS_PERFEPP
            + GUIDS_IDLEDISABLE
        )
        for g in target_guids:
            try:
                subprocess.run(
                    ["powercfg", "-attributes", SUB_PROCESSOR_GUID, g, "-ATTRIB_HIDE"], capture_output=True, check=False
                )
            except Exception:
                pass
        logger.info("Unlocked hidden Windows processor power attributes.")

    def _apply_subgroup_values(self, scheme: str, setting_list: List[tuple]) -> None:
        """Sets both AC and DC values for given GUIDs with aliases."""
        for guid_aliases, val in setting_list:
            for g in guid_aliases:
                subprocess.run(
                    ["powercfg", "/setacvalueindex", scheme, SUB_PROCESSOR_GUID, g, str(val)],
                    capture_output=True,
                    check=False,
                )
                subprocess.run(
                    ["powercfg", "/setdcvalueindex", scheme, SUB_PROCESSOR_GUID, g, str(val)],
                    capture_output=True,
                    check=False,
                )

    # -------------------------------------------------------------------------
    # Profile Application
    # -------------------------------------------------------------------------
    def apply_ultra_eco_mode(self) -> bool:
        """
        LAYER 2 — AMD Ryzen 9 5900X Silicon, C-States & Core Parking Engine:
        1. PERFBOOSTMODE = 0 (Disable PBO / CPB -> Drops Vcore to ~0.85V-0.90V floor).
        2. PROCFREQMAX = 1800 MHz.
        3. PROCTHROTTLEMAX = 40%, PROCTHROTTLEMIN = 5%.
        4. CPMINCORES = 17%, CPMAXCORES = 17% (keeps 4 threads / 2 physical cores
           alive so ICS, DHCP and DNS keep the connection sharing responsive).
        5. PERFEPP = 100 (Max Energy Efficiency), IDLEDISABLE = 0 (Deep C6).
        6. Quarantines non-network processes to Core 0 (Bitmask 0x03) at IDLE priority.
        """
        logger.info("[*] Applying ULTRA-ECO Profile (Ryzen 9 5900X, 20 threads parked)...")
        scheme = self._eco_scheme_guid or "SCHEME_CURRENT"
        self._unlock_hidden_power_attributes(scheme)

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),  # Boost disabled
            (GUIDS_PROCFREQMAX, "1800"),  # 1.8 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "40"),  # 40% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),  # 5% Min State
            # 17% = 4 active threads (2 physical cores). Parking down to 8% (2 SMT
            # siblings of a single core) starved the ICS/DHCP stack and cut the
            # connection sharing, so we keep a full physical core pair alive.
            (GUIDS_CPMINCORES, "17"),
            (GUIDS_CPMAXCORES, "17"),
            (GUIDS_PERFEPP, "100"),  # 100 = Maximum Energy Efficiency
            (GUIDS_IDLEDISABLE, "0"),  # Enable hardware C-states (C6 sleep)
        ]
        self._apply_subgroup_values(scheme, settings)

        # Activate scheme
        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        # Keep Wireless Adapter Power Saving at Maximum Performance (0) so Hotspot never drops
        for acdc in ("/setacvalueindex", "/setdcvalueindex"):
            subprocess.run(
                [
                    "powercfg",
                    acdc,
                    scheme,
                    "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1",
                    "12bbebe6-58d6-4636-95bb-3217ef867c1a",
                    "0",
                ],
                capture_output=True,
                check=False,
            )
        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        self.current_profile = PROFILE_ULTRA_ECO

        # Quarantine non-essential background processes to Core 0
        self.quarantine_background_processes()
        logger.info("[+] ULTRA-ECO Mode activated: 20 threads parked into C6, Vcore at ~0.85V floor, hotspot-safe.")
        return True

    def apply_supreme_eco_mode(self) -> bool:
        """
        SUPREME-ECO Profile — the deepest *safe* idle clamp.

        1. PERFBOOSTMODE = 0 (PBO / CPB disabled).
        2. PROCFREQMAX = 1200 MHz (1.2 GHz ceiling instead of 1.8 GHz).
        3. PROCTHROTTLEMAX = 25%, PROCTHROTTLEMIN = 5%.
        4. CPMINCORES / CPMAXCORES = 17% (4 threads / 2 physical cores).
           Parking further (8%) starves the ICS/DHCP stack and cuts the
           Mobile Hotspot, which would also cut the iPhone link.
        5. PERFEPP = 100 (Max Energy Efficiency), IDLEDISABLE = 0 (Deep C6).
        6. Quarantines non-network processes to Core 0 at IDLE priority.
        """
        logger.info("[*] Applying SUPREME-ECO Profile (1.2 GHz clamp, 25% throttle)...")
        scheme = self._eco_scheme_guid or "SCHEME_CURRENT"
        self._unlock_hidden_power_attributes(scheme)

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),  # Boost disabled
            (GUIDS_PROCFREQMAX, "1200"),  # 1.2 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "25"),  # 25% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),  # 5% Min State
            # Keep a full physical core pair alive: the ICS/DHCP stack needs it.
            (GUIDS_CPMINCORES, "17"),
            (GUIDS_CPMAXCORES, "17"),
            (GUIDS_PERFEPP, "100"),  # 100 = Maximum Energy Efficiency
            (GUIDS_IDLEDISABLE, "0"),  # Enable hardware C-states (C6 sleep)
        ]
        self._apply_subgroup_values(scheme, settings)

        # Activate scheme
        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        # Keep the wireless adapter awake enough for the Hotspot to survive.
        for acdc in ("/setacvalueindex", "/setdcvalueindex"):
            subprocess.run(
                [
                    "powercfg",
                    acdc,
                    scheme,
                    "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1",
                    "12bbebe6-58d6-4636-95bb-3217ef867c1a",
                    "0",
                ],
                capture_output=True,
                check=False,
            )
        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        self.current_profile = PROFILE_SUPREME_ECO

        self.quarantine_background_processes()
        logger.info("[+] SUPREME-ECO Mode activated: 1.2 GHz ceiling, deepest safe C6 parking, hotspot-safe.")
        return True

    def apply_light_eco_mode(self) -> bool:
        """
        LIGHT-ECO Profile:
        Allows 6 threads active (18 parked), 2600 MHz clamp, 65% throttle max, EPP = 50.
        """
        logger.info("[*] Applying LIGHT-ECO Profile...")
        scheme = self._eco_scheme_guid or "SCHEME_CURRENT"
        self._unlock_hidden_power_attributes(scheme)

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),
            (GUIDS_PROCFREQMAX, "2600"),  # 2.6 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "65"),  # 65% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),
            (GUIDS_CPMINCORES, "25"),  # 25% = 6 active threads (18 parked)
            (GUIDS_CPMAXCORES, "25"),
            (GUIDS_PERFEPP, "50"),
            (GUIDS_IDLEDISABLE, "0"),
        ]
        self._apply_subgroup_values(scheme, settings)

        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        for acdc in ("/setacvalueindex", "/setdcvalueindex"):
            subprocess.run(
                [
                    "powercfg",
                    acdc,
                    scheme,
                    "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1",
                    "12bbebe6-58d6-4636-95bb-3217ef867c1a",
                    "0",
                ],
                capture_output=True,
                check=False,
            )
        subprocess.run(["powercfg", "/setactive", scheme], capture_output=True, check=False)
        self.current_profile = PROFILE_LIGHT_ECO
        logger.info("[+] LIGHT-ECO Mode activated.")
        return True

    def apply_stock_mode(self) -> bool:
        """
        STOCK GAMING Profile:
        Restores full 12C/24T unparked, PBO enabled, unconstrained clocks.
        """
        logger.info("[*] Applying STOCK GAMING Profile (100% Unconstrained)...")
        state = self.boot_mgr.load_state()
        orig_scheme = state.get("original_power_scheme_guid") or "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"

        subprocess.run(["powercfg", "/setactive", orig_scheme], capture_output=True, check=False)
        self.restore_all_process_affinities()
        self.current_profile = PROFILE_STOCK
        logger.info("[+] STOCK GAMING Mode restored.")
        return True

    # -------------------------------------------------------------------------
    # Core Quarantine & Process Affinity
    # -------------------------------------------------------------------------
    def quarantine_background_processes(self) -> None:
        """
        Quarantines non-critical user & background processes to Core 0
        (Logical processors 0 and 1, Bitmask 0x03) at IDLE_PRIORITY_CLASS.
        Leaves CCD1 (Threads 12..23) and CCD0 Cores 1..5 in C6 sleep.
        """
        current_pid = os.getpid()
        protected_process_names = {
            "system",
            "registry",
            "smss.exe",
            "csrss.exe",
            "wininit.exe",
            "services.exe",
            "lsass.exe",
            "svchost.exe",
            "fontdrvhost.exe",
            "dwm.exe",
            "spoolsv.exe",
            "python.exe",
            "kixou.exe",
        }

        # Affinity mask for Core 0 (Threads 0 & 1): 0b11 = 0x03
        core0_affinity = [0, 1]

        count = 0
        for proc in psutil.process_iter(["pid", "name"]):
            try:
                pid = proc.info["pid"]
                name = proc.info["name"]
                if not name or pid in (0, 4, current_pid):
                    continue
                if name.lower() in protected_process_names:
                    continue

                p = psutil.Process(pid)
                # Save original affinity and priority if not already cached
                if pid not in self._saved_affinities:
                    try:
                        self._saved_affinities[pid] = p.cpu_affinity()
                        self._saved_priorities[pid] = p.nice()
                    except Exception:
                        pass

                p.cpu_affinity(core0_affinity)
                p.nice(psutil.IDLE_PRIORITY_CLASS)
                count += 1
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
            except Exception:
                continue

        logger.info(f"[+] Quarantined {count} background processes to Core 0 (Bitmask 0x03).")

    def restore_all_process_affinities(self) -> None:
        """Restores processes to their original affinities or every logical thread."""
        try:
            logical = psutil.cpu_count(logical=True) or 24
        except Exception:
            logical = 24
        all_threads = list(range(logical))
        for proc in psutil.process_iter(["pid", "name"]):
            try:
                pid = proc.info["pid"]
                if pid in (0, 4):
                    continue
                p = psutil.Process(pid)
                # Restore cached affinity if exists, otherwise open to all 24 threads
                target_affinity = self._saved_affinities.get(pid, all_threads)
                target_priority = self._saved_priorities.get(pid, psutil.NORMAL_PRIORITY_CLASS)
                p.cpu_affinity(target_affinity)
                p.nice(target_priority)
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
            except Exception:
                continue
        self._saved_affinities.clear()
        self._saved_priorities.clear()
        logger.info("[+] Restored process affinities across all 24 threads.")


# Singleton instance
cpu_optimizer = CpuOptimizer()
