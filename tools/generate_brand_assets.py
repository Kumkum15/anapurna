"""Generate placeholder brand assets for Anapurna Pure Veg.

Run with the backend venv (it has Pillow):
    backend\\.venv\\Scripts\\python.exe tools\\generate_brand_assets.py

Outputs (docs/brand/ and copied into the Flutter app's assets/):
    logo_icon.png      1024x1024 app icon (green circle, leaf + "A")
    logo_full.png      1600x600 horizontal logo with wordmark
Replace these with the client's real logo when available.
"""
import shutil
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "brand"
FLUTTER_ASSETS = ROOT / "apps" / "customer_app" / "assets" / "images"

GREEN = (46, 125, 50)
DARK_GREEN = (27, 94, 32)
LEAF = (129, 199, 132)
OFF_WHITE = (250, 248, 240)
GOLD = (200, 160, 60)


def font(size, bold=True):
    names = ["georgiab.ttf", "arialbd.ttf", "DejaVuSerif-Bold.ttf"] if bold else ["georgia.ttf", "arial.ttf"]
    for n in names:
        try:
            return ImageFont.truetype(n, size)
        except OSError:
            pass
    return ImageFont.load_default()


def draw_emblem(d: ImageDraw.ImageDraw, cx, cy, r):
    """Green disc, off-white ring, leaf and serif 'A'."""
    r = int(r)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=GREEN)
    ring = int(r * 0.9)
    d.ellipse((cx - ring, cy - ring, cx + ring, cy + ring), outline=OFF_WHITE, width=max(4, r // 40))
    # Leaf above the letter
    lw, lh = r * 0.42, r * 0.22
    ly = cy - r * 0.52
    d.ellipse((cx - lw / 2, ly - lh / 2, cx + lw / 2, ly + lh / 2), fill=LEAF)
    d.line((cx - lw / 2 + 6, ly, cx + lw / 2 - 6, ly), fill=DARK_GREEN, width=max(2, r // 80))
    f = font(int(r * 1.0))
    bbox = d.textbbox((0, 0), "A", font=f)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    d.text((cx - tw / 2 - bbox[0], cy - th / 2 - bbox[1] + r * 0.12), "A", font=f, fill=OFF_WHITE)


def make_icon(size=1024):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw_emblem(ImageDraw.Draw(img), size / 2, size / 2, size / 2 - 8)
    return img


def make_adaptive_foreground(size=1024):
    """Emblem inside Android's adaptive-icon safe zone (~62% of the canvas)."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw_emblem(ImageDraw.Draw(img), size / 2, size / 2, size * 0.31)
    return img


def make_full(w=1600, h=600):
    img = Image.new("RGBA", (w, h), OFF_WHITE + (255,))
    d = ImageDraw.Draw(img)
    r = 230
    draw_emblem(d, 60 + r, h / 2, r)
    x = 60 + 2 * r + 60
    d.text((x, 150), "Anapurna", font=font(170), fill=GREEN)
    d.text((x + 6, 360), "PURE VEG", font=font(80), fill=GOLD)
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icon, full = make_icon(), make_full()
    icon.save(OUT / "logo_icon.png")
    full.save(OUT / "logo_full.png")
    make_adaptive_foreground().save(OUT / "logo_icon_foreground.png")
    if FLUTTER_ASSETS.parent.parent.exists():
        FLUTTER_ASSETS.mkdir(parents=True, exist_ok=True)
        for f in ("logo_icon.png", "logo_full.png", "logo_icon_foreground.png"):
            shutil.copy(OUT / f, FLUTTER_ASSETS / f)
    print("Brand assets written to", OUT)


if __name__ == "__main__":
    main()
