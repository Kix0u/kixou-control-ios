"""
Kixou Control Center - Persisted profile applied after a remote wake-up.

The iPhone sends the Wake-on-LAN magic packet itself: the PC is off, so the
choice cannot be transmitted at wake time. The app therefore posts the profile
while it is still connected, the always-on service reads it on the next boot
and applies it right after the mandatory STOCK restore. The iOS app also
re-applies it as soon as the server answers, which covers a choice made while
the PC was already off.

``KEEP`` means "do nothing": the PC stays on the stock profile restored at
boot. The request is one-shot: once applied, the store goes back to ``KEEP``
so a later normal reboot is not affected by an old wake-up choice.
"""

from __future__ import annotations

import logging
import time
from pathlib import Path
from typing import Any, Dict, Optional

from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.WakeProfile")

BASE_DIR = Path(__file__).resolve().parent.parent
STORE_FILE = BASE_DIR / "wake_profile.json"

KEEP = "KEEP"
STOCK = "STOCK_GAMING"
LIGHT_ECO = "LIGHT_ECO"
ULTRA_ECO = "ULTRA_ECO"
SUPREME_ECO = "SUPREME_ECO"
VALID_PROFILES = (KEEP, STOCK, LIGHT_ECO, ULTRA_ECO, SUPREME_ECO)
DEFAULT: Dict[str, Any] = {"profile": KEEP, "applied_boot": 0.0}


def _boot_time() -> float:
    try:
        import psutil

        return float(psutil.boot_time())
    except Exception:
        return 0.0


def load() -> Dict[str, Any]:
    """Returns ``{"profile": ..., "applied_boot": ...}`` with a valid profile."""
    data = atomic_read_json(STORE_FILE, DEFAULT)
    if not isinstance(data, dict):
        return dict(DEFAULT)
    profile = str(data.get("profile", KEEP)).upper()
    if profile not in VALID_PROFILES:
        profile = KEEP
    try:
        applied_boot = float(data.get("applied_boot", 0.0) or 0.0)
    except (TypeError, ValueError):
        applied_boot = 0.0
    return {"profile": profile, "applied_boot": applied_boot}


def save(profile: str) -> Optional[Dict[str, Any]]:
    """Persists a profile choice. Returns the stored document or ``None``."""
    normalized = (profile or "").strip().upper()
    if normalized not in VALID_PROFILES:
        return None
    data = load()
    data["profile"] = normalized
    data["updated_at"] = time.time()
    try:
        atomic_write_json(STORE_FILE, data)
    except Exception as exc:
        logger.error("Could not persist wake profile: %s", exc)
        return None
    logger.info("Wake profile set to %s.", normalized)
    return data


def clear() -> None:
    """Cancels a pending wake request (e.g. a profile was just applied live)."""
    data = load()
    if data["profile"] == KEEP:
        return
    data["profile"] = KEEP
    data["updated_at"] = time.time()
    try:
        atomic_write_json(STORE_FILE, data)
    except Exception as exc:
        logger.warning("Could not clear the wake profile: %s", exc)


def apply_on_boot() -> Optional[str]:
    """Applies the saved profile once, then clears the request.

    The request is one-shot: after a successful apply the store goes back to
    ``KEEP``, so a later normal reboot keeps the default STOCK profile instead
    of replaying an old remote-wake choice. The marker is tied to
    ``psutil.boot_time()`` so a service restart during the same session does
    not overwrite a live tuning made after boot.
    """
    data = load()
    profile = data["profile"]
    if profile == KEEP:
        return None

    boot_ts = _boot_time()
    if boot_ts > 0 and abs(float(data.get("applied_boot", 0.0) or 0.0) - boot_ts) < 300.0:
        logger.info("Wake profile %s already applied for this boot.", profile)
        return None

    logger.info("[*] Applying the remote-wake profile %s...", profile)
    try:
        from core.power_profiles import apply_profile_now

        apply_profile_now(profile)
    except Exception as exc:
        logger.error("Wake profile application failed: %s", exc)
        return None

    data["applied_boot"] = boot_ts or time.time()
    data["last_applied"] = profile
    data["profile"] = KEEP
    try:
        atomic_write_json(STORE_FILE, data)
    except Exception as exc:
        logger.warning("Could not record the applied wake profile: %s", exc)
    return profile


__all__ = [
    "KEEP",
    "STOCK",
    "LIGHT_ECO",
    "ULTRA_ECO",
    "SUPREME_ECO",
    "VALID_PROFILES",
    "load",
    "save",
    "clear",
    "apply_on_boot",
]
