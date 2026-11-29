"""Unit tests for the pure helpers in ``core.screen_streamer``.

The Win32 capture/input calls need a real Windows session, but the UTF-16
conversion used by the remote text injector is pure and guards a real bug:
``SendKeys`` used to mangle accents and control characters.
"""

from __future__ import annotations

from core.screen_streamer import VK_RETURN, _utf16_units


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
