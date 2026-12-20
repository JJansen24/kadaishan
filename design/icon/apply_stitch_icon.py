"""Bake 方案四 into Android launcher + splash densities."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SRC = Path(__file__).resolve().parent / "stitch-option4.png"
RES = ROOT / "app" / "android" / "app" / "src" / "main" / "res"
S = 1024

# Logo sits inside the circle mask (~52%): clear margin, not edge-to-edge.
ICON_SCALE = 0.52

BG = (26, 97, 69, 255)
# Lighter rim on background layer (matches squircle top); reads as margin in circle mask.
BG_LIGHT = (88, 210, 154, 255)


def squircle_mask(size: int, inset_ratio: float = 0.035, radius_ratio: float = 0.205):
    im = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(im)
    m = int(size * inset_ratio)
    r = int(size * radius_ratio)
    draw.rounded_rectangle([m, m, size - m - 1, size - m - 1], radius=r, fill=255)
    return np.array(im) > 128


def squircle_rgba(src: Path) -> Image.Image:
    """Squircle pixels only, transparent outside (for adaptive foreground)."""
    im = Image.open(src).convert("RGB").resize((S, S), Image.Resampling.LANCZOS)
    arr = np.array(im)
    inside = squircle_mask(S)
    rgba = np.zeros((S, S, 4), dtype=np.uint8)
    rgba[inside, :3] = arr[inside]
    rgba[inside, 3] = 255
    return Image.fromarray(rgba, "RGBA")


def scale_center(layer: Image.Image, scale: float) -> Image.Image:
    side = max(1, int(S * scale))
    small = layer.resize((side, side), Image.Resampling.LANCZOS)
    if layer.mode == "RGBA":
        canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        canvas.paste(small, ((S - side) // 2, (S - side) // 2), small)
        return canvas
    canvas = Image.new("RGB", (S, S), BG)
    canvas.paste(small, ((S - side) // 2, (S - side) // 2))
    return canvas


def bake_background() -> Image.Image:
    """Vertical green plate — shows in the adaptive-icon margin ring."""
    img = Image.new("RGB", (S, S))
    draw = ImageDraw.Draw(img)
    top = BG_LIGHT[:3]
    bottom = BG[:3]
    for y in range(S):
        t = y / (S - 1)
        row = tuple(int(top[i] * (1 - t) + bottom[i] * t) for i in range(3))
        draw.line([(0, y), (S, y)], fill=row)
    return img


def bake_legacy_composite(foreground_rgba: Image.Image) -> Image.Image:
    bg = Image.new("RGBA", (S, S), (*BG[:3], 255))
    return Image.alpha_composite(bg, foreground_rgba).convert("RGB")


def rounded_rgba(src: Image.Image) -> Image.Image:
    """Squircle pixels only, transparent outside (for the splash icon)."""
    arr = np.array(src.convert("RGB"))
    inside = squircle_mask(S)
    rgba = np.zeros((S, S, 4), dtype=np.uint8)
    rgba[inside, :3] = arr[inside]
    rgba[inside, 3] = 255
    return Image.fromarray(rgba, "RGBA")


def save_densities(
    legacy_rgb: Image.Image,
    foreground_rgba: Image.Image,
    splash_rgba: Image.Image,
) -> None:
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
        legacy_rgb.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher.png", optimize=True
        )
        legacy_rgb.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher_round.png", optimize=True
        )
    for folder, px in foreground.items():
        d = RES / folder
        d.mkdir(parents=True, exist_ok=True)
        foreground_rgba.resize((px, px), Image.Resampling.LANCZOS).save(
            d / "ic_launcher_foreground.png", optimize=True
        )
    nodpi = RES / "drawable-nodpi"
    nodpi.mkdir(parents=True, exist_ok=True)
    splash_rgba.resize((432, 432), Image.Resampling.LANCZOS).save(
        nodpi / "splash_icon.png", optimize=True
    )


if __name__ == "__main__":
    fg = scale_center(squircle_rgba(SRC), ICON_SCALE)
    legacy = bake_legacy_composite(fg)
    splash = rounded_rgba(legacy)
    out = Path(__file__).resolve().parent / "fanpian-icon.png"
    legacy.save(out, optimize=True)
    save_densities(legacy, fg, splash)
    print(f"applied scale={ICON_SCALE} (adaptive fg transparent)")