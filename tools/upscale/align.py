"""
UberMap - is an AI upscale's grid where the game's is, and put it back if not.

    tools/upscale/.venv/Scripts/python -I tools/upscale/align.py GAME.png UPSCALE.png
        [--out OUT.png] [--json]

Finds each of the ruler's 16 + 16 lines in the 2048 px upscale, one cell span
at a time, by matching the line's cross-section against the game map's own
(enlarged to 2048).  The span offsets of one line agree to a few tenths of a
pixel on the upscales seen so far: Grok stretches or squeezes a whole axis, a
little unevenly, but does not bend lines.  So each axis gets a mapping from
where a line belongs to where it is (piecewise linear through the lines found;
straight beyond the outermost ones), and the fix is to resample the upscale
through those two mappings: a rescale, cell span by cell span.

Prints the offsets per line (px at 2048; the game's 1 px line is 4 px wide
there), and with --out writes the aligned image and measures it again.  Exit
code 0 when the grid is (or, with --out, has been made) accurate, 1 when it is
not, 2 when an image cannot be read or the grid cannot be measured.

Needs Pillow and NumPy.
"""

import argparse
import json
import sys

import numpy as np
from PIL import Image

N = 2048                                     # the upscale's size
K = N / 512                                  # 2048 px per game px
GRID = [16 + 32 * i for i in range(16)]      # the ruler's lines, in 512-map px

TOL = 1.5          # a line within this many 2048 px of its place is accurate
FIXED_TOL = 1.0    # after aligning, every line must be within this
MIN_LINES = 6      # lines needed on an axis to measure (and so to align) it
SEARCH = 24        # px either way a line is looked for
HALF = 14          # half-width of the cross-section matched, px


def _smooth(v, r):
    k = np.ones(2 * r + 1) / (2 * r + 1)
    return np.convolve(np.pad(v, r, mode='edge'), k, 'valid')


def centre(g):
    """Where the game's 1 px line at g (512 px) is centred at 2048, in pixel
    index coordinates (pixel i's value sits at i)."""
    return K * g + (K - 1) / 2


def span_offsets(game_big, ai):
    """Each ruler line's offset in the upscale, span by span.  game_big, ai:
    grey float arrays, 2048 square.  Returns a list of (axis, g, j, offset,
    match): axis 'x' for the vertical lines (their x is measured), j the cell
    span along the line, offset in px (+ = right / down), match the normalised
    correlation of the cross-sections (1 = identical shape)."""
    out = []
    ds = np.arange(-SEARCH, SEARCH + 0.01, 0.25)
    for axis in 'xy':
        G, A = (game_big, ai) if axis == 'x' else (game_big.T, ai.T)
        for g in GRID:
            c = centre(g)
            lo = max(int(c) - HALF - SEARCH - 2, 0)
            hi = min(int(c) + HALF + SEARCH + 3, N)
            xs = np.arange(lo, hi, dtype=np.float64)
            tm = np.abs(xs - c) <= HALF
            if tm.sum() < 2 * HALF - 2:
                continue
            tx = xs[tm]
            for j in range(15):
                # along the line, away from the crossings
                a0, a1 = int(K * (16 + 32 * j + 4)), int(K * (16 + 32 * (j + 1) - 4))
                pg = G[a0:a1, lo:hi].mean(0)
                pa = A[a0:a1, lo:hi].mean(0)
                pg = pg - _smooth(pg, 10)
                pa = pa - _smooth(pa, 10)
                t = pg[tm] - pg[tm].mean()
                tn = np.sqrt((t * t).sum())
                if tn < 1e-6 * len(t) or t.std() < 1.0:     # nothing in the game's map to match
                    continue
                b = np.interp((tx[None, :] + ds[:, None]).ravel() - lo,
                              np.arange(hi - lo), pa).reshape(len(ds), len(tx))
                b = b - b.mean(1, keepdims=True)
                cs = (b @ t) / (np.sqrt((b * b).sum(1)) * tn + 1e-9)
                k = int(np.argmax(cs))
                sub = 0.0
                if 0 < k < len(cs) - 1:
                    den = cs[k - 1] - 2 * cs[k] + cs[k + 1]
                    if abs(den) > 1e-12:
                        sub = 0.5 * (cs[k - 1] - cs[k + 1]) / den
                out.append((axis, g, j, float(ds[k] + 0.25 * sub), float(cs[k])))
    return out


def line_offsets(spans, min_match=0.6):
    """One offset per line, from its spans: the median of the spans that match
    well and did not run into the search's edge, when there are at least 3 of
    them and they agree (MAD under 1 px).  Returns {axis: {g: (offset, spans
    used)}}."""
    res = {'x': {}, 'y': {}}
    for axis in 'xy':
        for g in GRID:
            o = np.array([s[3] for s in spans if s[0] == axis and s[1] == g
                          and s[4] >= min_match and abs(s[3]) < SEARCH - 0.5])
            if len(o) < 3:
                continue
            med = float(np.median(o))
            if np.median(np.abs(o - med)) > 1.0:
                continue
            res[axis][g] = (med, len(o))
    return res


def drop_outliers(lines):
    """A line far from the line through its axis's others (over 6 px) is more
    likely a mismatch than a real kink: leave it out."""
    for axis in 'xy':
        d = lines[axis]
        while len(d) >= MIN_LINES:
            gs = np.array(sorted(d), dtype=np.float64)
            o = np.array([d[g][0] for g in sorted(d)])
            p = np.polyfit(gs, o, 1)
            r = np.abs(o - np.polyval(p, gs))
            i = int(np.argmax(r))
            if r[i] <= 6:
                break
            del d[int(gs[i])]
    return lines


def summarise(lines):
    """The figures a verdict needs, per axis and overall."""
    out = {'axes': {}}
    worst, measurable = 0.0, True
    for axis in 'xy':
        d = lines[axis]
        gs = sorted(d)
        offs = [round(d[g][0], 2) for g in gs]
        ax = {'lines': len(gs), 'at': gs, 'off': offs}
        if len(gs) >= MIN_LINES:
            p = np.polyfit(np.array([centre(g) for g in gs]), np.array(offs), 1)
            ax['scale'] = round(1 + float(p[0]), 5)
            ax['shift'] = round(float(np.polyval(p, N / 2)), 2)       # at the middle
            fit = np.polyval(p, [centre(g) for g in gs])
            ax['bend'] = round(float(np.abs(np.array(offs) - fit).max()), 2)
            worst = max(worst, max(abs(v) for v in offs))
        else:
            measurable = False
        out['axes'][axis] = ax
    out['measurable'] = measurable
    out['err'] = round(worst, 2) if measurable else None
    return out


EDGE_BAND = (0.8, 1.25)     # how far the band outside the outermost lines may be rescaled
REFINE = 2                  # further looks after the first alignment, when it falls short


def knots(d, n=N):
    """The mapping's fixed points on one axis, from the lines' offsets d
    {g: (offset, spans)}: each line's place to where the upscale has it, and
    the canvas's edges to its edges.  Grok draws the parchment out to the
    canvas's edges, so when it stretched the drawing it cropped the burnt
    edge, and the band outside the outermost line takes up the difference
    (stretching it a little) rather than running off the image."""
    gs = sorted(d)
    c = [-0.5] + [centre(g) for g in gs] + [n - 0.5]
    s = [-0.5] + [centre(g) + d[g][0] for g in gs] + [n - 0.5]
    return np.array(c), np.array(s)


def edge_bands(d, n=N):
    """How much the two outer bands are rescaled by the mapping (1 = not)."""
    c, s = knots(d, n)
    return ((s[1] - s[0]) / (c[1] - c[0]), (s[-1] - s[-2]) / (c[-1] - c[-2]))


def mapping(d, n=N):
    """Where each output pixel's value comes from on one axis: index positions
    into the upscale, piecewise linear through knots()."""
    c, s = knots(d, n)
    return np.interp(np.arange(n, dtype=np.float64), c, s)


def _lanczos(x, a=3):
    x = np.asarray(x, dtype=np.float64)
    out = np.sinc(x) * np.sinc(x / a)
    return np.where(np.abs(x) < a, out, 0.0)


def resample_axis(arr, src, axis, a=3):
    """arr sampled at positions src along axis (Lanczos-a).  Past the image's
    edge it is mirrored: a stretched upscale aligned has a few px at the edge
    to fill, and a mirror of the burnt edge reads as more burnt edge, where
    holding the last row would smear it into streaks."""
    arr = np.moveaxis(arr, axis, 0)
    n = arr.shape[0]
    base = np.floor(src).astype(int)
    frac = src - base
    out = np.zeros((len(src),) + arr.shape[1:], dtype=np.float64)
    wsum = np.zeros(len(src))
    for k in range(-a + 1, a + 1):
        w = _lanczos(frac - k, a)
        idx = base + k
        idx = np.where(idx < 0, -idx, idx)
        idx = np.where(idx > n - 1, 2 * (n - 1) - idx, idx)
        idx = np.clip(idx, 0, n - 1)
        out += w.reshape((-1,) + (1,) * (arr.ndim - 1)) * arr[idx]
        wsum += w
    out /= wsum.reshape((-1,) + (1,) * (arr.ndim - 1))
    return np.moveaxis(out, 0, axis)


def warp_maps(ai_rgb, mx, my):
    """The upscale resampled through the two axes' mappings."""
    A = np.asarray(ai_rgb, dtype=np.float64)
    A = resample_axis(A, mx, 1)
    A = resample_axis(A, my, 0)
    return Image.fromarray(np.clip(A + 0.5, 0, 255).astype(np.uint8), 'RGB')


def warp(ai_rgb, lines):
    """The upscale resampled so its lines land where the game's are."""
    return warp_maps(ai_rgb, mapping(lines['x']), mapping(lines['y']))


def load(game_path, ai_path):
    """The game's map enlarged to 2048 (bicubic) and the upscale at 2048, RGB."""
    game = Image.open(game_path).convert('RGB')
    if game.size != (512, 512):
        game = game.resize((512, 512), Image.BOX)
    ai = Image.open(ai_path).convert('RGB')
    if ai.size != (N, N):
        ai = ai.resize((N, N), Image.LANCZOS)
    return game.resize((N, N), Image.BICUBIC), ai


def grey(im):
    return np.asarray(im.convert('L'), dtype=np.float64)


def measure_grid(game_big, ai):
    """(summary, lines) for an upscale against the enlarged game map, both
    PIL images at 2048."""
    lines = drop_outliers(line_offsets(span_offsets(grey(game_big), grey(ai))))
    return summarise(lines), lines


def align(game_path, ai_path, out_path=None):
    """Measure; if the grid is off and measurable, write the aligned image to
    out_path and measure that.  Returns a dict: before, after (or None), and
    status: 'ok' (accurate as it is), 'aligned' (fixed), 'unfixed' (aligning
    did not bring it within FIXED_TOL), 'off' (off, and no out_path given) or
    'unmeasurable' (too few ruler lines to go by)."""
    game_big, ai = load(game_path, ai_path)
    before, lines = measure_grid(game_big, ai)
    res = {'before': before, 'after': None}
    if not before['measurable']:
        res['status'] = 'unmeasurable'
    elif before['err'] <= TOL:
        res['status'] = 'ok'
    elif out_path is None:
        res['status'] = 'off'
    elif not all(EDGE_BAND[0] <= b <= EDGE_BAND[1] for ax in 'xy' for b in edge_bands(lines[ax])):
        res['status'] = 'unfixed'       # so far off that the edge would be badly squashed or stretched
        res['bands'] = {ax: [round(b, 3) for b in edge_bands(lines[ax])] for ax in 'xy'}
    else:
        # A line hidden under the drawing at first is placed by its neighbours;
        # once the rest is in place it is often found, and a second look puts
        # it right.  The passes' mappings are composed, so the upscale is
        # still resampled only once.
        mx, my = mapping(lines['x']), mapping(lines['y'])
        fixed = warp_maps(ai, mx, my)
        after, more = measure_grid(game_big, fixed)
        idx = np.arange(N, dtype=np.float64)
        for _ in range(REFINE):
            if not after['measurable'] or after['err'] <= FIXED_TOL:
                break
            nx = np.interp(mapping(more['x']), idx, mx)
            ny = np.interp(mapping(more['y']), idx, my)
            again = warp_maps(ai, nx, ny)
            a2, m2 = measure_grid(game_big, again)
            if not a2['measurable'] or a2['err'] >= after['err']:
                break
            mx, my, fixed, after, more = nx, ny, again, a2, m2
        res['after'] = after
        if after['measurable'] and after['err'] <= FIXED_TOL:
            fixed.save(out_path, 'PNG', compress_level=6)
            res['status'] = 'aligned'
        else:
            res['status'] = 'unfixed'
    return res


def describe(s):
    if not s['measurable']:
        return 'grid not measurable (%s lines across, %s down)' % (
            s['axes']['x']['lines'], s['axes']['y']['lines'])
    parts = []
    for axis, nm in (('x', 'across'), ('y', 'down')):
        a = s['axes'][axis]
        parts.append('%s: scale %.4f, shift %+.1f, bend %.1f' % (nm, a['scale'], a['shift'], a['bend']))
    return 'worst line %.1f px off; %s' % (s['err'], '; '.join(parts))


def main():
    ap = argparse.ArgumentParser(description="Is an AI upscale's grid where the game's is? Align it if not.")
    ap.add_argument('game')
    ap.add_argument('upscale')
    ap.add_argument('--out', metavar='OUT.png', help='write the aligned upscale here when it needs it')
    ap.add_argument('--json', action='store_true')
    a = ap.parse_args()
    try:
        r = align(a.game, a.upscale, a.out)
    except (OSError, ValueError) as e:
        print(f'ERROR: {e}')
        sys.exit(2)
    if a.json:
        print(json.dumps(r))
    else:
        print(f"{r['status'].upper()}: before: {describe(r['before'])}")
        if r['after']:
            print(f"  after: {describe(r['after'])}" + (f' -> {a.out}' if r['status'] == 'aligned' else ''))
    sys.exit({'ok': 0, 'aligned': 0, 'off': 1, 'unfixed': 1}.get(r['status'], 2))


if __name__ == '__main__':
    main()
