#!/usr/bin/env python3
"""Generate the Control Center app icon and logo mark.

Pure Pillow rendering (no external services): a deep midnight background with a
cyan/violet halo, a bold C-shaped ring and a lightning bolt. The icon is rendered
at 4x then downsampled for clean edges and saved as an opaque 1024x1024 RGB PNG,
which is what iOS expects (the system applies the rounded mask itself).
"""

from __future__ import annotations

import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ASSETS = os.path.join(ROOT, "KixouControl", "Assets.xcassets")
ICON_DIR = os.path.join(ASSETS, "AppIcon.appiconset")
LOGO_DIR = os.path.join(ASSETS, "ControlCenterLogo.imageset")

CYAN = (34, 211, 238)
BLUE = (59, 130, 246)
PURPLE = (167, 139, 250)
VIOLET = (139, 92, 246)
WHITE = (248, 250, 252)
BG_TOP = (13, 30, 48)
BG_BOTTOM = (4, 7, 13)

RADIUS_FRAC = 0.335
STROKE_FRAC = 0.098
GAP_DEG = 32.0

RING_STOPS = [(0.00, CYAN), (0.55, BLUE), (1.00, PURPLE)]
BOLT_STOPS = [(0.00, (236, 254, 255)), (0.42, CYAN), (0.78, BLUE), (1.00, VIOLET)]

S = 4096
OUT = 1024


def _lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def _multi_stop(stops, t):
    if t <= stops[0][0]:
        return stops[0][1]
    if t >= stops[-1][0]:
        return stops[-1][1]
    for i in range(len(stops) - 1):
        p0, c0 = stops[i]
        p1, c1 = stops[i + 1]
        if p0 <= t <= p1:
            f = (t - p0) / (p1 - p0) if p1 > p0 else 0.0
            return _lerp(c0, c1, f)
    return stops[-1][1]


def linear_gradient(size: int, stops, angle_deg: float, box=None) -> Image.Image:
    """Multi-stop diagonal gradient, computed small then upscaled.

    ``box`` is an optional (x0, y0, x1, y1) tuple in 0..1 canvas fractions used
    to normalize the gradient over the mark instead of the whole canvas.
    """
    w = 1024
    img = Image.new("RGB", (w, w))
    px = img.load()
    a = math.radians(angle_deg)
    dx, dy = math.cos(a), math.sin(a)
    if box is None:
        x0, y0, x1, y1 = 0.0, 0.0, 1.0, 1.0
    else:
        x0, y0, x1, y1 = box
    x0, y0, x1, y1 = x0 * w, y0 * w, x1 * w, y1 * w
    projections = [x * dx + y * dy for x in (x0, x1) for y in (y0, y1)]
    pmin, pmax = min(projections), max(projections)
    span = pmax - pmin or 1.0
    for y in range(w):
        for x in range(w):
            px[x, y] = _multi_stop(stops, ((x * dx + y * dy) - pmin) / span)
    return img.resize((size, size), Image.BICUBIC)


def radial_layer(size: int, center, radius: float, color, strength: float) -> Image.Image:
    """Additive radial glow on black."""
    w = 512
    img = Image.new("RGB", (w, w), (0, 0, 0))
    px = img.load()
    cx, cy = center[0] * w, center[1] * w
    r = max(1.0, radius * w)
    for y in range(w):
        for x in range(w):
            d = math.hypot(x - cx, y - cy)
            t = max(0.0, 1.0 - d / r)
            t = t * t * strength
            px[x, y] = (int(color[0] * t), int(color[1] * t), int(color[2] * t))
    return img.resize((size, size), Image.BICUBIC)


def mark_masks(size: int):
    """Return (ring, bolt, combined, mark_box) L masks."""
    ring = Image.new("L", (size, size), 0)
    bolt = Image.new("L", (size, size), 0)
    dr = ImageDraw.Draw(ring)
    db = ImageDraw.Draw(bolt)

    cx = cy = size / 2
    radius = size * RADIUS_FRAC
    stroke = size * STROKE_FRAC

    # PIL draws the arc band inward from the bbox, so grow the bbox by half the
    # stroke to center the band on `radius`; caps then line up perfectly.
    arc_r = radius + stroke / 2
    bbox = [cx - arc_r, cy - arc_r, cx + arc_r, cy + arc_r]
    dr.arc(bbox, start=GAP_DEG, end=360 - GAP_DEG, fill=255, width=int(stroke))
    for angle in (GAP_DEG, 360 - GAP_DEG):
        a = math.radians(angle)
        px = cx + radius * math.cos(a)
        py = cy + radius * math.sin(a)
        r = stroke / 2
        dr.ellipse([px - r, py - r, px + r, py + r], fill=255)

    bw = size * 0.240
    bh = size * 0.430
    bx = cx - bw / 2
    by = cy - bh / 2
    points = [
        (0.60, 0.00),
        (0.16, 0.58),
        (0.44, 0.58),
        (0.40, 1.00),
        (0.84, 0.42),
        (0.56, 0.42),
        (0.70, 0.00),
    ]
    db.polygon([(bx + x * bw, by + y * bh) for x, y in points], fill=255)

    combined = ImageChops.lighter(ring, bolt)
    pad = size * 0.46
    mark_box = (
        (cx - pad) / size,
        (cy - pad) / size,
        (cx + pad) / size,
        (cy + pad) / size,
    )
    return ring, bolt, combined, mark_box


def _highlight(size: int) -> Image.Image:
    hl = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(hl)
    radius = size * RADIUS_FRAC
    stroke = size * STROKE_FRAC
    inset = stroke * 0.22
    cx = cy = size / 2
    d.arc(
        [cx - radius + inset, cy - radius + inset, cx + radius - inset, cy + radius - inset],
        start=203,
        end=292,
        fill=255,
        width=max(1, int(stroke * 0.10)),
    )
    hl = hl.filter(ImageFilter.GaussianBlur(stroke * 0.045))
    return hl.point(lambda v: int(v * 0.42))


def render_mark(size: int, glow: bool = True) -> Image.Image:
    """RGBA mark (ring + bolt) on transparency, for the in-app logo."""
    ring, bolt, combined, box = mark_masks(size)
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))

    if glow:
        halo = combined.filter(ImageFilter.GaussianBlur(size * 0.014))
        tint = Image.new("RGBA", (size, size), (*CYAN, 0))
        tint.putalpha(halo.point(lambda v: int(v * 0.40)))
        layer = Image.alpha_composite(layer, tint)

    ring_grad = linear_gradient(size, RING_STOPS, 125, box).convert("RGBA")
    ring_grad.putalpha(ring)
    layer = Image.alpha_composite(layer, ring_grad)

    bolt_grad = linear_gradient(size, BOLT_STOPS, 125, box).convert("RGBA")
    bolt_grad.putalpha(bolt)
    layer = Image.alpha_composite(layer, bolt_grad)

    shine = Image.new("RGBA", (size, size), (*WHITE, 0))
    shine.putalpha(_highlight(size))
    layer = Image.alpha_composite(layer, shine)
    return layer


def build_icon() -> Image.Image:
    bg = linear_gradient(S, [(0.0, BG_TOP), (0.60, (7, 15, 26)), (1.0, BG_BOTTOM)], 90)
    bg = ImageChops.add(bg, radial_layer(S, (0.50, 0.40), 0.62, CYAN, 0.16))
    bg = ImageChops.add(bg, radial_layer(S, (0.72, 0.80), 0.55, PURPLE, 0.11))

    ring, bolt, combined, box = mark_masks(S)
    black = Image.new("RGB", (S, S), (0, 0, 0))

    # Soft drop shadow behind the mark.
    shadow = combined.filter(ImageFilter.GaussianBlur(S * 0.018))
    shadow = shadow.point(lambda v: int(v * 0.55))
    bg = Image.composite(black, bg, shadow)

    # Colored halos.
    bg = ImageChops.add(bg, radial_layer(S, (0.50, 0.50), 0.42, CYAN, 0.10))
    bolt_glow = bolt.filter(ImageFilter.GaussianBlur(S * 0.016))
    glow_tint = Image.new("RGB", (S, S), VIOLET)
    glow_tint = Image.composite(glow_tint, black, bolt_glow)
    glow_tint = Image.eval(glow_tint, lambda v: int(v * 0.32))
    bg = ImageChops.add(bg, glow_tint)

    # Mark fill: separate gradients so the ring and bolt both span the palette.
    ring_grad = linear_gradient(S, RING_STOPS, 125, box)
    bg = Image.composite(ring_grad, bg, ring)
    bolt_grad = linear_gradient(S, BOLT_STOPS, 125, box)
    bg = Image.composite(bolt_grad, bg, bolt)

    # Specular highlight.
    bg = Image.composite(Image.new("RGB", (S, S), WHITE), bg, _highlight(S))

    # Gentle edge vignette (center untouched, corners slightly darker).
    halo = radial_layer(S, (0.5, 0.5), 0.80, (255, 255, 255), 1.0)
    vignette = Image.eval(halo, lambda v: int(204 + 0.20 * v))
    bg = ImageChops.multiply(bg, vignette)

    return bg.resize((OUT, OUT), Image.LANCZOS).convert("RGB")


def main() -> None:
    os.makedirs(ICON_DIR, exist_ok=True)
    os.makedirs(LOGO_DIR, exist_ok=True)

    icon = build_icon()
    icon.save(os.path.join(ICON_DIR, "AppIcon-1024.png"), "PNG", optimize=True)
    print("icon  ->", os.path.join(ICON_DIR, "AppIcon-1024.png"))

    for scale, name in ((1, "ControlCenterLogo.png"), (2, "ControlCenterLogo@2x.png"), (3, "ControlCenterLogo@3x.png")):
        px = 128 * scale
        logo = render_mark(px * 4, glow=True).resize((px, px), Image.LANCZOS)
        logo.save(os.path.join(LOGO_DIR, name), "PNG", optimize=True)
        print(f"logo {scale}x ->", os.path.join(LOGO_DIR, name))


if __name__ == "__main__":
    main()
