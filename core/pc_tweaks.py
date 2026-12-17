"""Réglages réversibles du PC pour Kixou Control.

Réglages réversibles du PC : tweaks à bascule avec sauvegarde automatique avant
la première modification, vitesse des animations, personnalisation de la barre
des tâches, note de l'écran de verrouillage, résolution d'écran, services
(daemons), nettoyage des caches et liste des plantages récents.

Chaque valeur de registre touchée est mémorisée dans ``tweaks_state.json``
avant sa première écriture. Un tweak se restaure seul (``revert_tweak``) ou
tous ensemble (``restore_all``). Aucun chemin de registre ne vient de
l'utilisateur : le catalogue est figé ici et seules des valeurs validées sont
écrites.
"""

from __future__ import annotations

import ctypes
import logging
import os
import shutil
import stat
import subprocess
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from core import audit_log
from core.state_store import get_state_store

logger = logging.getLogger("Kixou.PcTweaks")

try:  # pragma: no cover - absent on Linux CI
    import winreg
except ImportError:  # pragma: no cover
    winreg = None

try:  # pragma: no cover - runtime dependency on the PC only
    import psutil
except ImportError:  # pragma: no cover
    psutil = None

WINDOWS = os.name == "nt"
BASE_DIR = Path(__file__).resolve().parent.parent
STATE_FILE = BASE_DIR / "tweaks_state.json"

MAX_CACHE_DEPTH = 12
MAX_TEXT_LENGTH = 200
_CACHE_LOCK = threading.Lock()
_APPLY_LOCK = threading.Lock()

# Clés de registre utilisées par le catalogue (jamais fournies par un client).
THEMES = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
EXPLORER_ADV = r"Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
DESKTOP = r"Control Panel\Desktop"
WINDOW_METRICS = r"Control Panel\Desktop\WindowMetrics"
GAME_BAR = r"Software\Microsoft\GameBar"
POLICIES_SYSTEM = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"


# -----------------------------------------------------------------------------
# Catalogue
# -----------------------------------------------------------------------------
@dataclass(frozen=True)
class RegValue:
    hive: str  # HKCU | HKLM
    subkey: str
    name: str
    kind: str = "dword"  # dword | sz


@dataclass(frozen=True)
class Tweak:
    id: str
    section: str
    title: str
    detail: str
    kind: str  # toggle | choice | text
    primary: Optional[RegValue] = None
    on_value: Any = None
    off_value: Any = None
    default_on: bool = False
    extra_on: Tuple[Tuple[RegValue, Any], ...] = ()
    extra_off: Tuple[Tuple[RegValue, Any], ...] = ()
    # choice : (id, label, detail) et correspondance id -> ((RegValue, valeur), ...)
    options: Tuple[Tuple[str, str, str], ...] = ()
    mapping: Tuple[Tuple[str, Tuple[Tuple[RegValue, Any], ...]], ...] = ()
    max_length: int = MAX_TEXT_LENGTH
    placeholder: str = ""
    requires_admin: bool = False
    needs_explorer: bool = False
    # text : second libellé écrit à côté du texte (ex. titre de la note)
    caption: Optional[RegValue] = None
    caption_text: str = ""


SECTIONS: Tuple[Dict[str, str], ...] = (
    {"id": "display", "title": "Affichage"},
    {"id": "taskbar", "title": "Barre des tâches"},
    {"id": "system", "title": "Système"},
)

TWEAKS: Tuple[Tweak, ...] = (
    Tweak(
        id="dark_mode",
        section="display",
        title="Mode sombre",
        detail="Passe Windows et les applications en thème sombre.",
        kind="toggle",
        primary=RegValue("HKCU", THEMES, "AppsUseLightTheme", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        extra_on=((RegValue("HKCU", THEMES, "SystemUsesLightTheme", "dword"), 0),),
        extra_off=((RegValue("HKCU", THEMES, "SystemUsesLightTheme", "dword"), 1),),
    ),
    Tweak(
        id="transparency",
        section="display",
        title="Transparence",
        detail="Effets translucides du menu Démarrer et de la barre des tâches.",
        kind="toggle",
        primary=RegValue("HKCU", THEMES, "EnableTransparency", "dword"),
        on_value=1,
        off_value=0,
        default_on=True,
    ),
    Tweak(
        id="anim_speed",
        section="display",
        title="Vitesse des animations",
        detail="Délai des menus et animations de la barre des tâches.",
        kind="choice",
        options=(
            ("instant", "Instantanée", "0 ms · animations coupées"),
            ("rapide", "Rapide", "100 ms · transitions réduites"),
            ("normal", "Normale", "400 ms · réglage Windows"),
        ),
        mapping=(
            (
                "instant",
                (
                    (RegValue("HKCU", DESKTOP, "MenuShowDelay", "sz"), "0"),
                    (RegValue("HKCU", WINDOW_METRICS, "MinAnimate", "sz"), "0"),
                    (RegValue("HKCU", EXPLORER_ADV, "TaskbarAnimations", "dword"), 0),
                ),
            ),
            (
                "rapide",
                (
                    (RegValue("HKCU", DESKTOP, "MenuShowDelay", "sz"), "100"),
                    (RegValue("HKCU", WINDOW_METRICS, "MinAnimate", "sz"), "1"),
                    (RegValue("HKCU", EXPLORER_ADV, "TaskbarAnimations", "dword"), 0),
                ),
            ),
            (
                "normal",
                (
                    (RegValue("HKCU", DESKTOP, "MenuShowDelay", "sz"), "400"),
                    (RegValue("HKCU", WINDOW_METRICS, "MinAnimate", "sz"), "1"),
                    (RegValue("HKCU", EXPLORER_ADV, "TaskbarAnimations", "dword"), 1),
                ),
            ),
        ),
    ),
    Tweak(
        id="drag_full",
        section="display",
        title="Contenu pendant le déplacement",
        detail="Affiche le contenu des fenêtres déplacées. Couper réduit le travail du GPU.",
        kind="toggle",
        primary=RegValue("HKCU", DESKTOP, "DragFullWindows", "sz"),
        on_value="1",
        off_value="0",
        default_on=True,
    ),
    Tweak(
        id="taskbar_align_left",
        section="taskbar",
        title="Barre des tâches à gauche",
        detail="Aligne les icônes à gauche au lieu de les centrer.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "TaskbarAl", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="taskbar_seconds",
        section="taskbar",
        title="Secondes dans l'horloge",
        detail="Affiche les secondes dans l'horloge de la barre des tâches.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "ShowSecondsInSystemClock", "dword"),
        on_value=1,
        off_value=0,
        default_on=False,
    ),
    Tweak(
        id="taskbar_hide_search",
        section="taskbar",
        title="Masquer la recherche",
        detail="Retire le champ de recherche de la barre des tâches.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "SearchboxTaskbarMode", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="taskbar_hide_widgets",
        section="taskbar",
        title="Masquer les widgets",
        detail="Retire le bouton Widgets à côté du menu Démarrer.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "TaskbarDa", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="taskbar_hide_taskview",
        section="taskbar",
        title="Masquer le bouton des tâches",
        detail="Retire le bouton Affichage des tâches.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "ShowTaskViewButton", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="taskbar_end_task",
        section="taskbar",
        title="Arrêter une tâche au clic droit",
        detail="Ajoute « Terminer la tâche » au menu contextuel des icônes de la barre.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "TaskbarEndTask", "dword"),
        on_value=1,
        off_value=0,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="show_extensions",
        section="system",
        title="Extensions de fichiers",
        detail="Affiche l'extension dans l'Explorateur Windows.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "HideFileExt", "dword"),
        on_value=0,
        off_value=1,
        default_on=False,
        needs_explorer=True,
    ),
    Tweak(
        id="recent_docs",
        section="system",
        title="Documents récents",
        detail="Garde la liste des documents récents dans l'Explorateur et le menu Démarrer.",
        kind="toggle",
        primary=RegValue("HKCU", EXPLORER_ADV, "Start_TrackDocs", "dword"),
        on_value=1,
        off_value=0,
        default_on=True,
    ),
    Tweak(
        id="game_mode",
        section="system",
        title="Mode jeu",
        detail="Donne la priorité au jeu et réduit les tâches de fond pendant une partie.",
        kind="toggle",
        primary=RegValue("HKCU", GAME_BAR, "AutoGameModeEnabled", "dword"),
        on_value=1,
        off_value=0,
        default_on=True,
    ),
    Tweak(
        id="lock_footnote",
        section="system",
        title="Note de l'écran de verrouillage",
        detail="Texte affiché à l'ouverture de session. Vide = note retirée. Droits administrateur requis.",
        kind="text",
        primary=RegValue("HKLM", POLICIES_SYSTEM, "legalnoticetext", "sz"),
        caption=RegValue("HKLM", POLICIES_SYSTEM, "legalnoticecaption", "sz"),
        caption_text="Kixou Control",
        max_length=MAX_TEXT_LENGTH,
        placeholder="Ex. : PC éco — verrouille en partant.",
        requires_admin=True,
    ),
)

TWEAKS_BY_ID: Dict[str, Tweak] = {tweak.id: tweak for tweak in TWEAKS}


class TweakError(ValueError):
    """Erreur de validation ou d'écriture présentable à l'utilisateur."""


def available() -> bool:
    """Vrai quand le registre Windows est accessible depuis ce processus."""
    return winreg is not None


# -----------------------------------------------------------------------------
# Registre Windows
# -----------------------------------------------------------------------------
def _hive_handle(hive: str):
    if winreg is None:
        raise TweakError("Registre Windows indisponible sur ce système.")
    if hive == "HKCU":
        return winreg.HKEY_CURRENT_USER
    if hive == "HKLM":
        return winreg.HKEY_LOCAL_MACHINE
    raise TweakError("Ruche de registre inconnue.")


def _read_reg(value: RegValue) -> Optional[Tuple[Any, str]]:
    """Renvoie ``(donnée, type)`` ou ``None`` si la valeur n'existe pas."""
    if winreg is None:
        raise TweakError("Registre Windows indisponible sur ce système.")
    try:
        with winreg.OpenKey(_hive_handle(value.hive), value.subkey, 0, winreg.KEY_READ) as key:
            data, reg_type = winreg.QueryValueEx(key, value.name)
    except FileNotFoundError:
        return None
    kind = "dword" if reg_type == winreg.REG_DWORD else "sz"
    return data, kind


def _write_reg(value: RegValue, data: Any, kind: str) -> None:
    if winreg is None:
        raise TweakError("Registre Windows indisponible sur ce système.")
    with winreg.CreateKeyEx(_hive_handle(value.hive), value.subkey, 0, winreg.KEY_SET_VALUE) as key:
        if kind == "dword":
            winreg.SetValueEx(key, value.name, 0, winreg.REG_DWORD, int(data))
        else:
            winreg.SetValueEx(key, value.name, 0, winreg.REG_SZ, str(data))


def _delete_reg(value: RegValue) -> None:
    if winreg is None:
        raise TweakError("Registre Windows indisponible sur ce système.")
    try:
        with winreg.OpenKey(_hive_handle(value.hive), value.subkey, 0, winreg.KEY_SET_VALUE) as key:
            winreg.DeleteValue(key, value.name)
    except FileNotFoundError:
        return


def _reg_key(value: RegValue) -> str:
    return f"{value.hive}|{value.subkey}|{value.name}"


def _parse_reg_key(key: str, fallback_kind: str = "dword") -> Optional[RegValue]:
    parts = str(key).split("|", 2)
    if len(parts) != 3 or parts[0] not in ("HKCU", "HKLM"):
        return None
    return RegValue(parts[0], parts[1], parts[2], "sz" if fallback_kind == "sz" else "dword")


def _safe_read(value: RegValue) -> Tuple[bool, Any, str]:
    """Lecture tolérante pour l'affichage : une clé refusée vaut « absente »."""
    try:
        hit = _read_reg(value)
    except (OSError, TweakError):
        return False, None, value.kind
    if hit is None:
        return False, None, value.kind
    return True, hit[0], hit[1]


def _os_error_message(exc: BaseException) -> str:
    if isinstance(exc, PermissionError):
        return "Accès refusé : lance le service Kixou en administrateur."
    if isinstance(exc, TweakError):
        return str(exc)
    return f"Registre indisponible : {exc}"


def _tweak_values(tweak: Tweak) -> List[RegValue]:
    out: List[RegValue] = []

    def add(value: Optional[RegValue]) -> None:
        if value is not None and value not in out:
            out.append(value)

    if tweak.kind == "toggle":
        add(tweak.primary)
        for value, _ in tweak.extra_on:
            add(value)
        for value, _ in tweak.extra_off:
            add(value)
    elif tweak.kind == "choice":
        for _, pairs in tweak.mapping:
            for value, _ in pairs:
                add(value)
    elif tweak.kind == "text":
        add(tweak.primary)
        add(tweak.caption)
    return out


# -----------------------------------------------------------------------------
# État persistant (originaux + tweaks appliqués)
# -----------------------------------------------------------------------------
def _state():
    return get_state_store(STATE_FILE)


def _load_state() -> Dict[str, Any]:
    data = _state().load()
    originals = data.get("originals")
    applied = data.get("applied")
    return {
        "originals": dict(originals) if isinstance(originals, dict) else {},
        "applied": dict(applied) if isinstance(applied, dict) else {},
        "display_original": data.get("display_original") if isinstance(data.get("display_original"), dict) else None,
    }


def _save_state(originals: Dict[str, Any], applied: Dict[str, Any], display_original: Optional[Dict[str, Any]]) -> None:
    _state().save({"originals": originals, "applied": applied, "display_original": display_original})


# -----------------------------------------------------------------------------
# Lecture des valeurs et validation
# -----------------------------------------------------------------------------
def _current_value(tweak: Tweak) -> Any:
    if tweak.kind == "toggle" and tweak.primary is not None:
        exists, value, _ = _safe_read(tweak.primary)
        if exists:
            return str(value) == str(tweak.on_value) if isinstance(tweak.on_value, str) else value == tweak.on_value
        return tweak.default_on
    if tweak.kind == "choice":
        for option_id, pairs in tweak.mapping:
            matched = True
            for value, expected in pairs:
                exists, raw, _ = _safe_read(value)
                if not exists or str(raw) != str(expected):
                    matched = False
                    break
            if matched:
                return option_id
        return None
    if tweak.kind == "text" and tweak.primary is not None:
        exists, value, _ = _safe_read(tweak.primary)
        if exists and value is not None:
            return str(value)
        return ""
    return None


def _normalize_value(tweak: Tweak, value: Any) -> Any:
    if tweak.kind == "toggle":
        if not isinstance(value, bool):
            raise TweakError("Valeur booléenne attendue.")
        return value
    if tweak.kind == "choice":
        if not isinstance(value, str):
            raise TweakError("Identifiant d'option attendu.")
        for option_id, _, _ in tweak.options:
            if option_id == value:
                return value
        raise TweakError(f"Option inconnue pour « {tweak.title} ».")
    if tweak.kind == "text":
        if not isinstance(value, str):
            raise TweakError("Texte attendu.")
        clean = value.strip()
        if len(clean) > tweak.max_length:
            raise TweakError(f"Texte trop long (maximum {tweak.max_length} caractères).")
        if any(ord(ch) < 32 for ch in clean):
            raise TweakError("Le texte ne doit pas contenir de caractère de contrôle.")
        return clean
    raise TweakError("Type de réglage inconnu.")


def _writes_for(tweak: Tweak, clean: Any) -> Tuple[List[Tuple[RegValue, Any, str]], List[RegValue]]:
    writes: List[Tuple[RegValue, Any, str]] = []
    deletes: List[RegValue] = []
    if tweak.kind == "toggle":
        if tweak.primary is None:
            return writes, deletes
        writes.append((tweak.primary, tweak.on_value if clean else tweak.off_value, tweak.primary.kind))
        extras = tweak.extra_on if clean else tweak.extra_off
        for value, data in extras:
            writes.append((value, data, value.kind))
    elif tweak.kind == "choice":
        for option_id, pairs in tweak.mapping:
            if option_id == clean:
                for value, data in pairs:
                    writes.append((value, data, value.kind))
                break
    elif tweak.kind == "text":
        if tweak.primary is None:
            return writes, deletes
        if clean:
            writes.append((tweak.primary, clean, "sz"))
            if tweak.caption is not None:
                writes.append((tweak.caption, tweak.caption_text, "sz"))
        else:
            deletes.append(tweak.primary)
            if tweak.caption is not None:
                deletes.append(tweak.caption)
    return writes, deletes


# -----------------------------------------------------------------------------
# Instantané pour l'API et les deux clients
# -----------------------------------------------------------------------------
def _tweak_payload(tweak: Tweak, modified: bool) -> Dict[str, Any]:
    payload: Dict[str, Any] = {
        "id": tweak.id,
        "section": tweak.section,
        "title": tweak.title,
        "detail": tweak.detail,
        "kind": tweak.kind,
        "value": _current_value(tweak),
        "modified": modified,
        "needs_explorer": tweak.needs_explorer,
        "requires_admin": tweak.requires_admin,
    }
    if tweak.kind == "toggle":
        payload["default"] = tweak.default_on
    elif tweak.kind == "choice":
        payload["options"] = [
            {"id": option_id, "label": label, "detail": detail} for option_id, label, detail in tweak.options
        ]
    elif tweak.kind == "text":
        payload["max_length"] = tweak.max_length
        payload["placeholder"] = tweak.placeholder
    return payload


def snapshot() -> Dict[str, Any]:
    """Catalogue + valeurs actuelles + état de la sauvegarde."""
    is_available = available()
    state = _load_state()
    applied = state["applied"]
    modified_ids = [tweak_id for tweak_id in applied if tweak_id in TWEAKS_BY_ID]
    tweaks = [
        _tweak_payload(tweak, tweak.id in applied)
        if is_available
        else {
            "id": tweak.id,
            "section": tweak.section,
            "title": tweak.title,
            "detail": tweak.detail,
            "kind": tweak.kind,
            "value": None,
            "modified": tweak.id in applied,
            "needs_explorer": tweak.needs_explorer,
            "requires_admin": tweak.requires_admin,
        }
        for tweak in TWEAKS
    ]
    needs_explorer = any(TWEAKS_BY_ID[tweak_id].needs_explorer for tweak_id in modified_ids)
    originals = state["originals"]
    return {
        "available": is_available,
        "sections": [dict(section) for section in SECTIONS],
        "tweaks": tweaks,
        "modified_count": len(modified_ids),
        "backup_count": len(originals),
        "has_backup": bool(originals),
        "needs_explorer_restart": needs_explorer,
        "explorer_restart_available": WINDOWS,
        "admin_hint": "Certains réglages demandent un service Kixou lancé en administrateur.",
    }


# -----------------------------------------------------------------------------
# Appliquer / restaurer un tweak
# -----------------------------------------------------------------------------
def apply_tweak(tweak_id: Any, value: Any, source: str = "api") -> Dict[str, Any]:
    if not available():
        return {"ok": False, "error": "Registre Windows indisponible sur ce système."}
    tweak = TWEAKS_BY_ID.get(str(tweak_id or ""))
    if tweak is None:
        return {"ok": False, "error": "Réglage inconnu."}
    try:
        clean = _normalize_value(tweak, value)
    except TweakError as exc:
        return {"ok": False, "error": str(exc)}

    touched = _tweak_values(tweak)
    with _APPLY_LOCK:
        state = _load_state()
        originals = dict(state["originals"])
        applied = dict(state["applied"])
        display_original = state["display_original"]
        previous = _current_value(tweak)
        added_keys: List[str] = []
        try:
            for reg_value in touched:
                key = _reg_key(reg_value)
                if key in originals:
                    continue
                hit = _read_reg(reg_value)
                if hit is None:
                    originals[key] = {"exists": False}
                else:
                    originals[key] = {"exists": True, "value": _jsonable(hit[0]), "kind": hit[1]}
                added_keys.append(key)
            # Save the originals first: a half-written apply stays reversible.
            _save_state(originals, applied, display_original)
            writes, deletes = _writes_for(tweak, clean)
            for reg_value, data, kind in writes:
                _write_reg(reg_value, data, kind)
            for reg_value in deletes:
                _delete_reg(reg_value)
        except (OSError, TweakError) as exc:
            _rollback(originals, touched)
            for key in added_keys:
                originals.pop(key, None)
            _save_state(originals, applied, display_original)
            return {"ok": False, "error": _os_error_message(exc)}
        applied[tweak.id] = clean
        _save_state(originals, applied, display_original)

    audit_log.record(source, "tweak_apply", f"{tweak.title} = {clean}", before=previous, after=clean)
    return {"ok": True, "snapshot": snapshot()}


def _jsonable(value: Any) -> Any:
    if isinstance(value, (str, int, float, bool)) or value is None:
        return value
    if isinstance(value, bytes):
        return value.hex()
    return str(value)


def _rollback(originals: Dict[str, Any], touched: List[RegValue]) -> None:
    for reg_value in touched:
        entry = originals.get(_reg_key(reg_value))
        if not entry:
            continue
        try:
            if entry.get("exists"):
                _write_reg(reg_value, entry.get("value"), entry.get("kind") or reg_value.kind)
            else:
                _delete_reg(reg_value)
        except (OSError, TweakError):
            continue


def revert_tweak(tweak_id: Any, source: str = "api") -> Dict[str, Any]:
    if not available():
        return {"ok": False, "error": "Registre Windows indisponible sur ce système."}
    tweak = TWEAKS_BY_ID.get(str(tweak_id or ""))
    if tweak is None:
        return {"ok": False, "error": "Réglage inconnu."}
    with _APPLY_LOCK:
        state = _load_state()
        originals = dict(state["originals"])
        applied = dict(state["applied"])
        errors: List[str] = []
        for reg_value in _tweak_values(tweak):
            key = _reg_key(reg_value)
            entry = originals.get(key)
            if entry is None:
                continue
            try:
                if entry.get("exists"):
                    _write_reg(reg_value, entry.get("value"), entry.get("kind") or reg_value.kind)
                else:
                    _delete_reg(reg_value)
                originals.pop(key, None)
            except (OSError, TweakError) as exc:
                errors.append(_os_error_message(exc))
        applied.pop(tweak.id, None)
        _save_state(originals, applied, state["display_original"])
    if errors:
        return {"ok": False, "error": errors[0], "snapshot": snapshot()}
    audit_log.record(source, "tweak_revert", tweak.title)
    return {"ok": True, "snapshot": snapshot()}


def restore_all(source: str = "api") -> Dict[str, Any]:
    """Remet toutes les valeurs de registre d'origine et la résolution."""
    if not available():
        return {"ok": False, "error": "Registre Windows indisponible sur ce système."}
    errors: List[str] = []
    with _APPLY_LOCK:
        state = _load_state()
        originals = dict(state["originals"])
        for key, entry in list(originals.items()):
            if not isinstance(entry, dict):
                originals.pop(key, None)
                continue
            kind = entry.get("kind") if entry.get("kind") in ("dword", "sz") else "dword"
            reg_value = _parse_reg_key(key, kind)
            if reg_value is None:
                originals.pop(key, None)
                continue
            try:
                if entry.get("exists"):
                    _write_reg(reg_value, entry.get("value"), kind)
                else:
                    _delete_reg(reg_value)
                originals.pop(key, None)
            except (OSError, TweakError) as exc:
                errors.append(_os_error_message(exc))
        display_original = state["display_original"]
        if display_original:
            outcome = _restore_display_unlocked(display_original)
            if outcome.get("ok"):
                display_original = None
            else:
                errors.append(str(outcome.get("error") or "Résolution non restaurée."))
        _save_state(originals, {}, display_original)
    if not errors:
        audit_log.record(source, "tweak_restore", "Tous les tweaks restaurés")
    return {
        "ok": not errors,
        "error": errors[0] if errors else None,
        "snapshot": snapshot(),
    }


def restart_explorer(source: str = "api") -> Dict[str, Any]:
    """Redémarre l'Explorateur pour appliquer les réglages de la barre des tâches."""
    if not WINDOWS:
        return {"ok": False, "error": "Windows requis pour redémarrer l'Explorateur."}
    try:
        subprocess.run(
            ["taskkill", "/f", "/im", "explorer.exe"],
            capture_output=True,
            timeout=10,
            check=False,
        )
        time.sleep(0.8)
        subprocess.Popen(  # noqa: S603 - fixed executable, no user input
            ["cmd", "/c", "start", "", "explorer.exe"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "error": f"Explorateur non redémarré : {exc}"}
    audit_log.record(source, "tweak_explorer_restart", "Explorateur Windows redémarré")
    return {"ok": True, "snapshot": snapshot()}


# -----------------------------------------------------------------------------
# Résolution d'écran (Win32 ChangeDisplaySettingsEx)
# -----------------------------------------------------------------------------
_DEVMODE_STRUCT = None
_ENUM_CURRENT_SETTINGS = -1
_CDS_UPDATEREGISTRY = 0x00000001
_CDS_TEST = 0x00000002


def _devmode_type():
    global _DEVMODE_STRUCT
    if _DEVMODE_STRUCT is not None:
        return _DEVMODE_STRUCT
    from ctypes import wintypes

    class DEVMODEW(ctypes.Structure):
        _fields_ = [
            ("dmDeviceName", wintypes.WCHAR * 32),
            ("dmSpecVersion", wintypes.WORD),
            ("dmDriverVersion", wintypes.WORD),
            ("dmSize", wintypes.WORD),
            ("dmDriverExtra", wintypes.WORD),
            ("dmFields", wintypes.DWORD),
            ("dmPositionX", ctypes.c_long),
            ("dmPositionY", ctypes.c_long),
            ("dmDisplayOrientation", wintypes.DWORD),
            ("dmDisplayFixedOutput", wintypes.DWORD),
            ("dmColor", ctypes.c_short),
            ("dmDuplex", ctypes.c_short),
            ("dmYResolution", ctypes.c_short),
            ("dmTTOption", ctypes.c_short),
            ("dmCollate", ctypes.c_short),
            ("dmFormName", wintypes.WCHAR * 32),
            ("dmLogPixels", wintypes.WORD),
            ("dmBitsPerPel", wintypes.DWORD),
            ("dmPelsWidth", wintypes.DWORD),
            ("dmPelsHeight", wintypes.DWORD),
            ("dmDisplayFlags", wintypes.DWORD),
            ("dmDisplayFrequency", wintypes.DWORD),
            ("dmICMMethod", wintypes.DWORD),
            ("dmICMIntent", wintypes.DWORD),
            ("dmMediaType", wintypes.DWORD),
            ("dmDitherType", wintypes.DWORD),
            ("dmReserved1", wintypes.DWORD),
            ("dmReserved2", wintypes.DWORD),
            ("dmPanningWidth", wintypes.DWORD),
            ("dmPanningHeight", wintypes.DWORD),
        ]

    _DEVMODE_STRUCT = DEVMODEW
    return DEVMODEW


def _current_mode() -> Optional[Dict[str, int]]:
    if not WINDOWS:
        return None
    user32 = ctypes.windll.user32
    devmode = _devmode_type()()
    devmode.dmSize = ctypes.sizeof(devmode)
    if not user32.EnumDisplaySettingsW(None, _ENUM_CURRENT_SETTINGS, ctypes.byref(devmode)):
        return None
    return {
        "width": int(devmode.dmPelsWidth),
        "height": int(devmode.dmPelsHeight),
        "refresh": int(devmode.dmDisplayFrequency),
    }


def _available_modes() -> List[Dict[str, int]]:
    """Modes 32 bits pris en charge, dédoublonnés par largeur × hauteur."""
    if not WINDOWS:
        return []
    user32 = ctypes.windll.user32
    best: Dict[Tuple[int, int], Dict[str, int]] = {}
    index = 0
    while index < 4000:
        devmode = _devmode_type()()
        devmode.dmSize = ctypes.sizeof(devmode)
        if not user32.EnumDisplaySettingsW(None, index, ctypes.byref(devmode)):
            break
        index += 1
        width, height = int(devmode.dmPelsWidth), int(devmode.dmPelsHeight)
        refresh = int(devmode.dmDisplayFrequency)
        if int(devmode.dmBitsPerPel) != 32 or width < 640 or height < 480 or refresh <= 0:
            continue
        key = (width, height)
        if key not in best or refresh > best[key]["refresh"]:
            best[key] = {"width": width, "height": height, "refresh": refresh}
    modes = list(best.values())
    modes.sort(key=lambda mode: (mode["width"] * mode["height"], mode["width"]))
    return modes


def _apply_mode(mode: Dict[str, int]) -> Tuple[bool, str]:
    if not WINDOWS:
        return False, "Windows requis pour changer la résolution."
    user32 = ctypes.windll.user32
    width, height = int(mode.get("width", 0)), int(mode.get("height", 0))
    refresh = int(mode.get("refresh") or 0)
    if not (640 <= width <= 7680 and 480 <= height <= 4320):
        return False, "Résolution hors limites (640×480 à 7680×4320)."
    if refresh and not (24 <= refresh <= 360):
        return False, "Fréquence hors limites (24 à 360 Hz)."
    devmode = _devmode_type()()
    devmode.dmSize = ctypes.sizeof(devmode)
    index = 0
    found = False
    while index < 4000:
        candidate = _devmode_type()()
        candidate.dmSize = ctypes.sizeof(candidate)
        if not user32.EnumDisplaySettingsW(None, index, ctypes.byref(candidate)):
            break
        index += 1
        if (
            int(candidate.dmBitsPerPel) == 32
            and int(candidate.dmPelsWidth) == width
            and int(candidate.dmPelsHeight) == height
            and (not refresh or int(candidate.dmDisplayFrequency) == refresh)
        ):
            devmode = candidate
            found = True
            break
    if not found:
        return False, "Cette résolution n'est pas prise en charge par l'écran."
    test = user32.ChangeDisplaySettingsExW(None, ctypes.byref(devmode), None, _CDS_TEST, None)
    if test != 0:
        return False, f"Mode refusé par Windows (code {test})."
    result = user32.ChangeDisplaySettingsExW(None, ctypes.byref(devmode), None, _CDS_UPDATEREGISTRY, None)
    if result != 0:
        return False, f"Changement refusé par Windows (code {result})."
    return True, ""


def display_status() -> Dict[str, Any]:
    empty = {"available": False, "current": None, "modes": [], "original": None, "modified": False}
    if not WINDOWS:
        return empty
    try:
        current = _current_mode()
        modes = _available_modes()
    except OSError as exc:
        logger.debug("Display enumeration failed: %s", exc)
        return empty
    state = _load_state()
    original = state["display_original"]
    return {
        "available": current is not None,
        "current": current,
        "modes": modes,
        "original": original,
        "modified": bool(original),
    }


def apply_display(width: Any, height: Any, refresh: Any = None, source: str = "api") -> Dict[str, Any]:
    if not WINDOWS:
        return {"ok": False, "error": "Windows requis pour changer la résolution."}
    try:
        width_i, height_i = int(width), int(height)
        refresh_i = int(refresh) if refresh not in (None, "", 0) else 0
    except (TypeError, ValueError):
        return {"ok": False, "error": "Largeur, hauteur ou fréquence invalide."}
    if not (640 <= width_i <= 7680 and 480 <= height_i <= 4320):
        return {"ok": False, "error": "Résolution hors limites (640×480 à 7680×4320)."}
    if refresh_i and not (24 <= refresh_i <= 360):
        return {"ok": False, "error": "Fréquence hors limites (24 à 360 Hz)."}
    try:
        modes = _available_modes()
        current = _current_mode()
    except OSError as exc:
        return {"ok": False, "error": f"Écran indisponible : {exc}"}
    target = None
    for mode in modes:
        if mode["width"] == width_i and mode["height"] == height_i and (not refresh_i or mode["refresh"] == refresh_i):
            target = mode
            break
    if target is None:
        return {"ok": False, "error": "Cette résolution n'est pas prise en charge par l'écran."}

    with _APPLY_LOCK:
        state = _load_state()
        original = state["display_original"]
        if original is None and current is not None:
            original = dict(current)
            _save_state(state["originals"], state["applied"], original)
        ok, error = _apply_mode(target)
        if not ok:
            if state["display_original"] is None:
                _save_state(state["originals"], state["applied"], None)
            return {"ok": False, "error": error}
    audit_log.record(source, "display_resolution", f"{width_i}×{height_i} @ {target['refresh']} Hz", after=target)
    return {"ok": True, "display": display_status()}


def _restore_display_unlocked(original: Dict[str, Any]) -> Dict[str, Any]:
    ok, error = _apply_mode(original)
    if not ok:
        return {"ok": False, "error": error}
    return {"ok": True}


def restore_display(source: str = "api") -> Dict[str, Any]:
    if not WINDOWS:
        return {"ok": False, "error": "Windows requis pour changer la résolution."}
    with _APPLY_LOCK:
        state = _load_state()
        original = state["display_original"]
        if not original:
            return {"ok": False, "error": "Aucune résolution d'origine enregistrée."}
        outcome = _restore_display_unlocked(original)
        if not outcome.get("ok"):
            return {"ok": False, "error": str(outcome.get("error"))}
        _save_state(state["originals"], state["applied"], None)
    audit_log.record(source, "display_restore", "Résolution d'origine restaurée")
    return {"ok": True, "display": display_status()}


# -----------------------------------------------------------------------------
# Services (daemons) — arrêt / démarrage volatil, liste blanche figée
# -----------------------------------------------------------------------------
@dataclass(frozen=True)
class ServiceDef:
    name: str
    title: str
    detail: str
    group: str


SERVICES: Tuple[ServiceDef, ...] = (
    ServiceDef("DiagTrack", "Télémétrie Windows", "Expériences connectées et télémétrie", "Télémétrie"),
    ServiceDef("dmwappushservice", "Messages push WAP", "Routage des messages push WAP", "Télémétrie"),
    ServiceDef("WerSvc", "Rapport d'erreurs Windows", "Envoi des rapports de plantage", "Télémétrie"),
    ServiceDef("PcaSvc", "Assistance de compatibilité", "Analyse de compatibilité des programmes", "Télémétrie"),
    ServiceDef("DPS", "Stratégie de diagnostic", "Diagnostics et résolution de problèmes", "Télémétrie"),
    ServiceDef("lfsvc", "Géolocalisation", "Service de localisation Windows", "Télémétrie"),
    ServiceDef("WpcMonSvc", "Contrôle parental", "Surveillance Family Safety", "Télémétrie"),
    ServiceDef("RetailDemo", "Mode démonstration", "Mode démo des magasins", "Télémétrie"),
    ServiceDef("TrkWks", "Suivi des liens", "Suivi des liens distribués (historique réseau)", "Télémétrie"),
    ServiceDef("WSearch", "Recherche Windows", "Indexation des fichiers (Windows Search)", "Recherche et Index"),
    ServiceDef("SysMain", "SysMain", "Préchargement Superfetch en mémoire", "Recherche et Index"),
    ServiceDef("wuauserv", "Windows Update", "Téléchargement des mises à jour", "Mise à jour"),
    ServiceDef("UsoSvc", "Orchestrateur de mises à jour", "Planification des mises à jour", "Mise à jour"),
    ServiceDef("WaaSMedicSvc", "Réparation Windows Update", "Réparation du service de mise à jour", "Mise à jour"),
    ServiceDef("BITS", "Transfert en arrière-plan", "Téléchargements en arrière-plan (BITS)", "Mise à jour"),
    ServiceDef("InstallService", "Installation Microsoft Store", "Installateur de paquets du Store", "Mise à jour"),
    ServiceDef("Spooler", "Spouleur d'impression", "File d'impression Windows", "Périphériques"),
    ServiceDef("Fax", "Télécopie", "Service de fax", "Périphériques"),
    ServiceDef("StiSvc", "Acquisition d'images", "Numérisation et appareils photo compatibles", "Périphériques"),
    ServiceDef("SCardSvr", "Cartes à puce", "Lecteur de cartes à puce", "Périphériques"),
    ServiceDef("SEMgrSvc", "Cartes à puce d'entreprise", "Gestion des cartes à puce d'entreprise", "Périphériques"),
    ServiceDef(
        "TabletInputService", "Entrée tactile et stylet", "Clavier tactile et écriture manuscrite", "Périphériques"
    ),
    ServiceDef("MapsBroker", "Cartes hors ligne", "Téléchargement des cartes", "Réseau local"),
    ServiceDef("WMPNetworkSvc", "Partage Windows Media", "Partage réseau du Lecteur Windows Media", "Réseau local"),
    ServiceDef("RemoteRegistry", "Registre distant", "Accès au registre depuis le réseau", "Réseau local"),
    ServiceDef("SSDPSRV", "Découverte SSDP", "Découverte des appareils UPnP", "Réseau local"),
    ServiceDef("upnphost", "Hôte UPnP", "Hébergement des appareils UPnP", "Réseau local"),
    ServiceDef("FDResPub", "Publication réseau", "Publication des ressources de découverte", "Réseau local"),
    ServiceDef("fdPHost", "Hôte de découverte", "Hôte du fournisseur de découverte", "Réseau local"),
    ServiceDef("lmhosts", "Assistance NetBIOS", "Résolution de noms NetBIOS sur TCP/IP", "Réseau local"),
    ServiceDef("XblAuthManager", "Xbox Live Auth", "Authentification Xbox Live", "Xbox et jeux"),
    ServiceDef("XblGameSave", "Xbox Live Game Save", "Sauvegardes cloud Xbox", "Xbox et jeux"),
    ServiceDef("XboxGipSvc", "Xbox Accessoires", "Gestion des accessoires Xbox", "Xbox et jeux"),
    ServiceDef("XboxNetApiSvc", "Xbox Live Réseau", "Réseau Xbox Live", "Xbox et jeux"),
)

SERVICES_BY_NAME: Dict[str, ServiceDef] = {service.name: service for service in SERVICES}


def _service_status(name: str) -> str:
    getter = getattr(psutil, "win_service_get", None) if psutil is not None else None
    if getter is not None:
        try:
            return str(getter(name).status() or "unknown").lower()
        except Exception:
            return "unknown"
    if not WINDOWS:
        return "unknown"
    try:
        result = subprocess.run(
            ["sc.exe", "query", name],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=8,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return "unknown"
    output = (result.stdout or "").upper()
    if "RUNNING" in output:
        return "running"
    if "STOPPED" in output:
        return "stopped"
    return "unknown"


def services_status() -> Dict[str, Any]:
    is_available = WINDOWS
    services = []
    for service in SERVICES:
        status = _service_status(service.name) if is_available else "unknown"
        services.append(
            {
                "name": service.name,
                "title": service.title,
                "detail": service.detail,
                "group": service.group,
                "status": status,
                "running": status == "running",
            }
        )
    return {"available": bool(is_available), "services": services}


def control_service(name: Any, action: Any, source: str = "api") -> Dict[str, Any]:
    clean_name = str(name or "")
    clean_action = str(action or "").lower()
    if clean_name not in SERVICES_BY_NAME:
        return {"ok": False, "error": "Service inconnu."}
    if clean_action not in ("start", "stop"):
        return {"ok": False, "error": "Action attendue : start ou stop."}
    if not WINDOWS:
        return {"ok": False, "error": "Windows requis pour piloter les services."}
    target_status = "running" if clean_action == "start" else "stopped"
    if _service_status(clean_name) == target_status:
        result = services_status()
        result.update({"ok": True})
        return result
    try:
        process = subprocess.run(
            ["sc.exe", clean_action, clean_name],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=15,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "error": f"Commande sc.exe impossible : {exc}"}
    deadline = time.monotonic() + 6.0
    status = _service_status(clean_name)
    while status != target_status and time.monotonic() < deadline:
        time.sleep(0.4)
        status = _service_status(clean_name)
    if status != target_status:
        detail = ((process.stdout or "") + " " + (process.stderr or "")).strip().replace("\r", " ").replace("\n", " ")
        if process.returncode in (1056, 1062):  # already running / not started
            detail = ""
        message = "Service refusé par Windows (droits administrateur ou service protégé)."
        if detail:
            message = f"{message} {detail[:160]}"
        return {"ok": False, "error": message, "services": services_status().get("services", [])}
    audit_log.record(source, f"service_{clean_action}", SERVICES_BY_NAME[clean_name].title, after=target_status)
    result = services_status()
    result.update({"ok": True})
    return result


# -----------------------------------------------------------------------------
# Nettoyage des caches
# -----------------------------------------------------------------------------
def _cache_targets() -> List[Dict[str, Any]]:
    local = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
    temp = os.environ.get("TEMP") or os.environ.get("TMP") or str(Path(local) / "Temp")
    windir = os.environ.get("SystemRoot") or r"C:\Windows"
    programdata = os.environ.get("ProgramData") or r"C:\ProgramData"
    return [
        {
            "id": "user_temp",
            "title": "Fichiers temporaires",
            "detail": "Dossier %TEMP% de l'utilisateur",
            "paths": [temp],
        },
        {
            "id": "windows_temp",
            "title": "Temp Windows",
            "detail": "C:\\Windows\\Temp",
            "paths": [os.path.join(windir, "Temp")],
        },
        {
            "id": "crash_dumps",
            "title": "Vidages de plantage",
            "detail": "CrashDumps (fichiers .dmp)",
            "paths": [os.path.join(local, "CrashDumps")],
        },
        {
            "id": "wer_reports",
            "title": "Rapports d'erreurs",
            "detail": "Archives WER (Archive + Queue)",
            "paths": [
                os.path.join(programdata, "Microsoft", "Windows", "WER", "ReportArchive"),
                os.path.join(programdata, "Microsoft", "Windows", "WER", "ReportQueue"),
            ],
        },
    ]


def _path_stats(path: str, depth: int = 0) -> Tuple[int, int]:
    """Taille et nombre de fichiers d'une entrée, sans suivre les liens."""
    if depth > MAX_CACHE_DEPTH:
        return 0, 0
    try:
        info = os.lstat(path)
    except OSError:
        return 0, 0
    if stat.S_ISLNK(info.st_mode):
        return 0, 0
    if stat.S_ISREG(info.st_mode):
        return int(info.st_size), 1
    if not stat.S_ISDIR(info.st_mode):
        return 0, 0
    total = 0
    files = 0
    try:
        with os.scandir(path) as entries:
            for entry in entries:
                try:
                    if entry.is_symlink():
                        continue
                    if entry.is_dir(follow_symlinks=False):
                        child_bytes, child_files = _path_stats(entry.path, depth + 1)
                        total += child_bytes
                        files += child_files
                    elif entry.is_file(follow_symlinks=False):
                        total += int(entry.stat(follow_symlinks=False).st_size)
                        files += 1
                except OSError:
                    continue
    except OSError:
        return 0, 0
    return total, files


def _dir_entries(base: str) -> List[os.DirEntry]:
    try:
        with os.scandir(base) as entries:
            return list(entries)
    except OSError:
        return []


def scan_cache() -> Dict[str, Any]:
    targets: List[Dict[str, Any]] = []
    total_bytes = 0
    total_files = 0
    any_available = False
    for target in _cache_targets():
        size = 0
        files = 0
        accessible = False
        for base in target["paths"]:
            if not os.path.isdir(base):
                continue
            try:
                with os.scandir(base) as _probe:
                    pass
                accessible = True
            except OSError:
                continue
            for entry in _dir_entries(base):
                try:
                    if entry.is_symlink():
                        continue
                except OSError:
                    continue
                entry_bytes, entry_files = _path_stats(entry.path)
                size += entry_bytes
                files += entry_files
        any_available = any_available or accessible
        total_bytes += size
        total_files += files
        targets.append(
            {
                "id": target["id"],
                "title": target["title"],
                "detail": target["detail"],
                "bytes": size,
                "files": files,
                "available": accessible,
            }
        )
    return {
        "available": any_available,
        "targets": targets,
        "total_bytes": total_bytes,
        "total_files": total_files,
    }


def clean_cache(target_ids: Any = None, source: str = "api") -> Dict[str, Any]:
    known = {target["id"]: target for target in _cache_targets()}
    if target_ids is None:
        selected = list(known)
    elif isinstance(target_ids, list) and target_ids:
        selected = []
        for item in target_ids:
            if not isinstance(item, str) or item not in known:
                return {"ok": False, "error": "Cible de nettoyage inconnue."}
            if item not in selected:
                selected.append(item)
    else:
        return {"ok": False, "error": "Cible de nettoyage inconnue."}

    freed = 0
    deleted = 0
    skipped = 0
    with _CACHE_LOCK:
        for target_id in selected:
            for base in known[target_id]["paths"]:
                if not os.path.isdir(base):
                    continue
                real_base = os.path.realpath(base)
                prefix = real_base.rstrip(os.sep) + os.sep
                for entry in _dir_entries(base):
                    try:
                        if entry.is_symlink():
                            skipped += 1
                            continue
                        real_entry = os.path.realpath(entry.path)
                        if not real_entry.startswith(prefix):
                            skipped += 1
                            continue
                        if entry.is_dir(follow_symlinks=False):
                            entry_bytes, entry_files = _path_stats(entry.path)
                            shutil.rmtree(entry.path)
                            freed += entry_bytes
                            deleted += entry_files
                        elif entry.is_file(follow_symlinks=False):
                            size = int(entry.stat(follow_symlinks=False).st_size)
                            os.unlink(entry.path)
                            freed += size
                            deleted += 1
                    except OSError:
                        skipped += 1
                        continue
    result = scan_cache()
    result.update({"ok": True, "freed_bytes": freed, "deleted_files": deleted, "skipped": skipped})
    audit_log.record(
        source, "tweaks_cache_clean", f"{deleted} fichiers supprimés, {skipped} ignorés", after={"freed_bytes": freed}
    )
    return result


# -----------------------------------------------------------------------------
# Plantages récents (archives WER)
# -----------------------------------------------------------------------------
_CRASH_KINDS = ("AppCrash", "AppHang", "Critical", "LiveKernelEvent", "BlueScreen", "UnexpectedShutdown")
_CRASH_LABELS = {
    "Critical": "Erreur critique",
    "LiveKernelEvent": "Erreur noyau",
    "BlueScreen": "Écran bleu",
    "UnexpectedShutdown": "Arrêt inattendu",
}


def list_crashes(limit: int = 12) -> Dict[str, Any]:
    programdata = os.environ.get("ProgramData") or r"C:\ProgramData"
    roots = [
        os.path.join(programdata, "Microsoft", "Windows", "WER", "ReportArchive"),
        os.path.join(programdata, "Microsoft", "Windows", "WER", "ReportQueue"),
    ]
    safe_limit = max(1, min(int(limit or 12), 50))
    items: List[Dict[str, Any]] = []
    any_dir = False
    for root in roots:
        if not os.path.isdir(root):
            continue
        any_dir = True
        for entry in _dir_entries(root):
            name = entry.name
            kind = name.split("_", 1)[0]
            if kind not in _CRASH_KINDS:
                continue
            parts = name.split("_")
            if kind in ("AppCrash", "AppHang"):
                app = parts[1] if len(parts) >= 2 and parts[1] else name
            else:
                app = _CRASH_LABELS.get(kind, kind)
            try:
                timestamp = float(entry.stat(follow_symlinks=False).st_mtime)
            except OSError:
                timestamp = 0.0
            items.append(
                {
                    "app": app,
                    "kind": kind,
                    "timestamp": timestamp,
                    "time": time.strftime("%d/%m/%Y %H:%M", time.localtime(timestamp)) if timestamp else "",
                }
            )
    items.sort(key=lambda item: item["timestamp"], reverse=True)
    return {"available": any_dir, "items": items[:safe_limit]}


__all__ = [
    "SECTIONS",
    "SERVICES",
    "TWEAKS",
    "apply_display",
    "apply_tweak",
    "available",
    "clean_cache",
    "control_service",
    "display_status",
    "list_crashes",
    "restart_explorer",
    "restore_all",
    "restore_display",
    "revert_tweak",
    "scan_cache",
    "services_status",
    "snapshot",
]
