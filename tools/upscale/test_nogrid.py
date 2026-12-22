"""
UberMap - tests for the "no grid" mode (build_review.added_lines / measure(grid=False),
check.py --no-grid, redo.py --no-grid), with no network and no game data.

    tools/upscale/.venv/Scripts/python -I tools/upscale/test_nogrid.py

Synthetic pictures: a parchment (smooth colour, grain, a few curves and blobs) at 512
as the "game map", its LANCZOS enlargement to 2048 as a clean upscale, and the same
with straight dark lines across it as a gridded one.  Checks that only the gridded one
gets the problem 'lines', that the ruler checks are left out, that the default
measure() output is unchanged, that check.py refuses --no-grid with --regrid, and the
redo.py prompt, checker command and regrid rules.

Prints each check and exits 1 if any fails.
"""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build_review as B  # noqa: E402
import redo as R  # noqa: E402

FAILED = []


def check(name, ok, detail=''):
    print(('ok    ' if ok else 'FAIL  ') + name + (f'  ({detail})' if detail else ''))
    if not ok:
        FAILED.append(name)


def parchment():
    """512 px paper: smooth colour, grain, a few irregular dark curves and blobs."""
    rng = np.random.default_rng(7)
    yy, xx = np.mgrid[0:512, 0:512] / 512.0
    base = np.stack([200 + 20 * np.sin(3 * xx + yy), 180 + 18 * np.cos(2 * yy + xx),
                     140 + 15 * np.sin(2 * xx - 3 * yy)], -1)
    base += rng.normal(0, 3, base.shape)
    im = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), 'RGB')
    d = ImageDraw.Draw(im)
    for i in range(6):
        t = np.linspace(0, 6.28, 40)
        cx, cy, r = 100 + 60 * i, 120 + 50 * (i % 3), 30 + 7 * i
        pts = [(cx + r * np.cos(a) * (1 + .3 * np.sin(3 * a + i)),
                cy + r * np.sin(a) * (1 + .2 * np.cos(2 * a))) for a in t]
        d.line(pts, fill=(60, 40, 30), width=2)
        d.ellipse([cx - 4, cy - 3, cx + 5, cy + 4], fill=(70, 50, 40))
    return im


def gridded(im):
    im = im.copy()
    d = ImageDraw.Draw(im)
    for g in range(160, 1900, 150):
        d.line([(g, 0), (g, 2047)], fill=(70, 55, 40), width=3)
        d.line([(0, g), (2047, g)], fill=(70, 55, 40), width=3)
    return im


def grey1024(im):
    return np.asarray(im.resize((1024, 1024), Image.BOX).convert('L'), dtype=np.float64)


def run_check(*args):
    return subprocess.run([sys.executable, '-I', str(HERE / 'check.py'), *args],
                          capture_output=True, text=True, timeout=300)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        game = parchment()
        clean = game.resize((2048, 2048), Image.LANCZOS)
        lined = gridded(clean)
        gp, cp, lp = tmp / 'game.png', tmp / 'clean.png', tmp / 'lined.png'
        game.save(gp)
        clean.save(cp)
        lined.save(lp)

        # 1. added_lines
        g1 = grey1024(game.resize((1024, 1024), Image.NEAREST))
        none = B.added_lines(g1, grey1024(clean))
        some = B.added_lines(g1, grey1024(lined))
        check('added_lines: clean upscale has none', none == [], str(none))
        check('added_lines: gridded upscale has some', len(some) > 0, str(some[:4]))
        check('added_lines: names look like x154 / y240',
              bool(some) and all(re.fullmatch(r'[xy]\d+', n) for n in some))

        # a straight line the game has, drawn 3 game px off (within what 'scaled' allows): not added
        ruled = game.copy()
        ImageDraw.Draw(ruled).line([(250, 40), (250, 470)], fill=(60, 45, 35), width=1)
        moved = clean.copy()
        ImageDraw.Draw(moved).line([(4 * 253, 160), (4 * 253, 1880)], fill=(60, 45, 35), width=4)
        shifted = B.added_lines(grey1024(ruled.resize((1024, 1024), Image.NEAREST)), grey1024(moved))
        check('added_lines: a game line 3 px off is not added', shifted == [], str(shifted))
        far = clean.copy()
        ImageDraw.Draw(far).line([(4 * 300, 160), (4 * 300, 1880)], fill=(60, 45, 35), width=4)
        apart = B.added_lines(grey1024(ruled.resize((1024, 1024), Image.NEAREST)), grey1024(far))
        check('added_lines: a line 50 px from the game\'s is added', apart == ['x300'], str(apart))

        # 2. measure (only 'lines' / 'grid' asserted: other problems may trip on synthetic art)
        mc = B.measure(gp, cp, grid=False)
        ml = B.measure(gp, lp, grid=False)
        md = B.measure(gp, cp)
        check('measure no-grid, clean: no lines problem', 'lines' not in mc['problems'], str(mc['problems']))
        check('measure no-grid, clean: no_grid True, grid None', mc.get('no_grid') is True and mc['grid'] is None)
        check('measure no-grid, gridded: lines, never grid',
              'lines' in ml['problems'] and 'grid' not in ml['problems'], str(ml['problems']))
        check('measure default: no no_grid / lines_added keys',
              'no_grid' not in md and 'lines_added' not in md)

        # 3. check.py
        out = tmp / 'out.png'
        r = run_check(str(gp), str(cp), '--no-grid', '--regrid', str(out))
        check('check.py --no-grid --regrid: exit 2, nothing written',
              r.returncode == 2 and not out.exists(), f'exit {r.returncode}')
        r = run_check(str(gp), str(lp), '--no-grid', '--json')
        try:
            probs = json.loads(r.stdout)['problems']
        except Exception:
            probs = None
        check('check.py --no-grid --json: gridded has lines', probs is not None and 'lines' in probs,
              (r.stderr or r.stdout)[-200:] if probs is None else str(probs))

    # 4. redo.py
    check('build_prompt no-grid is NO_GRID_PROMPT', R.build_prompt([], grid=False)[0] == R.NO_GRID_PROMPT)
    check('NO_GRID_PROMPT has no "15 by 15"', '15 by 15' not in R.NO_GRID_PROMPT)
    check('build_prompt default is BASE_PROMPT', R.build_prompt([])[0] == R.BASE_PROMPT)
    pr, extra = R.build_prompt(['lines'], grid=False)
    check('build_prompt lines sentence included', R.SENTENCE['lines'] in pr + str(extra))
    pr, _ = R.build_prompt(['grid', 'texture'], grid=False)
    check('build_prompt no-grid drops a grid problem', R.SENTENCE['grid'] not in pr
          and R.SENTENCE['texture'] in pr)
    check('build_prompt with the grid keeps it',
          R.build_prompt(['grid'])[0] == R.BASE_PROMPT + ' ' + R.SENTENCE['grid'])

    real_run = R.subprocess.run
    cmds = []

    def fake_run(cmd, *a, **k):
        cmds.append(cmd)
        return SimpleNamespace(stdout='{"pass": true, "problems": []}', returncode=0, stderr='')

    real_checker = R.run_checker
    try:
        R.subprocess.run = fake_run
        R.NO_GRID = True
        R.run_checker(Path('g.png'), Path('c.png'))
        check('run_checker adds --no-grid', '--no-grid' in cmds[-1], str(cmds[-1][-3:]))
        try:
            R.run_checker(Path('g.png'), Path('c.png'), regrid_out=Path('x.png'))
            raised = False
        except RuntimeError:
            raised = True
        check('run_checker refuses regrid_out', raised)

        def no_call(*a, **k):
            raise AssertionError('checker called')

        R.run_checker = no_call
        chosen = {'pass': False, 'problems': ['grid'], 'file': 'x.png'}
        res = R.maybe_regrid('k', chosen)
        check('maybe_regrid untouched', res[0] is chosen and res[1] is False)
        try:
            R.parse_args(['--all', '--no-grid'])
            exited = False
        except SystemExit:
            exited = True
        check('parse_args --all --no-grid exits', exited)
    finally:
        R.NO_GRID = False
        R.subprocess.run = real_run
        R.run_checker = real_checker

    print('\nFAILED: ' + ', '.join(FAILED) if FAILED else '\nall ok')
    return 1 if FAILED else 0


if __name__ == '__main__':
    sys.exit(main())
