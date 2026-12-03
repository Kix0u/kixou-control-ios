"""
Kixou Control Center - One-tap scenes (macros).

A scene bundles the actions a user repeats all the time ("Gaming", "Nuit",
"Éco max") into a single button.  The store only validates and persists the
document; the hardware side lives in ``ui.web_dashboard`` because that is where
every engine (CPU/GPU, night scheduler, peripherals, QoS) is wired together.

The file is kept separate from ``kixou_state.json`` so a scene edit can never
corrupt the shared runtime state, and so the format can evolve on its own.
"""

from __future__ import annotations

import logging
import re
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

from core.state_store import JsonStateStore, get_state_store

logger = logging.getLogger("Kixou.Scenes")

BASE_DIR = Path(__file__).resolve().parent.parent
SCENES_FILE = BASE_DIR / "scenes.json"

PROFILES = ("SUPREME_ECO", "ULTRA_ECO", "LIGHT_ECO", "STOCK_GAMING")
QOS_CAPS = ("uncapped", "10mbps", "5mbps", "1mbps", "100kbps")
COLORS = ("cyan", "green", "orange", "purple", "red", "yellow", "blue")
MAX_SCENES = 24
MAX_NAME = 40

# Every accepted action, with its validator. ``None`` means "leave untouched",
# which lets a scene only override what it cares about.
ACTION_KEYS = (
    "profile",
    "night_mode",
    "screen_on",
    "brightness",
    "volume",
    "rgb_blackout",
    "chassis_led_off",
    "power_button_lock",
    "audio_mute",
    "bluetooth_off",
    "webcam_off",
    "qos_cap",
    "qos_vip",
    "pause_updates",
)

DEFAULT_SCENES: List[Dict[str, Any]] = [
    {
        "id": "gaming",
        "name": "Gaming",
        "icon": "gamecontroller.fill",
        "color": "orange",
        "builtin": True,
        "actions": {
            "profile": "STOCK_GAMING",
            "night_mode": False,
            "screen_on": True,
            "brightness": 100,
            "volume": 70,
            "rgb_blackout": False,
            "chassis_led_off": False,
            "power_button_lock": False,
            "audio_mute": False,
            "bluetooth_off": False,
            "webcam_off": False,
            "qos_cap": "uncapped",
            "qos_vip": True,
            "pause_updates": False,
        },
    },
    {
        "id": "focus",
        "name": "Focus",
        "icon": "brain.head.profile",
        "color": "cyan",
        "builtin": True,
        "actions": {
            "profile": "LIGHT_ECO",
            "night_mode": False,
            "screen_on": True,
            "brightness": 70,
            "volume": 35,
            "rgb_blackout": True,
            "chassis_led_off": True,
            "power_button_lock": False,
            "audio_mute": False,
            "bluetooth_off": True,
            "webcam_off": True,
            "qos_cap": "10mbps",
            "qos_vip": True,
            "pause_updates": True,
        },
    },
    {
        "id": "night",
        "name": "Nuit",
        "icon": "moon.stars.fill",
        "color": "purple",
        "builtin": True,
        "actions": {
            "profile": "ULTRA_ECO",
            "night_mode": True,
            "screen_on": False,
            "brightness": 10,
            "volume": 10,
            "rgb_blackout": True,
            "chassis_led_off": True,
            "power_button_lock": True,
            "audio_mute": True,
            "bluetooth_off": True,
            "webcam_off": True,
            "qos_cap": "5mbps",
            "qos_vip": True,
            "pause_updates": True,
        },
    },
    {
        "id": "eco-max",
        "name": "Éco max",
        "icon": "leaf.fill",
        "color": "green",
        "builtin": True,
        "actions": {
            "profile": "ULTRA_ECO",
            "night_mode": True,
            "screen_on": False,
            "brightness": 5,
            "volume": 0,
            "rgb_blackout": True,
            "chassis_led_off": True,
            "power_button_lock": True,
            "audio_mute": True,
            "bluetooth_off": True,
            "webcam_off": True,
            "qos_cap": "1mbps",
            "qos_vip": True,
            "pause_updates": True,
        },
    },
]


def _slug(value: str) -> str:
    cleaned = re.sub(r"[^a-z0-9]+", "-", (value or "").strip().lower())
    return cleaned.strip("-")[:MAX_NAME] or "scene"


def _as_bool(value: Any) -> Optional[bool]:
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in ("1", "true", "on", "yes"):
            return True
        if lowered in ("0", "false", "off", "no"):
            return False
    return None


def _as_int(value: Any, low: int, high: int) -> Optional[int]:
    if isinstance(value, bool) or value is None:
        return None
    try:
        number = int(round(float(value)))
    except (TypeError, ValueError):
        return None
    return max(low, min(high, number))


def normalize_actions(raw: Any) -> Dict[str, Any]:
    """Keep known keys only, coerce types and drop invalid values."""
    if not isinstance(raw, dict):
        return {}
    actions: Dict[str, Any] = {}

    profile = raw.get("profile")
    if isinstance(profile, str) and profile.strip().upper() in PROFILES:
        actions["profile"] = profile.strip().upper()

    for key in (
        "night_mode",
        "screen_on",
        "rgb_blackout",
        "chassis_led_off",
        "power_button_lock",
        "audio_mute",
        "bluetooth_off",
        "webcam_off",
        "qos_vip",
        "pause_updates",
    ):
        value = _as_bool(raw.get(key))
        if value is not None:
            actions[key] = value

    for key in ("brightness", "volume"):
        value = _as_int(raw.get(key), 0, 100)
        if value is not None:
            actions[key] = value

    cap = raw.get("qos_cap")
    if isinstance(cap, str) and cap.strip().lower() in QOS_CAPS:
        actions["qos_cap"] = cap.strip().lower()

    return actions


def normalize_scene(raw: Any, existing_id: Optional[str] = None) -> Dict[str, Any]:
    """Build a clean scene document from an untrusted payload."""
    if not isinstance(raw, dict):
        raise ValueError("Scène invalide.")
    name = str(raw.get("name") or "").strip()
    if not name:
        raise ValueError("Le nom de la scène est requis.")
    if len(name) > MAX_NAME:
        name = name[:MAX_NAME].rstrip()

    scene_id = str(raw.get("id") or existing_id or _slug(name)).strip().lower()
    scene_id = _slug(scene_id)

    icon = str(raw.get("icon") or "sparkles").strip()
    if not icon or len(icon) > 60:
        icon = "sparkles"

    color = str(raw.get("color") or "cyan").strip().lower()
    if color not in COLORS:
        color = "cyan"

    return {
        "id": scene_id,
        "name": name,
        "icon": icon,
        "color": color,
        "builtin": bool(raw.get("builtin", False)),
        "actions": normalize_actions(raw.get("actions")),
    }


class SceneStore:
    """Thread-safe scene list persisted in its own JSON document."""

    def __init__(self, path: Optional[Path] = None):
        self.path = Path(path or SCENES_FILE)
        self._store: JsonStateStore = get_state_store(self.path)

    def _read(self) -> List[Dict[str, Any]]:
        data = self._store.load()
        raw = data.get("scenes")
        if not isinstance(raw, list):
            return [dict(scene) for scene in DEFAULT_SCENES]
        scenes: List[Dict[str, Any]] = []
        for item in raw:
            try:
                scenes.append(normalize_scene(item))
            except ValueError:
                continue
        return scenes

    def _write(self, scenes: List[Dict[str, Any]]) -> None:
        self._store.save({"scenes": scenes, "updated_at": time.time()})

    def list(self) -> List[Dict[str, Any]]:
        return self._read()

    def get(self, scene_id: str) -> Optional[Dict[str, Any]]:
        wanted = _slug(scene_id)
        for scene in self._read():
            if scene["id"] == wanted:
                return scene
        return None

    def upsert(self, raw: Any, scene_id: Optional[str] = None) -> Dict[str, Any]:
        scene = normalize_scene(raw, existing_id=scene_id)
        scenes = self._read()
        for index, current in enumerate(scenes):
            if current["id"] == scene["id"]:
                scene["builtin"] = current.get("builtin", False)
                scenes[index] = scene
                self._write(scenes)
                return scene
        if len(scenes) >= MAX_SCENES:
            raise ValueError(f"Maximum {MAX_SCENES} scènes.")
        scenes.append(scene)
        self._write(scenes)
        return scene

    def reorder(self, ids: List[str]) -> List[Dict[str, Any]]:
        """Persist a new display order, ignoring unknown ids and appending the rest."""
        wanted = [_slug(scene_id) for scene_id in ids]
        scenes = self._read()
        by_id = {scene["id"]: scene for scene in scenes}
        ordered: List[Dict[str, Any]] = []
        seen: set[str] = set()
        for scene_id in wanted:
            scene = by_id.get(scene_id)
            if scene is not None and scene_id not in seen:
                ordered.append(scene)
                seen.add(scene_id)
        ordered.extend(scene for scene in scenes if scene["id"] not in seen)
        self._write(ordered)
        return ordered

    def delete(self, scene_id: str) -> bool:
        wanted = _slug(scene_id)
        scenes = self._read()
        kept = [scene for scene in scenes if scene["id"] != wanted]
        if len(kept) == len(scenes):
            return False
        self._write(kept)
        return True


scene_store = SceneStore()
