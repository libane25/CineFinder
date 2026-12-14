#!/usr/bin/env python3
"""Generate CineFinder app icon (navy/violet aperture + play, like iOS).

Writes assets/icon.png (full) and assets/icon_foreground.png (adaptive
foreground, transparent). Run in CI before flutter_launcher_icons so no
binary files need to be committed.
"""
import math
import os

from PIL import Image, ImageDraw

SIZE = 1024
NAVY = (10, 10, 31)
VIOLET = (139, 92, 246)
INDIGO = (99, 102, 241)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def draw_mark(img, cx, cy, r):
    d = ImageDraw.Draw(img, "RGBA")
    # Aperture blades: 6 arcs around the centre.
    for i in range(6):
        start = i * 60 + 12
        color = lerp(VIOLET, INDIGO, i / 5) + (255,)
        d.arc([cx - r, cy - r, cx + r, cy + r], start=start, end=start + 42,
              fill=color, width=int(r * 0.16))
    # Play triangle.
    t = r * 0.52
    d.polygon([(cx - t * 0.55, cy - t), (cx - t * 0.55, cy + t),
               (cx + t * 0.95, cy)], fill=(255, 255, 255, 255))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    assets = os.path.join(here, "..", "assets")
    os.makedirs(assets, exist_ok=True)

    # Full icon: vertical navy -> indigo gradient + mark.
    full = Image.new("RGB", (SIZE, SIZE), NAVY)
    px = full.load()
    for y in range(SIZE):
        c = lerp(NAVY, (30, 27, 75), y / SIZE)
        for x in range(0, SIZE, 4):
            for dx in range(4):
                px[x + dx, y] = c
    draw_mark(full, SIZE // 2, SIZE // 2, int(SIZE * 0.34))
    full.save(os.path.join(assets, "icon.png"))

    # Adaptive foreground: transparent, mark inside the safe zone.
    fg = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw_mark(fg, SIZE // 2, SIZE // 2, int(SIZE * 0.27))
    fg.save(os.path.join(assets, "icon_foreground.png"))
    # Android TV banner 320x180 (leanback launcher), generated in CI so
    # no binary is committed.
    banner = Image.new("RGB", (320, 180), NAVY)
    bpx = banner.load()
    for y in range(180):
        c = lerp(NAVY, (49, 46, 129), y / 180)
        for x in range(320):
            bpx[x, y] = c
    draw_mark(banner, 82, 90, 52)
    bd = ImageDraw.Draw(banner)
    try:
        from PIL import ImageFont
        font = ImageFont.truetype(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 34)
        small = ImageFont.truetype(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 17)
    except Exception:
        font = small = None
    bd.text((150, 58), "CineFinder", fill=(255, 255, 255), font=font)
    bd.text((152, 104), "Movies · Series · Live TV",
            fill=(196, 181, 253), font=small)
    drawable = os.path.join(here, "..", "android", "app", "src", "main",
                            "res", "drawable")
    os.makedirs(drawable, exist_ok=True)
    banner.save(os.path.join(drawable, "tv_banner.png"))
    print("icons written to", assets)


if __name__ == "__main__":
    main()
