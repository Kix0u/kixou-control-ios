"""
Kixou Control Center - Alert Hub
Out-of-browser notifications through Telegram, Discord, ntfy and iOS Web Push.

The hub watches the existing engines (thermal watchdog, Wi-Fi security, hotspot)
and only sends edge-triggered alerts, with a cooldown to avoid spam.
Push subscriptions are stored locally and pruned automatically on 404/410.
"""

from __future__ import annotations

import base64
import json
import logging
import ssl
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional

from core.state_store import atomic_read_json, atomic_write_json, get_state_store
from core.push_apns import apns

logger = logging.getLogger("Kixou.AlertHub")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "alerts_config.json"
SUBS_FILE = BASE_DIR / "push_subscriptions.json"
VAPID_KEY_FILE = BASE_DIR / "vapid_private.pem"

COOLDOWN_SECONDS = 45.0
DEFAULT_EVENTS = {
    "thermal": True,
    "intruder": True,
    "hotspot": True,
    "client_join": False,
    "boot": True,
}


class AlertHub:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._running = False
        self._thread: Optional[threading.Thread] = None
        self._last_sent: Dict[str, float] = {}
        self._last_thermal = ""
        self._last_intruder = False
        self._hotspot_present = True
        self._clients_seen: set[str] = set()
        self._boot_sent = False
        self._started_at = time.time()
        self._vapid_public: Optional[str] = None

        self.config: Dict[str, Any] = {
            "enabled": False,
            "telegram_token": "",
            "telegram_chat": "",
            "discord_webhook": "",
            "ntfy_topic": "",
            "ntfy_server": "https://ntfy.sh",
            "events": dict(DEFAULT_EVENTS),
        }
        self._load_config()

    # ------------------------------------------------------------------ config
    def _load_config(self) -> None:
        try:
            data = get_state_store(CONFIG_FILE).load()
            if isinstance(data, dict):
                for key, value in data.items():
                    if key == "events" and isinstance(value, dict):
                        self.config["events"].update(value)
                    else:
                        self.config[key] = value
        except Exception as exc:
            logger.debug(f"alerts config load: {exc}")

    def _save_config(self) -> None:
        try:
            get_state_store(CONFIG_FILE).save(self.config)
        except Exception as exc:
            logger.error(f"alerts config save: {exc}")

    def get_config(self) -> Dict[str, Any]:
        with self._lock:
            return json.loads(json.dumps(self.config))

    def update_config(self, updates: Dict[str, Any]) -> Dict[str, Any]:
        with self._lock:
            for key, value in updates.items():
                if key == "events" and isinstance(value, dict):
                    self.config["events"].update({k: bool(v) for k, v in value.items()})
                elif key in ("enabled",):
                    self.config[key] = bool(value)
                elif key in ("telegram_token", "telegram_chat", "discord_webhook", "ntfy_topic", "ntfy_server"):
                    self.config[key] = str(value or "").strip()
            self._save_config()
            return json.loads(json.dumps(self.config))

    # -------------------------------------------------------------- VAPID keys
    def ensure_vapid(self) -> str:
        """Creates the P-256 key pair and returns the base64url public key."""
        if self._vapid_public:
            return self._vapid_public
        try:
            from cryptography.hazmat.primitives import serialization
            from cryptography.hazmat.primitives.asymmetric import ec

            key = None
            if VAPID_KEY_FILE.exists():
                try:
                    key = serialization.load_pem_private_key(VAPID_KEY_FILE.read_bytes(), password=None)
                except Exception as exc:
                    logger.debug(f"VAPID key load: {exc}")
            if key is None or not isinstance(key, ec.EllipticCurvePrivateKey):
                key = ec.generate_private_key(ec.SECP256R1())
                VAPID_KEY_FILE.write_bytes(
                    key.private_bytes(
                        serialization.Encoding.PEM,
                        serialization.PrivateFormat.PKCS8,
                        serialization.NoEncryption(),
                    )
                )
                logger.info("[+] Generated new VAPID key pair for Web Push.")
            raw = key.public_key().public_bytes(
                serialization.Encoding.X962,
                serialization.PublicFormat.UncompressedPoint,
            )
            self._vapid_public = base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")
        except Exception as exc:
            logger.warning(f"VAPID key generation failed: {exc}")
            self._vapid_public = ""
        return self._vapid_public

    # ----------------------------------------------------------- push storage
    def _load_subs(self) -> List[Dict[str, Any]]:
        try:
            data = atomic_read_json(SUBS_FILE, default=[])
            if isinstance(data, list):
                return [item for item in data if isinstance(item, dict) and item.get("endpoint")]
        except Exception as exc:
            logger.debug(f"push subs load: {exc}")
        return []

    def _save_subs(self, subs: List[Dict[str, Any]]) -> None:
        try:
            atomic_write_json(SUBS_FILE, subs)
        except Exception as exc:
            logger.error(f"push subs save: {exc}")

    def subscribe(self, subscription: Dict[str, Any]) -> Dict[str, Any]:
        if not isinstance(subscription, dict) or not subscription.get("endpoint"):
            return {"status": "error", "error": "Invalid subscription"}
        subs = [s for s in self._load_subs() if s.get("endpoint") != subscription["endpoint"]]
        subs.append(subscription)
        self._save_subs(subs)
        logger.info(f"[+] Web Push subscription registered ({len(subs)} total).")
        return {"status": "ok", "subscriptions": len(subs)}

    def unsubscribe(self, endpoint: str) -> Dict[str, Any]:
        subs = [s for s in self._load_subs() if s.get("endpoint") != endpoint]
        self._save_subs(subs)
        return {"status": "ok", "subscriptions": len(subs)}

    def push_status(self) -> Dict[str, Any]:
        return {
            "subscriptions": len(self._load_subs()),
            "public_key": self.ensure_vapid(),
            "apns": apns.status(),
        }

    def _send_push(self, title: str, message: str, url: str = "/") -> bool:
        subs = self._load_subs()
        if not subs:
            return False
        try:
            from pywebpush import webpush, WebPushException
        except Exception as exc:
            logger.debug(f"pywebpush unavailable: {exc}")
            return False

        payload = json.dumps({"title": title, "body": message, "url": url})
        alive: List[Dict[str, Any]] = []
        sent = False
        for sub in subs:
            try:
                webpush(
                    subscription_info=sub,
                    data=payload,
                    vapid_private_key=str(VAPID_KEY_FILE),
                    vapid_claims={"sub": "mailto:kixou@local"},
                    timeout=10,
                )
                alive.append(sub)
                sent = True
            except WebPushException as exc:
                status = getattr(getattr(exc, "response", None), "status_code", None)
                if status in (404, 410):
                    logger.info("[i] Pruned expired Web Push subscription.")
                else:
                    logger.debug(f"Web Push error: {exc}")
                    alive.append(sub)
            except Exception as exc:
                logger.debug(f"Web Push unexpected: {exc}")
                alive.append(sub)
        if len(alive) != len(subs):
            self._save_subs(alive)
        return sent

    # ------------------------------------------------------------------ channels
    def _post_json(self, url: str, payload: Dict[str, Any], timeout: float = 8.0) -> bool:
        data = json.dumps(payload).encode("utf-8")
        request = urllib.request.Request(
            url,
            data=data,
            headers={"Content-Type": "application/json", "User-Agent": "KixouControlCenter/1.0"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                return 200 <= response.status < 300
        except Exception as exc:
            logger.debug(f"Webhook {url.split('?')[0][:60]} failed: {exc}")
            return False

    def _send_channels(self, title: str, message: str) -> Dict[str, bool]:
        results: Dict[str, bool] = {}
        cfg = self.config
        token = cfg.get("telegram_token")
        chat = cfg.get("telegram_chat")
        if token and chat:
            results["telegram"] = self._post_json(
                f"https://api.telegram.org/bot{token}/sendMessage",
                {
                    "chat_id": chat,
                    "text": f"<b>{title}</b>\n{message}",
                    "parse_mode": "HTML",
                    "disable_web_page_preview": True,
                },
            )
        webhook = cfg.get("discord_webhook")
        if webhook:
            results["discord"] = self._post_json(
                webhook,
                {"username": "Kixou", "content": f"**{title}**\n{message}"},
            )
        topic = cfg.get("ntfy_topic")
        if topic:
            server = (cfg.get("ntfy_server") or "https://ntfy.sh").rstrip("/")
            request = urllib.request.Request(
                f"{server}/{topic}",
                data=message.encode("utf-8"),
                headers={"Title": title, "Priority": "high", "Tags": "kixou"},
                method="POST",
            )
            try:
                with urllib.request.urlopen(request, timeout=8) as response:
                    results["ntfy"] = 200 <= response.status < 300
            except Exception as exc:
                logger.debug(f"ntfy failed: {exc}")
                results["ntfy"] = False
        return results

    def send_event(self, event: str, title: str, message: str, url: str = "/") -> Dict[str, Any]:
        with self._lock:
            if not self.config.get("enabled"):
                return {"status": "disabled"}
            if not self.config.get("events", {}).get(event, False):
                return {"status": "muted"}
            now = time.monotonic()
            if now - self._last_sent.get(event, 0.0) < COOLDOWN_SECONDS:
                return {"status": "cooldown"}
            self._last_sent[event] = now

        channels = self._send_channels(title, message)
        pushed = self._send_push(title, message, url)
        native = apns.send_alert(title, message, url, event=event)
        logger.info(f"[ALERT:{event}] {title} -> {channels or 'no webhook'} push={pushed} apns={native.get('sent', 0)}")
        return {
            "status": "sent" if (any(channels.values()) or pushed or native.get("sent")) else "no_channel",
            "channels": channels,
            "push": pushed,
            "apns": native,
        }

    def test(self) -> Dict[str, Any]:
        title = "Kixou · Test d'alerte"
        message = "Si tu reçois ce message, les notifications sont opérationnelles."
        channels = self._send_channels(title, message)
        pushed = self._send_push(title, message, "/")
        native = apns.send_alert(title, message, "/", event="test")
        ok = any(channels.values()) or pushed or native.get("sent")
        return {
            "status": "ok" if ok else "no_channel",
            "channels": channels,
            "push": pushed,
            "apns": native,
            "configured": {
                "telegram": bool(self.config.get("telegram_token") and self.config.get("telegram_chat")),
                "discord": bool(self.config.get("discord_webhook")),
                "ntfy": bool(self.config.get("ntfy_topic")),
                "push_subscriptions": len(self._load_subs()),
                "apns_devices": apns.status()["device_count"],
            },
        }

    # -------------------------------------------------------------------- watch
    def start(self) -> None:
        if self._running:
            return
        self._running = True
        self.ensure_vapid()
        self._thread = threading.Thread(target=self._loop, name="KixouAlertHub", daemon=True)
        self._thread.start()
        logger.info("[+] Alert hub started.")

    def stop(self) -> None:
        self._running = False

    def _loop(self) -> None:
        tick = 0
        while self._running:
            try:
                if self.config.get("enabled"):
                    self._check_thermal()
                    self._check_hotspot()
                    if tick % 4 == 0:
                        self._check_wifi()
                    if not self._boot_sent and time.time() - self._started_at > 10:
                        self._boot_sent = True
                        self.send_event(
                            "boot",
                            "Kixou en ligne",
                            "Le Control Center est démarré et joignable sur le réseau.",
                        )
            except Exception as exc:
                logger.debug(f"Alert hub tick: {exc}")
            tick += 1
            time.sleep(5.0)

    def _check_thermal(self) -> None:
        try:
            from core.thermal_watchdog import thermal_watchdog

            alert = thermal_watchdog._active_alert or {}
            level = str(alert.get("level", "")).lower()
            message = str(alert.get("message", ""))
            if not level or not message:
                self._last_thermal = ""
                return
            signature = f"{level}|{message}"
            if signature == self._last_thermal:
                return
            self._last_thermal = signature
            title = "Kixou · Alerte thermique" if level != "critical" else "Kixou · Température critique"
            self.send_event("thermal", title, message)
        except Exception:
            pass

    def _check_hotspot(self) -> None:
        try:
            import psutil

            present = False
            for addrs in psutil.net_if_addrs().values():
                for addr in addrs:
                    if getattr(addr, "family", None) and str(addr.address) == "192.168.137.1":
                        present = True
                        break
                if present:
                    break
            if self._hotspot_present and not present:
                self.send_event(
                    "hotspot",
                    "Kixou · Hotspot arrêté",
                    "Le partage de connexion 192.168.137.1 n'est plus actif.",
                )
            elif not self._hotspot_present and present:
                self.send_event(
                    "hotspot",
                    "Kixou · Hotspot rétabli",
                    "Le partage de connexion est de nouveau actif.",
                )
            self._hotspot_present = present
        except Exception:
            pass

    def _check_wifi(self) -> None:
        try:
            from core.wifi_security import wifi_security

            overview = wifi_security.get_security_overview()
            clients = overview.get("active_clients", []) or []
            macs = {str(client.get("mac", "")).upper() for client in clients if client.get("mac")}
            has_intruder = bool(overview.get("has_intruder_alert"))
            if has_intruder and not self._last_intruder:
                self.send_event(
                    "intruder",
                    "Kixou · Intrus Wi-Fi",
                    overview.get("alert_message") or "Un appareil inconnu est connecté au hotspot.",
                )
            self._last_intruder = has_intruder

            new_clients = macs - self._clients_seen
            if self._clients_seen and new_clients:
                names = [
                    client.get("name") or client.get("mac")
                    for client in clients
                    if str(client.get("mac", "")).upper() in new_clients
                ]
                self.send_event(
                    "client_join",
                    "Kixou · Nouvel appareil",
                    "Connexion de : " + ", ".join(str(name) for name in names[:5]),
                )
            self._clients_seen = macs
        except Exception:
            pass


alert_hub = AlertHub()
