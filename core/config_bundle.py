"""
Kixou Control Center - Full configuration backup and restore.

``state_backup.json`` only covers the boot/runtime bookkeeping. A real backup
must also carry the scenes, the boot and wake profiles, the hardware limits,
the automation rules, the alert channels, the energy tariff, the watchdog
thresholds, the Wi-Fi whitelist mode and the known devices.

This module owns the bundle format (``kind``/``version``/``files``), validates
an untrusted import *entirely before writing anything* and persists each file
through the atomic JSON store. Secrets are included because a backup that
cannot restore the alert channels is useless, but the bundle is clearly marked
and the exporter can redact them on demand.
"""

from __future__ import annotations

import json
import logging
import time
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

from core import __version__
from core.state_store import atomic_read_json, atomic_write_json

logger = logging.getLogger("Kixou.ConfigBundle")

BASE_DIR = Path(__file__).resolve().parent.parent

BUNDLE_KIND = "kixou-config"
BUNDLE_VERSION = 2
LEGACY_VERSION = 1

MAX_FILE_BYTES = 2 * 1024 * 1024
MAX_TOTAL_BYTES = 8 * 1024 * 1024

# ``key`` -> (filename, root type). Every store is a JSON object today.
FILES: Dict[str, Tuple[str, type]] = {
    "state_backup": ("state_backup.json", dict),
    "kixou_state": ("kixou_state.json", dict),
    "scenes": ("scenes.json", dict),
    "boot_profile": ("boot_profile.json", dict),
    "wake_profile": ("wake_profile.json", dict),
    "hardware_limits": ("limits_config.json", dict),
    "automation": ("automation_config.json", dict),
    "alerts": ("alerts_config.json", dict),
    "energy": ("energy_config.json", dict),
    "watchdog": ("watchdog_config.json", dict),
    "wifi_security": ("wifi_security_config.json", dict),
    "known_devices": ("known_devices.json", dict),
}

# Files whose values are credentials, not just preferences.
SECRET_FIELDS = ("telegram_token", "telegram_chat", "discord_webhook", "ntfy_topic")
SECRET_STORES = ("alerts",)

StateSanitizer = Callable[[Dict[str, Any]], Tuple[Optional[Dict[str, Any]], Optional[str]]]


class BundleError(ValueError):
    """Raised when an imported bundle cannot be applied safely."""


# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
def _file_path(key: str) -> Path:
    return BASE_DIR / FILES[key][0]


def _json_size(value: Any) -> int:
    try:
        return len(json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    except (TypeError, ValueError):
        return -1


def _now_iso() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def clean_string_list(value: Any, *, max_items: int = 256, max_length: int = 128) -> Optional[List[str]]:
    """Validate a list of short plain strings from an imported bundle.

    Hardware lists (adapters, PnP IDs, trusted MACs) are later interpolated in
    PowerShell commands. Rejecting embedded control characters and absurd
    lengths here keeps a downloaded backup from smuggling a second statement.
    """
    if not isinstance(value, list) or len(value) > max_items:
        return None
    cleaned: List[str] = []
    for item in value:
        if not isinstance(item, str):
            return None
        text = item.strip()
        if not text or len(text) > max_length or any(ord(char) < 32 for char in text):
            return None
        cleaned.append(text)
    return cleaned


def _redact(value: Any) -> Any:
    """Returns a deep copy with credential fields emptied."""
    if isinstance(value, dict):
        clean: Dict[str, Any] = {}
        for key, item in value.items():
            if key in SECRET_FIELDS and item:
                clean[key] = ""
            else:
                clean[key] = _redact(item)
        return clean
    if isinstance(value, list):
        return [_redact(item) for item in value]
    return value


def _contains_secrets(files: Dict[str, Any]) -> bool:
    for store in SECRET_STORES:
        data = files.get(store)
        if isinstance(data, dict):
            for field in SECRET_FIELDS:
                if data.get(field):
                    return True
    return False


# -----------------------------------------------------------------------------
# Export
# -----------------------------------------------------------------------------
def export_bundle(include_secrets: bool = True) -> Dict[str, Any]:
    """Builds the backup document from the JSON stores currently on disk.

    Missing files are simply omitted: a fresh install may not have created
    ``scenes.json`` or ``wifi_security_config.json`` yet, and an empty placeholder
    must not overwrite a real file later.
    """
    files: Dict[str, Any] = {}
    for key in FILES:
        data = atomic_read_json(_file_path(key), None)
        if data is None:
            continue
        if not isinstance(data, (dict, list)):
            logger.warning("Skipping %s: unsupported root type.", key)
            continue
        files[key] = _redact(data) if not include_secrets else data

    return {
        "kind": BUNDLE_KIND,
        "version": BUNDLE_VERSION,
        "backend_version": __version__,
        "exported_at": _now_iso(),
        "secrets_included": bool(include_secrets and _contains_secrets(files)),
        "files": files,
    }


# -----------------------------------------------------------------------------
# Validation
# -----------------------------------------------------------------------------
def _extract_files(payload: Any) -> Tuple[Optional[Dict[str, Any]], Optional[int], Optional[str]]:
    """Normalises v1 (``state_backup`` at the root) and v2 (``files``) payloads."""
    if not isinstance(payload, dict):
        return None, None, "Format JSON invalide : un objet est attendu."

    version = payload.get("version", LEGACY_VERSION)
    if isinstance(version, bool) or not isinstance(version, int):
        return None, None, "Version de sauvegarde invalide."
    if version > BUNDLE_VERSION or version < LEGACY_VERSION:
        return None, None, f"Version de sauvegarde non prise en charge ({version})."

    raw_files = payload.get("files")
    if isinstance(raw_files, dict):
        return raw_files, version, None

    # v1 export (and the historical iOS format): {"state_backup": {...}}.
    if isinstance(payload.get("state_backup"), dict):
        return {"state_backup": payload["state_backup"]}, LEGACY_VERSION, None

    return None, version, "Aucun fichier de configuration reconnu dans la sauvegarde."


def _validate_store(
    key: str,
    value: Any,
    state_sanitizer: Optional[StateSanitizer],
) -> Tuple[Optional[Any], Optional[str], List[str]]:
    warnings: List[str] = []
    _, expected = FILES[key]

    if not isinstance(value, expected):
        return None, f"'{FILES[key][0]}' doit être un objet JSON.", warnings

    size = _json_size(value)
    if size < 0:
        return None, f"'{FILES[key][0]}' n'est pas sérialisable en JSON.", warnings
    if size > MAX_FILE_BYTES:
        return None, f"'{FILES[key][0]}' dépasse la taille maximale ({MAX_FILE_BYTES // 1024} Ko).", warnings

    if key == "state_backup" and state_sanitizer is not None:
        if not value:
            warnings.append("state_backup : fichier vide, ignoré.")
            return None, None, warnings
        clean, error = state_sanitizer(value)
        if error:
            return None, error, warnings
        warnings.append("state_backup : les clés inconnues ont été ignorées.")
        return clean, None, warnings

    if key == "scenes":
        scenes = value.get("scenes")
        if not isinstance(scenes, list):
            return None, "'scenes.json' doit contenir une liste 'scenes'.", warnings
        if len(scenes) > 200:
            return None, "'scenes.json' contient trop de scènes.", warnings

    if key == "boot_profile":
        profile = str(value.get("profile", "")).upper()
        if profile not in ("STOCK_GAMING", "LIGHT_ECO", "ULTRA_ECO", "SUPREME_ECO"):
            return None, "Profil de démarrage invalide.", warnings

    if key == "wake_profile":
        profile = str(value.get("profile", "")).upper()
        if profile not in ("KEEP", "STOCK_GAMING", "LIGHT_ECO", "ULTRA_ECO", "SUPREME_ECO"):
            return None, "Profil de réveil invalide.", warnings

    if key == "known_devices" and len(value) > 1000:
        return None, "'known_devices.json' contient trop d'appareils.", warnings

    return value, None, warnings


def validate_bundle(
    payload: Any,
    state_sanitizer: Optional[StateSanitizer] = None,
) -> Tuple[Optional[Dict[str, Any]], Optional[str], List[str]]:
    """Validates and cleans a bundle without writing anything.

    Returns ``(clean_files, error, warnings)``. All files are validated before
    the caller is allowed to write, so a bad entry can never leave the config
    half-restored.
    """
    raw_files, version, error = _extract_files(payload)
    if error:
        return None, error, []

    warnings: List[str] = []
    clean: Dict[str, Any] = {}
    total = 0

    for key, value in raw_files.items():
        if key not in FILES:
            warnings.append(f"Fichier inconnu ignoré : {key}.")
            continue
        item, item_error, item_warnings = _validate_store(key, value, state_sanitizer)
        warnings.extend(item_warnings)
        if item_error:
            return None, item_error, warnings
        if item is None:
            continue
        total += max(0, _json_size(item))
        if total > MAX_TOTAL_BYTES:
            return None, "La sauvegarde dépasse la taille maximale autorisée.", warnings
        clean[key] = item

    if not clean:
        return None, "Aucun fichier de configuration reconnu dans la sauvegarde.", warnings

    logger.info("Bundle v%s validated (%d file(s), %d bytes).", version, len(clean), total)
    return clean, None, warnings


# -----------------------------------------------------------------------------
# Preview & apply
# -----------------------------------------------------------------------------
def preview_bundle(
    payload: Any,
    state_sanitizer: Optional[StateSanitizer] = None,
) -> Dict[str, Any]:
    """Describes what an import would change, without touching any file."""
    clean, error, warnings = validate_bundle(payload, state_sanitizer)
    if error or clean is None:
        return {"ok": False, "error": error or "Sauvegarde invalide.", "warnings": warnings}

    entries: List[Dict[str, Any]] = []
    for key in FILES:
        if key not in clean:
            continue
        path = _file_path(key)
        current = atomic_read_json(path, None)
        entries.append(
            {
                "key": key,
                "filename": path.name,
                "present": current is not None,
                "changes": current != clean[key],
                "bytes": max(0, _json_size(clean[key])),
            }
        )

    return {
        "ok": True,
        "version": BUNDLE_VERSION,
        "files": entries,
        "warnings": warnings,
        "changed": sum(1 for entry in entries if entry["changes"]),
        "restart_recommended": True,
    }


def apply_bundle(
    payload: Any,
    state_sanitizer: Optional[StateSanitizer] = None,
) -> Dict[str, Any]:
    """Validates then atomically writes every file in the bundle."""
    clean, error, warnings = validate_bundle(payload, state_sanitizer)
    if error or clean is None:
        raise BundleError(error or "Sauvegarde invalide.")

    written: List[str] = []
    for key, value in clean.items():
        try:
            atomic_write_json(_file_path(key), value)
        except Exception as exc:
            # atomic_write_json already logs; surface a precise error.
            raise BundleError(f"Impossible d'écrire {FILES[key][0]} : {exc}") from exc
        written.append(FILES[key][0])

    logger.info("Configuration restored from backup: %s", ", ".join(written))
    return {
        "ok": True,
        "written": written,
        "warnings": warnings,
        "restart_recommended": True,
        "imported_at": _now_iso(),
    }


def bundle_filename(prefix: str = "kixou-backup") -> str:
    return f"{prefix}-{time.strftime('%Y%m%d-%H%M')}.json"


__all__ = [
    "BUNDLE_KIND",
    "BUNDLE_VERSION",
    "FILES",
    "BundleError",
    "export_bundle",
    "validate_bundle",
    "preview_bundle",
    "apply_bundle",
    "bundle_filename",
]
