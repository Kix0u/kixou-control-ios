"""Scene store: validation, persistence and defaults (pure Python)."""

from __future__ import annotations

from core.scenes import SceneStore, normalize_actions, normalize_scene


def _store(tmp_path) -> SceneStore:
    return SceneStore(tmp_path / "scenes.json")


def test_defaults_are_available_before_first_write(tmp_path):
    scenes = _store(tmp_path).list()
    ids = [scene["id"] for scene in scenes]
    assert ids == ["gaming", "focus", "night", "eco-max"]
    assert all(scene["actions"] for scene in scenes)


def test_upsert_persists_and_normalizes(tmp_path):
    store = _store(tmp_path)
    scene = store.upsert(
        {
            "name": "  Stream  ",
            "icon": "dot.radiowaves.left.and.right",
            "color": "magenta",
            "actions": {
                "profile": "stock_gaming",
                "brightness": 240,
                "volume": -12,
                "night_mode": "off",
                "qos_cap": "10MBPS",
                "unknown": "ignored",
            },
        }
    )

    assert scene["id"] == "stream"
    assert scene["name"] == "Stream"
    assert scene["color"] == "cyan"
    assert scene["actions"]["profile"] == "STOCK_GAMING"
    assert scene["actions"]["brightness"] == 100
    assert scene["actions"]["volume"] == 0
    assert scene["actions"]["night_mode"] is False
    assert scene["actions"]["qos_cap"] == "10mbps"
    assert "unknown" not in scene["actions"]

    reopened = SceneStore(tmp_path / "scenes.json")
    assert [item["id"] for item in reopened.list()][-1] == "stream"


def test_update_by_id_keeps_builtin_flag(tmp_path):
    store = _store(tmp_path)
    scene = store.upsert({"id": "gaming", "name": "Gaming+"}, scene_id="gaming")
    assert scene["id"] == "gaming"
    assert scene["builtin"] is True
    assert store.get("gaming")["name"] == "Gaming+"


def test_delete_scene(tmp_path):
    store = _store(tmp_path)
    assert store.delete("focus") is True
    assert store.get("focus") is None
    assert store.delete("focus") is False


def test_invalid_payloads_are_rejected():
    for payload in ({}, {"name": ""}, {"name": "   "}, "nope"):
        try:
            normalize_scene(payload)
        except ValueError:
            continue
        raise AssertionError(f"payload accepted: {payload!r}")


def test_normalize_actions_accepts_supreme_eco():
    assert normalize_actions({"profile": "supreme_eco"}) == {"profile": "SUPREME_ECO"}


def test_normalize_actions_accepts_supreme_eco():
    assert normalize_actions({"profile": "supreme_eco"}) == {"profile": "SUPREME_ECO"}


def test_normalize_actions_drops_bad_values():
    assert normalize_actions({"profile": "TURBO", "qos_cap": "gigabit"}) == {}
    assert normalize_actions(None) == {}
    assert normalize_actions({"night_mode": "yes", "screen_on": 0}) == {
        "night_mode": True,
        "screen_on": False,
    }
