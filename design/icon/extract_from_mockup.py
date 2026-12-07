"""Crop 方案四 squircle from the Stitch canvas screenshot (authoritative reference)."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SRC = Path(
    r"C:\Users\JJansen\.cursor\projects\e-kadaishan\assets"
    r"\c__Users_JJansen_AppData_Roaming_Cursor_User_workspaceStorage_815b7e830419d0c2e34f8a89f5fcee75_images_image-eef42074-0f97-4c5b-acd2-9633ba9c77a8.png"
)
OUT = Path(__file__).resolve().parent / "stitch-option4.png"
MASTER = Path(__file__).resolve().parent / "fanpian-icon.png"
S = 1024

# Tight crop around the green squircle in the mockup (431×487).
BOX = (148, 168, 368, 388)


def outside_squircle_mask(size, radius_ratio=0.22):
    """Rounded-square mask matching Material You squircle."""
    im = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(im)
    m = int(size * 0.04)
    r = int(size * radius_ratio)
    draw.rounded_rectangle([m, m, size - m - 1, size - m - 1], radius=r, fill=255)
    return im


def fix_canvas(icon: Image.Image) -> Image.Image:
    """Remove dot-grid / checker outside the squircle; soften upscale."""
    icon = icon.resize((S, S), Image.Resampling.LANCZOS)
    arr = np.array(icon.convert("RGB"))
    mask = np.array(outside_squircle_mask(S)) > 128
    # Dot grid ~ #ECEFF1 / #F0F2F4
    gray = arr.mean(axis=2)
    paper = gray > 210
    outside = (~mask) | (paper & mask & (np.std(arr, axis=2) < 18))
    # Fill exterior with bottom-edge green sampled from squircle.
    edge = arr[S - 8 : S - 2, S // 4 : 3 * S // 4].reshape(-1, 3)
    fill = tuple(int(np.median(edge[:, i])) for i in range(3))
    arr[outside] = fill
    out = Image.fromarray(arr, "RGB")
    return out.filter(ImageFilter.SHARPEN)


if __name__ == "__main__":
    im = Image.open(SRC).convert("RGB")
    crop = im.crop(BOX)
    master = fix_canvas(crop)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    master.save(OUT, optimize=True)
    master.save(MASTER, optimize=True)
    print("wrote", OUT, "from mockup crop", BOX)