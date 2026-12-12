"""
Kixou Control Center - Local smart-plug power meter.

The telemetry engine estimates the wall power from the CPU and GPU dies plus a
fixed platform allowance. That estimate is good enough to compare two profiles,
but it is not a measurement. When a local smart plug answers on the LAN
(Tasmota or Shelly, never through a vendor cloud), its reading replaces the
estimate everywhere: live dashboard, energy history, savings and the target
power regulator.

Every network call happens on this module's daemon thread, so a slow or absent
plug can never block a telemetry tick or an HTTP route.
"""

from __future__ import annotations

import logging
import re
import threading
import time
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.PowerMeter")

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = BASE_DIR / "power_meter_config.json"

POLL_SECONDS = 5.0
REQUEST_TIMEOUT = 2.5
# A reading older than this is no longer used by the telemetry engine.
STALE_SECONDS = 20.0
MAX_WATTS = 3000.0
DRIVERS = ("tasmota", "shelly")

# ``host`` or ``host:port``. No scheme, no path, no space: the URL is built here
# so a mistyped value cannot turn into a request to an arbitrary endpoint.
_HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.\-]{0,62}(?::\d{1,5})?$")

DEFAULT_CONFIG: Dict[str, Any] = {
    "enabled": False,
    "driver": "tasmota",
    "host": "",
    "username": "",
    "password": "",
}


def clean_host(value: Any) -> str:
    """Returns a validated host (``host`` or ``host:port``) or an empty string."""
    text = str(value or "").strip().lower()
    if not text or not _HOST_RE.match(text):
        return ""
    if ":" in text:
        _, _, port = text.partition(":")
        try:
            if not 1 <= int(port) <= 65535:
                return ""
        except ValueError:
            return ""
    return text


def _request_url(driver: str, host: str) -> str:
    if driver == "shelly":
        return f"http://{host}/rpc/Shelly.GetStatus"
    return f"http://{host}/cm?cmnd=Status%208"


def _fallback_url(driver: str, host: str) -> Optional[str]:
    """Shelly gen1 speaks ``/status``; newer firmware exposes the RPC path only."""
    if driver == "shelly":
        return f"http://{host}/status"
    return None


def _positive_watts(value: Any) -> Optional[float]:
    """Returns a usable power reading, or ``None``.

    Zero is rejected on purpose: a plug that answers ``0 W`` usually means a
    switched-off socket, a firmware reboot or a failed update. Treating it as a
    measurement would make the dashboard report 0 W and credit fake savings.
    A real 0 W load stays covered by the CPU + GPU estimate.
    """
    try:
        watts = float(value)
    except (TypeError, ValueError):
        return None
    if watts != watts or watts <= 0.0 or watts > MAX_WATTS:  # NaN guard
        return None
    return round(watts, 1)


def _positive_float(value: Any) -> Optional[float]:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    if number != number or number < 0.0:
        return None
    return round(number, 2)


def parse_tasmota(payload: Any) -> Dict[str, Any]:
    """Extracts the reading from a Tasmota ``Status 8`` answer."""
    if not isinstance(payload, dict):
        return {}
    energy = ((payload.get("StatusSNS") or {}).get("ENERGY")) or {}
    if not isinstance(energy, dict):
        return {}
    watts = _positive_watts(energy.get("Power"))
    if watts is None:
        return {}
    return {
        "watts": watts,
        "voltage": _positive_float(energy.get("Voltage")),
        "total_kwh": _positive_float(energy.get("Total")),
    }


def parse_shelly(payload: Any) -> Dict[str, Any]:
    """Extracts the reading from a Shelly gen2 RPC or gen1 ``/status`` answer."""
    if not isinstance(payload, dict):
        return {}

    # Generation 2: {"switch:0": {"apower": 42.1, "voltage": 231.2,
    #                             "aenergy": {"total": 12.3}}}
    for key, value in payload.items():
        if not isinstance(value, dict):
            continue
        if not str(key).startswith(("switch:", "emeter:", "em:", "em1:")):
            continue
        watts = _positive_watts(value.get("apower", value.get("power")))
        if watts is None:
            continue
        energy = value.get("aenergy") if isinstance(value.get("aenergy"), dict) else {}
        total = energy.get("total") if energy else value.get("total")
        return {
            "watts": watts,
            "voltage": _positive_float(value.get("voltage")),
            "total_kwh": _positive_float(total),
        }

    # Generation 1: {"emeters": [{"power": 42.1, "total": 12.3}], "meters": [...]}
    for key in ("emeters", "meters"):
        entries = payload.get(key)
        if not isinstance(entries, list) or not entries:
            continue
        first = entries[0]
        if not isinstance(first, dict):
            continue
        watts = _positive_watts(first.get("power"))
        if watts is None:
            continue
        return {
            "watts": watts,
            "voltage": _positive_float(first.get("voltage")),
            "total_kwh": _positive_float(first.get("total")),
        }
    return {}


def parse_reading(driver: str, payload: Any) -> Dict[str, Any]:
    """Dispatches to the parser of the configured plug family."""
    if driver == "shelly":
        return parse_shelly(payload)
    return parse_tasmota(payload)


class PowerMeter:
    """Polls one local plug and keeps the last reading in memory."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._config: Dict[str, Any] = dict(DEFAULT_CONFIG)
        self._last: Dict[str, Any] = {}
        self._last_at = 0.0
        self._thread: Optional[threading.Thread] = None
        self._running = False
        self._last_ok = False
        self._load()

    # ------------------------------------------------------------------ config
    def _load(self) -> None:
        data = atomic_read_json(CONFIG_FILE, {})
        if not isinstance(data, dict):
            return
        config = dict(DEFAULT_CONFIG)
        config["driver"] = str(data.get("driver") or "tasmota").lower()
        if config["driver"] not in DRIVERS:
            config["driver"] = "tasmota"
        config["host"] = clean_host(data.get("host"))
        config["username"] = str(data.get("username") or "")[:64]
        config["password"] = str(data.get("password") or "")[:128]
        config["enabled"] = bool(data.get("enabled")) and bool(config["host"])
        with self._lock:
            self._config = config

    def config(self, *, mask: bool = True) -> Dict[str, Any]:
        with self._lock:
            config = dict(self._config)
        if mask and config.get("password"):
            config["password"] = "••••"
        return config

    def update(self, values: Dict[str, Any]) -> Dict[str, Any]:
        """Validates and persists a new configuration, then starts or stops polling."""
        with self._lock:
            config = dict(self._config)
            if "driver" in values:
                driver = str(values.get("driver") or "").lower()
                if driver in DRIVERS:
                    config["driver"] = driver
            if "host" in values:
                config["host"] = clean_host(values.get("host"))
            if "username" in values:
                config["username"] = str(values.get("username") or "")[:64]
            password = values.get("password")
            if isinstance(password, str) and password and not password.startswith("••••"):
                config["password"] = password[:128]
            if values.get("enabled") is not None:
                config["enabled"] = bool(values.get("enabled"))
            # A plug without a host cannot be enabled: that would only spam the log.
            if not config.get("host"):
                config["enabled"] = False
            self._config = config
        atomic_write_json(
            CONFIG_FILE,
            {key: config[key] for key in ("enabled", "driver", "host", "username", "password")},
        )
        if config["enabled"]:
            self.start()
        else:
            # Disabling must stop the poller too, otherwise it keeps hitting the
            # LAN every 5 s for a plug nobody asked about any more.
            self.stop()
            with self._lock:
                self._last = {}
                self._last_at = 0.0
        return self.config()

    # ------------------------------------------------------------------- poll
    def _http_get(self, url: str) -> Any:
        # Imported lazily: ``requests`` is a runtime dependency of the server but
        # not of the pure telemetry modules, which the Linux CI job imports with
        # only pytest and httpx installed.
        import requests

        with self._lock:
            username = self._config.get("username") or ""
            password = self._config.get("password") or ""
        auth = (username, password) if username else None
        response = requests.get(url, timeout=REQUEST_TIMEOUT, auth=auth)
        response.raise_for_status()
        return response.json()

    def poll_once(self) -> Dict[str, Any]:
        """Reads the plug synchronously; used by the poller thread and the test route."""
        with self._lock:
            config = dict(self._config)
        if not config.get("enabled") or not config.get("host"):
            return {"ok": False, "error": "disabled"}

        driver = config["driver"]
        host = config["host"]
        reading: Dict[str, Any] = {}
        error = ""
        for url in filter(None, (_request_url(driver, host), _fallback_url(driver, host))):
            try:
                reading = parse_reading(driver, self._http_get(url))
            except Exception as exc:
                error = f"{type(exc).__name__}: {exc}"
                continue
            if reading:
                break

        now = time.time()
        with self._lock:
            if reading:
                self._last = {**reading, "at": now, "error": ""}
                self._last_at = now
            else:
                # Keep the previous value but report why the refresh failed.
                self._last = {**self._last, "error": error or "réponse inattendue"}
            result = dict(self._last)
        if reading:
            # INFO only on the first success or when the plug comes back: a
            # logger.info per poll filled 17 000 lines a day at 5 s.
            if not self._last_ok:
                logger.info("[+] Power meter: %.1f W from %s (%s)", result["watts"], host, driver)
            self._last_ok = True
        else:
            if self._last_ok:
                logger.warning("[!] Power meter unreachable at %s: %s", host, error or "no answer")
            self._last_ok = False
        return result

    def _loop(self) -> None:
        logger.info("[+] Power meter poller started.")
        while self._running:
            try:
                self.poll_once()
            except Exception as exc:  # pragma: no cover - defensive
                logger.debug("Power meter poll failed: %s", exc)
            time.sleep(POLL_SECONDS)
        logger.info("[-] Power meter poller stopped.")

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        if not self.config(mask=False).get("enabled"):
            return
        self._running = True
        self._thread = threading.Thread(target=self._loop, name="KixouPowerMeter", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)
        self._thread = None

    # ------------------------------------------------------------------ reads
    def reading(self) -> Optional[Dict[str, Any]]:
        """Returns the last reading when it is fresh enough, else ``None``."""
        with self._lock:
            reading = dict(self._last)
            last_at = self._last_at
        if not reading or not last_at:
            return None
        if time.time() - last_at > STALE_SECONDS:
            return None
        if reading.get("watts") is None:
            return None
        return reading

    def instant_watts(self) -> Optional[float]:
        """Measured wall power, or ``None`` when the estimate must be used."""
        reading = self.reading()
        return float(reading["watts"]) if reading else None

    def status(self) -> Dict[str, Any]:
        # Unmasked copy: ``has_password`` must tell the UI a secret is stored.
        # The secret itself is never put in the returned dictionary.
        config = self.config(mask=False)
        reading = self.reading() or {}
        with self._lock:
            last = dict(self._last)
            last_at = self._last_at
        configured = bool(config.get("enabled") and config.get("host"))
        if not configured:
            state = "disabled"
        elif reading:
            state = "ok"
        elif last.get("error"):
            state = "offline"
        else:
            state = "waiting"
        return {
            "enabled": bool(config.get("enabled")),
            "configured": configured,
            "driver": config.get("driver"),
            "host": config.get("host"),
            "username": config.get("username"),
            "has_password": bool(config.get("password")),
            "state": state,
            "watts": reading.get("watts"),
            "voltage": reading.get("voltage"),
            "total_kwh": reading.get("total_kwh"),
            "measured_at": last_at or None,
            "age_seconds": round(time.time() - last_at, 1) if last_at else None,
            "error": last.get("error") or None,
        }

    def test(self) -> Dict[str, Any]:
        """Forces one synchronous read so the UI can validate host and password."""
        if not self.config(mask=False).get("enabled"):
            return {"ok": False, "error": "Activer la prise et saisir son adresse d'abord."}
        reading = self.poll_once()
        if reading.get("watts") is None:
            return {"ok": False, "error": reading.get("error") or "Aucune mesure reçue"}
        return {"ok": True, "watts": reading["watts"], "voltage": reading.get("voltage")}


power_meter = PowerMeter()

__all__ = ["PowerMeter", "power_meter", "parse_tasmota", "parse_shelly", "clean_host"]
