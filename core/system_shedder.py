"""
Kixou Control Center - Volatile Service & Bloatware Shedder
Stops heavy background services in memory without modifying their startup configuration,
suspends telemetry and game overlay processes, and restores them cleanly on exit.
"""

import os
import sys
import logging
import subprocess
from typing import List, Set, Optional
import psutil

logger = logging.getLogger("Kixou.SystemShedder")

# Target services to stop volatilely in RAM
SHEDDABLE_SERVICES = [
    "WSearch",  # Windows Search Indexer
    "SysMain",  # SuperFetch / Prefetch memory cache
    "DiagTrack",  # Connected User Experiences and Telemetry
    "wuauserv",  # Windows Update
    "Spooler",  # Print Spooler
    "VMAuthdService",  # VMware Authorization
    "VMnetDHCP",  # VMware Virtual DHCP
    "VMware NAT Service",  # VMware NAT
    "Steam Client Service",  # Steam background helper
    "EpicOnlineServices",  # Epic Games helper
    "Origin Web Helper Service",
    "RiotClientServices",
]

# Background processes to suspend
PROCESSES_TO_SUSPEND = [
    "searchhost.exe",
    "widgets.exe",
    "crossdeviceresume.exe",
    "gamebar.exe",
    "gamebarftserver.exe",
    "photos.exe",
    "cortana.exe",
    "feedbackhub.exe",
]


class SystemShedder:
    """
    Manages non-destructive shedding of background services and processes.
    """

    def __init__(self):
        self.stopped_services: Set[str] = set()
        self.suspended_pids: Set[int] = set()

    def shed_services_and_bloat(self) -> dict:
        """
        Stops unnecessary services in memory and suspends heavy background processes.
        """
        stopped = []
        suspended = []

        # 1. Stop background services in RAM
        for svc in SHEDDABLE_SERVICES:
            try:
                # Check status first
                res = subprocess.run(
                    [
                        "powershell",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-Command",
                        f"(Get-Service -Name '{svc}' -ErrorAction SilentlyContinue).Status",
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                if "Running" in res.stdout:
                    subprocess.run(
                        [
                            "powershell",
                            "-ExecutionPolicy",
                            "Bypass",
                            "-Command",
                            f"Stop-Service -Name '{svc}' -Force -ErrorAction SilentlyContinue",
                        ],
                        capture_output=True,
                        check=False,
                    )
                    self.stopped_services.add(svc)
                    stopped.append(svc)
            except Exception:
                pass

        # 2. Suspend non-critical background processes
        for proc in psutil.process_iter(["pid", "name"]):
            try:
                name = proc.info.get("name")
                pid = proc.info.get("pid")
                if name and pid and pid not in (0, 4, os.getpid()):
                    if name.lower() in PROCESSES_TO_SUSPEND:
                        p = psutil.Process(pid)
                        p.suspend()
                        self.suspended_pids.add(pid)
                        suspended.append(name)
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
            except Exception:
                continue

        logger.info(f"[+] Shedder stopped {len(stopped)} services and suspended {len(suspended)} processes.")
        return {"status": "ok", "stopped_services": stopped, "suspended_processes": suspended}

    def restore_services_and_bloat(self) -> dict:
        """
        Restarts previously stopped services and resumes suspended processes.
        """
        resumed = []
        restarted = []

        # 1. Resume processes
        for pid in list(self.suspended_pids):
            try:
                p = psutil.Process(pid)
                p.resume()
                resumed.append(pid)
            except Exception:
                pass
        self.suspended_pids.clear()

        # 2. Restart services
        for svc in list(self.stopped_services):
            try:
                subprocess.run(
                    [
                        "powershell",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-Command",
                        f"Start-Service -Name '{svc}' -ErrorAction SilentlyContinue",
                    ],
                    capture_output=True,
                    check=False,
                )
                restarted.append(svc)
            except Exception:
                pass
        self.stopped_services.clear()

        logger.info(f"[+] Restored {len(restarted)} services and resumed {len(resumed)} processes.")
        return {"status": "ok", "restarted_services": restarted, "resumed_pids": resumed}


# Singleton instance
system_shedder = SystemShedder()
