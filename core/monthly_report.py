"""
Kixou Control Center - One-page monthly report.

Renders the last N days as a single PNG: energy, cost, CO2, the daily bar
chart and the average wall power per profile. PNG keeps the whole thing inside
the existing dependencies (Pillow is already installed for the screen
streamer), and the image prints or shares exactly like a PDF.
"""

from __future__ import annotations

import io
import logging
import unicodedata
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional

try:
    from PIL import Image, ImageDraw, ImageFont
except Exception:  # pragma: no cover - Pillow missing (minimal CI image)
    Image = ImageDraw = ImageFont = None  # type: ignore[assignment]

from core.energy_history import energy_history
from core.telemetry_engine import BASELINE_STOCK_IDLE_WATTS

logger = logging.getLogger("Kixou.MonthlyReport")

WIDTH, HEIGHT = 1400, 880
INK = (11, 14, 20)
CARD = (22, 27, 36)
CARD_EDGE = (44, 52, 66)
AMBER = (245, 165, 36)
TEXT = (230, 233, 239)
MUTED = (148, 163, 184)
GREEN = (52, 211, 153)
RED = (251, 113, 133)

# The default Pillow font has no accented capital and no subscript, so a real
# TrueType face is used when the machine has one (Segoe UI on Windows, DejaVu on
# Linux). Both render "ÉNERGIE" and "CO₂" correctly.
_REGULAR_FONTS = (
    "C:/Windows/Fonts/segoeui.ttf",
    "C:/Windows/Fonts/arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
)
_BOLD_FONTS = (
    "C:/Windows/Fonts/seguisb.ttf",
    "C:/Windows/Fonts/segoeuib.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
)
_FONT_CACHE: Dict[Any, Any] = {}
_TRUETYPE_OK = False


def _ascii(value: str) -> str:
    """Drops accents and replaces symbols the bitmap fallback cannot draw."""
    replacements = {
        "→": "->",
        "·": "-",
        "≈": "~",
        "₂": "2",
        "€": "EUR",
        "—": "-",
        "±": "+/-",
    }
    text = "".join(replacements.get(char, char) for char in str(value))
    return unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii")


def _font(size: int, bold: bool = False):
    """Returns a sized font, preferring a TrueType face over the bitmap default."""
    global _TRUETYPE_OK
    key = (size, bold)
    cached = _FONT_CACHE.get(key)
    if cached is not None:
        return cached
    for path in _BOLD_FONTS if bold else _REGULAR_FONTS:
        try:
            font = ImageFont.truetype(path, size)
            _FONT_CACHE[key] = font
            _TRUETYPE_OK = True
            return font
        except Exception:
            continue
    font = ImageFont.load_default(size=size) if ImageFont is not None else None
    _FONT_CACHE[key] = font
    return font


def _text(draw: ImageDraw.ImageDraw, xy, value: str, size: int, fill=TEXT, bold: bool = False) -> None:
    font = _font(size, bold)
    text = str(value) if _TRUETYPE_OK else _ascii(value)
    draw.text(xy, text, font=font, fill=fill)


def _width(draw: ImageDraw.ImageDraw, value: str, size: int, bold: bool = False) -> float:
    text = str(value) if _TRUETYPE_OK else _ascii(value)
    try:
        return draw.textlength(text, font=_font(size, bold))
    except Exception:  # pragma: no cover - very old Pillow
        return len(text) * size * 0.55


def _card(draw: ImageDraw.ImageDraw, box, edge=CARD_EDGE) -> None:
    draw.rounded_rectangle(box, radius=18, fill=CARD, outline=edge, width=2)


def _kpi(draw: ImageDraw.ImageDraw, x: int, y: int, label: str, value: str, unit: str, color=TEXT) -> None:
    width, height = 310, 130
    _card(draw, (x, y, x + width, y + height))
    _text(draw, (x + 24, y + 22), label.upper(), 15, MUTED)
    _text(draw, (x + 24, y + 48), value, 44, color, bold=True)
    _text(draw, (x + 24, y + 100), unit, 15, MUTED)


def _bars(draw: ImageDraw.ImageDraw, box, series: List[Dict[str, Any]]) -> None:
    left, top, right, bottom = box
    _card(draw, (left, top, right, bottom))
    _text(draw, (left + 28, top + 20), "kWh PAR JOUR", 15, MUTED)
    if not series:
        _text(draw, (left + 28, top + 70), "Pas encore d'historique d'énergie.", 22, MUTED)
        return

    points = series[-21:]
    peak = max(item["kwh"] for item in points) or 0.01
    peak_label = f"Pic : {peak:.2f} kWh"
    _text(draw, (right - 28 - _width(draw, peak_label, 15), top + 20), peak_label, 15, MUTED)

    chart_left, chart_top = left + 28, top + 62
    chart_right, chart_bottom = right - 28, bottom - 46
    chart_width = chart_right - chart_left
    chart_height = chart_bottom - chart_top
    slot = chart_width / max(1, len(points))
    bar_width = max(8.0, slot * 0.62)
    for index, item in enumerate(points):
        height = max(2.0, chart_height * (item["kwh"] / peak))
        x0 = chart_left + index * slot + (slot - bar_width) / 2
        y0 = chart_bottom - height
        draw.rounded_rectangle(
            (x0, y0, x0 + bar_width, chart_bottom),
            radius=4,
            fill=AMBER if item["kwh"] > 0 else CARD_EDGE,
        )

    # Date labels sit under the chart, one at each end, with a separating tick.
    first, last = points[0]["date"], points[-1]["date"]
    _text(draw, (chart_left, chart_bottom + 12), first, 14, MUTED)
    _text(draw, (chart_right - _width(draw, last, 14), chart_bottom + 12), last, 14, MUTED)


def _profiles(draw: ImageDraw.ImageDraw, box, profiles: List[Dict[str, Any]], baseline: float) -> None:
    left, top, right, bottom = box
    _card(draw, (left, top, right, bottom))
    _text(draw, (left + 28, top + 20), "PUISSANCE MOYENNE PAR PROFIL", 15, MUTED)
    if not profiles:
        _text(draw, (left + 28, top + 70), "Aucun profil enregistré sur la période.", 20, MUTED)
        return

    _text(draw, (left + 28, top + 54), "PROFIL", 13, CARD_EDGE)
    name_x = left + 28
    watts_x = left + 210
    delta_x = left + 300
    samples_right = right - 28

    y = top + 80
    for item in profiles[:6]:
        color = GREEN if item["avg_w"] < baseline else RED
        _text(draw, (name_x, y), item["profile"][:20], 19, TEXT)
        _text(draw, (watts_x, y), f"{item['avg_w']:.1f} W", 19, color, bold=True)
        _text(draw, (delta_x, y + 2), f"{item['avg_w'] - baseline:+.1f} W", 15, MUTED)
        samples = f"{item['samples']}"
        _text(draw, (samples_right - _width(draw, samples, 14), y + 3), samples, 14, MUTED)
        y += 40

    _text(draw, (left + 28, bottom - 34), f"Baseline stock : {baseline:.0f} W", 14, MUTED)


def build_image(days: int = 30) -> bytes:
    """Renders the report and returns PNG bytes."""
    if Image is None:  # pragma: no cover - Pillow missing
        raise RuntimeError("Pillow n'est pas installé : pip install Pillow")
    data = energy_history.monthly(days)
    image = Image.new("RGB", (WIDTH, HEIGHT), INK)
    draw = ImageDraw.Draw(image)

    now = datetime.now()
    start = now - timedelta(days=max(1, int(data["days"])))
    _text(draw, (60, 46), "KIXOU · RAPPORT ÉNERGIE", 19, AMBER, bold=True)
    _text(draw, (60, 78), f"{start.strftime('%d/%m/%Y')} → {now.strftime('%d/%m/%Y')}", 16, MUTED)
    details = (
        f"Fenêtre {data['days']} j · {data.get('covered_days', 0):.1f} j couverts"
        f" · {data['samples']} échantillons"
        f" · {data['tariff_eur_kwh']:.4f} €/kWh"
        f" · {data['co2_g_per_kwh']:.0f} gCO₂/kWh"
    )
    _text(draw, (60, 106), details, 15, MUTED)

    _kpi(draw, 60, 150, "Énergie", f"{data['kwh']:.2f}", "kWh consommés")
    _kpi(draw, 390, 150, "Coût", f"{data['cost_eur']:.2f}", "euros sur la période")
    _kpi(draw, 720, 150, "CO₂", f"{data['co2_kg']:.2f}", "kg émis (facteur réseau)")
    # Compared over the hours actually covered, so the delta can never claim
    # more energy than the kWh total next to it.
    covered_hours = float(data.get("covered_hours") or 0.0)
    delta_kwh = (data["avg_w"] - BASELINE_STOCK_IDLE_WATTS) * covered_hours / 1000.0 if data["avg_w"] else 0.0
    _kpi(
        draw,
        1050,
        150,
        "Écart à la baseline",
        f"{delta_kwh:+.1f}",
        f"kWh vs {BASELINE_STOCK_IDLE_WATTS:.0f} W (période couverte)",
        GREEN if delta_kwh <= 0 else RED,
    )

    _bars(draw, (60, 310, 830, 800), data["series"])
    _profiles(draw, (858, 310, 1340, 800), data["profiles"], BASELINE_STOCK_IDLE_WATTS)

    _text(draw, (60, 830), "Généré par Kixou Control Center", 13, MUTED)

    buffer = io.BytesIO()
    image.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()


__all__ = ["build_image"]
