"""Draws the Better AH logo (D5, bars in a coin) (better-ah.svg) as Windows .ico files with Pillow (#383).

Run from the repo root: python3 assets/logo/make-icons.py
Writes assets/logo/better-ah.ico, better-ah-error.ico (red dot: failed sync) and
better-ah-update.ico (blue dot: update waiting),
each with 16, 20, 24, 32, 48, 64 and 256 px images.
"""
from pathlib import Path
from PIL import Image, ImageDraw

NAVY, GOLD, EDGE = "#1d3557", "#f1c453", "#b8860b"
# Badges: red for a failed or stalled sync, blue for an update waiting (#389).
BADGES = {"error": "#e81123", "update": "#0078d4"}
SIZES = [16, 20, 24, 32, 48, 64, 256]
HERE = Path(__file__).parent


def draw(size, badge):
    s = 1024  # drawn large on a 32-unit grid, then scaled down
    u = s / 32
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([1 * u, 1 * u, 31 * u, 31 * u], radius=7 * u, fill=NAVY)
    d.ellipse([4 * u, 4 * u, 28 * u, 28 * u], fill=GOLD, outline=EDGE, width=int(1.2 * u))
    # Price bars cut out of the coin (better-ah.svg).
    for x, y, h in [(9, 16, 7), (14.4, 10, 13), (19.8, 14, 9)]:
        d.rounded_rectangle([x * u, y * u, (x + 3.2) * u, (y + h) * u], radius=1 * u, fill=NAVY)
    if badge:
        d.ellipse([19 * u, 19 * u, 32 * u, 32 * u], fill=BADGES[badge], outline=NAVY, width=int(1.5 * u))
    return img.resize((size, size), Image.LANCZOS)


for name, badge in [("better-ah.ico", None), ("better-ah-error.ico", "error"), ("better-ah-update.ico", "update")]:
    images = [draw(n, badge) for n in SIZES]
    images[-1].save(HERE / name, sizes=[(n, n) for n in SIZES], append_images=images[:-1])
    draw(256, badge).save(HERE / name.replace(".ico", ".png"))
print("ok")
