"""
Kixou Control Center - Application Launcher & Interactive Web Terminal Engine
Controls Windows desktop applications (Spotify, Discord, Steam, Browsers, Task Manager)
and executes asynchronous PowerShell/CMD shell commands with working directory tracking.
"""

import os
import sys
import time
import shutil
import logging
import subprocess
from pathlib import Path
from typing import Dict, Any, List, Optional
import psutil

from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.AppTerminal")

BASE_DIR = Path(__file__).resolve().parent.parent
CUSTOM_APPS_FILE = BASE_DIR / "custom_apps.json"

DEFAULT_APPS = [
    {
        "id": "spotify",
        "name": "Spotify",
        "process_name": "Spotify.exe",
        "launch_cmd": r"%APPDATA%\Spotify\Spotify.exe",
        "icon": "music",
    },
    {
        "id": "discord",
        "name": "Discord",
        "process_name": "Discord.exe",
        "launch_cmd": r"%LOCALAPPDATA%\Discord\Update.exe --processStart Discord.exe",
        "icon": "message-square",
    },
    {
        "id": "steam",
        "name": "Steam",
        "process_name": "steam.exe",
        "launch_cmd": r"C:\Program Files (x86)\Steam\steam.exe",
        "icon": "gamepad-2",
    },
    {
        "id": "taskmgr",
        "name": "Task Manager",
        "process_name": "Taskmgr.exe",
        "launch_cmd": "taskmgr.exe",
        "icon": "activity",
    },
    {
        "id": "explorer",
        "name": "Windows Explorer",
        "process_name": "explorer.exe",
        "launch_cmd": "explorer.exe",
        "icon": "folder",
    },
    {
        "id": "browser",
        "name": "Edge / Chrome",
        "process_name": "msedge.exe",
        "launch_cmd": "start msedge",
        "icon": "globe",
    },
]


class AppTerminalManager:
    """Manages application lifecycle and interactive web terminal execution."""

    def __init__(self):
        # Default the shell to the user's home (or KIXOU_TERMINAL_CWD) instead of
        # a hardcoded profile path that only exists on one machine.
        self.current_working_dir = os.environ.get("KIXOU_TERMINAL_CWD") or str(Path.home())
        self.running_process: Optional[subprocess.Popen] = None
        self.custom_apps: List[Dict[str, Any]] = self._load_custom_apps()

    def _load_custom_apps(self) -> List[Dict[str, Any]]:
        data = atomic_read_json(CUSTOM_APPS_FILE, default=[])
        if isinstance(data, list):
            return [item for item in data if isinstance(item, dict)]
        return []

    def save_custom_apps(self) -> None:
        try:
            atomic_write_json(CUSTOM_APPS_FILE, self.custom_apps)
        except Exception as e:
            logger.error(f"Error saving custom apps: {e}")

    def add_custom_app(self, name: str, launch_path: str, icon: str = "terminal") -> Dict[str, Any]:
        """Registers a user-defined executable, Python script, or batch file."""
        app_id = f"custom_{int(time.time())}"
        proc_name = Path(launch_path).name
        app_entry = {
            "id": app_id,
            "name": name,
            "process_name": proc_name,
            "launch_cmd": launch_path,
            "icon": icon,
            "is_custom": True,
        }
        self.custom_apps.append(app_entry)
        self.save_custom_apps()
        return app_entry

    def delete_custom_app(self, app_id: str) -> bool:
        self.custom_apps = [a for a in self.custom_apps if a.get("id") != app_id]
        self.save_custom_apps()
        return True

    def get_all_apps_status(self) -> List[Dict[str, Any]]:
        """Returns list of apps with real-time running state, PIDs, and RAM consumption."""
        all_apps = DEFAULT_APPS + self.custom_apps
        running_procs = {}

        for p in psutil.process_iter(["pid", "name", "memory_info"]):
            try:
                name_low = (p.info["name"] or "").lower()
                mem_mb = (p.info["memory_info"].rss / (1024 * 1024)) if p.info.get("memory_info") else 0
                if name_low not in running_procs:
                    running_procs[name_low] = {"pids": [], "ram_mb": 0.0}
                running_procs[name_low]["pids"].append(p.info["pid"])
                running_procs[name_low]["ram_mb"] += mem_mb
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue

        results = []
        for app in all_apps:
            p_target = app["process_name"].lower()
            match = running_procs.get(p_target)
            is_running = bool(match and match["pids"])
            ram_mb = round(match["ram_mb"], 1) if is_running else 0.0

            results.append(
                {
                    "id": app["id"],
                    "name": app["name"],
                    "icon": app.get("icon", "package"),
                    "process_name": app["process_name"],
                    "is_running": is_running,
                    "ram_mb": ram_mb,
                    "pids": match["pids"] if is_running else [],
                    "is_custom": app.get("is_custom", False),
                }
            )

        return results

    def launch_app(self, app_id: str) -> bool:
        """Launches an application by id."""
        target = next((a for a in (DEFAULT_APPS + self.custom_apps) if a["id"] == app_id), None)
        if not target:
            return False

        cmd = os.path.expandvars(target["launch_cmd"])
        try:
            subprocess.Popen(cmd, shell=True)
            logger.info(f"[+] Launched application: {target['name']}")
            return True
        except Exception as e:
            logger.error(f"Error launching {target['name']}: {e}")
            return False

    def close_app(self, app_id: str) -> bool:
        """Terminates all running processes of an application."""
        target = next((a for a in (DEFAULT_APPS + self.custom_apps) if a["id"] == app_id), None)
        if not target:
            return False

        p_name = target["process_name"].lower()
        killed = 0
        for p in psutil.process_iter(["pid", "name"]):
            try:
                if (p.info["name"] or "").lower() == p_name:
                    p.terminate()
                    killed += 1
            except (psutil.NoSuchProcess, psutil.AccessDenied):
                continue
        logger.info(f"[+] Closed app {target['name']} ({killed} instances terminated).")
        return True

    # -------------------------------------------------------------------------
    # Interactive Web Terminal Execution
    # -------------------------------------------------------------------------
    def execute_terminal_command(
        self, command: str, shell_type: str = "powershell", timeout_sec: int = 45
    ) -> Dict[str, Any]:
        """
        Executes a shell command asynchronously in the persistent working directory.
        Handles 'cd' directory changes, timeouts, and capture.
        """
        clean_cmd = command.strip()
        if not clean_cmd:
            return {"output": "", "cwd": self.current_working_dir, "returncode": 0}

        # Handle 'cd' navigation directly in Python to maintain state
        if clean_cmd.lower().startswith("cd ") or clean_cmd.lower() == "cd":
            parts = clean_cmd.split(maxsplit=1)
            target_path = parts[1].strip("\"'") if len(parts) > 1 else str(Path.home())
            new_dir = (Path(self.current_working_dir) / target_path).resolve()
            if new_dir.exists() and new_dir.is_dir():
                self.current_working_dir = str(new_dir)
                return {
                    "output": f"Directory changed to: {self.current_working_dir}",
                    "cwd": self.current_working_dir,
                    "returncode": 0,
                }
            else:
                return {"output": f"Path not found: {target_path}", "cwd": self.current_working_dir, "returncode": 1}

        # Build execution command
        if shell_type.lower() == "cmd":
            exec_args = ["cmd.exe", "/c", clean_cmd]
        else:
            exec_args = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", clean_cmd]

        try:
            start_t = time.time()
            self.running_process = subprocess.Popen(
                exec_args,
                cwd=self.current_working_dir,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                errors="replace",
            )

            try:
                stdout, stderr = self.running_process.communicate(timeout=timeout_sec)
                ret_code = self.running_process.returncode
            except subprocess.TimeoutExpired:
                self.running_process.kill()
                stdout, stderr = self.running_process.communicate()
                stderr += f"\n[!] Command timed out after {timeout_sec} seconds."
                ret_code = -1
            finally:
                self.running_process = None

            duration = round(time.time() - start_t, 2)
            combined_output = (stdout + "\n" + stderr).strip() if stderr else stdout.strip()

            return {
                "output": combined_output or "(Command executed with no output)",
                "cwd": self.current_working_dir,
                "returncode": ret_code,
                "duration_sec": duration,
            }
        except Exception as e:
            return {
                "output": f"Execution error: {e}",
                "cwd": self.current_working_dir,
                "returncode": 1,
                "duration_sec": 0.0,
            }

    def kill_running_command(self) -> bool:
        """Kills the active terminal child process if hanging."""
        if self.running_process:
            try:
                self.running_process.kill()
                logger.info("[+] Terminated active terminal command.")
                return True
            except Exception as e:
                logger.error(f"Error killing terminal process: {e}")
        return False


# Singleton instance
app_terminal_manager = AppTerminalManager()
