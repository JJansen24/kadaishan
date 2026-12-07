"""Render the 翻篇 launcher mark.

The field is the brand mint (the color you see at a glance).
The symbol is a white photo card with a turned corner.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
OUT = Path(__file__).resolve().parent
RES = ROOT / "app" / "android" / "app" / "src" / "main" / "res"

S = 1024
# Bright mint, close to #39CE8F but with enough chroma to sit next to
# Photos / YouTube without turning gray.
MINT_TOP = (94, 232, 176)  # #5EE8B0
MINT_BOTTOM = (18, 184, 114)  # #12B872
CARD = (255, 255, 255, 255)
CARD_BACK = (255, 255, 255, 88)  # ghost stack, adds depth without a second slab
FOLD = (14, 138, 90, 255)  # deeper mint, the underside of the page
PHOTO_LINE = (210, 244, 228, 255)  # soft mint on the card — breaks up empty white


def quad(p0, p1, p2, n=32):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        x = u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0]
        y = u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]
        pts.append((x, y))
    return pts


def mint_field(size):
    img = Image.new("RGBA", (size, size))
    draw = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        color = (
            int(MINT_TOP[0] + (MINT_BOTTOM[0] - MINT_TOP[0]) * t),
            int(MINT_TOP[1] + (MINT_BOTTOM[1] - MINT_TOP[1]) * t),
            int(MINT_TOP[2] + (MINT_BOTTOM[2] - MINT_TOP[2]) * t),
            255,
        )
        draw.line([(0, y), (size, y)], fill=color)
    return img


def rotate_straight(im, angle, center):
    """Rotate an RGBA layer without a dark or pale edge fringe."""
    arr = np.array(im).astype(np.float32)
    alpha = arr[:, :, 3:4] / 255.0
    arr[:, :, :3] *= alpha
    premul = Image.fromarray(arr.astype(np.uint8), "RGBA")
    spun = premul.rotate(
        angle,
        resample=Image.Resampling.BICUBIC,
        center=center,
        fillcolor=(0, 0, 0, 0),
    )
    out = np.array(spun).astype(np.float32)
    a = out[:, :, 3:4]
    rgb = out[:, :, :3]
    scale = np.where(a > 0.5, 255.0 / np.maximum(a, 1.0), 0.0)
    out[:, :, :3] = np.clip(rgb * scale, 0, 255)
    return Image.fromarray(out.astype(np.uint8), "RGBA")


def photo_card(size, cx, cy, cw, ch, radius, fold_scale, with_fold):
    """Single rounded photo card; optional dog-ear on the top-right."""
    scale = size / S
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    x0, y0 = cx - cw / 2, cy - ch / 2
    x1, y1 = cx + cw / 2, cy + ch / 2
    draw.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=CARD)

    # Abstract photo bands — reads as a picture, not a blank sheet.
    inset = 28 * scale
    band_h = 22 * scale
    gap = 14 * scale
    bx0, bx1 = x0 + inset, x1 - inset
    by = y0 + inset + 36 * scale
    for i in range(3):
        yy = by + i * (band_h + gap)
        draw.rounded_rectangle(
            [bx0, yy, bx1, yy + band_h],
            radius=8 * scale,
            fill=PHOTO_LINE,
        )

    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=255)

    if with_fold:
        fold = fold_scale * scale
        a = (x1 - fold, y0)
        b = (x1, y0 + fold)
        mid = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
        corner = (x1, y0)
        ctrl = (
            mid[0] + (corner[0] - mid[0]) * 0.42,
            mid[1] + (corner[1] - mid[1]) * 0.42,
        )
        curve = quad(a, ctrl, b)
        flap = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        poly = [a, *curve[1:-1], b, corner]
        ImageDraw.Draw(flap).polygon(poly, fill=FOLD)
        flap.putalpha(ImageChops.multiply(flap.getchannel("A"), mask))
        layer = Image.alpha_composite(layer, flap)

    return layer


def rounded_card(size, cx, cy, cw, ch, radius, fill):
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    x0, y0 = cx - cw / 2, cy - ch / 2
    x1, y1 = cx + cw / 2, cy + ch / 2
    ImageDraw.Draw(layer).rounded_rectangle(
        [x0, y0, x1, y1], radius=radius, fill=fill
    )
    return layer


def render(size=S):
    scale = size / S
    field = mint_field(size)
    cx, cy = size / 2, size / 2 + 8 * scale

    # Keep the mark inside the adaptive-icon safe zone (~66%): green should dominate.
    cw, ch = 248 * scale, 312 * scale
    radius = 54 * scale
    fold = 108

    stack = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    back = rounded_card(
        size,
        cx + 26 * scale,
        cy + 30 * scale,
        cw * 0.96,
        ch * 0.96,
        radius,
        CARD_BACK,
    )
    stack = Image.alpha_composite(stack, rotate_straight(back, -8, (cx, cy)))

    front = photo_card(size, cx, cy, cw, ch, radius, fold, with_fold=True)
    stack = Image.alpha_composite(stack, rotate_straight(front, 11, (cx, cy)))

    return Image.alpha_composite(field, stack).convert("RGB")


def save_densities(master: Image.Image):
    legacy = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    foreground = {
        "mipmap-mdpi": 108,
        "mipmap-hdpi": 162,
        "mipmap-xhdpi": 216,
        "mipmap-xxhdpi": 324,
        "mipmap-xxxhdpi": 432,
    }
    for folder, px in legacy.items():
        d = RES / folder
        d.mkdir(parents=True, exist_ok=True)
        im = master.resize((px, px), Image.Resampling.LANCZOS)
        im.save(d / "ic_launcher.png", optimize=True)
        im.save(d / "ic_launcher_round.png", optimize=True)
    for folder, px in foreground.items():
        d = RES / folder
        d.mkdir(parents=True, exist_ok=True)
        master.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher_foreground.png", optimize=True
        )
    nodpi = RES / "drawable-nodpi"
    nodpi.mkdir(parents=True, exist_ok=True)
    master.resize((432, 432), Image.Resampling.LANCZOS).save(
        nodpi / "splash_icon.png", optimize=True
    )


if __name__ == "__main__":
    master = render(1024)
    OUT.mkdir(parents=True, exist_ok=True)
    master.save(OUT / "fanpian-icon.png", optimize=True)
    save_densities(master)
    print("wrote", OUT / "fanpian-icon.png")
