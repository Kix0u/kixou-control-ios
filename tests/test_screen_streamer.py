"""Unit tests for the pure helpers in ``core.screen_streamer``.

The Win32 capture/input calls need a real Windows session and the CI runner
only installs pytest, so the optional ``mss`` / ``Pillow`` dependencies are
skipped there. The pure helpers still guard real bugs: ``SendKeys`` used to
mangle accents and control characters, and monitor indices used to crash or
silently freeze the stream.
"""

from __future__ import annotations

import io

import pytest

pytest.importorskip("mss")
pytest.importorskip("PIL")

from core import screen_streamer  # noqa: E402
from PIL import Image  # noqa: E402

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
        (0, 3, 0),  # "Tous" = combined virtual desktop
        (1, 3, 1),
        (2, 3, 2),
        (3, 3, 1),  # stale picker: fall back to the primary screen
        (-4, 3, 0),
        (5, 1, 0),  # single monitor: only index 0 exists
        (1, 0, 0),  # capture unavailable: never index into an empty list
    ],
)
def test_clamp_monitor(requested, count, expected):
    assert _clamp_monitor(requested, count) == expected


def test_remote_cursor_is_painted_inside_the_frame(monkeypatch):
    from PIL import Image

    monkeypatch.setattr(screen_streamer, "_cursor_position", lambda: (10, 10))
    img = Image.new("RGB", (64, 64), (0, 0, 0))
    screen_streamer._draw_remote_cursor(img, (0, 0), 1.0)
    colors = {color for _, color in img.getcolors(maxcolors=64 * 64)}
    assert (255, 255, 255) in colors


def test_remote_cursor_ignores_positions_outside_the_monitor(monkeypatch):
    from PIL import Image

    monkeypatch.setattr(screen_streamer, "_cursor_position", lambda: (400, 400))
    img = Image.new("RGB", (64, 64), (0, 0, 0))
    screen_streamer._draw_remote_cursor(img, (0, 0), 1.0)
    assert img.getbbox() is None


def test_downscale_uses_integer_reduce_for_exact_ratios():
    img = Image.new("RGB", (800, 400), (10, 20, 30))
    out, scale = screen_streamer._downscale_image(img, 200)
    assert out.size == (200, 100)
    assert scale == 0.25


def test_downscale_falls_back_to_resize_for_fractional_ratios():
    img = Image.new("RGB", (1000, 500), (10, 20, 30))
    out, scale = screen_streamer._downscale_image(img, 400)
    assert out.size == (400, 200)
    assert scale == 0.4


def test_downscale_keeps_small_frames_untouched():
    img = Image.new("RGB", (320, 180), (10, 20, 30))
    out, scale = screen_streamer._downscale_image(img, 1280)
    assert out is img
    assert scale == 1.0


def test_jpeg_encoder_returns_a_decodable_jpeg():
    img = Image.new("RGB", (32, 32), (255, 0, 0))
    data = screen_streamer._encode_jpeg(img, 50)
    assert data[:2] == b"\xff\xd8"
    with Image.open(io.BytesIO(data)) as decoded:
        decoded.load()
        assert decoded.size == (32, 32)
