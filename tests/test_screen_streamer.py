"""Unit tests for the pure helpers in ``core.screen_streamer``.

The Win32 capture/input calls need a real Windows session and the CI runner
only installs pytest, so the optional ``mss`` / ``Pillow`` dependencies are
skipped there. The pure helpers still guard real bugs: ``SendKeys`` used to
mangle accents and control characters, and monitor indices used to crash or
silently freeze the stream.
"""

from __future__ import annotations

import pytest

pytest.importorskip("mss")
pytest.importorskip("PIL")

from core.screen_streamer import VK_RETURN, _clamp_monitor, _utf16_units  # noqa: E402


def test_empty_text_has_no_units():
    assert _utf16_units("") == []


def test_ascii_is_one_unit_per_character():
    assert _utf16_units("abc") == [ord("a"), ord("b"), ord("c")]


def test_newlines_become_a_real_enter_key():
    assert _utf16_units("\n") == [VK_RETURN]
    assert _utf16_units("\r\n") == [VK_RETURN]
    assert _utf16_units("a\nb") == [ord("a"), VK_RETURN, ord("b")]


def test_accents_keep_their_code_point():
    assert _utf16_units("é") == [0x00E9]
    assert _utf16_units("Ç") == [0x00C7]


def test_astral_characters_become_surrogate_pairs():
    assert _utf16_units("😀") == [0xD83D, 0xDE00]


@pytest.mark.parametrize(
    ("requested", "count", "expected"),
    [
        (0, 3, 0),   # "Tous" = combined virtual desktop
        (1, 3, 1),
        (2, 3, 2),
        (3, 3, 1),   # stale picker: fall back to the primary screen
        (-4, 3, 0),
        (5, 1, 0),   # single monitor: only index 0 exists
        (1, 0, 0),   # capture unavailable: never index into an empty list
    ],
)
def test_clamp_monitor(requested, count, expected):
    assert _clamp_monitor(requested, count) == expected
