"""
Kixou Control Center - Always-on background service helper.

The web server + telemetry + energy sampler must survive the visual dashboard
being closed.  This module starts that server as a detached headless process
and can probe its health, so the desktop app only has to be a front-end.
"""

from __future__ import annotations

import json
import logging
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, Optional

logger = logging.getLogger("Kixou.BackgroundService")

BASE_DIR = Path(__file__).resolve().parent.parent
LOGS_DIR = BASE_DIR / "logs"
CONSOLE_LOG = LOGS_DIR / "background_service_console.log"
DEFAULT_PORT = 8080


def _health_opener() -> urllib.request.OpenerDirector:
    # Never route the loopback health probe through a system proxy.
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def service_health(port: int = DEFAULT_PORT, timeout: float = 0.9) -> bool:
    """True when the Kixou server answers on 127.0.0.1:<port>."""
    url = f"http://127.0.0.1:{int(port)}/api/health"
    try:
        request = urllib.request.Request(url, headers={"Accept": "application/json"})
        with _health_opener().open(request, timeout=timeout) as response:
            payload = json.loads(response.read().decode("utf-8", "replace"))
        return bool(
            isinstance(payload, dict)
            and payload.get("status") == "ok"
            and "Kixou" in str(payload.get("service", ""))
        )
    except Exception:
        return False


def _python_executable() -> str:
    venv_python = BASE_DIR / ".venv" / "Scripts" / "python.exe"
    if venv_python.exists():
        return str(venv_python)
    return sys.executable or "python"


def launch_background_service(port: int = DEFAULT_PORT) -> Optional[int]:
    """Starts ``main.py --headless --service`` detached and returns its PID."""
    LOGS_DIR.mkdir(parents=True, exist_ok=True)
    args = [
        _python_executable(),
        str(BASE_DIR / "main.py"),
        "--headless",
        "--service",
        "--boot-stock",
        "--port",
        str(int(port)),
    ]
    creationflags = 0
    if os.name == "nt":
        creationflags = (
            getattr(subprocess, "CREATE_NO_WINDOW", 0)
            | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
            | getattr(subprocess, "DETACHED_PROCESS", 0)
        )
    try:
        with open(CONSOLE_LOG, "ab", buffering=0) as console:
            proc = subprocess.Popen(
                args,
                cwd=str(BASE_DIR),
                stdin=subprocess.DEVNULL,
                stdout=console,
                stderr=subprocess.STDOUT,
                creationflags=creationflags,
                close_fds=True,
            )
        logger.info("[+] Background server launched (PID %s, port %s).", proc.pid, port)
        return proc.pid
    except Exception as exc:
        logger.error("Could not launch the background server: %s", exc)
        return None


def ensure_background_service(port: int = DEFAULT_PORT, timeout: float = 20.0) -> bool:
    """Returns True when a Kixou server is alive, starting it if necessary."""
    if service_health(port):
        return True
    launch_background_service(port)
    deadline = time.monotonic() + max(1.0, float(timeout))
    while time.monotonic() < deadline:
        if service_health(port):
            return True
        time.sleep(0.5)
    logger.warning("Background server did not answer within %.0f s.", timeout)
    return False


def service_pid(port: int = DEFAULT_PORT) -> Optional[int]:
    """Best-effort PID of the process listening on the server port."""
    try:
        import psutil

        for connection in psutil.net_connections(kind="inet"):
            if (
                connection.laddr
                and connection.laddr.port == int(port)
                and connection.status == psutil.CONN_LISTEN
                and connection.pid
            ):
                return int(connection.pid)
    except Exception:
        pass
    return None


def service_status(port: int = DEFAULT_PORT) -> Dict[str, Any]:
    running = service_health(port)
    return {
        "running": running,
        "port": int(port),
        "pid": service_pid(port) if running else None,
        "mode": "background",
        "log": str(CONSOLE_LOG),
    }


__all__ = [
    "service_health",
    "launch_background_service",
    "ensure_background_service",
    "service_pid",
    "service_status",
]
