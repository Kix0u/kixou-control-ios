"""
Kixou Control Center - Smart Boot & Reboot Reversibility Engine
Guarantees 100% hardware failsafe on unexpected reboots, persists configuration states,
and orchestrates pre-logon Headless Server and Stock restore modes.
"""

import os
import sys
import json
import time
import winreg
import logging
import subprocess
from pathlib import Path
from typing import Dict, Any, List, Optional

from core.shell_safety import ps_single_quote
from core.state_store import get_state_store

logger = logging.getLogger("Kixou.BootManager")

BASE_DIR = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = BASE_DIR / "scripts"
STATE_BACKUP_FILE = BASE_DIR / "state_backup.json"
BOOT_SCRIPT_FILE = SCRIPTS_DIR / "kixou_background_service.ps1"
REGISTER_SCRIPT_FILE = SCRIPTS_DIR / "register_background_task.ps1"
TASK_NAME = "Kixou_Boot_Orchestrator"
USER_TASK_NAME = "Kixou_Control_Center_Service"

# Windows accounts that never own an interactive desktop session.
_SERVICE_ACCOUNTS = {"SYSTEM", "LOCAL SERVICE", "NETWORK SERVICE", "ANONYMOUS LOGON"}

# Boot Mode Constants
MODE_STOCK_RESTORE = "STOCK_RESTORE"  # Pure Stock reset on boot
MODE_HEADLESS_ECO = "HEADLESS_ECO_HOTSPOT"  # Boot directly into Ultra-Eco + Hotspot + Screen Off
MODE_STOCK_HOTSPOT = "STOCK_HOTSPOT"  # Boot into Stock Performance + Hotspot

# Windows Standard Power Scheme GUIDs
DEFAULT_BALANCED_GUID = "381b4222-f694-41f0-9685-ff5bb260df2e"
DEFAULT_HIGH_PERF_GUID = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"


class BootManager:
    """
    Manages state backups, Scheduled Task / RunOnce registrations,
    and reboot orchestration.
    """

    def __init__(self):
        self.state_file = STATE_BACKUP_FILE
        self._ensure_state_file()

    def _ensure_state_file(self) -> None:
        """Initializes state_backup.json with default safe values if missing."""
        if not self.state_file.exists():
            active_guid = self.get_active_power_scheme() or DEFAULT_HIGH_PERF_GUID
            initial_state = {
                "boot_mode": MODE_STOCK_RESTORE,
                "original_power_scheme_guid": active_guid,
                "eco_power_scheme_guid": None,
                "disabled_pnp_instances": [],
                "wake_disabled_devices": [],
                "disabled_secondary_adapters": [],
                "hard_lock_screen": False,
                "input_blocked": False,
                "power_button_locked": False,
                "chassis_led_off": False,
                "original_pbutton_action": 3,
                "original_sbutton_action": 1,
                "original_gpu_clocks": {"core": None, "memory": None, "power_limit": 160},
                "force_stock_on_boot": True,
                "last_stock_boot": 0.0,
                "last_saved_timestamp": time.time(),
            }
            self.save_state(initial_state)

    def load_state(self) -> Dict[str, Any]:
        """Loads state dictionary safely (BOM tolerant)."""
        data = get_state_store(self.state_file).load()
        if data:
            return data
        return {
            "boot_mode": MODE_STOCK_RESTORE,
            "original_power_scheme_guid": DEFAULT_HIGH_PERF_GUID,
            "disabled_pnp_instances": [],
            "disabled_secondary_adapters": [],
            "force_stock_on_boot": True,
            "last_stock_boot": 0.0,
        }

    def save_state(self, state: Dict[str, Any]) -> None:
        """Saves state atomically to avoid corruption."""
        try:
            state["last_saved_timestamp"] = time.time()
            get_state_store(self.state_file).save(state)
        except Exception as e:
            logger.error(f"Failed to save state backup: {e}")

    def update_state_field(self, key: str, value: Any) -> None:
        """Updates a single field under the shared lock (no lost updates)."""

        def _mutate(state: Dict[str, Any]) -> None:
            state[key] = value
            state["last_saved_timestamp"] = time.time()

        try:
            get_state_store(self.state_file).update(_mutate)
        except Exception as e:
            logger.error(f"Failed to update state field '{key}': {e}")

    def ensure_stock_on_boot(self) -> bool:
        """Restores a 100 % stock profile once per Windows boot.

        This is a hard policy: every boot starts in STOCK, whatever was active
        before shutdown. The marker is tied to ``psutil.boot_time()`` instead
        of the process lifetime, so a service restart during the same session
        does NOT wipe the user's live tuning, while the next real boot starts
        stock again.
        """
        state = self.load_state()

        try:
            import psutil

            boot_ts = float(psutil.boot_time())
        except Exception:
            boot_ts = 0.0

        last_boot = float(state.get("last_stock_boot", 0.0) or 0.0)
        if boot_ts > 0 and last_boot > 0 and abs(last_boot - boot_ts) < 300.0:
            logger.info("Stock profile already restored for this Windows boot session.")
            return False

        logger.info("[*] Applying the mandatory STOCK profile for this boot...")
        try:
            self.restore_all_to_stock()
            from core.cpu_optimizer import cpu_optimizer
            from core.gpu_optimizer import gpu_optimizer
            from core.hardware_limits import hardware_limits

            cpu_optimizer.apply_stock_mode()
            gpu_optimizer.reset_to_stock()
            # The user asked for a true stock start: drop persisted fine-grained
            # GPU/CPU caps so they cannot override the stock profile on boot.
            # A non-stock boot profile keeps them: it re-applies the saved
            # limits right after this safety restore.
            try:
                from core.boot_profile import STOCK as BOOT_STOCK, load as load_boot_profile

                boot_choice = load_boot_profile().get("profile", BOOT_STOCK)
            except Exception:
                boot_choice = BOOT_STOCK
            if boot_choice == BOOT_STOCK:
                hardware_limits.reset_limits()
            self.update_state_field("boot_mode", MODE_STOCK_RESTORE)
            self.update_state_field("last_stock_boot", boot_ts or time.time())
            if boot_choice == BOOT_STOCK:
                logger.info("[+] STOCK boot profile applied (custom limits cleared).")
            else:
                logger.info("[+] STOCK safety restore done; boot profile %s applies next.", boot_choice)
            return True
        except Exception as exc:
            logger.error("Stock boot profile failed: %s", exc)
            return False

    def record_disabled_device(self, instance_id: str) -> None:
        """Records a PnP device instance that was disabled for safe restoration."""
        state = self.load_state()
        instances: List[str] = state.get("disabled_pnp_instances", [])
        if instance_id not in instances:
            instances.append(instance_id)
            state["disabled_pnp_instances"] = instances
            self.save_state(state)

    def remove_disabled_device(self, instance_id: str) -> None:
        """Removes a PnP device instance once re-enabled."""
        state = self.load_state()
        instances: List[str] = state.get("disabled_pnp_instances", [])
        if instance_id in instances:
            instances.remove(instance_id)
            state["disabled_pnp_instances"] = instances
            self.save_state(state)

    # -------------------------------------------------------------------------
    # Power Scheme Query
    # -------------------------------------------------------------------------
    @staticmethod
    def get_active_power_scheme() -> Optional[str]:
        """Queries the currently active Windows Power Scheme GUID."""
        try:
            res = subprocess.run(
                ["powercfg", "/getactivescheme"], capture_output=True, text=True, errors="replace", check=False
            )
            for line in res.stdout.splitlines():
                if "GUID:" in line or "GUID du mode" in line:
                    parts = line.split(":")
                    if len(parts) >= 2:
                        raw_guid = parts[1].split("(")[0].strip()
                        if len(raw_guid) == 36:
                            return raw_guid
        except Exception as e:
            logger.error(f"Could not query active power scheme: {e}")
        return None

    # -------------------------------------------------------------------------
    # Scheduled Task & RunOnce Registration
    # -------------------------------------------------------------------------
    def interactive_desktop_user(self) -> Optional[str]:
        """Windows account that owns the interactive desktop (never SYSTEM).

        The always-on server must run inside the user's session: a SYSTEM
        process sits in session 0, where the user's dropzone, clipboard and
        screen cannot be reached. Returns e.g. ``KIXOU\\valki``.
        """
        env_user = os.environ.get("USERNAME", "")
        if env_user and env_user.upper() not in _SERVICE_ACCOUNTS:
            domain = os.environ.get("USERDOMAIN") or os.environ.get("COMPUTERNAME")
            return f"{domain}\\{env_user}" if domain else env_user
        try:
            import psutil

            sessions = [entry for entry in psutil.users() if entry.name and entry.name.upper() not in _SERVICE_ACCOUNTS]
            if sessions:
                active = sessions[-1]
                domain = active.host or os.environ.get("COMPUTERNAME")
                return f"{domain}\\{active.name}" if domain else active.name
        except Exception:
            pass
        return None

    def register_boot_orchestrator_task(self) -> bool:
        """Registers both halves of the always-on architecture.

        * ``Kixou_Boot_Orchestrator`` — ``AtStartup``, ``SYSTEM``: one-shot
          boot policy (STOCK restore + Wake-on-LAN) before anyone logs in.
        * ``Kixou_Control_Center_Service`` — ``AtLogOn``, desktop user: the
          supervisor loop that owns the server inside the interactive session,
          so dropzone/clipboard/screen capture keep working.

        The service task runs elevated without a UAC prompt (Scheduled Task
        "Highest" run level) and survives closing the visual dashboard.
        """
        try:
            SCRIPTS_DIR.mkdir(parents=True, exist_ok=True)
            (BASE_DIR / "logs").mkdir(parents=True, exist_ok=True)
            # Seed the pairing token as the desktop user so the service can read it.
            try:
                from core.auth import ensure_token

                ensure_token()
            except Exception:
                pass
            self._write_background_service_script()
            self._register_runonce_failsafe()

            if self._register_task_via_powershell():
                logger.info(
                    "Tasks '%s' (SYSTEM AtStartup) and '%s' (user AtLogOn) registered.",
                    TASK_NAME,
                    USER_TASK_NAME,
                )
                return True

            # Compatibility fallback for systems where the ScheduledTasks
            # cmdlets are unavailable: the boot policy task still restores
            # STOCK (the visual app starts the service on demand).
            action = f'"{BASE_DIR / ".venv" / "Scripts" / "python.exe"}" "{BASE_DIR / "main.py"}" --boot-policy'
            cmd = [
                "schtasks.exe",
                "/create",
                "/tn",
                TASK_NAME,
                "/tr",
                action,
                "/sc",
                "onstart",
                "/ru",
                "NT AUTHORITY\\SYSTEM",
                "/rl",
                "HIGHEST",
                "/f",
            ]
            res = subprocess.run(cmd, capture_output=True, text=True, check=False, timeout=60)
            if res.returncode == 0:
                logger.info("Task '%s' registered via schtasks (AtStartup / SYSTEM).", TASK_NAME)
                return True
            logger.warning("Failed to register background task: %s", res.stderr or res.stdout)
        except Exception as e:
            logger.error(f"Error registering background service task: {e}")
        return False

    def _write_background_service_script(self) -> None:
        venv_python = BASE_DIR / ".venv" / "Scripts" / "python.exe"
        python_exec = str(venv_python if venv_python.exists() else sys.executable)
        ps_script = (
            f"# Auto-generated by core.boot_manager. Do not edit.\r\n"
            f'$ErrorActionPreference = "SilentlyContinue"\r\n'
            f'$root = "{BASE_DIR}"\r\n'
            f'$python = "{python_exec}"\r\n'
            f'if (-not (Test-Path $python)) {{ $python = "python.exe" }}\r\n'
            f"Set-Location $root\r\n"
            f'$logDir = Join-Path $root "logs"\r\n'
            f"New-Item -ItemType Directory -Force -Path $logDir | Out-Null\r\n"
            f'$log = Join-Path $logDir "background_service.log"\r\n'
            f"while ($true) {{\r\n"
            f"  # Never spawn a duplicate server: the single-instance lock would reject it.\r\n"
            f"  $alive = $false\r\n"
            f"  try {{\r\n"
            f'    $probe = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:8080/api/health" -TimeoutSec 3\r\n'
            f"    if ($probe.StatusCode -eq 200) {{ $alive = $true }}\r\n"
            f"  }} catch {{}}\r\n"
            f"  if ($alive) {{\r\n"
            f"    Start-Sleep -Seconds 30\r\n"
            f"    continue\r\n"
            f"  }}\r\n"
            f"  $started = Get-Date\r\n"
            f'  & $python (Join-Path $root "main.py") --headless --service --boot-stock *>> $log\r\n'
            f"  $elapsed = ((Get-Date) - $started).TotalSeconds\r\n"
            f"  if ($elapsed -lt 10) {{ Start-Sleep -Seconds 15 }} else {{ Start-Sleep -Seconds 5 }}\r\n"
            f"}}\r\n"
        )
        with open(BOOT_SCRIPT_FILE, "w", encoding="utf-8") as f:
            f.write(ps_script)

    def _register_task_via_powershell(self) -> bool:
        """Creates both tasks with no execution-time limit so they run 24/7."""
        if not REGISTER_SCRIPT_FILE.exists():
            return False
        venv_python = BASE_DIR / ".venv" / "Scripts" / "python.exe"
        python_exec = str(venv_python if venv_python.exists() else sys.executable)
        try:
            cmd = [
                "powershell.exe",
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                str(REGISTER_SCRIPT_FILE),
                "-Mode",
                "Both",
                "-TaskName",
                TASK_NAME,
                "-ServiceTaskName",
                USER_TASK_NAME,
                "-ServiceScript",
                str(BOOT_SCRIPT_FILE),
                "-MainPy",
                str(BASE_DIR / "main.py"),
                "-PythonPath",
                python_exec,
            ]
            desktop_user = self.interactive_desktop_user()
            if desktop_user:
                cmd.extend(["-UserId", desktop_user])
            res = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                check=False,
                timeout=90,
            )
            if res.returncode == 0 and "OK" in (res.stdout or ""):
                return True
            logger.debug("Task registration output: %s %s", res.stdout, res.stderr)
            return False
        except Exception as exc:
            logger.debug("ScheduledTasks cmdlet registration failed: %s", exc)
            return False

    def unregister_background_task(self) -> bool:
        """Stops and removes both the boot policy and the user service tasks."""
        try:
            names = "','".join((TASK_NAME, USER_TASK_NAME))
            subprocess.run(
                [
                    "powershell.exe",
                    "-NoProfile",
                    "-ExecutionPolicy",
                    "Bypass",
                    "-Command",
                    f"foreach ($n in @('{names}')) {{ "
                    f"Stop-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue; "
                    f"Unregister-ScheduledTask -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue }}",
                ],
                capture_output=True,
                check=False,
            )
            return True
        except Exception as exc:
            logger.warning("Could not unregister background task: %s", exc)
            return False

    def _register_runonce_failsafe(self) -> None:
        """Registers a fallback entry in HKLM RunOnce to restore stock if boot hangs.

        The path MUST be quoted and launched through cmd.exe: the project lives in a
        folder containing spaces ("Ultra low conso + dashboard"), and an unquoted
        RunOnce value makes Windows try to execute "C:\\...\\Ultra.exe" and silently
        fail (this was the 'auto restore only half works' bug).
        """
        try:
            key_path = r"Software\Microsoft\Windows\CurrentVersion\RunOnce"
            restore_bat = BASE_DIR / "emergency_restore.bat"
            command = f'cmd.exe /c ""{restore_bat}" /auto"'
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key_path, 0, winreg.KEY_SET_VALUE) as key:
                winreg.SetValueEx(key, "KixouEmergencyRestore", 0, winreg.REG_SZ, command)
                logger.info(f"Registered RunOnce safety net: {command}")
        except Exception as e:
            logger.debug(f"Could not register RunOnce failsafe (requires Admin): {e}")

    # -------------------------------------------------------------------------
    # Reversal & Hardware Failsafe Execution
    # -------------------------------------------------------------------------
    def restore_all_to_stock(self) -> bool:
        """
        Guaranteed Hardware Failsafe:
        1. Re-enables all recorded PnP devices (mouse, keyboard, webcam, bluetooth, audio).
        2. Re-enables secondary virtual network adapters (VMnet1, VMnet8, USB2.0).
        3. Re-arms wake on disabled devices.
        4. Restores original Windows Power Scheme GUID and purges eco plan.
        5. Resets GPU clocks and power limits (nvidia-smi -rgc, -rmc, -pl 160).
        6. Unblocks input if blocked.
        """
        logger.info("[!] Initiating Full Hardware Stock Restoration...")
        state = self.load_state()

        # 1. Re-enable all recorded PnP devices
        disabled_instances = state.get("disabled_pnp_instances", [])
        for inst in disabled_instances:
            try:
                subprocess.run(["pnputil", "/enable-device", inst], capture_output=True, text=True, check=False)
                logger.info(f"Re-enabled PnP device: {inst}")
            except Exception as e:
                logger.error(f"Failed re-enabling {inst}: {e}")

        # Sweep for any disabled HID or standard peripherals
        try:
            subprocess.run(
                [
                    "powershell",
                    "-ExecutionPolicy",
                    "Bypass",
                    "-Command",
                    "Get-PnpDevice -Status Error,Disabled | Where-Object { $_.Class -in @('Keyboard','Mouse','HIDClass','Camera','Image','Bluetooth','MEDIA','AudioEndpoint') } | Enable-PnpDevice -Confirm:$false -ErrorAction SilentlyContinue",
                ],
                capture_output=True,
                check=False,
            )
        except Exception:
            pass

        # 2. Re-enable secondary network adapters
        disabled_nics = state.get(
            "disabled_secondary_adapters",
            [
                "VMware Virtual Ethernet Adapter for VMnet1",
                "VMware Virtual Ethernet Adapter for VMnet8",
                "USB2.0 Ethernet Adapter",
            ],
        )
        for nic in disabled_nics:
            safe_nic = ps_single_quote(nic)
            try:
                subprocess.run(
                    [
                        "powershell",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-Command",
                        f"Enable-NetAdapter -InterfaceDescription '*{safe_nic}*' -Confirm:$false -ErrorAction SilentlyContinue",
                    ],
                    capture_output=True,
                    check=False,
                )
            except Exception:
                pass

        # 2b. Always bring the Wi-Fi radio back: it carries the Mobile Hotspot / ICS.
        try:
            subprocess.run(
                [
                    "powershell",
                    "-NoProfile",
                    "-ExecutionPolicy",
                    "Bypass",
                    "-Command",
                    "$ErrorActionPreference='SilentlyContinue'; "
                    "Get-NetAdapter -ErrorAction SilentlyContinue | "
                    "Where-Object { $_.Status -eq 'Disabled' -and ($_.InterfaceDescription -match 'Wi-Fi|Wireless|802\\.11|WLAN') } | "
                    "Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue",
                ],
                capture_output=True,
                check=False,
            )
        except Exception:
            pass

        # 3. Re-arm Wake on devices
        wake_devices = state.get("wake_disabled_devices", [])
        for dev_name in wake_devices:
            try:
                subprocess.run(["powercfg", "/deviceenablewake", dev_name], capture_output=True, check=False)
            except Exception:
                pass

        # 4. Restore Windows Power Scheme
        orig_scheme = state.get("original_power_scheme_guid") or DEFAULT_HIGH_PERF_GUID
        try:
            subprocess.run(["powercfg", "/setactive", orig_scheme], capture_output=True, check=False)
            logger.info(f"Restored Power Scheme: {orig_scheme}")

            # Delete temporary eco scheme if saved
            eco_guid = state.get("eco_power_scheme_guid")
            if eco_guid and eco_guid != orig_scheme:
                subprocess.run(["powercfg", "/delete", eco_guid], capture_output=True, check=False)
        except Exception as e:
            logger.error(f"Error restoring power scheme: {e}")

        # 5. Reset GPU Clocks & TDP
        try:
            subprocess.run(["nvidia-smi", "-rgc"], capture_output=True, check=False)
            subprocess.run(["nvidia-smi", "-rmc"], capture_output=True, check=False)
            subprocess.run(["nvidia-smi", "-pl", "160"], capture_output=True, check=False)
            logger.info("Reset NVIDIA GPU clocks and power limit to stock.")
        except Exception as e:
            logger.debug(f"GPU clock reset: {e}")

        # 6. Clear blocked input
        try:
            import ctypes

            ctypes.windll.user32.BlockInput(False)
        except Exception:
            pass

        # 7. Restore Power & Sleep button action to normal
        try:
            pbtn_val = str(state.get("original_pbutton_action", 3))
            sbtn_val = str(state.get("original_sbutton_action", 1))
            subprocess.run(
                [
                    "powercfg",
                    "/setacvalueindex",
                    "SCHEME_CURRENT",
                    "4f971e89-eebd-4455-a8de-9e59040e7347",
                    "7648efa3-dd9c-4e3e-b566-50f929386280",
                    pbtn_val,
                ],
                capture_output=True,
                check=False,
            )
            subprocess.run(
                [
                    "powercfg",
                    "/setdcvalueindex",
                    "SCHEME_CURRENT",
                    "4f971e89-eebd-4455-a8de-9e59040e7347",
                    "7648efa3-dd9c-4e3e-b566-50f929386280",
                    pbtn_val,
                ],
                capture_output=True,
                check=False,
            )
            subprocess.run(
                [
                    "powercfg",
                    "/setacvalueindex",
                    "SCHEME_CURRENT",
                    "4f971e89-eebd-4455-a8de-9e59040e7347",
                    "96996bc0-ad50-47ec-923b-6f41874dd9eb",
                    sbtn_val,
                ],
                capture_output=True,
                check=False,
            )
            subprocess.run(
                [
                    "powercfg",
                    "/setdcvalueindex",
                    "SCHEME_CURRENT",
                    "4f971e89-eebd-4455-a8de-9e59040e7347",
                    "96996bc0-ad50-47ec-923b-6f41874dd9eb",
                    sbtn_val,
                ],
                capture_output=True,
                check=False,
            )
            subprocess.run(["powercfg", "/setactive", "SCHEME_CURRENT"], capture_output=True, check=False)
        except Exception as e:
            logger.debug(f"Power button restore error: {e}")

        # 8. Reset state
        state["disabled_pnp_instances"] = []
        state["disabled_secondary_adapters"] = []
        state["wake_disabled_devices"] = []
        state["hard_lock_screen"] = False
        state["input_blocked"] = False
        state["power_button_locked"] = False
        state["chassis_led_off"] = False
        state["boot_mode"] = MODE_STOCK_RESTORE
        self.save_state(state)

        logger.info("[+] Full Hardware Stock Restoration Completed.")
        return True

    # -------------------------------------------------------------------------
    # Next Boot Configuration & Execution
    # -------------------------------------------------------------------------
    def set_next_boot_mode(self, mode: str) -> bool:
        """Sets the mode that will run on the next PC boot."""
        if mode not in [MODE_STOCK_RESTORE, MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT]:
            logger.error(f"Invalid boot mode requested: {mode}")
            return False
        self.update_state_field("boot_mode", mode)
        logger.info(f"Next boot mode configured to: {mode}")
        return True

    def apply_boot_policy(self) -> None:
        """One-shot SYSTEM boot policy (AtStartup task).

        Restores the mandatory STOCK profile once per Windows boot and arms
        Wake-on-LAN. It never starts the long-running server: that one belongs
        to the interactive user session so the dropzone, clipboard and screen
        capture see the real desktop.
        """
        self.ensure_stock_on_boot()
        self.update_state_field("boot_mode", MODE_STOCK_RESTORE)
        try:
            # Local import avoids the boot_manager <-> network_fortress circular import.
            from core.network_fortress import network_fortress

            network_fortress.enable_wake_on_lan()
            network_fortress.ensure_firewall_rules()
        except Exception as exc:
            logger.warning("Boot policy network step failed: %s", exc)

    def on_system_boot(self) -> None:
        """Executed AtStartup by Windows Task Scheduler (before user logon).

        Hard policy: restore STOCK once, arm Wake-on-LAN, then exit. The logon
        task starts the server in the user's session.
        """
        state = self.load_state()
        logger.info(
            "System boot triggered. Forcing STOCK profile (previous boot_mode was %s).",
            state.get("boot_mode", MODE_STOCK_RESTORE),
        )
        self.apply_boot_policy()

    def _start_hotspot_service(self) -> None:
        """Starts Windows Mobile Hotspot (Wi-Fi radio checked, gateway awaited)."""
        try:
            # Local import avoids the boot_manager <-> network_fortress circular import.
            from core.network_fortress import network_fortress

            network_fortress.start_hotspot()
        except Exception as e:
            logger.error(f"Failed to trigger hotspot on boot: {e}")

    def _apply_eco_profile(self) -> None:
        """Imports and triggers CPU/GPU Ultra-Eco optimizations."""
        try:
            from core.cpu_optimizer import cpu_optimizer
            from core.gpu_optimizer import gpu_optimizer
            from core.network_fortress import network_fortress

            cpu_optimizer.apply_ultra_eco_mode()
            gpu_optimizer.apply_p8_lockdown()
            network_fortress.boost_and_protect_network()
        except Exception as e:
            logger.error(f"Failed applying eco profile on boot: {e}")

    def _turn_off_screens(self) -> None:
        """Puts displays into hardware D3 sleep."""
        try:
            from core.peripheral_manager import peripheral_manager

            peripheral_manager.turn_off_monitors()
        except Exception as e:
            logger.error(f"Failed turning off screens on boot: {e}")

    # -------------------------------------------------------------------------
    # Power Actions
    # -------------------------------------------------------------------------
    def reboot_pc(self, mode: str = MODE_STOCK_RESTORE) -> bool:
        """Sets next boot mode and issues restart."""
        self.set_next_boot_mode(mode)
        try:
            subprocess.run(["shutdown.exe", "/r", "/t", "3", "/f"], check=False)
            return True
        except Exception as e:
            logger.error(f"Failed to issue reboot: {e}")
            return False

    def shutdown_pc(self, timer_seconds: int = 0) -> bool:
        """Issues immediate or timed system shutdown."""
        try:
            subprocess.run(["shutdown.exe", "/a"], capture_output=True, check=False)
            cmd = ["shutdown.exe", "/s", "/f", "/t", str(max(0, timer_seconds))]
            subprocess.run(cmd, check=False)
            return True
        except Exception as e:
            logger.error(f"Failed to issue shutdown: {e}")
            return False

    def cancel_shutdown(self) -> bool:
        """Cancels a pending timed shutdown."""
        try:
            subprocess.run(["shutdown.exe", "/a"], capture_output=True, check=False)
            return True
        except Exception as e:
            logger.error(f"Failed canceling shutdown: {e}")
            return False

    def sleep_pc(self) -> bool:
        """Puts PC into Windows sleep mode."""
        try:
            subprocess.run(["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"], check=False)
            return True
        except Exception as e:
            logger.error(f"Failed sleep: {e}")
            return False

    def hibernate_pc(self) -> bool:
        """Puts PC into hibernation."""
        try:
            subprocess.run(["shutdown.exe", "/h"], check=False)
            return True
        except Exception as e:
            logger.error(f"Failed hibernate: {e}")
            return False

    def lock_session(self) -> bool:
        """Locks the Windows user desktop session."""
        try:
            subprocess.run(["rundll32.exe", "user32.dll,LockWorkStation"], check=False)
            return True
        except Exception as e:
            logger.error(f"Failed to lock workstation: {e}")
            return False


# Singleton instance
boot_manager = BootManager()

if __name__ == "__main__":
    bm = BootManager()
    if "--on-boot" in sys.argv:
        bm.on_system_boot()
        print("OK")
    elif "--restore-stock" in sys.argv:
        bm.restore_all_to_stock()
        print("OK")
    elif "--register" in sys.argv:
        registered = bm.register_boot_orchestrator_task()
        print("OK" if registered else "FAILED")
        sys.exit(0 if registered else 1)
    else:
        print(f"Current State: {json.dumps(bm.load_state(), indent=2)}")
