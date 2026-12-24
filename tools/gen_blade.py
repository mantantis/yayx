# SPDX-License-Identifier: GPL-3.0-or-later
"""Builds src/assets/blade.z and digits.z for the `mohawk-ii` theme (needs numpy and Pillow).

Usage: python3 tools/gen_blade.py src/assets
Each pixel is a palette index 1 + light*8 + (coverage-1), light 0..30, coverage 1..8, 0 = empty. The program assigns the
colors. Stored column by column, because the renderer composes columns. blade.z holds the full blade and its outline in
384x385, then both in 208x210; digits.z holds "0123456789/" in 80x105 each."""
import re, sys, zlib
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
AL = np.array([0, .06, .13, .22, .34, .48, .65, .82, 1.0])
SS = 6
BAY = np.array(((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))) / 16 - .47
LAMBDA = ("M128,12 Q110,50 93,86 L114,104 L88,96 C67,140 44,186 14,244 Q48,220 84,206 L128,132 L172,206 "
             "Q208,220 242,244 C230,221 221,203 212,186 L182,168 L206,174 C178,118 152,64 128,12 Z")
GLYPHS = {
    "0": "20 50 72 79 5B 2B 09 02 20", "1": "13 40 4B|1B 7B", "2": "02 20 50 72 74 0B 7B", "3": "00 70 34 54 76 79 5B 2B 09",
    "4": "5B 50 08 78", "5": "70 00 05 55 77 79 5B 2B 09", "6": "60 20 02 09 2B 5B 79 77 55 05", "7": "00 70 2B",
    "8": "20 50 72 73 55 25 03 02 20|25 07 09 2B 5B 79 77 55", "9": "76 26 04 02 20 50 72 79 5B 1B", "/": "70 0B",
}


def form():
    tok = re.findall(r"[MLQCZ]|-?\d+(?:\.\d+)?", LAMBDA); pts = []; i = 0; cmd = ""
    while i < len(tok):
        if tok[i].isalpha(): cmd = tok[i]; i += 1; continue
        k = {"M": 1, "L": 1, "Q": 2, "C": 3}[cmd]; c = [(float(tok[i + 2 * j]), float(tok[i + 2 * j + 1])) for j in range(k)]; i += 2 * k
        if k == 1: pts += c; continue
        c = [pts[-1], *c]
        for s in range(1, 41):
            q = c
            while len(q) > 1: q = [(a[0] + (b[0] - a[0]) * s / 40, a[1] + (b[1] - a[1]) * s / 40) for a, b in zip(q, q[1:])]
            pts.append(q[0])
    return pts


def index(light, alpha):
    """Light and coverage to palette indices, with ordered dithering."""
    h, w = light.shape; d = np.tile(BAY, (h // 4 + 1, w // 4 + 1))[:h, :w]
    L = np.clip(np.round(light * 29 + 1 + d * .9), 1, 30).astype(int)
    A = np.searchsorted((AL[1:] + AL[:-1]) / 2, np.clip(alpha, 0, 1) + d * .05)
    A = np.where(alpha >= .995, 8, np.where(alpha <= .02, 0, np.clip(A, 0, 8)))
    return np.where(A > 0, 1 + L * 8 + A - 1, 0).astype(np.uint8)


def runter(img, w, h): return np.asarray(img.resize((w, h), Image.Resampling.BOX), float) / 255


def klinge(w, h):
    W, H = w * SS, h * SS; pt = [((x - 8) * W / 240, (y - 8) * H / 240) for x, y in form()]
    full = Image.new("L", (W, H)); ImageDraw.Draw(full).polygon(pt, fill=255)
    def rand(px):   # inner rim
        im = Image.new("L", (W, H)); ImageDraw.Draw(im).line(pt + pt[:2], fill=255, width=round(px * 2 * SS), joint="curve")
        return Image.fromarray(np.minimum(np.asarray(im), np.asarray(full)))
    cov, rim = runter(full, w, h), runter(rand(1.25 if w > 300 else 1.0), w, h)
    glow = np.asarray(rand(1.25).filter(ImageFilter.GaussianBlur(SS * w / 60)).resize((w, h), Image.Resampling.BOX), float) / 255 * cov
    y, x = np.mgrid[0:h, 0:w]; u, v = (x + .5) / w, (y + .5) / h
    left = 1 / (1 + np.exp((u - .5) * w * 1.6))
    # fine parallel lines of light, like etched steel
    per = 6.0 if w > 300 else 5.0
    etch = np.clip(1.25 - np.abs(((x * .55 + y) % per) - per / 2) * 1.0, 0, 1)
    hell = left * (.95 - .62 * v) + (1 - left) * (.50 - .30 * v)
    deck = left * (.60 - .34 * v + .30 * etch * (1 - .5 * v)) + (1 - left) * (.34 - .12 * v + .17 * etch)
    grat = np.exp(-((u - .5) * w / .9) ** 2) * np.clip((.53 - v) * 20, 0, 1)
    k = np.maximum(rim, grat)
    light = np.clip(hell * (1 - k) + k * (left * (1.02 - .50 * v) + (1 - left) * (.72 - .34 * v) + .2 * grat), 0, 1)
    alpha = np.maximum(cov * np.clip(deck + glow * .35, 0, 1), np.maximum(rim * (.62 + .38 * left), grat * cov))
    g = np.searchsorted((AL[1:] + AL[:-1]) / 2, np.maximum(rim * .95, cov * .10)); g = np.clip(g, 0, 8)
    return index(light, alpha), np.where(g > 0, g, 0).astype(np.uint8)   # ghost outline: light 0


def zeichen(ch, w=80, h=105):
    im = Image.new("L", (w * SS, h * SS)); d = ImageDraw.Draw(im); r = 1.15 * SS
    for zug in GLYPHS[ch].split("|"):
        p = [((int(a[0], 16) * 8 + 4) * SS, (int(a[1], 16) * 8.75 + 4.4) * SS) for a in zug.split()]
        d.line(p, fill=255, width=round(r * 2), joint="curve")
        for x, y in p: d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    a = runter(im, w, h)
    return np.clip(np.round(a * 8), 0, 8).astype(np.uint8)      # coverage 0..8 only


raw = b"".join(a.T.tobytes() for w, h in ((384, 385), (208, 210)) for a in klinge(w, h))
open(f"{sys.argv[1]}/blade.z", "wb").write(zlib.compress(raw, 9))
open(f"{sys.argv[1]}/digits.z", "wb").write(zlib.compress(b"".join(zeichen(c).T.tobytes() for c in "0123456789/"), 9))
