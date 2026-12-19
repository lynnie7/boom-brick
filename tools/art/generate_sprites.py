#!/usr/bin/env python3
"""Generate the Boom Brick V1 sprites (players are chibi monkeys).

Everything is drawn at 2x (128 px per cell) with flat masks, then reduced to
64 px with LANCZOS for clean antialiasing.

Usage:
    python3 tools/art/generate_sprites.py            # sprites + previews
    python3 tools/art/generate_sprites.py --no-preview
"""
import math
import random
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "sprites"
FONTS_OUT = ROOT / "game" / "assets" / "fonts"
ART = ROOT / "tools" / "art"
LOGO_FONT = FONTS_OUT / "luckiest_guy" / "luckiest_guy_regular.ttf"

CELL = 64
S = 2               # supersampling factor
PORTRAIT = 384
HI = CELL * S       # 128: drawing size of one cell
OUTLINE = 3 * S     # outline thickness at hi-res

PAL = {
    "ink": "#2B1D2E",        # outline, pupils
    "white": "#FFFFFF",
    "cream": "#FFF4D6",

    "grass": "#9BD25A",
    "grass_alt": "#8CC84E",
    "grass_dark": "#74B23E",
    "grass_light": "#B9E27F",

    "stone": "#8E9DB4",
    "stone_light": "#B9C5D8",
    "stone_dark": "#66758F",
    "stone_deep": "#4A566E",
    "moss": "#5DAA3C",
    "moss_light": "#86C94F",

    "wood": "#E58A3A",
    "wood_light": "#F7B469",
    "wood_dark": "#B65E26",
    "wood_deep": "#86401C",
    "nail": "#5A3A2A",

    "bomb": "#33304A",
    "bomb_light": "#615D80",
    "fuse": "#D6B07A",
    "spark_core": "#FFF6B0",
    "spark": "#FFD93D",
    "spark_out": "#FF8C1A",

    "smoke": "#C9CCD6",
    "smoke_light": "#ECEEF3",
    "smoke_dark": "#9599A8",

    "badge_bomb": "#9361DB",
    "badge_flame": "#FF6A3D",
    "badge_speed": "#25B8E0",
    "badge_glove": "#F25AB4",
    "badge_skate": "#FFC233",
    "badge_blowgun": "#1FC9A5",
    "badge_mine": "#4E5BE0",
    "badge_hammer": "#D6304F",
    "badge_pineapple": "#9A5A34",

    "dirt": "#8B5A3C",
    "dirt_light": "#A8734B",
    "dirt_dark": "#664029",
    "banana": "#FFD93D",
    "banana_light": "#FFEB85",
    "banana_dark": "#E0A416",
    "banana_tip": "#6B4A2B",
    "bamboo": "#A8D65A",
    "bamboo_light": "#D8F293",
    "bamboo_dark": "#5F9A2E",
    "fluff": "#FF5A7A",
    "fluff_light": "#FFB3C2",
    "pine": "#F7B733",
    "pine_light": "#FFE07A",
    "pine_dark": "#C97A1A",
    "crown": "#7ED957",
    "crown_dark": "#3E9A45",
    "target": "#FF5A3C",
    "trunk": "#C49560",
    "trunk_dark": "#8E6438",
    "water": "#3CCFD6",
    "water_light": "#8CEBE8",
    "water_deep": "#1FA7BF",
    "foam": "#EFFFFB",
    "sand": "#EEE0A6",
    "rock": "#A99F90",
    "rock_light": "#CDC5B4",
    "rock_dark": "#7A7165",
    "rock_deep": "#554E45",

    "fire_ink": "#5C1A2B",

    "sky_top": "#5EC8F2",
    "sky_bottom": "#D7F5FF",
    "hill_far": "#9ED67A",
    "hill_mid": "#6DBE57",
    "hill_near": "#46A048",
    "jungle_dark": "#2F7A3E",
    "leaf": "#3E9A45",
    "leaf_light": "#62C15A",
}

PLAYERS = {
    "red":    ("#EE4B4B", "#FF8A80", "#B02A3A"),
    "blue":   ("#3F86F0", "#86B8FF", "#2552AE"),
    "green":  ("#21B573", "#6FE0A8", "#14805A"),
    "yellow": ("#FFCC33", "#FFE88A", "#D99A12"),
}


def rgba(c, a=255):
    if isinstance(c, tuple):
        return c if len(c) == 4 else tuple(c) + (a,)
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), a)


def shade(c, f):
    """Multiply (f<1) or lighten toward white (f>1)."""
    r, g, b, a = rgba(c) if isinstance(c, str) else c
    if f < 1:
        return (int(r * f), int(g * f), int(b * f), a)
    t = f - 1
    return (int(r + (255 - r) * t), int(g + (255 - g) * t), int(b + (255 - b) * t), a)


def mask(size):
    m = Image.new("L", size, 0)
    return m, ImageDraw.Draw(m)


def dilate(m, px):
    if px <= 0:
        return m
    # Two passes of a small filter are faster than one huge filter.
    out = m
    left = px
    while left > 0:
        step = min(left, 3)
        out = out.filter(ImageFilter.MaxFilter(step * 2 + 1))
        left -= step
    return out


def erode(m, px):
    out = m
    left = px
    while left > 0:
        step = min(left, 3)
        out = out.filter(ImageFilter.MinFilter(step * 2 + 1))
        left -= step
    return out


def shift(m, dx, dy):
    out = Image.new("L", m.size, 0)
    out.paste(m, (dx, dy))
    return out


def inter(a, b):
    return ImageChops.multiply(a, b)


def minus(a, b):
    return ImageChops.subtract(a, b)


def union(a, b):
    return ImageChops.lighter(a, b)


def paint(img, m, color, alpha=255):
    col = rgba(color) if isinstance(color, str) else color
    layer = Image.new("RGBA", img.size, col[:3] + (255,))
    a = m if alpha == 255 else m.point(lambda v: v * alpha // 255)
    layer.putalpha(a)
    img.alpha_composite(layer)


def outlined(img, m, fill, width=OUTLINE, ink=None):
    paint(img, dilate(m, width), ink or PAL["ink"])
    paint(img, m, fill)


def soft(m, radius):
    return m.filter(ImageFilter.GaussianBlur(radius))


def top_highlight(img, m, color, depth, alpha=150, blur=2):
    band = minus(m, shift(m, 0, depth))
    paint(img, inter(soft(band, blur), m), color, alpha)


def bottom_shade(img, m, color, depth, alpha=140, blur=2):
    band = minus(m, shift(m, 0, -depth))
    paint(img, inter(soft(band, blur), m), color, alpha)


def down(img, size=None):
    w, h = img.size
    size = size or (w // S, h // S)
    return img.resize(size, Image.LANCZOS)


def new(w=HI, h=HI):
    return Image.new("RGBA", (w, h), (0, 0, 0, 0))


def save(img, name):
    OUT.mkdir(parents=True, exist_ok=True)
    img.save(OUT / name, optimize=True)
    return OUT / name


def draw_floor(base, seed):
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    d = ImageDraw.Draw(img)
    blot, bd = mask((HI, HI))
    for _ in range(7):
        x, y, r = rnd.randint(10, 118), rnd.randint(10, 118), rnd.randint(8, 16)
        bd.ellipse((x - r, y - r * 0.7, x + r, y + r * 0.7), fill=255)
    paint(img, soft(blot, 6), PAL["grass_light"], 45)
    for _ in range(9):
        x, y = rnd.randint(14, 114), rnd.randint(16, 112)
        for k in (-4, 0, 4):
            h = rnd.randint(6, 10)
            d.line((x + k, y, x + k + k // 2, y - h), fill=rgba(PAL["grass_dark"]), width=3)
    for _ in range(5):
        x, y = rnd.randint(12, 116), rnd.randint(12, 116)
        d.ellipse((x - 2, y - 2, x + 2, y + 2), fill=rgba(PAL["grass_light"]))
    return down(img)


def block_masks():
    body, bd = mask((HI, HI))
    bd.rounded_rectangle((OUTLINE, OUTLINE, HI - 1 - OUTLINE, HI - 1 - OUTLINE), radius=14, fill=255)
    top, td = mask((HI, HI))
    td.rounded_rectangle((OUTLINE, OUTLINE, HI - 1 - OUTLINE, 44), radius=14, fill=255)
    top = inter(top, body)
    return body, top


def draw_wall(dark=False):
    img = new()
    body, top = block_masks()
    face = minus(body, top)
    k = 0.78 if dark else 1.0
    stone = shade(PAL["stone"], k)
    stone_light = shade(PAL["stone_light"], k)
    stone_dark = shade(PAL["stone_dark"], k)
    stone_deep = shade(PAL["stone_deep"], k)

    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, face, stone)
    paint(img, top, stone_light)
    edge, ed = mask((HI, HI))
    ed.rectangle((0, 42, HI, 47), fill=255)
    paint(img, inter(edge, body), stone_dark)

    d = ImageDraw.Draw(img)
    if dark:
        ink = stone_deep
        for y in (70, 96):
            d.line((12, y, 116, y), fill=ink, width=4)
        for x in (40, 88):
            d.line((x, 47, x, 70), fill=ink, width=4)
        for x in (64,):
            d.line((x, 70, x, 96), fill=ink, width=4)
        for x in (40, 88):
            d.line((x, 96, x, 118), fill=ink, width=4)
        for y in (50, 74, 100):
            d.line((14, y, 114, y), fill=shade(stone, 1.18), width=2)
    else:
        ink = stone_deep
        d.line((30, 62, 40, 76, 36, 88), fill=ink, width=4, joint="curve")
        d.line((84, 96, 96, 86, 108, 92), fill=ink, width=4, joint="curve")
        d.line((70, 58, 76, 66), fill=ink, width=3)
        for (x, y) in ((58, 82), (92, 64), (46, 104)):
            d.ellipse((x - 5, y - 4, x + 5, y + 4), fill=stone_light)
            d.ellipse((x - 5, y - 1, x + 5, y + 5), fill=stone_dark)
            d.ellipse((x - 4, y - 4, x + 4, y + 2), fill=stone_light)
        for (x, y) in ((34, 22), (86, 18), (100, 30)):
            d.ellipse((x - 4, y - 3, x + 4, y + 3), fill=shade(stone_light, 1.25))
        moss, md = mask((HI, HI))
        md.ellipse((2, 2, 50, 30), fill=255)
        md.ellipse((26, 26, 50, 56), fill=255)
        md.ellipse((8, 22, 26, 62), fill=255)
        md.ellipse((84, 100, 140, 140), fill=255)
        moss = inter(moss, body)
        paint(img, moss, PAL["moss"])
        top_highlight(img, moss, PAL["moss_light"], 6, alpha=255, blur=1)
    bottom_shade(img, body, stone_deep, 12, alpha=150)
    top_highlight(img, top, "#FFFFFF", 6, alpha=90)
    return down(img)


def draw_brick():
    """Wooden crate: planks, frame and a diagonal brace. Reads as breakable."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, PAL["wood"])
    paint(img, top, PAL["wood_light"])
    d = ImageDraw.Draw(img)
    for y in (68, 92):
        d.line((14, y, 114, y), fill=rgba(PAL["wood_dark"]), width=3)
    rnd = random.Random(7)
    for _ in range(8):
        x, y = rnd.randint(22, 100), rnd.randint(52, 112)
        d.line((x, y, x + rnd.randint(8, 16), y), fill=shade(PAL["wood_dark"], 1.1), width=2)
    frame, fd = mask((HI, HI))
    fd.rectangle((0, 44, HI, 56), fill=255)          # top rail
    fd.rectangle((0, 108, HI, HI), fill=255)         # bottom rail
    fd.rectangle((0, 44, 20, HI), fill=255)          # left post
    fd.rectangle((108, 44, HI, HI), fill=255)        # right post
    fd.polygon([(18, 104), (30, 108), (110, 58), (98, 52)], fill=255)  # brace
    frame = inter(frame, body)
    paint(img, dilate(frame, 2), PAL["wood_deep"])
    paint(img, frame, PAL["wood_light"])
    paint(img, minus(frame, shift(frame, 0, -3)), PAL["wood_dark"], 200)
    d.line((44, 10, 44, 42), fill=rgba(PAL["wood"]), width=3)
    d.line((84, 10, 84, 42), fill=rgba(PAL["wood"]), width=3)
    d.line((8, 44, 120, 44), fill=rgba(PAL["wood_deep"]), width=3)
    for (x, y) in ((12, 50), (116, 50), (12, 114), (116, 114)):
        d.ellipse((x - 3, y - 3, x + 3, y + 3), fill=rgba(PAL["nail"]))
    bottom_shade(img, body, PAL["wood_deep"], 10, alpha=140)
    top_highlight(img, top, "#FFFFFF", 6, alpha=90)
    return down(img)


def draw_stone_block():
    """Sudden-death block: heavy dark slate with iron corner plates. Reads as permanent."""
    img = new()
    body, top = block_masks()
    face = minus(body, top)
    k = 0.66
    stone = shade(PAL["stone"], k)
    stone_light = shade(PAL["stone_light"], k)
    stone_dark = shade(PAL["stone_dark"], k)
    stone_deep = shade(PAL["stone_deep"], k)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, face, stone)
    paint(img, top, stone_light)
    edge, ed = mask((HI, HI))
    ed.rectangle((0, 42, HI, 47), fill=255)
    paint(img, inter(edge, body), stone_dark)
    panel, pd = mask((HI, HI))
    pd.rounded_rectangle((26, 58, 102, 108), radius=8, fill=255)
    paint(img, dilate(panel, 3), stone_deep)
    paint(img, panel, shade(stone, 0.9))
    top_highlight(img, panel, stone_dark, 6, alpha=200, blur=1)
    bottom_shade(img, panel, stone_light, 4, alpha=120, blur=1)
    d = ImageDraw.Draw(img)
    d.line((40, 70, 88, 96), fill=stone_deep, width=4)
    d.line((88, 70, 40, 96), fill=stone_deep, width=4)
    plates, pl = mask((HI, HI))
    for (x0, y0, x1, y1) in ((OUTLINE, 47, 24, 68), (104, 47, HI - 1 - OUTLINE, 68),
                             (OUTLINE, 98, 24, HI - 1 - OUTLINE), (104, 98, HI - 1 - OUTLINE, HI - 1 - OUTLINE)):
        pl.rectangle((x0, y0, x1, y1), fill=255)
    plates = inter(plates, body)
    paint(img, dilate(plates, 2), PAL["ink"])
    paint(img, plates, "#5C6170")
    top_highlight(img, plates, "#9AA0B0", 3, alpha=220, blur=1)
    for (x, y) in ((14, 57), (114, 57), (14, 108), (114, 108)):
        d.ellipse((x - 3, y - 3, x + 3, y + 3), fill=rgba("#C9CEDA"))
    for (x, y) in ((34, 20), (80, 16), (98, 30)):
        d.ellipse((x - 4, y - 3, x + 4, y + 3), fill=shade(stone_light, 1.2))
    bottom_shade(img, body, stone_deep, 12, alpha=170)
    top_highlight(img, top, "#FFFFFF", 6, alpha=70)
    return down(img)


def draw_spark(size_hi, cx, cy, r, img=None):
    own = img is None
    if own:
        img = new(size_hi, size_hi)
    pts_out, pts_in = [], []
    n = 8
    for i in range(n * 2):
        a = math.pi * i / n - math.pi / 2
        rr = r if i % 2 == 0 else r * 0.45
        pts_out.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
        rr2 = r * 0.62 if i % 2 == 0 else r * 0.3
        pts_in.append((cx + rr2 * math.cos(a), cy + rr2 * math.sin(a)))
    d = ImageDraw.Draw(img)
    d.polygon(pts_out, fill=rgba(PAL["spark_out"]))
    d.polygon(pts_in, fill=rgba(PAL["spark"]))
    c = r * 0.22
    d.ellipse((cx - c, cy - c, cx + c, cy + c), fill=rgba(PAL["spark_core"]))
    return img


def draw_bomb(with_spark=False):
    img = new()
    cx, cy, r = 62, 74, 40
    body, bd = mask((HI, HI))
    bd.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    cap, cd = mask((HI, HI))
    cd.polygon([(78, 28), (96, 38), (88, 52), (70, 42)], fill=255)
    fuse, fd = mask((HI, HI))
    fd.line((86, 34, 94, 22, 104, 16, 110, 18), fill=255, width=6, joint="curve")

    paint(img, dilate(union(union(body, cap), fuse), OUTLINE), PAL["ink"])
    paint(img, fuse, PAL["fuse"])
    paint(img, cap, PAL["bomb_light"])
    paint(img, body, PAL["bomb"])
    bottom_shade(img, body, "#000000", 10, alpha=110)
    hl, hd = mask((HI, HI))
    hd.ellipse((cx - 28, cy - 30, cx - 4, cy - 12), fill=255)
    paint(img, soft(hl, 2), PAL["bomb_light"], 255)
    hl2, hd2 = mask((HI, HI))
    hd2.ellipse((cx - 24, cy - 27, cx - 14, cy - 20), fill=255)
    paint(img, hl2, "#FFFFFF", 220)
    if with_spark:
        draw_spark(HI, 110, 17, 12, img)
    return down(img)


FUR = ("#8A5A3B", "#B07A50", "#5E3A26")        # fur, fur light, fur dark
SKIN = ("#F6D3A4", "#FFE8C6", "#D9A877")       # face mask, light, dark
BLUSH = "#FF8F8F"
# Bot monkeys: robot parts. LED cyan stands apart from all four player colours.
LED = ("#5CF2FF", "#D8FDFF", "#1C9DB8")         # glow, light, dark
METAL = ("#B7C2D0", "#E6ECF3", "#6E7C90")       # body, light, dark
BOT_LEVELS = ("easy", "normal", "hard")         # eye shapes: round, square, slanted


def draw_bot_eye(d, cx, cy, hk, far, inner, level):
    """One LED eye of a bot monkey. inner: +1 or -1, the side toward the nose."""
    rx = (7.5 if far else 9) * hk
    ry = 10 * hk
    inset = 3.5 * hk
    ink, glow, glow_l = rgba(PAL["ink"]), rgba(LED[0]), rgba(LED[1])

    def shape(px, py, fill):
        if level == "easy":
            d.ellipse((cx - px, cy - py, cx + px, cy + py), fill=fill)
        elif level == "normal":
            d.rounded_rectangle((cx - px, cy - py, cx + px, cy + py), radius=2.5 * hk, fill=fill)
        else:                                       # angry: the top edge drops toward the nose
            out, inn = cx - inner * px, cx + inner * px
            d.polygon([(out, cy - py), (inn, cy - py + 8 * hk), (inn, cy + py), (out, cy + py)], fill=fill)

    shape(rx, ry, ink)
    shape(rx - inset, ry - inset, glow)
    hx = cx - inner * 2 * hk
    d.ellipse((hx - 2 * hk, cy + 1 * hk, hx + 2 * hk, cy + 5 * hk), fill=glow_l)


def draw_monkey(color, facing, sz=HI, head_only=False, bot=None, head_r=46):
    """facing: down, up, left, right. Coordinates are written for a 128 canvas.

    Left is the mirror of right. The head is ~72 % of the sprite height.
    bot: None for a human, or a BOT_LEVELS name for a robot monkey (antenna, ear bolts, LED eyes).
    head_r: head radius when head_only; 41 or less keeps the ears and headband knot inside the canvas.
    """
    if facing == "left":
        return draw_monkey(color, "right", sz, head_only, bot, head_r).transpose(Image.FLIP_LEFT_RIGHT)
    body_c, light_c, dark_c = PLAYERS[color] if isinstance(color, str) else color
    fur, fur_l, fur_d = FUR
    skin, skin_l, skin_d = SKIN
    k = sz / 128.0

    def P(*v):
        return tuple(x * k for x in v)

    def ell(d, cx, cy, rx, ry):
        d.ellipse(P(cx - rx, cy - ry, cx + rx, cy + ry), fill=255)

    ow = max(2, round(OUTLINE * k))
    img = new(sz, sz)
    side = facing == "right"
    hx, hy, hr = 64, (60 if head_only else 50), (head_r if head_only else 41)
    hk = hr / 41.0                       # head features scale with the head

    def H(x, y):                        # head-local -> canvas
        return hx + x * hk, hy + y * hk

    if not head_only:
        tail, td = mask((sz, sz))
        if facing == "up":
            td.line(P(64, 110, 70, 118, 82, 116, 86, 104, 78, 98, 72, 104), fill=255,
                    width=round(6 * k), joint="curve")
        elif side:
            td.line(P(44, 108, 30, 112, 20, 104, 22, 92, 32, 92, 32, 100), fill=255,
                    width=round(6 * k), joint="curve")
        else:
            td.line(P(82, 108, 98, 110, 108, 100, 104, 90, 96, 92, 98, 98), fill=255,
                    width=round(6 * k), joint="curve")
        shirt, sd = mask((sz, sz))
        bx = 4 if side else 0
        sd.rounded_rectangle(P(44 + bx, 84, 84 + bx, 114), radius=12 * k, fill=255)
        arms, ad = mask((sz, sz))
        if side:
            ell(ad, 74, 100, 7, 9)
        else:
            ell(ad, 41, 99, 7, 9)
            ell(ad, 87, 99, 7, 9)
        feet, fd = mask((sz, sz))
        if side:
            ell(fd, 58, 117, 10, 6)
            ell(fd, 80, 117, 10, 6)
        else:
            ell(fd, 52, 117, 9, 6)
            ell(fd, 76, 117, 9, 6)
        paint(img, dilate(union(union(union(tail, shirt), arms), feet), ow), PAL["ink"])
        paint(img, tail, fur)
        paint(img, feet, skin_d)
        top_highlight(img, feet, skin_l, round(3 * k), alpha=160, blur=k)
        paint(img, shirt, body_c)
        top_highlight(img, shirt, light_c, round(8 * k), alpha=150, blur=2 * k)
        bottom_shade(img, shirt, dark_c, round(6 * k), alpha=170, blur=2 * k)
        paint(img, dilate(arms, max(1, ow // 2)), PAL["ink"])
        paint(img, arms, fur)
        hands, hd_ = mask((sz, sz))
        if side:
            ell(hd_, 75, 104, 5, 5)
        else:
            ell(hd_, 41, 104, 5, 5)
            ell(hd_, 87, 104, 5, 5)
        paint(img, inter(hands, arms), skin)

    head, hd = mask((sz, sz))
    hd.ellipse(P(hx - hr, hy - hr * 0.96, hx + hr, hy + hr * 0.96), fill=255)
    ears, ed = mask((sz, sz))
    inner_ears, ied = mask((sz, sz))
    if facing == "down":
        ear_pts = [(-40, 4), (40, 4)]
    elif facing == "up":
        ear_pts = [(-40, 2), (40, 2)]
    else:
        ear_pts = []                     # side ear is drawn on the head below
    for (ex, ey) in ear_pts:
        cx, cy = H(ex, ey)
        ell(ed, cx, cy, 13 * hk, 13 * hk)
        if facing != "up":
            ell(ied, cx, cy, 7.5 * hk, 7.5 * hk)
    band, bnd = mask((sz, sz))
    by0, by1 = H(0, -32)[1], H(0, -17)[1]
    if facing == "down":
        bnd.polygon([P(0, by0 + 4 * hk), P(128, by0 + 4 * hk), P(128, by1 + 4 * hk), P(0, by1 + 4 * hk)], fill=255)
    elif facing == "up":
        bnd.polygon([P(0, by0 + 2 * hk), P(128, by0 + 2 * hk), P(128, by1 + 2 * hk), P(0, by1 + 2 * hk)], fill=255)
    else:
        bnd.polygon([P(0, by0 - 2 * hk), P(128, by0 + 8 * hk), P(128, by1 + 8 * hk), P(0, by1 - 2 * hk)], fill=255)
    band = inter(band, head)
    tails, tld = mask((sz, sz))
    if facing == "up":
        kx, ky = H(0, -22)
        tld.polygon([P(kx - 2, ky), P(kx - 20 * hk, ky + 14 * hk), P(kx - 12 * hk, ky + 20 * hk)], fill=255)
        tld.polygon([P(kx + 2, ky), P(kx + 20 * hk, ky + 14 * hk), P(kx + 12 * hk, ky + 20 * hk)], fill=255)
        ell(tld, kx, ky, 7 * hk, 6 * hk)
    elif side:
        kx, ky = H(-38, -24)
        tld.polygon([P(kx + 4, ky - 4), P(kx - 18 * hk, ky - 10 * hk), P(kx - 14 * hk, ky + 2 * hk)], fill=255)
        tld.polygon([P(kx + 4, ky + 2), P(kx - 16 * hk, ky + 12 * hk), P(kx - 8 * hk, ky + 18 * hk)], fill=255)
        ell(tld, kx, ky, 7 * hk, 7 * hk)
    else:
        kx, ky = H(36, -26)
        tld.polygon([P(kx, ky - 4 * hk), P(kx + 20 * hk, ky - 14 * hk), P(kx + 16 * hk, ky - 2 * hk)], fill=255)
        tld.polygon([P(kx, ky + 2 * hk), P(kx + 18 * hk, ky + 8 * hk), P(kx + 10 * hk, ky + 14 * hk)], fill=255)

    if facing == "down":
        paint(img, dilate(tails, ow), PAL["ink"])
        paint(img, tails, body_c)
        paint(img, minus(tails, shift(tails, 0, -round(3 * k))), dark_c, 200)
    if bot:
        # The antenna leans out of the head, away from the headband knot; the head hides its base.
        if facing == "down":
            base, tip = H(-24, -22), H(-44, -36)
        elif facing == "up":
            base, tip = H(24, -22), H(44, -36)
        else:
            base, tip = H(-14, -26), H(-24, -42)
        stick, skd = mask((sz, sz))
        skd.line(P(*base, *tip), fill=255, width=max(2, round(4 * k)))
        bulb, bud = mask((sz, sz))
        ell(bud, *tip, 6 * hk, 6 * hk)
        paint(img, dilate(union(stick, bulb), max(1, ow // 2)), PAL["ink"])
        paint(img, stick, METAL[2])
        paint(img, bulb, LED[0])
        top_highlight(img, bulb, LED[1], round(4 * k), alpha=220, blur=k)
    paint(img, dilate(union(head, ears), ow), PAL["ink"])
    paint(img, ears, fur)
    if bot:
        paint(img, inner_ears, METAL[0])
        top_highlight(img, inner_ears, METAL[1], round(3 * k), alpha=200, blur=k)
        bottom_shade(img, inner_ears, METAL[2], round(3 * k), alpha=200, blur=k)
    else:
        paint(img, inner_ears, skin)
    if facing != "up":
        paint(img, minus(dilate(head, max(1, ow // 2)), head), PAL["ink"])
    paint(img, head, fur)
    top_highlight(img, head, fur_l, round(10 * k * hk), alpha=200, blur=3 * k)
    bottom_shade(img, head, fur_d, round(8 * k * hk), alpha=150, blur=2 * k)

    if side:
        sear, sed = mask((sz, sz))
        ell(sed, *H(-16, 6), 11 * hk, 12 * hk)
        sin_, sid = mask((sz, sz))
        ell(sid, *H(-15, 6), 6 * hk, 7 * hk)
        paint(img, dilate(sear, max(1, ow // 2)), PAL["ink"])
        paint(img, sear, fur)
        paint(img, sin_, METAL[0] if bot else skin)

    face, fcd = mask((sz, sz))
    if facing == "down":
        for ex in (-14, 14):
            ell(fcd, *H(ex, 0), 17 * hk, 18 * hk)
        ell(fcd, *H(0, 18), 27 * hk, 18 * hk)
        eyes = [(-13, 2, 0), (13, 2, 0)]
    elif side:
        ell(fcd, *H(10, 0), 15 * hk, 18 * hk)
        ell(fcd, *H(30, 0), 11 * hk, 17 * hk)
        ell(fcd, *H(25, 18), 22 * hk, 16 * hk)
        eyes = [(10, 2, 0), (32, 2, 1)]       # far eye is narrower
    else:
        eyes = []
    if facing != "up":
        face = inter(face, head)
        paint(img, face, skin)
        top_highlight(img, face, skin_l, round(5 * k * hk), alpha=180, blur=2 * k)
        d = ImageDraw.Draw(img)
        for (ex, ey, far) in eyes:
            cx, cy = H(ex, ey)
            if bot:
                inner = 1 if side or ex < 0 else -1
                draw_bot_eye(d, cx * k, cy * k, hk * k, far, inner, bot)
                continue
            rx = (7.5 if far else 9) * hk
            ry = 11 * hk
            d.ellipse(P(cx - rx, cy - ry, cx + rx, cy + ry), fill=rgba(PAL["ink"]))
            lx = 3 if side else 0
            d.ellipse(P(cx - 4.5 * hk + lx * hk, cy - 8 * hk, cx + 1.5 * hk + lx * hk, cy - 2 * hk),
                      fill=rgba(PAL["white"]))
            d.ellipse(P(cx + 2 * hk + lx * hk, cy + 3 * hk, cx + 5 * hk + lx * hk, cy + 6 * hk),
                      fill=rgba(PAL["white"]))
        blush, bld = mask((sz, sz))
        if facing == "down":
            nx, ny = H(0, 16)
            for bxx in (-24, 24):
                ell(bld, *H(bxx, 15), 6 * hk, 3.5 * hk)
            smile = (nx - 7 * hk, ny + 2 * hk, nx + 7 * hk, ny + 12 * hk)
        else:
            nx, ny = H(36, 16)
            ell(bld, *H(16, 16), 6 * hk, 3.5 * hk)
            smile = (nx - 12 * hk, ny + 2 * hk, nx + 2 * hk, ny + 12 * hk)
        paint(img, inter(blush, face), BLUSH, 170)
        for nxo in (-3, 3):
            d.ellipse(P(nx + nxo * hk - 1.8 * hk, ny - 1.5 * hk, nx + nxo * hk + 1.8 * hk, ny + 1.5 * hk),
                      fill=rgba(PAL["ink"]))
        d.arc(P(*smile), 20, 160, fill=rgba(PAL["ink"]), width=max(2, round(3 * k * hk)))
    else:
        sw, swd = mask((sz, sz))
        ell(swd, *H(0, 8), 12 * hk, 10 * hk)
        paint(img, soft(sw, 3 * k), fur_l, 150)

    paint(img, dilate(band, max(1, ow // 2)), PAL["ink"])
    paint(img, band, body_c)
    top_highlight(img, band, light_c, round(4 * k * hk), alpha=200, blur=k)
    bottom_shade(img, band, dark_c, round(4 * k * hk), alpha=200, blur=k)
    if facing != "down":
        paint(img, dilate(tails, ow), PAL["ink"])
        paint(img, tails, body_c)
        paint(img, minus(tails, shift(tails, 0, -round(3 * k))), dark_c, 200)
    return img


def draw_player_sheet(color, bot=None):
    sheet = Image.new("RGBA", (CELL * 4, CELL), (0, 0, 0, 0))
    for i, facing in enumerate(("down", "up", "left", "right")):
        sheet.paste(down(draw_monkey(color, facing, bot=bot)), (i * CELL, 0))
    return sheet


def draw_portrait(color, bot=None):
    """Large front view for the winner stage of the results screen."""
    return down(draw_monkey(color, "down", PORTRAIT * S, bot=bot))


def draw_dead():
    img = new()
    tail, td = mask((HI, HI))
    td.line((90, 56, 100, 38, 112, 26, 122, 30, 120, 42, 110, 40), fill=255, width=7, joint="curve")
    paint(img, dilate(tail, OUTLINE), PAL["ink"])
    paint(img, tail, FUR[0])
    puff, pd = mask((HI, HI))
    for (x, y, r) in ((44, 76, 26), (80, 72, 28), (62, 50, 26), (96, 92, 18),
                      (30, 96, 18), (62, 96, 24)):
        pd.ellipse((x - r, y - r, x + r, y + r), fill=255)
    paint(img, dilate(puff, OUTLINE), PAL["ink"])
    paint(img, puff, PAL["smoke"])
    bottom_shade(img, puff, PAL["smoke_dark"], 12, alpha=200)
    hl, hd = mask((HI, HI))
    for (x, y, r) in ((54, 42, 11), (36, 66, 8), (78, 58, 9)):
        hd.ellipse((x - r, y - r, x + r, y + r), fill=255)
    paint(img, soft(hl, 2), PAL["smoke_light"], 230)
    d = ImageDraw.Draw(img)
    for (x, y, r) in ((22, 52, 5), (14, 36, 4)):
        d.ellipse((x - r - 2, y - r - 2, x + r + 2, y + r + 2), fill=rgba(PAL["ink"]))
        d.ellipse((x - r, y - r, x + r, y + r), fill=rgba(PAL["smoke_light"]))
    for ex in (52, 74):
        d.line((ex - 6, 70, ex + 6, 82), fill=rgba(PAL["smoke_dark"]), width=4)
        d.line((ex - 6, 82, ex + 6, 70), fill=rgba(PAL["smoke_dark"]), width=4)
    return down(img)


def badge(color):
    img = new()
    m, md = mask((HI, HI))
    md.rounded_rectangle((10, 10, 118, 118), radius=28, fill=255)
    paint(img, dilate(m, OUTLINE), PAL["ink"])
    paint(img, m, color)
    inner, idd = mask((HI, HI))
    idd.rounded_rectangle((18, 18, 110, 110), radius=22, fill=255)
    paint(img, minus(m, inner), shade(color, 0.8))
    gloss, gd = mask((HI, HI))
    gd.rounded_rectangle((22, 20, 106, 54), radius=18, fill=255)
    paint(img, soft(gloss, 2), "#FFFFFF", 70)
    bottom_shade(img, m, shade(color, 0.6), 10, alpha=170)
    return img


def icon_layer(img, m, fill):
    """White icon with dark outline on a badge."""
    paint(img, dilate(m, 5), PAL["ink"])
    paint(img, m, fill)


def draw_ui_gear():
    """Settings button icon: a cream gear with eight teeth and a hole."""
    img = new()
    c = HI / 2
    body, d = mask((HI, HI))
    d.ellipse((c - 38, c - 38, c + 38, c + 38), fill=255)
    for i in range(8):
        a = i * math.pi / 4
        pts = []
        for da, r in ((-0.22, 34), (-0.15, 52), (0.15, 52), (0.22, 34)):
            pts.append((c + r * math.cos(a + da), c + r * math.sin(a + da)))
        d.polygon(pts, fill=255)
    body = rounded(body, 3)
    hole, hd = mask((HI, HI))
    hd.ellipse((c - 16, c - 16, c + 16, c + 16), fill=255)
    gear = minus(body, hole)
    paint(img, dilate(gear, OUTLINE), PAL["ink"])
    paint(img, gear, PAL["cream"])
    bottom_shade(img, gear, shade(PAL["cream"], 0.8), 8)
    return down(img)


def draw_powerup_bomb():
    img = badge(PAL["badge_bomb"])
    m, md = mask((HI, HI))
    md.ellipse((26, 44, 80, 98), fill=255)
    md.polygon([(60, 40), (74, 48), (68, 58), (54, 50)], fill=255)
    fuse, fd = mask((HI, HI))
    fd.line((66, 46, 72, 34, 80, 30), fill=255, width=5, joint="curve")
    paint(img, dilate(union(m, fuse), 5), PAL["ink"])
    paint(img, fuse, PAL["fuse"])
    paint(img, m, PAL["bomb"])
    hl, hd = mask((HI, HI))
    hd.ellipse((36, 54, 50, 66), fill=255)
    paint(img, hl, PAL["white"], 200)
    draw_spark(HI, 82, 29, 9, img)
    plus, pd = mask((HI, HI))
    pd.rounded_rectangle((80, 66, 90, 102), radius=3, fill=255)
    pd.rounded_rectangle((67, 79, 103, 89), radius=3, fill=255)
    icon_layer(img, plus, PAL["white"])
    return down(img)


def flame_mask(cx, cy, s):
    m, d = mask((HI, HI))
    pts = []
    for i in range(0, 361, 6):
        t = math.radians(i)
        x = math.sin(t) * (1 - 0.15 * math.cos(t))
        y = -math.cos(t)
        if y < 0:  # top half pointier
            x *= (1 + y * 0.55)
            y *= 1.55
        pts.append((cx + x * s, cy + y * s))
    d.polygon(pts, fill=255)
    return m


def rounded(m, r):
    """Round off the corners of a flat mask."""
    return soft(m, r).point(lambda v: 255 if v >= 128 else 0)


def burst_points(cx, cy, radii, rot=0.0):
    n = len(radii)
    return [(cx + r * math.cos(math.pi * 2 * i / n + rot - math.pi / 2),
             cy + r * math.sin(math.pi * 2 * i / n + rot - math.pi / 2)) for i, r in enumerate(radii)]


def draw_powerup_flame():
    """Bigger blasts: a spiky cartoon explosion burst."""
    img = badge(PAL["badge_flame"])
    outer_r = [48, 25, 42, 24, 47, 26, 40, 24, 46, 25, 43, 23, 47, 26, 41, 24]
    outer, od = mask((HI, HI))
    od.polygon(burst_points(64, 66, outer_r), fill=255)
    outer = rounded(outer, 1.5)
    paint(img, dilate(outer, 5), PAL["ink"])
    paint(img, outer, PAL["spark_out"])
    mid, md = mask((HI, HI))
    md.polygon(burst_points(64, 66, [r * 0.66 for r in outer_r]), fill=255)
    paint(img, rounded(mid, 1.5), PAL["spark"])
    core, cd = mask((HI, HI))
    cd.polygon(burst_points(64, 66, [r * 0.36 for r in outer_r]), fill=255)
    paint(img, soft(rounded(core, 2), 1.5), PAL["spark_core"])
    d = ImageDraw.Draw(img)
    d.ellipse((58, 60, 70, 72), fill=rgba(PAL["white"]))
    return down(img)


def draw_powerup_speed():
    """Faster walk: a sporty running boot with speed lines."""
    img = badge(PAL["badge_speed"])
    red, red_l, red_d = PLAYERS["red"]
    upper, ud = mask((HI, HI))
    ud.polygon([(44, 28), (70, 28), (72, 50), (90, 58), (106, 66), (112, 78), (112, 86), (42, 86)], fill=255)
    upper = rounded(upper, 4)
    sole, sd = mask((HI, HI))
    sd.rounded_rectangle((38, 80, 114, 96), radius=8, fill=255)
    collar, cd = mask((HI, HI))
    cd.rounded_rectangle((40, 22, 74, 36), radius=7, fill=255)
    paint(img, dilate(union(union(upper, sole), collar), 5), PAL["ink"])
    paint(img, upper, red)
    top_highlight(img, upper, red_l, 8, alpha=170, blur=2)
    toe, td = mask((HI, HI))
    td.ellipse((88, 60, 122, 92), fill=255)
    paint(img, inter(toe, upper), red_l, 150)
    stripe, std = mask((HI, HI))
    std.line((48, 70, 64, 60, 84, 72, 100, 72), fill=255, width=7, joint="curve")
    paint(img, inter(stripe, upper), PAL["white"])
    d = ImageDraw.Draw(img)
    for (x0, y0) in ((70, 44), (78, 52), (86, 59)):
        d.line((x0 - 6, y0 + 4, x0 + 5, y0 - 3), fill=rgba(PAL["white"]), width=4)
    paint(img, dilate(sole, 2), PAL["ink"])
    paint(img, sole, PAL["cream"])
    bottom_shade(img, sole, PAL["smoke_dark"], 5, alpha=200, blur=1)
    paint(img, dilate(collar, 2), PAL["ink"])
    paint(img, collar, PAL["white"])
    d.ellipse((48, 25, 66, 33), fill=rgba(red_d))
    for (y, x0, x1) in ((44, 18, 36), (60, 16, 34), (76, 18, 34)):
        d.line((x0, y, x1, y), fill=rgba(PAL["white"]), width=5)
        d.ellipse((x0 - 2.5, y - 2.5, x0 + 2.5, y + 2.5), fill=rgba(PAL["white"]))
        d.ellipse((x1 - 2.5, y - 2.5, x1 + 2.5, y + 2.5), fill=rgba(PAL["white"]))
    return down(img)


def draw_powerup_glove():
    """Push bombs: a big red cartoon boxing glove punching right."""
    img = badge(PAL["badge_glove"])
    red, red_l, red_d = "#E8302E", "#FF7A6E", "#A51E2A"
    fist, fd = mask((HI, HI))
    fd.ellipse((38, 22, 110, 86), fill=255)
    fd.rounded_rectangle((36, 44, 70, 96), radius=16, fill=255)
    thumb, thd = mask((HI, HI))
    thd.ellipse((58, 62, 108, 94), fill=255)
    cuff, cd = mask((HI, HI))
    cd.rounded_rectangle((16, 50, 46, 98), radius=9, fill=255)
    glove = union(fist, thumb)
    paint(img, dilate(union(glove, cuff), 5), PAL["ink"])
    paint(img, cuff, PAL["cream"])
    bottom_shade(img, cuff, PAL["smoke_dark"], 6, alpha=200, blur=1)
    band, bd = mask((HI, HI))
    bd.rectangle((25, 40, 32, 104), fill=255)
    paint(img, inter(band, cuff), red)
    paint(img, glove, red)
    top_highlight(img, fist, red_l, 10, alpha=170, blur=2)
    bottom_shade(img, glove, red_d, 8, alpha=180, blur=2)
    d = ImageDraw.Draw(img)
    d.arc((58, 62, 108, 94), 200, 300, fill=rgba(PAL["ink"]), width=4)
    d.arc((60, 30, 112, 74), 300, 20, fill=rgba(red_d), width=3)
    hl, hd = mask((HI, HI))
    hd.ellipse((54, 30, 80, 44), fill=255)
    paint(img, soft(hl, 2), PAL["white"], 210)
    return down(img)


def draw_powerup_skate():
    """Skateboard, side view: thick deck with kicked-up tails, tilted as if riding."""
    img = badge(PAL["badge_skate"])
    lay = new()
    blue, blue_l, blue_d = PLAYERS["blue"]
    deck, dd = mask((HI, HI))
    dd.line((20, 50, 32, 60, 96, 60, 108, 50), fill=255, width=16, joint="curve")
    for (x, y) in ((20, 50), (108, 50)):
        dd.ellipse((x - 8, y - 8, x + 8, y + 8), fill=255)
    parts, pd = mask((HI, HI))
    for x in (42, 86):
        pd.rectangle((x - 3, 64, x + 3, 76), fill=255)
    wheels, wd = mask((HI, HI))
    for x in (42, 86):
        wd.ellipse((x - 9, 70, x + 9, 88), fill=255)
    paint(lay, dilate(union(union(deck, parts), wheels), 5), PAL["ink"])
    paint(lay, parts, PAL["stone_light"])
    paint(lay, dilate(wheels, 2), PAL["ink"])
    paint(lay, wheels, PAL["spark_out"])
    top_highlight(lay, wheels, PAL["spark"], 6, alpha=255, blur=1)
    paint(lay, deck, blue)
    top_highlight(lay, deck, blue_l, 6, alpha=220, blur=1)
    bottom_shade(lay, deck, blue_d, 5, alpha=200, blur=1)
    grip = minus(deck, shift(deck, 0, 4))
    paint(lay, grip, PAL["ink"], 230)
    lay = lay.rotate(12, resample=Image.BICUBIC, center=(64, 66))
    img.alpha_composite(lay, (0, 4))
    d = ImageDraw.Draw(img)
    for (y, x0, x1) in ((88, 18, 34), (100, 24, 42)):
        d.line((x0, y, x1, y), fill=rgba(PAL["white"]), width=5)
    return down(img)


def leaf_mask(size, x, y, length, width, angle):
    m, d = mask(size)
    leaf(d, x, y, length, width, angle, 255, 255)
    return m


def stamp(dst, src, x, y):
    """alpha_composite that tolerates negative offsets (clips)."""
    big = Image.new("RGBA", (dst.width + 2 * src.width, dst.height + 2 * src.height), (0, 0, 0, 0))
    big.alpha_composite(src, (int(x) + src.width, int(y) + src.height))
    dst.alpha_composite(big.crop((src.width, src.height, src.width + dst.width, src.height + dst.height)))


def fit(layer, target):
    """Crop to content and scale so the longest side is `target`."""
    layer = layer.crop(layer.getbbox())
    k = target / max(layer.size)
    return layer.resize((max(1, round(layer.width * k)), max(1, round(layer.height * k))), Image.LANCZOS)


def paste_center(img, layer, cx, cy):
    img.alpha_composite(layer, (round(cx - layer.width / 2), round(cy - layer.height / 2)))


def banana_layer(ow=5):
    """One banana on a 128 canvas, tips pointing up."""
    img = new()
    a, ad = mask((HI, HI))
    ad.ellipse((18, 0, 110, 92), fill=255)
    b, bd = mask((HI, HI))
    bd.ellipse((18, -18, 110, 74), fill=255)
    body = minus(a, b)
    nub, nd = mask((HI, HI))
    nd.ellipse((12, 31, 28, 47), fill=255)
    nd.polygon([(102, 42), (114, 24), (124, 30), (112, 48)], fill=255)
    paint(img, dilate(union(body, nub), ow), PAL["ink"])
    paint(img, nub, PAL["banana_tip"])
    paint(img, body, PAL["banana"])
    top_highlight(img, body, PAL["banana_light"], 8, alpha=200, blur=2)
    bottom_shade(img, body, PAL["banana_dark"], 9, alpha=200, blur=2)
    d = ImageDraw.Draw(img)
    d.arc((27, 9, 101, 83), 25, 155, fill=rgba(PAL["banana_dark"]), width=3)
    return img


def blowgun_layer(length=112, ow=5):
    """Bamboo blowgun on a 128 canvas, lying flat, mouthpiece on the left, muzzle on the right."""
    img = new()
    y0, y1 = 54, 74
    x0 = (HI - length) // 2
    x1 = x0 + length
    tube, td = mask((HI, HI))
    td.rounded_rectangle((x0, y0, x1, y1), radius=6, fill=255)
    mouth, md = mask((HI, HI))
    md.rounded_rectangle((x0 - 4, y0 - 3, x0 + 12, y1 + 3), radius=6, fill=255)
    paint(img, dilate(union(tube, mouth), ow), PAL["ink"])
    paint(img, tube, PAL["bamboo"])
    top_highlight(img, tube, PAL["bamboo_light"], 7, alpha=230, blur=2)
    bottom_shade(img, tube, PAL["bamboo_dark"], 7, alpha=220, blur=2)
    paint(img, mouth, PAL["wood_light"])
    bottom_shade(img, mouth, PAL["wood_dark"], 8, alpha=220, blur=2)
    d = ImageDraw.Draw(img)
    for x in range(x0 + 34, x1 - 8, 30):
        d.line((x, y0 + 1, x, y1 - 1), fill=rgba(PAL["bamboo_dark"]), width=4)
        d.line((x + 3, y0 + 4, x + 3, y0 + 9), fill=rgba(PAL["bamboo_light"]), width=2)
    d.ellipse((x1 - 6, y0 + 5, x1 + 1, y1 - 5), fill=rgba(PAL["ink"]))
    return img


def dart_layer(ow=4):
    """Blowgun dart on a 128 canvas, pointing right: steel tip, thin shaft, fluffy tail."""
    img = new()
    tip, td = mask((HI, HI))
    td.polygon([(84, 58), (120, 64), (84, 70)], fill=255)
    shaft, sd = mask((HI, HI))
    sd.rounded_rectangle((30, 60, 90, 68), radius=3, fill=255)
    fluff, fd = mask((HI, HI))
    for (x, y, r) in ((24, 64, 16), (14, 54, 10), (14, 74, 10), (36, 64, 11)):
        fd.ellipse((x - r, y - r, x + r, y + r), fill=255)
    paint(img, dilate(union(union(tip, shaft), fluff), ow), PAL["ink"])
    paint(img, shaft, PAL["wood_light"])
    bottom_shade(img, shaft, PAL["wood_dark"], 3, alpha=200, blur=1)
    paint(img, tip, PAL["stone_light"])
    bottom_shade(img, tip, PAL["stone_dark"], 4, alpha=230, blur=1)
    paint(img, fluff, PAL["fluff"])
    top_highlight(img, fluff, PAL["fluff_light"], 9, alpha=230, blur=2)
    return img


def draw_powerup_blowgun():
    img = badge(PAL["badge_blowgun"])
    gun = blowgun_layer().rotate(28, resample=Image.BICUBIC, expand=True)
    paste_center(img, fit(gun, 96), 60, 66)
    dart = dart_layer().rotate(28, resample=Image.BICUBIC, expand=True)
    paste_center(img, fit(dart, 44), 98, 34)
    d = ImageDraw.Draw(img)
    for (x0, y0, x1, y1) in ((74, 26, 82, 18), (72, 40, 82, 38)):
        d.line((x0, y0, x1, y1), fill=rgba(PAL["white"]), width=4)
    return down(img)


def draw_powerup_mine():
    img = badge(PAL["badge_mine"])
    cx, cy, r = 62, 62, 33
    body, bd = mask((HI, HI))
    bd.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    cap, cd = mask((HI, HI))
    cd.polygon([(64, 22), (80, 30), (74, 42), (58, 34)], fill=255)
    fuse, fd = mask((HI, HI))
    fd.line((72, 28, 78, 18, 88, 14, 94, 16), fill=255, width=5, joint="curve")
    paint(img, dilate(union(union(body, cap), fuse), 5), PAL["ink"])
    paint(img, fuse, PAL["fuse"])
    paint(img, cap, PAL["bomb_light"])
    paint(img, body, PAL["bomb"])
    hl, hd = mask((HI, HI))
    hd.ellipse((cx - 22, cy - 22, cx - 10, cy - 12), fill=255)
    paint(img, hl, PAL["white"], 200)
    draw_spark(HI, 96, 15, 9, img)
    mound, md = mask((HI, HI))
    md.ellipse((18, 74, 110, 116), fill=255)
    md.ellipse((34, 66, 94, 100), fill=255)
    paint(img, dilate(mound, 5), PAL["ink"])
    paint(img, mound, PAL["dirt"])
    top_highlight(img, mound, PAL["dirt_light"], 9, alpha=230, blur=2)
    bottom_shade(img, mound, PAL["dirt_dark"], 8, alpha=220, blur=2)
    d = ImageDraw.Draw(img)
    for (x, y, rr) in ((34, 92, 5), (62, 104, 4), (90, 92, 5), (76, 80, 3), (48, 80, 3)):
        d.ellipse((x - rr, y - rr * 0.7, x + rr, y + rr * 0.7), fill=rgba(PAL["dirt_dark"]))
    return down(img)


def hammer_layer(ow=5):
    """Upright mallet on a 128 canvas, grip at the bottom (64, 116)."""
    img = new()
    handle, hd = mask((HI, HI))
    hd.rounded_rectangle((57, 50, 71, 118), radius=6, fill=255)
    head, hdd = mask((HI, HI))
    hdd.rounded_rectangle((24, 14, 104, 60), radius=14, fill=255)
    cap, cd = mask((HI, HI))
    cd.ellipse((16, 14, 44, 60), fill=255)
    paint(img, dilate(union(union(handle, head), cap), ow), PAL["ink"])
    paint(img, handle, PAL["wood_light"])
    bottom_shade(img, handle, PAL["wood_dark"], 5, alpha=200, blur=1)
    paint(img, head, PAL["wood"])
    top_highlight(img, head, PAL["wood_light"], 9, alpha=230, blur=2)
    bottom_shade(img, head, PAL["wood_dark"], 10, alpha=230, blur=2)
    d = ImageDraw.Draw(img)
    for x in (58, 90):
        d.rectangle((x, 14, x + 8, 60), fill=rgba(PAL["stone"]))
        d.line((x, 16, x, 58), fill=rgba(PAL["stone_light"]), width=2)
        d.line((x + 8, 16, x + 8, 58), fill=rgba(PAL["stone_dark"]), width=2)
    paint(img, cap, PAL["wood_light"])
    d.ellipse((24, 24, 36, 50), outline=rgba(PAL["wood_dark"]), width=3)
    d.ellipse((28, 32, 32, 42), fill=rgba(PAL["wood_dark"]))
    d.line((64, 62, 64, 100), fill=rgba(PAL["wood"]), width=2)
    d.rounded_rectangle((55, 108, 73, 120), radius=5, fill=rgba(PAL["wood_dark"]))
    return img


def draw_powerup_hammer():
    img = badge(PAL["badge_hammer"])
    ham = hammer_layer(5).rotate(32, resample=Image.BICUBIC, expand=True)
    paste_center(img, fit(ham, 90), 64, 66)
    d = ImageDraw.Draw(img)
    for (x0, y0, x1, y1) in ((84, 96, 100, 104), (90, 82, 106, 84)):
        d.line((x0, y0, x1, y1), fill=rgba(PAL["white"]), width=4)
    return down(img)


def pineapple_layer(ow=5):
    """Pineapple on a 128 canvas: crosshatched body, leafy crown on top."""
    img = new()
    body, bd = mask((HI, HI))
    bd.ellipse((32, 50, 96, 122), fill=255)
    crown = Image.new("L", (HI, HI), 0)
    for (ang, length, width) in ((-90, 46, 10), (-122, 38, 9), (-58, 38, 9), (-150, 28, 8), (-30, 28, 8)):
        crown = union(crown, leaf_mask((HI, HI), 64, 58, length, width, ang))
    paint(img, dilate(union(body, crown), ow), PAL["ink"])
    paint(img, crown, PAL["crown"])
    bottom_shade(img, crown, PAL["crown_dark"], 8, alpha=220, blur=2)
    paint(img, body, PAL["pine"])
    hatch, hd = mask((HI, HI))
    for k in range(-80, 160, 16):
        hd.line((k, 40, k + 90, 130), fill=255, width=3)
        hd.line((k + 90, 40, k, 130), fill=255, width=3)
    paint(img, inter(hatch, body), PAL["pine_dark"], 200)
    top_highlight(img, body, PAL["pine_light"], 10, alpha=200, blur=2)
    bottom_shade(img, body, PAL["pine_dark"], 12, alpha=210, blur=2)
    d = ImageDraw.Draw(img)
    for (x, y) in ((50, 72), (70, 88), (56, 102), (80, 70), (78, 106)):
        d.ellipse((x - 2.5, y - 2.5, x + 2.5, y + 2.5), fill=rgba(PAL["banana_tip"]))
    hl, hld = mask((HI, HI))
    hld.ellipse((42, 64, 56, 84), fill=255)
    paint(img, soft(hl, 2), PAL["white"], 150)
    return img


def draw_powerup_pineapple():
    img = badge(PAL["badge_pineapple"])
    pine = pineapple_layer(5).rotate(-14, resample=Image.BICUBIC, expand=True)
    paste_center(img, fit(pine, 94), 62, 64)
    d = ImageDraw.Draw(img)
    for (x0, y0, x1, y1) in ((92, 30, 104, 22), (98, 44, 110, 42)):
        d.line((x0, y0, x1, y1), fill=rgba(PAL["white"]), width=4)
    return down(img)


def draw_pineapple():
    out = Image.new("RGBA", (40, 40), (0, 0, 0, 0))
    paste_center(out, fit(pineapple_layer(8), 38), 20, 20)
    return out


def draw_pineapple_target():
    img = new()
    ring, rd = mask((HI, HI))
    rd.ellipse((14, 26, 114, 102), fill=255)
    hole, hd = mask((HI, HI))
    hd.ellipse((26, 36, 102, 92), fill=255)
    ring = minus(ring, hole)
    dot, dd = mask((HI, HI))
    dd.ellipse((52, 54, 76, 74), fill=255)
    ticks, td = mask((HI, HI))
    for (x0, y0, x1, y1) in ((64, 14, 64, 40), (64, 88, 64, 114), (2, 64, 28, 64), (100, 64, 126, 64)):
        td.line((x0, y0, x1, y1), fill=255, width=7)
    shape = union(union(ring, dot), ticks)
    paint(img, dilate(shape, 3), PAL["ink"])
    paint(img, shape, PAL["target"])
    top_highlight(img, ring, PAL["white"], 4, alpha=120, blur=1)
    img.putalpha(img.getchannel("A").point(lambda v: v * 220 // 255))
    return down(img)


def draw_hammer_swing():
    sheet = Image.new("RGBA", (CELL * 3, CELL), (0, 0, 0, 0))
    ham = hammer_layer(6)
    big = new(384, 384)
    big.alpha_composite(ham, (128, 128))
    pivot = (192, 244)
    k = 0.7
    for i, ang in enumerate((15, -40, -108)):
        r = big.rotate(ang, resample=Image.BICUBIC, center=pivot)
        r = r.resize((round(384 * k), round(384 * k)), Image.LANCZOS)
        cell = new()
        gx = 38 if i == 2 else 50
        gy = 70 if i == 2 else 84
        stamp(cell, r, gx - pivot[0] * k, gy - pivot[1] * k)
        if i == 2:
            d = ImageDraw.Draw(cell)
            for (x, y, rr) in ((92, 106, 9), (104, 90, 6), (84, 114, 6)):
                d.ellipse((x - rr, y - rr, x + rr, y + rr), fill=rgba(PAL["smoke_light"]))
            for (x0, y0, x1, y1) in ((96, 64, 106, 56), (104, 78, 114, 76), (100, 92, 112, 94)):
                d.line((x0, y0, x1, y1), fill=rgba(PAL["spark"]), width=4)
        sheet.alpha_composite(down(cell), (i * CELL, 0))
    return sheet


def draw_dart():
    """Flying dart, 40x16, pointing right."""
    out = Image.new("RGBA", (40, 16), (0, 0, 0, 0))
    paste_center(out, fit(dart_layer(6), 38), 20, 8)
    return out


def draw_blowgun_held():
    """Blowgun at the mouth, 44x12, mouthpiece on the left, pointing right."""
    out = Image.new("RGBA", (44, 12), (0, 0, 0, 0))
    paste_center(out, fit(blowgun_layer(length=116, ow=7), 43), 22, 6)
    return out


def star_points(cx, cy, r, rot):
    pts = []
    for i in range(10):
        a = math.radians(rot - 90 + 36 * i)
        rr = r if i % 2 == 0 else r * 0.46
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    return pts


def draw_confused_stars():
    sheet = Image.new("RGBA", (192, 48), (0, 0, 0, 0))
    for f in range(4):
        img = new(96, 96)
        d = ImageDraw.Draw(img)
        stars = []
        for i in range(3):
            t = 2 * math.pi * i / 3 + f * math.pi / 6
            stars.append((math.sin(t), 48 + 9 * math.cos(t) * 1.0, 48 + 30 * math.sin(t) * 1.0, t))
        stars = [(48 + 30 * math.cos(t), 50 + 9 * math.sin(t), math.sin(t), t) for (_, _, _, t) in stars]
        for (x, y, depth, t) in sorted(stars, key=lambda s: s[2]):
            r = 12 + 3 * depth
            rot = f * 18
            pts = star_points(x, y, r, rot)
            d.polygon(pts, fill=rgba(PAL["ink"]))
            m, md = mask((96, 96))
            md.polygon(star_points(x, y, r, rot), fill=255)
            paint(img, dilate(m, 3), PAL["ink"])
            paint(img, m, PAL["spark"])
            core, cd = mask((96, 96))
            cd.polygon(star_points(x, y, r * 0.55, rot), fill=255)
            paint(img, core, PAL["spark_core"])
        sheet.alpha_composite(down(img), (f * 48, 0))
    return sheet


def draw_mine_marker():
    img = new()
    mound, md = mask((HI, HI))
    md.ellipse((26, 70, 102, 108), fill=255)
    md.ellipse((40, 62, 88, 96), fill=255)
    fuse, fd = mask((HI, HI))
    fd.line((72, 66, 76, 56, 84, 52), fill=255, width=4, joint="curve")
    paint(img, dilate(union(mound, fuse), 4), PAL["ink"])
    paint(img, fuse, PAL["fuse"])
    paint(img, mound, PAL["dirt"])
    top_highlight(img, mound, PAL["dirt_light"], 8, alpha=220, blur=2)
    bottom_shade(img, mound, PAL["dirt_dark"], 7, alpha=220, blur=2)
    d = ImageDraw.Draw(img)
    for (x, y, rr) in ((46, 90, 4), (66, 98, 4), (84, 88, 4)):
        d.ellipse((x - rr, y - rr * 0.7, x + rr, y + rr * 0.7), fill=rgba(PAL["dirt_dark"]))
    d.ellipse((81, 49, 89, 57), fill=rgba(PAL["spark_out"]))
    d.ellipse((83, 51, 87, 55), fill=rgba(PAL["spark"]))
    img.putalpha(img.getchannel("A").point(lambda v: v * 215 // 255))
    return down(img)


def draw_skateboard_ride():
    """Small board seen from above, 4 facings (down, up, left, right) x 2 roll phases, 40x20 each.

    Up/down frames are foreshortened (the board runs along the view axis)."""
    yel = PAL["badge_skate"]
    wheel_c, wheel_l = PAL["spark_out"], PAL["spark"]
    w, h = 40 * S, 20 * S
    sheet = Image.new("RGBA", (4 * 40, 2 * 20), (0, 0, 0, 0))
    for phase in range(2):
        for i, facing in enumerate(("down", "up", "left", "right")):
            img = new(w, h)
            half = 17 if facing in ("left", "right") else 12
            xs = (20 - half + 7, 20 + half - 7)
            wheels, wd = mask((w, h))
            for x in xs:
                for y in (5, 15):
                    wd.ellipse((x * S - 6, y * S - 5, x * S + 6, y * S + 5), fill=255)
            deck, dd = mask((w, h))
            dd.rounded_rectangle(((20 - half) * S, 5 * S, (20 + half) * S, 15 * S), radius=5 * S, fill=255)
            paint(img, dilate(union(wheels, deck), 3), PAL["ink"])
            paint(img, wheels, wheel_c)
            paint(img, deck, yel)
            top_highlight(img, deck, shade(yel, 1.5), 3, alpha=230, blur=1)
            bottom_shade(img, deck, shade(yel, 0.75), 4, alpha=230, blur=1)
            grip, gd = mask((w, h))
            gd.rounded_rectangle(((20 - half + 5) * S, 7 * S, (20 + half - 5) * S, 13 * S), radius=3 * S, fill=255)
            paint(img, grip, "#3B3342")
            d = ImageDraw.Draw(img)
            for x in xs:
                for y in (5, 15):
                    py = (y + (-1.5 if (phase == 0) == (y == 5) else 1.5)) * S
                    r = 1.6 * S
                    d.ellipse((x * S - r, py - r, x * S + r, py + r), fill=rgba(wheel_l))
            sheet.paste(down(img, (40, 20)), (i * 40, phase * 20))
    return sheet


def draw_banana_tree(bananas=True, base=False):
    img = new()
    ground, gd = mask((HI, HI))
    gd.ellipse((14, 98, 114, 126), fill=255)
    paint(img, dilate(ground, 4), PAL["ink"])
    paint(img, ground, PAL["dirt"])
    top_highlight(img, ground, PAL["dirt_light"], 6, alpha=230, blur=1)
    gr, grd = mask((HI, HI))
    for (x, y) in ((26, 106), (40, 100), (92, 100), (104, 106)):
        grd.ellipse((x - 9, y - 6, x + 9, y + 6), fill=255)
    paint(img, inter(gr, ground), PAL["grass_dark"])
    trunk, td = mask((HI, HI))
    td.line((64, 112, 68, 88, 62, 64, 64, 44), fill=255, width=24, joint="curve")
    td.ellipse((46, 100, 82, 118), fill=255)
    paint(img, dilate(trunk, OUTLINE), PAL["ink"])
    paint(img, trunk, PAL["trunk"])
    left, ld = mask((HI, HI))
    ld.rectangle((0, 0, 60, HI), fill=255)
    paint(img, inter(trunk, left), PAL["trunk_dark"], 120)
    d = ImageDraw.Draw(img)
    for y in range(52, 112, 11):
        d.arc((50, y - 5, 80, y + 5), 10, 170, fill=rgba(PAL["trunk_dark"]), width=3)
    cx, cy = 64, 44
    fronds = [(232, 40, 13, 1), (308, 40, 13, 1), (196, 52, 15, 1), (344, 52, 15, 1), (160, 54, 16, 0), (20, 54, 16, 0), (112, 38, 13, 0), (68, 38, 13, 0)]
    for (ang, L, w, back) in fronds:
        m = leaf_mask((HI, HI), cx, cy, L, w, ang)
        paint(img, dilate(m, 5), PAL["ink"])
        paint(img, m, PAL["jungle_dark"] if back else PAL["leaf"])
        top_highlight(img, m, PAL["leaf_light"], 5, alpha=230 if not back else 120, blur=1)
        vm, vd = mask((HI, HI))
        a = math.radians(ang)
        vd.line((cx, cy, cx + L * 0.85 * math.cos(a), cy + L * 0.85 * math.sin(a)), fill=255, width=2)
        paint(img, inter(vm, m), shade(PAL["jungle_dark"], 0.8))
    knob, kd = mask((HI, HI))
    kd.ellipse((cx - 11, cy - 9, cx + 11, cy + 11), fill=255)
    paint(img, dilate(knob, 4), PAL["ink"])
    paint(img, knob, PAL["trunk"])
    if base:
        pass
    elif bananas:
        ban = banana_layer(11)
        for (ang, dx, dy) in ((-34, -22, 8), (34, 22, 8), (0, 0, 16)):
            b = fit(ban.rotate(ang, resample=Image.BICUBIC, expand=True), 52)
            paste_center(img, b, 64 + dx, 70 + dy)
    else:
        bud, bd = mask((HI, HI))
        bd.ellipse((56, 56, 72, 82), fill=255)
        paint(img, dilate(bud, 4), PAL["ink"])
        paint(img, bud, "#8E3B6B")
        top_highlight(img, bud, "#B9588F", 6, alpha=230, blur=1)
    return down(img)


def ripen(layer, t):
    """Tint a yellow banana layer toward green (t=0 green, t=1 yellow)."""
    alpha = layer.getchannel("A")
    h, sat, v = layer.convert("RGB").convert("HSV").split()
    shift_h = round((1 - t) * 52)
    h = h.point(lambda x: (x + shift_h) % 256)
    out = Image.merge("HSV", (h, sat, v)).convert("RGB")
    out.putalpha(alpha)
    return out


def draw_banana_tree_fruit():
    """Overlay frames (64 px each): 0 bud, 1-3 growing green to yellow, 4 ripe, 5 ripe with shine."""
    stages = [(None, 0), (0.0, 20), (0.35, 30), (0.75, 40), (1.0, 52), (1.0, 52)]
    sheet = Image.new("RGBA", (CELL * len(stages), CELL), (0, 0, 0, 0))
    base = banana_layer(11)
    for i, (t, size) in enumerate(stages):
        img = new()
        if t is None:
            bud, bd = mask((HI, HI))
            bd.ellipse((56, 56, 72, 82), fill=255)
            paint(img, dilate(bud, 4), PAL["ink"])
            paint(img, bud, "#8E3B6B")
            top_highlight(img, bud, "#B9588F", 6, alpha=230, blur=1)
        else:
            ban = ripen(base, t)
            k = size / 52
            for (ang, dx, dy) in ((-34, -22, 8), (34, 22, 8), (0, 0, 16)):
                b = fit(ban.rotate(ang, resample=Image.BICUBIC, expand=True), size)
                paste_center(img, b, 64 + dx * k, 56 + (dy + 14) * k)
        if i == 5:
            d = ImageDraw.Draw(img)
            for (x, y, r) in ((36, 66, 9), (96, 62, 7), (70, 86, 8)):
                d.polygon([(x, y - r), (x + r * 0.3, y - r * 0.3), (x + r, y), (x + r * 0.3, y + r * 0.3),
                           (x, y + r), (x - r * 0.3, y + r * 0.3), (x - r, y), (x - r * 0.3, y - r * 0.3)],
                          fill=rgba("#FFFFFF"))
        sheet.paste(down(img), (i * CELL, 0))
    return sheet


def draw_rock():
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((10, 98, 118, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 70)
    rock, rd = mask((HI, HI))
    rd.ellipse((12, 40, 116, 116), fill=255)
    rd.ellipse((16, 26, 74, 94), fill=255)
    rd.ellipse((48, 14, 108, 90), fill=255)
    rd.ellipse((74, 38, 118, 100), fill=255)
    rock = rounded(rock, 3)
    paint(img, dilate(rock, OUTLINE), PAL["ink"])
    paint(img, rock, PAL["rock"])
    top_highlight(img, rock, PAL["rock_light"], 22, alpha=230, blur=5)
    bottom_shade(img, rock, PAL["rock_dark"], 26, alpha=230, blur=5)
    d = ImageDraw.Draw(img)
    ink = rgba(PAL["rock_deep"])
    d.line((52, 52, 60, 68, 54, 84), fill=ink, width=4, joint="curve")
    d.line((88, 56, 80, 72, 90, 88), fill=ink, width=4, joint="curve")
    d.line((60, 68, 76, 72), fill=ink, width=3)
    for (x, y) in ((34, 78), (100, 80), (70, 98)):
        d.ellipse((x - 5, y - 3, x + 5, y + 3), fill=rgba(PAL["rock_light"]))
    moss, md = mask((HI, HI))
    for (x, y, r) in ((30, 52, 16), (46, 36, 16), (66, 28, 14), (84, 30, 12), (22, 66, 10), (98, 100, 14), (108, 90, 9)):
        md.ellipse((x - r, y - r * 0.8, x + r, y + r * 0.8), fill=255)
    moss = inter(moss, rock)
    paint(img, moss, PAL["moss"])
    top_highlight(img, moss, PAL["moss_light"], 6, alpha=255, blur=1)
    tuft, tf = mask((HI, HI))
    for x in (22, 98):
        for k in (-5, 0, 5):
            tf.line((x + k, 112, x + k * 2, 100), fill=255, width=4)
    paint(img, dilate(tuft, 2), PAL["ink"])
    paint(img, tuft, PAL["grass_dark"])
    return down(img)


XMAS = {
    "snow": "#EAF3FB",
    "snow_alt": "#E0ECF8",
    "snow_white": "#FFFFFF",
    "snow_shade": "#BFD3EA",
    "ice": "#7FB4DC",
    "ice_light": "#B5DBF3",
    "ice_dark": "#4E86B8",
    "ice_deep": "#33608C",
    "pond": "#A6D2F0",
    "pond_alt": "#9DCBEB",
    "fir": "#2F9460",
    "fir_dark": "#1E6B47",
    "fir_light": "#52BC82",
    "gold": "#FFC93C",
    "gold_dark": "#D9971A",
    "red": "#E5484D",
    "red_dark": "#A92B3B",
    "blue": "#4C8DF0",
    "blue_dark": "#2B5BB5",
    "green": "#2FB36D",
    "green_dark": "#1B7A4A",
    "purple": "#9A63E0",
    "purple_dark": "#6A3DAE",
}


def draw_snow_floor(base, seed):
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    d = ImageDraw.Draw(img)
    drift, dd = mask((HI, HI))
    for _ in range(5):
        x, y, r = rnd.randint(10, 118), rnd.randint(10, 118), rnd.randint(10, 20)
        dd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
    paint(img, soft(drift, 7), XMAS["snow_white"], 150)
    dip, pd = mask((HI, HI))
    for _ in range(3):
        x, y, r = rnd.randint(14, 114), rnd.randint(14, 114), rnd.randint(8, 14)
        pd.ellipse((x - r, y - r * 0.5, x + r, y + r * 0.5), fill=255)
    paint(img, soft(dip, 6), XMAS["snow_shade"], 70)
    for _ in range(6):
        x, y = rnd.randint(14, 114), rnd.randint(14, 114)
        d.ellipse((x - 2, y - 2, x + 2, y + 2), fill=rgba(XMAS["snow_white"]))
    for _ in range(3):
        x, y = rnd.randint(16, 112), rnd.randint(16, 112)
        d.ellipse((x - 2, y - 1, x + 2, y + 2), fill=rgba(XMAS["snow_shade"]))
    return down(img)


def draw_ice_floor(base, seed):
    """Frozen pond cell on the Christmas map: glossy blue, a light shine and a few thin cracks.
    It must read apart from snow at a glance, as players slide on it."""
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    d = ImageDraw.Draw(img)
    gloss, gd = mask((HI, HI))
    for _ in range(3):
        x, y, r = rnd.randint(16, 112), rnd.randint(16, 112), rnd.randint(14, 24)
        gd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
    paint(img, soft(gloss, 9), XMAS["ice_light"], 160)
    deep, dd = mask((HI, HI))
    for _ in range(2):
        x, y, r = rnd.randint(16, 112), rnd.randint(16, 112), rnd.randint(10, 18)
        dd.ellipse((x - r, y - r * 0.7, x + r, y + r * 0.7), fill=255)
    paint(img, soft(deep, 8), XMAS["ice"], 90)
    for _ in range(2):
        x, y = rnd.randint(20, 100), rnd.randint(30, 110)
        length = rnd.randint(22, 34)
        d.line((x, y, x + length, y - length), fill=rgba("#FFFFFF", 190), width=5)
        d.line((x + 10, y + 4, x + 10 + length // 2, y + 4 - length // 2), fill=rgba("#FFFFFF", 140), width=3)
    for _ in range(2):
        x, y = rnd.randint(14, 114), rnd.randint(14, 114)
        points = [(x, y)]
        for _ in range(3):
            x += rnd.randint(-14, 14)
            y += rnd.randint(-14, 14)
            points.append((x, y))
        d.line(points, fill=rgba(XMAS["ice"], 200), width=2)
    return down(img)


def draw_ice_wall():
    img = new()
    body, top = block_masks()
    face = minus(body, top)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, face, XMAS["ice"])
    d = ImageDraw.Draw(img)
    for y in (70, 96):
        d.line((12, y, 116, y), fill=rgba(XMAS["ice_dark"]), width=4)
    for x in (40, 88):
        d.line((x, 47, x, 70), fill=rgba(XMAS["ice_dark"]), width=4)
        d.line((x, 96, x, 118), fill=rgba(XMAS["ice_dark"]), width=4)
    d.line((64, 70, 64, 96), fill=rgba(XMAS["ice_dark"]), width=4)
    for y in (52, 76, 102):
        d.line((14, y, 114, y), fill=rgba(XMAS["ice_light"]), width=2)
    snow, sd = mask((HI, HI))
    sd.rectangle((0, 0, HI, 44), fill=255)
    for x in range(14, HI, 22):
        sd.ellipse((x - 11, 34, x + 11, 58 + (x // 22 % 2) * 8), fill=255)
    snow = inter(snow, body)
    paint(img, inter(dilate(snow, 3), body), XMAS["ice_deep"])
    paint(img, snow, XMAS["snow_white"])
    bottom_shade(img, snow, XMAS["snow_shade"], 8, alpha=255, blur=1)
    bottom_shade(img, body, XMAS["ice_deep"], 12, alpha=150)
    return down(img)


EDGE_THEMES = {
    "stone": {"cap": shade(PAL["stone_light"], 0.78), "face": shade(PAL["stone"], 0.78),
              "seam": shade(PAL["stone_deep"], 0.78), "shine": shade(PAL["stone"], 0.92),
              "lip": shade(PAL["stone_dark"], 0.78), "cap_seam": shade(PAL["stone"], 0.78)},
    "ice": {"cap": rgba(XMAS["snow_white"]), "face": rgba(XMAS["ice"]),
            "seam": rgba(XMAS["ice_dark"]), "shine": rgba(XMAS["ice_light"]),
            "lip": rgba(XMAS["snow_shade"]), "cap_seam": rgba(XMAS["snow_shade"])},
}
EDGE_TOP_CAP = HI // 2 + 14     # top row: lower half shown, wall face below a thin cap
EDGE_BOTTOM_CAP = OUTLINE + 30  # bottom row: upper half shown, wall cap above its face
EDGE_INNER = HI - OUTLINE       # left column: where the cap meets the floor


def edge_seams(d, theme, y0, y1):
    """Running-bond masonry between y0 and y1; tiles seamlessly left to right."""
    mid = (y0 + y1) // 2
    d.line((0, mid, HI, mid), fill=theme["seam"], width=4)
    d.line((0, mid + 4, HI, mid + 4), fill=theme["shine"], width=2)
    for x in (32, 96):
        d.line((x, y0, x, mid), fill=theme["seam"], width=4)
    for x in (0, 64, HI):
        d.line((x, mid, x, y1), fill=theme["seam"], width=4)


def edge_drips(img, top):
    drips, dd = mask((HI, HI))
    for x in range(16, HI, 32):
        dd.ellipse((x - 10, top - 6, x + 10, top + 8 + (x // 32 % 2) * 6), fill=255)
    paint(img, drips, XMAS["snow_white"])
    bottom_shade(img, drips, XMAS["snow_shade"], 4, alpha=255, blur=1)


def edge_inner_side(d, theme, y0):
    """The left wall's floor-side edge, from y0 down: lip then ink."""
    d.rectangle((EDGE_INNER - 4, y0, EDGE_INNER - 1, HI), fill=theme["lip"])
    d.rectangle((EDGE_INNER, y0, HI, HI), fill=rgba(PAL["ink"]))


def draw_edge(side, kind):
    """Arena rim tiles. One continuous wall around the arena, no gaps.

    The camera shows only the lower half of the top row and the upper half of
    the bottom row: the top strip shows a wall's front face, the bottom strip
    its top lip. Side columns show the wall's top. Right tiles mirror left ones.
    """
    if side.endswith("right"):
        return draw_edge(side.replace("right", "left"), kind).transpose(Image.FLIP_LEFT_RIGHT)
    theme = EDGE_THEMES[kind]
    img = Image.new("RGBA", (HI, HI), theme["face"])
    d = ImageDraw.Draw(img)
    if side == "top":
        d.rectangle((0, HI // 2, HI, EDGE_TOP_CAP), fill=theme["cap"])
        d.rectangle((0, EDGE_TOP_CAP, HI, EDGE_TOP_CAP + 3), fill=theme["lip"])
        edge_seams(d, theme, EDGE_TOP_CAP + 4, HI - OUTLINE)
        shadow, sd = mask((HI, HI))
        sd.rectangle((0, HI - OUTLINE - 14, HI, HI), fill=255)
        paint(img, soft(shadow, 4), theme["seam"], 120)
        d.rectangle((0, HI - OUTLINE, HI, HI), fill=rgba(PAL["ink"]))
    elif side == "bottom" or side == "bottom_left":
        d.rectangle((0, 0, HI, EDGE_BOTTOM_CAP), fill=theme["cap"])
        d.rectangle((0, EDGE_BOTTOM_CAP, HI, EDGE_BOTTOM_CAP + 3), fill=theme["lip"])
        edge_seams(d, theme, EDGE_BOTTOM_CAP + 4, HI)
        if side == "bottom":
            d.rectangle((0, 0, HI, OUTLINE), fill=rgba(PAL["ink"]))
        else:
            d.rectangle((EDGE_INNER, 0, HI, OUTLINE), fill=rgba(PAL["ink"]))
    else:  # "left" and "top_left": the wall's top, seen from above
        d.rectangle((0, 0, HI, HI), fill=theme["cap"])
        if side == "left":
            for y in (0, HI // 2, HI):
                d.line((0, y, EDGE_INNER - 4, y), fill=theme["cap_seam"], width=4)
            d.line((EDGE_INNER // 2, 0, EDGE_INNER // 2, HI // 2), fill=theme["cap_seam"], width=4)
            edge_inner_side(d, theme, 0)
        else:
            edge_inner_side(d, theme, EDGE_TOP_CAP)
    if kind == "ice" and side in ("top", "bottom", "bottom_left"):
        edge_drips(img, EDGE_TOP_CAP if side == "top" else EDGE_BOTTOM_CAP)
    return down(img)


POST_W = 68  # corner post, world pixels: 4 outside the arena edge + one wall cell (64) inside
POST_H = 36  # 4 outside + the half row (32) the camera shows, so it lines up with the rim


def draw_post(kind):
    """Squat corner block over each arena corner: hides the joins, breaks the straight edge."""
    theme = EDGE_THEMES[kind]
    w, h = POST_W * S, POST_H * S
    cap_end = int(h * 0.56)
    img = new(w, h)
    body, bd = mask((w, h))
    bd.rounded_rectangle((OUTLINE, OUTLINE, w - 1 - OUTLINE, h - 1 - OUTLINE), radius=14, fill=255)
    cap, cd = mask((w, h))
    cd.rectangle((0, 0, w, cap_end), fill=255)
    cap = inter(cap, body)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, theme["face"])
    d = ImageDraw.Draw(img)
    for x in (w // 4, w // 2, 3 * w // 4):
        d.line((x, cap_end, x, h - OUTLINE), fill=theme["seam"], width=4)
    paint(img, cap, theme["cap"])
    lip, ld = mask((w, h))
    ld.rectangle((0, cap_end, w, cap_end + 4), fill=255)
    paint(img, inter(lip, body), theme["lip"])
    if kind == "ice":
        drips, dd = mask((w, h))
        for x in range(20, w, 30):
            dd.ellipse((x - 11, cap_end - 6, x + 11, cap_end + 7 + (x // 30 % 2) * 5), fill=255)
        paint(img, inter(drips, body), XMAS["snow_white"])
        bottom_shade(img, inter(drips, body), XMAS["snow_shade"], 3, alpha=255, blur=1)
    else:
        inset, nd = mask((w, h))
        nd.rounded_rectangle((22, 14, w - 23, cap_end - 10), radius=8, fill=255)
        paint(img, dilate(inset, 3), theme["seam"])
        paint(img, inset, shade(theme["cap"], 1.12))
        top_highlight(img, inset, "#FFFFFF", 4, alpha=90)
    bottom_shade(img, body, theme["seam"], 8, alpha=150)
    top_highlight(img, cap, "#FFFFFF", 5, alpha=90)
    return down(img)


EDGE_SIDES = ("top", "bottom", "left", "right", "top_left", "top_right", "bottom_left", "bottom_right")


def draw_ice_block():
    """Sudden-death block for the Christmas map: a clear ice cube with a snow cap."""
    img = new()
    body, top = block_masks()
    face = minus(body, top)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, face, XMAS["ice_light"])
    paint(img, top, XMAS["snow_white"])
    bottom_shade(img, top, XMAS["snow_shade"], 8, alpha=255, blur=1)
    core, cd = mask((HI, HI))
    cd.rounded_rectangle((20, 54, 108, 112), radius=10, fill=255)
    paint(img, soft(core, 6), XMAS["ice"], 200)
    d = ImageDraw.Draw(img)
    for (x0, y0, x1, y1, w) in ((24, 104, 52, 60, 7), (44, 108, 66, 74, 4), (86, 106, 104, 80, 4)):
        d.line((x0, y0, x1, y1), fill=rgba("#FFFFFF", 200), width=w)
    for (x, y, r) in ((78, 66, 4), (92, 94, 3), (36, 84, 3)):
        d.ellipse((x - r, y - r, x + r, y + r), outline=rgba("#FFFFFF", 220), width=2)
    rim, rd = mask((HI, HI))
    rd.rectangle((0, 44, HI, 48), fill=255)
    paint(img, inter(rim, body), XMAS["ice_dark"])
    bottom_shade(img, body, XMAS["ice_deep"], 12, alpha=170)
    return down(img)


GIFTS = (
    ("red", "gold"),
    ("blue", "snow_white"),
    ("green", "red"),
    ("purple", "gold"),
)


def draw_gift(body_key, ribbon_key):
    img = new()
    body, top = block_masks()
    col, col_dark = XMAS[body_key], XMAS[body_key + "_dark"]
    rib = XMAS[ribbon_key]
    rib_dark = XMAS["gold_dark"] if ribbon_key == "gold" else (XMAS["red_dark"] if ribbon_key == "red" else XMAS["snow_shade"])
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, col)
    paint(img, top, shade(col, 1.3))
    d = ImageDraw.Draw(img)
    d.line((8, 44, 120, 44), fill=rgba(col_dark), width=4)
    for (x0, y0, x1, y1) in ((56, 10, 72, 44), (56, 44, 72, 118)):
        r, rd = mask((HI, HI))
        rd.rectangle((x0, y0, x1, y1), fill=255)
        r = inter(r, body)
        paint(img, r, rib)
        paint(img, minus(r, shift(r, 5, 0)), rib_dark)
    r, rd = mask((HI, HI))
    rd.rectangle((0, 70, HI, 88), fill=255)
    r = inter(r, body)
    paint(img, r, rib)
    paint(img, minus(r, shift(r, 0, -4)), rib_dark)
    bow, bd = mask((HI, HI))
    bd.ellipse((30, 8, 64, 34), fill=255)
    bd.ellipse((64, 8, 98, 34), fill=255)
    paint(img, dilate(bow, 4), PAL["ink"])
    paint(img, bow, rib)
    hole, hd = mask((HI, HI))
    hd.ellipse((40, 15, 56, 28), fill=255)
    hd.ellipse((72, 15, 88, 28), fill=255)
    paint(img, hole, col_dark)
    knot, kd = mask((HI, HI))
    kd.ellipse((54, 14, 74, 34), fill=255)
    paint(img, dilate(knot, 4), PAL["ink"])
    paint(img, knot, rib)
    bottom_shade(img, body, col_dark, 12, alpha=170)
    top_highlight(img, top, "#FFFFFF", 6, alpha=90)
    cap, cd = mask((HI, HI))
    cd.ellipse((82, 40, 114, 56), fill=255)
    cap = inter(cap, body)
    paint(img, cap, XMAS["snow_white"])
    return down(img)


def fir_tiers(img, tiers, outline=OUTLINE):
    """Draw stacked fir tiers (apex_y, base_y, half_width), the lowest last."""
    for (ya, yb, hw) in tiers:
        tri, md = mask((HI, HI))
        md.polygon([(64, ya), (64 + hw, yb - 6), (64 - hw, yb - 6)], fill=255)
        md.rounded_rectangle((64 - hw, yb - 14, 64 + hw, yb), radius=7, fill=255)
        paint(img, dilate(tri, outline), PAL["ink"])
        paint(img, tri, XMAS["fir"])
        left, ld = mask((HI, HI))
        ld.polygon([(64, ya), (64, yb), (0, yb)], fill=255)
        paint(img, inter(left, tri), XMAS["fir_dark"], 150)
        top_highlight(img, tri, XMAS["fir_light"], 5, alpha=200, blur=1)
        sn, sd = mask((HI, HI))
        span = yb - ya
        sd.polygon([(64, ya), (64 + hw * 0.55, ya + span * 0.55), (64 - hw * 0.55, ya + span * 0.55)], fill=255)
        sd.ellipse((64 - hw * 0.55, ya + span * 0.42, 64 - hw * 0.1, ya + span * 0.7), fill=255)
        sd.ellipse((64 + hw * 0.1, ya + span * 0.42, 64 + hw * 0.55, ya + span * 0.7), fill=255)
        paint(img, inter(sn, tri), XMAS["snow_white"], 235)


def bauble(d, x, y, r, col, dark):
    d.ellipse((x - r - 3, y - r - 3, x + r + 3, y + r + 3), fill=rgba(PAL["ink"]))
    d.ellipse((x - r, y - r, x + r, y + r), fill=rgba(col))
    d.ellipse((x - r * 0.6, y - r * 0.1, x + r * 0.8, y + r * 0.9), fill=rgba(dark))
    d.ellipse((x - r * 0.8, y - r * 0.8, x + r * 0.1, y + r * 0.1), fill=rgba(shade(col, 1.45)))


def star(img, cx, cy, r):
    m, md = mask((HI, HI))
    md.polygon(star_points(cx, cy, r, -math.pi / 2), fill=255)
    paint(img, dilate(m, 4), PAL["ink"])
    paint(img, m, XMAS["gold"])
    top_highlight(img, m, "#FFF1A8", 4, alpha=255, blur=1)


def draw_fir_rock():
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((18, 104, 110, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 70)
    mound, mdn = mask((HI, HI))
    mdn.ellipse((22, 100, 106, 124), fill=255)
    paint(img, dilate(mound, 3), PAL["ink"])
    paint(img, mound, XMAS["snow_white"])
    bottom_shade(img, mound, XMAS["snow_shade"], 6, alpha=255, blur=1)
    trunk, td = mask((HI, HI))
    td.rectangle((54, 94, 74, 112), fill=255)
    paint(img, dilate(trunk, 4), PAL["ink"])
    paint(img, trunk, PAL["trunk_dark"])
    fir_tiers(img, [(16, 62, 30), (38, 88, 40), (60, 108, 50)])
    d = ImageDraw.Draw(img)
    for (x, y, c) in ((70, 56, "red"), (50, 82, "red"), (82, 96, "red")):
        bauble(d, x, y, 6, XMAS[c], XMAS[c + "_dark"])
    return down(img)


def draw_snowman():
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((14, 104, 114, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 70)
    d = ImageDraw.Draw(img)
    d.line((22, 84, 4, 66), fill=rgba(PAL["ink"]), width=12)
    d.line((106, 84, 124, 66), fill=rgba(PAL["ink"]), width=12)
    d.line((22, 84, 6, 68), fill=rgba(PAL["trunk_dark"]), width=6)
    d.line((106, 84, 122, 68), fill=rgba(PAL["trunk_dark"]), width=6)
    body, bd = mask((HI, HI))
    bd.ellipse((22, 64, 106, 118), fill=255)
    bd.ellipse((36, 30, 92, 84), fill=255)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, XMAS["snow_white"])
    bottom_shade(img, body, XMAS["snow_shade"], 18, alpha=255, blur=4)
    scarf, sc = mask((HI, HI))
    sc.rounded_rectangle((36, 70, 92, 84), radius=7, fill=255)
    sc.rounded_rectangle((72, 78, 86, 106), radius=5, fill=255)
    paint(img, dilate(scarf, 4), PAL["ink"])
    paint(img, scarf, XMAS["red"])
    d.line((42, 77, 86, 77), fill=rgba(XMAS["red_dark"]), width=3)
    for y in (92, 106):
        d.ellipse((59, y - 4, 69, y + 6), fill=rgba(PAL["ink"]))
    hat, hd = mask((HI, HI))
    hd.rectangle((46, 8, 82, 36), fill=255)
    hd.rounded_rectangle((36, 30, 92, 42), radius=5, fill=255)
    paint(img, dilate(hat, 4), PAL["ink"])
    paint(img, hat, PAL["bomb"])
    band, bnd = mask((HI, HI))
    bnd.rectangle((46, 22, 82, 30), fill=255)
    paint(img, band, XMAS["red"])
    top_highlight(img, hat, PAL["bomb_light"], 5, alpha=200, blur=1)
    for x in (53, 75):
        d.ellipse((x - 4, 47, x + 4, 55), fill=rgba(PAL["ink"]))
    nose, nd = mask((HI, HI))
    nd.polygon([(60, 56), (92, 62), (60, 68)], fill=255)
    paint(img, dilate(nose, 3), PAL["ink"])
    paint(img, nose, "#FF8C1A")
    return down(img)


def draw_xmas_tree():
    img = new()
    ground, gd = mask((HI, HI))
    gd.ellipse((14, 100, 114, 126), fill=255)
    paint(img, dilate(ground, 4), PAL["ink"])
    paint(img, ground, XMAS["snow_white"])
    bottom_shade(img, ground, XMAS["snow_shade"], 8, alpha=255, blur=1)
    trunk, td = mask((HI, HI))
    td.rectangle((54, 96, 74, 114), fill=255)
    paint(img, dilate(trunk, 4), PAL["ink"])
    paint(img, trunk, PAL["trunk_dark"])
    fir_tiers(img, [(14, 52, 28), (34, 76, 42), (56, 100, 54)])
    return down(img)


BAUBLES = (
    (46, 70, "red"), (82, 66, "gold"), (64, 50, "blue"), (34, 92, "gold"),
    (62, 88, "purple"), (96, 90, "red"), (52, 30, "gold"), (74, 34, "red"),
    (50, 108, "blue"), (82, 108, "green"),
)
GREY = "#9AA9B8"


def mix(c1, c2, t):
    a, b = rgba(c1), rgba(c2)
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)


def draw_xmas_tree_fruit():
    """Overlay frames (64 px): 0 bud, 1-3 baubles growing and colouring, 4 ripe with star and gifts, 5 ripe with shine."""
    stages = [(0, 0.0, 0.0), (4, 0.45, 0.0), (7, 0.7, 0.4), (9, 0.9, 0.75), (10, 1.0, 1.0), (10, 1.0, 1.0)]
    sheet = Image.new("RGBA", (CELL * len(stages), CELL), (0, 0, 0, 0))
    for i, (count, size, t) in enumerate(stages):
        img = new()
        d = ImageDraw.Draw(img)
        if count == 0:
            for (x, y) in ((50, 66), (78, 66), (64, 82)):
                d.ellipse((x - 6, y - 6, x + 6, y + 6), fill=rgba(PAL["ink"]))
                d.ellipse((x - 3, y - 3, x + 3, y + 3), fill=rgba(GREY))
        for (x, y, c) in BAUBLES[:count]:
            bauble(d, x, y, round(7 * size + 1), mix(GREY, XMAS[c], t), mix(GREY, XMAS[c + "_dark"], t))
        if i >= 4:
            star(img, 64, 14, 15)
            for (gx, gy, c, r) in ((22, 112, "red", "gold"), (104, 114, "blue", "snow_white")):
                g, gd = mask((HI, HI))
                gd.rounded_rectangle((gx - 14, gy - 12, gx + 14, gy + 8), radius=3, fill=255)
                paint(img, dilate(g, 3), PAL["ink"])
                paint(img, g, XMAS[c])
                rb, rbd = mask((HI, HI))
                rbd.rectangle((gx - 3, gy - 12, gx + 3, gy + 8), fill=255)
                paint(img, inter(rb, g), XMAS[r])
        if i == 5:
            for (x, y, r) in ((34, 56, 9), (94, 54, 8), (64, 100, 8), (60, 12, 10)):
                d.polygon([(x, y - r), (x + r * 0.3, y - r * 0.3), (x + r, y), (x + r * 0.3, y + r * 0.3),
                           (x, y + r), (x - r * 0.3, y + r * 0.3), (x - r, y), (x - r * 0.3, y - r * 0.3)],
                          fill=rgba("#FFFFFF"))
        sheet.paste(down(img), (i * CELL, 0))
    return sheet


PAD = 40
WBAND = (22, 106)
WATER_RHOS = ((14, 0), (42, 64), (70, 0))      # foam lines: (distance from inner bank, phase)
WATER_STREAKS = ((28, 40), (56, 104))


def water_mask(kind):
    BW = HI + 2 * PAD
    m, d = mask((BW, BW))
    a, b = WBAND
    P = PAD
    if kind == "h":
        d.rectangle((0, a + P, BW, b + P), fill=255)
    elif kind == "v":
        d.rectangle((a + P, 0, b + P, BW), fill=255)
    else:
        R = 44
        d.rectangle((0, a + P, b + P, b + P), fill=255)
        d.rectangle((a + P, a + P, b + P, BW), fill=255)
        d.rectangle((b + P - R, a + P, b + P, a + P + R), fill=0)
        d.pieslice((b + P - 2 * R, a + P, b + P, a + P + 2 * R), 270, 360, fill=255)
        r = 14
        fil, fd = mask((BW, BW))
        fd.rectangle((a + P - r, b + P, a + P, b + P + r), fill=255)
        fd.ellipse((a + P - 2 * r, b + P, a + P, b + P + 2 * r), fill=0)
        m = union(m, fil)
    return m


def flow_pt(kind, rho, s):
    ix, iy = WBAND[0], WBAND[1]
    arc = math.pi * rho / 2
    if kind == "h":
        return ix + s, iy - rho
    if kind == "v":
        return ix + rho, iy + s - arc
    if s < 0:
        return ix + s, iy - rho
    if s <= arc:
        t = s / rho
        return ix + rho * math.sin(t), iy - rho * math.cos(t)
    return ix + rho, iy + s - arc


def draw_flow(d, kind, rho, s0, length, rmax, rmin=0.8):
    n = max(2, int(length / 2))
    for i in range(n + 1):
        t = i / n
        x, y = flow_pt(kind, rho, s0 + length * t)
        r = rmin + (rmax - rmin) * math.sin(math.pi * t)
        d.ellipse((x + PAD - r, y + PAD - r, x + PAD + r, y + PAD + r), fill=255)


def draw_water_frame(kind, f, grass):
    BW = HI + 2 * PAD
    img = Image.new("RGBA", (BW, BW), rgba(PAL["grass"]))
    img.paste(grass, (PAD, PAD))
    W = water_mask(kind)
    paint(img, soft(dilate(W, 11), 3), PAL["grass_dark"], 150)
    paint(img, dilate(W, 5), PAL["sand"])
    paint(img, W, PAL["water"])
    rim = inter(soft(minus(W, erode(W, 12)), 4), W)
    paint(img, rim, PAL["water_light"], 170)
    paint(img, inter(soft(erode(W, 26), 7), W), PAL["water_deep"], 100)
    shift_s = f * 32
    streak, std = mask((BW, BW))
    for (rho, off) in WATER_STREAKS:
        for k in range(-3, 4):
            draw_flow(std, kind, rho, off + k * 128 + shift_s, 40, 3.2)
    paint(img, inter(streak, W), PAL["water_deep"], 150)
    foam, fd = mask((BW, BW))
    for (rho, off) in WATER_RHOS:
        for k in range(-3, 4):
            draw_flow(fd, kind, rho, off + k * 128 + shift_s, 34, 3.6)
    for (rho, s) in ((28, 100), (56, 20)):
        for k in range(-3, 4):
            x, y = flow_pt(kind, rho, s + k * 128 + shift_s)
            fd.ellipse((x + PAD - 2.5, y + PAD - 2.5, x + PAD + 2.5, y + PAD + 2.5), fill=255)
    paint(img, inter(foam, W), PAL["foam"], 235)
    chev, cd = mask((BW, BW))
    for k in range(-3, 4):
        s = 36 + k * 128 + shift_s
        pts = [flow_pt(kind, 42 + 17, s - 15), flow_pt(kind, 42, s), flow_pt(kind, 42 - 17, s - 15)]
        cd.line([(x + PAD, y + PAD) for (x, y) in pts], fill=255, width=5, joint="curve")
    paint(img, inter(chev, W), PAL["water_light"], 235)
    return img.crop((PAD, PAD, PAD + HI, PAD + HI))


def draw_water(kind):
    grass = draw_floor(PAL["grass"], 1).resize((HI, HI), Image.LANCZOS)
    sheet = Image.new("RGBA", (CELL * 4, CELL), (0, 0, 0, 0))
    for f in range(4):
        sheet.alpha_composite(down(draw_water_frame(kind, f, grass)), (f * CELL, 0))
    return sheet


# Rows (horizontal reference, tip of the arm end points right):
#   0 centre cross (L R U D), 1 middle arm (L R), 2 arm end (L), 3 T (L R D), 4 corner (L D),
#   5 solo (closed on every side)
EXP_CENTER, EXP_MIDDLE, EXP_END, EXP_T, EXP_CORNER, EXP_SOLO = range(6)
EXP_OPEN = {EXP_CENTER: "LRUD", EXP_MIDDLE: "LR", EXP_END: "L", EXP_T: "LRD", EXP_CORNER: "LD", EXP_SOLO: ""}
EXP_W = 3 * HI          # each piece is drawn in the middle of a 3x3 canvas
EXP_C = EXP_W // 2      # canvas centre = cell centre
FIRE_RAMP = ["#FFFFFF", "#FFF3A6", "#FFD23D", "#FF9A1F", "#F0502A", "#B8282C", "#7A2230", "#4E2A30"]
# per frame: arm half-width (hi-res), puff pulse (0/1), heat shift (+ = darker), alpha, smoke amount
EXP_FRAMES = [
    (14, 0, -1.2, 255, 0.0),
    (30, 0, -0.3, 255, 0.0),
    (32, 1, 0.0, 255, 0.0),
    (31, 0, 0.15, 255, 0.0),
    (26, 1, 0.6, 255, 0.15),
    (18, 0, 1.2, 235, 0.45),
    (11, 1, 1.9, 170, 0.75),
]


def lerp_col(a, b, t):
    a, b = rgba(a), rgba(b)
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3)) + (255,)


def fire_col(i):
    i = max(0.0, min(len(FIRE_RAMP) - 1.0, i))
    lo = int(i)
    hi = min(lo + 1, len(FIRE_RAMP) - 1)
    return lerp_col(FIRE_RAMP[lo], FIRE_RAMP[hi], i - lo)


def erode_round(m, depth):
    """Round erosion: blur then threshold (corners get rounder, not square)."""
    if depth <= 0:
        return m
    return m.filter(ImageFilter.GaussianBlur(depth / 2)).point(lambda v: 255 if v >= 250 else 0)


def exp_disc(d, dx, dy, r):
    c = EXP_C
    d.ellipse((c + dx - r, c + dy - r, c + dx + r, c + dy + r), fill=255)


def exp_half_arm(h, phase):
    """Arm from the cell centre to the right canvas edge, bubbly puffs on both edges.

    The puff pattern repeats every 64 hi-res px from the centre, so every cell
    of a straight arm is identical and the arm is symmetric under 90 deg turns.
    """
    m, d = mask((EXP_W, EXP_W))
    c = EXP_C
    d.rectangle((c, c - h, EXP_W, c + h - 1), fill=255)
    for k in range(0, 7):
        # big puffs half-way between seams, small ones on the centre and the seams
        # (keeps the cell corners clear so two seams never fight over them)
        r = h * ((0.42 + 0.05 * phase) if k % 2 else 0.26)
        for dy in (-h * 0.86, h * 0.86):
            exp_disc(d, k * 32, dy, r)
    return union(m, m.transpose(Image.FLIP_TOP_BOTTOM))


def exp_mask(row, h, phase):
    right = exp_half_arm(h, phase)
    arms = {"R": right, "L": right.transpose(Image.ROTATE_180),
            "U": right.transpose(Image.ROTATE_90), "D": right.transpose(Image.ROTATE_270)}
    m = Image.new("L", (EXP_W, EXP_W), 0)
    for side in EXP_OPEN[row]:
        m = union(m, arms[side])
    extra, d = mask((EXP_W, EXP_W))
    if row == EXP_CENTER:
        exp_disc(d, 0, 0, 1.25 * h)
        for sx in (-1, 1):
            for sy in (-1, 1):
                exp_disc(d, sx * 0.8 * h, sy * 0.8 * h, 0.42 * h)
    elif row == EXP_END:
        d.ellipse((EXP_C - h, EXP_C - h, EXP_C + 1.2 * h, EXP_C + h), fill=255)
        for sy in (-1, 1):
            exp_disc(d, 0.62 * h, sy * 0.55 * h, 0.5 * h)
    elif row == EXP_T:
        exp_disc(d, 0, 0, 1.1 * h)
        for sx in (-1, 1):
            exp_disc(d, sx * 0.78 * h, 0.78 * h, 0.4 * h)
    elif row == EXP_CORNER:
        exp_disc(d, 0, 0, h)
        exp_disc(d, 0.5 * h, -0.5 * h, 0.62 * h)
        exp_disc(d, -0.78 * h, 0.78 * h, 0.4 * h)
    elif row == EXP_SOLO:
        exp_disc(d, 0, 0, 1.1 * h)
        for i in range(8):
            a = math.radians(22.5 + 45 * i)
            exp_disc(d, 0.95 * h * math.cos(a), 0.95 * h * math.sin(a), 0.34 * h)
    return union(m, extra)


def exp_render(m, h, heat, alpha, smoke):
    img = new(EXP_W, EXP_W)
    ink = lerp_col(PAL["fire_ink"], "#3E3640", smoke)
    paint(img, dilate(m, OUTLINE), ink)
    for k, depth in enumerate((0, 0.24, 0.48, 0.74, 1.0)):
        col = fire_col(4 - k + heat * 1.6)
        col = lerp_col(col, PAL["smoke_dark"], smoke * (0.7 - 0.15 * k))
        layer = m if depth == 0 else inter(soft(erode_round(m, depth * h), 2.5), m)
        paint(img, layer, col)
    if alpha < 255:
        a = img.getchannel("A").point(lambda v: v * alpha // 255)
        img.putalpha(a)
    return img


def exp_blend_edges(piece, arm, open_sides, solid=4, band=6):
    """Make each open side identical to the plain arm (solid px, then a `band` px fade)."""
    for side in open_sides:
        ref = arm if side in "LR" else arm.transpose(Image.ROTATE_90)
        g = Image.new("L", (HI, HI), 0)
        gd = ImageDraw.Draw(g)
        for i in range(solid + band):
            v = 255 if i < solid else int(255 * (1 - (i - solid) / band) ** 1.5)
            if side == "R":
                gd.line((HI - 1 - i, 0, HI - 1 - i, HI), fill=v)
            elif side == "L":
                gd.line((i, 0, i, HI), fill=v)
            elif side == "D":
                gd.line((0, HI - 1 - i, HI, HI - 1 - i), fill=v)
            else:
                gd.line((0, i, HI, i), fill=v)
        piece = Image.composite(ref, piece, g)
    return piece


def draw_explosion_sheet():
    sheet = Image.new("RGBA", (CELL * 7, CELL * 6), (0, 0, 0, 0))
    box = (HI, HI, 2 * HI, 2 * HI)
    for f, (h, phase, heat, alpha, smoke) in enumerate(EXP_FRAMES):
        arm = exp_render(exp_mask(EXP_MIDDLE, h, phase), h, heat, alpha, smoke).crop(box)
        for row in range(6):
            if row == EXP_MIDDLE:
                piece = arm
            else:
                piece = exp_render(exp_mask(row, h, phase), h, heat, alpha, smoke).crop(box)
                piece = exp_blend_edges(piece, arm, EXP_OPEN[row])
            sheet.alpha_composite(down(piece), (f * CELL, row * CELL))
    return sheet


LOGO_MONKEY_H = 212   # height of the monkey and bomb in the 220 px tall logo


def draw_logo():
    W, H = 600 * S, 220 * S
    img = new(W, H)
    # The app icon's monkey with its bomb, so the menu matches the launcher.
    art = icon_canvas()
    draw_icon_monkey(art, logo=True)
    art = art.crop(art.getbbox())
    k = LOGO_MONKEY_H * S / art.height
    art = art.resize((round(art.width * k), round(art.height * k)), Image.LANCZOS)
    text = "BOOM BRICK"
    left = art.width + 4 * S
    size = 120 * S
    while True:
        font = ImageFont.truetype(str(LOGO_FONT), size)
        bb = font.getbbox(text)
        if bb[2] - bb[0] <= W - left - 24 * S:
            break
        size -= 2
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    x = left + (W - left - 16 * S - tw) // 2 - bb[0]
    y = (H - th) // 2 - bb[1] + 6 * S
    tm = Image.new("L", (W, H), 0)
    ImageDraw.Draw(tm).text((x, y), text, font=font, fill=255)
    # A round stroke, not dilate(): the square filter gave the letters flat, cut-looking corners.
    outline = Image.new("L", (W, H), 0)
    ImageDraw.Draw(outline).text((x, y), text, font=font, fill=255, stroke_width=7 * S, stroke_fill=255)

    paint(img, shift(outline, 0, 7 * S), PAL["ink"], 120)
    paint(img, outline, PAL["ink"])
    grad = Image.new("RGBA", (W, H))
    top = rgba(PAL["spark"])
    bot = rgba(PAL["spark_out"])
    gd = ImageDraw.Draw(grad)
    y0, y1 = y + bb[1], y + bb[3]
    for yy in range(H):
        t = min(1, max(0, (yy - y0) / max(1, (y1 - y0))))
        gd.line((0, yy, W, yy), fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)) + (255,))
    grad.putalpha(tm)
    img.alpha_composite(grad)
    band = minus(tm, shift(tm, 0, 6 * S))
    paint(img, band, PAL["cream"], 200)
    bottom_shade(img, tm, "#C2410C", 5 * S, alpha=170, blur=S)

    img.alpha_composite(art, (0, (H - art.height) // 2))
    return down(img, (600, 220))


def hills_polygon(W, H, base, amp, freq, phase, seed):
    rnd = random.Random(seed)
    k2, p2 = rnd.uniform(1.8, 2.6), rnd.uniform(0, 6)
    pts = [(0, H)]
    for x in range(0, W + 1, 8):
        t = x / W
        y = base + amp * math.sin(t * freq * math.pi * 2 + phase) + amp * 0.4 * math.sin(t * freq * k2 * math.pi * 2 + p2)
        pts.append((x, y))
    pts.append((W, H))
    return pts


def leaf(draw, x, y, length, width, angle, fill, vein):
    a = math.radians(angle)
    ca, sa = math.cos(a), math.sin(a)
    pts = []
    for i in range(0, 21):
        t = i / 20
        pts.append((t * length, width * math.sin(t * math.pi) * (1 - 0.3 * t)))
    for i in range(20, -1, -1):
        t = i / 20
        pts.append((t * length, -width * math.sin(t * math.pi) * (1 - 0.3 * t)))
    rot = [(x + px * ca - py * sa, y + px * sa + py * ca) for (px, py) in pts]
    draw.polygon(rot, fill=fill)
    draw.line((x, y, x + length * 0.85 * ca, y + length * 0.85 * sa), fill=vein, width=max(2, int(width * 0.12)))


def draw_menu_background():
    W, H = 1152 * S, 648 * S
    img = Image.new("RGBA", (W, H))
    d = ImageDraw.Draw(img)
    a, b = rgba(PAL["sky_top"]), rgba(PAL["sky_bottom"])
    for y in range(H):
        t = y / H
        d.line((0, y, W, y), fill=tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,))
    glow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(glow).ellipse((W * 0.62, H * 0.08, W * 0.82, H * 0.08 + W * 0.2), fill=255)
    paint(img, glow.filter(ImageFilter.GaussianBlur(60 * S)), "#FFFBE0", 200)
    sun = Image.new("L", (W, H), 0)
    ImageDraw.Draw(sun).ellipse((W * 0.69, H * 0.16, W * 0.75, H * 0.16 + W * 0.06), fill=255)
    paint(img, sun, "#FFF5C2", 230)
    cl = Image.new("L", (W, H), 0)
    cd = ImageDraw.Draw(cl)
    for (cx, cy, s) in ((0.18, 0.16, 1.0), (0.45, 0.10, 0.7), (0.88, 0.30, 0.8)):
        cx, cy = cx * W, cy * H
        r = 40 * S * s
        for (ox, oy, rr) in ((-1.4, 0.3, 0.8), (0, 0, 1.1), (1.3, 0.25, 0.85), (0.6, 0.45, 0.8), (-0.6, 0.45, 0.8)):
            cd.ellipse((cx + ox * r - rr * r, cy + oy * r - rr * r, cx + ox * r + rr * r, cy + oy * r + rr * r), fill=255)
    paint(img, cl, "#FFFFFF", 210)

    layers = [
        (H * 0.58, 26 * S, 1.3, 0.4, PAL["hill_far"], 30),
        (H * 0.70, 30 * S, 1.8, 2.1, PAL["hill_mid"], 22),
        (H * 0.84, 22 * S, 2.4, 4.0, PAL["hill_near"], 0),
    ]
    rnd = random.Random(3)
    for i, (base, amp, freq, ph, col, crowns) in enumerate(layers):
        poly = hills_polygon(W, H, base, amp, freq, ph, i)
        crown_col = rgba(shade(col, 0.9))
        for _ in range(crowns):
            x = rnd.uniform(0, W)
            hy = min(poly[1:-1], key=lambda p: abs(p[0] - x))[1]
            r = rnd.uniform(16, 30) * S * (1.3 if i else 1.0)
            y = hy + rnd.uniform(0, 10) * S
            d.ellipse((x - r, y - r, x + r, y + r), fill=crown_col)
        d.polygon(poly, fill=rgba(col))

    dark = rgba(PAL["jungle_dark"])
    leafc = rgba(PAL["leaf"])
    leafl = rgba(PAL["leaf_light"])
    vein = rgba(shade(PAL["jungle_dark"], 0.85))
    for side in (0, 1):
        x0 = 0 if side == 0 else W
        sgn = 1 if side == 0 else -1
        for i in range(9):
            y = H * (0.05 + i * 0.12) + rnd.uniform(-20, 20) * S
            ang = (rnd.uniform(-35, 25) if side == 0 else 180 + rnd.uniform(-25, 35))
            L = rnd.uniform(150, 230) * S
            leaf(d, x0 - sgn * 30 * S, y, L, L * 0.28, ang, dark if i % 2 else leafc, vein)
        for i in range(6):
            y = H * (0.1 + i * 0.16) + rnd.uniform(-20, 20) * S
            ang = (rnd.uniform(-20, 30) if side == 0 else 180 + rnd.uniform(-30, 20))
            L = rnd.uniform(110, 160) * S
            leaf(d, x0 - sgn * 10 * S, y, L, L * 0.26, ang, leafl, vein)
    for vx in (0.14, 0.27, 0.78, 0.9):
        x = vx * W
        length = rnd.uniform(0.18, 0.34) * H
        pts = [(x + 10 * S * math.sin(t / 30), t) for t in range(0, int(length), 6)]
        d.line(pts, fill=dark, width=6 * S, joint="curve")
        for j, (px, py) in enumerate(pts[10::14]):
            ang = 30 if j % 2 else 150
            leaf(d, px, py, 34 * S, 11 * S, ang, leafc, vein)
        ex, ey = pts[-1]
        leaf(d, ex, ey, 40 * S, 13 * S, 80, leafl, vein)
    for i in range(16):
        x = i / 15 * W + rnd.uniform(-30, 30) * S
        r = rnd.uniform(40, 70) * S
        d.ellipse((x - r, -r * 1.1, x + r, r * 0.55), fill=dark)
    for i in range(14):
        x = (i + 0.5) / 14 * W + rnd.uniform(-30, 30) * S
        leaf(d, x, 0, rnd.uniform(60, 90) * S, 20 * S, 90 + rnd.uniform(-25, 25), leafc, vein)
    return down(img, (1152, 648))


ICON = 256          # app icon size; the art is drawn in these units
ICON_BLEED = 64     # margin around it: Android adaptive layers are 108 dp for a 72 dp view
ICON_BG = ("#5CC8FF", "#1F7FE0", "#0A2A7A")     # background: centre, middle, edge (deep and saturated, to set off the warm monkey)
ICON_RAYS = 14                  # faint light rays behind the head
SPARK_GLOW_ON_MONKEY = "#E0A82A"   # the spark's yellow glow where it lands on the monkey: darker, as he is in shade
# Rim lights on the icon bomb: colour, shift away from the lit side, blur, alpha.
# A light steel edge on the lower left keeps the dark bomb apart from the brown monkey at small sizes;
# a faint sky rim on the lower right faces the blue background.
ICON_BOMB_RIMS = [("#A9A6C4", 5, -6, 2.5, 200), ("#8BE6FF", -5, -6, 2.5, 110)]
FINGER_CUT = 0.35   # share of each finger's length removed from its base (icon and logo)
ICON_ZOOM = (0.98, -2, -24)       # scale of the drawn monkey around the centre, then its shift: a close-up, the tuft runs off the top


def icon_canvas():
    return new((ICON + 2 * ICON_BLEED) * S, (ICON + 2 * ICON_BLEED) * S)


def ix(*v):
    """Icon units -> canvas pixels (the canvas includes the bleed)."""
    return tuple((x + ICON_BLEED) * S for x in v)


def icon_background():
    """Radial gradient, brightest behind the spark side of the face."""
    side = (ICON + 2 * ICON_BLEED) * S
    centre, mid, edge = (Image.new("RGBA", (side, side), rgba(c)) for c in ICON_BG)
    r = 230 * S
    g = Image.new("L", (side, side), 255)
    g.paste(Image.radial_gradient("L").resize((2 * r, 2 * r), Image.BICUBIC),
            tuple(int(v - r) for v in ix(150, 110)))
    out = Image.composite(mid, centre, g.point(lambda v: min(255, v * 2)))
    out = Image.composite(edge, out, g.point(lambda v: max(0, v * 2 - 255)))
    rays, rd = mask(out.size)
    ox, oy = ix(150, 110)
    for i in range(ICON_RAYS):
        a, w = 2 * math.pi * i / ICON_RAYS, math.pi / ICON_RAYS * 0.55
        rd.polygon([(ox, oy)] + [(ox + side * math.cos(a + t), oy + side * math.sin(a + t)) for t in (-w, w)], fill=255)
    paint(out, inter(soft(rays, 3 * S), g.point(lambda v: 255 - v)), "#FFFFFF", 40)   # rays fade out toward the edge
    return out


def soft_light(img, m, color, dx, dy, blur, alpha=255):
    """Light (or shade) the side of m facing (-dx, -dy) with a smooth falloff: a soft volume, no band."""
    far = soft(shift(m, round(dx), round(dy)), blur)
    paint(img, minus(m, far), color, alpha)


def draw_icon_monkey(fg, logo=False):
    """Monkey head turned and tilted toward the bomb it holds up, with a sly toothy grin.

    logo: for the menu logo, no palm or forearm (the icon cuts the arm at its edge) and a dark ink drop shadow like the letters,
    and a neutral rim on the bomb instead of the blue sky light.

    Key light from the top left, a warm rim from the spark on the right, soft contact shadows.
    Thick ink on the outer silhouette, thinner brown lines inside."""
    fur, fur_l, fur_d = FUR
    fur_l, fur_d = shade(fur_l, 1.15), shade(fur_d, 0.68)       # stronger contrast than the sprites
    skin, skin_l, skin_d = SKIN
    band_c, band_l, band_d = PLAYERS["red"]
    ink, line = PAL["ink"], "#4A2A1A"
    ow, thin = 6 * S, 3 * S        # thick outer ink so the shape holds at 32 px
    size = fg.size

    def ell(cx, cy, rx, ry):
        m, d = mask(size)
        d.ellipse(ix(cx - rx, cy - ry, cx + rx, cy + ry), fill=255)
        return m

    def poly(*pts):
        m, d = mask(size)
        d.polygon([ix(*p) for p in pts], fill=255)
        return m

    def stroke(pts, width):
        m, d = mask(size)
        d.line([ix(*p) for p in pts], fill=255, width=round(width * S), joint="curve")
        for p in (pts[0], pts[-1]):
            x, y = ix(*p)
            d.ellipse((x - width * S / 2, y - width * S / 2, x + width * S / 2, y + width * S / 2), fill=255)
        return m

    def lit(img, m, base, light, dark, depth, alpha_l=230, alpha_d=220, edge=None):
        """Fill m with base, a soft top-left light, a soft bottom-right shade, and a thin bright edge."""
        paint(img, m, base)
        soft_light(img, m, light, depth, depth, depth * 1.2, alpha_l)
        soft_light(img, m, dark, -depth, -depth * 1.4, depth * 1.4, alpha_d)
        if edge:
            soft_light(img, m, edge, 3 * S, 3 * S, 2 * S, 150)

    # ---- Head layer: drawn upright, then tilted toward the bomb.
    hl = icon_canvas()
    head = union(ell(108, 130, 100, 104), ell(110, 180, 84, 80))
    tuft = poly((78, 40), (88, 2), (102, 30), (114, -4), (126, 30), (146, 8), (140, 44))
    cheeks = union(poly((30, 190), (2, 204), (34, 214)), poly((40, 220), (16, 238), (48, 236)))
    skull = union(union(head, tuft), cheeks)
    ears = union(ell(6, 146, 30, 32), ell(214, 128, 24, 28))
    inner_ears = union(ell(10, 148, 15, 17), ell(215, 130, 11, 15))
    paint(hl, dilate(union(skull, ears), ow), ink)
    lit(hl, ears, fur, fur_l, fur_d, 10 * S)
    paint(hl, inner_ears, skin_d)
    soft_light(hl, inner_ears, line, 4 * S, 4 * S, 4 * S, 140)
    paint(hl, minus(dilate(skull, thin), skull), ink)
    lit(hl, skull, fur, fur_l, fur_d, 30 * S, edge="#E9B98A")

    # Face mask, turned a little to the right: the far (right) side is narrower.
    face = inter(union(union(ell(80, 136, 42, 46), ell(146, 136, 36, 44)), ell(116, 192, 64, 48)), head)
    paint(hl, soft(dilate(face, 2 * S), 3 * S), fur_d, 120)
    paint(hl, minus(dilate(face, S), face), line, 160)
    lit(hl, face, skin, skin_l, skin_d, 16 * S, alpha_l=240, alpha_d=225)

    # Brows (with a little shadow) and half-closed eyes looking at the bomb.
    brows = union(stroke([(56, 104), (80, 104), (102, 114)], 10), stroke([(124, 106), (144, 84), (166, 86)], 9))
    paint(hl, inter(soft(shift(brows, 0, 5 * S), 3 * S), face), skin_d, 220)
    paint(hl, brows, shade(FUR[2], 0.85))
    for cx, rx, lid in ((82, 21, ((58, 119), (106, 124))), (146, 18, ((126, 124), (166, 117)))):
        eye = ell(cx, 143, rx, 28)
        (x0, y0), (x1, y1) = lid
        eye = minus(eye, poly((x0 - 10, y0 - 60), (x1 + 10, y1 - 60), (x1 + 10, y1), (x0 - 10, y0)))
        paint(hl, eye, ink)
        paint(hl, inter(soft(ell(cx - 2, 164, 13, 9), 3 * S), eye), "#5A4A6E", 210)   # soft bounce light
        paint(hl, stroke([(x0 - 2, y0), (x1 + 2, y1)], 6), ink)
        paint(hl, ell(cx - 4, 138, 8.5, 8.5), PAL["white"])                        # looks at the player
        paint(hl, ell(cx + 6, 152, 3, 3), PAL["white"], 200)

    # Nostrils and a wide, lopsided toothy grin.
    paint(hl, union(ell(110, 170, 3.5, 2.8), ell(124, 170, 3.5, 2.8)), line)
    mouth, md = mask(size)
    md.chord(ix(52, 152, 176, 242), 0, 180, fill=255)
    mouth = mouth.rotate(14, resample=Image.BICUBIC, center=ix(115, 194))
    paint(hl, dilate(mouth, S), ink)
    inside = erode(mouth, 3 * S)
    paint(hl, inside, "#4A1E2A")
    paint(hl, inter(inside, soft(ell(120, 230, 30, 18), 2 * S)), BLUSH)          # tongue
    teeth = minus(inside, shift(mouth, 0, 14 * S))                               # the top band of the mouth
    paint(hl, teeth, PAL["white"])
    soft_light(hl, teeth, "#D8D2E0", 0, -4 * S, 2 * S, 200)

    # Headband, tilted up to the right; the knot and tails fly out on the left.
    band = inter(poly((-30, 62), (260, 36), (260, 68), (-30, 94)), head)
    paint(hl, inter(soft(shift(band, 0, 7 * S), 5 * S), head), fur_d, 190)   # shadow on the forehead
    tails = union(poly((20, 66), (-6, 12), (14, 18), (40, 50)), poly((8, 82), (-40, 44), (-28, 34), (16, 66)))
    knot = ell(12, 78, 13, 14)
    paint(hl, dilate(union(tails, knot), ow), ink)
    paint(hl, minus(dilate(band, thin), band), ink)
    lit(hl, tails, band_d, band_c, shade(band_d, 0.75), 8 * S)
    lit(hl, band, band_c, band_l, shade(band_d, 0.85), 10 * S, edge="#FFC2B8")
    lit(hl, knot, band_c, band_l, band_d, 7 * S)

    hl = hl.rotate(-8, resample=Image.BICUBIC, center=ix(112, 150))
    head_m = erode(hl.getchannel("A"), ow)

    # ---- Bomb, fist and spark.
    sx, sy = 227, 150                          # spark, kept inside the round mask
    glow = soft(ell(sx, sy, 72, 72), 26 * S)   # where the spark's warm light reaches

    def spark_rim(img, m, alpha, color=PAL["spark"]):
        rim = minus(m, soft(shift(m, -7 * S, 4 * S), 4 * S))
        paint(img, inter(rim, glow), color, alpha)

    bx, by = -10, 24                          # the bomb and the hand, in close under the cheek
    cx, cy, r = 192 + bx, 208 + by, 53
    body = ell(cx, cy, r, r)
    cap = poly(*((x + bx, y + by) for x, y in ((206, 152), (228, 162), (220, 178), (198, 168))))
    fuse = stroke([(218 + bx, 158 + by), (sx + 4, sy + 16), (sx - 2, sy + 4)], 7)
    # The hand cups the bomb from behind and below: the bomb hides the palm,
    # only the thumb and fingertips wrap over its edge onto the front.
    hk, hx, hy = 0.86, 192, 262                # the hand, shrunk toward the bottom of the bomb so it reads as a detail

    def at(*pts, turn=0.0):
        """Hand points: shrunk, then turned by `turn` degrees about the first point, so no two fingers match."""
        pts = [(hx + (x - hx) * hk, hy + (y - hy) * hk) for x, y in pts]
        a = math.radians(turn)
        x0, y0 = pts[0]
        return [(x0 + (x - x0) * math.cos(a) - (y - y0) * math.sin(a) + bx,
                 y0 + (x - x0) * math.sin(a) + (y - y0) * math.cos(a) + by) for x, y in pts]

    def digit(pts, w0, w1):
        """A finger along a smooth curve (base, bend, tip) that narrows from w0 at the base to w1 at the tip.

        Fingers start part way up the curve: same tips, shorter at the bottom."""
        m, d = mask(size)
        (x0, y0), (x1, y1), (x2, y2) = pts
        t0 = FINGER_CUT
        for j in range(61):
            t = t0 + (1 - t0) * j / 60
            x, y = ix((1 - t) ** 2 * x0 + 2 * t * (1 - t) * x1 + t * t * x2,
                      (1 - t) ** 2 * y0 + 2 * t * (1 - t) * y1 + t * t * y2)
            h = (w0 + (w1 - w0) * t) * hk * S / 2
            d.ellipse((x - h, y - h, x + h, y + h), fill=255)
        return m

    palm = ell(166 + bx + (166 - hx) * (hk - 1), 266 + by + (266 - hy) * (hk - 1), 32 * hk, 22 * hk)   # behind the bomb
    arm = mask(size)[0] if logo else union(stroke(at((106, 352), (156, 270)), 36 * hk), palm)   # the logo shows only the fingers
    fingers = [digit(at((208, 280), (213, 263), (206, 247), turn=3), 15, 12),       # front to back: each a bit
               digit(at((186, 284), (190, 266), (184, 250), turn=-1), 16, 13),      # shorter, tilted its own way
               digit(at((164, 280), (167, 266), (161, 254), turn=-4), 14, 11)]
    thumb = digit(at((132, 258), (137, 238), (152, 225), turn=2), 16, 12)
    skin_h, line_h = shade(skin, 0.95), shade(line, 0.9)   # the hand sits in the bomb's shadow: darker than the face

    lift = union(union(hl.getchannel("A"), body), arm)
    if logo:
        paint(fg, shift(dilate(lift, ow), 0, 7 * S), PAL["ink"], 120)           # same drop shadow as the letters
    else:
        paint(fg, soft(shift(lift, 6 * S, 8 * S), 10 * S), "#0B1E5A", 130)   # lifts it off the background
    fg.alpha_composite(hl)
    spark_rim(fg, head_m, 150, SPARK_GLOW_ON_MONKEY)
    grip = union(union(body, thumb), union(union(*fingers[:2]), fingers[2]))
    paint(fg, inter(soft(shift(grip, -12 * S, 6 * S), 10 * S), head_m), ink, 100)  # shadow on the face

    paint(fg, dilate(union(union(body, cap), union(fuse, arm)), ow), ink)
    lit(fg, arm, fur, fur_l, fur_d, 12 * S)
    paint(fg, fuse, PAL["fuse"])
    lit(fg, cap, PAL["bomb_light"], shade(PAL["bomb_light"], 1.3), PAL["bomb"], 4 * S)
    lit(fg, body, PAL["bomb"], shade(PAL["bomb_light"], 1.1), "#121019", 20 * S)
    spark_rim(fg, body, 240)
    if logo:   # no blue sky behind the logo: a soft neutral rim keeps the bomb round
        soft_light(fg, body, shade(PAL["bomb_light"], 1.5), 6 * S, -7 * S, 3 * S, 150)
    else:
        for color, dx, dy, blur, alpha in ICON_BOMB_RIMS:
            soft_light(fg, body, color, dx * S, dy * S, blur * S, alpha)
    paint(fg, soft(ell(cx - 18, cy - 21, 24, 17), 5 * S), shade(PAL["bomb_light"], 1.6), 230)
    paint(fg, soft(ell(cx - 21, cy - 26, 13, 8), S), PAL["white"], 255)
    for part in fingers + [thumb]:                 # each finger outlined, the top one drawn last
        paint(fg, soft(shift(part, 2 * S, 4 * S), 3 * S), "#000000", 90)
    for part in reversed(fingers):
        paint(fg, dilate(part, thin), line_h)
        lit(fg, part, skin_h, skin, shade(skin_d, 0.85), 6 * S, alpha_l=150, alpha_d=235)
    paint(fg, dilate(thumb, thin), line_h)
    lit(fg, thumb, skin_h, skin, shade(skin_d, 0.85), 6 * S, alpha_l=170, alpha_d=235)
    paint(fg, inter(soft(shift(body, 0, -10 * S), 8 * S), union(union(thumb, fingers[0]), union(fingers[1], fingers[2]))), "#2A1A14", 90)  # bomb's shadow on the tips

    # The halo: bright around the spark, darker where it falls on the shaded monkey and bomb.
    halo, solid = soft(ell(sx, sy, 36, 36), 10 * S), union(lift, grip)
    paint(fg, minus(halo, solid), PAL["spark"], 120)
    paint(fg, inter(halo, solid), SPARK_GLOW_ON_MONKEY, 120)
    spark = icon_canvas()
    px, py = ix(sx, sy)
    draw_spark(spark.size[0], px, py, 36 * S, spark)
    fg.alpha_composite(spark)
    paint(fg, soft(ell(sx, sy, 10, 10), 3 * S), PAL["white"])                   # white-hot core


DEV_LETTER_GAP = 7   # space between the D, E and V of the dev icon label, in icon pixels


def draw_dev_label(img):
    """Orange "DEV" pill for the debug build icon, kept inside the round launcher safe zone."""
    box = ix(52, 170, 204, 228)   # larger, and moved up to stay inside the round launcher safe zone
    pill, pd = mask(img.size)
    pd.rounded_rectangle(box, radius=29 * S, fill=255)
    paint(img, dilate(pill, 4 * S), PAL["ink"])
    paint(img, pill, PAL["spark_out"])
    font = ImageFont.truetype(str(LOGO_FONT), 50 * S)
    gap = DEV_LETTER_GAP * S
    boxes = [font.getbbox(c) for c in "DEV"]   # each letter drawn alone, so the font cannot squeeze them together
    width = sum(b[2] - b[0] for b in boxes) + gap * (len(boxes) - 1)
    top, bottom = min(b[1] for b in boxes), max(b[3] for b in boxes)
    x = (box[0] + box[2] - width) // 2
    y = (box[1] + box[3] - (bottom - top)) // 2 - top
    tm = Image.new("L", img.size, 0)
    td = ImageDraw.Draw(tm)
    for c, b in zip("DEV", boxes):
        td.text((x - b[0], y), c, font=font, fill=255)
        x += b[2] - b[0] + gap
    paint(img, tm, PAL["white"])


def draw_icon_layers(dev=False):
    """Background and foreground at full bleed (hi-res)."""
    art = icon_canvas()
    draw_icon_monkey(art)
    k, dx, dy = ICON_ZOOM
    cx, cy = ix(ICON / 2, ICON / 2)
    fg = art.transform(art.size, Image.AFFINE, (1 / k, 0, cx - (cx + dx * S) / k, 0, 1 / k, cy - (cy + dy * S) / k),
                       Image.BICUBIC)
    if dev:
        draw_dev_label(fg)
    return icon_background(), fg


def draw_app_icon(bg, fg):
    """256 px icon for desktop: the centre of the layers in a rounded square, no frame."""
    img = bg.copy()
    img.alpha_composite(fg)
    box = ix(0, 0, ICON, ICON)
    img = img.crop(box)
    m, md = mask(img.size)
    md.rounded_rectangle((0, 0, img.size[0] - 1, img.size[1] - 1), radius=56 * S, fill=255)
    img.putalpha(m)
    return down(img, (ICON, ICON))


def save_adaptive_icons(bg, fg, suffix=""):
    """Android adaptive icon layers (432x432). The launcher shows the centre 2/3 through its own mask.

    Variants (suffix) only write the foreground: the background is shared."""
    size = 432
    down(fg, (size, size)).save(ROOT / "game" / f"icon{suffix}_adaptive_fg.png", optimize=True)
    if not suffix:
        down(bg, (size, size)).save(ROOT / "game" / "icon_adaptive_bg.png", optimize=True)


PIRATE = {
    "deck": "#C99A62",
    "deck_alt": "#BC8C55",
    "deck_light": "#E2B67F",
    "deck_seam": "#7A5232",
    "deck_grain": "#A97B48",
    "sea": "#2F86C9",
    "sea_deep": "#1D5E9C",
    "sea_light": "#7CCBF2",
    "foam": "#F2FBFF",
    "iron": "#3B3F4A",
    "iron_light": "#6E7586",
    "iron_dark": "#24262E",
    "rope": "#D9B676",
    "rope_dark": "#A9844A",
}
EDGE_THEMES["wood"] = {"cap": rgba(PAL["wood_light"]), "face": rgba(PAL["wood_dark"]),
                       "seam": rgba(PAL["wood_deep"]), "shine": rgba(PAL["wood"]),
                       "lip": rgba(PAL["wood"]), "cap_seam": rgba(PAL["wood"])}


def draw_deck_floor(base, seed):
    """Ship deck: four planks per cell, seams line up across cells."""
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    d = ImageDraw.Draw(img)
    for row in range(4):
        y0 = row * 32
        d.line((0, y0 + 2, HI, y0 + 2), fill=rgba(PIRATE["deck_light"], 120), width=2)
        for _ in range(3):
            x, y = rnd.randint(0, HI), y0 + rnd.randint(9, 24)
            d.line((x, y, x + rnd.randint(14, 30), y), fill=rgba(PIRATE["deck_grain"]), width=2)
        joint = (row * 47 + seed * 29) % HI
        d.line((joint, y0, joint, y0 + 32), fill=rgba(PIRATE["deck_seam"]), width=3)
        for x in (joint - 7, joint + 7):
            d.ellipse((x - 2, y0 + 8, x + 2, y0 + 12), fill=rgba(PAL["nail"]))
            d.ellipse((x - 2, y0 + 21, x + 2, y0 + 25), fill=rgba(PAL["nail"]))
        d.line((0, y0, HI, y0), fill=rgba(PIRATE["deck_seam"]), width=3)
    return down(img)


def draw_sea():
    """Four looping frames of the sea between the ships: deck shadow on top, foam at the hull below."""
    sheet = Image.new("RGBA", (CELL * 4, CELL), (0, 0, 0, 0))
    for f in range(4):
        img = Image.new("RGBA", (HI, HI), rgba(PIRATE["sea"]))
        d = ImageDraw.Draw(img)
        shift = f * 32
        for (y, off, col) in ((34, 0, PIRATE["sea_deep"]), (62, 40, PIRATE["sea_light"]),
                              (88, 16, PIRATE["sea_deep"]), (108, 56, PIRATE["sea_light"])):
            for k in range(-2, 4):
                x = off + k * 64 + shift
                d.arc((x, y - 8, x + 40, y + 8), 200, 340, fill=rgba(col), width=4)
        shadow, sd = mask((HI, HI))
        sd.rectangle((0, 0, HI, 14), fill=255)
        paint(img, soft(shadow, 5), PIRATE["sea_deep"], 220)
        foam, fd = mask((HI, HI))
        for k in range(-2, 6):
            x = k * 32 + (shift // 2)
            fd.ellipse((x - 14, HI - 12 - (k % 2) * 3, x + 14, HI + 8), fill=255)
        paint(img, foam, PIRATE["foam"], 230)
        sheet.alpha_composite(down(img), (f * CELL, 0))
    return sheet


def draw_bridge():
    """Gangplank across the sea: planks across the walk, rope rails on both sides. Sea shows around it."""
    img = new()
    walk, wd = mask((HI, HI))
    wd.rectangle((28, 0, 100, HI), fill=255)
    paint(img, soft(shift(walk, 0, 6), 3), "#000000", 90)
    paint(img, walk, PIRATE["deck"])
    d = ImageDraw.Draw(img)
    for y in range(0, HI, 18):
        d.line((28, y, 100, y), fill=rgba(PIRATE["deck_seam"]), width=3)
        d.line((30, y + 4, 98, y + 4), fill=rgba(PIRATE["deck_light"], 140), width=2)
    for x in (28, 100):
        d.line((x, 0, x, HI), fill=rgba(PAL["ink"]), width=4)
    for x in (20, 108):
        d.line((x, 0, x, HI), fill=rgba(PIRATE["rope_dark"]), width=6)
        d.line((x, 0, x, HI), fill=rgba(PIRATE["rope"]), width=3)
        for y in (20, 84):
            d.rounded_rectangle((x - 6, y, x + 6, y + 22), radius=3, fill=rgba(PAL["wood_deep"]),
                                outline=rgba(PAL["ink"]), width=3)
    return down(img)


def draw_barrel():
    """Breakable barrel: wooden staves, two iron hoops, round lid on top."""
    img = new()
    body, bd = mask((HI, HI))
    bd.rounded_rectangle((20, 28, 108, 122), radius=26, fill=255)
    lid, ld = mask((HI, HI))
    ld.ellipse((22, 12, 106, 50), fill=255)
    paint(img, dilate(union(body, lid), OUTLINE), PAL["ink"])
    paint(img, body, PAL["wood"])
    d = ImageDraw.Draw(img)
    for x in (40, 58, 76, 94):
        d.line((x, 34, x - (x - 64) // 8, 118), fill=rgba(PAL["wood_dark"]), width=3)
    left, lm = mask((HI, HI))
    lm.rectangle((0, 0, 44, HI), fill=255)
    paint(img, inter(body, left), PAL["wood_dark"], 110)
    for y in (58, 100):
        hoop, hd = mask((HI, HI))
        hd.rectangle((0, y, HI, y + 9), fill=255)
        hoop = inter(hoop, body)
        paint(img, hoop, PIRATE["iron"])
        top_highlight(img, hoop, PIRATE["iron_light"], 3, alpha=200, blur=1)
    paint(img, dilate(lid, 3), PAL["wood_deep"])
    paint(img, lid, PAL["wood_light"])
    d.ellipse((40, 22, 88, 40), outline=rgba(PAL["wood_dark"]), width=3)
    d.ellipse((60, 28, 68, 34), fill=rgba(PAL["nail"]))
    bottom_shade(img, body, PAL["wood_deep"], 12, alpha=150)
    return down(img)


def draw_mast():
    """Mast foot: a thick round post wrapped in iron bands, a rope coil around its base."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((12, 100, 116, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 70)
    coil, cd = mask((HI, HI))
    cd.ellipse((14, 78, 114, 122), fill=255)
    paint(img, dilate(coil, OUTLINE), PAL["ink"])
    paint(img, coil, PIRATE["rope"])
    d = ImageDraw.Draw(img)
    for k in range(4):
        d.ellipse((22 + k * 8, 82 + k * 5, 106 - k * 8, 118 - k * 5), outline=rgba(PIRATE["rope_dark"]), width=3)
    pole, pd = mask((HI, HI))
    pd.rounded_rectangle((44, 0, 84, 104), radius=10, fill=255)
    pd.ellipse((44, 90, 84, 112), fill=255)
    paint(img, dilate(pole, OUTLINE), PAL["ink"])
    paint(img, pole, PAL["trunk"])
    left, lm = mask((HI, HI))
    lm.rectangle((0, 0, 58, HI), fill=255)
    paint(img, inter(pole, left), PAL["trunk_dark"], 140)
    for y in (18, 62):
        band, bm = mask((HI, HI))
        bm.rectangle((0, y, HI, y + 10), fill=255)
        band = inter(band, pole)
        paint(img, band, PIRATE["iron"])
        top_highlight(img, band, PIRATE["iron_light"], 3, alpha=200, blur=1)
    return down(img)


def draw_anchor():
    """Iron anchor resting upright: ring, stock, shaft and two curved arms."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((14, 102, 114, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    m, d = mask((HI, HI))
    d.ellipse((50, 6, 78, 32), outline=255, width=8)
    d.rounded_rectangle((26, 30, 102, 42), radius=5, fill=255)
    d.rectangle((58, 30, 70, 110), fill=255)
    d.arc((22, 54, 106, 116), 20, 160, fill=255, width=11)
    for (x, flip) in ((26, -1), (102, 1)):
        d.polygon([(x - 2 * flip, 84), (x + 12 * flip, 70), (x + 10 * flip, 90)], fill=255)
    paint(img, dilate(m, OUTLINE), PAL["ink"])
    paint(img, m, PIRATE["iron"])
    top_highlight(img, m, PIRATE["iron_light"], 5, alpha=220, blur=1)
    bottom_shade(img, m, PIRATE["iron_dark"], 6, alpha=200, blur=1)
    return down(img)


def draw_chest_base():
    """Open treasure chest (the Pirate banana tree): the gold heap is the fruit overlay."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((10, 104, 118, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    lid, ld = mask((HI, HI))
    ld.rounded_rectangle((18, 18, 110, 56), radius=14, fill=255)
    paint(img, dilate(lid, OUTLINE), PAL["ink"])
    paint(img, lid, PAL["wood_dark"])
    inside, idm = mask((HI, HI))
    idm.rectangle((26, 40, 102, 62), fill=255)
    paint(img, inside, PAL["wood_deep"])
    box, bd = mask((HI, HI))
    bd.rounded_rectangle((14, 58, 114, 120), radius=8, fill=255)
    paint(img, dilate(box, OUTLINE), PAL["ink"])
    paint(img, box, PAL["wood"])
    d = ImageDraw.Draw(img)
    for y in (78, 98):
        d.line((18, y, 110, y), fill=rgba(PAL["wood_dark"]), width=3)
    for x in (26, 102):
        band, bm = mask((HI, HI))
        bm.rectangle((x - 7, 0, x + 7, HI), fill=255)
        paint(img, inter(band, union(box, lid)), XMAS["gold"])
        bottom_shade(img, inter(band, box), XMAS["gold_dark"], 6, alpha=220, blur=1)
    d.rounded_rectangle((54, 62, 74, 86), radius=4, fill=rgba(XMAS["gold"]), outline=rgba(PAL["ink"]), width=3)
    d.ellipse((61, 70, 67, 76), fill=rgba(PAL["ink"]))
    top_highlight(img, box, "#FFFFFF", 5, alpha=80)
    return down(img)


def draw_chest_fruit():
    """Overlay frames (64 px each): 0 one coin, 1-3 the heap grows, 4 full, 5 full with shine."""
    sheet = Image.new("RGBA", (CELL * 6, CELL), (0, 0, 0, 0))
    coins = [(64, 56), (50, 58), (78, 58), (40, 60), (88, 60), (58, 48), (72, 48), (64, 40), (48, 50), (80, 50)]
    for i, count in enumerate((1, 3, 5, 7, 10, 10)):
        img = new()
        for (x, y) in coins[:count]:
            d = ImageDraw.Draw(img)
            d.ellipse((x - 12, y - 7, x + 12, y + 7), fill=rgba(PAL["ink"]))
            d.ellipse((x - 9, y - 5, x + 9, y + 4), fill=rgba(XMAS["gold"]))
            d.ellipse((x - 5, y - 3, x + 5, y + 1), fill=rgba(XMAS["gold_dark"]))
        if count >= 7:
            d = ImageDraw.Draw(img)
            for (x, y, col) in ((54, 44, XMAS["red"]), (76, 42, XMAS["green"])):
                d.polygon([(x, y - 7), (x + 6, y), (x, y + 7), (x - 6, y)], fill=rgba(col), outline=rgba(PAL["ink"]))
        if i == 5:
            d = ImageDraw.Draw(img)
            for (x, y, r) in ((40, 40, 9), (92, 38, 7), (66, 26, 8)):
                d.polygon([(x, y - r), (x + r * 0.3, y - r * 0.3), (x + r, y), (x + r * 0.3, y + r * 0.3),
                           (x, y + r), (x - r * 0.3, y + r * 0.3), (x - r, y), (x - r * 0.3, y - r * 0.3)],
                          fill=rgba("#FFFFFF"))
        sheet.paste(down(img), (i * CELL, 0))
    return sheet


def draw_cannon():
    """Side-wall cannon, muzzle to the right (the game flips it for the right wall)."""
    img = new()
    carriage, cd = mask((HI, HI))
    cd.rounded_rectangle((8, 66, 82, 98), radius=6, fill=255)
    paint(img, dilate(carriage, OUTLINE), PAL["ink"])
    paint(img, carriage, PAL["wood_dark"])
    top_highlight(img, carriage, PAL["wood"], 5, alpha=220, blur=1)
    barrel, bd = mask((HI, HI))
    bd.rounded_rectangle((10, 44, 112, 76), radius=16, fill=255)
    bd.rounded_rectangle((98, 38, 124, 82), radius=8, fill=255)
    bd.ellipse((0, 46, 22, 74), fill=255)
    paint(img, dilate(barrel, OUTLINE), PAL["ink"])
    paint(img, barrel, PIRATE["iron"])
    top_highlight(img, barrel, PIRATE["iron_light"], 9, alpha=220, blur=2)
    bottom_shade(img, barrel, PIRATE["iron_dark"], 8, alpha=220, blur=2)
    d = ImageDraw.Draw(img)
    d.line((62, 44, 62, 76), fill=rgba(PIRATE["iron_dark"]), width=4)
    d.ellipse((114, 52, 126, 68), fill=rgba(PIRATE["iron_dark"]))
    for x in (26, 64):
        d.ellipse((x - 14, 86, x + 14, 114), fill=rgba(PAL["wood_deep"]), outline=rgba(PAL["ink"]), width=4)
        d.ellipse((x - 4, 96, x + 4, 104), fill=rgba(PIRATE["iron"]))
    return down(img)


def save_pirate():
    save(draw_deck_floor(PIRATE["deck"], 21), "pirate_floor.png")
    save(draw_deck_floor(PIRATE["deck_alt"], 22), "pirate_floor_alt.png")
    for side in EDGE_SIDES:
        save(draw_edge(side, "wood"), f"pirate_border_{side}.png")
    save(draw_post("wood"), "pirate_border_post.png")
    save(draw_barrel(), "pirate_brick_0.png")
    save(draw_brick(), "pirate_brick_1.png")
    save(draw_mast(), "pirate_rock_0.png")
    save(draw_anchor(), "pirate_rock_1.png")
    save(draw_chest_base(), "pirate_chest_base.png")
    save(draw_chest_fruit(), "pirate_chest_fruit.png")
    save(draw_sea(), "pirate_sea.png")
    save(draw_bridge(), "pirate_bridge.png")
    save(draw_cannon(), "pirate_cannon.png")


def build_pirate_preview():
    """A Pirate arena as the game lays it out, for checking the tiles together."""
    cols, rows = 13, 11
    img = Image.new("RGBA", (cols * CELL, rows * CELL))
    t = {n: Image.open(OUT / f"{n}.png").convert("RGBA") for n in (
        "pirate_floor", "pirate_floor_alt", "pirate_brick_0", "pirate_brick_1", "pirate_rock_0", "pirate_rock_1",
        "pirate_chest_base", "pirate_bridge", "pirate_cannon", *(f"pirate_border_{s}" for s in EDGE_SIDES))}
    sea = Image.open(OUT / "pirate_sea.png").convert("RGBA").crop((0, 0, CELL, CELL))
    fruit = Image.open(OUT / "pirate_chest_fruit.png").convert("RGBA").crop((4 * CELL, 0, 5 * CELL, CELL))
    layout = ["#############",
              "#..BCB.R.CB.#",
              "#.CB.A.BB.C.#",
              "#BB.CB.BC.B.#",
              "#.R.B.CT.B..#",
              "#~~=~~=~~=~~#",
              "#..B.C.A.B.R#",
              "#.CB.BB.C.B.#",
              "#.B.R.CB.BC.#",
              "#..CB.B.T...#",
              "#############"]
    tiles = {"B": "pirate_brick_0", "C": "pirate_brick_1", "R": "pirate_rock_0", "A": "pirate_rock_1",
             "T": "pirate_chest_base"}
    for y, line in enumerate(layout):
        for x, ch in enumerate(line):
            at = (x * CELL, y * CELL)
            img.alpha_composite(t["pirate_floor"] if (x + y) % 2 == 0 else t["pirate_floor_alt"], at)
            if ch == "#":
                img.alpha_composite(t[f"pirate_border_{edge_side(x, y, cols, rows)}"], at)
            elif ch in "~=":
                img.alpha_composite(sea, at)
                if ch == "=":
                    img.alpha_composite(t["pirate_bridge"], at)
            elif ch in tiles:
                img.alpha_composite(t[tiles[ch]], at)
                if ch == "T":
                    img.alpha_composite(fruit, at)
    img.alpha_composite(t["pirate_cannon"], (0, 3 * CELL))
    img.alpha_composite(t["pirate_cannon"].transpose(Image.FLIP_LEFT_RIGHT), ((cols - 1) * CELL, 7 * CELL))
    shown = img.crop((0, CELL // 2, cols * CELL, rows * CELL - CELL // 2))
    return frame_arena(shown, Image.open(OUT / "pirate_border_post.png").convert("RGBA")).convert("RGB")


ZOO = {
    "sand": "#E9C98A",
    "sand_alt": "#E0BE7C",
    "sand_dark": "#C79E5E",
    "sand_light": "#F5DDA8",
    "straw": "#F2CF5B",
    "straw_dark": "#C99A2E",
    "path": "#D8D2C4",
    "path_dark": "#B3AB99",
    "path_light": "#EEEAE0",
    "bar": "#3F6E5A",
    "bar_light": "#7FB39A",
    "bar_dark": "#24453A",
    "tire": "#3A3A44",
    "tire_light": "#686878",
    "khaki": "#C9B27A",
    "khaki_light": "#E3D2A2",
    "khaki_dark": "#94804F",
    "hat": "#B8964F",
    "hat_dark": "#7E6430",
    "skin": "#F2C49B",
    "skin_dark": "#C98F68",
    "angry": "#F07A6A",
}
EDGE_THEMES["zoo"] = {"cap": rgba(ZOO["path"]), "face": rgba(ZOO["path_dark"]),
                      "seam": rgba(ZOO["bar_dark"]), "shine": rgba(ZOO["path_light"]),
                      "lip": rgba(ZOO["bar"]), "cap_seam": rgba(ZOO["path_dark"])}
ZOO_BAR_STEP = 16


def draw_zoo_floor(base, seed):
    """Enclosure floor: packed sand with a few straw bits and pebbles."""
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    blot, bd = mask((HI, HI))
    for _ in range(6):
        x, y, r = rnd.randint(10, 118), rnd.randint(10, 118), rnd.randint(10, 18)
        bd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
    paint(img, soft(blot, 7), ZOO["sand_light"], 60)
    d = ImageDraw.Draw(img)
    for _ in range(6):
        x, y = rnd.randint(12, 110), rnd.randint(12, 114)
        a = rnd.uniform(0, math.pi)
        length = rnd.randint(10, 18)
        d.line((x, y, x + length * math.cos(a), y + length * math.sin(a)), fill=rgba(ZOO["straw_dark"]), width=3)
        d.line((x + 2, y, x + 2 + length * math.cos(a), y + length * math.sin(a)), fill=rgba(ZOO["straw"]), width=2)
    for _ in range(5):
        x, y = rnd.randint(10, 118), rnd.randint(10, 118)
        d.ellipse((x - 3, y - 2, x + 3, y + 2), fill=rgba(ZOO["sand_dark"]))
    return down(img)


def zoo_bars_from_above(img, x):
    """Cage bar tops seen from above, along a column at x (hi-res)."""
    d = ImageDraw.Draw(img)
    d.rectangle((x - 5, 0, x + 5, HI), fill=rgba(ZOO["bar_dark"]))
    d.rectangle((x - 3, 0, x + 1, HI), fill=rgba(ZOO["bar"]))
    for y in range(ZOO_BAR_STEP // 2, HI, ZOO_BAR_STEP):
        d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=rgba(PAL["ink"]))
        d.ellipse((x - 5, y - 5, x + 5, y + 5), fill=rgba(ZOO["bar"]))
        d.ellipse((x - 3, y - 4, x + 1, y), fill=rgba(ZOO["bar_light"]))


def zoo_bars_front(img, y0, y1):
    """Upright cage bars seen from the front between y0 and y1, a rail on top."""
    d = ImageDraw.Draw(img)
    for x in range(ZOO_BAR_STEP // 2, HI, ZOO_BAR_STEP):
        d.rectangle((x - 5, y0, x + 5, y1), fill=rgba(PAL["ink"]))
        d.rectangle((x - 3, y0, x + 3, y1), fill=rgba(ZOO["bar"]))
        d.line((x - 1, y0 + 2, x - 1, y1 - 2), fill=rgba(ZOO["bar_light"]), width=2)
    d.rectangle((0, y0 - 2, HI, y0 + 8), fill=rgba(PAL["ink"]))
    d.rectangle((0, y0, HI, y0 + 6), fill=rgba(ZOO["bar"]))
    d.line((0, y0 + 1, HI, y0 + 1), fill=rgba(ZOO["bar_light"]), width=2)


def zoo_paving(img, x0, y0, x1, y1):
    """Visitor path: square paving slabs."""
    d = ImageDraw.Draw(img)
    d.rectangle((x0, y0, x1, y1), fill=rgba(ZOO["path"]))
    for x in range(x0, x1 + 1, 32):
        d.line((x, y0, x, y1), fill=rgba(ZOO["path_dark"]), width=3)
    for y in range(y0, y1 + 1, 32):
        d.line((x0, y, x1, y), fill=rgba(ZOO["path_dark"]), width=3)
    for x in range(x0, x1, 32):
        for y in range(y0, y1, 32):
            d.line((x + 4, y + 4, x + 14, y + 4), fill=rgba(ZOO["path_light"]), width=2)


def draw_zoo_edge(side):
    """The cage around the arena. Sides: the visitors' path seen from above, bar tops on the arena
    side. Top row: bars seen from the front over a low curb. Bottom row: the curb's top and bar tops."""
    if side.endswith("right"):
        return draw_zoo_edge(side.replace("right", "left")).transpose(Image.FLIP_LEFT_RIGHT)
    img = Image.new("RGBA", (HI, HI), rgba(ZOO["path"]))
    d = ImageDraw.Draw(img)
    bar_x = EDGE_INNER - 12
    if side == "top":
        zoo_paving(img, 0, 0, HI, HI)
        d.rectangle((0, HI - 30, HI, HI), fill=rgba(ZOO["path_dark"]))
        d.line((0, HI - 30, HI, HI - 30), fill=rgba(ZOO["path_light"]), width=3)
        zoo_bars_front(img, HI // 2 + 4, HI - 30)
        d.rectangle((0, HI - OUTLINE, HI, HI), fill=rgba(PAL["ink"]))
    elif side in ("bottom", "bottom_left"):
        zoo_paving(img, 0, 0, HI, HI)
        d.rectangle((0, 0, HI, 30), fill=rgba(ZOO["path_dark"]))
        d.line((0, 30, HI, 30), fill=rgba(ZOO["bar_dark"]), width=3)
        for x in range(ZOO_BAR_STEP // 2, HI, ZOO_BAR_STEP):
            if side == "bottom_left" and x > bar_x:
                continue
            d.ellipse((x - 7, 8, x + 7, 22), fill=rgba(PAL["ink"]))
            d.ellipse((x - 5, 10, x + 5, 20), fill=rgba(ZOO["bar"]))
        if side == "bottom":
            d.rectangle((0, 0, HI, OUTLINE), fill=rgba(PAL["ink"]))
        else:
            d.rectangle((EDGE_INNER, 0, HI, OUTLINE), fill=rgba(PAL["ink"]))
    else:  # "left" and "top_left": the path from above, the bars on its arena side
        zoo_paving(img, 0, 0, HI, HI)
        d.rectangle((bar_x - 12, 0, EDGE_INNER, HI), fill=rgba(ZOO["path_dark"]))
        zoo_bars_from_above(img, bar_x)
        d.rectangle((EDGE_INNER, 0, HI, HI), fill=rgba(PAL["ink"]))
    return down(img)


def draw_banana_crate():
    """Breakable food crate with a banana stamped on its front."""
    img = Image.open(OUT / "brick.png").convert("RGBA").resize((HI, HI), Image.LANCZOS)
    label, ld = mask((HI, HI))
    ld.rounded_rectangle((36, 62, 92, 102), radius=8, fill=255)
    paint(img, dilate(label, 3), PAL["wood_deep"])
    paint(img, label, PAL["cream"])
    banana = fit(banana_layer(ow=6), 40)
    paste_center(img, banana.rotate(-20, expand=True, resample=Image.BICUBIC), 64, 82)
    return down(img)


def draw_hay_bale():
    """Breakable hay bale tied with two strings."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, ZOO["straw"])
    paint(img, top, shade(ZOO["straw"], 1.25))
    rnd = random.Random(31)
    d = ImageDraw.Draw(img)
    for _ in range(40):
        x, y = rnd.randint(14, 112), rnd.randint(14, 116)
        d.line((x, y, x + rnd.randint(-10, 10), y + rnd.randint(4, 10)), fill=rgba(ZOO["straw_dark"]), width=2)
    for x in (40, 88):
        string, sd = mask((HI, HI))
        sd.rectangle((x - 4, 0, x + 4, HI), fill=255)
        string = inter(string, body)
        paint(img, string, PAL["wood_deep"])
        paint(img, shift(string, -2, 0), PAL["wood_dark"], 180)
    bottom_shade(img, body, ZOO["straw_dark"], 12, alpha=180)
    top_highlight(img, top, "#FFFFFF", 6, alpha=100)
    return down(img)


def draw_tire_stack():
    """Indestructible stack of three old tyres, the monkeys' toy."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((10, 100, 118, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    for y in (84, 58, 32):
        tire, td = mask((HI, HI))
        td.rounded_rectangle((14, y, 114, y + 38), radius=18, fill=255)
        paint(img, dilate(tire, OUTLINE), PAL["ink"])
        paint(img, tire, ZOO["tire"])
        top_highlight(img, tire, ZOO["tire_light"], 8, alpha=220, blur=2)
        d = ImageDraw.Draw(img)
        for x in range(24, 108, 12):
            d.line((x, y + 14, x + 6, y + 26), fill=rgba(ZOO["tire_light"]), width=3)
    hole, hd = mask((HI, HI))
    hd.ellipse((38, 26, 90, 44), fill=255)
    paint(img, dilate(hole, 3), PAL["ink"])
    paint(img, hole, ZOO["tire"])
    paint(img, shift(hole, 0, 4), "#1E1E24")
    return down(img)


ZOO_KEEPER_FRAMES = 4  # happy, throwing, angry, blowing


def draw_keeper_frame(frame):
    """Zookeeper in the side wall, facing right (the game mirrors him for the right wall).
    0: happy with a banana bucket, 1: throwing, 2: angry, 3: blowing his blowgun."""
    img = new()
    angry = frame >= 2
    shadow, sh = mask((HI, HI))
    sh.ellipse((24, 104, 104, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 70)
    body, bd = mask((HI, HI))
    bd.rounded_rectangle((32, 70, 96, 124), radius=20, fill=255)
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, ZOO["khaki"])
    top_highlight(img, body, ZOO["khaki_light"], 8, alpha=200)
    d = ImageDraw.Draw(img)
    d.line((64, 76, 64, 122), fill=rgba(ZOO["khaki_dark"]), width=3)
    for y in (88, 104):
        d.ellipse((60, y - 3, 66, y + 3), fill=rgba(PAL["ink"]))
    d.rounded_rectangle((40, 84, 56, 96), radius=3, outline=rgba(ZOO["khaki_dark"]), width=3)
    head, hd = mask((HI, HI))
    hd.ellipse((36, 28, 92, 82), fill=255)
    paint(img, dilate(head, OUTLINE), PAL["ink"])
    paint(img, head, ZOO["angry"] if angry else ZOO["skin"])
    bottom_shade(img, head, ZOO["skin_dark"], 8, alpha=180)
    eye_y = 56
    for x in (56, 76):
        d.ellipse((x - 4, eye_y - 5, x + 4, eye_y + 5), fill=rgba(PAL["ink"]))
        d.ellipse((x - 2, eye_y - 4, x + 1, eye_y - 1), fill=rgba("#FFFFFF"))
    if angry:
        d.line((48, 44, 61, 50), fill=rgba(PAL["ink"]), width=5)
        d.line((84, 44, 71, 50), fill=rgba(PAL["ink"]), width=5)
    else:
        d.arc((48, 42, 62, 52), 200, 340, fill=rgba(PAL["ink"]), width=4)
        d.arc((70, 42, 84, 52), 200, 340, fill=rgba(PAL["ink"]), width=4)
    d.ellipse((68, 58, 80, 68), fill=rgba(ZOO["skin_dark"]))
    if frame == 3:
        d.ellipse((76, 64, 92, 78), fill=rgba(ZOO["angry"]), outline=rgba(PAL["ink"]), width=3)
    elif angry:
        d.line((58, 74, 76, 72), fill=rgba(PAL["ink"]), width=4)
    else:
        d.arc((54, 62, 80, 78), 20, 160, fill=rgba(PAL["ink"]), width=4)
    d.line((40, 72, 88, 72), fill=rgba(ZOO["hat_dark"]), width=0)
    hat, hm = mask((HI, HI))
    hm.ellipse((22, 30, 106, 48), fill=255)
    hm.rounded_rectangle((40, 8, 88, 40), radius=16, fill=255)
    paint(img, dilate(hat, OUTLINE), PAL["ink"])
    paint(img, hat, ZOO["hat"])
    band, bm = mask((HI, HI))
    bm.rectangle((40, 28, 88, 35), fill=255)
    paint(img, inter(band, hat), ZOO["hat_dark"])
    top_highlight(img, hat, ZOO["khaki_light"], 6, alpha=200)
    if frame == 0:
        bucket, um = mask((HI, HI))
        um.polygon([(78, 92), (118, 92), (112, 124), (84, 124)], fill=255)
        paint(img, dilate(bucket, OUTLINE), PAL["ink"])
        paint(img, bucket, "#5C9BD6")
        top_highlight(img, bucket, "#A8D0F2", 6, alpha=220)
        for k, rot in ((0, -30), (1, 10), (2, 40)):
            paste_center(img, fit(banana_layer(ow=6), 26).rotate(rot, expand=True, resample=Image.BICUBIC),
                         86 + k * 12, 86)
    elif frame == 1:
        arm, am = mask((HI, HI))
        am.line((88, 84, 108, 50), fill=255, width=14)
        paint(img, dilate(arm, OUTLINE), PAL["ink"])
        paint(img, arm, ZOO["khaki"])
        paste_center(img, fit(banana_layer(ow=6), 34).rotate(-40, expand=True, resample=Image.BICUBIC), 110, 40)
    elif frame == 2:
        for (x, y) in ((22, 26), (106, 22)):
            puff, pm = mask((HI, HI))
            pm.ellipse((x - 10, y - 8, x + 10, y + 8), fill=255)
            pm.ellipse((x - 4, y - 16, x + 12, y), fill=255)
            paint(img, dilate(puff, 3), PAL["ink"])
            paint(img, puff, PAL["smoke_light"])
    else:
        gun = fit(blowgun_layer(length=100, ow=6), 64)
        img.alpha_composite(gun, (82, 70 - gun.height // 2))
    return down(img)


def draw_keeper():
    sheet = Image.new("RGBA", (CELL * ZOO_KEEPER_FRAMES, CELL), (0, 0, 0, 0))
    for f in range(ZOO_KEEPER_FRAMES):
        sheet.alpha_composite(draw_keeper_frame(f), (f * CELL, 0))
    return sheet


ZOO_SIGN_SIZE = (212, 30)  # world pixels: drawn over the half bottom row the camera shows


def draw_zoo_sign():
    """Wooden sign on the cage: MONKEYS - DO NOT FEED."""
    w, h = ZOO_SIGN_SIZE[0] * S, ZOO_SIGN_SIZE[1] * S
    img = new(w, h)
    board, bd = mask((w, h))
    bd.rounded_rectangle((OUTLINE, OUTLINE, w - 1 - OUTLINE, h - 1 - OUTLINE), radius=10, fill=255)
    paint(img, dilate(board, OUTLINE), PAL["ink"])
    paint(img, board, PAL["wood_light"])
    bottom_shade(img, board, PAL["wood_dark"], 8, alpha=200)
    d = ImageDraw.Draw(img)
    for x in (16, w - 16):
        d.ellipse((x - 4, h // 2 - 4, x + 4, h // 2 + 4), fill=rgba(PAL["nail"]))
    font = ImageFont.truetype(str(LOGO_FONT), 32)
    text = "MONKEYS - DO NOT FEED"
    box = d.textbbox((0, 0), text, font=font)
    x = (w - (box[2] - box[0])) // 2 - box[0]
    y = (h - (box[3] - box[1])) // 2 - box[1] + 2
    d.text((x, y), text, font=font, fill=rgba(PAL["wood_deep"]))
    return down(img)


def draw_sleep_zzz():
    """Four frames of a sleepy Z z z rising and swaying, 48 px each."""
    sheet = Image.new("RGBA", (192, 48), (0, 0, 0, 0))
    font_sizes = (30, 24, 18)
    for f in range(4):
        img = new(96, 96)
        d = ImageDraw.Draw(img)
        for k, size in enumerate(font_sizes):
            font = ImageFont.truetype(str(LOGO_FONT), size)
            rise = (f * 6 + k * 24) % 72
            x = 22 + k * 20 + int(4 * math.sin((f + k) * math.pi / 2))
            y = 72 - rise
            d.text((x, y), "Z", font=font, fill=rgba(PAL["ink"]), stroke_width=4, stroke_fill=rgba(PAL["ink"]))
            d.text((x, y), "Z", font=font, fill=rgba("#B9D7FF"))
        sheet.alpha_composite(down(img), (f * 48, 0))
    return sheet


def draw_zoo_banana():
    """The keeper's thrown banana bunch, 40 px."""
    img = new()
    for rot, dx in ((-25, -14), (0, 0), (25, 14)):
        paste_center(img, fit(banana_layer(ow=6), 78).rotate(rot, expand=True, resample=Image.BICUBIC), 64 + dx, 64)
    return img.resize((40, 40), Image.LANCZOS)


def save_zoo():
    save(draw_zoo_floor(ZOO["sand"], 41), "zoo_floor.png")
    save(draw_zoo_floor(ZOO["sand_alt"], 42), "zoo_floor_alt.png")
    for side in EDGE_SIDES:
        save(draw_zoo_edge(side), f"zoo_border_{side}.png")
    save(draw_post("zoo"), "zoo_border_post.png")
    save(draw_banana_crate(), "zoo_brick_0.png")
    save(draw_hay_bale(), "zoo_brick_1.png")
    save(draw_tire_stack(), "zoo_rock_0.png")
    save(draw_keeper(), "zoo_keeper.png")
    save(draw_zoo_sign(), "zoo_sign.png")
    save(draw_sleep_zzz(), "sleep_zzz.png")
    save(draw_zoo_banana(), "zoo_banana.png")


def build_zoo_preview():
    """A Zoo arena as the game lays it out, with the keeper and the sign."""
    cols, rows = 13, 11
    img = Image.new("RGBA", (cols * CELL, rows * CELL))
    t = {n: Image.open(OUT / f"{n}.png").convert("RGBA") for n in (
        "zoo_floor", "zoo_floor_alt", "zoo_brick_0", "zoo_brick_1", "zoo_rock_0", "rock",
        "banana_tree_base", *(f"zoo_border_{s}" for s in EDGE_SIDES))}
    fruit = Image.open(OUT / "banana_tree_fruit.png").convert("RGBA").crop((4 * CELL, 0, 5 * CELL, CELL))
    layout = ["#############",
              "#..BCB.R.CB.#",
              "#.CB.A.BB.C.#",
              "#BB.CB.BC.B.#",
              "#.R.B.CT.B..#",
              "#..C.B.B.A.C#",
              "#..B.C.A.B.R#",
              "#.CB.BB.C.B.#",
              "#.B.R.CB.BC.#",
              "#..CB.B.T...#",
              "#############"]
    tiles = {"B": "zoo_brick_0", "C": "zoo_brick_1", "R": "zoo_rock_0", "A": "rock", "T": "banana_tree_base"}
    for y, line in enumerate(layout):
        for x, ch in enumerate(line):
            at = (x * CELL, y * CELL)
            img.alpha_composite(t["zoo_floor"] if (x + y) % 2 == 0 else t["zoo_floor_alt"], at)
            if ch == "#":
                img.alpha_composite(t[f"zoo_border_{edge_side(x, y, cols, rows)}"], at)
            elif ch in tiles:
                img.alpha_composite(t[tiles[ch]], at)
                if ch == "T":
                    img.alpha_composite(fruit, at)
    keeper = Image.open(OUT / "zoo_keeper.png").convert("RGBA")
    img.alpha_composite(keeper.crop((3 * CELL, 0, 4 * CELL, CELL)), (0, 5 * CELL))
    img.alpha_composite(keeper.crop((0, 0, CELL, CELL)).transpose(Image.FLIP_LEFT_RIGHT), ((cols - 1) * CELL, 4 * CELL))
    sign = Image.open(OUT / "zoo_sign.png").convert("RGBA")
    img.alpha_composite(sign, ((cols * CELL - sign.width) // 2, (rows - 1) * CELL + 2))
    shown = img.crop((0, CELL // 2, cols * CELL, rows * CELL - CELL // 2))
    return frame_arena(shown, Image.open(OUT / "zoo_border_post.png").convert("RGBA")).convert("RGB")


REEF = {
    "sand": "#A9DCC9",
    "sand_alt": "#A0D4C1",
    "sand_dark": "#7FBBA7",
    "caustic": "#E2FFF3",
    "coral": "#FF8A73",
    "coral_light": "#FFB8A3",
    "coral_dark": "#D65A4C",
    "coral_deep": "#A63E3E",
    "sandstone": "#F0D69A",
    "sandstone_light": "#FAEBC2",
    "sandstone_dark": "#C9A562",
    "star": "#FF9F43",
    "star_dark": "#D96B1F",
    "rock": "#6E7E9C",
    "rock_light": "#98A8C4",
    "rock_dark": "#4E5A76",
    "rock_deep": "#363F58",
    "kelp": "#3FAE6A",
    "kelp_light": "#7ED68F",
    "kelp_dark": "#23784A",
    "anemone": "#C46BE0",
    "anemone_light": "#E6A8F5",
    "sponge": "#F5C445",
    "sponge_light": "#FFE79A",
    "sponge_dark": "#B9862A",
    "shell": "#EEE8F5",
    "shell_rib": "#B8A9D6",
    "shell_dark": "#8C7DB3",
    "mantle": "#3F8FE0",
    "mantle_light": "#8FD4FF",
    "mantle_dark": "#24589E",
    "pearl": "#FFF8F4",
    "pearl_shade": "#E8C9D8",
    "grain": "#D9C08A",
    "vent": "#5D7480",
    "vent_light": "#8CA4AE",
    "vent_dark": "#3E525C",
    "vent_hole": "#17303A",
    "bubble": "#D8FAFF",
    "bubble_rim": "#4FC6E6",
    "bubble_ink": "#0E3F55",
}
EDGE_THEMES["reef"] = {"cap": rgba("#6FB0A8"), "face": rgba("#3E7C84"),
                       "seam": rgba("#25515E"), "shine": rgba("#5B9CA0"),
                       "lip": rgba("#2E6670"), "cap_seam": rgba("#4F9490")}
REEF_CAUSTIC_SEEDS = {51: (0.0, 1.7), 52: (2.1, 4.4)}


def caustic_mask(phase_a, phase_b):
    """Light net the waves throw on the sand. Whole periods per cell, so it tiles seamlessly."""
    m = Image.new("L", (HI, HI), 0)
    px = m.load()
    for y in range(HI):
        v = 2 * math.pi * y / HI
        for x in range(HI):
            u = 2 * math.pi * x / HI
            f = math.sin(2 * u + 1.4 * math.sin(v + phase_a)) + math.sin(2 * v + 1.4 * math.sin(u + phase_b))
            g = math.sin(u - v + 1.1 * math.sin(u + v + phase_a))
            line = max(math.exp(-(f * f) / 0.05), 0.7 * math.exp(-(g * g) / 0.03))
            px[x, y] = int(255 * line)
    return m


def draw_reef_floor(base, seed):
    """Sea floor: pale sand under blue-green water, a soft caustic net, a few ripples and pebbles."""
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    blot, bd = mask((HI, HI))
    for _ in range(5):
        x, y, r = rnd.randint(14, 114), rnd.randint(14, 114), rnd.randint(10, 18)
        bd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
    paint(img, soft(blot, 7), REEF["sand_dark"], 40)
    paint(img, soft(caustic_mask(*REEF_CAUSTIC_SEEDS[seed]), 1.5), REEF["caustic"], 70)
    d = ImageDraw.Draw(img)
    for _ in range(3):
        x, y = rnd.randint(12, 116), rnd.randint(12, 116)
        d.ellipse((x - 4, y - 3, x + 4, y + 3), fill=rgba(REEF["sand_dark"]))
        d.ellipse((x - 2, y - 2, x + 1, y), fill=rgba(REEF["caustic"]))
    return down(img)


def reef_edge_deco(img, side):
    """Barnacles and little coral tufts on the rim, spaced so tiles still join left to right."""
    d = ImageDraw.Draw(img)
    if side == "top":
        spots = ((22, HI // 2 + 6, "coral"), (86, HI // 2 + 8, "anemone"))
    elif side in ("bottom", "bottom_left"):
        spots = ((40, 14, "coral"), (104, 12, "kelp")) if side == "bottom" else ((30, 14, "anemone"),)
    elif side == "left":
        spots = ((38, 30, "coral"), (70, 96, "kelp"))
    else:
        spots = ((40, 100, "coral"),)
    for (x, y, kind) in spots:
        if kind == "kelp":
            for k in (-6, 0, 6):
                d.line((x + k, y + 6, x + k * 2, y - 8), fill=rgba(PAL["ink"]), width=7)
            for k in (-6, 0, 6):
                d.line((x + k, y + 6, x + k * 2, y - 8), fill=rgba(REEF["kelp"]), width=3)
        else:
            col, light = (REEF["coral"], REEF["coral_light"]) if kind == "coral" else (REEF["anemone"], REEF["anemone_light"])
            for (dx, dy, r) in ((-7, 2, 6), (6, 3, 6), (0, -4, 7)):
                d.ellipse((x + dx - r - 3, y + dy - r - 3, x + dx + r + 3, y + dy + r + 3), fill=rgba(PAL["ink"]))
            for (dx, dy, r) in ((-7, 2, 6), (6, 3, 6), (0, -4, 7)):
                d.ellipse((x + dx - r, y + dy - r, x + dx + r, y + dy + r), fill=rgba(col))
                d.ellipse((x + dx - 2, y + dy - r + 2, x + dx + 2, y + dy - r + 5), fill=rgba(light))


def draw_reef_edge(side):
    """Reef rock rim: the shared edge layout in sea-green stone, dotted with coral and kelp."""
    if side.endswith("right"):
        return draw_reef_edge(side.replace("right", "left")).transpose(Image.FLIP_LEFT_RIGHT)
    img = draw_edge(side, "reef").resize((HI, HI), Image.LANCZOS)
    reef_edge_deco(img, side)
    return down(img)


def draw_coral_block():
    """Breakable coral block: brain coral grooves on the face, polyps on top."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, REEF["coral"])
    paint(img, top, REEF["coral_light"])
    groove, gd = mask((HI, HI))
    for row, y in enumerate((60, 80, 100)):
        pts = [(x, y + 6 * math.sin(x / 9 + row * 1.9)) for x in range(10, 120, 4)]
        gd.line(pts, fill=255, width=5, joint="curve")
    groove = inter(groove, minus(body, top))
    paint(img, groove, REEF["coral_dark"])
    paint(img, shift(groove, 0, 3), REEF["coral_light"], 120)
    d = ImageDraw.Draw(img)
    for (x, y) in ((26, 24), (48, 18), (72, 26), (96, 18), (38, 34), (86, 34), (108, 30), (60, 36)):
        d.ellipse((x - 5, y - 4, x + 5, y + 4), fill=rgba(REEF["coral_dark"]))
        d.ellipse((x - 2, y - 2, x + 2, y + 1), fill=rgba(REEF["coral_deep"]))
    bottom_shade(img, body, REEF["coral_deep"], 10, alpha=150)
    top_highlight(img, top, "#FFFFFF", 6, alpha=100)
    return down(img)


def starfish_mask(size, cx, cy, r, rot=-90):
    m, d = mask(size)
    pts = []
    for i in range(10):
        a = math.radians(rot + i * 36)
        rr = r if i % 2 == 0 else r * 0.45
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    d.polygon(pts, fill=255)
    return rounded(m, 2)


def draw_sandstone_block():
    """Breakable block of packed sand in layers, a starfish stuck on its face."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, REEF["sandstone"])
    paint(img, top, REEF["sandstone_light"])
    d = ImageDraw.Draw(img)
    for y in (66, 90):
        d.line((10, y, 118, y), fill=rgba(REEF["sandstone_dark"]), width=3)
        d.line((10, y + 3, 118, y + 3), fill=rgba(REEF["sandstone_light"]), width=2)
    rnd = random.Random(53)
    for _ in range(9):
        x, y = rnd.randint(18, 110), rnd.randint(52, 114)
        d.ellipse((x - 3, y - 2, x + 3, y + 2), fill=rgba(REEF["sandstone_dark"]))
    for (x, y) in ((30, 26), (92, 22), (62, 34)):
        d.ellipse((x - 4, y - 3, x + 4, y + 3), fill=rgba(REEF["sandstone_dark"]))
    star_m = starfish_mask((HI, HI), 80, 84, 22, rot=-80)
    paint(img, dilate(star_m, 3), PAL["ink"])
    paint(img, star_m, REEF["star"])
    bottom_shade(img, star_m, REEF["star_dark"], 5, alpha=220, blur=1)
    for (x, y) in ((80, 76), (73, 86), (87, 86), (80, 92)):
        d.ellipse((x - 2, y - 2, x + 2, y + 2), fill=rgba(REEF["sandstone_light"]))
    bottom_shade(img, body, REEF["sandstone_dark"], 10, alpha=170)
    top_highlight(img, top, "#FFFFFF", 6, alpha=110)
    return down(img)


def draw_reef_rock():
    """Indestructible reef rock: a dark round boulder, kelp at its foot and an anemone on top."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((10, 98, 118, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    rock, rd = mask((HI, HI))
    rd.ellipse((12, 42, 116, 118), fill=255)
    rd.ellipse((18, 26, 78, 96), fill=255)
    rd.ellipse((50, 18, 110, 92), fill=255)
    rock = rounded(rock, 3)
    paint(img, dilate(rock, OUTLINE), PAL["ink"])
    paint(img, rock, REEF["rock"])
    top_highlight(img, rock, REEF["rock_light"], 22, alpha=230, blur=5)
    bottom_shade(img, rock, REEF["rock_dark"], 26, alpha=230, blur=5)
    d = ImageDraw.Draw(img)
    for (x, y, r) in ((38, 66, 7), (88, 72, 6), (60, 92, 8), (96, 50, 5), (30, 92, 5)):
        d.ellipse((x - r, y - r * 0.8, x + r, y + r * 0.8), fill=rgba(REEF["rock_deep"]))
        d.ellipse((x - r + 2, y - r * 0.8 + 3, x + r - 2, y + r * 0.8), fill=rgba(REEF["rock_dark"]))
    kelp, kd = mask((HI, HI))
    for (x, h, lean) in ((20, 40, -6), (30, 30, 4), (104, 44, 6), (94, 30, -4)):
        pts = [(x + lean * (t / 6) + 4 * math.sin(t * 1.3), 116 - h * t / 6) for t in range(7)]
        kd.line(pts, fill=255, width=8, joint="curve")
    paint(img, dilate(kelp, 3), PAL["ink"])
    paint(img, kelp, REEF["kelp"])
    top_highlight(img, kelp, REEF["kelp_light"], 3, alpha=200, blur=1)
    an, ad = mask((HI, HI))
    ad.ellipse((50, 18, 80, 36), fill=255)
    for k in range(7):
        a = math.radians(200 + k * 23)
        ad.line((65, 28, 65 + 18 * math.cos(a), 26 + 14 * math.sin(a)), fill=255, width=6)
    paint(img, dilate(an, 3), PAL["ink"])
    paint(img, an, REEF["anemone"])
    top_highlight(img, an, REEF["anemone_light"], 5, alpha=230, blur=1)
    d.ellipse((60, 24, 70, 32), fill=rgba(shade(REEF["anemone"], 0.6)))
    return down(img)


def draw_reef_rock_tubes():
    """Second reef rock look: a broad flat boulder with yellow tube sponges, same rock and ink as the first."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((6, 100, 122, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    rock, rd = mask((HI, HI))
    rd.ellipse((8, 56, 120, 118), fill=255)
    rd.ellipse((14, 40, 70, 100), fill=255)
    rd.ellipse((58, 46, 114, 104), fill=255)
    rock = rounded(rock, 3)
    paint(img, dilate(rock, OUTLINE), PAL["ink"])
    paint(img, rock, REEF["rock"])
    top_highlight(img, rock, REEF["rock_light"], 20, alpha=230, blur=5)
    bottom_shade(img, rock, REEF["rock_dark"], 24, alpha=230, blur=5)
    d = ImageDraw.Draw(img)
    for (x, y, r) in ((30, 78, 6), (98, 82, 7), (62, 100, 7), (84, 64, 4), (22, 100, 4)):
        d.ellipse((x - r, y - r * 0.8, x + r, y + r * 0.8), fill=rgba(REEF["rock_deep"]))
        d.ellipse((x - r + 2, y - r * 0.8 + 3, x + r - 2, y + r * 0.8), fill=rgba(REEF["rock_dark"]))
    tubes = ((46, 62, 30, 9), (62, 60, 44, 10), (78, 64, 24, 8))
    sponge, sd = mask((HI, HI))
    for (x, base, h, r) in tubes:
        sd.rounded_rectangle((x - r, base - h, x + r, base), radius=r, fill=255)
    paint(img, dilate(sponge, 3), PAL["ink"])
    paint(img, sponge, REEF["sponge"])
    top_highlight(img, sponge, REEF["sponge_light"], 6, alpha=220, blur=1)
    bottom_shade(img, sponge, REEF["sponge_dark"], 8, alpha=200, blur=1)
    for (x, base, h, r) in tubes:
        top = base - h
        d.ellipse((x - r + 2, top + 1, x + r - 2, top + 9), fill=rgba(REEF["sponge_dark"]))
        d.ellipse((x - r + 5, top + 4, x + r - 5, top + 9), fill=rgba(shade(REEF["sponge_dark"], 0.55)))
    kelp, kd = mask((HI, HI))
    for (x, h, lean) in ((14, 34, -5), (112, 38, 5), (104, 26, -3)):
        pts = [(x + lean * (t / 6) + 4 * math.sin(t * 1.3), 116 - h * t / 6) for t in range(7)]
        kd.line(pts, fill=255, width=8, joint="curve")
    paint(img, dilate(kelp, 3), PAL["ink"])
    paint(img, kelp, REEF["kelp"])
    top_highlight(img, kelp, REEF["kelp_light"], 3, alpha=200, blur=1)
    return down(img)


CLAM_MOUTH = (64, 64)


def scallop_mask(box, y_cut, below, folds):
    """Half of an ellipse (above or below y_cut) whose open rim zigzags like a giant clam's."""
    x0, y0, x1, y1 = box
    cx, cy, rx, ry = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    m, d = mask((HI, HI))
    d.ellipse(box, fill=255)
    cut, cd = mask((HI, HI))
    if below:
        half = math.sqrt(max(0.0, 1 - ((y_cut - cy) / ry) ** 2)) * rx
        pts = [(cx - half + 2 * half * i / 64, y_cut + 3 - 6 * math.cos(math.pi * folds * i / 32)) for i in range(65)]
        cd.polygon([(0, HI), *pts, (HI, HI)], fill=255)
    else:
        cd.rectangle((0, 0, HI, y_cut), fill=255)
        outer = []
        for i in range(4 * folds + 1):
            t = math.pi * i / (4 * folds)
            r = 1.0 + (0.08 if i % 4 == 2 else 0.0)
            outer.append((cx - rx * r * math.cos(t), cy - ry * r * math.sin(t)))
        d.polygon(outer, fill=255)
    return inter(m, cut)


def shell_ribs(img, m, hinge, count, spread):
    rib, rd = mask((HI, HI))
    hx, hy = hinge
    for i in range(count):
        a = math.radians(spread[0] + (spread[1] - spread[0]) * i / (count - 1))
        rd.line((hx, hy, hx + 120 * math.cos(a), hy + 120 * math.sin(a)), fill=255, width=4)
    paint(img, inter(rib, m), REEF["shell_rib"])


def draw_clam_base():
    """Giant clam, open (the Reef banana tree): the pearl in its mouth is the fruit overlay."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((8, 102, 120, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    back = scallop_mask((14, 10, 114, 110), 64, False, 7)
    paint(img, dilate(back, OUTLINE), PAL["ink"])
    paint(img, back, REEF["shell"])
    shell_ribs(img, back, (64, 72), 7, (-160, -20))
    top_highlight(img, back, "#FFFFFF", 6, alpha=160)
    mantle, md = mask((HI, HI))
    md.ellipse((22, 50, 106, 86), fill=255)
    paint(img, dilate(mantle, 3), PAL["ink"])
    paint(img, mantle, REEF["mantle"])
    d = ImageDraw.Draw(img)
    rnd = random.Random(55)
    for _ in range(9):
        x, y = rnd.randint(30, 98), rnd.randint(56, 80)
        d.ellipse((x - 3, y - 2, x + 3, y + 2), fill=rgba(REEF["mantle_light"]))
    hollow, hd = mask((HI, HI))
    hd.ellipse((CLAM_MOUTH[0] - 22, CLAM_MOUTH[1] - 10, CLAM_MOUTH[0] + 22, CLAM_MOUTH[1] + 12), fill=255)
    paint(img, soft(hollow, 2), REEF["mantle_dark"], 200)
    front = scallop_mask((8, 30, 120, 122), 74, True, 4)
    paint(img, dilate(front, OUTLINE), PAL["ink"])
    paint(img, front, REEF["shell"])
    shell_ribs(img, front, (64, 132), 9, (-150, -30))
    top_highlight(img, front, "#FFFFFF", 5, alpha=180, blur=1)
    bottom_shade(img, front, REEF["shell_dark"], 12, alpha=200)
    return down(img)


def draw_clam_pearl():
    """Overlay frames (64 px each): 0 a sand grain, 1-3 the pearl grows and whitens, 4 ripe, 5 ripe with shine."""
    stages = [(4, 0.0), (8, 0.35), (12, 0.65), (15, 0.85), (18, 1.0), (18, 1.0)]
    sheet = Image.new("RGBA", (CELL * len(stages), CELL), (0, 0, 0, 0))
    cx, cy = CLAM_MOUTH
    for i, (r, t) in enumerate(stages):
        img = new()
        p, pd = mask((HI, HI))
        pd.ellipse((cx - r, cy - r - 2, cx + r, cy + r - 2), fill=255)
        paint(img, dilate(p, 3), PAL["ink"])
        paint(img, p, mix(REEF["grain"], REEF["pearl"], t))
        bottom_shade(img, p, mix(REEF["sandstone_dark"], REEF["pearl_shade"], t), max(2, r // 2), alpha=230, blur=1)
        if t > 0:
            d = ImageDraw.Draw(img)
            hr = max(2, r // 3)
            d.ellipse((cx - r // 2 - hr, cy - r // 2 - 2 - hr, cx - r // 2 + hr, cy - r // 2 - 2 + hr), fill=rgba("#FFFFFF"))
        if i == 5:
            d = ImageDraw.Draw(img)
            for (x, y, rr) in ((36, 40, 9), (94, 42, 8), (82, 30, 6)):
                d.polygon([(x, y - rr), (x + rr * 0.3, y - rr * 0.3), (x + rr, y), (x + rr * 0.3, y + rr * 0.3),
                           (x, y + rr), (x - rr * 0.3, y + rr * 0.3), (x - rr, y), (x - rr * 0.3, y - rr * 0.3)],
                          fill=rgba("#FFFFFF"))
        sheet.paste(down(img), (i * CELL, 0))
    return sheet


def draw_vent():
    """Seabed vent, flat on the floor: a low stone ring round a dark grated hole. No bubbles; code adds them."""
    img = new()
    rim, rd = mask((HI, HI))
    rd.ellipse((16, 32, 112, 110), fill=255)
    stones = ((22, 64, 14), (106, 64, 14), (34, 42, 14), (94, 42, 14), (34, 96, 14), (94, 96, 14),
              (64, 106, 14), (64, 34, 14))
    for (x, y, r) in stones:
        rd.ellipse((x - r, y - r * 0.8, x + r, y + r * 0.8), fill=255)
    paint(img, soft(shift(rim, 0, 5), 3), "#000000", 60)
    paint(img, dilate(rim, OUTLINE), PAL["ink"])
    paint(img, rim, REEF["vent"])
    d = ImageDraw.Draw(img)
    for (x, y, r) in stones:
        d.arc((x - r, y - r * 0.8, x + r, y + r * 0.8), 200, 340, fill=rgba(REEF["vent_light"]), width=4)
        d.arc((x - r, y - r * 0.8, x + r, y + r * 0.8), 20, 160, fill=rgba(REEF["vent_dark"]), width=4)
    hole, hd = mask((HI, HI))
    hd.ellipse((34, 46, 94, 96), fill=255)
    paint(img, dilate(hole, 3), PAL["ink"])
    paint(img, hole, REEF["vent_hole"])
    grate, gd = mask((HI, HI))
    for x in (50, 64, 78):
        gd.line((x, 40, x, 100), fill=255, width=5)
    gd.line((30, 71, 98, 71), fill=255, width=5)
    grate = inter(grate, hole)
    paint(img, dilate(grate, 1), PAL["ink"])
    paint(img, grate, REEF["vent_light"])
    lip, ld = mask((HI, HI))
    ld.ellipse((34, 46, 94, 96), fill=255)
    paint(img, minus(lip, shift(lip, 0, 6)), "#000000", 90)
    return down(img)


def draw_reef_bubble():
    """One air bubble, 24 px: a dark teal rim that reads on sand, monkeys and blocks, a pale fill and a glint."""
    size = 96
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse((2, 2, 93, 93), fill=rgba(REEF["bubble_ink"]))
    d.ellipse((15, 15, 80, 80), fill=rgba(REEF["bubble_rim"]))
    d.ellipse((23, 23, 72, 72), fill=rgba(REEF["bubble"]))
    d.ellipse((27, 25, 50, 44), fill=rgba("#FFFFFF"))
    return img.resize((24, 24), Image.LANCZOS)


def save_reef():
    save(draw_reef_floor(REEF["sand"], 51), "reef_floor.png")
    save(draw_reef_floor(REEF["sand_alt"], 52), "reef_floor_alt.png")
    for side in EDGE_SIDES:
        save(draw_reef_edge(side), f"reef_border_{side}.png")
    save(draw_post("reef"), "reef_border_post.png")
    save(draw_coral_block(), "reef_brick_0.png")
    save(draw_sandstone_block(), "reef_brick_1.png")
    save(draw_reef_rock(), "reef_rock_0.png")
    save(draw_reef_rock_tubes(), "reef_rock_1.png")
    save(draw_clam_base(), "reef_clam.png")
    save(draw_clam_pearl(), "reef_pearl.png")
    save(draw_vent(), "reef_vent.png")
    save(draw_reef_bubble(), "reef_bubble.png")


REEF_VENTS = ((6, 2), (6, 8), (2, 5), (10, 5))


def build_reef_preview():
    """A Reef arena as the game lays it out, with its four vents (W/E on, bubbling)."""
    cols, rows = 13, 11
    img = Image.new("RGBA", (cols * CELL, rows * CELL))
    t = {n: Image.open(OUT / f"{n}.png").convert("RGBA") for n in (
        "reef_floor", "reef_floor_alt", "reef_brick_0", "reef_brick_1", "reef_rock_0", "reef_rock_1", "reef_clam",
        "reef_vent", "reef_bubble", *(f"reef_border_{s}" for s in EDGE_SIDES))}
    pearl = Image.open(OUT / "reef_pearl.png").convert("RGBA").crop((4 * CELL, 0, 5 * CELL, CELL))
    player = Image.open(OUT / "player_red.png").convert("RGBA").crop((0, 0, CELL, CELL))
    layout = ["#############",
              "#...BCR.CB..#",
              "#.R.C.V.B.R.#",
              "#.CB.BRC.BC.#",
              "#.R.B.CT.R..#",
              "#.V.C.R.B.V.#",
              "#.A.B.CB.A..#",
              "#.CB.BRC.BC.#",
              "#.R.T.V.B.R.#",
              "#...CB.BC...#",
              "#############"]
    tiles = {"B": "reef_brick_0", "C": "reef_brick_1", "R": "reef_rock_0", "A": "reef_rock_1", "T": "reef_clam", "V": "reef_vent"}
    for y, line in enumerate(layout):
        for x, ch in enumerate(line):
            at = (x * CELL, y * CELL)
            img.alpha_composite(t["reef_floor"] if (x + y) % 2 == 0 else t["reef_floor_alt"], at)
            if ch == "#":
                img.alpha_composite(t[f"reef_border_{edge_side(x, y, cols, rows)}"], at)
            elif ch in tiles:
                img.alpha_composite(t[tiles[ch]], at)
                if ch == "T":
                    img.alpha_composite(pearl, at)
    for (vx, vy) in ((2, 5), (10, 5)):
        for k, (dx, dy) in enumerate(((0, 0), (6, -14), (-5, -28), (4, -44), (-3, -60), (3, -76))):
            b = t["reef_bubble"] if k % 2 == 1 else t["reef_bubble"].resize((16, 16), Image.LANCZOS)
            img.alpha_composite(b, (vx * CELL + 32 - b.width // 2 + dx, vy * CELL + 28 - b.height // 2 + dy))
    img.alpha_composite(player, (1 * CELL, 1 * CELL))
    shown = img.crop((0, CELL // 2, cols * CELL, rows * CELL - CELL // 2))
    return frame_arena(shown, Image.open(OUT / "reef_border_post.png").convert("RGBA")).convert("RGB")


SPACE = {
    "deck": "#8A93C4",
    "deck_alt": "#828BBC",
    "deck_seam": "#646DA0",
    "deck_light": "#A9B1DE",
    "rivet": "#5A6292",
    "crate": "#F08A3C",
    "crate_light": "#FFB774",
    "crate_dark": "#B85A22",
    "stripe": "#2B2440",
    "pod": "#3FB7C9",
    "pod_light": "#8BE6F0",
    "pod_dark": "#227A8C",
    "pod_glow": "#E9FFB0",
    "rock": "#8C7B96",
    "rock_light": "#B7A6C0",
    "rock_dark": "#5E5068",
    "rock_deep": "#3F3448",
    "crystal": "#6FE3FF",
    "crystal_light": "#D2F7FF",
    "crystal_dark": "#2E8FC2",
    "star": "#FFE45C",
    "star_dark": "#E0A416",
    "pad_ring": "#4A4F78",
    "pad_ring_light": "#7C83B5",
    "pad_pink": "#FF5AD9",
    "pad_pink_light": "#FFC2F2",
    "pad_cyan": "#4CEFFF",
    "pad_cyan_light": "#C4FAFF",
    "gold": "#F2C14E",
    "gold_light": "#FFE7A0",
    "gold_dark": "#B8862A",
    "panel": "#3E63D6",
    "panel_light": "#8FB0FF",
    "panel_dark": "#22389A",
    "meteor": "#9C6A4A",
    "meteor_light": "#C99470",
    "meteor_dark": "#5E3A28",
    "fire": "#FF8C1A",
    "fire_core": "#FFE07A",
    "hole": "#141433",
    "hole_star": "#FFFFFF",
}
EDGE_THEMES["space"] = {"cap": rgba("#5A5F96"), "face": rgba("#3B3F6E"),
                        "seam": rgba("#262A4E"), "shine": rgba("#6C72AC"),
                        "lip": rgba("#2E3260"), "cap_seam": rgba("#474C82")}


def draw_space_floor(base, seed):
    """Station deck: lavender steel plates, seams on two sides so they tile, a few rivets and scuffs."""
    img = Image.new("RGBA", (HI, HI), rgba(base))
    rnd = random.Random(seed)
    blot, bd = mask((HI, HI))
    for _ in range(4):
        x, y, r = rnd.randint(16, 112), rnd.randint(16, 112), rnd.randint(10, 18)
        bd.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
    paint(img, soft(blot, 7), SPACE["deck_light"], 40)
    d = ImageDraw.Draw(img)
    d.line((0, 1, HI, 1), fill=rgba(SPACE["deck_seam"]), width=3)
    d.line((1, 0, 1, HI), fill=rgba(SPACE["deck_seam"]), width=3)
    d.line((0, 5, HI, 5), fill=rgba(SPACE["deck_light"]), width=2)
    d.line((5, 0, 5, HI), fill=rgba(SPACE["deck_light"]), width=2)
    for (x, y) in ((14, 14), (114, 14), (14, 114), (114, 114)):
        d.ellipse((x - 3, y - 3, x + 3, y + 3), fill=rgba(SPACE["rivet"]))
        d.ellipse((x - 2, y - 3, x + 1, y), fill=rgba(SPACE["deck_light"]))
    for _ in range(3):
        x, y = rnd.randint(24, 104), rnd.randint(24, 104)
        d.line((x, y, x + rnd.randint(6, 14), y + rnd.randint(-3, 3)), fill=rgba(SPACE["deck_seam"], 120), width=2)
    return down(img)


def space_edge_deco(img, side):
    """Hull lights: little round lamps along the rim, yellow and cyan."""
    d = ImageDraw.Draw(img)
    if side == "top":
        spots = ((32, 100, "#FFD93D"), (96, 100, "#4CEFFF"))
    elif side in ("bottom", "bottom_left"):
        spots = ((32, 14, "#4CEFFF"), (96, 14, "#FFD93D")) if side == "bottom" else ((40, 14, "#FFD93D"),)
    elif side == "left":
        spots = ((60, 32, "#FFD93D"), (60, 96, "#4CEFFF"))
    else:
        spots = ((60, 100, "#4CEFFF"),)
    for (x, y, col) in spots:
        d.ellipse((x - 9, y - 9, x + 9, y + 9), fill=rgba(PAL["ink"]))
        d.ellipse((x - 6, y - 6, x + 6, y + 6), fill=rgba(col))
        d.ellipse((x - 4, y - 5, x, y - 1), fill=rgba("#FFFFFF"))


def draw_space_edge(side):
    if side.endswith("right"):
        return draw_space_edge(side.replace("right", "left")).transpose(Image.FLIP_LEFT_RIGHT)
    img = draw_edge(side, "space").resize((HI, HI), Image.LANCZOS)
    space_edge_deco(img, side)
    return down(img)


def draw_cargo_crate():
    """Breakable cargo crate: orange box with a dark hazard band and corner brackets."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, SPACE["crate"])
    paint(img, top, SPACE["crate_light"])
    band, bd = mask((HI, HI))
    bd.rectangle((0, 70, HI, 92), fill=255)
    band = inter(band, body)
    paint(img, band, SPACE["stripe"])
    stripes, sd = mask((HI, HI))
    for x in range(-20, HI + 20, 22):
        sd.polygon([(x, 92), (x + 10, 92), (x + 32, 70), (x + 22, 70)], fill=255)
    paint(img, inter(stripes, band), SPACE["star"])
    d = ImageDraw.Draw(img)
    d.line((8, 46, 120, 46), fill=rgba(SPACE["crate_dark"]), width=3)
    for (x0, x1) in ((10, 28), (100, 118)):
        d.rectangle((x0, 50, x1, 66), fill=rgba(SPACE["crate_dark"]))
        d.rectangle((x0, 96, x1, 112), fill=rgba(SPACE["crate_dark"]))
    bottom_shade(img, body, SPACE["crate_dark"], 10, alpha=150)
    top_highlight(img, top, "#FFFFFF", 6, alpha=100)
    return down(img)


def draw_supply_pod():
    """Breakable supply pod: teal capsule box with a glowing window."""
    img = new()
    body, top = block_masks()
    paint(img, dilate(body, OUTLINE), PAL["ink"])
    paint(img, body, SPACE["pod"])
    paint(img, top, SPACE["pod_light"])
    win, wd = mask((HI, HI))
    wd.rounded_rectangle((36, 62, 92, 100), radius=12, fill=255)
    paint(img, dilate(win, 3), PAL["ink"])
    paint(img, win, SPACE["pod_glow"])
    top_highlight(img, win, "#FFFFFF", 8, alpha=200)
    d = ImageDraw.Draw(img)
    d.line((8, 46, 120, 46), fill=rgba(SPACE["pod_dark"]), width=3)
    for x in (18, 110):
        d.line((x, 54, x, 112), fill=rgba(SPACE["pod_dark"]), width=4)
    bottom_shade(img, body, SPACE["pod_dark"], 10, alpha=160)
    top_highlight(img, top, "#FFFFFF", 6, alpha=100)
    return down(img)


def draw_asteroid(seed, lumps):
    """Unbreakable asteroid: a lumpy purple-grey rock pitted with little craters."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((12, 100, 116, 126), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    rock, rd = mask((HI, HI))
    for (x0, y0, x1, y1) in lumps:
        rd.ellipse((x0, y0, x1, y1), fill=255)
    rock = rounded(rock, 3)
    paint(img, dilate(rock, OUTLINE), PAL["ink"])
    paint(img, rock, SPACE["rock"])
    top_highlight(img, rock, SPACE["rock_light"], 22, alpha=230, blur=5)
    bottom_shade(img, rock, SPACE["rock_dark"], 26, alpha=230, blur=5)
    d = ImageDraw.Draw(img)
    rnd = random.Random(seed)
    for _ in range(4):
        x, y, r = rnd.randint(36, 92), rnd.randint(44, 96), rnd.randint(6, 11)
        d.ellipse((x - r, y - r * 0.75, x + r, y + r * 0.75), fill=rgba(SPACE["rock_dark"]))
        d.ellipse((x - r + 2, y - r * 0.75 + 3, x + r - 2, y + r * 0.75), fill=rgba(SPACE["rock_deep"]))
        d.arc((x - r, y - r * 0.75, x + r, y + r * 0.75), 20, 160, fill=rgba(SPACE["rock_light"]), width=3)
    return down(img)


def draw_space_crystal():
    """Crystal cluster on a little rock: hit it and a star pops out, like the jungle's bananas."""
    img = new()
    shadow, sh = mask((HI, HI))
    sh.ellipse((20, 102, 108, 124), fill=255)
    paint(img, soft(shadow, 3), "#000000", 80)
    base, bd = mask((HI, HI))
    bd.ellipse((22, 84, 106, 120), fill=255)
    paint(img, dilate(base, OUTLINE), PAL["ink"])
    paint(img, base, SPACE["rock"])
    top_highlight(img, base, SPACE["rock_light"], 8, alpha=220)
    shards = (((64, 18), (80, 52), (72, 100), (54, 100), (48, 52)),
              ((36, 44), (52, 66), (52, 102), (34, 102), (26, 68)),
              ((94, 40), (104, 66), (96, 102), (78, 102), (80, 64)))
    for pts in shards:
        m, md = mask((HI, HI))
        md.polygon(pts, fill=255)
        paint(img, dilate(m, OUTLINE), PAL["ink"])
        paint(img, m, SPACE["crystal"])
        half, hd = mask((HI, HI))
        hd.polygon([pts[0], pts[1], pts[2], ((pts[0][0] + pts[2][0]) // 2, pts[2][1])], fill=255)
        paint(img, inter(half, m), SPACE["crystal_dark"], 170)
        d = ImageDraw.Draw(img)
        d.line((pts[0][0], pts[0][1] + 8, pts[4][0] + 4, pts[4][1]), fill=rgba(SPACE["crystal_light"]), width=3)
    return down(img)


def draw_space_star():
    """Overlay frames (64 px each): 0 a spark, 1-3 the star grows, 4 ripe, 5 ripe with a twinkle."""
    stages = [(5, 0.2), (9, 0.45), (13, 0.7), (16, 0.85), (19, 1.0), (19, 1.0)]
    sheet = Image.new("RGBA", (CELL * len(stages), CELL), (0, 0, 0, 0))
    cx, cy = 64, 34
    for i, (r, t) in enumerate(stages):
        img = new()
        m, md = mask((HI, HI))
        md.polygon(star_points(cx, cy, r, 0), fill=255)
        paint(img, dilate(m, 3), PAL["ink"])
        paint(img, m, mix(SPACE["crystal_light"], SPACE["star"], t))
        bottom_shade(img, m, SPACE["star_dark"], max(2, r // 2), alpha=int(200 * t), blur=1)
        if i == 5:
            d = ImageDraw.Draw(img)
            for (x, y, rr) in ((34, 22, 8), (96, 26, 7), (88, 54, 5)):
                d.polygon([(x, y - rr), (x + rr * 0.3, y - rr * 0.3), (x + rr, y), (x + rr * 0.3, y + rr * 0.3),
                           (x, y + rr), (x - rr * 0.3, y + rr * 0.3), (x - rr, y), (x - rr * 0.3, y - rr * 0.3)],
                          fill=rgba("#FFFFFF"))
        sheet.paste(down(img), (i * CELL, 0))
    return sheet


def draw_teleport_pad(color, light):
    """Teleport pad, flat on the deck: a steel ring round a glowing swirl."""
    img = new()
    ring, rd = mask((HI, HI))
    rd.ellipse((14, 24, 114, 112), fill=255)
    paint(img, soft(shift(ring, 0, 5), 3), "#000000", 60)
    paint(img, dilate(ring, OUTLINE), PAL["ink"])
    paint(img, ring, SPACE["pad_ring"])
    top_highlight(img, ring, SPACE["pad_ring_light"], 8, alpha=220)
    core, cd = mask((HI, HI))
    cd.ellipse((28, 36, 100, 100), fill=255)
    paint(img, dilate(core, 3), PAL["ink"])
    paint(img, core, color)
    d = ImageDraw.Draw(img)
    for k in range(3):
        r = 30 - k * 9
        d.arc((64 - r, 68 - r * 0.88, 64 + r, 68 + r * 0.88), 200 + k * 60, 340 + k * 60, fill=rgba(light), width=5)
    d.ellipse((58, 62, 70, 74), fill=rgba("#FFFFFF"))
    for a in range(0, 360, 60):
        x = 64 + 44 * math.cos(math.radians(a))
        y = 68 + 38 * math.sin(math.radians(a))
        d.ellipse((x - 4, y - 4, x + 4, y + 4), fill=rgba(light))
    return down(img)


def draw_satellite():
    """The satellite: a gold-foil box, two blue solar panels and a little dish on top."""
    img = new()
    for x0 in (6, 88):
        panel, pd = mask((HI, HI))
        pd.rectangle((x0, 44, x0 + 34, 96), fill=255)
        paint(img, dilate(panel, OUTLINE), PAL["ink"])
        paint(img, panel, SPACE["panel"])
        d = ImageDraw.Draw(img)
        for y in (61, 79):
            d.line((x0, y, x0 + 34, y), fill=rgba(SPACE["panel_dark"]), width=3)
        d.line((x0 + 17, 44, x0 + 17, 96), fill=rgba(SPACE["panel_dark"]), width=3)
        d.line((x0 + 3, 48, x0 + 12, 48), fill=rgba(SPACE["panel_light"]), width=3)
    d = ImageDraw.Draw(img)
    d.line((38, 70, 90, 70), fill=rgba(PAL["ink"]), width=8)
    box, bd = mask((HI, HI))
    bd.rounded_rectangle((40, 42, 88, 104), radius=8, fill=255)
    paint(img, dilate(box, OUTLINE), PAL["ink"])
    paint(img, box, SPACE["gold"])
    top_highlight(img, box, SPACE["gold_light"], 10, alpha=230)
    bottom_shade(img, box, SPACE["gold_dark"], 12, alpha=220)
    for y in (58, 76, 92):
        d.line((44, y, 84, y + 4), fill=rgba(SPACE["gold_dark"]), width=2)
    d.line((64, 42, 64, 24), fill=rgba(PAL["ink"]), width=5)
    dish, dd = mask((HI, HI))
    dd.pieslice((44, 2, 84, 40), 0, 180, fill=255)
    paint(img, dilate(dish, 3), PAL["ink"])
    paint(img, dish, "#E8ECF6")
    d.ellipse((60, 14, 68, 22), fill=rgba("#FF5A5A"))
    return down(img)


def draw_meteor():
    """Falling meteor, 48 px: a craggy brown rock in a flame halo, flying down-left."""
    size = 96
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow, gd = mask((size, size))
    gd.ellipse((10, 10, 86, 86), fill=255)
    paint(img, soft(glow, 8), SPACE["fire"], 200)
    paint(img, soft(erode(glow, 14), 6), SPACE["fire_core"], 200)
    rock, rd = mask((size, size))
    for (x0, y0, x1, y1) in ((22, 26, 70, 72), (30, 18, 66, 56), (40, 40, 76, 76)):
        rd.ellipse((x0, y0, x1, y1), fill=255)
    paint(img, dilate(rock, 4), PAL["ink"])
    paint(img, rock, SPACE["meteor"])
    top_highlight(img, rock, SPACE["meteor_light"], 12, alpha=230, blur=3)
    bottom_shade(img, rock, SPACE["meteor_dark"], 14, alpha=230, blur=3)
    d = ImageDraw.Draw(img)
    for (x, y, r) in ((40, 44, 6), (58, 58, 5)):
        d.ellipse((x - r, y - r, x + r, y + r), fill=rgba(SPACE["meteor_dark"]))
    return img.resize((48, 48), Image.LANCZOS)


def draw_space_crater():
    """A meteor's crater in the deck: torn plates round a hole into space, with stars in it."""
    img = draw_space_floor(SPACE["deck"], 61).resize((HI, HI), Image.LANCZOS)
    rim, rd = mask((HI, HI))
    rd.ellipse((10, 14, 118, 116), fill=255)
    for (x, y, r) in ((16, 40, 14), (110, 52, 13), (40, 110, 12), (96, 104, 14), (60, 12, 12)):
        rd.ellipse((x - r, y - r, x + r, y + r), fill=255)
    paint(img, dilate(rim, OUTLINE), PAL["ink"])
    paint(img, rim, SPACE["rock_dark"])
    top_highlight(img, rim, SPACE["rock_light"], 10, alpha=200)
    hole, hd = mask((HI, HI))
    hd.ellipse((24, 28, 104, 104), fill=255)
    paint(img, dilate(hole, 3), PAL["ink"])
    paint(img, hole, SPACE["hole"])
    d = ImageDraw.Draw(img)
    for (x, y, r) in ((48, 56, 2), (78, 48, 3), (62, 82, 2), (86, 76, 2), (40, 80, 1)):
        d.ellipse((x - r, y - r, x + r, y + r), fill=rgba(SPACE["hole_star"]))
    d.arc((24, 28, 104, 104), 200, 340, fill=rgba("#000000", 160), width=8)
    return down(img)


def save_space():
    save(draw_space_floor(SPACE["deck"], 61), "space_floor.png")
    save(draw_space_floor(SPACE["deck_alt"], 62), "space_floor_alt.png")
    for side in EDGE_SIDES:
        save(draw_space_edge(side), f"space_border_{side}.png")
    save(draw_post("space"), "space_border_post.png")
    save(draw_cargo_crate(), "space_brick_0.png")
    save(draw_supply_pod(), "space_brick_1.png")
    save(draw_asteroid(71, ((14, 38, 114, 116), (22, 22, 80, 92), (54, 18, 108, 86))), "space_rock_0.png")
    save(draw_asteroid(72, ((10, 46, 118, 114), (30, 26, 100, 96), (16, 34, 60, 80))), "space_rock_1.png")
    save(draw_space_crystal(), "space_crystal.png")
    save(draw_space_star(), "space_star.png")
    save(draw_teleport_pad(SPACE["pad_pink"], SPACE["pad_pink_light"]), "space_pad_0.png")
    save(draw_teleport_pad(SPACE["pad_cyan"], SPACE["pad_cyan_light"]), "space_pad_1.png")
    save(draw_satellite(), "space_satellite.png")
    save(draw_meteor(), "space_meteor.png")
    save(draw_space_crater(), "space_crater.png")


def build_space_preview():
    """A Space arena as the game lays it out: pads, the satellite's lane, a crater and a warned meteor."""
    cols, rows = 13, 11
    img = Image.new("RGBA", (cols * CELL, rows * CELL))
    t = {n: Image.open(OUT / f"{n}.png").convert("RGBA") for n in (
        "space_floor", "space_floor_alt", "space_brick_0", "space_brick_1", "space_rock_0", "space_rock_1",
        "space_crystal", "space_pad_0", "space_pad_1", "space_satellite", "space_meteor", "space_crater",
        *(f"space_border_{s}" for s in EDGE_SIDES))}
    star = Image.open(OUT / "space_star.png").convert("RGBA").crop((4 * CELL, 0, 5 * CELL, CELL))
    player = Image.open(OUT / "player_red.png").convert("RGBA").crop((0, 0, CELL, CELL))
    layout = ["#############",
              "#...BC..CB..#",
              "#.R.C...B.R.#",
              "#.CP.B.C.QC.#",
              "#.R.B...T.R.#",
              "#.B.C...B.X.#",
              "#.A.B...B.A.#",
              "#.CQ.B.C.PC.#",
              "#.R.T...B.R.#",
              "#...CB.BC...#",
              "#############"]
    tiles = {"B": "space_brick_0", "C": "space_brick_1", "R": "space_rock_0", "A": "space_rock_1",
             "T": "space_crystal", "P": "space_pad_0", "Q": "space_pad_1", "X": "space_crater"}
    for y, line in enumerate(layout):
        for x, ch in enumerate(line):
            at = (x * CELL, y * CELL)
            img.alpha_composite(t["space_floor"] if (x + y) % 2 == 0 else t["space_floor_alt"], at)
            if ch == "#":
                img.alpha_composite(t[f"space_border_{edge_side(x, y, cols, rows)}"], at)
            elif ch in tiles:
                img.alpha_composite(t[tiles[ch]], at)
                if ch == "T":
                    img.alpha_composite(star, at)
    d = ImageDraw.Draw(img)
    for y in range(1, rows - 1):
        for k in (0.25, 0.75):
            cy = int((y + k) * CELL)
            d.ellipse((6 * CELL + 29, cy - 3, 6 * CELL + 35, cy + 3), fill=rgba("#FFD93D", 120))
    img.alpha_composite(t["space_satellite"], (6 * CELL, 3 * CELL - 10))
    tx, ty = 3 * CELL + 32, 5 * CELL + 32
    d.ellipse((tx - 26, ty - 26, tx + 26, ty + 26), outline=rgba("#FF4D26"), width=4)
    d.line((tx - 14, ty, tx + 14, ty), fill=rgba("#FF4D26"), width=4)
    d.line((tx, ty - 14, tx, ty + 14), fill=rgba("#FF4D26"), width=4)
    img.alpha_composite(t["space_meteor"], (tx + 40, ty - 110))
    img.alpha_composite(player, (1 * CELL, 1 * CELL))
    shown = img.crop((0, CELL // 2, cols * CELL, rows * CELL - CELL // 2))
    return frame_arena(shown, Image.open(OUT / "space_border_post.png").convert("RGBA")).convert("RGB")


def copy_assets():
    OUT.mkdir(parents=True, exist_ok=True)


# Explosion pieces: rotating a piece CCW by 90 deg maps its open sides L->D->R->U->L.
_CCW = {"L": "D", "D": "R", "R": "U", "U": "L"}
_STEP = {"L": (-1, 0), "R": (1, 0), "U": (0, -1), "D": (0, 1)}


def exp_piece(sheet, row, frame, rot=0):
    tile = sheet.crop((frame * CELL, row * CELL, frame * CELL + CELL, row * CELL + CELL))
    return tile.rotate(rot, expand=False) if rot else tile


def exp_pick(sides):
    """Sheet row and CCW rotation (deg) for a cell whose flame links to `sides`."""
    want = set(sides)
    for row, base in EXP_OPEN.items():
        cur = set(base)
        for rot in (0, 90, 180, 270):
            if cur == want:
                return row, rot
            cur = {_CCW[s] for s in cur}
    raise ValueError(sides)


def blast_links(blasts):
    """{cell: set of linked sides} for a list of (cx, cy, range) blasts."""
    links = {}
    for (cx, cy, rng) in blasts:
        links.setdefault((cx, cy), set())
        for side, (dx, dy) in _STEP.items():
            back = {"L": "R", "R": "L", "U": "D", "D": "U"}[side]
            prev = (cx, cy)
            for i in range(1, rng + 1):
                cell = (cx + dx * i, cy + dy * i)
                links[prev].add(side)
                links.setdefault(cell, set()).add(back)
                prev = cell
    return links


def edge_side(x, y, cols, rows):
    """Which rim tile a border cell gets; the game's arena.gd picks the same way."""
    vertical = "top" if y == 0 else "bottom" if y == rows - 1 else ""
    horizontal = "left" if x == 0 else "right" if x == cols - 1 else ""
    return "_".join(part for part in (vertical, horizontal) if part)


RIM_SHADOW_TOP = 22   # arena.gd: RIM_SHADOW_TOP
RIM_SHADOW_SIDE = 10  # arena.gd: RIM_SHADOW_SIDE
RIM_SHADOW = (26, 31, 51, 107)  # arena.gd: RIM_SHADOW_COLOR


def rim_shadow(cols, rows):
    """The soft shadow the rim casts on the floor, as one arena-sized layer."""
    w, h = cols * CELL, rows * CELL
    alpha = Image.new("L", (w, h), 0)
    px = alpha.load()
    for y in range(CELL, h - CELL):
        for x in range(CELL, w - CELL):
            top = max(0.0, 1 - (y - CELL) / RIM_SHADOW_TOP)
            side = max(0.0, 1 - min(x - CELL, w - CELL - 1 - x) / RIM_SHADOW_SIDE)
            px[x, y] = int(RIM_SHADOW[3] * min(1.0, top + side))
    layer = Image.new("RGBA", (w, h), RIM_SHADOW[:3] + (255,))
    layer.putalpha(alpha)
    return layer


def build_arena():
    cols, rows = 13, 11
    img = Image.new("RGBA", (cols * CELL, rows * CELL))
    names = ("floor", "floor_alt", "wall", *(f"border_{side}" for side in EDGE_SIDES), "brick", "bomb", "powerup_bomb",
             "powerup_flame", "powerup_speed", "powerup_glove", "powerup_skate",
             "powerup_blowgun", "powerup_mine", "powerup_hammer", "dart",
             "blowgun_held", "mine_marker", "skateboard_ride", "banana_tree",
             "banana_tree_empty", "rock", "player_dead", "bomb_spark")
    t = {n: Image.open(OUT / f"{n}.png").convert("RGBA") for n in names}
    sheet = Image.open(OUT / "explosion.png").convert("RGBA")
    stars = Image.open(OUT / "confused_stars.png").convert("RGBA")
    swing = Image.open(OUT / "hammer_swing.png").convert("RGBA")
    water = {k: Image.open(OUT / f"water_{k}.png").convert("RGBA") for k in ("h", "v", "corner")}
    players = {c: Image.open(OUT / f"player_{c}.png").convert("RGBA") for c in PLAYERS}

    links = blast_links([(3, 5, 2)])
    opp = {"L": "R", "R": "L", "U": "D", "D": "U"}

    def chain(*cells):
        for a, b in zip(cells, cells[1:]):
            side = {(1, 0): "R", (-1, 0): "L", (0, 1): "D", (0, -1): "U"}[(b[0] - a[0], b[1] - a[1])]
            links.setdefault(a, set()).add(side)
            links.setdefault(b, set()).add(opp[side])

    chain((6, 9), (7, 9), (8, 9))     # T against the bottom border
    chain((7, 8), (7, 9))
    chain((4, 1), (5, 1), (5, 2))     # corner against the top border
    links[(1, 7)] = set()             # solo against the left border
    forced_bricks = {(6, 1), (1, 6), (1, 8), (2, 7)}

    # river loop (clockwise): cell -> (tile, CCW rotation in degrees)
    river = {(7, 3): ("corner", 90), (8, 3): ("h", 0), (9, 3): ("corner", 0),
             (9, 4): ("v", 0), (9, 5): ("v", 0), (9, 6): ("v", 0), (9, 7): ("corner", -90),
             (8, 7): ("h", 180), (7, 7): ("corner", 180),
             (7, 6): ("v", 180), (7, 5): ("v", 180), (7, 4): ("v", 180)}
    items = {(9, 1): "powerup_flame", (11, 3): "powerup_speed", (1, 3): "powerup_bomb",
             (11, 5): "powerup_glove", (11, 7): "powerup_skate", (7, 1): "powerup_blowgun",
             (9, 9): "powerup_mine", (5, 7): "powerup_hammer", (8, 5): "dart"}
    special = {(6, 2): "rock", (10, 8): "rock", (10, 2): "banana_tree", (4, 8): "banana_tree_empty"}
    reserved = set(links) | set(items) | set(river) | forced_bricks | {(3, 9), (4, 9)}
    rim = rim_shadow(cols, rows)

    def put(im, cx, cy, dx=0, dy=0):
        img.alpha_composite(im, (cx * CELL + dx, cy * CELL + dy))

    def frame(sheet_img, i, w=CELL, h=CELL):
        return sheet_img.crop((i * w, 0, i * w + w, h))

    rnd = random.Random(5)
    for y in range(rows):
        for x in range(cols):
            put(t["floor"] if (x + y) % 2 == 0 else t["floor_alt"], x, y)
            img.alpha_composite(rim, (x * CELL, y * CELL), (x * CELL, y * CELL, (x + 1) * CELL, (y + 1) * CELL))
            if (x, y) in river:
                kind, rot = river[(x, y)]
                tile = frame(water[kind], 0)
                put(tile.rotate(rot) if rot else tile, x, y)
            elif x in (0, cols - 1) or y in (0, rows - 1):
                put(t[f"border_{edge_side(x, y, cols, rows)}"], x, y)
            elif (x, y) in special:
                put(t[special[(x, y)]], x, y)
            elif x % 2 == 0 and y % 2 == 0:
                put(t["wall"], x, y)
            else:
                safe = (x + y <= 2) or (x + (rows - 1 - y) <= 3) or ((cols - 1 - x) + y <= 3) or \
                       ((cols - 1 - x) + (rows - 1 - y) <= 3)
                if (x, y) in forced_bricks or (not safe and (x, y) not in reserved and rnd.random() < 0.55):
                    put(t["brick"], x, y)

    put(t["mine_marker"], 4, 9)
    put(t["bomb"], 3, 9)
    for (x, y), name in items.items():
        put(t[name], x, y)
    put(t["skateboard_ride"], 1, 1, 0, 53)
    put(frame(players["red"], 0), 1, 1)
    put(frame(players["blue"], 3), 11, 1)
    put(frame(stars, 1, 48, 48), 11, 1, 8, -22)
    put(frame(players["green"], 0), 1, 9)
    put(t["blowgun_held"], 1, 9, 10, 42)
    put(frame(players["yellow"], 1), 11, 9)
    put(frame(swing, 2), 11, 9, 34, 0)
    f = 2   # peak frame
    for (x, y), sides in links.items():
        row, rot = exp_pick(sides)
        put(exp_piece(sheet, row, f, rot), x, y)
    # The game shows only half of the top and bottom rows, framed like arena_frame.gd does.
    shown = img.crop((0, CELL // 2, cols * CELL, rows * CELL - CELL // 2))
    return frame_arena(shown, Image.open(OUT / "border_post.png").convert("RGBA")).convert("RGB")


FRAME_OUTLINE = 3   # arena_frame.gd: OUTLINE
FRAME_POST_OUT = 4  # arena_frame.gd: POST_OUT


def frame_arena(shown, post, pad=24):
    w, h = shown.size
    out = Image.new("RGBA", (w + 2 * pad, h + 2 * pad), rgba("#4F6B4F"))
    shadow, sd = mask(out.size)
    sd.rectangle((pad, pad + 6, pad + w, pad + h + 6), fill=255)
    paint(out, soft(shadow, 8), "#000000", 110)
    o = FRAME_OUTLINE
    ImageDraw.Draw(out).rectangle((pad - o, pad - o, pad + w + o - 1, pad + h + o - 1), fill=rgba(PAL["ink"]))
    out.alpha_composite(shown, (pad, pad))
    left, top = pad - FRAME_POST_OUT, pad - FRAME_POST_OUT
    right, bottom = pad + w + FRAME_POST_OUT - POST_W, pad + h + FRAME_POST_OUT - POST_H
    for x, y in ((left, top), (right, top), (left, bottom), (right, bottom)):
        out.alpha_composite(post, (x, y))
    return out


def build_previews():
    names = ["floor", "floor_alt", "wall", "border_left", "brick", "bomb", "bomb_spark",
             "player_red", "player_blue", "player_green", "player_yellow", "player_dead",
             "player_red_bot_easy", "player_blue_bot_normal", "player_green_bot_hard",
             "powerup_bomb", "powerup_flame", "powerup_speed", "powerup_glove", "powerup_skate",
             "powerup_blowgun", "powerup_mine", "powerup_hammer", "powerup_pineapple", "pineapple",
             "pineapple_target", "dart", "blowgun_held", "mine_marker", "skateboard_ride", "banana_tree", "banana_tree_empty", "rock",
             "water_h", "water_v", "water_corner", "confused_stars", "hammer_swing",
             "explosion", "app_icon", "logo"]
    files = [str(OUT / f"{n}.png") for n in names]
    try:
        subprocess.run(["magick", "montage", "-label", "%t", "-pointsize", "14", *files,
                        "-background", "#7F7F7F", "-geometry", "+12+12", "-tile", "6x", str(ART / "preview_contact.png")], check=True)
    except (FileNotFoundError, subprocess.CalledProcessError) as e:
        print("contact sheet skipped:", e)
    build_arena().save(ART / "preview_arena.png")
    build_pirate_preview().save(ART / "preview_pirate.png")
    build_zoo_preview().save(ART / "preview_zoo.png")
    build_reef_preview().save(ART / "preview_reef.png")
    build_space_preview().save(ART / "preview_space.png")


def main():
    copy_assets()
    save(draw_floor(PAL["grass"], 1), "floor.png")
    save(draw_floor(PAL["grass_alt"], 2), "floor_alt.png")
    save(draw_wall(), "wall.png")
    for side in EDGE_SIDES:
        save(draw_edge(side, "stone"), f"border_{side}.png")
    save(draw_post("stone"), "border_post.png")
    save(draw_brick(), "brick.png")
    save(draw_stone_block(), "stone_block.png")
    save(draw_bomb(), "bomb.png")
    save(down(draw_spark(48, 24, 24, 22), (24, 24)), "bomb_spark.png")
    for c in PLAYERS:
        save(draw_player_sheet(c), f"player_{c}.png")
        save(draw_portrait(c), f"portrait_{c}.png")
        for level in BOT_LEVELS:
            save(draw_player_sheet(c, level), f"player_{c}_bot_{level}.png")
            save(draw_portrait(c, level), f"portrait_{c}_bot_{level}.png")
    save(draw_dead(), "player_dead.png")
    save(draw_powerup_bomb(), "powerup_bomb.png")
    save(draw_powerup_flame(), "powerup_flame.png")
    save(draw_powerup_speed(), "powerup_speed.png")
    save(draw_powerup_glove(), "powerup_glove.png")
    save(draw_powerup_skate(), "powerup_skate.png")
    save(draw_explosion_sheet(), "explosion.png")
    save(draw_powerup_blowgun(), "powerup_blowgun.png")
    save(draw_powerup_mine(), "powerup_mine.png")
    save(draw_powerup_hammer(), "powerup_hammer.png")
    save(draw_dart(), "dart.png")
    save(draw_blowgun_held(), "blowgun_held.png")
    save(draw_confused_stars(), "confused_stars.png")
    save(draw_mine_marker(), "mine_marker.png")
    save(draw_hammer_swing(), "hammer_swing.png")
    save(draw_powerup_pineapple(), "powerup_pineapple.png")
    save(draw_pineapple(), "pineapple.png")
    save(draw_pineapple_target(), "pineapple_target.png")
    save(draw_skateboard_ride(), "skateboard_ride.png")
    save(draw_banana_tree(True), "banana_tree.png")
    save(draw_banana_tree(False), "banana_tree_empty.png")
    save(draw_banana_tree(False, base=True), "banana_tree_base.png")
    save(draw_banana_tree_fruit(), "banana_tree_fruit.png")
    save(draw_rock(), "rock.png")
    save(draw_snow_floor(XMAS["snow"], 11), "xmas_floor.png")
    save(draw_snow_floor(XMAS["snow_alt"], 12), "xmas_floor_alt.png")
    save(draw_ice_floor(XMAS["pond"], 13), "xmas_ice.png")
    save(draw_ice_floor(XMAS["pond_alt"], 14), "xmas_ice_alt.png")
    save(draw_ice_wall(), "xmas_border.png")
    for side in EDGE_SIDES:
        save(draw_edge(side, "ice"), f"xmas_border_{side}.png")
    save(draw_post("ice"), "xmas_border_post.png")
    save(draw_ice_block(), "xmas_ice_block.png")
    for index, (body_key, ribbon_key) in enumerate(GIFTS):
        save(draw_gift(body_key, ribbon_key), f"xmas_brick_{index}.png")
    save(draw_fir_rock(), "xmas_rock_0.png")
    save(draw_snowman(), "xmas_rock_1.png")
    save(draw_xmas_tree(), "xmas_tree_base.png")
    save(draw_xmas_tree_fruit(), "xmas_tree_fruit.png")
    save_pirate()
    save_zoo()
    save_reef()
    save_space()
    save(draw_water("h"), "water_h.png")
    save(draw_water("v"), "water_v.png")
    save(draw_water("c"), "water_corner.png")
    save(draw_logo(), "logo.png")
    save(draw_ui_gear(), "ui_gear.png")
    save(draw_menu_background(), "menu_background.png")
    bg, fg = draw_icon_layers()
    icon = draw_app_icon(bg, fg)
    save(icon, "app_icon.png")
    icon.save(ROOT / "game" / "icon.png", optimize=True)
    save_adaptive_icons(bg, fg)
    bg, fg = draw_icon_layers(dev=True)
    draw_app_icon(bg, fg).save(ROOT / "game" / "icon_dev.png", optimize=True)
    save_adaptive_icons(bg, fg, "_dev")
    if "--no-preview" not in sys.argv:
        build_previews()
    print("done:", OUT)


if __name__ == "__main__":
    main()
