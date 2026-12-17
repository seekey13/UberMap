"""UberMap - vector zone maps from the game's own maps.

The game's maps are painted the same way every time: one parchment per family
of maps, with each zone's ink laid over it.  So a map is taken apart into

    paper    the family's parchment, the grid and frame painted out (raster:
             the only one, shared by every map of the family)
    frame    the grid, the ruler bars and the A-O / 1-15 letters (vector,
             generated from the game's fixed layout, colours measured)
    light    what is lighter than the paper: pale corridors and paths
             (vector, screen)
    fills    walkable areas and other broad ink: an outline, and the ink's
             colour by distance from that outline, drawn as stacked strokes
             clipped to it (vector, multiply)
    lines    thin ink: walls, glyphs, rivers, leader lines, arrows (vector,
             multiply)
    symbols  the compass, one drawing placed per map (vector, multiply)
    text     place names and the title, as data: a string, a font, a size and
             a spot, fitted to the painted letters (vector, multiply)

and put back together as an SVG in the game's own 512 map units, so anything
placed with tools/place.lua's to_map lands on it as it does on the game's map.

Each layer is fitted to what the layers under it leave unexplained: light
against the paper, fills against paper and light, lines against all three.
"""

import json
import math
import os
import io
import csv

import numpy as np
import cv2
from PIL import Image, ImageDraw, ImageFont
import resvg_py

# The game's grid: a 16 px border, then 15 cells of 32 px (lib/zonegrid.lua).
GRID0, CELL, NCELL = 16, 32, 15
SIZE = 512
# Inside the grid's inner lines (x0, y0, x1, y1): the only place a map draws.
# The frame, the ruler and the paper own everything outside it.
INSIDE = (GRID0 + 1, GRID0 + 1, GRID0 + NCELL * CELL, GRID0 + NCELL * CELL)

FONT_DIR = 'C:/Windows/Fonts'
# SVG family -> (regular file, italic file).  All ship with Windows, so the
# addon can draw the same faces from C:/Windows/Fonts.
FONTS = {
    'Palatino Linotype': ('pala.ttf', 'palai.ttf'),
    'Constantia':        ('constan.ttf', 'constani.ttf'),
    'Georgia':           ('georgia.ttf', 'georgiai.ttf'),
    'Cambria':           ('cambria.ttc', 'cambriai.ttf'),
    'Times New Roman':   ('times.ttf', 'timesi.ttf'),
}


# ---------------------------------------------------------------------------
# Pictures.
# ---------------------------------------------------------------------------

def load_rgb(path):
    return np.asarray(Image.open(path).convert('RGB')).astype(np.float32) / 255


def save_rgb(path, a):
    Image.fromarray(np.clip(a * 255 + 0.5, 0, 255).astype(np.uint8)).save(path)


def read_index(raw):
    with open(os.path.join(raw, 'index.tsv'), newline='') as f:
        return {r['key']: r for r in csv.DictReader(f, delimiter='\t')}


def od(ink):
    """Optical density: what a multiply ink adds, so twice the ink is twice the OD."""
    return -np.log(np.clip(ink, 1e-3, 1.0))


def ink_of(img, base, dark=0.22):
    """What multiplies 'base' to give 'img', 0..1.  Where the base is too dark to
    show ink (the burnt, torn edges) it is 1: nothing is drawn there."""
    r = np.clip(img / np.maximum(base, 1e-3), 0, 1)
    return np.where((base.max(-1, keepdims=True) < dark), 1.0, r).astype(np.float32)


def disk(r):
    return cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * r + 1, 2 * r + 1))


def hexc(c):
    c = np.clip(np.round(np.asarray(c, dtype=np.float64) * 255), 0, 255).astype(int)
    return '#%02x%02x%02x' % (c[0], c[1], c[2])


def render(svg, size=SIZE, resources=None, background=None):
    """An SVG drawn by resvg, as float RGB 0..1."""
    kw = dict(svg_string=svg, width=size, height=size)
    if resources:
        kw['resources_dir'] = resources
    if background:
        kw['background'] = background
    png = bytes(resvg_py.svg_to_bytes(**kw))
    im = Image.open(io.BytesIO(png)).convert('RGBA')
    a = np.asarray(im).astype(np.float32) / 255
    if background is None:
        return a
    return a[..., :3]


def render_window(inner, x0, y0, w, h, up=4):
    """An SVG fragment drawn over white in the w x h window at (x0, y0), at 'up'
    times and averaged back down to pixels: RGB 0..1, h x w."""
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w * up}" height="{h * up}" '
           f'viewBox="{x0} {y0} {w} {h}"><rect x="{x0}" y="{y0}" width="{w}" height="{h}" fill="white"/>'
           f'{inner}</svg>')
    png = bytes(resvg_py.svg_to_bytes(svg_string=svg))
    a = np.asarray(Image.open(io.BytesIO(png)).convert('RGB')).astype(np.float32) / 255
    return a.reshape(h, up, w, up, 3).mean((1, 3))


def svg_doc(inner, size=SIZE, extra=''):
    return ('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
            f'viewBox="0 0 {SIZE} {SIZE}" width="{size}" height="{size}"{extra}>{inner}</svg>')


# ---------------------------------------------------------------------------
# Outlines.
# ---------------------------------------------------------------------------

def _curve(P, corner_deg):
    """A closed Catmull-Rom curve through P as cubic Beziers, sharp where it turns
    more than corner_deg."""
    n = len(P)
    if n < 3:
        return ''
    sharp = np.zeros(n, bool)
    for i in range(n):
        a, b = P[i] - P[i - 1], P[(i + 1) % n] - P[i]
        la, lb = np.hypot(*a), np.hypot(*b)
        if la > 0 and lb > 0:
            cos = float(np.dot(a, b) / (la * lb))
            sharp[i] = math.degrees(math.acos(max(-1.0, min(1.0, cos)))) > corner_deg
    out = ['M%.1f %.1f' % (P[0][0], P[0][1])]
    for i in range(n):
        p0, p1, p2, p3 = P[i - 1], P[i], P[(i + 1) % n], P[(i + 2) % n]
        c1 = p1 if sharp[i] else p1 + (p2 - p0) / 6
        c2 = p2 if sharp[(i + 1) % n] else p2 - (p3 - p1) / 6
        if sharp[i] and sharp[(i + 1) % n]:
            out.append('L%.1f %.1f' % (p2[0], p2[1]))
        else:
            out.append('C%.1f %.1f %.1f %.1f %.1f %.1f' % (c1[0], c1[1], c2[0], c2[1], p2[0], p2[1]))
    return ''.join(out) + 'Z'


def open_curve(P, corner_deg=60):
    """An open Catmull-Rom curve through P, sharp where it turns more than
    corner_deg; a single point is a dot (drawn by a round cap)."""
    n = len(P)
    if n == 1:
        return 'M%.2f %.2fh0.01' % (P[0][0], P[0][1])
    if n == 2:
        return 'M%.2f %.2fL%.2f %.2f' % (P[0][0], P[0][1], P[1][0], P[1][1])
    sharp = np.zeros(n, bool)
    sharp[0] = sharp[-1] = True
    for i in range(1, n - 1):
        a, b = P[i] - P[i - 1], P[i + 1] - P[i]
        la, lb = np.hypot(*a), np.hypot(*b)
        if la > 0 and lb > 0:
            cos = float(np.dot(a, b) / (la * lb))
            sharp[i] = math.degrees(math.acos(max(-1.0, min(1.0, cos)))) > corner_deg
    out = ['M%.2f %.2f' % (P[0][0], P[0][1])]
    for i in range(n - 1):
        p0, p1, p2 = P[max(i - 1, 0)], P[i], P[i + 1]
        p3 = P[min(i + 2, n - 1)]
        if sharp[i] and sharp[i + 1]:
            out.append('L%.2f %.2f' % (p2[0], p2[1]))
            continue
        c1 = p1 if sharp[i] else p1 + (p2 - p0) / 6
        c2 = p2 if sharp[i + 1] else p2 - (p3 - p1) / 6
        out.append('C%.2f %.2f %.2f %.2f %.2f %.2f' % (c1[0], c1[1], c2[0], c2[1], p2[0], p2[1]))
    return ''.join(out)


_NB8 = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def centerlines(mask, up, eps=0.15, spur=1.2):
    """The centre lines of a mask drawn at 'up' times 512, as polylines in 512
    units, each with the width of the stroke around it: [(points, width)].
    Short whiskers off a junction (a stroke's corner seen as a branch) are cut."""
    from skimage.morphology import skeletonize
    m = mask.astype(bool)
    sk = skeletonize(m)
    dt = cv2.distanceTransform(m.astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    ys, xs = np.nonzero(sk)
    n = len(ys)
    if n == 0:
        return []
    pad = np.full((sk.shape[0] + 2, sk.shape[1] + 2), -1, np.int32)
    pad[ys + 1, xs + 1] = np.arange(n)
    nbrs = [[] for _ in range(n)]
    for dy, dx in _NB8:
        nb = pad[ys + 1 + dy, xs + 1 + dx]
        if dy and dx:
            # a diagonal step is redundant where a straight step joins the same two
            nb = np.where((pad[ys + 1 + dy, xs + 1] >= 0) | (pad[ys + 1, xs + 1 + dx] >= 0), -1, nb)
        for i in np.nonzero(nb >= 0)[0]:
            nbrs[i].append(int(nb[i]))
    deg = np.array([len(v) for v in nbrs])
    node = deg != 2
    seen = set()

    def walk(a, b):
        path, prev, cur = [a, b], a, b
        while not node[cur] and cur != a:
            nx = [q for q in nbrs[cur] if q != prev and (min(cur, q), max(cur, q)) not in seen]
            if not nx:
                break
            prev, cur = cur, nx[0]
            seen.add((min(prev, cur), max(prev, cur)))
            path.append(cur)
        return path

    paths = []
    for a in np.nonzero(node)[0]:
        if deg[a] == 0:
            paths.append([a])
        for b in nbrs[a]:
            e = (min(a, b), max(a, b))
            if e not in seen:
                seen.add(e)
                paths.append(walk(a, b))
    done = np.zeros(n, bool)
    for pth in paths:
        done[pth] = True
    for a in np.nonzero(~done)[0]:          # closed loops with no junction on them
        if done[a]:
            continue
        b = nbrs[a][0]
        seen.add((min(a, b), max(a, b)))
        pth = walk(a, b)
        done[pth] = True
        paths.append(pth)
    out = []
    for pth in paths:
        pts = (np.stack([xs[pth], ys[pth]], -1).astype(np.float64) + 0.5) / up
        w = 2 * float(np.median(dt[ys[pth], xs[pth]])) / up
        length = float(np.hypot(*np.diff(pts, axis=0).T).sum()) if len(pts) > 1 else 0.0
        ends = [deg[pth[0]], deg[pth[-1]]]
        if len(pth) > 1 and 1 in ends and max(ends) >= 3 and length < spur * max(w, 0.5):
            continue
        if len(pts) > 2:
            closed = pth[0] == pth[-1]
            ap = cv2.approxPolyDP(pts.astype(np.float32).reshape(-1, 1, 2), eps, closed)[:, 0, :].astype(np.float64)
            if closed and len(ap) > 2:
                ap = np.vstack([ap, ap[:1]])
            pts = ap
        out.append((pts, w))
    return out


def bridge(lines, gap=3.0, turn=35):
    """Join stroke ends that face each other across a small gap (a leader line
    broken where it crosses a grid line).  lines: [(points, width, key)], ends
    of like key only.  Returns the list with the joined ones merged."""
    lines = [[np.asarray(p, np.float64), w, k] for p, w, k in lines]
    alive = [len(p) >= 2 for p, _, _ in lines]

    def end(i, last):
        p = lines[i][0]
        a, b = (p[-1], p[-2]) if last else (p[0], p[1])
        d = a - b
        n = np.hypot(*d)
        return a, (d / n if n > 0 else d)

    changed = True
    while changed:
        changed = False
        ends = [(i, last) + end(i, last) for i in range(len(lines)) if alive[i] for last in (False, True)]
        if len(ends) < 2:
            break
        P = np.array([e[2] for e in ends])
        best = None
        for a in range(len(ends)):
            i, la, pa, da = ends[a]
            d = np.hypot(*(P - pa).T)
            for b in np.nonzero((d > 0) & (d <= gap))[0]:
                j, lb, pb, db = ends[b]
                if j == i or lines[i][2] != lines[j][2]:
                    continue
                v = (pb - pa) / d[b]
                ok = math.degrees(math.acos(max(-1, min(1, float(np.dot(da, v)))))) < turn and \
                    math.degrees(math.acos(max(-1, min(1, float(np.dot(db, -v)))))) < turn
                if ok and (best is None or d[b] < best[0]):
                    best = (d[b], i, la, j, lb)
        if best:
            _, i, la, j, lb = best
            pi = lines[i][0] if la else lines[i][0][::-1]
            pj = lines[j][0][::-1] if lb else lines[j][0]
            li, lj = np.hypot(*np.diff(pi, axis=0).T).sum(), np.hypot(*np.diff(pj, axis=0).T).sum()
            w = (lines[i][1] * li + lines[j][1] * lj) / max(li + lj, 1e-6)
            lines[i] = [np.vstack([pi, pj]), w, lines[i][2]]
            alive[j] = False
            changed = True
    return [(p, w, k) for (p, w, k), a in zip(lines, alive) if a or len(p) < 2]


def outline(field, level=0.5, up=4, eps=0.09, corner_deg=55, min_area=0.6):
    """Path data for where a 512 field crosses 'level', found at 'up' times the
    size so the edge falls between pixels.  Holes come out as their own
    subpaths; draw with fill-rule evenodd."""
    h, w = field.shape
    big = cv2.resize(field.astype(np.float32), (w * up, h * up), interpolation=cv2.INTER_CUBIC)
    return outline_mask(big > level, up, eps, corner_deg, min_area)


def outline_mask(mask, up=4, eps=0.09, corner_deg=55, min_area=0.6):
    """Path data for a mask already 'up' times the map's size (see outline)."""
    m = mask.astype(np.uint8)
    cnts, _ = cv2.findContours(m, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)
    parts = []
    for c in cnts:
        if len(c) < 4:
            continue
        pts = (c[:, 0, :].astype(np.float32) + 0.5) / up
        if abs(cv2.contourArea(pts)) < min_area:
            continue
        ap = cv2.approxPolyDP(pts.reshape(-1, 1, 2), eps, True)[:, 0, :].astype(np.float64)
        if len(ap) >= 3:
            parts.append(_curve(ap, corner_deg))
    return ''.join(parts)


def clean_mask(m, min_area=20, max_hole=12):
    m = m.astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m, connectivity=8)
    keep = np.zeros_like(m)
    for i in range(1, n):
        if st[i, cv2.CC_STAT_AREA] >= min_area:
            keep[lab == i] = 1
    inv = 1 - keep
    n, lab, st, _ = cv2.connectedComponentsWithStats(inv, connectivity=4)
    for i in range(1, n):
        if st[i, cv2.CC_STAT_AREA] <= max_hole:
            keep[lab == i] = 1
    return keep.astype(bool)


# ---------------------------------------------------------------------------
# Shaded areas: an outline, and colour by distance from it.
# ---------------------------------------------------------------------------

BINS = [0, .5, 1, 1.5, 2, 2.5, 3, 3.5, 4, 5, 6, 7, 8, 10, 12, 15, 20, 30, 1e9]


def profile(mask, values, reduce=np.median):
    """Median of 'values' (H x W x 3) over the mask, by distance from the mask's
    edge: [(outer distance of the band, colour), ...], innermost last."""
    dt = cv2.distanceTransform(mask.astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE) - 0.5
    prof = []
    for a, b in zip(BINS[:-1], BINS[1:]):
        sel = mask & (dt > a) & (dt <= b)
        if sel.sum() >= 6:
            prof.append([b, reduce(values[sel], axis=0)])
    if not prof:
        prof = [[1e9, reduce(values[mask], axis=0)]]
    # colours step smoothly inside; the bands at the edge keep their own, so a
    # crisp dark edge stays crisp
    sm = [c for _, c in prof]
    for i in range(1, len(prof) - 1):
        if prof[i][0] > 3:
            prof[i][1] = (sm[i - 1] + 2 * sm[i] + sm[i + 1]) / 4
    prof[-1][0] = 1e9
    return [(b, np.clip(c, 0, 1)) for b, c in prof]


def shaded(pid, d, prof, blur=0.2):
    """A shaded area as SVG: defs and the drawing.  The centre colour fills the
    outline, then each band's colour is a stroke twice its distance wide,
    widest first, clipped to the outline, so a point gets the colour of the
    band its distance from the edge falls in."""
    defs = (f'<path id="{pid}" fill-rule="evenodd" d="{d}"/>'
            f'<clipPath id="{pid}c"><use href="#{pid}" clip-rule="evenodd"/></clipPath>')
    body = [f'<use href="#{pid}" fill="{hexc(prof[-1][1])}"/>']
    for b, c in reversed(prof[:-1]):
        body.append(f'<use href="#{pid}" fill="none" stroke="{hexc(c)}" stroke-width="{2 * b:.2f}" '
                    'stroke-linejoin="round"/>')
    filt = f' filter="url(#soft)"' if blur else ''
    return defs, f'<g clip-path="url(#{pid}c)"><g{filt}>{"".join(body)}</g></g>'


def soft_filter(blur=0.2):
    return (f'<filter id="soft" x="-0.02" y="-0.02" width="1.04" height="1.04">'
            f'<feGaussianBlur stdDeviation="{blur}"/></filter>')


# ---------------------------------------------------------------------------
# Families: the maps that share one parchment.
# ---------------------------------------------------------------------------

def band_mask():
    b = np.zeros((SIZE, SIZE), bool)
    b[:16] = b[-16:] = True
    b[:, :16] = b[:, -16:] = True
    return b


def band_match(img, ref):
    b = band_mask()
    return float((np.abs(img - ref).max(-1)[b] <= 16 / 255).mean())


def frame_rects():
    """The frame's pieces in the game's fixed layout: (kind, side, x0, y0, x1, y1),
    pixel edges.  Every piece is one pixel row or column, or a run of them."""
    R = []
    lo, hi = GRID0, GRID0 + NCELL * CELL          # 16, 496
    for t in (12, hi + 4):                          # outer lines: the bars' length, no corners
        R.append(('outer', 'h', lo, t, hi + 1, t + 1))
        R.append(('outer', 'v', t, lo, t + 1, hi + 1))
    for t in (lo, hi):                              # inner lines
        R.append(('inner', 'h', lo, t, hi + 1, t + 1))
        R.append(('inner', 'v', t, lo, t + 1, hi + 1))
    for i in range(1, NCELL):                       # grid
        t = lo + i * CELL
        R.append(('grid', 'h', lo + 1, t, hi, t + 1))
        R.append(('grid', 'v', t, lo + 1, t + 1, hi))
    for band0 in (13, hi + 1):                      # ruler bars, 3 px deep
        for c in range(NCELL):
            x0 = lo + c * CELL
            for half in (0, 1):
                a = x0 + half * 16
                R.append(('tick', 'h', a, band0, a + 1, band0 + 3))
                R.append(('tick', 'v', band0, a, band0 + 3, a + 1))
                R.append(('bar%d' % half, 'h', a + 1, band0, a + 16, band0 + 3))
                R.append(('bar%d' % half, 'v', band0, a + 1, band0 + 3, a + 16))
        R.append(('tick', 'h', hi, band0, hi + 1, band0 + 3))
        R.append(('tick', 'v', band0, hi, band0 + 3, hi + 1))
    # every cell's line, the inner lines too, on past the bars to the paper's
    # edge: each ruler letter sits in a box of its own
    for i in range(NCELL + 1):
        t = lo + i * CELL
        R.append(('rule', 'h', t, 0, t + 1, 12))
        R.append(('rule', 'h', t, hi + 5, t + 1, SIZE))
        R.append(('rule', 'v', 0, t, 12, t + 1))
        R.append(('rule', 'v', hi + 5, t, SIZE, t + 1))
    return R


def margin_mask():
    """Everything outside the grid's inner lines (see INSIDE)."""
    m = np.ones((SIZE, SIZE), bool)
    x0, y0, x1, y1 = INSIDE
    m[y0:y1, x0:x1] = False
    return m


def inside_clip(cid='inside'):
    """A clipPath that keeps a layer inside the grid's inner lines."""
    x0, y0, x1, y1 = INSIDE
    return f'<clipPath id="{cid}"><rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}"/></clipPath>'


def ruler_boxes():
    """Where each ruler letter or number sits: (text, x0, y0, x1, y1)."""
    B = []
    for c in range(NCELL):
        x0 = GRID0 + c * CELL
        ch = chr(ord('A') + c)
        B.append((ch, x0 + 6, 0, x0 + 26, 12))
        B.append((ch, x0 + 6, 500, x0 + 26, 512))
        num = str(c + 1)
        B.append((num, 0, x0 + 6, 12, x0 + 26))
        B.append((num, 500, x0 + 6, 512, x0 + 26))
    return B


def thin_dark(img, r=2):
    """How much darker than its surroundings each pixel is: the thin dark ink
    (lines, letters) of a picture, with broad shading left out."""
    g = od(img).sum(-1)
    g = cv2.GaussianBlur(g, (0, 0), 0.5)
    return np.maximum(g - cv2.morphologyEx(g, cv2.MORPH_OPEN, disk(r)), 0)


# ---------------------------------------------------------------------------
# Text: fitting a face, a size and a spot to painted letters.
# ---------------------------------------------------------------------------

_font_cache = {}


def font(family, italic, px):
    key = (family, italic, int(round(px * 4)))
    f = _font_cache.get(key)
    if f is None:
        f = ImageFont.truetype(os.path.join(FONT_DIR, FONTS[family][1 if italic else 0]), key[2] / 4)
        _font_cache[key] = f
    return f


def runs(text, style, k):
    """The text as (string, size factor) runs.  'caps' is the titles' style, all
    capitals of one size; 'smallcaps' has each word's first letter full size and
    the rest capitals at k of it."""
    if style == 'caps':
        return [(text.upper(), 1.0)]
    if style != 'smallcaps':
        return [(text, 1.0)]
    out = []
    for wi, word in enumerate(text.split(' ')):
        if wi:
            out.append((' ', k))
        if word:
            out.append((word[0].upper(), 1.0))
            if len(word) > 1:
                out.append((word[1:].upper(), k))
    return out


def draw_runs(family, italic, size, rr, scale=4, pad=8):
    """The runs drawn white on black at 'scale' times, the baseline's start at
    (pad, pad + ascent); returns the picture, that origin, and each run's x."""
    fs = [font(family, italic, size * f * scale) for _, f in rr]
    xs, x = [], 0.0
    for (s, _), f in zip(rr, fs):
        xs.append(x)
        x += f.getlength(s)
    asc = max(f.getmetrics()[0] for f in fs)
    desc = max(f.getmetrics()[1] for f in fs)
    W, H = int(x + 2 * pad), int(asc + desc + 2 * pad)
    im = Image.new('L', (W, H), 0)
    dr = ImageDraw.Draw(im)
    oy = pad + asc
    for (s, _), f, xx in zip(rr, fs, xs):
        dr.text((pad + xx, oy), s, font=f, fill=255, anchor='ls')
    return np.asarray(im).astype(np.float32) / 255, (pad, oy), [v / scale for v in xs]


def _bbox(m, t, keep=0.12):
    """The box round m > t, leaving out specks: only pieces at least 'keep' the
    size of the biggest count."""
    b = (m > t).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(b, connectivity=8)
    if n <= 1:
        return None
    big = st[1:, cv2.CC_STAT_AREA].max()
    ok = [i for i in range(1, n) if st[i, cv2.CC_STAT_AREA] >= keep * big]
    xs0 = min(st[i, 0] for i in ok)
    ys0 = min(st[i, 1] for i in ok)
    xs1 = max(st[i, 0] + st[i, 2] for i in ok)
    ys1 = max(st[i, 1] + st[i, 3] for i in ok)
    return xs0, ys0, xs1, ys1


def _target(target, box, scale, m=3):
    """The box's thin ink at 'scale' times, 0..1, and where its top-left is."""
    x0, y0, x1, y1 = box
    X0, Y0, X1, Y1 = max(0, x0 - m), max(0, y0 - m), min(SIZE, x1 + m), min(SIZE, y1 + m)
    big = cv2.resize(target[Y0:Y1, X0:X1].astype(np.float32), ((X1 - X0) * scale, (Y1 - Y0) * scale),
                     interpolation=cv2.INTER_CUBIC)
    big = np.clip(big, 0, None)
    inner = np.zeros_like(big)
    inner[(y0 - Y0) * scale:(y1 - Y0) * scale, (x0 - X0) * scale:(x1 - X0) * scale] = 1
    big = big * inner
    if not (big > 0).any():
        return None, None
    peak = np.percentile(big[big > 0], 99)
    if peak <= 0:
        return None, None
    return np.clip(big / peak, 0, 1), (X0, Y0, X1, Y1)


def _place(tn, pic):
    """Where 'pic' best overlaps 'tn' (pic may hang over its edges): score, x, y."""
    ph, pw = pic.shape
    pad = cv2.copyMakeBorder(tn, ph, ph, pw, pw, cv2.BORDER_CONSTANT, value=0)
    res = cv2.matchTemplate(pad, pic, cv2.TM_CCORR)
    _, _, _, (bx, by) = cv2.minMaxLoc(res)
    px, py = bx - pw, by - ph
    H, W = tn.shape
    canvas = np.zeros_like(tn)
    sx0, sy0, dx0, dy0 = max(0, -px), max(0, -py), max(0, px), max(0, py)
    w, h = min(pw - sx0, W - dx0), min(ph - sy0, H - dy0)
    if w > 0 and h > 0:
        canvas[dy0:dy0 + h, dx0:dx0 + w] = pic[sy0:sy0 + h, sx0:sx0 + w]
    den = math.sqrt(float((canvas * canvas).sum()) * float((tn * tn).sum())) or 1.0
    # overlap over the union: ink the drawing lacks costs as much as ink it adds
    return float((canvas * tn).sum()) / den, px, py, canvas


def fit_text(target, box, text, style, families, italic, k=0.8, scale=4, size=None, sx=None):
    """Fit the text to 'target' (thin dark ink, 512 sized) inside box: a face, a
    size, a horizontal stretch and a spot.  'size' and 'sx' fix those instead.
    Returns {family, size, sx, x, y (the baseline's start), score, mask}."""
    tn, (X0, Y0, X1, Y1) = _target(target, box, scale)
    if tn is None:
        return None
    tb = _bbox(tn, 0.3)
    if tb is None:
        return None
    th = tb[3] - tb[1]
    tw = tb[2] - tb[0]
    rr = runs(text, style, k)
    best = None
    for fam in families:
        if size is None:
            probe, _, _ = draw_runs(fam, italic, 10, rr, scale)
            pb = _bbox(probe, 0.3)
            if pb is None:
                continue
            # from the height of the ink, and from its width: a stroke that runs
            # into the box spoils one of them, seldom both
            s0 = 10 * th / max(1, pb[3] - pb[1])
            s1 = 10 * tw / max(1, pb[2] - pb[0])
            sizes = sorted({round(g * f, 3) for g in (s0, s1) for f in (0.92, 0.96, 1.0, 1.04, 1.08)})
        else:
            sizes = [size]
        for s in sizes:
            pic0, (ox0, oy), _ = draw_runs(fam, italic, s, rr, scale)
            b = _bbox(pic0, 0.3)
            if b is None:
                continue
            if sx is None:
                s_x = float(np.clip(tw / max(1, b[2] - b[0]), 0.85, 1.18))
                stretches = sorted({round(s_x, 3), 1.0})
            else:
                stretches = [sx]
            for st_ in stretches:
                pic, ox = pic0, ox0
                if abs(st_ - 1) > 1e-3:
                    pic = cv2.resize(pic0, (max(1, int(round(pic0.shape[1] * st_))), pic0.shape[0]),
                                     interpolation=cv2.INTER_AREA)
                    ox = ox0 * st_
                sc, px, py, canvas = _place(tn, pic)
                if best is None or sc > best['score']:
                    best = dict(family=fam, italic=italic, style=style, k=k, size=s, sx=st_, score=sc,
                                x=X0 + (px + ox) / scale, y=Y0 + (py + oy) / scale, text=text, runs=rr,
                                mask=(Y0, X0, cv2.resize(canvas, (X1 - X0, Y1 - Y0), interpolation=cv2.INTER_AREA)))
    return best


def text_svg(t, color):
    esc = lambda s: s.replace('&', '&amp;').replace('<', '&lt;').replace("'", '&#39;')
    fam = t['family']
    st = ' font-style="italic"' if t['italic'] else ''
    if len(t['runs']) == 1:
        inner = esc(t['runs'][0][0])
    else:
        inner = ''.join(f'<tspan font-size="{t["size"] * f:.2f}">{esc(s)}</tspan>' for s, f in t['runs'])
    return (f'<text transform="translate({t["x"]:.2f} {t["y"]:.2f}) scale({t["sx"]:.3f} 1)" '
            f'font-family="{fam}" font-size="{t["size"]:.2f}"{st} fill="{hexc(color)}" '
            f'xml:space="preserve">{inner}</text>')


def text_candidates(src, base):
    """Boxes round what looks like lines of text: small thin glyphs in a row."""
    th = thin_dark(ink_of(src, base))
    m = (th > 0.22).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m, connectivity=8)
    glyph = np.zeros_like(m)
    for i in range(1, n):
        x, y, w, h, a = st[i]
        if 2 <= h <= 13 and w <= 14 and a >= 3:
            glyph[lab == i] = 1
    grow = cv2.dilate(glyph, cv2.getStructuringElement(cv2.MORPH_RECT, (7, 3)))
    n, lab, st, _ = cv2.connectedComponentsWithStats(grow, connectivity=8)
    boxes = []
    for i in range(1, n):
        x, y, w, h, a = st[i]
        if w >= 10 and h >= 4:
            boxes.append([int(x + 2), int(y + 1), int(x + w - 2), int(y + h - 1)])
    boxes.sort(key=lambda b: (b[1] // 8, b[0]))
    return boxes
