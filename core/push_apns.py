"""
Kixou Control Center - Native iOS push notifications (APNs).

The browser dashboard already has Web Push (VAPID) through ``alert_hub``.  This
module adds the missing native channel: the iPhone app registers its APNs device
token, and every alert the hub emits (thermal, intruder, hotspot, boot, ...) is
mirrored to the lock screen.

Configuration is environment-based so no secret ever lands in the repo:

    KIXOU_APNS_KEY_PATH   path to the AuthKey_XXXXXXXXXX.p8 file
    KIXOU_APNS_KEY_ID     Key ID shown in the Apple Developer portal
    KIXOU_APNS_TEAM_ID    Team ID
    KIXOU_APNS_TOPIC      bundle id (default: com.kixou.control)
    KIXOU_APNS_ENV        sandbox | production (default: sandbox)

When the key is absent every call degrades to ``not_configured`` and the rest of
the Control Center keeps working unchanged.
"""

from __future__ import annotations

import base64
import json
import logging
import os
import threading
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

from core.state_store import JsonStateStore, get_state_store

logger = logging.getLogger("Kixou.APNs")

BASE_DIR = Path(__file__).resolve().parent.parent
DEVICES_FILE = BASE_DIR / "push_devices.json"

APNS_HOSTS = {
    "sandbox": "https://api.sandbox.push.apple.com",
    "production": "https://api.push.apple.com",
}
PRUNE_REASONS = {"BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"}
JWT_LIFETIME = 50 * 60  # Apple rejects tokens older than one hour.
MAX_DEVICES = 20


def _b64url(raw: bytes) -> bytes:
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


class ApnsClient:
    """Minimal token-based APNs client (HTTP/2, ES256 JWT)."""

    def __init__(self, path: Optional[Path] = None):
        self.path = Path(path or DEVICES_FILE)
        self._store: JsonStateStore = get_state_store(self.path)
        self._lock = threading.RLock()
        self._jwt: Optional[str] = None
        self._jwt_expiry = 0.0

    # ------------------------------------------------------------- configuration
    @property
    def key_path(self) -> Optional[Path]:
        raw = os.environ.get("KIXOU_APNS_KEY_PATH", "").strip()
        return Path(raw).expanduser() if raw else None

    @property
    def key_id(self) -> str:
        return os.environ.get("KIXOU_APNS_KEY_ID", "").strip()

    @property
    def team_id(self) -> str:
        return os.environ.get("KIXOU_APNS_TEAM_ID", "").strip()

    @property
    def topic(self) -> str:
        return os.environ.get("KIXOU_APNS_TOPIC", "com.kixou.control").strip() or "com.kixou.control"

    @property
    def environment(self) -> str:
        value = os.environ.get("KIXOU_APNS_ENV", "sandbox").strip().lower()
        return value if value in APNS_HOSTS else "sandbox"

    @property
    def configured(self) -> bool:
        path = self.key_path
        return bool(path and path.exists() and self.key_id and self.team_id)

    # ------------------------------------------------------------------ devices
    def _load_devices(self) -> List[Dict[str, Any]]:
        data = self._store.load()
        devices = data.get("devices")
        if not isinstance(devices, list):
            return []
        return [device for device in devices if isinstance(device, dict) and device.get("token")]

    def _save_devices(self, devices: List[Dict[str, Any]]) -> None:
        self._store.save({"devices": devices, "updated_at": time.time()})

    def register(self, token: str, environment: Optional[str] = None, platform: str = "ios") -> Dict[str, Any]:
        token = (token or "").strip().lower()
        if not token or not all(char in "0123456789abcdef" for char in token):
            raise ValueError("Jeton APNs invalide.")
        if not 32 <= len(token) <= 200:
            raise ValueError("Jeton APNs invalide.")
        env = (environment or self.environment).strip().lower()
        if env not in APNS_HOSTS:
            env = self.environment
        with self._lock:
            devices = [device for device in self._load_devices() if device.get("token") != token]
            devices.append(
                {
                    "token": token,
                    "environment": env,
                    "platform": platform or "ios",
                    "updated_at": time.time(),
                }
            )
            self._save_devices(devices[-MAX_DEVICES:])
        logger.info(f"[+] APNs device registered ({len(devices)} total, {env}).")
        return {"status": "ok", "device_count": min(len(devices), MAX_DEVICES)}

    def unregister(self, token: str) -> Dict[str, Any]:
        token = (token or "").strip().lower()
        with self._lock:
            devices = self._load_devices()
            kept = [device for device in devices if device.get("token") != token]
            if len(kept) != len(devices):
                self._save_devices(kept)
        return {"status": "ok", "device_count": len(kept)}

    def status(self) -> Dict[str, Any]:
        devices = self._load_devices()
        return {
            "configured": self.configured,
            "environment": self.environment,
            "topic": self.topic,
            "device_count": len(devices),
            "devices": [
                {
                    "platform": device.get("platform", "ios"),
                    "environment": device.get("environment", self.environment),
                    "token_suffix": str(device.get("token", ""))[-8:],
                }
                for device in devices
            ],
        }

    # ---------------------------------------------------------------------- jwt
    def _authorization(self) -> str:
        now = time.time()
        with self._lock:
            if self._jwt and now < self._jwt_expiry:
                return f"bearer {self._jwt}"
            path = self.key_path
            if not path or not path.exists():
                raise RuntimeError("Clé APNs absente.")
            private_key = serialization.load_pem_private_key(path.read_bytes(), password=None)
            header = {"alg": "ES256", "kid": self.key_id}
            claims = {"iss": self.team_id, "iat": int(now)}
            signing_input = (
                _b64url(json.dumps(header, separators=(",", ":")).encode())
                + b"."
                + _b64url(json.dumps(claims, separators=(",", ":")).encode())
            )
            der_signature = private_key.sign(signing_input, ec.ECDSA(hashes.SHA256()))
            r, s = decode_dss_signature(der_signature)
            raw_signature = r.to_bytes(32, "big") + s.to_bytes(32, "big")
            self._jwt = (signing_input + b"." + _b64url(raw_signature)).decode("ascii")
            self._jwt_expiry = now + JWT_LIFETIME
            return f"bearer {self._jwt}"

    # --------------------------------------------------------------------- send
    def send_alert(self, title: str, body: str, url: str = "/", event: Optional[str] = None) -> Dict[str, Any]:
        if not self.configured:
            return {"status": "not_configured", "sent": 0, "failed": 0}
        devices = self._load_devices()
        if not devices:
            return {"status": "no_devices", "sent": 0, "failed": 0}
        try:
            import httpx  # noqa: F401  (lazy: only needed when pushing)
        except ImportError:
            logger.warning("httpx is missing; APNs disabled.")
            return {"status": "transport_unavailable", "sent": 0, "failed": 0}

        try:
            authorization = self._authorization()
        except Exception as exc:
            logger.warning(f"APNs auth failed: {exc}")
            return {"status": "auth_failed", "sent": 0, "failed": 0}

        payload = {
            "aps": {
                "alert": {"title": title, "body": body},
                "sound": "default",
                "interruption-level": "time-sensitive",
            },
            "kixou": {"url": url, "event": event or "alert"},
        }
        body_bytes = json.dumps(payload, ensure_ascii=False).encode("utf-8")

        sent = 0
        failed = 0
        pruned: List[str] = []
        for device in devices:
            token = str(device.get("token", ""))
            environment = str(device.get("environment") or self.environment).lower()
            host = APNS_HOSTS.get(environment, APNS_HOSTS["sandbox"])
            outcome = self._send_one(host, token, authorization, body_bytes)
            if outcome == "ok":
                sent += 1
            elif outcome in ("prune", "expired"):
                pruned.append(token)
                failed += 1
            else:
                failed += 1

        if pruned:
            with self._lock:
                current = self._load_devices()
                self._save_devices([d for d in current if d.get("token") not in pruned])
            logger.info(f"[i] Pruned {len(pruned)} stale APNs device token(s).")

        logger.info(f"[APNs:{event or 'alert'}] sent={sent} failed={failed}")
        return {"status": "ok" if sent else "failed", "sent": sent, "failed": failed}

    def _send_one(self, host: str, token: str, authorization: str, body: bytes) -> str:
        import httpx

        headers = {
            "authorization": authorization,
            "apns-topic": self.topic,
            "apns-push-type": "alert",
            "apns-priority": "10",
            "apns-expiration": str(int(time.time()) + 3600),
        }
        try:
            with httpx.Client(http2=True, timeout=8.0) as client:
                response = client.post(f"{host}/3/device/{token}", headers=headers, content=body)
        except Exception as exc:
            logger.debug(f"APNs transport error: {exc}")
            return "error"

        if response.status_code == 200:
            return "ok"

        reason = ""
        try:
            reason = str(response.json().get("reason", ""))
        except Exception:
            reason = response.text[:120]
        logger.debug(f"APNs {response.status_code}: {reason}")
        if response.status_code == 410 or reason in PRUNE_REASONS:
            return "prune"
        if response.status_code == 400 and reason == "ExpiredProviderToken":
            with self._lock:
                self._jwt = None
                self._jwt_expiry = 0.0
            return "expired"
        return "error"


apns = ApnsClient()
