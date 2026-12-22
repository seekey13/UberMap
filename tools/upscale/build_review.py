"""
UberMap - the AI upscale review page.

    tools/upscale/.venv/Scripts/python -I tools/upscale/build_review.py
        [--src G:/test] [--ai G:/test/ai_2048] [--out tools/upscale/build/review]
        [--triage tools/upscale/build/triage.json] [--every-map] [--jobs N]

Pairs each of the game's maps in --src (<zone>_<map>.png, as tools/vector/dump.lua
writes them) with its AI upscale in --ai, measures how far the upscale strays
from the game's map, and writes <out>/index.html from review.html.  The page
loads the images where they lie, by file:// URL, so nothing is copied; run this
again to pick up upscales that arrived since.  A map with no upscale yet is
listed as waiting, and the page still tries to load one when it is opened.

When triage.py has run (its --triage file exists), the page lists one row per
distinct picture rather than per game map: copies of one picture (dupes.json)
fold into the key that stands for them, and the image shown is the upscale
triage kept for it (rescaled into place when it needed it, perhaps a copy's or
the Grok Bot's), with triage's measures and verdict.  The page then opens on
the pictures that failed the automated checks, or, when redos have come in for
upscales the review turned down (rejected.json, which triage reads), on those.

A verdict on the page holds for the upscale it was given on (the source file
triage kept, before any rescaling).  When a picture shows another upscale, the
page files the old verdict, notes and marks under "Earlier upscales" and lists
the picture to review again.

The page lists only the pictures a warp lands on (the sheets of
lib/zonemaps.lua, read by warps.py); --every-map lists every picture.  "In
UberMap" means a picture one of those sheets is drawn from.
tools/upscale/installed.json, which install.py keeps, says which upscales are
in the addon and whether Grok has redone one since.

The measures, at the game map's own size (the upscale reduced to it by box
averaging, both lightly blurred so dither and block noise do not count):

  de_mean, de_p95   colour difference (CIE76 delta E) over the map's opaque part
  worst             the 32 px grid cell with the largest mean delta E: where the
                    upscale most changed the drawing (a lost label, an invented
                    path), as the game's ruler names it
  shift             the whole upscale's offset from the game map, in game px, by
                    phase correlation: what would slide the grid off the art
  local             the largest offset of any 128 px tile: a warp or a moved
                    feature that the whole-map figure averages away
  grid_err          how far the worst of the ruler's lines lies from its place,
                    in 2048 px (align.py finds each line; it can put them back)
  tex_corr,         whether the parchment kept its own mottling and creases:
  tex_energy        the correlation and strength of the paper's mid-scale
                    texture against the game's, over the plain paper, once the
                    upscale is aligned (in memory) so a shift does not count

They are kept in <out>/metrics.json against each pair's size and time, so a
rebuild only measures what changed.  Needs Pillow and NumPy.

measure(..., grid=False) is for a picture with no ruler grid, such as the sea
route charts (46_0, 58_0, 59_0): the ruler's checks are left out, and a grid
Grok draws across it anyway fails as 'lines' (added_lines).  check.py and
redo.py take it as --no-grid; the page always measures with the grid.
"""

import argparse
import json
import math
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import align as AL                              # noqa: E402  (where the ruler's lines lie)
import dupes as D                               # noqa: E402
import warps as W                               # noqa: E402
from native import NATIVE_DB                   # noqa: E402  (native 2048, or enlarged)

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent                      # the addon's folder
KEY = re.compile(r'^(-?\d+)_(\d+)$')


# ---- names ---------------------------------------------------------------------

def zone_names():
    """Zone id -> name.  lib/zonemaps.lua's labels first (they keep the
    apostrophes), then the ventures addon's table, which has every zone."""
    names = {}
    v = ROOT.parent / 'ventures' / 'data' / 'zones.lua'
    if v.exists():
        for zid, nm in re.findall(r'\[(-?\d+)\]\s*=\s*"([^"]*)"', v.read_text(encoding='utf-8')):
            names[int(zid)] = nm
    zm = (ROOT / 'lib' / 'zonemaps.lua').read_text(encoding='utf-8')
    own = {}
    for label, zid in re.findall(r'\["([^"]+)"\]\s*=\s*\{\s*id\s*=\s*(\d+)', zm):
        own.setdefault(int(zid), []).append(label)
    for zid, nm in re.findall(r"zone\s*=\s*(\d+)\s*,\s*map\s*=\s*\d+\s*,\s*name\s*=\s*'([^']+)'", zm):
        own.setdefault(int(zid), [nm])
    for zid, labels in own.items():
        names[zid] = labels[0] if len(labels) == 1 else ' / '.join(labels)
    return names


# ---- measures ------------------------------------------------------------------

_M = np.array([[0.4124564, 0.3575761, 0.1804375],
               [0.2126729, 0.7151522, 0.0721750],
               [0.0193339, 0.1191920, 0.9503041]])
_WHITE = np.array([0.95047, 1.0, 1.08883])


def lab(rgb):
    """sRGB, 0-255, to CIE L*a*b*."""
    c = rgb / 255.0
    c = np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    xyz = (c @ _M.T) / _WHITE
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])], -1)


def phase_shift(a, b):
    """How far b's content sits from a's, (dx, dy) in px, and the correlation
    peak's height (near 1 for a clean match, near 0 for none)."""
    h, w = a.shape
    win = np.outer(np.hanning(h), np.hanning(w))
    A = np.fft.fft2((a - a.mean()) * win)
    B = np.fft.fft2((b - b.mean()) * win)
    R = A * np.conj(B)
    R /= np.abs(R) + 1e-9
    r = np.fft.ifft2(R).real
    py, px = np.unravel_index(np.argmax(r), r.shape)

    def sub(m, c, p):           # parabola through the peak and its neighbours
        return 0.0 if abs(2 * c - m - p) < 1e-12 else 0.5 * (m - p) / (m - 2 * c + p)

    c = r[py, px]
    dx = px + sub(r[py, (px - 1) % w], c, r[py, (px + 1) % w])
    dy = py + sub(r[(py - 1) % h, px], c, r[(py + 1) % h, px])
    dx = dx - w if dx > w / 2 else dx
    dy = dy - h if dy > h / 2 else dy
    return -dx, -dy, float(c)


def cell_name(x, y, k):
    """The game ruler's cell (A-O across, 1-15 down) at x, y in px of a map
    k times the 512 layout: a 16 px border, then 32 px cells."""
    c, r = int((x / k - 16) // 32), int((y / k - 16) // 32)
    return None if c < 0 or r < 0 or c > 14 or r > 14 else f'{chr(65 + c)}-{r + 1}'


MEASURES = 5                                 # bump when measure() changes, to measure everything again
GRID = [16 + 32 * i for i in range(16)]     # the ruler's lines, in 512-map px: 1 px wide


def blur(a, s):
    """Gaussian blur of a 2-D float array, sigma s px."""
    r = max(1, int(3 * s))
    x = np.arange(-r, r + 1)
    k = np.exp(-x * x / (2 * s * s))
    k /= k.sum()
    a = np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, mode='edge'), k, 'valid'), 0, a)
    return np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, mode='edge'), k, 'valid'), 1, a)


def grid_check(gs, ga, missing=None):
    """Is the ruler still there?  gs, ga: the game map and the upscale in grey
    at 1024 (the game's 1 px lines 2 px wide).  For each line, in each cell
    length where the game map shows it, the upscale keeps it if a line at
    least a third as dark lies within 2 game px of the same place.  Returns
    the share of lengths kept, the lines lost (kept on under 40% of their
    lengths, as 'x96'/'y240' in 512-map px), and the median offset.  A list
    passed as missing gets (axis, line, cell) for each length not kept."""
    lost, offs, n_all, n_kept = [], [], 0, 0

    def contrast(M, X, y0, y1):
        line = M[y0:y1, X:X + 2].mean()
        return (M[y0:y1, X - 10:X - 5].mean() + M[y0:y1, X + 7:X + 12].mean()) / 2 - line

    for axis, A, B in (('x', gs, ga), ('y', gs.T, ga.T)):
        for g in GRID:
            X, n, kept = 2 * g, 0, 0
            for j in range(15):
                y0, y1 = 2 * (16 + 32 * j) + 6, 2 * (16 + 32 * (j + 1)) - 6
                cs = contrast(A, X, y0, y1)
                if cs < 8:                  # hidden under the drawing in the game's own map
                    continue
                n += 1
                cand = [(contrast(B, X + d, y0, y1), d) for d in range(-4, 5)]
                ca, d = max(cand)
                if ca >= max(5.0, cs / 3):
                    kept += 1
                    offs.append(d / 2)
                elif missing is not None:
                    missing.append((axis, g, j))
            n_all, n_kept = n_all + n, n_kept + kept
            if n >= 4 and kept < 0.4 * n:
                lost.append(f'{axis}{g}')
    return (n_kept / n_all if n_all else 1.0), lost, (float(np.median(offs)) if offs else 0.0)


def drawing_check(gs, ga, grid=True):
    """Does the drawing match, cell by cell?  gs, ga: grey at 512.  The fine
    detail of each (line work, lettering, icons: what is left after taking away
    a 3 px blur, with the ruler's own lines blanked) is correlated cell by cell,
    after a 1 px blur so a pixel of drift does not count.  Paper colour and
    mottling are coarser than this and do not count.  Returns the median
    correlation over cells that hold any drawing, the cells under 0.4 (worst
    first), and the ruler border's correlation (the A-O, 1-15 lettering).
    grid=False: the map has no ruler, so nothing is blanked."""
    hs = blur(gs - blur(gs, 3), 1)
    ha = blur(ga - blur(ga, 3), 1)
    keep = np.ones_like(gs, bool)
    for g in GRID if grid else ():
        keep[:, g - 1:g + 2] = False
        keep[g - 1:g + 2, :] = False

    def ncc(a, b):
        d = math.sqrt(float((a * a).sum()) * float((b * b).sum()))
        return float((a * b).sum()) / d if d > 0 else 1.0

    cells, bad = [], []
    for r in range(15):
        for c in range(15):
            y0, x0 = 16 + 32 * r, 16 + 32 * c
            m = keep[y0:y0 + 32, x0:x0 + 32]
            a, b = hs[y0:y0 + 32, x0:x0 + 32][m], ha[y0:y0 + 32, x0:x0 + 32][m]
            if a.std() < 7:                 # plain paper (its grain and DXT noise reach ~5)
                continue
            v = ncc(a, b)
            cells.append(v)
            if v < 0.4:
                bad.append((v, f'{chr(65 + c)}-{r + 1}'))
    ring = np.ones_like(gs, bool)
    ring[16:496, 16:496] = False
    frame = ncc(hs[ring], ha[ring])
    return (float(np.median(cells)) if cells else 1.0), [n for _, n in sorted(bad)], frame


TEX_BAND = (2.5, 8)     # gaussian sigmas, 512-map px: the scale of the paper's mottling and creases


def texture_check(src, ai, alpha):
    """Has the parchment kept its texture?  src, ai: the game map and the
    upscale (aligned to it) as 512 px RGB images; alpha: the game map's opaque
    part.  Grok tends to repaint the paper smooth and lay a fine grain over it,
    so the test is not how much texture there is but whether it is the game's:
    the mid-scale band (TEX_BAND) of each 64 px block of plain paper (no ink,
    the ruler's lines left out) is correlated between the two, and its strength
    compared.  Kept, the blocks correlate at about 0.95 with 1.1 times the
    strength; repainted, under 0.85 with less.  Where too little of the map is
    plain paper (a busy region map) the inked blocks count as well.  Returns
    the median correlation and strength ratio, the share of blocks under 0.7
    and those blocks' top-left cells (worst first)."""
    def g(im, r):
        return np.asarray(im.filter(ImageFilter.GaussianBlur(r)), dtype=np.float64)

    sl, al = src.convert('L'), ai.convert('L')
    s0 = np.asarray(sl, dtype=np.float64)
    fine = np.clip(np.abs(s0 - g(sl, 2)) * 10, 0, 255).astype(np.uint8)
    ink = g(Image.fromarray(fine), 3) > 40          # line work and lettering, a little widened
    bs = g(sl, TEX_BAND[0]) - g(sl, TEX_BAND[1])
    ba = g(al, TEX_BAND[0]) - g(al, TEX_BAND[1])
    lines = np.ones_like(alpha)
    for q in GRID:
        lines[:, q - 2:q + 3] = False
        lines[q - 2:q + 3, :] = False

    def blocks(keep):
        out = []
        for r in range(7):
            for c in range(7):
                y0, x0 = 16 + 64 * r, 16 + 64 * c
                m = keep[y0:y0 + 64, x0:x0 + 64]
                if m.mean() < 0.4:
                    continue
                a, b = bs[y0:y0 + 64, x0:x0 + 64][m], ba[y0:y0 + 64, x0:x0 + 64][m]
                a, b = a - a.mean(), b - b.mean()
                d = math.sqrt(float((a * a).sum()) * float((b * b).sum()))
                out.append((float((a * b).sum()) / d if d > 0 else 0.0,
                            float(b.std()) / max(float(a.std()), 1e-6), f'{chr(65 + 2 * c)}-{2 * r + 1}'))
        return out

    got = blocks(alpha & lines & ~ink)
    if len(got) < 6:
        got = blocks(alpha & lines)
    if not got:
        return 1.0, 1.0, 0.0, []
    cs = np.array([v[0] for v in got])
    es = np.array([v[1] for v in got])
    low = sorted((v for v in got if v[0] < 0.7), key=lambda v: v[0])
    return float(np.median(cs)), float(np.median(es)), len(low) / len(got), [v[2] for v in low]


def geometry(gs, ga):
    """Has the upscale been scaled or shifted?  gs, ga: grey at 1024.  The
    column and row profiles of fine detail (the ruler's lines and border
    dominate them) are matched for a scale and an offset on each axis.
    Returns (sx, tx, sy, ty) with t in 512-map px, and the worst distance the
    frame's corners land from where they belong, in 512-map px."""
    out, err = [], 0.0
    hs, ha = gs - blur(gs, 4), ga - blur(ga, 4)
    x = np.arange(16, 1008, dtype=np.float64)
    for ps, pa in ((hs[64:960].mean(0), ha[64:960].mean(0)), (hs[:, 64:960].mean(1), ha[:, 64:960].mean(1))):
        a = ps[16:1008] - ps[16:1008].mean()
        best = (-2.0, 1.0, 0.0)
        for step, ss, ts in ((0, np.arange(0.92, 1.0801, 0.002), np.arange(-40, 40.5, 1.0)), (1, None, None)):
            if step:
                ss = best[1] + np.arange(-0.002, 0.0021, 0.0005)
                ts = best[2] + np.arange(-1, 1.01, 0.125)
            for s in ss:
                xp = s * (x - 512) + 512 + ts[:, None]
                b = np.interp(xp.ravel(), np.arange(1024), pa).reshape(xp.shape)
                b -= b.mean(1, keepdims=True)
                c = (b @ a) / (np.sqrt((b * b).sum(1) * (a * a).sum()) + 1e-9)
                i = int(np.argmax(c))
                if c[i] > best[0]:
                    best = (float(c[i]), float(s), float(ts[i]))
        _, s, t = best
        out += [s, t / 2]
        err = max(err, abs((s - 1) * -480 + t) / 2, abs((s - 1) * 480 + t) / 2)
    return out, err


# Grey levels: on a chart with no grid, the game map against itself adds 0 and
# upscales without a grid add at most 1.8; the grids Grok drew on 46_0, 58_0
# and 59_0 (2026-12-22) added 53 to 129.  LINE_REACH (px at 1024) is how far
# a game line may sit from the upscale's and still count as the same one:
# 4 game px, past the 3 the frame may be off before it fails as 'scaled'.
LINE_ADDED = 5.0
LINE_REACH = 8


def added_lines(gs, ga):
    """Straight lines the upscale draws across a map that has none there, as
    Grok does when it puts a grid on a chart without one.  gs, ga: grey at 1024.
    A line running the length of the map darkens its column's (or row's) mean
    fine detail over the inside of the map; drawing, lettering and paper are not
    lined up, so they average away.  Where the upscale's mean lies LINE_ADDED or
    more below the game's darkest within LINE_REACH px, it has a line the game
    lacks.  Returns those lines, strongest first, as 'x154'/'y240' in 512-map px."""
    lo, hi = 64, 960                                # inside the frame
    hs, ha = gs - blur(gs, 4), ga - blur(ga, 4)
    found = []
    for axis, ps, pa in (('x', hs[lo:hi].mean(0), ha[lo:hi].mean(0)),
                         ('y', hs[:, lo:hi].mean(1), ha[:, lo:hi].mean(1))):
        r = LINE_REACH
        near = np.lib.stride_tricks.sliding_window_view(np.pad(ps, r, mode='edge'), 2 * r + 1).min(1)
        added = near - pa
        peaks = []
        for i in np.argsort(-added[lo:hi]) + lo:
            if added[i] < LINE_ADDED:
                break
            if all(abs(i - j) > 8 for _, j in peaks):
                peaks.append((float(added[i]), int(i)))
        found += [(v, f'{axis}{i // 2}') for v, i in peaks]
    return [n for _, n in sorted(found, reverse=True)]


# What counts as a problem, and how much it weighs in the "biggest problems"
# order.  Set by looking at the maps either side of each line: the major ones
# are what an upscale must not do; the minor ones (paler paper, a compass
# redrawn a little off) are worth a look but not a redo.
def problems(m):
    p = []
    if m['geo_err'] > 3:
        p.append(('scaled', 3 + m['geo_err'] / 2))
    if m.get('no_grid'):
        if m['lines_added']:
            p.append(('lines', 3 + 0.25 * len(m['lines_added'])))
    elif m['grid'] < 0.8 or len(m['grid_lost']) >= 2:
        p.append(('grid', 3 + 4 * (1 - m['grid']) + 0.25 * len(m['grid_lost'])))
    if m['draw'] < 0.7 or len(m['draw_bad']) >= 6:
        p.append(('drawing', 2 + 4 * max(0, 0.75 - m['draw']) + 0.15 * len(m['draw_bad'])))
    if m['local'] > 3:
        p.append(('moved', 1.5 + m['local'] / 5))
    if m['tone'] >= 12:
        p.append(('tone', 1 + (m['tone'] - 8) / 4))
    if m['frame'] < 0.45:
        p.append(('border', 1 + (0.45 - m['frame']) * 4))
    if m['tex_corr'] < TEX_CORR or m['tex_energy'] < TEX_ENERGY:
        p.append(('texture', 2 + 6 * max(0, TEX_CORR - m['tex_corr']) + 4 * max(0, TEX_ENERGY - m['tex_energy'])
                  + 2 * m['tex_lost']))
    return p


# The parchment's texture: kept, an upscale's paper correlates at about 0.95
# with 1.1 times the game's strength; under these it has been repainted.
TEX_CORR, TEX_ENERGY = 0.88, 0.85


def minor_problems(m):
    p = []
    if 8 <= m['tone'] < 12:
        p.append('paler')
    if 4 <= len(m['draw_bad']) < 6 and m['draw'] >= 0.7:
        p.append('redrawn')
    if 0 < m['tex_lost'] and 'texture' not in [n for n, _ in problems(m)]:
        p.append('patchy')              # the paper kept its texture, but not everywhere
    return p


def fixable(m):
    """What align.py puts right without a redo: the ruler's lines more than
    align.TOL px from their places (the drawing goes with them)."""
    return ['offgrid'] if m['grid_err'] is not None and m['grid_err'] > AL.TOL else []


def measure(src_path, ai_path, grid=True):
    """grid=False: the game map has no ruler grid (see the module's notes)."""
    src = Image.open(src_path).convert('RGBA')
    W, H = src.size
    k = W / 512
    ai = Image.open(ai_path).convert('RGB')
    small = ai.resize((W, H), Image.BOX)

    alpha = np.asarray(src)[..., 3] > 200
    soft = ImageFilter.BoxBlur(max(1, round(k)))
    a = np.asarray(src.convert('RGB').filter(soft), dtype=np.float64)
    b = np.asarray(small.filter(soft), dtype=np.float64)
    de = np.sqrt(((lab(a) - lab(b)) ** 2).sum(-1))
    inside = de[alpha] if alpha.any() else de.ravel()

    # the worst grid cell: mean delta E over each 32 px cell that is mostly opaque
    s = 32 * k
    worst, worst_at = 0.0, None
    for r in range(15):
        for c in range(15):
            y0, x0 = int(16 * k + r * s), int(16 * k + c * s)
            m = alpha[y0:int(y0 + s), x0:int(x0 + s)]
            if m.mean() < 0.5:
                continue
            v = float(de[y0:int(y0 + s), x0:int(x0 + s)][m].mean())
            if v > worst:
                worst, worst_at = v, f'{chr(65 + c)}-{r + 1}'

    # offsets, on grey with the transparent margin set to the mean
    ga, gb = a.mean(-1), b.mean(-1)
    if alpha.any() and not alpha.all():
        ga = np.where(alpha, ga, ga[alpha].mean())
        gb = np.where(alpha, gb, gb[alpha].mean())
    dx, dy, peak = phase_shift(ga, gb)

    t = int(128 * k)
    loc, loc_at = 0.0, None
    for y0 in range(0, H - t + 1, t):
        for x0 in range(0, W - t + 1, t):
            m = alpha[y0:y0 + t, x0:x0 + t]
            ta = ga[y0:y0 + t, x0:x0 + t]
            if m.mean() < 0.7 or ta.std() < 6:      # margin or blank paper: nothing to lock onto
                continue
            tx, ty, tp = phase_shift(ta, gb[y0:y0 + t, x0:x0 + t])
            if tp < 0.08:
                continue
            d = math.hypot(tx, ty)
            if d > loc:
                loc, loc_at = d, cell_name(x0 + t / 2, y0 + t / 2, k)

    # the ruler, the drawing and the overall tone, on the 512 layout
    s512 = src.convert('RGB').resize((512, 512), Image.NEAREST if W < 512 else Image.BOX)
    a512 = ai.resize((512, 512), Image.BOX)
    g1 = np.asarray(s512.resize((1024, 1024), Image.NEAREST).convert('L'), dtype=np.float64)
    a1 = np.asarray(ai.resize((1024, 1024), Image.BOX).convert('L'), dtype=np.float64)
    gk, glost, goff = grid_check(g1, a1) if grid else (None, [], None)
    geo, geo_err = geometry(g1, a1)
    draw, bad, frame = drawing_check(np.asarray(s512.convert('L'), dtype=np.float64),
                                     np.asarray(a512.convert('L'), dtype=np.float64), grid)
    wide = ImageFilter.GaussianBlur(10)
    tone = np.sqrt(((lab(np.asarray(s512.filter(wide), dtype=np.float64))
                     - lab(np.asarray(a512.filter(wide), dtype=np.float64))) ** 2).sum(-1))[16:496, 16:496]

    # where the ruler's lines lie; the paper's texture, compared once aligned
    game_big, ai_big = AL.load(src_path, ai_path)
    if grid:
        gsum, glines = AL.measure_grid(game_big, ai_big)
        if gsum['measurable'] and gsum['err'] > AL.TOL:
            ai_big = AL.warp(ai_big, glines)
    else:                                           # no ruler's lines to find or align by
        gsum = {'err': None, 'axes': {'x': {}, 'y': {}}}
    alpha512 = (np.asarray(src.resize((512, 512), Image.NEAREST if W < 512 else Image.BOX))[..., 3] > 200)
    tc, te, tl, tat = texture_check(s512, ai_big.resize((512, 512), Image.BOX), alpha512)

    f = 512 / W                                     # report offsets in 512-map px
    r2 = lambda v: None if v is None else round(float(v), 2)
    m = {
        'de_mean': r2(inside.mean()), 'de_p95': r2(np.percentile(inside, 95)),
        'worst': r2(worst), 'worst_at': worst_at,
        'dx': r2(dx * f), 'dy': r2(dy * f), 'shift': r2(math.hypot(dx, dy) * f),
        'peak': round(float(peak), 3),
        'local': r2(loc * f), 'local_at': loc_at if loc * f >= 0.05 else None,
        'grid': r2(gk), 'grid_lost': glost, 'grid_off': r2(goff),
        'draw': r2(draw), 'draw_bad': bad, 'frame': r2(frame), 'tone': r2(tone.mean()),
        'geo': [round(v, 4) for v in geo], 'geo_err': r2(geo_err),
        'grid_err': gsum['err'],
        'grid_scale': [gsum['axes'][ax].get('scale') for ax in 'xy'],
        'grid_bend': max((gsum['axes'][ax].get('bend') or 0) for ax in 'xy'),
        'tex_corr': r2(tc), 'tex_energy': r2(te), 'tex_lost': r2(tl), 'tex_at': tat[:8],
    }
    if not grid:
        m['no_grid'] = True
        m['lines_added'] = added_lines(g1, a1)
    p = problems(m)
    m['problems'] = [n for n, _ in p]
    m['minor'] = minor_problems(m)
    m['fix'] = fixable(m)
    m['score'] = r2(sum(w for _, w in p) + 0.5 * len(m['minor']))
    return m


def _measure_job(job):
    key, sp, ap = job
    try:
        return key, measure(sp, ap), None
    except Exception as e:          # a half-written file while Grok is saving it
        return key, None, f'{type(e).__name__}: {e}'


# ---- the page ------------------------------------------------------------------

def uri(p):
    return Path(p).resolve().as_uri() + f'?v={int(os.path.getmtime(p))}'


def grok_log(ai_dir):
    """Grok's own figures from its process_log.jsonl, by source key; the last
    line for a key wins."""
    out = {}
    p = Path(ai_dir) / 'process_log.jsonl'
    if not p.exists():
        return out
    for line in p.read_text(encoding='utf-8', errors='replace').splitlines():
        try:
            d = json.loads(line)
        except ValueError:
            continue
        k = Path(d.get('source', '')).stem
        if KEY.match(k):
            out[k] = {f: d[f] for f in ('edge', 'color', 'gap', 'agree') if f in d}
    return out


def git(*args, text=True):
    return subprocess.run(['git', *args], cwd=ROOT, capture_output=True, text=text, check=True).stdout


def git_commit():
    try:
        return git('rev-parse', '--short', 'HEAD').strip()
    except (OSError, subprocess.CalledProcessError):
        return '?'


def baseline_sheets(ref):
    """The keys of the sheets UberMap draws: those the baseline ref ships art
    for in assets/zones, before any upscale went in."""
    try:
        tree = git('ls-tree', '--name-only', ref, 'assets/zones/')
        names = [Path(p).name for p in tree.splitlines()]
    except (OSError, subprocess.CalledProcessError):
        print(f'  (no git ref {ref}: listing what assets/zones holds now instead)')
        names = [p.name for p in (ROOT / 'assets' / 'zones').glob('*.png')]
    return {Path(n).stem for n in names if n.endswith('.png') and KEY.match(Path(n).stem)}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[1].strip())
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    ap.add_argument('--ai', default='G:/test/ai_2048', help='their AI upscales, same names')
    ap.add_argument('--out', default=str(HERE / 'build' / 'review'))
    ap.add_argument('--every-map', action='store_true',
                    help='list every picture, not only those a warp lands on')
    ap.add_argument('--dupes', default=str(D.DEFAULT))
    ap.add_argument('--triage', default=str(HERE / 'build' / 'triage.json'),
                    help="triage.py's verdicts: one row per picture, judged on the image triage kept")
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    a = ap.parse_args()

    tri_p = Path(a.triage)
    pics = json.loads(tri_p.read_text(encoding='utf-8'))['pictures'] if tri_p.exists() else None
    if pics is None:
        print(f'  (no {tri_p}: listing every game map, measured here)')
    src_dir, ai_dir, out = Path(a.src), Path(a.ai), Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    names = zone_names()
    grok = grok_log(ai_dir)
    used = W.game_keys()
    scope = None if a.every_map else W.pictures(D.load(a.dupes))
    man_p = HERE / 'installed.json'
    installed = json.loads(man_p.read_text(encoding='utf-8')) if man_p.exists() else {}

    keys = sorted((p.stem for p in src_dir.glob('*.png') if KEY.match(p.stem)),
                  key=lambda s: tuple(int(v) for v in s.split('_')))
    if not keys:
        sys.exit(f'no <zone>_<map>.png in {src_dir}')
    per_zone = {}
    for k in keys:
        per_zone[k.split('_')[0]] = per_zone.get(k.split('_')[0], 0) + 1

    # measure what is new or changed since the last build
    cache_p = out / 'metrics.json'
    cache = json.loads(cache_p.read_text()) if cache_p.exists() else {}
    jobs, sig = [], {}
    for k in keys:
        sp, apath = src_dir / f'{k}.png', ai_dir / f'{k}.png'
        if not apath.exists() or pics is not None:
            continue                                # triage measured them
        st_s, st_a = sp.stat(), apath.stat()
        if time.time() - st_a.st_mtime < 5:          # still being written
            continue
        sig[k] = f'v{MEASURES}:{st_s.st_size}:{int(st_s.st_mtime)}:{st_a.st_size}:{int(st_a.st_mtime)}'
        if cache.get(k, {}).get('sig') != sig[k]:
            jobs.append((k, str(sp), str(apath)))
    if jobs:
        print(f'measuring {len(jobs)} upscale(s) on {a.jobs} process(es)...')
        t0 = time.time()
        with ProcessPoolExecutor(a.jobs) as pool:
            for i, (k, m, err) in enumerate(pool.map(_measure_job, jobs, chunksize=4), 1):
                if m is None:
                    print(f'  {k}: {err}')
                    continue
                cache[k] = {'sig': sig[k], 'm': m}
                if i % 50 == 0:
                    print(f'  {i}/{len(jobs)}  {time.time() - t0:.0f} s')
        cache_p.write_text(json.dumps(cache, indent=0))

    maps = []
    for k in keys:
        if pics is not None and k not in pics:
            continue                            # a copy of another picture: listed under it
        if scope is not None and k not in (scope if pics is not None else used):
            continue                            # not a warp picture
        zid, mid = (int(v) for v in k.split('_'))
        sp, apath = src_dir / f'{k}.png', ai_dir / f'{k}.png'
        has_ai = apath.exists() and k in sig
        tri = pics.get(k) if pics is not None else None
        if tri is not None:
            has_ai = bool(tri.get('image')) and Path(tri['image']).exists()
            if has_ai:
                apath = Path(tri['image'])
        with Image.open(sp) as im:
            sw = im.size[0]
        nm = names.get(zid, f'Zone {zid}')
        if per_zone[str(zid)] > 1:
            nm += f' · map {mid}'
        row = {'key': k, 'zone': zid, 'map': mid, 'name': nm, 'used': k in used, 'sw': sw,
               'src': uri(sp), 'ai': uri(apath) if has_ai else '',
               'aipath': str(apath).replace('\\', '/'),
               'upfile': str(apath).replace('\\', '/') if has_ai else ''}
        if has_ai:
            with Image.open(apath) as im:
                row['w'], row['h'] = im.size
            st = apath.stat()
            row['kb'] = round(st.st_size / 1024)
            row['aiv'] = int(st.st_mtime)
            row['m'] = cache.get(k, {}).get('m') if tri is None else tri.get('m')
        if tri is not None:
            row['auto'] = tri['verdict']
            row['same'] = tri.get('same', [])
            row['upfile'] = tri['file'].replace('\\', '/') if has_ai else ''
            if tri.get('rejected'):
                row['rej'] = [{'file': r['file'].replace('\\', '/'), 'on': r.get('on') or '',
                               'notes': r.get('notes') or '', 'marks': r.get('marks') or []}
                              for r in tri['rejected']]
            if tri.get('picked') and has_ai:
                row['pick'] = {f: tri['picked'].get(f) or '' for f in ('verdict', 'on', 'why')}
            row['used'] = any(x in used for x in [k] + row['same'])
            if has_ai:
                al = tri['align']
                row['align'] = {'status': al['status'], 'before': al['before'], 'after': al['after']}
                f = Path(tri['file'])
                verdict = f.with_suffix('.json')        # the Grok Bot's (or redo.py's) own verdict on its redo
                bv = None
                if f.parent.resolve() != ai_dir.resolve() and verdict.exists():
                    try:
                        bv = json.loads(verdict.read_text(encoding='utf-8-sig'))
                    except (OSError, ValueError):
                        pass
                by = 'redo.py' if (bv or {}).get('source') == 'redo.py' else 'the Grok Bot'
                came = (f"{by}'s redo, " + f.stem if f.parent.resolve() != ai_dir.resolve()
                        else f"{tri['from']}'s upscale" if tri['from'] != k else 'its upscale')
                row['came'] = came + (' (same picture)' if tri['from'] != k else '') + \
                    (', rescaled into place' if al['status'] == 'aligned' else '')
                row['others'] = len(tri.get('others', []))
                row['nat'] = tri.get('native_db')
                if bv is not None:
                    notes = bv.get('notes') or ''            # a list, or (sometimes) one string
                    row['bot'] = {'status': bv.get('status', ''), 'by': 'redo.py' if by == 'redo.py' else 'bot',
                                  'attempts': bv.get('attempts') or bv.get('generations_used'),
                                  'note': str(notes[0] if isinstance(notes, list) and notes else notes)[:400]}
            if tri.get('held'):
                row['held'] = len(tri['held'])
        if k in installed:
            i = installed[k]
            same = has_ai and i.get('ai_bytes') == st.st_size and i.get('ai_mtime') == int(st.st_mtime)
            row['inst'] = {'on': i.get('installed', ''), 'stale': not same}
        if k in grok:
            row['g'] = grok[k]
        if (ai_dir.parent / f'{ai_dir.name}_v1' / f'{k}.png').exists():
            row['redone'] = True        # redo.py backed up the first upscale before replacing it
        maps.append(row)

    build = {'time': time.strftime('%Y-%m-%d %H:%M'), 'commit': git_commit(),
             'src': str(src_dir).replace('\\', '/'), 'ai': str(ai_dir).replace('\\', '/'),
             'stamp': f'{int(time.time()):x}', 'native_db': NATIVE_DB}
    page = (HERE / 'review.html').read_text(encoding='utf-8')
    page = page.replace('/*MAPS*/[]', json.dumps(maps, separators=(',', ':')))
    page = page.replace('/*BUILD*/{}', json.dumps(build))
    (out / 'index.html').write_text(page, encoding='utf-8')

    done = sum(1 for m in maps if m['ai'])
    print(f"{len(maps)} {'pictures' if pics is not None else 'maps'}, {done} upscaled, {len(maps) - done} waiting")
    if pics is not None:
        n = {}
        for m in maps:
            n[m.get('auto')] = n.get(m.get('auto'), 0) + 1
        print(f"  automated checks: {n.get('pass', 0)} pass, {n.get('aligned', 0)} pass once rescaled, "
              f"{n.get('review', 0)} to review")
    print((out / 'index.html').resolve().as_uri())


if __name__ == '__main__':
    main()
