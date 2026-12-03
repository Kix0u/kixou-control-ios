"""Tests for the full configuration backup/restore bundle."""

from __future__ import annotations

import json

import pytest

from core import config_bundle


def _sanitizer(data):
    clean = {
        key: value for key, value in data.items() if key in ("boot_mode", "hard_lock_screen", "last_saved_timestamp")
    }
    if not clean:
        return None, "Aucun champ de configuration reconnu"
    return clean, None


@pytest.fixture()
def bundle_dir(tmp_path, monkeypatch):
    monkeypatch.setattr(config_bundle, "BASE_DIR", tmp_path)
    return tmp_path


def _write(path, data):
    path.write_text(json.dumps(data), encoding="utf-8")


def test_export_covers_every_store_and_can_redact_secrets(bundle_dir):
    _write(bundle_dir / "state_backup.json", {"boot_mode": "STOCK_RESTORE"})
    _write(bundle_dir / "scenes.json", {"scenes": [{"id": "gaming", "name": "Gaming"}]})
    _write(bundle_dir / "boot_profile.json", {"profile": "LIGHT_ECO"})
    _write(
        bundle_dir / "alerts_config.json",
        {"enabled": True, "telegram_token": "secret-token", "discord_webhook": ""},
    )

    full = config_bundle.export_bundle(include_secrets=True)
    assert full["kind"] == config_bundle.BUNDLE_KIND
    assert full["version"] == config_bundle.BUNDLE_VERSION
    assert full["secrets_included"] is True
    assert set(full["files"]) == {
        "state_backup",
        "scenes",
        "boot_profile",
        "alerts",
    }
    assert full["files"]["alerts"]["telegram_token"] == "secret-token"

    redacted = config_bundle.export_bundle(include_secrets=False)
    assert redacted["secrets_included"] is False
    assert redacted["files"]["alerts"]["telegram_token"] == ""


def test_missing_files_are_omitted_not_created(bundle_dir):
    bundle = config_bundle.export_bundle()
    assert bundle["files"] == {}


def test_validate_rejects_future_versions(bundle_dir):
    clean, error, _ = config_bundle.validate_bundle(
        {"version": config_bundle.BUNDLE_VERSION + 1, "files": {"scenes": {"scenes": []}}}
    )
    assert clean is None
    assert "non prise en charge" in error


def test_validate_rejects_bad_scenes_shape(bundle_dir):
    clean, error, _ = config_bundle.validate_bundle({"version": 2, "files": {"scenes": {"items": []}}})
    assert clean is None
    assert "scenes.json" in error


def test_validate_rejects_invalid_boot_profile(bundle_dir):
    clean, error, _ = config_bundle.validate_bundle({"version": 2, "files": {"boot_profile": {"profile": "TURBO"}}})
    assert clean is None
    assert "Profil de démarrage" in error


@pytest.mark.parametrize("filename", ["boot_profile", "wake_profile"])
def test_validate_accepts_supreme_eco(bundle_dir, filename):
    clean, error, _ = config_bundle.validate_bundle({"version": 2, "files": {filename: {"profile": "SUPREME_ECO"}}})
    assert error is None
    assert clean[filename]["profile"] == "SUPREME_ECO"


@pytest.mark.parametrize("filename", ["boot_profile", "wake_profile"])
def test_validate_accepts_supreme_eco(bundle_dir, filename):
    clean, error, _ = config_bundle.validate_bundle({"version": 2, "files": {filename: {"profile": "SUPREME_ECO"}}})
    assert error is None
    assert clean[filename]["profile"] == "SUPREME_ECO"


def test_unknown_files_are_ignored_with_a_warning(bundle_dir):
    clean, error, warnings = config_bundle.validate_bundle(
        {"version": 2, "files": {"scenes": {"scenes": []}, "passwords": {"x": 1}}}
    )
    assert error is None
    assert clean == {"scenes": {"scenes": []}}
    assert any("passwords" in warning for warning in warnings)


def test_preview_reports_changes_without_writing(bundle_dir):
    _write(bundle_dir / "scenes.json", {"scenes": []})
    payload = {
        "version": 2,
        "files": {"scenes": {"scenes": [{"id": "night", "name": "Nuit"}]}},
    }

    preview = config_bundle.preview_bundle(payload)
    assert preview["ok"] is True
    assert preview["changed"] == 1
    assert preview["files"][0]["filename"] == "scenes.json"
    assert preview["files"][0]["present"] is True

    # Nothing was written.
    assert json.loads((bundle_dir / "scenes.json").read_text(encoding="utf-8")) == {"scenes": []}


def test_import_is_all_or_nothing(bundle_dir):
    _write(bundle_dir / "scenes.json", {"scenes": []})
    payload = {
        "version": 2,
        "files": {
            "scenes": {"scenes": [{"id": "night", "name": "Nuit"}]},
            "boot_profile": {"profile": "TURBO"},
        },
    }
    with pytest.raises(config_bundle.BundleError):
        config_bundle.apply_bundle(payload)

    assert json.loads((bundle_dir / "scenes.json").read_text(encoding="utf-8")) == {"scenes": []}
    assert not (bundle_dir / "boot_profile.json").exists()


def test_apply_writes_every_validated_file(bundle_dir):
    payload = {
        "version": 2,
        "files": {
            "boot_profile": {"profile": "LIGHT_ECO", "applied_boot": 0},
            "wake_profile": {"profile": "KEEP", "applied_boot": 0},
            "scenes": {"scenes": [{"id": "night", "name": "Nuit"}]},
        },
    }
    result = config_bundle.apply_bundle(payload)
    assert result["ok"] is True
    assert set(result["written"]) == {"boot_profile.json", "wake_profile.json", "scenes.json"}
    assert result["restart_recommended"] is True
    assert json.loads((bundle_dir / "boot_profile.json").read_text(encoding="utf-8"))["profile"] == "LIGHT_ECO"


def test_legacy_v1_bundle_still_imports(bundle_dir):
    payload = {
        "version": 1,
        "state_backup": {"boot_mode": "STOCK_RESTORE", "evil": "dropped"},
    }
    result = config_bundle.apply_bundle(payload, state_sanitizer=_sanitizer)
    assert result["written"] == ["state_backup.json"]
    stored = json.loads((bundle_dir / "state_backup.json").read_text(encoding="utf-8"))
    assert stored == {"boot_mode": "STOCK_RESTORE"}


def test_empty_state_backup_is_skipped_not_fatal(bundle_dir):
    payload = {
        "version": 2,
        "files": {"state_backup": {}, "scenes": {"scenes": []}},
    }
    result = config_bundle.apply_bundle(payload, state_sanitizer=_sanitizer)
    assert result["written"] == ["scenes.json"]
    assert any("state_backup" in warning for warning in result["warnings"])


def test_clean_string_list_accepts_plain_identifiers():
    assert config_bundle.clean_string_list(["Ethernet 2", "USB2.0 Ethernet Adapter"]) == [
        "Ethernet 2",
        "USB2.0 Ethernet Adapter",
    ]
    assert config_bundle.clean_string_list([]) == []


@pytest.mark.parametrize(
    "value",
    [
        "not-a-list",
        [1],
        [""],
        ["line\nbreak"],
        ["x" * 200],
        ["a"] * 300,
    ],
)
def test_clean_string_list_rejects_untrusted_content(value):
    assert config_bundle.clean_string_list(value) is None


def test_oversized_store_is_rejected(bundle_dir, monkeypatch):
    monkeypatch.setattr(config_bundle, "MAX_FILE_BYTES", 64)
    payload = {"version": 2, "files": {"scenes": {"scenes": [{"id": "x" * 500, "name": "X"}]}}}
    clean, error, _ = config_bundle.validate_bundle(payload)
    assert clean is None
    assert "taille maximale" in error
