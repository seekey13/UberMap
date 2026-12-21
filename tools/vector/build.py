"""UberMap - build vector zone maps.  See tools/vector/README.md.

    python tools/vector/build.py base             families, paper, frame, compass, ribbon, arrow
    python tools/vector/build.py boxes KEY...     where text seems to be, to write labels from
    python tools/vector/build.py icons [KEY...]   match the shop icons to the components (city maps)
    python tools/vector/build.py map [KEY...]     vector maps (default: every map in maps.json)
    python tools/vector/build.py review           the side-by-side review page
    python tools/vector/build.py all              base, map, review

Reads the game's maps from build/raw (tools/vector/dump.lua writes them) and
writes everything under build/.  --build names another folder.
"""

import argparse
import json
import math
import os
import subprocess
import sys
import time
import base64
import html

import numpy as np
import cv2
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vector as V  # noqa: E402
import components as C  # noqa: E402
import mesh as Mh  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
SEEDS = {'city': '245_0'}        # a map whose frame stands for its family
COMPASS_SPOTS = [(380, 368), (28, 368)]  # where the main family's compass sits, top-left of its box
COMPASS_BOX = (102, 110)
# where most of a family's maps put the title ribbon, so its median paper keeps a ghost of it
BANNER_ZONE = {'main': (110, 36, 402, 100), 'city': (110, 36, 430, 100)}


def kmeans(data, k, iters, eps, attempts):
    """cv2.kmeans from k-means++ starts, seeded the same on every call: its
    result hangs on its own data alone, not on what ran before it (one run's
    maps share OpenCV's generator)."""
    cv2.setRNGSeed(1)
    return cv2.kmeans(data, k, None, (cv2.TERM_CRITERIA_EPS + cv2.TERM_CRITERIA_MAX_ITER, iters, eps),
                      attempts, cv2.KMEANS_PP_CENTERS)


def load_maps_json():
    with open(os.path.join(HERE, 'maps.json'), encoding='utf-8') as f:
        return json.load(f)


def median_of(paths, rows=64):
    """Per-pixel median of many 512 pictures, a band of rows at a time."""
    out = np.zeros((V.SIZE, V.SIZE, 3), np.float32)
    for y in range(0, V.SIZE, rows):
        band = np.stack([np.asarray(Image.open(p).convert('RGB'))[y:y + rows] for p in paths])
        out[y:y + rows] = np.median(band, axis=0) / 255
    return out


def erase(src, base, mask, r=2):
    """src with what is under mask painted over from around it, in the ink alone:
    the paper and the grid under a word or a leader stay as they are."""
    ratio = np.clip(src / np.maximum(base, 1e-3), 0, 1.5) / 1.5
    return np.clip(inpaint(ratio, mask, r) * 1.5 * base, 0, 1)


def footprint(drawn, r=1):
    """Where a part drawn over white (a compass, a ribbon) puts any ink, a pixel
    wider all round."""
    return cv2.dilate((V.od(drawn).sum(-1) > 0.05).astype(np.uint8), V.disk(r))


def inpaint(img, mask, r=3):
    u8 = np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8)
    res = cv2.inpaint(u8, mask.astype(np.uint8), r, cv2.INPAINT_TELEA)
    return res.astype(np.float32) / 255


# ---------------------------------------------------------------------------
# base: families, their paper, the frame, the compass.
# ---------------------------------------------------------------------------

def cmd_base(a):
    raw, out = a.raw, os.path.join(a.build, 'base')
    os.makedirs(out, exist_ok=True)
    idx = V.read_index(raw)
    keys = sorted(k for k, r in idx.items() if r['w'] == '512' and not k.startswith('-'))
    path = lambda k: os.path.join(raw, k + '.png')
    t0 = time.time()
    t_all = median_of([path(k) for k in keys])
    seeds = {f: V.load_rgb(path(k)) for f, k in SEEDS.items()}
    fam = {}
    for k in keys:
        img = V.load_rgb(path(k))
        if V.band_match(img, t_all) >= 0.8:
            fam[k] = 'main'
            continue
        for f, s in seeds.items():
            if V.band_match(img, s) >= 0.6:
                fam[k] = f
                break
    groups = {}
    for k, f in fam.items():
        groups.setdefault(f, []).append(k)
    print('families:', {f: len(v) for f, v in groups.items()}, 'of', len(keys), 'maps; %.0fs' % (time.time() - t0))

    # the compass, from the main family's template, and which spot each main map has it in
    T = {f: median_of([path(k) for k in v]) for f, v in groups.items()}
    gx = lambda im: cv2.cvtColor((im * 255).astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    cx, cy = COMPASS_SPOTS[0]
    cw, ch = COMPASS_BOX
    glyph = gx(T['main'])[cy:cy + ch, cx:cx + cw]
    spot = {}
    for k in groups['main']:
        g = gx(V.load_rgb(path(k)))
        sc = [float(cv2.matchTemplate(g[y - 4:y + ch + 4, x - 4:x + cw + 4], glyph, cv2.TM_CCOEFF_NORMED).max())
              for x, y in COMPASS_SPOTS]
        spot[k] = int(np.argmax(sc)) if max(sc) > 0.6 else -1
    left = [k for k, s in spot.items() if s == 1]
    print('compass: %d right, %d left, %d none' % (sum(s == 0 for s in spot.values()), len(left),
                                                    sum(s == -1 for s in spot.values())))

    frame_rects = V.frame_rects()
    fmask = np.zeros((V.SIZE, V.SIZE), bool)
    for _, _, x0, y0, x1, y1 in frame_rects:
        fmask[y0:y1, x0:x1] = True
    families = {}
    for f, t in T.items():
        paper = t.copy()
        if f == 'main':
            # under the right-hand compass: the maps that put it on the left show bare paper there
            m = 8
            box = (slice(cy - m, cy + ch + m), slice(cx - m, cx + cw + m))
            under = median_of([path(k) for k in left])
            paper[box] = under[box]
        # letters of the rulers
        th = V.thin_dark(t)
        lmask = np.zeros_like(fmask)
        for _, x0, y0, x1, y1 in V.ruler_boxes():
            lmask[y0:y1, x0:x1] |= (th[y0:y1, x0:x1] > 0.12) & (t[y0:y1, x0:x1].max(-1) > 0.35)
        lmask = cv2.dilate(lmask.astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
        mask = fmask | lmask
        # whatever compass and banner the median kept
        if f != 'main':
            g = gx(t)
            r = cv2.matchTemplate(g, glyph, cv2.TM_CCOEFF_NORMED)
            _, sc, _, (px, py) = cv2.minMaxLoc(r)
            if sc > 0.6:
                cm = np.zeros_like(fmask)
                th4 = V.thin_dark(t, r=5)
                cm[py - 4:py + ch + 4, px - 4:px + cw + 4] = True
                mask |= cv2.dilate((cm & (th4 > 0.08)).astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
                print(f'{f}: compass in the template at ({px}, {py}), {sc:.2f}')
        if f in BANNER_ZONE:
            x0, y0, x1, y1 = BANNER_ZONE[f]
            bm = np.zeros_like(fmask)
            bm[y0:y1, x0:x1] = V.thin_dark(t)[y0:y1, x0:x1] > 0.05
            mask |= cv2.dilate(bm.astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
        mask &= t.max(-1) > 0.3            # the burnt edges stay as they are
        paper = np.where(mask[..., None], inpaint(paper, mask), paper)
        V.save_rgb(os.path.join(out, f'paper-{f}.png'), paper)
        V.save_rgb(os.path.join(out, f'template-{f}.png'), t)

        # the frame: each piece's colour is what it multiplies the paper by
        ratio = V.ink_of(t, paper)
        rects = []
        for kind, side, x0, y0, x1, y1 in frame_rects:
            c = np.median(ratio[y0:y1, x0:x1].reshape(-1, 3), axis=0)
            if c.min() < 0.985:
                rects.append(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" fill="{V.hexc(c)}"/>')
        # the ruler's letters are one face at one size: find those on the top row,
        # which no torn edge reaches, then place every letter in them
        letters = []
        target = V.thin_dark(V.ink_of(t, paper, dark=0.5))
        top = [b for b in V.ruler_boxes() if b[2] == 0]
        best = None
        for fam_ in V.FONTS:
            for size in np.arange(7.0, 12.01, 0.25):
                fits = [V.fit_text(target, b[1:], b[0], 'roman', [fam_], False, size=size, sx=1.0) for b in top]
                sc = float(np.mean([ft['score'] for ft in fits if ft]))
                if best is None or sc > best[0]:
                    best = (sc, fam_, float(size))
        _, face, size = best
        refit = []
        for text, x0, y0, x1, y1 in V.ruler_boxes():
            ft = V.fit_text(target, (x0, y0, x1, y1), text, 'roman', [face], False, size=size, sx=1.0)
            if ft is not None:
                ft['side'] = 'top' if y0 == 0 else 'bottom' if y0 == 500 else 'left' if x0 == 0 else 'right'
                refit.append(ft)
        cols = []
        for ft in refit:
            y0m, x0m, mk = ft['mask']
            sel = mk > 0.6
            reg = ratio[y0m:y0m + mk.shape[0], x0m:x0m + mk.shape[1]]
            if sel.sum() > 2:
                cols.append(np.median(reg[sel], axis=0))
        c = np.median(np.array(cols), axis=0)     # one ink for the whole ruler
        # a regular layout: each side's numbers share a column, each row's letters a baseline
        sides = {}
        for ft in refit:
            sides.setdefault(ft['side'], []).append(ft)
        for side, fts in sides.items():
            if side in ('top', 'bottom'):
                v = float(np.median([ft['y'] for ft in fts]))
                for ft in fts:
                    ft['y'] = v
            else:   # numbers are centred on their column, one or two digits alike
                w = {id(ft): V.font(face, False, size).getlength(ft['text']) for ft in fts}
                mid = float(np.median([ft['x'] + w[id(ft)] / 2 for ft in fts]))
                for ft in fts:
                    ft['x'] = mid - w[id(ft)] / 2
        for ft in refit:
            letters.append(V.text_svg(ft, c))
        svg = f'<g id="frame" style="mix-blend-mode:multiply">{"".join(rects)}<g id="ruler">{"".join(letters)}</g></g>'
        with open(os.path.join(out, f'frame-{f}.svg.part'), 'w', encoding='utf-8') as fo:
            fo.write(svg)
        families[f] = {'maps': len(groups[f]), 'ruler_face': face, 'ruler_size': round(size, 2),
                       'ruler_fit': round(float(np.mean([ft['score'] for ft in refit])), 3)}
        print(f'{f}: {len(rects)} frame pieces, ruler in {face} {size:.1f}, fit {families[f]["ruler_fit"]}')

    clean_paper(out, T)
    # one frame for every map: the families share its design, and the city
    # family's is measured where nothing is burnt
    with open(os.path.join(out, 'frame.svg.part'), 'w', encoding='utf-8') as fo:
        fo.write(open(os.path.join(out, 'frame-city.svg.part'), encoding='utf-8').read())

    # the compass and the title ribbon: standard parts, drawn from geometry and
    # fitted to the main family, over its bare paper and frame
    white = '<rect width="512" height="512" fill="white"/>'
    frame_f = V.render(V.svg_doc(white + open(os.path.join(out, 'frame.svg.part'), encoding='utf-8').read()
                                 .replace('mix-blend-mode:multiply', '')), background='white')
    base_main = V.load_rgb(os.path.join(out, 'paper-main.png')) * frame_f
    cp, ink, fill = fit_compass(V.ink_of(T['main'], base_main))
    with open(os.path.join(out, 'compass.svg.part'), 'w', encoding='utf-8') as fo:
        fo.write(C.compass_svg(cp, V.hexc(ink), V.hexc(fill)))
    cp['ink'], cp['fill'] = V.hexc(ink), V.hexc(fill)
    ribbon = fit_ribbon(raw, groups['main'], base_main)
    # the exit arrow, from every fourth main map (more gives the same answer),
    # with the compass's points out of the way
    def compass_of(k):
        if spot.get(k, -1) < 0:
            return []
        x, y = COMPASS_SPOTS[spot[k]]
        return [(x - 6, y - 6, x + cw + 6, y + ch + 6)]
    arrow = fit_arrow_shape(raw, groups['main'][::4], base_main, compass_of)
    with open(os.path.join(out, 'families.json'), 'w') as fo:
        json.dump({'families': families, 'map_family': fam, 'compass_spot': spot,
                   'compass_origin': COMPASS_SPOTS[0], 'compass': cp, 'ribbon': ribbon, 'arrow': arrow}, fo,
                  indent=1)


def clean_paper(out, T, reach=48):
    """One paper for every map, its edge clean: no burns, no tears, no border.
    The main family's paper is the median of 589 maps, so its grain is the
    cleanest, but its edges are burnt and torn; the city family's is the same
    parchment, unburnt.  So: the main paper, with every burnt spot near the
    edge taken from the city paper, then anything still dark at the edge (the
    city's ruled border, and what painting the ruler letters out pulled in from
    it) painted over from the paper beside it.  Writes paper.png, and
    burnt-main.png: the spots a main map's own picture is cleaned at."""
    pm = V.load_rgb(os.path.join(out, 'paper-main.png'))
    pc = V.load_rgb(os.path.join(out, 'paper-city.png'))
    near = np.zeros(pm.shape[:2], bool)
    near[:reach] = near[-reach:] = True
    near[:, :reach] = near[:, -reach:] = True
    burnt = (np.abs(pm - pc).max(-1) > 18 / 255) & near
    burnt = cv2.dilate(burnt.astype(np.uint8), V.disk(2)).astype(bool)
    w = np.clip(cv2.GaussianBlur(burnt.astype(np.float32), (0, 0), 1.5) * 1.5, 0, 1)[..., None]
    paper = pm * (1 - w) + pc * w
    edge = np.zeros_like(near)
    edge[:3] = edge[-3:] = True
    edge[:, :3] = edge[:, -3:] = True
    dark = ((paper.mean(-1) < 0.62) & near) | edge
    dark = cv2.dilate(dark.astype(np.uint8), V.disk(2)).astype(bool)
    paper = np.where(dark[..., None], inpaint(paper, dark, 5), paper)
    # the outermost strip, mirrored from the paper just inside it, so the grain runs on
    k = 6
    paper[:k] = paper[2 * k - 1:k - 1:-1]
    paper[-k:] = paper[-k - 1:-2 * k - 1:-1]
    paper[:, :k] = paper[:, 2 * k - 1:k - 1:-1]
    paper[:, -k:] = paper[:, -k - 1:-2 * k - 1:-1]
    V.save_rgb(os.path.join(out, 'paper.png'), paper)
    cv2.imwrite(os.path.join(out, 'burnt-main.png'), ((burnt | dark) * 255).astype(np.uint8))
    print('paper: one for every map; %d burnt and %d dark edge pixels cleaned' % (burnt.sum(), dark.sum()))
    return ''


def _grey(o):
    return V.hexc([np.exp(-o)] * 3)


def _hue(ratio, sel):
    """How the ink's density splits over red, green and blue where 'sel' is: a
    colour of any strength is exp(-3 * od * hue)."""
    d = V.od(ratio[sel]).sum(0)
    return d / max(float(d.sum()), 1e-6)


def fit_compass(ratio):
    """The compass's measurements, fitted to the main template's compass: drawn
    grey and compared by optical density over the compass and nothing near it.
    Returns them, and the colours of its lines and of its points' dark halves."""
    from scipy.optimize import minimize
    P0 = dict(C.COMPASS)
    cx, cy = P0['cx'], P0['cy']
    x0, y0, n = int(cx) - 66, int(cy) - 72, 140
    target = V.od(ratio[y0:y0 + n, x0:x0 + n]).mean(-1)
    yy, xx = np.mgrid[0:n, 0:n]
    px, py = xx + x0 + 0.5 - cx, yy + y0 + 0.5 - cy
    # the rings, and a lane along each spike: north's is longer; south's stops
    # short of the ruler's ticks under it
    roi = ((np.hypot(px, py) < 34) | ((np.abs(px) < 7) & (py > -66) & (py < 52))
           | ((np.abs(py) < 7) & (np.abs(px) < 54)))
    keys = ['cx', 'cy', 'r_outer', 'w_outer', 'r_inner', 'w_inner', 'notch', 'w_point', 'spike_half', 'w_spike',
            'tip_north', 'tip', 'diag_tip', 'diag_base', 'w_diag']

    def unpack(v):
        P = dict(P0)
        P.update(zip(keys, (float(x) for x in v)))
        return P, float(v[-2]), float(v[-1])

    def draw(v):
        P, oi, of = unpack(v)
        return V.od(V.render_window(C.compass_svg(P, _grey(oi), _grey(of)), x0, y0, n, n)).mean(-1)

    def loss(v):
        P = unpack(v)[0]
        if min(P[k] for k in keys if k.startswith('w_')) < 0.3:
            return 1e3
        return float(((draw(v) - target)[roi] ** 2).mean())
    v0 = [P0[k] for k in keys] + [P0['od_ink'], P0['od_fill']]
    e0 = loss(v0)
    res = minimize(loss, v0, method='Powell', options={'maxiter': 6, 'xtol': 0.01, 'ftol': 1e-6})
    P, oi, of = unpack(res.x)
    hue = _hue(ratio[y0:y0 + n, x0:x0 + n], roi & (draw(res.x) > 0.3))
    P = {k: round(v, 2) for k, v in P.items()}
    P['od_ink'], P['od_fill'] = round(oi, 3), round(of, 3)
    print(f'compass: fitted, error {e0:.4f} -> {res.fun:.4f}')
    return P, np.exp(-3 * oi * hue), np.exp(-3 * of * hue)


# the title ribbon's two ends as templates: what each looks like, and where in
# it the band's outer top corner is
_RIB_L, _RIB_R = (36, 6), (30, 6)


def ribbon_templates(R):
    width = 300
    g = C.ribbon_svg(40, 10, width, R, _grey(1.2), _grey(0.6), _grey(0.2))
    od = V.od(V.render(V.svg_doc('<rect width="512" height="512" fill="white"/>' + g),
                       background='white')).sum(-1).astype(np.float32)
    L = od[10 - _RIB_L[1]:10 + 50, 40 - _RIB_L[0]:40 + 30]
    Rt = od[10 - _RIB_R[1]:10 + 50, 40 + width - _RIB_R[0]:40 + width + 36]
    return L, Rt


def find_ribbon(odm, tpl, min_score=0.5):
    """Where a map's title ribbon is, from its ink as summed OD: the band's outer
    top-left corner, its width to the top-right one, and how well the worse of
    its two ends matched.  None if it has none."""
    L, Rt = tpl
    r = cv2.matchTemplate(odm, L, cv2.TM_CCOEFF_NORMED)
    _, sl, _, (mx, my) = cv2.minMaxLoc(r)
    if sl < min_score:
        return None
    ya = max(0, my - 2)
    xa = mx + L.shape[1] + 30
    band = odm[ya:my + Rt.shape[0] + 2, xa:]
    if band.shape[1] < Rt.shape[1] or band.shape[0] < Rt.shape[0]:
        return None
    rr = cv2.matchTemplate(band, Rt, cv2.TM_CCOEFF_NORMED)
    _, sr, _, (qx, qy) = cv2.minMaxLoc(rr)
    if sr < min_score:
        return None
    x, y = mx + _RIB_L[0], my + _RIB_L[1]
    return x, y, xa + qx + _RIB_R[0] - x, round(float(min(sl, sr)), 3)


def fit_ribbon(raw, keys, base):
    """The ribbon's line weights and colours, fitted to the median of its left
    end over every map that has one (the right end is the same, mirrored)."""
    from scipy.optimize import minimize
    R = dict(C.RIBBON)
    tpl = ribbon_templates(R)
    X0, Y0, W, H = -40, -10, 76, 62
    ends, widths = [], []
    for k in keys:
        ratio = V.ink_of(V.load_rgb(os.path.join(raw, k + '.png')), base)
        f = find_ribbon(V.od(ratio).sum(-1).astype(np.float32), tpl, 0.6)
        if f is None or f[0] + X0 < 0 or f[1] + Y0 < 0:
            continue
        x, y, w, _ = f
        ends.append(ratio[y + Y0:y + Y0 + H, x + X0:x + X0 + W])
        widths.append(w)
    med = np.median(np.array(ends), 0)
    target = V.od(med).mean(-1)

    def draw(v):
        Q = {'w_dark': v[0], 'w_light': v[1]}
        g = C.ribbon_svg(v[5], v[6], 177, Q, _grey(v[2]), _grey(v[3]), _grey(v[4]))
        return V.od(V.render_window(g, X0, Y0, W, H)).mean(-1)

    def loss(v):
        if min(v[0], v[1]) < 0.3:
            return 1e3
        return float(((draw(v) - target) ** 2).mean())
    v0 = [R['w_dark'], R['w_light'], 0.4, 0.2, 0.1, 0.0, 0.0]
    e0 = loss(v0)
    res = minimize(loss, v0, method='Powell', options={'maxiter': 6, 'xtol': 0.01, 'ftol': 1e-7})
    v = [float(t) for t in res.x]
    hue = _hue(med, draw(res.x) > 0.25)
    out = {'w_dark': round(v[0], 2), 'w_light': round(v[1], 2), 'dx': round(v[5], 2), 'dy': round(v[6], 2),
           'dark': V.hexc(np.exp(-3 * v[2] * hue)), 'light': V.hexc(np.exp(-3 * v[3] * hue)),
           'shade': V.hexc(np.exp(-3 * v[4] * hue)), 'maps': len(ends),
           'widths': [int(min(widths)), int(max(widths))]}
    print(f'ribbon: on {len(ends)} of {len(keys)} maps, {out["widths"][0]}-{out["widths"][1]} wide; '
          f'fitted, error {e0:.4f} -> {res.fun:.4f}')
    return out


# ---------------------------------------------------------------------------
# Exit arrows: one head on a straight shaft, pointing any way, in any ink.
# ---------------------------------------------------------------------------

ARROW_STEP = 5      # degrees between the turns an arrow is looked for at
ARROW_R = 10        # half the side of the window it is looked for with


def _at(img, p):
    """img at the point p in map units, where a pixel's centre is at +0.5."""
    return _bilinear(img, p[0] - 0.5, p[1] - 0.5)


def arrow_templates(A):
    """The arrow's head and the start of its shaft, drawn grey at every
    ARROW_STEP degrees: (its direction, its summed OD, where its tip is)."""
    out = []
    n = 2 * ARROW_R + 1
    for deg in range(0, 360, ARROW_STEP):
        u = np.array([math.cos(math.radians(deg)), math.sin(math.radians(deg))])
        tip = 50 + u * A['head'] / 2
        g = f'<defs>{C.arrow_head(A)}</defs>' + C.arrow_svg(tip, tip - u * (A['head'] + 7), A, _grey(A['od']))
        od = V.od(V.render_window(g, 50 - ARROW_R, 50 - ARROW_R, n, n)).sum(-1).astype(np.float32)
        out.append((u, od, tip - (50 - ARROW_R)))
    return out


def arrow_candidates(odm, tpls, min_score):
    """Where something like the arrow's head is, best first: (score, tip, direction)."""
    best = arg = None
    for i, (_, T, _) in enumerate(tpls):
        r = cv2.matchTemplate(odm, T, cv2.TM_CCOEFF_NORMED)
        if best is None:
            best, arg = r, np.zeros(r.shape, np.int32)
        else:
            m = r > best
            best = np.where(m, r, best)
            arg[m] = i
    peak = (best >= cv2.dilate(best, np.ones((5, 5), np.uint8))) & (best > min_score)
    ys, xs = np.nonzero(peak)
    out = [(float(best[y, x]), np.array([x, y], float) + tpls[arg[y, x]][2], tpls[arg[y, x]][0])
           for y, x in zip(ys, xs)]
    return sorted(out, key=lambda c: -c[0])


def _across(odm, p, n, reach):
    """The ink summed along a line through p, 'reach' either way along n: how
    wide a stroke is there, times its ink."""
    return 0.5 * sum(_at(odm, p + n * o) for o in np.arange(-reach, reach + 0.01, 0.5))


def _arrow_head(odm, tip, u, A):
    """Whether a head is really there, at 'tip' pointing along u: ink on its
    axis, as wide near its back as the head is there, only as wide as the
    shaft behind it, and none in front of the tip.  A shaft's bare end, a thick
    line or a blot fails.  Widths are measured across, not at points, so a
    direction a few degrees out (the templates' step) still passes.  Returns
    the ink on its axis, or None."""
    n = np.array([-u[1], u[0]])
    L, h, b, w = A['head'], A['half'], A['barb'], A['w_shaft']
    axis = float(np.median([_at(odm, tip - u * t) for t in np.linspace(1.5, L, 6)]))
    if axis < 0.3:
        return None
    t = 0.85 * L
    head = _across(odm, tip - u * t, n, h + 1) / axis
    shaft = _across(odm, tip - u * (L + b + 3), n, h + 1) / axis
    front = _at(odm, tip + u * 2.5)
    if head < 0.7 * 2 * h * t / (L + b) or shaft > 1.6 * w or front > 0.35 * axis:
        return None
    return axis


def _seg_dist(p, a, b):
    """How far the point p is from the segment a-b."""
    ab = b - a
    t = min(max(float((p - a) @ ab) / max(float(ab @ ab), 1e-9), 0.0), 1.0)
    return float(np.hypot(*(p - a - t * ab)))


def _hue_at(od3, p):
    """How the ink's density at p splits over red, green and blue."""
    c = np.array([_at(od3[..., k], p) for k in range(3)])
    return c / max(float(c.sum()), 1e-6)


def _arrow_shaft(od3, tip, u, A, hue, keep, gap=2.5, most=200):
    """Where an arrow's shaft ends: followed back from its head half a pixel at
    a time, re-centred on its ink and re-aimed from the tip, for as long as that
    ink keeps the head's colour (a street the arrow carries on is not its
    shaft), across gaps of up to 'gap'."""
    odm = od3.sum(-1)
    tol = 0.2
    cur = good = tip - u * A['head']
    d, miss, t = -u, 0.0, 0.0
    while t < most:
        t += 0.5
        n = np.array([-d[1], d[0]])
        q = cur + d * 0.5
        v, o = max((_at(odm, q + n * o), o) for o in np.arange(-1.0, 1.01, 0.25))
        if v >= keep and np.abs(_hue_at(od3, q + n * o) - hue).sum() < tol:
            cur = good = q + n * o * 0.5
            miss = 0.0
            d = _unit(good - tip)
        else:
            cur, miss = q, miss + 0.5
            if miss > gap:
                break
    return good


ARROW_SHAPE = ('head', 'half', 'barb', 'w_shaft')


def fit_arrow(od1, tip, tail, A, shape=False):
    """An arrow's tip, tail and ink fitted to the picture's mean OD, drawn grey
    and compared over its own lane (a line crossing it counts for little).
    shape=True fits the head and shaft's measurements as well.  Returns
    (measurements, tip, tail, its OD, the error, the lane, the drawing)."""
    from scipy.optimize import minimize
    tip, tail = np.asarray(tip, float), np.asarray(tail, float)
    u = _unit(tip - tail)
    m = A['head'] + A['half'] + 4
    x0 = int(max(0, math.floor(min(tip[0], tail[0]) - m)))
    y0 = int(max(0, math.floor(min(tip[1], tail[1]) - m)))
    x1 = int(min(V.SIZE, math.ceil(max(tip[0], tail[0]) + m)))
    y1 = int(min(V.SIZE, math.ceil(max(tip[1], tail[1]) + m)))
    target = od1[y0:y1, x0:x1]
    yy, xx = np.mgrid[y0:y1, x0:x1] + 0.5
    a, b = tail - u * 2, tip + u * 2
    ab = b - a
    t = np.clip(((xx - a[0]) * ab[0] + (yy - a[1]) * ab[1]) / float(ab @ ab), 0, 1)
    lane = np.hypot(xx - a[0] - t * ab[0], yy - a[1] - t * ab[1]) <= A['half'] + 2
    keys = ['tx', 'ty', 'deg', 'len', 'od'] + (list(ARROW_SHAPE) if shape else [])

    def unpack(v):
        Q = dict(A)
        Q.update({k: float(x) for k, x in zip(keys[5:], v[5:])})
        w = np.array([math.cos(math.radians(v[2])), math.sin(math.radians(v[2]))])
        p = np.array([v[0], v[1]])
        return Q, p, p - w * v[3], float(v[4])

    def draw(v):
        Q, p, q, o = unpack(v)
        g = f'<defs>{C.arrow_head(Q)}</defs>' + C.arrow_svg(p, q, Q, _grey(o))
        return V.od(V.render_window(g, x0, y0, x1 - x0, y1 - y0)).mean(-1)

    def loss(v):
        Q = unpack(v)[0]
        if min(Q['half'], Q['w_shaft'], Q['head']) < 0.3 or Q['barb'] < -1 or v[3] < Q['head']:
            return 1e3
        return float(np.minimum((draw(v) - target) ** 2, 0.09)[lane].mean())
    v0 = [tip[0], tip[1], math.degrees(math.atan2(u[1], u[0])), float(np.hypot(*(tip - tail))), A['od']]
    v0 += [A[k] for k in ARROW_SHAPE] if shape else []
    res = minimize(loss, v0, method='Powell', options={'maxiter': 4, 'xtol': 0.01, 'ftol': 1e-6})
    Q, p, q, o = unpack(res.x)
    return Q, p, q, o, float(res.fun), (y0, x0, lane), draw(res.x)


def given_arrow(ratio, tip, tail, A):
    """An arrow whose tip and tail the map's data gives, fitted as find_arrows
    fits one it found, in the ink that is there."""
    od3 = V.od(ratio)
    _, p, q, o, err, (y0, x0, lane), drawn = fit_arrow(od3.mean(-1), tip, tail, A)
    dark = lane & (drawn > 0.5 * o)
    hue = (_hue(ratio[y0:y0 + lane.shape[0], x0:x0 + lane.shape[1]], dark) if dark.any()
           else _hue_at(od3, np.asarray(tip, float) - _unit(np.asarray(tip, float) - tail) * A['head'] * 0.6))
    return {'tip': p, 'tail': q, 'od': o, 'hue': hue, 'score': 1.0, 'error': err}


def fit_arrow_shape(raw, keys, base, hide=None, most=40):
    """The arrow's measurements, from the game's own: the clearest arrow of each
    map that points straight up, down, left or right (so no turn blurs it),
    each fitted head and shaft alike, and the median of every measurement over
    the best 'most' of them.  hide(key) gives boxes to leave out (a compass)."""
    A = dict(C.ARROW)
    tpls = [t for t in arrow_templates(A) if np.abs(t[0]).max() > 0.999]
    found = []
    for k in keys:
        ratio = V.ink_of(V.load_rgb(os.path.join(raw, k + '.png')), base)
        for x0, y0, x1, y1 in (hide(k) if hide else []):
            ratio[y0:y1, x0:x1] = 1
        got = find_arrows(ratio, A, {'arrow_score': 0.85}, tpls)
        if got:
            found.append((got[0]['score'], k, got[0], V.od(ratio).mean(-1)))
    found = sorted(found, key=lambda f: -f[0])[:most]
    fits = []
    for _, k, ar, od1 in found:
        Q, p, q, o, err, _, _ = fit_arrow(od1, ar['tip'], ar['tail'], A, shape=True)
        fits.append([Q[s] for s in ARROW_SHAPE] + [o, err])
    if not fits:
        print(f'arrow: none found on {len(keys)} maps; keeping the measured one')
        return dict(C.ARROW)
    fits = np.array(fits)
    out = {s: round(float(np.median(fits[:, i])), 2) for i, s in enumerate(ARROW_SHAPE)}
    out['od'] = round(float(np.median(fits[:, len(ARROW_SHAPE)])), 3)
    spread = {s: round(float(np.percentile(fits[:, i], 75) - np.percentile(fits[:, i], 25)), 2)
              for i, s in enumerate(ARROW_SHAPE)}
    print(f'arrow: {len(found)} of the arrows on {len(keys)} maps fitted: {out}; spread (IQR) {spread}, '
          f'error {np.median(fits[:, -1]):.4f}')
    out['maps'] = len(found)
    return out


def find_arrows(ratio, A, cfg, tpls=None, avoid=()):
    """The arrows on a map: each head the templates find that passes for one,
    its shaft followed back to where its colour ends, then the two fitted.  A
    head in one of the 'avoid' boxes (a label's) is a letter, not an arrow.
    Returns, best first, dicts of tip, tail, OD, hue and score."""
    od3 = V.od(ratio)
    odm = od3.sum(-1).astype(np.float32)
    od1 = od3.mean(-1)
    tpls = tpls or arrow_templates(A)
    found = []
    for sc, tip, u in arrow_candidates(odm, tpls, cfg.get('arrow_score', 0.7)):
        if any(_seg_dist(tip, f['tail'], f['tip']) < 3 for f in found):
            continue
        mid = tip - u * A['head'] / 2
        if any(_box_dist(mid, b) == 0 for b in avoid):
            continue
        axis = _arrow_head(odm, tip, u, A)
        if axis is None:
            continue
        hue = _hue_at(od3, tip - u * A['head'] * 0.6)
        tail = _arrow_shaft(od3, tip, u, A, hue, cfg.get('arrow_keep', 0.2) * axis)
        if np.hypot(*(tip - tail)) < A['head'] + cfg.get('arrow_shaft', 4):
            continue
        _, p, q, o, err, (y0, x0, lane), drawn = fit_arrow(od1, tip, tail, A)
        # fitted, it must still be a head, and hold most of the ink there is
        if 3 * o < 0.6 * axis or _arrow_head(odm, p, _unit(p - q), A) is None:
            continue
        dark = lane & (drawn > 0.5 * o)
        hue = _hue(ratio[y0:y0 + lane.shape[0], x0:x0 + lane.shape[1]], dark) if dark.any() else hue
        found.append({'tip': p, 'tail': q, 'od': o, 'hue': hue, 'score': sc, 'error': err})
    return found


# ---------------------------------------------------------------------------
# boxes: where text seems to be.
# ---------------------------------------------------------------------------

def cmd_boxes(a):
    base_dir = os.path.join(a.build, 'base')
    fams = json.load(open(os.path.join(base_dir, 'families.json')))
    out = os.path.join(a.build, 'boxes')
    os.makedirs(out, exist_ok=True)
    for key in a.keys:
        f = fams['map_family'].get(key, 'main')
        src = V.load_rgb(os.path.join(a.raw, key + '.png'))
        base = V.load_rgb(os.path.join(base_dir, f'template-{f}.png'))
        boxes = V.text_candidates(src, base)
        up = 3
        im = cv2.resize((src * 255).astype(np.uint8), (V.SIZE * up, V.SIZE * up), interpolation=cv2.INTER_CUBIC)
        im = cv2.cvtColor(im, cv2.COLOR_RGB2BGR)
        for i, (x0, y0, x1, y1) in enumerate(boxes):
            cv2.rectangle(im, (x0 * up, y0 * up), (x1 * up, y1 * up), (0, 0, 255), 1)
            cv2.putText(im, str(i), (x0 * up, y0 * up - 2), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (200, 0, 0), 1)
        cv2.imwrite(os.path.join(out, key + '.png'), im)
        with open(os.path.join(out, key + '.json'), 'w') as fo:
            json.dump(boxes, fo)
        print(key, len(boxes), 'boxes')
        for i, b in enumerate(boxes):
            print('  %2d %s' % (i, b))


# ---------------------------------------------------------------------------
# map: one map, vectorised.
# ---------------------------------------------------------------------------

def find_icons(src, base, cfg):
    """The map's icons (a shop's sign: a tile with a navy glyph, or a navy tile):
    each anchored by a compact navy shape, grown out over what differs from the
    paper round it.  Returns the icons' masks and their boxes."""
    ink = V.ink_of(src, base)
    odm = V.od(ink).sum(-1)
    hue = cv2.cvtColor(ink.astype(np.float32), cv2.COLOR_RGB2HSV)[..., 0]
    navy = (odm > cfg.get('icon_od', 1.0)) & (hue >= 180) & (hue < 300)
    ls = cv2.cvtColor(src.astype(np.float32), cv2.COLOR_RGB2LAB)
    lb = cv2.cvtColor(base.astype(np.float32), cv2.COLOR_RGB2LAB)
    differs = np.sqrt(((ls - lb) ** 2).sum(-1)) > cfg.get('icon_de', 12)
    n, lab, st, _ = cv2.connectedComponentsWithStats(navy.astype(np.uint8), connectivity=8)
    icons = []
    for i in range(1, n):
        x, y, w, h, a = st[i]
        if a < cfg.get('icon_min', 30) or w > 20 or h > 20:
            continue
        near = np.zeros_like(navy)
        near[max(0, y - 5):y + h + 5, max(0, x - 5):x + w + 5] = True
        grow = (differs | navy) & near
        k, gl = cv2.connectedComponents(grow.astype(np.uint8), connectivity=8)
        ids = np.unique(gl[lab == i])
        m = np.isin(gl, ids[ids > 0])
        m = V.clean_mask(m, 1, 64)
        ys, xs = np.nonzero(m)
        icons.append((m, (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)))
    # one tile holds several navy pieces (the keys' rings and stems); they grow into the same box
    kept = []
    for m, b in icons:
        cx, cy = (b[0] + b[2]) / 2, (b[1] + b[3]) / 2
        for i, (km, kb) in enumerate(kept):
            if abs(cx - (kb[0] + kb[2]) / 2) < 8 and abs(cy - (kb[1] + kb[3]) / 2) < 8:
                if m.sum() > km.sum():
                    kept[i] = (m, b)
                break
        else:
            kept.append((m, b))
    return kept


def icons_svg(src, icons, cfg, group=True):
    """Each icon in a few flat colours, shared by all the map's icons: lightest
    underneath, each colour a touch wider than its edge so none shows a seam.
    The traced fallback for an icon the library does not know.  group=False
    returns the paths alone, so they can sit in another icon group."""
    if not icons:
        return ''
    ls = cv2.cvtColor(src.astype(np.float32), cv2.COLOR_RGB2LAB)
    allm = np.zeros(src.shape[:2], bool)
    for m, _ in icons:
        allm |= m
    px = ls[allm].astype(np.float32)
    K = int(min(cfg.get('icon_colours', 4), len(px)))
    _, assign, cen = kmeans(px, K, 50, 0.1, 5)
    cls = np.full(src.shape[:2], -1, np.int32)
    cls[allm] = assign.ravel()
    order = np.argsort(-cen[:, 0])
    out = []
    for g in order:
        rgb = cv2.cvtColor(cen[g].reshape(1, 1, 3).astype(np.float32), cv2.COLOR_LAB2RGB).reshape(3)
        field = cv2.GaussianBlur((cls == g).astype(np.float32), (0, 0), 0.5)
        d = V.outline(field, level=0.4, eps=0.06, corner_deg=40, min_area=0.2)
        if d:
            out.append(f'<path fill-rule="evenodd" fill="{V.hexc(np.clip(rgb, 0, 1))}" d="{d}"/>')
    body = ''.join(out)
    if not body:
        return ''
    return f'<g id="icons">{body}</g>' if group else body


# Shop and guild icons are the shared components in components.py.  Each one
# the finder sees is matched against every component at every scale it may be
# drawn at; the closest (in plain colour difference over its tile and shadow)
# is placed.  Above ICON_RMS nothing fits, and the icon is traced instead (the
# game's compression and paper tint leave even a right match near 0.1-0.15).
ICON_RMS = 0.2
ICON_SCALES = tuple(round(float(s), 2) for s in np.arange(0.7, 1.751, 0.05))
_ICON_TPL = {}


def _icon_tile(src, box):
    """A shop tile is a square of cream or of navy.  An exit arrow the finder
    also catches is a thin stroke, and has neither."""
    x0, y0, x1, y1 = box
    c = src[y0:y1, x0:x1]
    if c.size == 0 or min(c.shape[:2]) < 8:
        return False
    L = 0.2126 * c[..., 0] + 0.7152 * c[..., 1] + 0.0722 * c[..., 2]
    return float((L > 0.84).mean()) > 0.17 or float((L < 0.36).mean()) > 0.17


def icon_templates():
    """Every component at every scale: its colours, and a mask of the pixels it
    covers whole (the tile and its shadow), keyed (name, scale)."""
    if _ICON_TPL:
        return _ICON_TPL
    for name, (st, _svg) in C.GLYPHS.items():
        x0, y0, x1, y1 = C.ICON_GRID[st]
        inner = C.icon_inner(name, C.ICON)
        for s in ICON_SCALES:
            n = int(math.ceil((x1 - x0 + 1) * s))
            svg = (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
                   f'width="{n}" height="{n}" viewBox="{x0} {y0} {_fnum(n / s)} {_fnum(n / s)}">{inner}</svg>')
            rgba = V.render(svg, size=n)
            mask = (rgba[..., 3] > 0.99).astype(np.float32)
            _ICON_TPL[(name, s)] = (np.ascontiguousarray(rgba[..., :3]), np.ascontiguousarray(np.dstack([mask] * 3)))
    return _ICON_TPL


def _fnum(v):
    return f'{v:.4f}'.rstrip('0').rstrip('.')


def _icon_window(img, cx, cy, rad):
    """A square of the picture centred on (cx, cy), and the image position of
    its top-left.  The picture is padded, so a tile on the edge still matches."""
    pad = rad + 2
    padded = np.pad(img, ((pad, pad), (pad, pad), (0, 0)), mode='edge')
    ox, oy = int(round(cx)) - rad, int(round(cy)) - rad
    win = padded[oy + pad:oy + pad + 2 * rad, ox + pad:ox + pad + 2 * rad]
    return np.ascontiguousarray(win.astype(np.float32)), ox, oy


def _vertex(a, b, c):
    """Where a parabola through three equally spaced values has its turn, -0.5..0.5."""
    den = a - 2 * b + c
    return float(np.clip(0.5 * (a - c) / den, -0.5, 0.5)) if den > 1e-12 else 0.0


def match_icon(src, box, tpls):
    """The component that sits on this box: its type, the tile's top-left corner
    (x, y) in map pixels, its scale and how far it is off (RMS colour, 0..1)."""
    bx, by = (box[0] + box[2]) / 2.0, (box[1] + box[3]) / 2.0
    win, ox, oy = _icon_window(src, bx, by, 22)
    per = {}     # name -> {scale: (rms, loc, surface)}
    for (name, s), (t, m) in tpls.items():
        if t.shape[0] >= win.shape[0] - 2:
            continue
        res = cv2.matchTemplate(win, t, cv2.TM_SQDIFF, mask=m)
        res = np.nan_to_num(res, nan=1e9, posinf=1e9) / max(float(m.sum()), 1.0)
        v, _, loc, _ = cv2.minMaxLoc(res)
        per.setdefault(name, {})[s] = (math.sqrt(max(v, 0.0)), loc, res)
    if not per:
        return None
    ranked = sorted(per, key=lambda n: min(r[0] for r in per[n].values()))
    name = ranked[0]
    scales = sorted(per[name])
    i = min(range(len(scales)), key=lambda k: per[name][scales[k]][0])
    s = scales[i]
    rms, (px, py), res = per[name][s]
    ds = 0.0
    if 0 < i < len(scales) - 1:
        ds = _vertex(per[name][scales[i - 1]][0], rms, per[name][scales[i + 1]][0]) * (scales[i + 1] - s)
    dx = _vertex(res[py, px - 1], res[py, px], res[py, px + 1]) if 0 < px < res.shape[1] - 1 else 0.0
    dy = _vertex(res[py - 1, px], res[py, px], res[py + 1, px]) if 0 < py < res.shape[0] - 1 else 0.0
    gx0, gy0 = C.ICON_GRID[C.GLYPHS[name][0]][:2]
    x = ox + px + dx - gx0 * s
    y = oy + py + dy - gy0 * s
    second = None
    if len(ranked) > 1:
        n2 = ranked[1]
        second = (n2, round(min(r[0] for r in per[n2].values()), 4))
    return {'type': name, 'x': float(x), 'y': float(y), 'scale': float(s + ds), 'rms': float(rms),
            'centre': (float(x + 8 * (s + ds)), float(y + 8 * (s + ds))), 'second': second}


def place_icons(src, icons, tpls):
    """Split the finder's hits into placed components, ones to trace, and the
    arrows it also picked up (those stay in the picture for the line pass)."""
    placed, missed, skipped = [], [], []
    for m, box in icons:
        if not _icon_tile(src, box):
            skipped.append(box)
            continue
        hit = match_icon(src, box, tpls)
        if hit is None or hit['rms'] > ICON_RMS:
            missed.append((m, box, hit))
            continue
        if any(abs(h['centre'][0] - hit['centre'][0]) < 4 and abs(h['centre'][1] - hit['centre'][1]) < 4
               for h in placed):
            continue
        hit['mask'] = m
        hit['box'] = box
        placed.append(hit)
    return placed, missed, skipped


def _icon_ref(src, x, y, s, n=28, at=6):
    """The game's icon resampled to scale 1, its tile's corner at (at, at) of an
    n x n crop: what icon_lab.py compares the components with."""
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    sx = (x + (xx + 0.5 - at) * s - 0.5).astype(np.float32)
    sy = (y + (yy + 0.5 - at) * s - 0.5).astype(np.float32)
    return cv2.remap(src.astype(np.float32), sx, sy, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT)


def cmd_icons(a):
    """Match every icon on the city maps (or the maps named) to the components,
    report how well each type fits, and save each type's median, the
    references icon_lab.py draws against."""
    base_dir = os.path.join(a.build, 'base')
    fams = json.load(open(os.path.join(base_dir, 'families.json'), encoding='utf-8'))
    keys = a.keys or sorted(k for k, v in fams['map_family'].items() if v == 'city')
    out = os.path.join(base_dir, 'icons')
    os.makedirs(out, exist_ok=True)
    tpls = icon_templates()
    t0 = time.time()
    by, missed = {}, []
    for key in keys:
        raw_p = os.path.join(a.raw, key + '.png')
        base_p = os.path.join(base_dir, f'template-{fams["map_family"].get(key, "city")}.png')
        if not (os.path.exists(raw_p) and os.path.exists(base_p)):
            print(key, 'missing picture')
            continue
        src = V.load_rgb(raw_p)
        placed, miss, _sk = place_icons(src, find_icons(src, V.load_rgb(base_p), {}), tpls)
        for h in placed:
            h['key'] = key
            h['ref'] = _icon_ref(src, h['x'], h['y'], h['scale'])
            by.setdefault(h['type'], []).append(h)
        missed += [(key, b, hit) for _m, b, hit in miss]
    # a type matched nowhere this time keeps the reference it had
    rp = os.path.join(out, 'refs.json')
    meta = json.load(open(rp, encoding='utf-8')) if os.path.exists(rp) else {}
    print(f'{"type":10} {"n":>3}  rms med/max  scales  close second')
    for name in C.GLYPHS:
        hits = by.get(name, [])
        if not hits:
            print(f'{name:10}   0')
            continue
        native = [h for h in hits if abs(h['scale'] - 1) < 0.03] or hits
        V.save_rgb(os.path.join(out, f'ref_{name}.png'), np.median(np.stack([h['ref'] for h in native]), 0))
        rms = [h['rms'] for h in hits]
        sc = sorted({round(h['scale'], 2) for h in hits})
        close = [h['second'] for h in hits if h['second'] and h['second'][1] < h['rms'] * 1.25]
        print(f'{name:10} {len(hits):3}  {np.median(rms):.3f}/{max(rms):.3f}  {sc[0]}-{sc[-1]}'
              + (f'  {len(close)} close: {sorted({c[0] for c in close})}' if close else ''))
        meta[name] = {'style': C.GLYPHS[name][0], 'n': len(native),
                      'members': [[h['key'], round(h['x'], 2), round(h['y'], 2), round(h['scale'], 3),
                                   round(h['rms'], 4)] for h in hits]}
    with open(os.path.join(out, 'refs.json'), 'w', encoding='utf-8') as fo:
        json.dump(meta, fo, indent=1)
    print(f'unmatched {len(missed)}')
    for key, b, hit in missed:
        print(f'  {key} {list(b)} best={None if hit is None else hit["type"]} '
              f'{None if hit is None else round(hit["rms"], 3)}')
    print(f'icons: {sum(len(v) for v in by.values())} placed, {time.time() - t0:.0f}s -> {out}')


def _unit(v):
    return v / max(float(np.hypot(*v)), 1e-6)


def _bilinear(img, x, y):
    h, w = img.shape
    x = min(max(x, 0), w - 1.001)
    y = min(max(y, 0), h - 1.001)
    x0, y0 = int(x), int(y)
    fx, fy = x - x0, y - y0
    return (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy)
            + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)


def _ray(th, start, p, tmin, gap=3.0, most=120):
    """Where a straight line from start through p really ends: followed half a
    pixel at a time, re-centred on the thin dark ridge it runs along and
    re-aimed from start, across gaps of up to 'gap'."""
    d = _unit(p - start)
    cur, good, miss, t = p.astype(np.float64), p.astype(np.float64), 0.0, 0.0
    while t < most:
        t += 0.5
        n = np.array([-d[1], d[0]])
        q = cur + d * 0.5
        v, o = max((_bilinear(th, *(q + n * o - 0.5)), o) for o in np.arange(-1.0, 1.01, 0.25))
        if v >= tmin:
            cur = q + n * o * 0.5
            good, miss = cur.copy(), 0.0
            d = _unit(good - start)
        else:
            cur, miss = q, miss + 0.5
            if miss > gap:
                break
    return good


def _box_dist(pt, box):
    x0, y0, x1, y1 = box
    return float(np.hypot(max(x0 - pt[0], 0, pt[0] - x1), max(y0 - pt[1], 0, pt[1] - y1)))


def _straight(P, eps):
    """P as a few straight strokes, without the hook a trace makes at its end."""
    ap = cv2.approxPolyDP(np.asarray(P, np.float32).reshape(-1, 1, 2), eps, False)[:, 0, :].astype(np.float64)
    while len(ap) > 2 and np.hypot(*(ap[-1] - ap[-2])) < 3.0:
        ap = ap[:-1]
    return ap


def _follow(cl, used, P, th, cfg):
    """A leader from its first piece: the pieces that carry straight on across a
    small gap, as one to three straight strokes, then on along the last of them
    as far as a ridge goes (through a fill it crosses).  Returns (points,
    length, pieces taken) or None."""
    eps = cfg.get('leader_eps', 0.9)
    ap = _straight(P, eps)
    taken = set()
    while True:
        d = _unit(ap[-1] - ap[-2])
        nxt = None
        for j, q in enumerate(cl):
            if j in used or j in taken:
                continue
            for Q in (q, q[::-1]):
                g = Q[0] - ap[-1]
                gl = float(np.hypot(*g))
                if gl > 3.5 or (gl >= 0.5 and np.dot(g / gl, d) < 0.8):
                    continue
                Qs = _straight(Q, eps)
                if np.dot(_unit(Qs[1] - Qs[0]), d) > 0.82 and (nxt is None or gl < nxt[0]):
                    nxt = (gl, j, Qs)
        if nxt is None:
            break
        taken.add(nxt[1])
        ap = _straight(np.vstack([ap, nxt[2]]), eps)
    ap = ap[:4]
    length = float(np.hypot(*np.diff(ap, axis=0).T).sum())
    if len(ap) < 2 or length < cfg.get('leader_min', 12):
        return None
    samples = [_bilinear(th, *(ap[k] + (ap[k + 1] - ap[k]) * f - 0.5))
               for k in range(len(ap) - 1) for f in np.linspace(0, 1, 8)]
    tmin = max(0.06, cfg.get('leader_keep', 0.25) * float(np.median(samples)))
    end = _ray(th, ap[-2], ap[-1], tmin)
    run = float(np.hypot(*(end - ap[-1])))
    ap[-1] = end
    return ap, length + run, taken


def find_leaders(ratio, boxes, cfg):
    """Leader lines: from a label, one to three straight strokes to the place it
    names.  Each starts within a few pixels of its label's box, runs on through
    gaps, grid lines and fills, and ends where the stroke does.  Returns, per
    box, the polyline (label end first) or None."""
    th = V.thin_dark(ratio, r=2)
    lm = cv2.dilate(th, V.disk(2))
    norm = np.where(lm > cfg.get('leader_t', 0.15), th / np.maximum(lm, 1e-6), 0)
    up = 4
    big = cv2.resize(norm.astype(np.float32), (V.SIZE * up, V.SIZE * up), interpolation=cv2.INTER_CUBIC) > 0.5
    cl = [p for p, _w in V.centerlines(big, up, eps=0.4) if len(p) >= 2]
    used = set()
    out = []
    reach = cfg.get('leader_reach', 6)
    for box in boxes:
        cands = []
        for i, p in enumerate(cl):
            if i in used:
                continue
            for P in (p, p[::-1]):
                d0, d1 = _box_dist(P[0], box), _box_dist(P[-1], box)
                inside = sum(_box_dist(P[0] + (P[-1] - P[0]) * f, box) == 0 for f in np.linspace(0, 1, 9))
                if d0 <= reach and d1 > d0 + 4 and inside <= 1:
                    cands.append((i, P))
        best = None
        for i, P in cands:
            got = _follow(cl, used | {i}, P, th, cfg)
            if got and (best is None or got[1] > best[1]):
                best = got + (i,)
        if best is None:
            out.append(None)
            continue
        ap, _, taken, i = best
        used |= taken | {i}
        out.append(ap)
    return out


def given_leader(ratio, path):
    """A leader whose path the map's data gives (label end first): each of its
    straight strokes moved sideways onto the ridge of the painted one, by at
    most a pixel and a half, and the corners where the moved strokes meet.
    Returns the points as find_leaders does."""
    th = V.thin_dark(ratio, r=2)
    pts = np.asarray(path, np.float64)
    offs = np.arange(-1.5, 1.51, 0.25)
    lines = []
    for a, b in zip(pts[:-1], pts[1:]):
        d = _unit(b - a)
        n = np.array([-d[1], d[0]])
        best = []
        for f in np.linspace(0.15, 0.85, 9):
            q = a + (b - a) * f
            v, o = max((_bilinear(th, *(q + n * o - 0.5)), -abs(o), o) for o in offs)[0::2]
            if v > 0:
                best.append(o)
        o = float(np.median(best)) if best else 0.0
        lines.append((a + n * o, b + n * o, d))
    out = [lines[0][0]]
    for (a0, b0, d0), (a1, _b1, d1) in zip(lines[:-1], lines[1:]):
        m = np.array([d0, -d1]).T
        out.append(a0 + d0 * np.linalg.solve(m, a1 - a0)[0] if abs(np.linalg.det(m)) > 1e-3 else (b0 + a1) / 2)
    out.append(lines[-1][1])
    return np.array(out)


def trace_lines(resid, edge_band, fill_core, t_line, cfg):
    """Thin ink: a stroke as its centre line, in the colour of its darkest, as
    wide as puts back the ink the source has round it; a blot as its outline.
    Strokes of like colour and width share one path."""
    th = V.thin_dark(resid, r=cfg.get('line_open', 2))
    lm = cv2.dilate(th, V.disk(2))
    norm = np.where(lm > t_line, th / np.maximum(lm, 1e-6), 0)
    m = V.clean_mask(norm >= 0.5, cfg.get('line_min', 4), 0)
    n, lab = cv2.connectedComponents(m.astype(np.uint8), connectivity=8)
    kept, cols, peaks = [], [], []
    rod = V.od(resid)
    near = cv2.dilate(m.astype(np.uint8), V.disk(1)).astype(bool)
    _, own = cv2.distanceTransformWithLabels((lab == 0).astype(np.uint8), cv2.DIST_L2, 3,
                                             labelType=cv2.DIST_LABEL_CCOMP)
    # which piece each pixel near the strokes belongs to
    seed = np.zeros(own.max() + 1, np.int32)
    seed[own[lab > 0]] = lab[lab > 0]
    owner = np.where(near, seed[own], 0)
    area = np.bincount(lab.ravel(), minlength=n)
    ink_sum = np.stack([np.bincount(owner.ravel(), weights=rod[..., c].ravel(), minlength=n) for c in range(3)], -1)
    # a stroke's own ink, over the faint grain of the paper round it
    ring = cv2.dilate(m.astype(np.uint8), V.disk(3)).astype(bool) & ~near
    bg = float(np.median(rod[ring].sum(-1))) if ring.any() else 0.0
    own_ink = np.bincount(lab.ravel(), weights=np.maximum(rod.sum(-1) - bg, 0).ravel(), minlength=n)
    for i in range(1, n):
        comp = lab == i
        core = comp & (norm > 0.75)
        peak = V.od(np.median(resid[core if core.sum() >= 1 else comp], axis=0))
        dark = np.percentile(rod[comp], cfg.get('stroke_pct', 85), axis=0)
        # a piece that only shadows a fill's edge is the fill's, not a line
        if (comp & edge_band).sum() > cfg.get('edge_share', 0.7) * comp.sum():
            continue
        # nor is a scrap of the hatching inside one
        if area[i] < cfg.get('hatch_max', 20) and (comp & fill_core).sum() > 0.7 * comp.sum():
            continue
        # as much ink as the source has around the stroke, spread over the stroke
        o = np.minimum(ink_sum[i] / max(area[i], 1), 1.6 * peak + 0.05)
        kept.append(i)
        cols.append(np.exp(-np.maximum(o, 0)))
        peaks.append(np.exp(-np.maximum(dark, peak)))
    if not kept:
        return [], {}
    kept = np.array(kept)
    cols = np.array(cols, np.float32)
    peaks = np.array(peaks, np.float32)
    K = min(cfg.get('line_colours', 20), len(cols))
    if K > 1:
        labc = cv2.cvtColor(peaks.reshape(-1, 1, 3), cv2.COLOR_RGB2LAB).reshape(-1, 3)
        _, assign, _ = kmeans(labc, K, 50, 0.1, 4)
        assign = assign.ravel()
    else:
        assign = np.zeros(len(cols), int)
    group = np.full(n, -1, np.int32)
    group[kept] = assign
    gcol = [np.median(cols[assign == g], axis=0) if (assign == g).any() else None for g in range(K)]
    gpeak = [np.median(peaks[assign == g], axis=0) if (assign == g).any() else None for g in range(K)]
    pidx = np.full(n, -1, np.int32)
    pidx[kept] = np.arange(len(kept))
    # a broad piece (a dot, a blot) is drawn as its outline; a stroke as its
    # centre line, with the width it has
    dt = cv2.distanceTransform(m.astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    broad = np.bincount(lab[dt >= cfg.get('broad_dt', 2.0)], minlength=n) >= 3
    paths = []
    for g in range(K):
        ids = kept[(assign == g) & broad[kept]]
        if len(ids) == 0:
            continue
        gm = np.isin(lab, ids)
        field = np.where(cv2.dilate(gm.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0, norm, 0)
        d = V.outline(field, level=0.5, eps=cfg.get('line_eps', 0.08), corner_deg=cfg.get('corner', 55),
                      min_area=0.25)
        if d:
            paths.append(f'<path fill-rule="evenodd" fill="{V.hexc(gcol[g])}" d="{d}"/>')
    thin_ids = kept[~broad[kept]]
    if len(thin_ids):
        up = 4
        tm = np.isin(lab, thin_ids)
        field = np.where(cv2.dilate(tm.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0, norm, 0)
        big = cv2.resize(field.astype(np.float32), (V.SIZE * up, V.SIZE * up), interpolation=cv2.INTER_CUBIC) > 0.5
        found = []
        plen = np.zeros(n)
        for pts, w in V.centerlines(big, up, eps=cfg.get('stroke_eps', 0.3)):
            ix = np.clip(pts.astype(int), 0, V.SIZE - 1)
            ps = lab[ix[:, 1], ix[:, 0]]
            ps = ps[(ps > 0) & (group[ps] >= 0)]
            if len(ps):
                i = int(np.bincount(ps).argmax())
                ln = float(np.hypot(*np.diff(pts, axis=0).T).sum()) if len(pts) > 1 else 0.5
                plen[i] += max(ln, 0.5)
                found.append((pts, i, int(group[i])))
        # the width that puts the piece's ink back, drawn in its darkest colour
        wpiece = np.zeros(n)
        for i in np.nonzero(plen)[0]:
            pk = V.od(peaks[pidx[i]]).sum()
            wpiece[i] = np.clip(own_ink[i] / max(pk * plen[i], 1e-6), 0.35, 3.0)
        strokes = {}
        for pts, w, g in V.bridge([(p, wpiece[i], g) for p, i, g in found], cfg.get('bridge_gap', 4.0)):
            wq = round(max(0.3, round(w / 0.15) * 0.15), 2)
            strokes.setdefault((g, wq), []).append(V.open_curve(pts, cfg.get('stroke_corner', 30)))
        for (g, wq), ds in sorted(strokes.items()):
            paths.append(f'<path fill="none" stroke="{V.hexc(gpeak[g])}" stroke-width="{wq:g}" '
                         f'stroke-linecap="round" stroke-linejoin="round" d="{"".join(ds)}"/>')
    return paths, {'threshold': t_line, 'pieces': int(len(kept)), 'dropped': int(n - 1 - len(kept)), 'colours': int(K)}


def patches(src, rec, cfg, keep_out=None):
    """Flat patches of the source's colour where the reconstruction misses by more
    than a just-visible difference, a few colours, each traced as one path; none
    in keep_out, where the drawing differs from the source on purpose."""
    ls = cv2.cvtColor(src.astype(np.float32), cv2.COLOR_RGB2LAB)
    lr = cv2.cvtColor(rec.astype(np.float32), cv2.COLOR_RGB2LAB)
    # mostly a matter of hue: a stroke a shade too light is the lines' business
    d = ls - lr
    err = cv2.GaussianBlur(np.sqrt((cfg.get('patch_l', 0.7) * d[..., 0]) ** 2 + d[..., 1] ** 2 + d[..., 2] ** 2),
                           (0, 0), 0.8)
    m = cv2.morphologyEx((err > cfg.get('patch_de', 9)).astype(np.uint8), cv2.MORPH_OPEN, np.ones((2, 2), np.uint8))
    if keep_out is not None:
        m = m & ~keep_out
    m = V.clean_mask(m, cfg.get('patch_min', 10), 4)
    if not m.any():
        return '', [], {'area': 0}
    sm = cv2.GaussianBlur(ls, (0, 0), 0.7)
    px = sm[m].astype(np.float32)
    K = int(min(cfg.get('patch_colours', 12), max(1, len(px) // 40)))
    _, assign, cen = kmeans(px, K, 30, 0.2, 3)
    lab = np.full(m.shape, -1, np.int32)
    lab[m] = assign.ravel()
    paths = []
    for g in range(K):
        gm = lab == g
        if gm.sum() < 4:
            continue
        rgb = cv2.cvtColor(cen[g].reshape(1, 1, 3).astype(np.float32), cv2.COLOR_LAB2RGB).reshape(3)
        field = cv2.GaussianBlur(gm.astype(np.float32), (0, 0), 0.6)
        d = V.outline(field, level=0.5, eps=cfg.get('patch_eps', 0.1), corner_deg=cfg.get('corner', 55),
                      min_area=0.5)
        if d:
            paths.append(f'<path fill-rule="evenodd" fill="{V.hexc(np.clip(rgb, 0, 1))}" d="{d}"/>')
    svg = f'<g id="patches" filter="url(#soft)">{"".join(paths)}</g>' if paths else ''
    return svg, paths, {'area': int(m.sum()), 'colours': K, 'pieces': len(paths)}


def thick(mask, r):
    """Only the pieces of a mask that are at least 2r across somewhere: where ink
    strokes meet they can look broad for a pixel or two, a fill never does."""
    m = mask.astype(np.uint8)
    n, lab = cv2.connectedComponents(m, connectivity=8)
    if n <= 1:
        return mask.astype(bool)
    dt = cv2.distanceTransform(m, cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    best = np.zeros(n)
    np.maximum.at(best, lab.ravel(), dt.ravel())
    ok = best >= r
    ok[0] = False
    return ok[lab]


# the map inks, by the hue of what they take from the paper (HSV hue of the
# ink ratio): browns and oranges, greens, blues, purples
HUE_SECTORS = [('orange', 330, 70), ('green', 70, 165), ('blue', 165, 285), ('purple', 285, 330)]


def hue_classes(ink, mask, min_px=60, min_sat=0.06, sectors=None):
    """Split a mask by ink family.  The families are fixed hue sectors: a small
    ink (a few pools of water) is still its own family, which a search for
    peaks among a map's hues would lose under the big one.  Pixels too grey to
    say take the family of the nearest pixel that can."""
    hsv = cv2.cvtColor(ink.astype(np.float32), cv2.COLOR_RGB2HSV)
    hue, sat = hsv[..., 0], hsv[..., 1]
    rel = mask & (sat > min_sat)
    lab_px = np.zeros(mask.shape, np.int32)
    names = []
    for name, h0, h1 in (sectors or HUE_SECTORS):
        inside = (hue >= h0) & (hue < h1) if h0 < h1 else (hue >= h0) | (hue < h1)
        sel = rel & inside
        if sel.sum() >= min_px:
            names.append(name)
            lab_px[sel] = len(names)
    if len(names) <= 1:
        return [mask], names or ['ink']
    zero = (lab_px == 0).astype(np.uint8)
    _, nearest = cv2.distanceTransformWithLabels(zero, cv2.DIST_L2, 5, labelType=cv2.DIST_LABEL_PIXEL)
    flat = lab_px.ravel()
    zy, zx = np.nonzero(zero == 0)
    lut = np.zeros(nearest.max() + 1, np.int32)
    lut[nearest[zy, zx]] = flat[zy * V.SIZE + zx]
    full = lut[nearest]
    return [mask & (full == i + 1) for i in range(len(names))], names


def hue_evidence(ink, amt, name, min_amt=0.06, min_sat=0.06, sectors=None):
    """Where an ink family's hue shows, even where it is too light to pass as
    a fill by its amount: a pale wash of sea is still plainly blue."""
    hsv = cv2.cvtColor(ink.astype(np.float32), cv2.COLOR_RGB2HSV)
    hue, sat = hsv[..., 0], hsv[..., 1]
    h0, h1 = next((a, b) for n, a, b in (sectors or HUE_SECTORS) if n == name)
    inside = (hue >= h0) & (hue < h1) if h0 < h1 else (hue >= h0) | (hue < h1)
    ev = (inside & (sat > min_sat) & (amt > min_amt)).astype(np.float32)
    return cv2.GaussianBlur(ev, (0, 0), 1.5) > 0.45


UP = 4  # outlines are traced at four times the map's size


class Grounds:
    """The map's ground, from its zone's collision (mesh.py), as masks UP times
    the map's size, for a fill mask r (also UP times), by name:
        ground     the cells of ground (mesh.cells) r paints most of: the
                   ground the fill is, its edge where the ground's is
        floor      every floor of the map's own pieces, cells or no
        surfN      the floor of one kind of surface (mesh.py's surf)
        not NAME   NAME's complement inside the frame, for an ink that paints
                   what can't be walked
    Empty (bool(self) False) when the game has no collision for the zone, or
    none on this map."""

    def __init__(self, key, raw, build_dir, cfg):
        self.cfg, self.masks, self.m, self.lab = cfg, {}, None, None
        self.row = V.read_index(raw).get(key)
        self.slope = cfg.get('mesh_slope', 0.7)
        if self.row is not None:
            self.m = Mh.zone_mesh(int(self.row['zone']), cache=os.path.join(build_dir, 'mesh'))
        if self.m is not None:
            on = (self.m['map'] == int(self.row['floor'])) & (Mh.normals(self.m['tris'])[:, 1] >= self.slope)
            if not on.any():
                self.m = None

    def __bool__(self):
        return self.m is not None

    def get(self, name, r):
        tidy = lambda g: Mh.tidy(g, UP, self.cfg.get('mesh_soft', 0.6))
        if name.startswith('not '):
            inner = np.zeros((V.SIZE * UP, V.SIZE * UP), bool)
            inner[V.GRID0 * UP:(V.SIZE - V.GRID0) * UP, V.GRID0 * UP:(V.SIZE - V.GRID0) * UP] = True
            return ~self.get(name[4:], r) & inner
        if name == 'ground':
            if self.lab is None:
                self.lab = Mh.cells(self.m, self.row, UP, self.slope, self.cfg.get('mesh_rise', 1.5))
            return tidy(Mh.vote(self.lab, r, self.cfg.get('mesh_share', 0.5)))
        if name not in self.masks:
            sel = None if name == 'floor' else self.m['surf'] == int(name[4:])
            self.masks[name] = tidy(Mh.ground(self.m, self.row, UP, self.slope, sel))
        return self.masks[name]


def mesh_edge(r4, grounds, name, amt5, level, cfg):
    """Fill mask r4 (UP times the map) with its edge moved onto ground 'name'
    where the two run together (mesh.snap), and what was done; None when too
    little of r4's edge ('mesh_agree') runs within 'mesh_reach' map units of
    the ground's to say the fill is that ground."""
    reach = cfg.get('mesh_reach', 3.0)
    g = grounds.get(name, r4)
    a, _ = Mh.agreement(r4, g, UP, reach, reach)
    if os.environ.get('UBERMAP_MESH_DEBUG'):
        dbg = os.environ['UBERMAP_MESH_DEBUG']
        n = len([f for f in os.listdir(dbg) if f.startswith('r4_')])
        cv2.imwrite(os.path.join(dbg, f'r4_{n}.png'), r4.astype(np.uint8) * 255)
        cv2.imwrite(os.path.join(dbg, f'g4_{n}.png'), g.astype(np.uint8) * 255)
    if a < cfg.get('mesh_agree', 0.5):
        return None, {'ground': name, 'edge': round(a, 3)}
    # ground the picture has some paint on: the rim's fade, not bare paper
    ink4 = cv2.resize(amt5.astype(np.float32), r4.shape[::-1], interpolation=cv2.INTER_LINEAR)
    out, changed = Mh.snap(r4, g, ink4 > cfg.get('mesh_ink', 0.5) * level, UP, reach)
    # where the picture's edge and the ground's meet, specks and notches a
    # pixel or so across: gone, and the joins eased
    speck = int((cfg.get('mesh_speck', 1.5) * UP) ** 2)
    out = V.clean_mask(out, speck, speck)
    out = cv2.GaussianBlur(out.astype(np.float32), (0, 0), cfg.get('mesh_ease', 0.35) * UP) > 0.5
    return out, {'ground': name, 'edge': round(a, 3), 'changed': round(changed, 3)}


def rim_first(prof, within=3.0):
    """A fill's profile (V.profile) moved out so its darkest band within
    'within' map units of the edge is the outermost, and by how much."""
    near = [i for i, (b, _c) in enumerate(prof) if b <= within]
    if len(near) < 2:
        return prof, 0.0
    k = min(near, key=lambda i: float(np.mean(prof[i][1])))
    shift = prof[k - 1][0] if k > 0 else 0.0
    if shift <= 0:
        return prof, 0.0
    out = [(b - shift if b < 1e8 else b, c) for b, c in prof[k:]]
    return out, float(shift)


def cmd_map(a):
    cfg_all = load_maps_json()
    keys = a.keys or list(cfg_all['maps'])
    base_dir = os.path.join(a.build, 'base')
    fams = json.load(open(os.path.join(base_dir, 'families.json')))
    out = os.path.join(a.build, 'maps')
    os.makedirs(out, exist_ok=True)
    compass = open(os.path.join(base_dir, 'compass.svg.part'), encoding='utf-8').read()
    for key in keys:
        t0 = time.time()
        cfg = dict(cfg_all.get('defaults', {}))
        cfg.update(cfg_all['maps'].get(key, {}))
        res = vectorise(key, cfg, a.raw, base_dir, fams, compass)
        svg = res.pop('svg')
        with open(os.path.join(out, key + '.svg'), 'w', encoding='utf-8') as fo:
            fo.write(svg)
        for size in (512, 2048):
            img = V.render(svg, size, resources=base_dir, background='white')
            V.save_rgb(os.path.join(out, f'{key}_{size}.png'), img)
        src = V.load_rgb(os.path.join(a.raw, key + '.png'))
        r512 = V.load_rgb(os.path.join(out, f'{key}_512.png'))
        res['metrics'] = metrics(src, r512, V.load_rgb(os.path.join(base_dir, f'template-{res["family"]}.png')))
        res['bytes'] = len(svg.encode('utf-8'))
        with open(os.path.join(out, key + '.json'), 'w', encoding='utf-8') as fo:
            json.dump(res, fo, indent=1, ensure_ascii=False)
        m = res['metrics']
        print(f'{key} {cfg.get("name", "")}: dE mean {m["de_mean"]} (drawn parts {m["de_content"]}), '
              f'{res["bytes"] // 1024} KB, {time.time() - t0:.0f}s')


def metrics(src, rec, template):
    ls = cv2.cvtColor(src.astype(np.float32), cv2.COLOR_RGB2LAB)
    lr = cv2.cvtColor(rec.astype(np.float32), cv2.COLOR_RGB2LAB)
    de = np.sqrt(((ls - lr) ** 2).sum(-1))
    content = np.abs(src - template).max(-1) > 16 / 255
    return {'de_mean': round(float(de.mean()), 2), 'de_content': round(float(de[content].mean()), 2),
            'de_p95': round(float(np.percentile(de, 95)), 2)}


def vectorise(key, cfg, raw, base_dir, fams, compass):
    f = fams['map_family'].get(key, 'main')
    src = V.load_rgb(os.path.join(raw, key + '.png'))
    # the ink is measured against the paper the map was painted on; the drawing
    # goes on the one clean paper every map shares
    own = os.path.join(base_dir, f'paper-{f}.png')
    paper = V.load_rgb(own if f != 'main' and os.path.exists(own) else os.path.join(base_dir, 'paper.png'))
    frame = open(os.path.join(base_dir, 'frame.svg.part'), encoding='utf-8').read()
    white = '<rect width="512" height="512" fill="white"/>'
    frame_f = V.render(V.svg_doc(white + frame.replace('mix-blend-mode:multiply', '')), background='white')
    base = paper * frame_f
    burnt_p = os.path.join(base_dir, f'burnt-{f}.png')
    if os.path.exists(burnt_p):
        burnt = cv2.imread(burnt_p, cv2.IMREAD_GRAYSCALE) > 0
        src = np.where(burnt[..., None], base, src)
    # outside the grid is the frame's alone: whatever the picture has there (a
    # torn edge, a burn, a speck behind a ruler letter) is nothing to trace
    src = np.where(V.margin_mask()[..., None], base, src)
    defs = [V.soft_filter(cfg.get('blur', 0.2)), V.inside_clip()]
    data = {'key': key, 'name': cfg.get('name', ''), 'family': f}

    # compass: the symbol, wherever it best matches
    ox, oy = fams['compass_origin']
    sym_f = V.render(V.svg_doc(white + compass), background='white')
    cw, ch = COMPASS_BOX
    gl = V.od(sym_f[oy:oy + ch, ox:ox + cw]).sum(-1).astype(np.float32)
    ink0 = V.od(V.ink_of(src, base)).sum(-1).astype(np.float32)
    r = cv2.matchTemplate(ink0, gl, cv2.TM_CCOEFF_NORMED)
    _, sc, _, (px, py) = cv2.minMaxLoc(r)
    symbols = ''
    if sc > 0.5:
        dx, dy = px - ox, py - oy
        defs.append(compass.replace('<g id="compass"', '<g id="compass-sym"', 1))
        symbols = f'<use href="#compass-sym" transform="translate({dx} {dy})"/>'
        shifted = np.ones_like(sym_f)
        ys, xs = slice(max(0, dy), min(512, 512 + dy)), slice(max(0, dx), min(512, 512 + dx))
        shifted[ys, xs] = sym_f[max(0, -dy):512 - max(0, dy), max(0, -dx):512 - max(0, dx)]
        base = base * shifted
        # what the drawn compass leaves of the painted one is nothing to trace
        src = erase(src, base, footprint(shifted))
        data['compass'] = {'x': dx, 'y': dy, 'score': round(sc, 3)}

    # the title ribbon: the standard one, its band stretched to this map's
    rib = fams.get('ribbon')
    found = find_ribbon(ink0, ribbon_templates(rib), 0.55) if rib and cfg.get('ribbon', True) else None
    if found:
        x, y, width, sc = found
        x, y = x + rib['dx'], y + rib['dy']
        g = C.ribbon_svg(x, y, width, rib, rib['dark'], rib['light'], rib['shade'], gid='ribbon')
        symbols += g
        rf = V.render(V.svg_doc(white + g), background='white')
        base = base * rf
        # the game's ends are only nearly mirror images: a wider margin round them
        ends = V.render(V.svg_doc(white + C.ribbon_svg(x, y, width, rib, '#000', '#000', '#000', band=False)),
                        background='white')
        src = erase(src, base, footprint(rf) | footprint(ends, 3))
        data['ribbon'] = {'x': round(x, 2), 'y': round(y, 2), 'width': width, 'score': sc}

    # exit arrows: the standard arrow, fitted to each one the map has and owned
    # by the label nearest it (the place it leads to), then taken out of the
    # picture so that nothing else (an icon, a leader, a line) traces it.  No
    # head sits in a label's letters.
    labs = cfg.get('labels', [])
    sty = lambda lab: lab.get('style', 'roman')
    named = {}
    for i, lab in enumerate(labs):
        g = lab.get('group') or f'#{i}'
        if sty(lab) != 'caps':
            named.setdefault(g, []).append(i)
    # a place in the zone ("arrow": false) is no exit, however near an arrow it sits
    named = {g: idx for g, idx in named.items() if all(labs[i].get('arrow', True) is not False for i in idx)}
    A = fams.get('arrow', C.ARROW)
    arrows = (find_arrows(V.ink_of(src, base), A, cfg, avoid=[lab['box'] for lab in labs])
              if cfg.get('arrows', True) else [])
    # a head the map's data says is none (a leader's end, a road's mark), by its tip
    arrows = [ar for ar in arrows
              if all(np.hypot(*(ar['tip'] - np.asarray(p, float))) > 6 for p in cfg.get('not_arrows', []))]
    # and one it says is there that the finder passed over (a faint one, or one
    # boxed in by walls): the standard arrow fitted from its tip and tail
    arrows += [given_arrow(V.ink_of(src, base), g['tip'], g['tail'], A) for g in cfg.get('more_arrows', [])]
    arrow_svg, owned = '', set()
    data['arrows'] = []
    if arrows:
        parts = []
        for ar in arrows:
            col = V.hexc(np.exp(-3 * ar['od'] * ar['hue']))
            parts.append(C.arrow_svg(ar['tip'], ar['tail'], A, col))
            along = [ar['tail'] + (ar['tip'] - ar['tail']) * f for f in np.linspace(0, 1, 16)]
            near = []
            for g, idx in named.items():
                bx = np.array([labs[i]['box'] for i in idx])
                box = (bx[:, 0].min(), bx[:, 1].min(), bx[:, 2].max(), bx[:, 3].max())
                near.append((min(_box_dist(p, box) for p in along), g))
            dist, g = min(near) if near else (1e9, None)
            to = ' '.join(labs[i]['text'] for i in named[g]) if dist <= cfg.get('arrow_reach', 40) else None
            if to:
                owned.add(g)
            data['arrows'].append({'tip': [round(float(v), 2) for v in ar['tip']],
                                   'tail': [round(float(v), 2) for v in ar['tail']], 'colour': col, 'to': to,
                                   'score': round(ar['score'], 3)})
        defs.append(C.arrow_head(A))
        head = f'<defs>{C.arrow_head(A)}</defs>'
        drawn = V.render(V.svg_doc(white + head + ''.join(parts)), background='white')
        # and the specks paler than the paper the game's compression leaves
        # round its coloured strokes, a little wider and past the tail
        longer = ''.join(C.arrow_svg(ar['tip'], ar['tail'] - _unit(ar['tip'] - ar['tail']) * 4, A, '#000')
                         for ar in arrows)
        pale = footprint(V.render(V.svg_doc(white + head + longer), background='white'), 3).astype(bool)
        pale &= src.mean(-1) > base.mean(-1)
        base = base * drawn
        src = erase(src, base, footprint(drawn, 2) | pale)
        arrow_svg = f'<g id="arrows" style="mix-blend-mode:multiply">{"".join(parts)}</g>'

    # icons: the shared tile, placed where it matches and taken out of the picture.
    # one the library does not know is traced, and listed as a fallback.  An arrow
    # the finder also caught is left for the lines.
    icons = find_icons(src, base, cfg) if cfg.get('icons', True) else []
    placed, missed, skipped = place_icons(src, icons, icon_templates()) if icons else ([], [], [])
    bits = []
    if placed:
        defs.append(C.icon_defs(C.ICON, sorted({h['type'] for h in placed})))
        bits.append(''.join(C.icon_use(h['type'], h['x'], h['y'], h['scale']) for h in placed))
    if missed:
        bits.append(icons_svg(src, [(m, b) for m, b, _h in missed], cfg, group=False))
    icon_svg = f'<g id="icons">{"".join(bits)}</g>' if any(bits) else ''
    wipe = np.zeros((V.SIZE, V.SIZE), np.uint8)
    for h in placed:
        wipe |= h['mask'].astype(np.uint8)
        gx0, gy0, gx1, gy1 = C.ICON_GRID[C.GLYPHS[h['type']][0]]
        x, y, s = h['x'], h['y'], h['scale']
        xa, ya = int(math.floor(x + gx0 * s)) - 1, int(math.floor(y + gy0 * s)) - 1
        xb, yb = int(math.ceil(x + (gx1 + 1) * s)) + 2, int(math.ceil(y + (gy1 + 1) * s)) + 2
        wipe[max(0, ya):min(V.SIZE, yb), max(0, xa):min(V.SIZE, xb)] = 1
    for m, _b, _h in missed:
        wipe |= m.astype(np.uint8)
    if wipe.any():
        src = erase(src, base, cv2.dilate(wipe, np.ones((3, 3), np.uint8)))
    data['icons'] = []
    for h in placed:
        data['icons'].append({
            'type': h['type'], 'box': [int(v) for v in h['box']],
            'centre': [round(float(h['centre'][0]), 2), round(float(h['centre'][1]), 2)],
            'corner': [round(h['x'], 2), round(h['y'], 2)], 'scale': round(h['scale'], 3),
            'rms': round(h['rms'], 4)})
    for _m, b, hit in missed:
        rec = {'type': None, 'box': [int(v) for v in b], 'fallback': True,
               'centre': [round((b[0] + b[2]) / 2, 2), round((b[1] + b[3]) / 2, 2)]}
        if hit:
            rec['best'] = hit['type']
            rec['rms'] = round(float(hit['rms']), 4)
        data['icons'].append(rec)
    if placed or missed or skipped:
        by = {}
        for h in placed:
            by.setdefault(h['type'], []).append(h['rms'])
        brief = ', '.join(f'{n} {float(np.median(s)):.2f}' for n, s in sorted(by.items()))
        print(f'  icons: {len(placed)} [{brief}]')
        for _m, b, hit in missed:
            print(f'  icon fallback {b} best={None if hit is None else hit["type"]} '
                  f'{None if hit is None else round(hit["rms"], 3)}')
        if skipped:
            print(f'  icons left (not a tile): {len(skipped)}')

    # text: fitted, then taken out of the picture so nothing else traces it
    ratio = V.ink_of(src, base)
    target = V.thin_dark(ratio, r=2)
    tmask = np.zeros((V.SIZE, V.SIZE), np.float32)
    texts, labels = [], []
    styles = cfg.get('fonts', {})

    def fit(lab, fam, size=None):
        return V.fit_text(target, lab['box'], lab['text'], sty(lab), [fam], sty(lab) == 'italic',
                          k=lab.get('k', 0.8), size=size)
    # one face per style for the whole map: the one that fits its labels best
    fits = {}
    for i, lab in enumerate(labs):
        for fam in ([styles[sty(lab)]] if sty(lab) in styles else list(V.FONTS)):
            fits[(i, fam)] = fit(lab, fam)
    face = {}
    # (sorted: a set's order changes from run to run, and so would a tie's winner)
    for style in sorted({sty(lab) for lab in labs}):
        idx = [i for i, lab in enumerate(labs) if sty(lab) == style]
        cands = sorted({fam for (i, fam) in fits if i in idx})
        face[style] = max(cands, key=lambda fam: sum((fits[(i, fam)] or {}).get('score', 0) for i in idx))
    chosen = [fits[(i, face[sty(lab)])] for i, lab in enumerate(labs)]
    # a label that fits badly (a line runs through its box) is refit at the
    # size its style has on the rest of the map
    for style in {sty(lab) for lab in labs}:
        good = [chosen[i]['size'] for i, lab in enumerate(labs)
                if sty(lab) == style and chosen[i] and chosen[i]['score'] >= 0.65]
        if not good:
            continue
        for i, lab in enumerate(labs):
            if sty(lab) == style and (chosen[i] is None or chosen[i]['score'] < 0.65):
                alt = fit(lab, face[style], float(np.median(good)))
                if alt and (chosen[i] is None or alt['score'] > chosen[i]['score']):
                    chosen[i] = alt
    # the lines of one label share a size
    groups = {}
    for i, lab in enumerate(labs):
        if lab.get('group') and chosen[i]:
            groups.setdefault(lab['group'], []).append(i)
    for idx in groups.values():
        size = float(np.median([chosen[i]['size'] for i in idx]))
        for i in idx:
            chosen[i] = fit(labs[i], face[sty(labs[i])], size) or chosen[i]
    data['faces'] = face
    for lab, ft in zip(labs, chosen):
        style = sty(lab)
        italic = style == 'italic'
        if ft is None:
            print('  no text found for', lab['text'])
            continue
        y0m, x0m, mk = ft['mask']
        h, w = mk.shape
        tmask[y0m:y0m + h, x0m:x0m + w] = np.maximum(tmask[y0m:y0m + h, x0m:x0m + w], mk)
        sel = mk > 0.55
        reg = ratio[y0m:y0m + h, x0m:x0m + w]
        if sel.sum() > 2:
            # as much ink as the painted letters hold, spread over the fitted ones
            near = cv2.dilate((mk > 0.05).astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
            tot = (V.od(reg) * near[..., None]).sum((0, 1)) / max(float(mk.sum()), 1e-6)
            core = np.percentile(V.od(reg[sel]), 90, axis=0)
            c = np.exp(-np.minimum(tot, 1.3 * core + 0.05)) * cfg.get('text_darken', 1.0)
        else:
            c = np.array([0.5, 0.4, 0.3])
        c = np.clip(c, 0, 1)
        texts.append(V.text_svg(ft, c))
        labels.append({'text': lab['text'], 'group': lab.get('group'), 'style': style, 'font': ft['family'],
                       'italic': italic, 'x': round(ft['x'], 2), 'y': round(ft['y'], 2),
                       'size': round(ft['size'], 2), 'sx': round(ft['sx'], 3), 'color': V.hexc(c),
                       'fit': round(ft['score'], 3)})
    data['labels'] = labels
    rm = cv2.dilate((tmask > 0.08).astype(np.uint8), np.ones((3, 3), np.uint8))
    for x0, y0, x1, y1 in cfg.get('erase', []):
        rm[y0:y1, x0:x1] = 1
    if 'ribbon' in data:
        # inside the ribbon's band is the title and nothing else: whatever of
        # the painted title the fitted one leaves (a J's tail) goes too
        r = data['ribbon']
        side, top, bottom = C.RIBBON_INSIDE
        rm[int(np.ceil(r['y'] + top)):int(r['y'] + bottom),
           int(np.ceil(r['x'] + side)):int(r['x'] + r['width'] - side)] = 1
    src_nt = erase(src, base, rm) if rm.any() else src

    # leaders: a label's line to what it names, found from the label, drawn
    # as straight strokes in the one stroke the game uses for every leader
    # (C.LEADER) and taken out of the picture like the text.  A label
    # an arrow points to is an exit, and has none.  A label's "leader" may be
    # false (it has none) or the painted leader's path, label end first, where
    # the finder would take a wall for it.
    boxes, owners, given = [], [], []
    for gname in dict.fromkeys(lab.get('group') or f'#{i}' for i, lab in enumerate(labs)):
        idx = [i for i, lab in enumerate(labs) if (lab.get('group') or f'#{i}') == gname]
        path = [i for i in idx if isinstance(labs[i].get('leader'), list)]
        if not path and (gname in owned or any(labs[i].get('leader', sty(labs[i]) != 'caps') is False
                                                for i in idx)):
            continue
        bx = np.array([labs[i]['box'] for i in idx])
        boxes.append((bx[:, 0].min(), bx[:, 1].min(), bx[:, 2].max(), bx[:, 3].max()))
        owners.append(path[0] if path else idx[0])
        given.append(labs[path[0]]['leader'] if path else None)
    leader_svg = ''
    ink_nt = V.ink_of(src_nt, base)
    auto = [b for b, g in zip(boxes, given) if g is None]
    auto_found = iter(find_leaders(ink_nt, auto, cfg) if auto else [])
    found = [next(auto_found) if g is None else given_leader(ink_nt, g) for g in given]
    lrm = np.zeros((V.SIZE, V.SIZE), np.uint8)
    lpaths = []
    for own, pts in zip(owners, found):
        if pts is None:
            continue
        band = np.zeros((V.SIZE, V.SIZE), np.uint8)
        cv2.polylines(band, [np.round((pts - 0.5) * 8).astype(np.int32).reshape(-1, 1, 2)], False, 1, 3,
                      lineType=cv2.LINE_8, shift=3)
        lrm |= cv2.dilate(band, np.ones((2, 2), np.uint8))
        lpaths.append(C.leader_svg(pts))
        labels_leader = [[round(float(x), 2), round(float(y), 2)] for x, y in pts]
        for lb in labels:
            if lb['text'] == labs[own]['text'] and lb.get('group') == labs[own].get('group'):
                lb['leader'] = labels_leader
                break
    if lpaths:
        leader_svg = f'<g id="leaders" style="mix-blend-mode:multiply">{"".join(lpaths)}</g>'
        src_nt = erase(src_nt, base, lrm)
    data['leaders'] = len(lpaths)

    # light: what is lighter than the paper
    light_svg = ''
    lc = np.clip(1 - (1 - src_nt) / np.maximum(1 - base, 1e-3), 0, 1)
    lc = np.where((src_nt > base).any(-1, keepdims=True), lc, 0)
    lamt = cv2.GaussianBlur(lc.mean(-1), (0, 0), 0.7)
    lt = cfg.get('light_t', 0.10)
    lmask = cv2.morphologyEx((lamt > lt).astype(np.uint8), cv2.MORPH_OPEN, V.disk(cfg.get('light_open', 0)))
    lmask = V.clean_mask(lmask, cfg.get('light_min', 12), 6)
    base1 = base
    if lmask.any():
        prof = V.profile(lmask, lc)
        d = V.outline(cv2.GaussianBlur(lmask.astype(np.float32), (0, 0), 0.6), corner_deg=cfg.get('corner', 55))
        df, body = V.shaded('L0', d, prof, cfg.get('blur', 0.2))
        defs.append(df)
        light_svg = f'<g id="light" style="mix-blend-mode:screen">{body}</g>'
        lr = V.render(V.svg_doc('<rect width="512" height="512" fill="black"/><defs>' + defs[0] + df + '</defs>'
                                + body), background='black')
        base1 = 1 - (1 - base) * (1 - lr)
        data['light'] = {'area': int(lmask.sum()), 'profile': [[round(b, 2), V.hexc(c)] for b, c in prof]}

    # fills: broad ink, by hue
    # the zone's collision, for a map that says its fills are its ground
    # ("mesh": true, or by ink: {"orange": "ground"}; the names are Grounds').
    # Not every map's are: some paint the slopes, or a river the collision
    # doesn't have.  Tuning, all optional: mesh_reach, mesh_agree, mesh_ink,
    # mesh_speck, mesh_ease (mesh_edge); mesh_slope, mesh_rise, mesh_share,
    # mesh_soft (Grounds); rim_within (rim_first)
    grounds = Grounds(key, raw, os.path.dirname(base_dir), cfg) if cfg.get('mesh') else None
    ink = V.ink_of(src_nt, base1)
    amt = cv2.GaussianBlur(V.od(ink).sum(-1), (0, 0), 0.7)
    opened = cv2.morphologyEx(amt, cv2.MORPH_OPEN, V.disk(cfg.get('fill_open', 2)))
    fmask = V.clean_mask(opened > cfg.get('fill_t', 0.16), cfg.get('fill_min', 60), cfg.get('fill_hole', 12))
    fmask = thick(fmask, cfg.get('fill_thick', 2.5))
    fills_svg, fill_bodies, fdefs = '', [], []
    data['fills'] = []
    edge_band = np.zeros_like(fmask)
    fill_core = np.zeros_like(fmask)
    moved = np.zeros_like(fmask)  # where a fill's edge left the picture's for the ground's
    if fmask.any():
        # an ink counts with 'hue_min' pixels of its hue (default: fill_min), and
        # the map's main ink is the biggest, or the one 'main_ink' names: two
        # inks of nearly one size (Port Jeuno's ways and pools) can go either way
        classes, names = (hue_classes(ink, fmask, cfg.get('hue_min', cfg.get('fill_min', 60)))
                          if cfg.get('fill_hues', True) else ([fmask], ['ink']))
        close = V.disk(cfg.get('fill_close', 2))
        biggest = (names.index(cfg['main_ink']) if cfg.get('main_ink') in names
                   else max(range(len(classes)), key=lambda i: classes[i].sum()))
        # the map's main ink must be broad to count as a fill; another ink is
        # there because of its hue, and may be as narrow as a pool
        for i in range(len(classes)):
            if i != biggest and names[i] in {n for n, _, _ in HUE_SECTORS}:
                ev = hue_evidence(ink, amt, names[i])
                # grown only into what touches it, and never into another ink
                grown = cv2.dilate(classes[i].astype(np.uint8), V.disk(6)).astype(bool) & ev
                classes[i] = classes[i] | (grown & ~fmask)
        anyc = np.zeros_like(fmask)
        for cm in classes:
            anyc |= cm
        classes = [thick(V.clean_mask(cv2.morphologyEx(cm.astype(np.uint8), cv2.MORPH_CLOSE, close) & anyc,
                                      cfg.get('fill_min', 60) if i == biggest else 12,
                                      cfg.get('fill_hole', 12) if i == biggest else cfg.get('wash_hole', 150)),
                         cfg.get('fill_thick', 2.5) if i == biggest else 1.5) for i, cm in enumerate(classes)]
        allc = np.zeros_like(fmask)
        for cm in classes:
            allc |= cm
        amt5 = cv2.GaussianBlur(V.od(ink).sum(-1), (0, 0), 0.5)
        for i, cm in enumerate(classes):
            if not cm.any():
                continue
            # the edge sits where the rim is half as dark as it gets
            dt = cv2.distanceTransform(cm.astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
            rim = float(np.median(amt5[cm & (dt >= 1) & (dt <= 3)])) if (cm & (dt <= 3)).any() else 0.3
            level = max(cfg.get('fill_t', 0.16), 0.5 * rim)
            near = cv2.dilate(cm.astype(np.uint8), V.disk(2)).astype(bool) & ~(allc & ~cm)
            field = np.where(dt > cfg.get('snap_depth', 1.0), 10.0, np.where(near, amt5, 0.0)).astype(np.float32)
            cm2 = V.clean_mask(field > level, cfg.get('fill_min', 60) if i == biggest else 12,
                               cfg.get('fill_hole', 12) if i == biggest else cfg.get('wash_hole', 150))
            if not cm2.any():
                continue
            ef = np.minimum(np.where(cm2 | (field > level), field, 0.0), 2 * level)
            ef = cv2.GaussianBlur(ef.astype(np.float32), (0, 0), cfg.get('fill_soft', 0.7))
            r4 = cv2.resize(ef, (V.SIZE * UP, V.SIZE * UP), interpolation=cv2.INTER_CUBIC) > level
            # the edge, where the zone's ground has one close by, is the
            # ground's: the ground the map's "mesh" names for this ink
            info = None
            mc = cfg.get('mesh')
            gname = mc.get(names[i]) if isinstance(mc, dict) else ('ground' if mc else None)
            if grounds and gname:
                snapped, info = mesh_edge(r4, grounds, gname, amt5, level, cfg)
                if snapped is not None:
                    was = cm2
                    r4 = snapped
                    cm2 = cv2.resize(r4.astype(np.float32), (V.SIZE, V.SIZE), interpolation=cv2.INTER_AREA) > 0.5
                    moved |= cv2.dilate((was ^ cm2).astype(np.uint8), V.disk(1)).astype(bool)
            prof = V.profile(cm2, ink)
            if info and 'changed' in info:
                # the ground's edge is where the painted rim ends; the bands
                # out past the rim's darkest are the paint fading into the
                # paper, which the picture has crisp: the rim starts at the edge
                prof, info['rim'] = rim_first(prof, cfg.get('rim_within', 3.0))
            d = V.outline_mask(r4, UP, eps=cfg.get('fill_eps', 0.1), corner_deg=cfg.get('corner', 55))
            df, body = V.shaded(f'F{i}', d, prof, cfg.get('blur', 0.2))
            fdefs.append(df)
            fill_bodies.append(body)
            fill_core |= cv2.erode(cm2.astype(np.uint8), V.disk(2)).astype(bool)
            # the rim the lines leave to the fill: as far either side of an
            # edge on the ground as the painted rim may stray from it
            rr = int(math.ceil(cfg.get('mesh_reach', 3.0))) if info and 'changed' in info else 2
            ring = cv2.dilate(cm2.astype(np.uint8), V.disk(rr)) - cv2.erode(cm2.astype(np.uint8), V.disk(rr))
            edge_band |= ring.astype(bool)
            data['fills'].append({'ink': names[i], 'area': int(cm2.sum()), 'edge': round(level, 3),
                                  'profile': [[round(b, 2), V.hexc(c)] for b, c in prof]})
            if info:
                data['fills'][-1]['mesh'] = info
                print(f'  fill {names[i]}: mesh {info}')
        defs.extend(fdefs)
        fills_svg = f'<g id="fills" style="mix-blend-mode:multiply">{"".join(fill_bodies)}</g>'
        fr = V.render(V.svg_doc(white + '<defs>' + defs[0] + ''.join(fdefs) + '</defs>' + ''.join(fill_bodies)),
                      background='white')
    else:
        fr = np.ones_like(base)
    base2 = base1 * fr


    # lines: thin ink the fills leave unexplained; a second, fainter pass
    # ('line_t2') is there for a map that needs it, but mostly traces grain
    paths, stats = [], []
    base3 = base2
    for t_line in [t for t in (cfg.get('line_t', 0.14), cfg.get('line_t2')) if t]:
        resid = V.ink_of(src_nt, base3)
        pp, st_ = trace_lines(resid, edge_band, fill_core, t_line, cfg)
        if not pp:
            continue
        paths += pp
        stats.append(st_)
        lr = V.render(V.svg_doc(white + ''.join(pp)), background='white')
        base3 = base3 * lr
    lines_svg = f'<g id="lines" style="mix-blend-mode:multiply">{"".join(paths)}</g>' if paths else ''
    data['lines'] = stats

    # patches: wherever the drawing so far is still visibly off (a pale pool in a
    # dark fill, a thin river the line passes missed), the source's own colour
    # (not the old rim, where a fill's edge moved onto the ground on purpose)
    patch_svg, pp, pst = patches(src_nt, base3, cfg, moved)
    data['patches'] = pst

    sym_svg = f'<g id="symbols" style="mix-blend-mode:multiply">{symbols}</g>' if symbols else ''
    text_svg = f'<g id="text" style="mix-blend-mode:multiply">{"".join(texts)}</g>' if texts else ''
    # and each layer clipped to inside the grid, so nothing reaches the ruler.
    # (Each on its own: one clipped group round them all would blend them
    # inside it, not with the paper.)
    layers = [light_svg, fills_svg, lines_svg, patch_svg, leader_svg, arrow_svg, sym_svg, icon_svg, text_svg]
    assert all(s.startswith('<g ') for s in layers if s)
    content = ''.join('<g clip-path="url(#inside)" ' + s[3:] for s in layers if s)
    inner = (f'<defs>{"".join(defs)}</defs>'
             f'<image id="paper" href="paper.png" width="512" height="512"/>'
             f'{frame}{content}')
    data['svg'] = V.svg_doc(inner, extra=f' data-map="{key}"')
    return data


# ---------------------------------------------------------------------------
# review: original against vector, one page.
# ---------------------------------------------------------------------------

def git_out(*args):
    """A git command's output, run here; '' where git can't answer."""
    try:
        r = subprocess.run(['git', *args], cwd=HERE, capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return ''
    return r.stdout.strip() if r.returncode == 0 else ''


def cmd_review(a):
    cfg_all = load_maps_json()
    maps_dir = os.path.join(a.build, 'maps')
    base_dir = os.path.join(a.build, 'base')
    out = os.path.join(a.build, 'review')
    os.makedirs(out, exist_ok=True)
    fams = json.load(open(os.path.join(base_dir, 'families.json')))
    items = []
    Image.open(os.path.join(base_dir, 'paper.png')).save(os.path.join(out, 'paper.png'))
    for key, c in cfg_all['maps'].items():
        jp = os.path.join(maps_dir, key + '.json')
        if not os.path.exists(jp):
            continue
        d = json.load(open(jp, encoding='utf-8'))
        Image.open(os.path.join(a.raw, key + '.png')).convert('RGB').save(os.path.join(out, f'{key}-game.png'))
        svg = open(os.path.join(maps_dir, key + '.svg'), encoding='utf-8').read()
        with open(os.path.join(out, f'{key}.svg'), 'w', encoding='utf-8') as fo:
            fo.write(svg)
        # the drawing goes in the page itself: a page opened from disk may not
        # fetch files beside it
        items.append({'key': key, 'name': c.get('name', key), 'note': c.get('note', ''), 'metrics': d['metrics'],
                      'kb': d['bytes'] // 1024, 'labels': len(d.get('labels', [])),
                      'leaders': d.get('leaders', 0), 'arrows': len(d.get('arrows', [])),
                      'icons': len(d.get('icons', [])),
                      'fills': len(d.get('fills', [])), 'family': d['family'], 'svg': svg})
    # which build the page shows, so feedback written against an older one
    # says so
    when = time.strftime('%Y-%m-%d %H:%M')
    commit = git_out('rev-parse', '--short', 'HEAD') or 'an unknown commit'
    if git_out('status', '--porcelain', '--', '.'):
        commit += ' with uncommitted changes'
    stamp = {'time': when, 'commit': commit, 'stamp': f'{when} {commit}'}
    tpl = open(os.path.join(HERE, 'review.html'), encoding='utf-8').read()
    page = tpl.replace('/*MAPS*/[]', json.dumps(items, ensure_ascii=False).replace('</', '<\\/'))
    page = page.replace('/*BUILD*/{}', json.dumps(stamp, ensure_ascii=False))
    with open(os.path.join(out, 'index.html'), 'w', encoding='utf-8') as fo:
        fo.write(page)
    print('review page:', os.path.join(out, 'index.html'), f'({len(items)} maps)')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('cmd', choices=['base', 'boxes', 'icons', 'map', 'review', 'all'])
    ap.add_argument('keys', nargs='*')
    ap.add_argument('--build', default=os.path.join(HERE, 'build'))
    ap.add_argument('--raw', default=None)
    a = ap.parse_args()
    a.raw = a.raw or os.path.join(a.build, 'raw')
    if a.cmd in ('base', 'all'):
        cmd_base(a)
    if a.cmd == 'boxes':
        cmd_boxes(a)
    if a.cmd == 'icons':
        cmd_icons(a)
    if a.cmd in ('map', 'all'):
        cmd_map(a)
    if a.cmd in ('review', 'all'):
        cmd_review(a)


if __name__ == '__main__':
    main()
