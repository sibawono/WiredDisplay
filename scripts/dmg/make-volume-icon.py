#!/usr/bin/env python3
"""Draws the DMG's volume icon: macOS's own removable-drive icon with the WiredDisplay
artwork printed on its face.

Usage: make-volume-icon.py <app-icon-1024.png> <drive-1024.png> <out.iconset>
The drive comes from the building Mac (IOStorageFamily's Removable.icns, extracted by
build-dmg.sh) and is not stored in this repository. The label is the app icon's own artwork
(its blue gradient and two windows) without the squircle edge. It covers the drive's arrow
and ends in a soft curve above the silver lower face and the lip.
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFilter

N = 1024
# The drive's face at 1024 px (measured): x 152-871, y 73-845, with side bevels ~30 px.
LABEL = (182, 90, 842, 668)   # the label's box on the face
CORNER = 46

def label_mask(w, h):
    m = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle((0, 0, w - 1, int(h * 0.80)), radius=CORNER, fill=255,
                        corners=(True, True, False, False))
    # The bottom edge bows down in the middle, as a printed label wrapping the face.
    d.ellipse((-int(w * 0.30), int(h * 0.55), int(w * 1.30), h - 1), fill=255)
    return m.filter(ImageFilter.GaussianBlur(1.2))

def compose(app_path, drive_path):
    drive = Image.open(drive_path).convert("RGBA").resize((N, N), Image.LANCZOS)
    app = Image.open(app_path).convert("RGBA")
    x0, y0, x1, y1 = LABEL
    w, h = x1 - x0, y1 - y0
    # The icon's inner artwork (inside its squircle), scaled to the label's width.
    art = app.crop((112, 112, 912, 912)).resize((w, w), Image.LANCZOS).crop((0, 0, w, h))
    # A gentle sheen from the top, as the drive's own face has.
    sheen = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    for y in range(int(h * 0.35)):
        sd.line((0, y, w, y), fill=(255, 255, 255, int(46 * (1 - y / (h * 0.35)))))
    art = Image.alpha_composite(art, sheen)
    drive.paste(art, (x0, y0), label_mask(w, h))
    # A fine inner edge so the label reads as part of the face.
    edge = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    em = label_mask(w, h)
    outline = em.filter(ImageFilter.FIND_EDGES).point(lambda v: 60 if v > 20 else 0)
    edge.paste((0, 40, 90, 255), (x0, y0), outline)
    return Image.alpha_composite(drive, edge)

app_png, drive_png, out = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(out, exist_ok=True)
icon = compose(app_png, drive_png)
for pt in (16, 32, 128, 256, 512):
    icon.resize((pt, pt), Image.LANCZOS).save(f"{out}/icon_{pt}x{pt}.png")
    icon.resize((pt * 2, pt * 2), Image.LANCZOS).save(f"{out}/icon_{pt}x{pt}@2x.png")
