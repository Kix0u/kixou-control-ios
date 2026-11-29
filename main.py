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
from core.cpu_optimizer import cpu_optimizer, PROFILE_ULTRA_ECO, PROFILE_LIGHT_ECO, PROFILE_STOCK
from core.gpu_optimizer import gpu_optimizer
from core.peripheral_manager import peripheral_manager
from core.system_shedder import system_shedder
from core.self_diagnostics import self_diagnostics
from core.thermal_watchdog import thermal_watchdog
from core.night_scheduler import night_scheduler
from core.qos_limiter import qos_limiter
from core.hardware_limits import hardware_limits
from core.auth import ensure_token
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
        ret = ctypes.windll.shell32.ShellExecuteW(
            None,
            "runas",
            sys.executable,
            args_str,
            str(BASE_DIR),
            1
        )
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
                server="kixou.local."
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
    parser.add_argument("--port", "-p", type=int, default=DEFAULT_PORT, help="Port to bind web server (default 8080)")
    parser.add_argument("--mode", "-m", type=str, choices=["ultra-eco", "light-eco", "stock"],
                        help="Initial optimization mode to apply")
    return parser.parse_args()


def main():
    args = parse_arguments()
    elevate_if_needed()

    # Propagate the CLI port to the dashboard so every generated link (LAN,
    # hotspot, mDNS, roaming probe) honours --port instead of hardcoding 8080.
    try:
        from core.https_manager import HTTPS_PORT as _HTTPS_PORT
    except Exception:
        _HTTPS_PORT = 8443
    configure_server(args.port, _HTTPS_PORT)

    logger.info("==================================================================")
    logger.info("   Starting KIXOU CONTROL CENTER — Power-Throttling & Hotspot    ")
    logger.info("==================================================================")

    # 1. Telemetry & autonomous guardians first: the UI has live data on first paint.
    telemetry_engine.start()
    thermal_watchdog.start()
    night_scheduler.start()

    # 2. Launch FastAPI/Uvicorn immediately (slow PowerShell/netsh work is deferred).
    server_thread = threading.Thread(target=run_web_server, args=(args.port,), name="KixouWebServer", daemon=True)
    server_thread.start()

    # 3. Multi-interface mDNS Zeroconf advertiser (kixou.local on LAN + Hotspot)
    universal_mdns.port = args.port
    universal_mdns.start()
    discovery_beacon.port = args.port
    discovery_beacon.start()

    lan_ip = network_fortress.get_true_lan_ip() or DEFAULT_LAN_IP
    hotspot_ip = network_fortress.get_hotspot_ip() or DEFAULT_HOTSPOT_IP
    access_token = ensure_token()
    logger.info(f"[+] Web Server running on:")
    logger.info(f"    - Home LAN (Bbox Wi-Fi): http://{lan_ip}:{args.port}")
    logger.info(f"    - Direct Hotspot (PC):   http://{hotspot_ip}:{args.port}")
    logger.info(f"    - Universal mDNS:        http://kixou.local:{args.port}")
    print(f"\n[+] Verified Home LAN Access (Realtek 2.5GbE): http://{lan_ip}:{args.port}", flush=True)
    print(f"[+] Direct Wi-Fi 6 Hotspot:                   http://{hotspot_ip}:{args.port}", flush=True)
    print(f"[+] Universal mDNS URL:                       http://kixou.local:{args.port}", flush=True)
    print(f"[+] Pairing token (auth_token.txt):           {access_token}", flush=True)
    print(f"[+] One-tap pairing URL:                      http://{hotspot_ip}:{args.port}/?token={access_token}\n", flush=True)

    # 4. Heavy Windows hardening runs in the background so the dashboard is usable instantly.
    def late_boot_init() -> None:
        # The Mobile Hotspot / ICS must stay up no matter which profile boots.
        hotspot_was_running = network_fortress.is_hotspot_running()
        try:
            boot_manager.register_boot_orchestrator_task()
            network_fortress.boost_and_protect_network()
            network_fortress.ensure_firewall_rules()
            network_fortress.enable_wake_on_lan()
            network_fortress.start_watchdog()
            if args.mode == "ultra-eco":
                cpu_optimizer.apply_ultra_eco_mode()
                gpu_optimizer.apply_p8_lockdown()
                network_fortress.set_secondary_nics_disabled(True)
            elif args.mode == "light-eco":
                cpu_optimizer.apply_light_eco_mode()
                gpu_optimizer.reset_to_stock()
            elif args.mode == "stock":
                cpu_optimizer.apply_stock_mode()
                gpu_optimizer.reset_to_stock()
            # Persisted fine-grained GPU/CPU limits survive a restart.
            hardware_limits.apply_saved()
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
                    target=run_https_server, args=(HTTPS_PORT,),
                    name="KixouHttpsServer", daemon=True,
                ).start()
        except Exception as exc:
            logger.warning(f"HTTPS bootstrap error: {exc}")

    threading.Thread(target=late_boot_init, name="KixouLateBoot", daemon=True).start()

    # Register cleanup
    def cleanup():
        logger.info("[*] Shutting down services...")
        discovery_beacon.stop()
        universal_mdns.stop()
        network_fortress.stop_watchdog()
        thermal_watchdog.stop()
        night_scheduler.stop()
        qos_limiter.remove_all_qos_policies()
        telemetry_engine.stop()

    atexit.register(cleanup)

    # 7. Execution Mode (Headless vs Textual TUI)
    if args.headless:
        print(f"\n==================================================================", flush=True)
        print(f"   KIXOU CONTROL CENTER // ACTIVE NETWORK ACCESS ENDPOINTS       ", flush=True)
        print(f"   • Home LAN (Realtek 2.5GbE) : http://{lan_ip}:{args.port}     ", flush=True)
        print(f"   • Direct Hotspot (PC Wi-Fi) : http://{hotspot_ip}:{args.port} ", flush=True)
        print(f"   • Universal mDNS Endpoint   : http://kixou.local:{args.port}  ", flush=True)
        print(f"==================================================================\n", flush=True)
        logger.info("[+] Running in Headless Server Mode. Press Ctrl+C to terminate.")
        try:
            while True:
                time.sleep(1.0)
        except KeyboardInterrupt:
            logger.info("Terminating Headless Server...")
    else:
        # Standard Desktop launch -> Run Textual TUI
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
