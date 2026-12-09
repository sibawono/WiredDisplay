#!/usr/bin/env python3
"""Draws the DMG window background (1x and 2x PNG) for scripts/build-dmg.sh.

Layout (points, 640 x 500 below Finder's title bar), matched by the Finder positions in
build-dmg.sh (icon centres, 96 pt icons):
  - header: "WiredDisplay" and "Drag to Applications to install" (no version: the disk's own
    name, shown in Finder's title bar, carries it);
  - main row (y 196): WiredDisplayHost (x 170) -> Applications (x 470), each in a drop frame,
    with a curved arrow between them;
  - a divider, then the Extras folder (x 150, y 398) beside a short text block.
Style: the host's Setup Assistant in Dark Mode on a deep blue (SF Pro, accent blue, tag capsule).
Usage: make-background.py <out-dir>   (writes background.png and background@2x.png)
"""
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 640, 500
FONT = "/System/Library/Fonts/SFNS.ttf"
INK = (255, 255, 255)
MUTED = (174, 186, 208)
BLUE = (64, 156, 255)
TAG_FG = (115, 199, 255)
TAG_BG = (22, 62, 118)
# Finder draws item names itself, black (Light Mode) or white (Dark Mode). Every name sits on
# a plate of luminance ~0.18, which keeps either at 4.5:1 or more (WCAG AA). The main step
# stands out through its drop frames instead of a brighter plate.
PLATE = (66, 118, 196)
LABEL_DY = 64            # name centre below the icon centre (96 pt icons, 12 pt names)
MAIN_Y = 196
MAIN = [(170, "WiredDisplayHost"), (470, "Applications")]
EXTRAS = (150, 398, "Extras")
SCALE = 1

def font(size, weight):
    """size: pixels at the current SCALE; SF's optical size follows the point size."""
    f = ImageFont.truetype(FONT, size)
    try:
        # SF axes: width, optical size, grade, weight.
        f.set_variation_by_axes([100, max(17, min(96, size / SCALE)), 400, weight])
    except Exception:
        pass
    return f

def bezier(p0, p1, p2, n=200):
    return [((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1])
            for t in (i / n for i in range(n + 1))]

def draw(scale):
    global SCALE
    SCALE = scale
    s = lambda v: v * scale
    img = Image.new("RGB", (int(s(W)), int(s(H))))
    top, bottom = (12, 34, 74), (6, 18, 44)
    col = Image.new("RGB", (1, img.height))
    for y in range(img.height):
        t = y / (img.height - 1)
        col.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    img = col.resize(img.size)
    # Accent-blue glow behind the main row.
    glow = Image.new("L", img.size, 0)
    ImageDraw.Draw(glow).ellipse((s(90), s(110), s(550), s(290)), fill=95)
    glow = glow.filter(ImageFilter.GaussianBlur(s(55)))
    img = Image.composite(Image.new("RGB", img.size, (24, 100, 214)), img, glow)
    img = img.convert("RGBA")
    over = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(over)

    d.text((s(W / 2), s(40)), "WiredDisplay", font=font(s(22), 700), fill=INK, anchor="mm")
    d.text((s(W / 2), s(66)), "Drag to Applications to install", font=font(s(13), 400), fill=MUTED, anchor="mm")

    # Drop frames around the main row's icons and names.
    for x, _ in MAIN:
        d.rounded_rectangle((s(x - 82), s(MAIN_Y - 76), s(x + 82), s(MAIN_Y + LABEL_DY + 20)),
                            radius=s(22), fill=(255, 255, 255, 14), outline=(120, 180, 255, 90), width=max(1, int(s(1.5))))

    # Curved arrow: a dashed arc and a round-cornered head.
    w = s(6)
    p0, p1, p2 = (s(264), s(MAIN_Y + 8)), (s(300), s(MAIN_Y - 32)), (s(374), s(MAIN_Y - 6))
    # Stop the dashes short of the tip; the head sits on the curve's end, along its tangent.
    pts = bezier(p0, p1, p2)[:-24]
    seg, gap, acc, on = s(13), s(8), 0.0, True
    for a, b in zip(pts, pts[1:]):
        step = ((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2) ** 0.5
        if on:
            d.line((a, b), fill=BLUE + (255,), width=int(w))
            d.ellipse((a[0] - w / 2, a[1] - w / 2, a[0] + w / 2, a[1] + w / 2), fill=BLUE + (255,))
        acc += step
        if acc >= (seg if on else gap):
            acc, on = 0.0, not on
    tx_, ty_ = p2[0] - p1[0], p2[1] - p1[1]
    ln = (tx_ ** 2 + ty_ ** 2) ** 0.5
    ux, uy = tx_ / ln, ty_ / ln          # tangent at the end
    nx, ny = -uy, ux                     # its normal
    L, Wh = s(22), s(12)
    tip = (p2[0] + ux * s(4), p2[1] + uy * s(4))
    base = (tip[0] - ux * L, tip[1] - uy * L)
    head = [tip, (base[0] + nx * Wh, base[1] + ny * Wh), (base[0] - nx * Wh, base[1] - ny * Wh)]
    d.polygon(head, fill=BLUE + (255,))
    d.line(head + [head[0]], fill=BLUE + (255,), width=int(s(3)), joint="curve")

    # Name plates (sized to Finder's 12 pt names).
    name = font(s(12), 400)
    for x, y, label, fill in [(x, MAIN_Y, l, PLATE) for x, l in MAIN] + [EXTRAS + (PLATE,)]:
        half = d.textlength(label, font=name) / 2 + s(12)
        d.rounded_rectangle((s(x) - half, s(y + LABEL_DY - 10), s(x) + half, s(y + LABEL_DY + 10)),
                            radius=s(10), fill=fill + (255,))

    # Divider, then the Extras text block beside the folder.
    d.line((s(60), s(318), s(W - 60), s(318)), fill=(40, 62, 100, 255), width=max(1, int(s(1))))
    tag = font(s(10), 600)
    label = "ALSO ON THIS DISK"
    tx, ty = s(250), s(370)
    tw = d.textlength(label, font=tag)
    d.rounded_rectangle((tx, ty - s(9), tx + tw + s(18), ty + s(9)), radius=s(9), fill=TAG_BG + (255,))
    d.text((tx + s(9), ty), label, font=tag, fill=TAG_FG + (255,), anchor="lm")
    body = font(s(12), 400)
    d.text((tx, s(396)), "SignRelay: signs and installs the iPad app", font=body, fill=INK + (235,), anchor="lm")
    d.text((tx, s(416)), "README and Panduan Instalasi", font=body, fill=MUTED + (255,), anchor="lm")
    return Image.alpha_composite(img, over).convert("RGB")

out = sys.argv[1]
draw(1).save(f"{out}/background.png", dpi=(72, 72))
draw(2).save(f"{out}/background@2x.png", dpi=(144, 144))
