"""
UberMap - pass or fail one AI upscale against the game's map it was made from.

    tools/upscale/.venv/Scripts/python -I tools/upscale/check.py GAME.png UPSCALE.png
        [--json] [--align OUT.png] [--regrid OUT.png] [--no-grid]

Measures UPSCALE against GAME with build_review.py's measures and prints the
verdict: PASS, or FAIL with the problems found.  Exit code 0 on a pass, 1 on a
fail, 2 when an image cannot be read.  --json prints the measures and verdict as
one JSON object instead.

A pass means none of the major problems the review page flags:

  scaled    the frame lands more than 3 game px from where it belongs: the
            upscale was zoomed, cropped or shifted, so UberMap's grid and
            markers would sit wrong on it
  grid      under 80% of the ruler's line lengths kept, or 2 lines lost
  drawing   the line work and lettering match poorly (median under 0.7, or 6
            cells off)
  moved     a feature has moved more than 3 game px
  tone      the overall colour has drifted (delta E 12 or more)
  border    the A-O / 1-15 ruler border no longer matches
  texture   the parchment was repainted: its mottling and creases are not the
            game's (or are gone), measured on the plain paper once aligned

Not a fail, as align.py puts it right without a redo:

  offgrid   a ruler line lies more than 1.5 px (at 2048) from its place

--align OUT.png runs align.py first: when the grid is off it writes the
aligned upscale to OUT.png and measures that instead.  Without it an upscale
that is off by more than 3 game px fails as scaled.

--regrid OUT.png paints the game's own grid back onto the upscale wherever a
length of ruler line is missing, each line as dark as it is in the game's map
(a multiply, the way the game draws it), and writes OUT.png at 2048.  It only
does so when the drawing is where it belongs (frame off by 1.5 game px or
less); otherwise the lines would not meet the art, and it exits 1 without
writing.  It is the last resort when regenerating keeps losing the grid.

--no-grid is for a game map with no ruler grid (the sea route charts 46_0,
58_0 and 59_0).  grid and offgrid do not apply, and border compares the
chart's own border; instead

  lines     the upscale draws a straight line across the map where the game's
            map has none: a grid Grok added (build_review.added_lines)

--align and --regrid both work from the ruler's lines, so they are refused
with it.
"""

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_review as B        # noqa: E402  (the measures live there)
import align as A               # noqa: E402


def line_ratio(src, g, axis):
    """How the game darkens paper along ruler line g: the line's colour over its
    neighbours', per channel, median over the line's length."""
    S = np.asarray(src, dtype=np.float64)
    if axis == 'y':
        S = S.transpose(1, 0, 2)
    line = S[24:488, g]
    near = (S[24:488, g - 3] + S[24:488, g + 3]) / 2
    ok = near.mean(-1) > 60                     # on paper, not on a dark fill
    if ok.sum() < 20:
        return np.array([0.9, 0.88, 0.85])
    r = np.median(line[ok] / np.maximum(near[ok], 1), axis=0)
    return np.clip(r, 0.4, 1.0)


def regrid(src_path, ai_path, out_path):
    src = Image.open(src_path).convert('RGB').resize((512, 512), Image.BOX)
    ai = Image.open(ai_path).convert('RGB')
    if ai.size != (2048, 2048):
        ai = ai.resize((2048, 2048), Image.LANCZOS)
    g1 = np.asarray(src.resize((1024, 1024), Image.NEAREST).convert('L'), dtype=np.float64)
    a1 = np.asarray(ai.resize((1024, 1024), Image.BOX).convert('L'), dtype=np.float64)
    _, err = B.geometry(g1, a1)
    if err > 1.5:
        return None, f'frame off by {err:.1f} px: regenerate rather than regrid'
    missing = []
    B.grid_check(g1, a1, missing)
    A = np.asarray(ai, dtype=np.float64).copy()
    ratios = {}
    for axis, g, j in missing:
        r = ratios.setdefault((axis, g), line_ratio(src, g, axis))
        y0, y1 = 4 * (16 + 32 * j), 4 * (16 + 32 * (j + 1))
        x = 4 * g                               # the game's 1 px line is x..x+3 at 2048
        for dx, w in ((0, 0.5), (1, 1.0), (2, 1.0), (3, 0.5)):
            f = r ** w
            if axis == 'x':
                A[y0:y1, x + dx] *= f
            else:
                A[x + dx, y0:y1] *= f
    Image.fromarray(np.clip(A + 0.5, 0, 255).astype(np.uint8)).save(out_path, 'PNG', compress_level=6)
    return len(missing), None


def main():
    ap = argparse.ArgumentParser(description='Pass or fail an AI upscale against its game map.')
    ap.add_argument('game')
    ap.add_argument('upscale')
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--align', metavar='OUT.png', help='align the grid first, writing the result here')
    ap.add_argument('--regrid', metavar='OUT.png')
    ap.add_argument('--no-grid', action='store_true', help='the game map has no ruler grid')
    a = ap.parse_args()
    if a.no_grid and (a.align or a.regrid):
        ap.error('--align and --regrid work from the ruler grid: not with --no-grid')
    try:
        if a.align:
            r = A.align(a.game, a.upscale, a.align)
            if r['status'] == 'aligned':
                if not a.json:
                    print(f"aligned: worst line {r['before']['err']} -> {r['after']['err']} px -> {a.align}")
                a.upscale = a.align
            elif r['status'] != 'ok' and not a.json:
                print(f"not aligned ({r['status']})")
        if a.regrid:
            n, why = regrid(a.game, a.upscale, a.regrid)
            if n is None:
                print(f'NOT REGRIDDED: {why}')
                sys.exit(1)
            print(f'regridded {n} line length(s) -> {a.regrid}')
            a.upscale = a.regrid
        m = B.measure(a.game, a.upscale, grid=not a.no_grid)
    except (OSError, ValueError) as e:
        print(f'ERROR: {e}')
        sys.exit(2)
    with Image.open(a.upscale) as im:
        m['size'] = list(im.size)
    m['pass'] = not m['problems']
    if a.json:
        print(json.dumps(m))
    elif a.no_grid:
        added = m['lines_added']
        print(('PASS' if m['pass'] else 'FAIL: ' + ', '.join(m['problems'])) +
              f"  (lines added {len(added)}{' at ' + ' '.join(added[:6]) if added else ''}, "
              f"frame off {m['geo_err']} px, drawing {m['draw']}, "
              f"moved {m['local']} px, tone {m['tone']}, border {m['frame']}, "
              f"texture {m['tex_corr']}/{m['tex_energy']}"
              + (f"; minor: {', '.join(m['minor'])}" if m['minor'] else '') + ')')
    else:
        print(('PASS' if m['pass'] else 'FAIL: ' + ', '.join(m['problems'])) +
              f"  (grid {m['grid']:.0%}, frame off {m['geo_err']} px, drawing {m['draw']}, "
              f"moved {m['local']} px, tone {m['tone']}, border {m['frame']}, "
              f"texture {m['tex_corr']}/{m['tex_energy']}, lines off {m['grid_err']} px@2048"
              + (f"; fix: {', '.join(m['fix'])}" if m['fix'] else '')
              + (f"; minor: {', '.join(m['minor'])}" if m['minor'] else '') + ')')
    sys.exit(0 if m['pass'] else 1)


if __name__ == '__main__':
    main()
