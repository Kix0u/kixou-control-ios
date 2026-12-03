"""Dropzone filename and execution hardening."""

from __future__ import annotations

from pathlib import Path

import pytest

pytest.importorskip("psutil", reason="Runtime dependency not installed in the lint job")

from core.file_dropzone import (  # noqa: E402
    FileDropzone,
    effective_suffix,
    is_blocked_executable,
    sanitize_filename,
)


@pytest.mark.parametrize(
    "raw",
    [
        "",
        "   ",
        ".",
        "..",
        "CON",
        "con.txt",
        "NuL.log",
        "COM1",
        "lpt9.cfg",
    ],
)
def test_dangerous_names_are_rejected(raw):
    assert sanitize_filename(raw) is None


def test_traversal_is_reduced_to_a_single_name():
    assert sanitize_filename("../../etc/passwd") == "passwd"
    windows_path = sanitize_filename(r"..\..\Windows\System32\evil.exe")
    assert windows_path is not None
    assert "\\" not in windows_path and "/" not in windows_path
    assert windows_path.endswith("evil.exe")


def test_windows_invalid_characters_are_replaced():
    assert sanitize_filename('report<2026>:"|?*.pdf') == "report_2026______.pdf"


def test_trailing_dots_and_spaces_are_stripped():
    # Windows ignores them, so they must not survive into the blocklist check.
    assert sanitize_filename("photo.jpg. ") == "photo.jpg"
    assert sanitize_filename("photo.jpg   ") == "photo.jpg"


def test_long_name_keeps_its_extension():
    name = sanitize_filename("a" * 400 + ".pdf")
    assert name is not None
    assert len(name) <= 200
    assert name.endswith(".pdf")


@pytest.mark.parametrize(
    "name",
    ["evil.exe", "evil.exe ", "evil.exe.", "evil.exe::$DATA", "EVIL.PS1."],
)
def test_effective_suffix_sees_through_windows_quirks(name):
    assert is_blocked_executable(Path(name))


def test_regular_files_are_not_blocked():
    assert not is_blocked_executable(Path("photo.jpg"))
    assert not is_blocked_executable(Path("notes.txt"))
    assert effective_suffix(Path("archive.TAR.GZ")) == ".gz"


def test_get_file_path_stays_inside_the_dropzone(tmp_path):
    zone = FileDropzone(tmp_path / "dropzone")
    (zone.target_dir / "hello.txt").write_text("ok", encoding="utf-8")
    (tmp_path / "outside.txt").write_text("secret", encoding="utf-8")

    assert zone.get_file_path("hello.txt") == zone.target_dir / "hello.txt"
    assert zone.get_file_path("../outside.txt") is None
    assert zone.get_file_path("..") is None
