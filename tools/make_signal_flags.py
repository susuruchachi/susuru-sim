#!/usr/bin/env python3
"""国際信号旗の絵 (assets/flags/signals.png) を作る。 python3 tools/make_signal_flags.py

図柄は国際信号書 (INTERCO) のとおり: 文字旗 26、数字旗 10、回答旗 1、代表旗 3。
8 列 x 5 行、1 枠 256x144。まわり 8 は空け (縮小したときに隣の旗が混ざらないように)、文字旗は 160x128、
三角・台形の旗は 240x128。左が竿側。
透明な所の色も旗の色で埋める (縮小したときに縁が黒くならないように)。
"""
from pathlib import Path
from PIL import Image, ImageDraw

W, H, LW, PW, G, K = 256, 128, 160, 240, 8, 4
R, B, Y, WH, BK = (200, 16, 38), (10, 62, 158), (255, 209, 0), (248, 248, 246), (22, 22, 24)
ORDER = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789=!@#"  # = 回答旗、! @ # 第 1〜3 代表旗


def letter(c, d, w, h):
    def r(x0, y0, x1, y1, col):
        d.rectangle([x0 * w, y0 * h, x1 * w - 1, y1 * h - 1], fill=col)

    def p(pts, col):
        d.polygon([(x * w, y * h) for x, y in pts], fill=col)

    def vs(*cols):
        for i, col in enumerate(cols):
            r(i / len(cols), 0, (i + 1) / len(cols), 1, col)

    def hs(*cols):
        for i, col in enumerate(cols):
            r(0, i / len(cols), 1, (i + 1) / len(cols), col)

    def disc(cx, cy, rad, col):  # rad は高さに対する割合
        d.ellipse([cx * w - rad * h, cy * h - rad * h, cx * w + rad * h, cy * h + rad * h], fill=col)

    def saltire(col, t):
        for a, b in [((0, 0), (w, h)), ((0, h), (w, 0))]:
            d.line([a, b], fill=col, width=int(t * h))

    if c == "A": vs(WH, B)
    elif c == "B": vs(R)
    elif c == "C": hs(B, WH, R, WH, B)
    elif c == "D": hs(Y, B, B, B, Y)
    elif c == "E": hs(B, R)
    elif c == "F": vs(WH); p([(.5, 0), (1, .5), (.5, 1), (0, .5)], R)
    elif c == "G": vs(Y, B, Y, B, Y, B)
    elif c == "H": vs(WH, R)
    elif c == "I": vs(Y); disc(.5, .5, .27, BK)
    elif c == "J": hs(B, WH, B)
    elif c == "K": vs(Y, B)
    elif c == "L": vs(Y); r(.5, 0, 1, .5, BK); r(0, .5, .5, 1, BK)
    elif c == "M": vs(B); saltire(WH, .19)
    elif c == "N":
        for i in range(4):
            for j in range(4):
                r(i / 4, j / 4, (i + 1) / 4, (j + 1) / 4, WH if (i + j) % 2 else B)
    elif c == "O": vs(R); p([(0, 0), (1, 1), (0, 1)], Y)
    elif c == "P": vs(B); r(.3, .3, .7, .7, WH)
    elif c == "Q": vs(Y)
    elif c == "R": vs(R); r(.4, 0, .6, 1, Y); r(0, .39, 1, .61, Y)
    elif c == "S": vs(WH); r(.3, .3, .7, .7, B)
    elif c == "T": vs(R, WH, B)
    elif c == "U": vs(R); r(.5, 0, 1, .5, WH); r(0, .5, .5, 1, WH)
    elif c == "V": vs(WH); saltire(R, .19)
    elif c == "W": vs(B); r(.2, .2, .8, .8, WH); r(.4, .4, .6, .6, R)
    elif c == "X": vs(WH); r(.4, 0, .6, 1, B); r(0, .39, 1, .61, B)
    elif c == "Y":
        vs(Y)
        for i in range(1, 10, 2):  # 左上から右下へ 10 本: 黄・赤・…・赤
            a, b = i / 5, (i + 1) / 5
            p([(a, 0), (b, 0), (0, b), (0, a)], R)
    elif c == "Z":
        vs(Y); p([(0, 0), (.5, .5), (0, 1)], BK); p([(0, 1), (.5, .5), (1, 1)], R); p([(1, 0), (.5, .5), (1, 1)], B)
    elif c == "0": vs(Y, R, Y)
    elif c == "1": vs(WH); disc(.27, .5, .22, R)
    elif c == "2": vs(B); disc(.27, .5, .22, WH)
    elif c == "3": vs(R, WH, B)
    elif c == "4": vs(R); r(.25, 0, .36, 1, WH); r(0, .4, 1, .6, WH)
    elif c == "5": vs(Y, B)
    elif c == "6": hs(BK, WH)
    elif c == "7": hs(Y, R)
    elif c == "8": vs(WH); r(.25, 0, .36, 1, R); r(0, .4, 1, .6, R)
    elif c == "9": vs(WH); r(.45, 0, 1, .5, BK); r(0, .5, .45, 1, R); r(.45, .5, 1, 1, Y)
    elif c == "=": vs(R, WH, R, WH, R)
    elif c == "!": vs(B); p([(0, .2), (.72, .5), (0, .8)], Y)
    elif c == "@": vs(B, WH)
    elif c == "#": vs(WH); r(0, .36, 1, .64, BK)


def shape(c, d, w, h):
    if c in "AB":
        pts = [(0, 0), (1, 0), (.75, .5), (1, 1), (0, 1)]
    elif c.isalpha():
        pts = [(0, 0), (1, 0), (1, 1), (0, 1)]
    elif c in "!@#":
        pts = [(0, 0), (1, .5), (0, 1)]
    else:
        pts = [(0, 0), (1, .33), (1, .67), (0, 1)]
    d.polygon([(x * w, y * h) for x, y in pts], fill=255)


out = Image.new("RGBA", (W * 8, (H + 2 * G) * 5), (0, 0, 0, 0))
for i, ch in enumerate(ORDER):
    w = LW if ch.isalpha() else PW
    im = Image.new("RGB", (w * K, H * K))
    letter(ch, ImageDraw.Draw(im), w * K, H * K)
    a = Image.new("L", im.size, 0)
    shape(ch, ImageDraw.Draw(a), *im.size)
    im = im.resize((w, H), Image.LANCZOS)
    im.putalpha(a.resize((w, H), Image.LANCZOS))
    out.paste(im, (i % 8 * W + G, i // 8 * (H + 2 * G) + G))
dst = Path(__file__).resolve().parent.parent / "assets/flags/signals.png"
out.save(dst)
