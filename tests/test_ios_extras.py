"""Backend helpers added for the iOS feature batch.

Covers token rotation, scene reordering, dropzone rename and the route
contracts the Swift client now relies on.
"""

from __future__ import annotations

import pytest

pytest.importorskip("psutil", reason="runtime dependency, not installed in the Linux job")

import core.auth as auth
from core.file_dropzone import FileDropzone
from core.scenes import SceneStore


def test_rotate_token_revokes_the_previous_secret(tmp_path, monkeypatch):
    token_file = tmp_path / "auth_token.txt"
    token_file.write_text("old-token\n", encoding="utf-8")
    monkeypatch.setattr(auth, "TOKEN_FILE", token_file)
    monkeypatch.setattr(auth, "_cached_token", "old-token")
    monkeypatch.setattr(auth, "_cached_fingerprint", None)

    rotated = auth.rotate_token()

    assert rotated != "old-token"
    assert token_file.read_text(encoding="utf-8").strip() == rotated
    assert auth.matches(rotated) is True
    assert auth.matches("old-token") is False


def test_scene_reorder_keeps_unknown_scenes_at_the_end(tmp_path):
    store = SceneStore(tmp_path / "scenes.json")

    scenes = store.reorder(["night", "gaming", "does-not-exist"])

    assert [scene["id"] for scene in scenes] == ["night", "gaming", "focus", "eco-max"]
    assert [scene["id"] for scene in store.list()] == ["night", "gaming", "focus", "eco-max"]


def test_dropzone_rename_moves_the_file(tmp_path):
    dropzone = FileDropzone(tmp_path / "drop")
    dropzone.ensure_storage()
    (dropzone.target_dir / "old.txt").write_text("payload", encoding="utf-8")

    renamed = dropzone.rename_file("old.txt", "new.txt")

    assert renamed == "new.txt"
    assert not (dropzone.target_dir / "old.txt").exists()
    assert (dropzone.target_dir / "new.txt").read_text(encoding="utf-8") == "payload"


def test_dropzone_rename_refuses_traversal_and_collisions(tmp_path):
    dropzone = FileDropzone(tmp_path / "drop")
    dropzone.ensure_storage()
    (dropzone.target_dir / "a.txt").write_text("a", encoding="utf-8")
    (dropzone.target_dir / "b.txt").write_text("b", encoding="utf-8")

    assert dropzone.rename_file("../outside.txt", "x.txt") is None
    assert dropzone.rename_file("a.txt", "b.txt") is None
    assert dropzone.rename_file("a.txt", "../escape.txt") is None


def test_new_ios_routes_target_the_real_handlers():
    import pytest

    pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")

    from ui.web_dashboard import app

    def route(path: str, method: str):
        for candidate in app.routes:
            if getattr(candidate, "path", "") == path and method in getattr(candidate, "methods", set()):
                return candidate
        return None

    assert route("/api/auth/rotate", "POST").endpoint.__name__ == "auth_rotate"
    assert route("/api/network/speedtest", "GET").endpoint.__name__ == "network_speedtest_download"
    assert route("/api/network/speedtest", "POST").endpoint.__name__ == "network_speedtest_upload"
    assert route("/api/scenes/reorder", "POST").endpoint.__name__ == "reorder_scenes"
    assert route("/api/dropzone/rename", "POST").endpoint.__name__ == "rename_dropzone_file"
    assert route("/api/peripherals/rgb-color", "POST").endpoint.__name__ == "set_rgb_color"
    assert route("/api/peripherals/power-button-action", "POST").endpoint.__name__ == "set_power_button_action"


def test_peripheral_helpers_reject_invalid_input():
    from core.peripheral_manager import PeripheralManager

    manager = PeripheralManager()
    assert manager.set_rgb_color("not-a-colour") is False
    assert manager.set_power_button_action("explode") is False
