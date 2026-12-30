#!/usr/bin/env python3
"""Genera l'icona di Ciak: la tavoletta a strisce sopra la lavagna, e il punto rosso di registrazione.

    python3 Tools/make_icon.py
"""

import math
import os
from PIL import Image, ImageDraw

SIZE = 1024
SS = 4

SLATE = "#1C2321"
STRIPE_DARK = "#324039"
CHALK = "#EEF0EA"
RED = "#EE6A50"

TILT = -9          # gradi: la tavoletta appena sollevata
BAND = (150, 470)  # bordi della tavoletta, prima dell'inclinazione
STRIPE = 178


def build():
    s = SIZE * SS
    image = Image.new("RGB", (s, s), SLATE)
    draw = ImageDraw.Draw(image)

    def turn(x, y):
        a = math.radians(TILT)
        dx, dy = x - SIZE / 2, y - SIZE / 2
        return ((SIZE / 2 + dx * math.cos(a) - dy * math.sin(a)) * SS,
                (SIZE / 2 + dx * math.sin(a) + dy * math.cos(a)) * SS)

    top, bottom = BAND
    draw.polygon([turn(-300, top), turn(1324, top), turn(1324, bottom), turn(-300, bottom)], fill=STRIPE_DARK)
    slant = (bottom - top) * 0.6
    x = -560
    while x < 1500:
        draw.polygon([turn(x, bottom), turn(x + slant, top), turn(x + slant + STRIPE, top),
                      turn(x + STRIPE, bottom)], fill=CHALK)
        x += STRIPE * 2

    r, cx, cy = 118, 700, 762
    draw.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=RED)
    return image.resize((SIZE, SIZE), Image.LANCZOS)


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    icon = build()
    icon.save(os.path.join(root, "Ciak", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png"), "PNG")

    os.makedirs(os.path.join(root, "Tools", "preview"), exist_ok=True)
    sheet = Image.new("RGB", (900, 560), "#777777")
    x = 30
    for px in (480, 180, 80, 40):
        mask = Image.new("L", (px * 4, px * 4), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, px * 4 - 1, px * 4 - 1], radius=int(px * 0.9), fill=255)
        sheet.paste(icon.resize((px, px), Image.LANCZOS), (x, 40), mask.resize((px, px), Image.LANCZOS))
        x += px + 24
    sheet.save(os.path.join(root, "Tools", "preview", "icon-preview.png"), "PNG")
