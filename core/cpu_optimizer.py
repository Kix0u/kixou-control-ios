"""
Kixou Control Center - AMD Ryzen 9 5900X Silicon, C-States & Core Parking Engine
Writes processor power settings through PowrProf, configures deep C6 core parking,
and quarantines background processes to Core 0 (CCD0) at idle priority.
"""

import math
import os
import logging
import threading
import time
from typing import Dict, Any, List, Optional
import psutil

from core import win_power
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

# Wireless Adapter Settings -> Power Saving Mode (0 = Maximum Performance)
SUB_WIRELESS_GUID = "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1"
SETTING_WIRELESS_POWER_GUID = "12bbebe6-58d6-4636-95bb-3217ef867c1a"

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
        self._quarantine_running = False
        self._quarantine_thread: Optional[threading.Thread] = None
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

    @staticmethod
    def _scheme_exists(guid: str) -> bool:
        """Checks if a power scheme GUID is registered (in-process)."""
        return win_power.scheme_exists(guid)

    @staticmethod
    def _duplicate_scheme(source_guid: str, name: str) -> Optional[str]:
        """Duplicates a power scheme and gives it a friendly name."""
        new_guid = win_power.duplicate_scheme(
            source_guid,
            name,
            "Kixou Control Center Ultra-Low-Power Profile",
        )
        if new_guid:
            logger.info(f"Created dedicated power scheme: {name} ({new_guid})")
        return new_guid

    def _apply_subgroup_values(self, scheme: str, setting_list: List[tuple]) -> None:
        """Sets both AC and DC values for given GUIDs with aliases."""
        for guid_aliases, val in setting_list:
            for g in guid_aliases:
                win_power.write_ac_dc(scheme, SUB_PROCESSOR_GUID, g, int(val))

    @staticmethod
    def _parking_percent(min_cores: int) -> str:
        """Core-parking percentage that keeps N physical cores awake.

        The old values were hard-coded for the 12-core Ryzen 9 5900X (17 % and
        25 %). Deriving them from the real core count keeps the same headroom
        on another CPU instead of starving it.
        """
        physical = psutil.cpu_count(logical=False) or 6
        return str(max(1, min(100, int(math.ceil(min_cores * 100.0 / max(1, physical))))))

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

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),  # Boost disabled
            (GUIDS_PROCFREQMAX, "1800"),  # 1.8 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "40"),  # 40% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),  # 5% Min State
            # 17% = 4 active threads (2 physical cores). Parking down to 8% (2 SMT
            # siblings of a single core) starved the ICS/DHCP stack and cut the
            # connection sharing, so we keep a full physical core pair alive.
            (GUIDS_CPMINCORES, self._parking_percent(2)),
            (GUIDS_CPMAXCORES, self._parking_percent(2)),
            (GUIDS_PERFEPP, "100"),  # 100 = Maximum Energy Efficiency
            (GUIDS_IDLEDISABLE, "0"),  # Enable hardware C-states (C6 sleep)
        ]
        self._apply_subgroup_values(scheme, settings)

        # Keep Wireless Adapter Power Saving at Maximum Performance (0) so the
        # Hotspot never drops, then activate the scheme once.
        win_power.write_ac_dc(scheme, SUB_WIRELESS_GUID, SETTING_WIRELESS_POWER_GUID, 0)
        win_power.set_active_scheme(scheme)
        self.current_profile = PROFILE_ULTRA_ECO

        # Quarantine non-essential background processes to Core 0, then keep
        # catching programs opened after the switch.
        self.quarantine_background_processes()
        self.start_quarantine_watchdog()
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

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),  # Boost disabled
            (GUIDS_PROCFREQMAX, "1200"),  # 1.2 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "25"),  # 25% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),  # 5% Min State
            # Keep a full physical core pair alive: the ICS/DHCP stack needs it.
            (GUIDS_CPMINCORES, self._parking_percent(2)),
            (GUIDS_CPMAXCORES, self._parking_percent(2)),
            (GUIDS_PERFEPP, "100"),  # 100 = Maximum Energy Efficiency
            (GUIDS_IDLEDISABLE, "0"),  # Enable hardware C-states (C6 sleep)
        ]
        self._apply_subgroup_values(scheme, settings)

        # Keep the wireless adapter awake enough for the Hotspot to survive.
        win_power.write_ac_dc(scheme, SUB_WIRELESS_GUID, SETTING_WIRELESS_POWER_GUID, 0)
        win_power.set_active_scheme(scheme)
        self.current_profile = PROFILE_SUPREME_ECO

        self.quarantine_background_processes()
        self.start_quarantine_watchdog()
        logger.info("[+] SUPREME-ECO Mode activated: 1.2 GHz ceiling, deepest safe C6 parking, hotspot-safe.")
        return True

    def apply_light_eco_mode(self) -> bool:
        """
        LIGHT-ECO Profile:
        Allows 6 threads active (18 parked), 2600 MHz clamp, 65% throttle max, EPP = 50.
        """
        logger.info("[*] Applying LIGHT-ECO Profile...")
        scheme = self._eco_scheme_guid or "SCHEME_CURRENT"

        settings = [
            (GUIDS_PERFBOOSTMODE, "0"),
            (GUIDS_PROCFREQMAX, "2600"),  # 2.6 GHz Max
            (GUIDS_PROCTHROTTLEMAX, "65"),  # 65% Max State
            (GUIDS_PROCTHROTTLEMIN, "5"),
            (GUIDS_CPMINCORES, self._parking_percent(3)),  # 3 cores = 6 threads on the 5900X
            (GUIDS_CPMAXCORES, self._parking_percent(3)),
            (GUIDS_PERFEPP, "50"),
            (GUIDS_IDLEDISABLE, "0"),
        ]
        self._apply_subgroup_values(scheme, settings)

        win_power.write_ac_dc(scheme, SUB_WIRELESS_GUID, SETTING_WIRELESS_POWER_GUID, 0)
        win_power.set_active_scheme(scheme)
        self.current_profile = PROFILE_LIGHT_ECO
        # LIGHT keeps all cores usable, so undo the ULTRA/SUPREME quarantine.
        self.stop_quarantine_watchdog()
        if self._saved_affinities:
            self.restore_all_process_affinities()
        logger.info("[+] LIGHT-ECO Mode activated.")
        return True

    def apply_stock_mode(self) -> bool:
        """
        STOCK GAMING Profile:
        Restores full 12C/24T unparked, PBO enabled, unconstrained clocks.
        """
        logger.info("[*] Applying STOCK GAMING Profile (100% Unconstrained)...")
        self.stop_quarantine_watchdog()
        state = self.boot_mgr.load_state()
        orig_scheme = state.get("original_power_scheme_guid") or "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"

        win_power.set_active_scheme(orig_scheme)
        self.restore_all_process_affinities()
        self.current_profile = PROFILE_STOCK
        logger.info("[+] STOCK GAMING Mode restored.")
        return True

    # -------------------------------------------------------------------------
    # Core Quarantine & Process Affinity
    # -------------------------------------------------------------------------
    def quarantine_background_processes(self, new_only: bool = False) -> None:
        """
        Quarantines non-critical user & background processes to Core 0
        (Logical processors 0 and 1, Bitmask 0x03) at IDLE_PRIORITY_CLASS.
        Leaves CCD1 (Threads 12..23) and CCD0 Cores 1..5 in C6 sleep.

        ``new_only`` is used by the periodic keeper: it only touches processes
        opened after the profile switch, so the saved affinity map stays small.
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
                if new_only and pid in self._saved_affinities:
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

    def _quarantine_loop(self) -> None:
        """Re-applies the quarantine to programs opened after the switch."""
        while self._quarantine_running:
            time.sleep(120.0)
            if not self._quarantine_running:
                break
            if self.current_profile in (PROFILE_ULTRA_ECO, PROFILE_SUPREME_ECO):
                try:
                    self.quarantine_background_processes(new_only=True)
                except Exception as exc:
                    logger.debug(f"Quarantine keeper pass failed: {exc}")

    def start_quarantine_watchdog(self) -> None:
        """Starts the periodic re-quarantine thread (idempotent)."""
        if self._quarantine_running:
            return
        self._quarantine_running = True
        self._quarantine_thread = threading.Thread(
            target=self._quarantine_loop, name="KixouQuarantineKeeper", daemon=True
        )
        self._quarantine_thread.start()

    def stop_quarantine_watchdog(self) -> None:
        self._quarantine_running = False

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
