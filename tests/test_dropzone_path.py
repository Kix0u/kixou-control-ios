"""Dropzone must resolve the desktop user's folder, not SYSTEM's profile."""

import pytest

pytest.importorskip("psutil", reason="Runtime dependency not installed in the lint job")

from core import file_dropzone  # noqa: E402


@pytest.fixture
def fake_system_profile(tmp_path, monkeypatch):
    user_home = tmp_path / "Users" / "valki"
    (user_home / "Desktop").mkdir(parents=True)
    monkeypatch.setenv("USERNAME", "SYSTEM")
    monkeypatch.setenv("SystemDrive", str(tmp_path))
    monkeypatch.delenv("KIXOU_DROPZONE", raising=False)
    yield user_home


def test_system_service_resolves_the_desktop_user(fake_system_profile, monkeypatch):
    from types import SimpleNamespace

    monkeypatch.setattr(
        "psutil.users",
        lambda: [SimpleNamespace(name="valki", host="KIXOU")],
    )

    resolved = file_dropzone._default_dropzone()

    assert resolved == fake_system_profile / "Desktop" / "Kixou_Dropzone"
    assert "systemprofile" not in str(resolved).lower()


def test_explicit_override_still_wins(tmp_path, monkeypatch):
    custom = tmp_path / "custom-drop"
    monkeypatch.setenv("KIXOU_DROPZONE", str(custom))

    assert file_dropzone._default_dropzone() == custom
