"""
Kixou Control Center - Persisted power profile applied at every Windows boot.

The user picks a profile once (dashboard or iPhone); the always-on service
applies it after the mandatory STOCK safety restore, once per Windows boot.
Unlike the remote-wake request, this choice is persistent: every normal boot
starts in the chosen profile until the user changes it.

The marker is tied to ``psutil.boot_time()`` so a service restart during the
same session does not wipe a live tuning made after boot.
"""

from __future__ import annotations

import logging
import time
from pathlib import Path
from typing import Any, Dict, Optional

from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.BootProfile")

BASE_DIR = Path(__file__).resolve().parent.parent
STORE_FILE = BASE_DIR / "boot_profile.json"

STOCK = "STOCK_GAMING"
LIGHT_ECO = "LIGHT_ECO"
ULTRA_ECO = "ULTRA_ECO"
SUPREME_ECO = "SUPREME_ECO"
VALID_PROFILES = (STOCK, LIGHT_ECO, ULTRA_ECO, SUPREME_ECO)
DEFAULT: Dict[str, Any] = {"profile": STOCK, "applied_boot": 0.0}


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
    profile = str(data.get("profile", STOCK)).upper()
    if profile not in VALID_PROFILES:
        profile = STOCK
    try:
        applied_boot = float(data.get("applied_boot", 0.0) or 0.0)
    except (TypeError, ValueError):
        applied_boot = 0.0
    return {"profile": profile, "applied_boot": applied_boot}


def save(profile: str) -> Optional[Dict[str, Any]]:
    """Persists the boot profile choice. Returns the stored document or ``None``."""
    normalized = (profile or "").strip().upper()
    if normalized not in VALID_PROFILES:
        return None
    data = load()
    data["profile"] = normalized
    data["updated_at"] = time.time()
    try:
        atomic_write_json(STORE_FILE, data)
    except Exception as exc:
        logger.error("Could not persist boot profile: %s", exc)
        return None
    logger.info("Boot profile set to %s.", normalized)
    return data


def apply_on_boot() -> Optional[str]:
    """Applies the persisted boot profile once per Windows boot.

    STOCK is a no-op: the mandatory safety restore has already applied it.
    A non-stock profile is applied through the shared ``apply_profile_now``
    so CPU, GPU, network and peripheral side effects match a live switch.
    """
    data = load()
    profile = data["profile"]

    boot_ts = _boot_time()
    if boot_ts > 0 and abs(float(data.get("applied_boot", 0.0) or 0.0) - boot_ts) < 300.0:
        logger.info("Boot profile %s already applied for this boot.", profile)
        return None

    if profile != STOCK:
        logger.info("[*] Applying the boot profile %s...", profile)
        try:
            from core.power_profiles import apply_profile_now

            apply_profile_now(profile)
        except Exception as exc:
            logger.error("Boot profile application failed: %s", exc)
            return None

    data["applied_boot"] = boot_ts or time.time()
    data["last_applied"] = profile
    try:
        atomic_write_json(STORE_FILE, data)
    except Exception as exc:
        logger.warning("Could not record the applied boot profile: %s", exc)
    return profile


__all__ = [
    "STOCK",
    "LIGHT_ECO",
    "ULTRA_ECO",
    "SUPREME_ECO",
    "VALID_PROFILES",
    "load",
    "save",
    "apply_on_boot",
]
