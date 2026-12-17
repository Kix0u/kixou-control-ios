"""Tests des réglages réversibles du PC (``core.pc_tweaks``).

Le registre Windows, l'écran et ``sc.exe`` sont remplacés par des doublures :
aucun test ne touche la machine réelle. Les tests HTTP vérifient le contrat
des routes, l'authentification et la validation.
"""

from __future__ import annotations

import os

import pytest

from core import audit_log
from core import pc_tweaks as pt


@pytest.fixture
def fake_reg(monkeypatch):
    """Registre en mémoire : ``(ruche, clé, nom) -> (donnée, type)``."""
    store = {}

    def read(value):
        return store.get((value.hive, value.subkey, value.name))

    def write(value, data, kind):
        store[(value.hive, value.subkey, value.name)] = (data, kind)

    def delete(value):
        store.pop((value.hive, value.subkey, value.name), None)

    monkeypatch.setattr(pt, "winreg", object())
    monkeypatch.setattr(pt, "_read_reg", read)
    monkeypatch.setattr(pt, "_write_reg", write)
    monkeypatch.setattr(pt, "_delete_reg", delete)
    return store


def _key(tweak_id: str, name: str):
    tweak = pt.TWEAKS_BY_ID[tweak_id]
    for value in pt._tweak_values(tweak):
        if value.name == name:
            return (value.hive, value.subkey, value.name)
    raise AssertionError(f"{name} absent de {tweak_id}")


def test_catalog_is_consistent():
    ids = [tweak.id for tweak in pt.TWEAKS]
    assert len(ids) == len(set(ids))
    section_ids = {section["id"] for section in pt.SECTIONS}
    for tweak in pt.TWEAKS:
        assert tweak.section in section_ids
        assert tweak.kind in ("toggle", "choice", "text")
        assert tweak.title and tweak.detail
        if tweak.kind == "choice":
            option_ids = [option[0] for option in tweak.options]
            assert [option_id for option_id, _ in tweak.mapping] == option_ids
        if tweak.kind == "text":
            assert 0 < tweak.max_length <= pt.MAX_TEXT_LENGTH
        if tweak.kind == "toggle":
            assert tweak.primary is not None and tweak.on_value != tweak.off_value
    assert len(pt.SERVICES) == 34
    assert len({service.name for service in pt.SERVICES}) == 34


def test_toggle_apply_and_revert_restores_missing_values(fake_reg):
    assert pt.snapshot()["modified_count"] == 0
    assert pt.snapshot()["tweaks"][0]["value"] is False

    result = pt.apply_tweak("dark_mode", True)
    assert result["ok"] is True
    assert fake_reg[_key("dark_mode", "AppsUseLightTheme")] == (0, "dword")
    assert fake_reg[_key("dark_mode", "SystemUsesLightTheme")] == (0, "dword")
    snap = result["snapshot"]
    assert snap["tweaks"][0]["value"] is True
    assert snap["modified_count"] == 1
    assert snap["backup_count"] == 2

    reverted = pt.revert_tweak("dark_mode")
    assert reverted["ok"] is True
    assert fake_reg == {}
    assert reverted["snapshot"]["modified_count"] == 0
    assert reverted["snapshot"]["has_backup"] is False


def test_toggle_revert_restores_original_values(fake_reg):
    fake_reg[_key("transparency", "EnableTransparency")] = (1, "dword")
    assert pt.apply_tweak("transparency", False)["ok"] is True
    assert fake_reg[_key("transparency", "EnableTransparency")] == (0, "dword")
    assert pt.revert_tweak("transparency")["ok"] is True
    assert fake_reg[_key("transparency", "EnableTransparency")] == (1, "dword")


def test_choice_values_and_revert(fake_reg):
    fake_reg[_key("anim_speed", "MenuShowDelay")] = ("400", "sz")
    fake_reg[_key("anim_speed", "MinAnimate")] = ("1", "sz")
    fake_reg[_key("anim_speed", "TaskbarAnimations")] = (1, "dword")
    snap = pt.snapshot()
    anim = next(item for item in snap["tweaks"] if item["id"] == "anim_speed")
    assert anim["value"] == "normal"
    assert [option["id"] for option in anim["options"]] == ["instant", "rapide", "normal"]

    result = pt.apply_tweak("anim_speed", "instant")
    assert result["ok"] is True
    assert fake_reg[_key("anim_speed", "MenuShowDelay")] == ("0", "sz")
    assert fake_reg[_key("anim_speed", "MinAnimate")] == ("0", "sz")
    assert fake_reg[_key("anim_speed", "TaskbarAnimations")] == (0, "dword")
    anim = next(item for item in result["snapshot"]["tweaks"] if item["id"] == "anim_speed")
    assert anim["value"] == "instant" and anim["modified"] is True

    reverted = pt.revert_tweak("anim_speed")
    assert reverted["ok"] is True
    assert fake_reg[_key("anim_speed", "MenuShowDelay")] == ("400", "sz")
    assert fake_reg[_key("anim_speed", "TaskbarAnimations")] == (1, "dword")


def test_text_tweak_trims_writes_caption_and_rejects_junk(fake_reg):
    result = pt.apply_tweak("lock_footnote", "  PC éco — verrouille en partant.  ")
    assert result["ok"] is True
    assert fake_reg[_key("lock_footnote", "legalnoticetext")] == ("PC éco — verrouille en partant.", "sz")
    assert fake_reg[_key("lock_footnote", "legalnoticecaption")] == ("Kixou Control", "sz")
    note = next(item for item in result["snapshot"]["tweaks"] if item["id"] == "lock_footnote")
    assert note["value"] == "PC éco — verrouille en partant."
    assert "max_length" in note and "placeholder" in note

    # Empty text removes both values.
    cleared = pt.apply_tweak("lock_footnote", "   ")
    assert cleared["ok"] is True
    assert _key("lock_footnote", "legalnoticetext") not in fake_reg
    assert _key("lock_footnote", "legalnoticecaption") not in fake_reg

    for bad in ("x" * (pt.MAX_TEXT_LENGTH + 1), "a\nb", 42, None):
        outcome = pt.apply_tweak("lock_footnote", bad)
        assert outcome["ok"] is False
        assert outcome["error"]

    # Revert restores the original (absent) values.
    assert pt.revert_tweak("lock_footnote")["ok"] is True
    assert fake_reg == {}


def test_invalid_inputs_never_write(fake_reg):
    assert pt.apply_tweak("does_not_exist", True)["error"] == "Réglage inconnu."
    assert pt.apply_tweak("dark_mode", "yes")["ok"] is False
    assert pt.apply_tweak("anim_speed", "turbo")["ok"] is False
    assert pt.apply_tweak(None, True)["ok"] is False
    assert pt.revert_tweak("nope")["ok"] is False
    assert fake_reg == {}
    assert pt.snapshot()["has_backup"] is False


def test_partial_write_failure_rolls_back(fake_reg, monkeypatch):
    fake_reg[_key("dark_mode", "AppsUseLightTheme")] = (1, "dword")
    fake_reg[_key("dark_mode", "SystemUsesLightTheme")] = (1, "dword")
    calls = {"count": 0}
    real_write = pt._write_reg

    def flaky_write(value, data, kind):
        calls["count"] += 1
        if calls["count"] == 2:
            raise PermissionError("denied")
        real_write(value, data, kind)

    monkeypatch.setattr(pt, "_write_reg", flaky_write)
    result = pt.apply_tweak("dark_mode", True)

    assert result["ok"] is False
    assert "administrateur" in result["error"]
    assert fake_reg[_key("dark_mode", "AppsUseLightTheme")] == (1, "dword")
    assert fake_reg[_key("dark_mode", "SystemUsesLightTheme")] == (1, "dword")
    snap = pt.snapshot()
    assert snap["modified_count"] == 0
    assert snap["backup_count"] == 0


def test_restore_all_clears_everything_and_writes_audit(fake_reg):
    fake_reg[_key("taskbar_seconds", "ShowSecondsInSystemClock")] = (0, "dword")
    assert pt.apply_tweak("dark_mode", True)["ok"] is True
    assert pt.apply_tweak("taskbar_seconds", True)["ok"] is True
    assert pt.apply_tweak("anim_speed", "rapide")["ok"] is True

    result = pt.restore_all()
    assert result["ok"] is True
    # dark_mode and anim_speed values did not exist before: restore deletes them.
    assert _key("dark_mode", "AppsUseLightTheme") not in fake_reg
    assert _key("dark_mode", "SystemUsesLightTheme") not in fake_reg
    # taskbar_seconds existed at 0 before: restore writes 0 back.
    assert fake_reg[_key("taskbar_seconds", "ShowSecondsInSystemClock")] == (0, "dword")
    assert _key("anim_speed", "MenuShowDelay") not in fake_reg
    snap = result["snapshot"]
    assert snap["modified_count"] == 0 and snap["backup_count"] == 0
    actions = [entry["action"] for entry in audit_log.entries(20)]
    assert "tweak_apply" in actions and "tweak_restore" in actions


def test_snapshot_shape_and_unavailable_registry(monkeypatch):
    snap = pt.snapshot()
    assert {
        "available",
        "sections",
        "tweaks",
        "modified_count",
        "backup_count",
        "has_backup",
        "needs_explorer_restart",
        "explorer_restart_available",
        "admin_hint",
    } <= set(snap)
    assert len(snap["tweaks"]) == len(pt.TWEAKS)

    monkeypatch.setattr(pt, "winreg", None)
    assert pt.available() is False
    assert pt.apply_tweak("dark_mode", True)["ok"] is False
    assert pt.revert_tweak("dark_mode")["ok"] is False
    assert pt.restore_all()["ok"] is False
    off = pt.snapshot()
    assert off["available"] is False
    assert all(item["value"] is None for item in off["tweaks"])


def test_services_allowlist_and_control(monkeypatch):
    state = {"SysMain": "running", "Fax": "stopped"}
    commands = []

    monkeypatch.setattr(pt, "WINDOWS", True)
    monkeypatch.setattr(pt, "_service_status", lambda name: state.get(name, "unknown"))

    def fake_run(command, **kwargs):
        commands.append(command)
        if command[:2] == ["sc.exe", "stop"] and command[2] == "SysMain":
            state["SysMain"] = "stopped"
        if command[:2] == ["sc.exe", "start"] and command[2] == "Fax":
            state["Fax"] = "running"

        class Result:
            returncode = 0
            stdout = ""
            stderr = ""

        return Result()

    monkeypatch.setattr(pt.subprocess, "run", fake_run)

    listing = pt.services_status()
    assert listing["available"] is True
    assert len(listing["services"]) == 34
    sysmain = next(item for item in listing["services"] if item["name"] == "SysMain")
    assert sysmain["running"] is True and sysmain["title"] == "SysMain"

    assert pt.control_service("notepad", "stop")["error"] == "Service inconnu."
    assert pt.control_service("SysMain", "explode")["ok"] is False

    stopped = pt.control_service("SysMain", "stop")
    assert stopped["ok"] is True
    assert commands[-1] == ["sc.exe", "stop", "SysMain"]

    started = pt.control_service("Fax", "start")
    assert started["ok"] is True
    assert commands[-1] == ["sc.exe", "start", "Fax"]

    # Already in the requested state: no new sc.exe call.
    before = len(commands)
    assert pt.control_service("SysMain", "stop")["ok"] is True
    assert len(commands) == before


def test_cache_scan_and_clean_stay_inside_targets(tmp_path, monkeypatch):
    target = tmp_path / "temp_user"
    other = tmp_path / "other"
    (target / "sub").mkdir(parents=True)
    other.mkdir()
    (target / "a.tmp").write_bytes(b"12345")
    (target / "sub" / "b.tmp").write_bytes(b"1234567")
    (other / "keep.txt").write_bytes(b"keep")

    monkeypatch.setattr(
        pt,
        "_cache_targets",
        lambda: [
            {"id": "user_temp", "title": "Temp", "detail": "d", "paths": [str(target)]},
            {"id": "other", "title": "Autre", "detail": "d", "paths": [str(other)]},
        ],
    )

    scan = pt.scan_cache()
    assert scan["total_files"] == 3
    assert scan["total_bytes"] == 16
    by_id = {item["id"]: item for item in scan["targets"]}
    assert by_id["user_temp"]["bytes"] == 12 and by_id["user_temp"]["files"] == 2

    assert pt.clean_cache(["nope"])["ok"] is False
    assert pt.clean_cache([])["ok"] is False
    assert pt.clean_cache("user_temp")["ok"] is False

    cleaned = pt.clean_cache(["user_temp"])
    assert cleaned["ok"] is True
    assert cleaned["deleted_files"] == 2
    assert cleaned["freed_bytes"] == 12
    assert not (target / "a.tmp").exists()
    assert not (target / "sub").exists()
    assert target.exists(), "the target folder itself must stay"
    assert (other / "keep.txt").exists()
    assert cleaned["total_files"] == 1


def test_cache_skips_symlinks(tmp_path, monkeypatch):
    target = tmp_path / "temp"
    outside = tmp_path / "outside"
    target.mkdir()
    outside.mkdir()
    secret = outside / "secret.txt"
    secret.write_text("do not delete", encoding="utf-8")
    try:
        os.symlink(outside, target / "link", target_is_directory=True)
    except (OSError, NotImplementedError):
        pytest.skip("symlinks need privileges on this Windows session")
    monkeypatch.setattr(
        pt,
        "_cache_targets",
        lambda: [{"id": "user_temp", "title": "Temp", "detail": "d", "paths": [str(target)]}],
    )
    result = pt.clean_cache(["user_temp"])
    assert result["ok"] is True
    assert result["skipped"] == 1
    assert secret.exists()


def test_crashes_parse_wer_archive(tmp_path, monkeypatch):
    archive = tmp_path / "Microsoft" / "Windows" / "WER" / "ReportArchive"
    for name in (
        "AppCrash_alpha.exe_abc_123",
        "AppHang_beta.exe_abc_123",
        "Critical_10.0.26100_abc",
        "NotACrash_ignore_me",
    ):
        (archive / name).mkdir(parents=True)
    monkeypatch.setenv("ProgramData", str(tmp_path))

    result = pt.list_crashes(10)
    assert result["available"] is True
    apps = [item["app"] for item in result["items"]]
    assert "alpha.exe" in apps and "beta.exe" in apps
    assert "Erreur critique" in apps
    assert "NotACrash" not in apps
    assert result["items"][0]["timestamp"] >= result["items"][-1]["timestamp"]


def test_display_apply_validation_save_and_restore(fake_reg, monkeypatch):
    modes = [
        {"width": 1280, "height": 720, "refresh": 60},
        {"width": 1920, "height": 1080, "refresh": 75},
        {"width": 2560, "height": 1440, "refresh": 120},
    ]
    current = {"width": 1920, "height": 1080, "refresh": 75}
    applied = []

    monkeypatch.setattr(pt, "WINDOWS", True)
    monkeypatch.setattr(pt, "_current_mode", lambda: dict(current))
    monkeypatch.setattr(pt, "_available_modes", lambda: list(modes))

    def fake_apply(mode):
        applied.append(dict(mode))
        current.update(mode)
        return True, ""

    monkeypatch.setattr(pt, "_apply_mode", fake_apply)

    status = pt.display_status()
    assert status["available"] is True
    assert status["modified"] is False
    assert len(status["modes"]) == 3

    assert pt.apply_display(100, 100)["ok"] is False
    assert pt.apply_display(1024, 768)["ok"] is False
    assert pt.apply_display(1280, 720, 999)["ok"] is False
    assert pt.apply_display("wide", 720)["ok"] is False

    result = pt.apply_display(1280, 720)
    assert result["ok"] is True
    assert result["display"]["current"] == {"width": 1280, "height": 720, "refresh": 60}
    assert result["display"]["original"] == {"width": 1920, "height": 1080, "refresh": 75}
    assert result["display"]["modified"] is True

    restored = pt.restore_display()
    assert restored["ok"] is True
    assert restored["display"]["current"] == {"width": 1920, "height": 1080, "refresh": 75}
    assert restored["display"]["modified"] is False
    assert pt.restore_display()["ok"] is False


def test_explorer_restart_runs_fixed_commands(monkeypatch):
    calls = []

    monkeypatch.setattr(pt, "WINDOWS", True)
    monkeypatch.setattr(pt.subprocess, "run", lambda command, **kwargs: calls.append(command))
    monkeypatch.setattr(pt.subprocess, "Popen", lambda command, **kwargs: calls.append(command))
    monkeypatch.setattr(pt.time, "sleep", lambda seconds: None)

    result = pt.restart_explorer()
    assert result["ok"] is True
    assert calls[0][:3] == ["taskkill", "/f", "/im"]
    assert calls[1][:4] == ["cmd", "/c", "start", ""]


def test_tweak_routes_contract():
    pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")
    from ui.web_dashboard import app

    def route(path: str, method: str):
        for candidate in app.routes:
            if getattr(candidate, "path", "") == path and method in getattr(candidate, "methods", set()):
                return candidate
        return None

    expected = {
        ("/api/tweaks", "GET"): "get_tweaks",
        ("/api/tweaks/apply", "POST"): "apply_tweak",
        ("/api/tweaks/revert", "POST"): "revert_tweak",
        ("/api/tweaks/restore", "POST"): "restore_tweaks",
        ("/api/tweaks/restart-explorer", "POST"): "restart_tweak_explorer",
        ("/api/tweaks/display", "GET"): "get_tweak_display",
        ("/api/tweaks/display", "POST"): "set_tweak_display",
        ("/api/tweaks/display/restore", "POST"): "restore_tweak_display",
        ("/api/tweaks/services", "GET"): "get_tweak_services",
        ("/api/tweaks/services/{name}", "POST"): "control_tweak_service",
        ("/api/tweaks/cache", "GET"): "get_tweak_cache",
        ("/api/tweaks/cache/clean", "POST"): "clean_tweak_cache",
        ("/api/tweaks/crashes", "GET"): "get_tweak_crashes",
    }
    for (path, method), handler in expected.items():
        found = route(path, method)
        assert found is not None, f"{method} {path} absent"
        assert found.endpoint.__name__ == handler
    assert route("/api/tweaks", "POST") is None


def test_tweaks_http_auth_validation_and_schema(monkeypatch):
    pytest.importorskip("ui.web_dashboard", reason="Windows-only backend dependencies")
    from fastapi.testclient import TestClient

    from core import auth as kixou_auth
    from ui.web_dashboard import app

    monkeypatch.setattr(kixou_auth, "matches", lambda candidate: candidate == "test-token")
    monkeypatch.setattr(kixou_auth, "is_rate_limited", lambda client: False)
    client = TestClient(app)

    assert client.get("/api/tweaks").status_code == 401
    assert client.post("/api/tweaks/apply", json={"id": "dark_mode", "value": True}).status_code == 401
    assert client.post("/api/tweaks/display", json={"width": 1280, "height": 720}).status_code == 401

    client.cookies.set(kixou_auth.COOKIE_NAME, "test-token")
    cross = client.post(
        "/api/tweaks/apply",
        json={"id": "dark_mode", "value": True},
        headers={"Origin": "http://evil.example", "Sec-Fetch-Site": "cross-site"},
    )
    assert cross.status_code == 403
    client.cookies.clear()

    headers = {kixou_auth.HEADER_NAME: "test-token"}
    snap = {"available": True, "sections": [], "tweaks": [], "modified_count": 0}
    monkeypatch.setattr(pt, "snapshot", lambda: snap)
    assert client.get("/api/tweaks", headers=headers).json() == snap

    # Invalid body shapes are rejected by pydantic before reaching the engine.
    assert client.post("/api/tweaks/apply", json={"id": "dark_mode"}, headers=headers).status_code == 422
    assert client.post("/api/tweaks/apply", json={"value": True}, headers=headers).status_code == 422
    assert client.post("/api/tweaks/display", json={"width": "wide", "height": 720}, headers=headers).status_code == 422
    assert client.post("/api/tweaks/services/SysMain", json={}, headers=headers).status_code == 422

    captured = {}

    def fake_apply(tweak_id, value, source="api"):
        captured["apply"] = (tweak_id, value, source)
        return {"ok": True, "snapshot": snap}

    def fake_apply_display(width, height, refresh=None, source="api"):
        captured["display"] = (width, height, refresh)
        return {"ok": True, "display": {"available": True, "current": {"width": width, "height": height}}}

    def fake_control(name, action, source="api"):
        captured["service"] = (name, action)
        return {"ok": True, "available": True, "services": []}

    monkeypatch.setattr(pt, "apply_tweak", fake_apply)
    monkeypatch.setattr(pt, "apply_display", fake_apply_display)
    monkeypatch.setattr(pt, "control_service", fake_control)

    ok = client.post("/api/tweaks/apply", json={"id": "dark_mode", "value": True}, headers=headers)
    assert ok.status_code == 200 and ok.json() == snap
    assert captured["apply"] == ("dark_mode", True, "api")

    shown = client.post("/api/tweaks/display", json={"width": 1280, "height": 720}, headers=headers)
    assert shown.status_code == 200 and shown.json()["current"]["width"] == 1280
    assert captured["display"] == (1280, 720, None)

    service = client.post("/api/tweaks/services/SysMain", json={"action": "stop"}, headers=headers)
    assert service.status_code == 200
    assert captured["service"] == ("SysMain", "stop")

    monkeypatch.setattr(pt, "apply_tweak", lambda *args, **kwargs: {"ok": False, "error": "Registre refusé."})
    refused = client.post("/api/tweaks/apply", json={"id": "dark_mode", "value": True}, headers=headers)
    assert refused.status_code == 400
    assert refused.json() == {"error": "Registre refusé."}

    monkeypatch.setattr(
        pt, "control_service", lambda *args, **kwargs: {"ok": False, "error": "Refusé.", "services": []}
    )
    denied = client.post("/api/tweaks/services/SysMain", json={"action": "stop"}, headers=headers)
    assert denied.status_code == 400 and denied.json()["error"] == "Refusé."

    monkeypatch.setattr(pt, "clean_cache", lambda targets, source="api": {"ok": False, "error": "Cible inconnue."})
    bad_clean = client.post("/api/tweaks/cache/clean", json={"targets": ["nope"]}, headers=headers)
    assert bad_clean.status_code == 400
