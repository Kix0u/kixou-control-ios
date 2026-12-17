"""
Kixou Control Center - Main Orchestrator
Launches FastAPI/Uvicorn on 0.0.0.0:8080, registers mDNS (kixou.local),
starts hardware telemetry & hotspot watchdogs, and displays the Textual TUI or Headless mode.
"""

import os
import sys
import time
import socket
import signal
import atexit
import logging
from logging.handlers import RotatingFileHandler
import argparse
import threading
from pathlib import Path
import psutil

import uvicorn
from zeroconf import Zeroconf, ServiceInfo

# Core Optimization & Management Engines
from core.boot_manager import boot_manager, MODE_STOCK_RESTORE, MODE_HEADLESS_ECO, MODE_STOCK_HOTSPOT
from core.telemetry_engine import telemetry_engine
from core.network_fortress import network_fortress, universal_mdns
from core.discovery_beacon import discovery_beacon
from core.cpu_optimizer import PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK
from core.power_profiles import apply_profile_now
from core.peripheral_manager import peripheral_manager
from core.system_shedder import system_shedder
from core.self_diagnostics import self_diagnostics
from core.thermal_watchdog import thermal_watchdog
from core.night_scheduler import night_scheduler
from core.qos_limiter import qos_limiter
from core.hardware_limits import hardware_limits
from core.app_energy import app_energy
from core.power_meter import power_meter
from core.power_target import power_target
from core.auth import ensure_token
from core.instance_guard import InstanceGuard
from core.lean_runner import lean_runner
from core.background_service import service_health, launch_background_service
from ui.web_dashboard import app as fastapi_app, configure_server
from ui.tui_dashboard import run_tui

BASE_DIR = Path(__file__).resolve().parent
LOGS_DIR = BASE_DIR / "logs"
LOGS_DIR.mkdir(parents=True, exist_ok=True)
SERVER_LOG_FILE = LOGS_DIR / "kixou_server.log"

# Setup Non-Polluting Rotating File Logging to protect Textual TUI Canvas
LOG_FORMAT = "%(asctime)s [%(levelname)s] [%(name)s]: %(message)s"
file_handler = RotatingFileHandler(SERVER_LOG_FILE, maxBytes=10 * 1024 * 1024, backupCount=3, encoding="utf-8")
file_handler.setFormatter(logging.Formatter(LOG_FORMAT))

root_logger = logging.getLogger()
root_logger.handlers.clear()
root_logger.addHandler(file_handler)
root_logger.setLevel(logging.INFO)

logger = logging.getLogger("Kixou.Main")

DEFAULT_PORT = 8080


DEFAULT_HOTSPOT_IP = "192.168.137.1"
DEFAULT_LAN_IP = "192.168.1.60"

PROFILE_MAP = {
    "ultra-eco": PROFILE_ULTRA_ECO,
    "light-eco": PROFILE_LIGHT_ECO,
    "stock": PROFILE_STOCK,
}


def is_admin() -> bool:
    """Checks if the current process has Windows Administrator privileges."""
    try:
        import ctypes

        return ctypes.windll.shell32.IsUserAnAdmin() != 0
    except Exception:
        return False


def elevate_if_needed() -> None:
    """Prompts for UAC elevation to ensure Ring-0, PBO, and WinRT Hotspot rights."""
    if sys.platform == "win32" and not is_admin():
        import ctypes

        logger.info("[*] Requesting Administrator Elevation (UAC)...")
        script = str(Path(__file__).resolve())
        params = " ".join([f'"{arg}"' for arg in sys.argv[1:]])
        args_str = f'"{script}" {params}'.strip()
        ret = ctypes.windll.shell32.ShellExecuteW(None, "runas", sys.executable, args_str, str(BASE_DIR), 1)
        if ret > 32:
            sys.exit(0)
        else:
            logger.warning("[!] Administrator elevation was not granted by user.")


def detect_network_ips() -> tuple[str, str]:
    """Detects active Windows 11 Mobile Hotspot Gateway IP and True Primary LAN IP (ignoring VMware)."""
    hotspot_ip = network_fortress.get_hotspot_ip() or DEFAULT_HOTSPOT_IP
    lan_ip = network_fortress.get_true_lan_ip() or DEFAULT_LAN_IP
    return hotspot_ip, lan_ip


class ZeroconfAdvertiser:
    """Advertises kixou.local over mDNS for seamless iOS Safari discovery."""

    def __init__(self, ip_address: str, port: int):
        self.ip_address = ip_address
        self.port = port
        self.zeroconf: Zeroconf | None = None
        self.service_info: ServiceInfo | None = None

    def start(self) -> None:
        try:
            self.zeroconf = Zeroconf()
            desc = {"path": "/"}
            self.service_info = ServiceInfo(
                "_http._tcp.local.",
                "Kixou Control Center._http._tcp.local.",
                addresses=[socket.inet_aton(self.ip_address)],
                port=self.port,
                properties=desc,
                server="kixou.local.",
            )
            self.zeroconf.register_service(self.service_info)
            logger.info(f"[+] mDNS responder registered: http://kixou.local:{self.port}")
        except Exception as e:
            logger.warning(f"Could not initialize Zeroconf mDNS: {e}")

    def stop(self) -> None:
        if self.zeroconf and self.service_info:
            try:
                self.zeroconf.unregister_service(self.service_info)
                self.zeroconf.close()
                logger.info("[-] mDNS responder unregistered.")
            except Exception:
                pass


def run_web_server(port: int = DEFAULT_PORT):
    """Runs Uvicorn in background thread with 0 console pollution to protect Textual TUI."""
    for log_name in ("uvicorn", "uvicorn.error", "uvicorn.access", "fastapi"):
        u_log = logging.getLogger(log_name)
        u_log.handlers.clear()
        u_log.addHandler(file_handler)
        u_log.propagate = False

    config = uvicorn.Config(
        app=fastapi_app,
        host="0.0.0.0",
        port=port,
        log_level="critical",
        access_log=False,
        log_config=None,
        # iOS Safari friendly tuning: long keep-alive + WS heartbeats.
        backlog=512,
        timeout_keep_alive=75,
        ws_ping_interval=20.0,
        ws_ping_timeout=20.0,
        limit_concurrency=256,
    )
    server = uvicorn.Server(config)
    server.run()


def run_https_server(port: int = 8443) -> None:
    """Same app over TLS: required by iOS for Service Worker, PWA install and Web Push."""
    from core.https_manager import CERT_FILE, KEY_FILE

    if not (CERT_FILE.exists() and KEY_FILE.exists()):
        logger.warning("[!] HTTPS skipped: certificate missing.")
        return
    for log_name in ("uvicorn", "uvicorn.error", "fastapi"):
        u_log = logging.getLogger(log_name)
        u_log.handlers.clear()
        u_log.addHandler(file_handler)
        u_log.propagate = False

    config = uvicorn.Config(
        app=fastapi_app,
        host="0.0.0.0",
        port=port,
        log_level="critical",
        access_log=False,
        log_config=None,
        ssl_certfile=str(CERT_FILE),
        ssl_keyfile=str(KEY_FILE),
        backlog=256,
        timeout_keep_alive=75,
        ws_ping_interval=20.0,
        ws_ping_timeout=20.0,
    )
    uvicorn.Server(config).run()


def parse_arguments():
    parser = argparse.ArgumentParser(description="Kixou Control Center")
    parser.add_argument("--headless", action="store_true", help="Run without Textual TUI (Headless Server)")
    parser.add_argument(
        "--service",
        action="store_true",
        help="Always-on background server: no window, single instance, survives the visual app.",
    )
    parser.add_argument(
        "--boot-stock",
        action="store_true",
        help="Apply the mandatory STOCK profile once per Windows boot (service mode).",
    )
    parser.add_argument(
        "--boot-policy",
        action="store_true",
        help="Apply the one-shot boot policy (STOCK + Wake-on-LAN) and exit.",
    )
    parser.add_argument("--port", "-p", type=int, default=DEFAULT_PORT, help="Port to bind web server (default 8080)")
    parser.add_argument(
        "--mode", "-m", type=str, choices=["ultra-eco", "light-eco", "stock"], help="Initial optimization mode to apply"
    )
    return parser.parse_args()


def _configure_ports(port: int) -> None:
    """Propagates the CLI port so every generated link honours --port."""
    try:
        from core.https_manager import HTTPS_PORT as _HTTPS_PORT
    except Exception:
        _HTTPS_PORT = 8443
    configure_server(port, _HTTPS_PORT)


def _report_endpoints(port: int) -> tuple[str, str]:
    lan_ip = network_fortress.get_true_lan_ip() or DEFAULT_LAN_IP
    hotspot_ip = network_fortress.get_hotspot_ip() or DEFAULT_HOTSPOT_IP
    access_token = ensure_token()
    logger.info("[+] Web Server running on:")
    logger.info(f"    - Home LAN (Bbox Wi-Fi): http://{lan_ip}:{port}")
    logger.info(f"    - Direct Hotspot (PC):   http://{hotspot_ip}:{port}")
    logger.info(f"    - Universal mDNS:        http://kixou.local:{port}")
    print(f"\n[+] Verified Home LAN Access (Realtek 2.5GbE): http://{lan_ip}:{port}", flush=True)
    print(f"[+] Direct Wi-Fi 6 Hotspot:                   http://{hotspot_ip}:{port}", flush=True)
    print(f"[+] Universal mDNS URL:                       http://kixou.local:{port}", flush=True)
    print(f"[+] Pairing token (auth_token.txt):           {access_token}", flush=True)
    print(
        f"[+] One-tap pairing URL:                      http://{hotspot_ip}:{port}/?token={access_token}\n", flush=True
    )
    return lan_ip, hotspot_ip


def _start_web_stack(port: int) -> threading.Thread:
    """Starts telemetry, autonomous guardians, FastAPI and mDNS discovery."""
    # This process owns the server, so it is the only one allowed to persist
    # the lifetime savings counter (the TUI runs a read-only telemetry copy).
    telemetry_engine.enable_savings_persistence()
    telemetry_engine.start()
    thermal_watchdog.start()
    night_scheduler.start()
    # Optional engines: no thread is started until their JSON config enables them.
    power_meter.start()
    app_energy.start()
    power_target.start()

    server_thread = threading.Thread(target=run_web_server, args=(port,), name="KixouWebServer", daemon=True)
    server_thread.start()

    universal_mdns.port = port
    universal_mdns.start()
    discovery_beacon.port = port
    discovery_beacon.start()
    return server_thread


def _late_boot_init(lan_ip: str, hotspot_ip: str, mode: str | None, register_task: bool = True) -> None:
    """Heavy Windows hardening, run in a worker thread after the UI is up."""
    hotspot_was_running = network_fortress.is_hotspot_running()
    try:
        if register_task:
            boot_manager.register_boot_orchestrator_task()
        network_fortress.boost_and_protect_network()
        network_fortress.ensure_firewall_rules()
        network_fortress.enable_wake_on_lan()
        network_fortress.start_watchdog()
        if mode is not None:
            # Same sequence as the dashboard, TUI and automation paths.
            apply_profile_now(PROFILE_MAP[mode])
        else:
            # Persisted fine-grained GPU/CPU limits survive a restart.
            hardware_limits.apply_saved()

        # Durable boot profile chosen in the dashboard / iOS app. Applied
        # after the mandatory STOCK restore and the saved limits, once per
        # Windows boot. An explicit --mode keeps the last word.
        if mode is None:
            try:
                from core.boot_profile import apply_on_boot as apply_boot_profile

                applied = apply_boot_profile()
                if applied:
                    logger.info("[+] Boot profile applied: %s", applied)
            except Exception as exc:
                logger.warning("Boot profile skipped: %s", exc)

        # Remote-wake profile chosen from the iOS app / dashboard. Applied
        # after the boot profile, once per Windows boot, and wins over it.
        try:
            from core.wake_profile import apply_on_boot

            applied = apply_on_boot()
            if applied:
                logger.info("[+] Remote-wake profile applied: %s", applied)
        except Exception as exc:
            logger.warning("Remote-wake profile skipped: %s", exc)
    except Exception as exc:
        logger.error(f"Late boot initialization error: {exc}")
    finally:
        network_fortress.ensure_hotspot_alive(hotspot_was_running)

    # Local HTTPS (iOS Service Worker / PWA / Web Push). Generated once, reused.
    try:
        from core.https_manager import https_manager, HTTPS_PORT

        status = https_manager.ensure_certificate(lan_ip, hotspot_ip)
        if status.get("enabled"):
            logger.info(f"[+] HTTPS dashboard: https://{lan_ip}:{HTTPS_PORT}")
            threading.Thread(
                target=run_https_server,
                args=(HTTPS_PORT,),
                name="KixouHttpsServer",
                daemon=True,
            ).start()
    except Exception as exc:
        logger.warning(f"HTTPS bootstrap error: {exc}")


def _cleanup_services() -> None:
    logger.info("[*] Shutting down services...")
    discovery_beacon.stop()
    universal_mdns.stop()
    network_fortress.stop_watchdog()
    thermal_watchdog.stop()
    night_scheduler.stop()
    qos_limiter.remove_all_qos_policies()
    lean_runner.stop()
    power_target.stop()
    app_energy.stop()
    power_meter.stop()
    telemetry_engine.stop()


def _run_service(args) -> None:
    """Always-on background server: no window, single instance, no TUI."""
    guard = InstanceGuard()
    if not guard.acquire():
        logger.info("Another Kixou server already owns the instance lock; duplicate service exiting.")
        return
    try:
        # Refuse to run a useless service when another process (legacy build,
        # another app) already owns the port: the supervisor retries later.
        probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            probe.bind(("0.0.0.0", int(args.port)))
        except OSError as exc:
            logger.error("Port %s is already in use (%s); background service not started.", args.port, exc)
            return
        finally:
            probe.close()

        # The marker is tied to the Windows boot time, so this restores stock
        # exactly once per boot and never fights a live tuning on a service restart.
        if args.boot_stock:
            boot_manager.ensure_stock_on_boot()

        logger.info("==================================================================")
        logger.info("   KIXOU CONTROL CENTER — BACKGROUND SERVICE (always on)         ")
        logger.info("==================================================================")
        _configure_ports(args.port)
        _start_web_stack(args.port)
        lan_ip, hotspot_ip = _report_endpoints(args.port)
        threading.Thread(
            target=_late_boot_init,
            args=(lan_ip, hotspot_ip, args.mode, not args.service),
            name="KixouLateBoot",
            daemon=True,
        ).start()
        atexit.register(_cleanup_services)
        logger.info("[+] Background service active. Telemetry and history keep recording.")
        while True:
            time.sleep(1.0)
    except KeyboardInterrupt:
        logger.info("Background service interrupted, shutting down...")
    finally:
        guard.release()
        logger.info("[+] Background service stopped.")


def main():
    args = parse_arguments()

    # One-shot SYSTEM boot task: restore STOCK and arm Wake-on-LAN, then exit.
    # The long-running server is started later, inside the user's interactive
    # session (logon task), so dropzone, clipboard and screen capture work.
    if args.boot_policy:
        boot_manager.apply_boot_policy()
        return

    # ``--service`` (boot task) and legacy ``--headless`` both mean "own the
    # server in this process, never show a TUI". Only the interactive launch
    # attaches to an existing service.
    if args.service or args.headless:
        if not args.service:
            elevate_if_needed()
        args.headless = True
        _run_service(args)
        return

    # Visual launch: the desktop UI is only a front-end. It attaches to the
    # always-on background service (starting it if needed) and never owns it,
    # so closing the TUI/window cannot stop telemetry or the web dashboard.
    elevate_if_needed()
    _configure_ports(args.port)

    if not service_health(args.port):
        logger.info("[*] No Kixou server detected: starting the background service...")
        launch_background_service(args.port)
        deadline = time.monotonic() + 20.0
        while time.monotonic() < deadline and not service_health(args.port):
            time.sleep(0.5)

    if service_health(args.port):
        logger.info("[+] Attached to the always-on background service (port %s).", args.port)
        lan_ip, hotspot_ip = _report_endpoints(args.port)
        # Re-heal the startup task while we have an elevated UI process: the
        # service itself cannot re-register its own task reliably at boot.
        threading.Thread(
            target=boot_manager.register_boot_orchestrator_task,
            name="KixouTaskRegister",
            daemon=False,
        ).start()
        # The TUI samples its own snapshot for a fluid display; history, alerts
        # and the web dashboard belong to the background service process.
        telemetry_engine.start()
        try:
            run_tui()
        except KeyboardInterrupt:
            pass
        except Exception as e:
            logger.error(f"TUI encountered error: {e}")
        finally:
            telemetry_engine.stop()
        logger.info("[+] Visual dashboard closed. Background service keeps running.")
        return

    # Fallback: the detached service refused to start (permissions, port...).
    # Run the full stack in-process so the user still gets a working dashboard.
    logger.warning("[!] Background service unavailable. Falling back to in-process server.")
    logger.info("==================================================================")
    logger.info("   Starting KIXOU CONTROL CENTER — Power-Throttling & Hotspot    ")
    logger.info("==================================================================")
    _start_web_stack(args.port)
    lan_ip, hotspot_ip = _report_endpoints(args.port)
    threading.Thread(
        target=_late_boot_init,
        args=(lan_ip, hotspot_ip, args.mode, True),
        name="KixouLateBoot",
        daemon=True,
    ).start()
    atexit.register(_cleanup_services)

    if args.headless:
        logger.info("[+] Running in Headless Server Mode. Press Ctrl+C to terminate.")
        try:
            while True:
                time.sleep(1.0)
        except KeyboardInterrupt:
            logger.info("Terminating Headless Server...")
    else:
        try:
            run_tui()
        except KeyboardInterrupt:
            pass
        except Exception as e:
            logger.error(f"TUI encountered error: {e}")
            logger.info("Falling back to headless console loop...")
            try:
                while True:
                    time.sleep(1.0)
            except KeyboardInterrupt:
                pass

    logger.info("[+] Kixou Control Center shutdown complete.")


if __name__ == "__main__":
    main()
