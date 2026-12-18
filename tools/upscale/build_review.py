"""
UberMap - the AI upscale review page.

    tools/upscale/.venv/Scripts/python -I tools/upscale/build_review.py
        [--src G:/test] [--ai G:/test/ai_2048] [--out tools/upscale/build/review]
        [--jobs N]

Pairs each of the game's maps in --src (<zone>_<map>.png, as tools/vector/dump.lua
writes them) with its AI upscale in --ai, measures how far the upscale strays
from the game's map, and writes <out>/index.html from review.html.  The page
loads the images where they lie, by file:// URL, so nothing is copied; run this
again to pick up upscales that arrived since.  A map with no upscale yet is
listed as waiting, and the page still tries to load one when it is opened.

"In UberMap" means a sheet the --baseline ref (main) ships art for, and the page's
Remapster view shows that art, copied out of git into <out>/baseline: once
tools/upscale/install.py has replaced a file in assets/zones, the working tree
no longer has it.  tools/upscale/installed.json, which install.py keeps, says
which upscales are in the addon and whether Grok has redone one since.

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

They are kept in <out>/metrics.json against each pair's size and time, so a
rebuild only measures what changed.  Needs Pillow and NumPy.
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


def measure(src_path, ai_path):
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

    f = 512 / W                                     # report offsets in 512-map px
    r2 = lambda v: round(float(v), 2)
    return {
        'de_mean': r2(inside.mean()), 'de_p95': r2(np.percentile(inside, 95)),
        'worst': r2(worst), 'worst_at': worst_at,
        'dx': r2(dx * f), 'dy': r2(dy * f), 'shift': r2(math.hypot(dx, dy) * f),
        'peak': round(float(peak), 3),
        'local': r2(loc * f), 'local_at': loc_at if loc * f >= 0.05 else None,
    }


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


def baseline_art(ref, out):
    """The sheets UberMap draws, as the baseline ref ships them (before any AI
    upscale was installed): key -> (path of a copy under out, 'remapster' or
    'game').  Copies are named by blob, so a rebuild reuses them."""
    try:
        tree = git('ls-tree', ref, 'assets/zones/')
    except (OSError, subprocess.CalledProcessError):
        print(f'  (no git ref {ref}: listing what assets/zones holds now instead)')
        tree = ''
    out.mkdir(parents=True, exist_ok=True)
    art = {}
    for line in tree.splitlines():
        meta, path = line.split('\t', 1)
        stem = Path(path).stem
        if not (path.endswith('.png') and KEY.match(stem)):
            continue
        blob = meta.split()[2]
        p = out / f'{blob}.png'
        if not p.exists():
            p.write_bytes(git('cat-file', 'blob', blob, text=False))
        with Image.open(p) as im:
            art[stem] = (p, 'remapster' if im.size[0] >= 2048 else 'game')
    if not art:
        for p in (ROOT / 'assets' / 'zones').glob('*.png'):
            if KEY.match(p.stem):
                with Image.open(p) as im:
                    art[p.stem] = (p, 'remapster' if im.size[0] >= 2048 else 'game')
    return art


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[1].strip())
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    ap.add_argument('--ai', default='G:/test/ai_2048', help='their AI upscales, same names')
    ap.add_argument('--out', default=str(HERE / 'build' / 'review'))
    ap.add_argument('--baseline', default='main',
                    help="the git ref whose assets/zones is the art before any upscale (default main)")
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    a = ap.parse_args()

    src_dir, ai_dir, out = Path(a.src), Path(a.ai), Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    names = zone_names()
    grok = grok_log(ai_dir)
    base = baseline_art(a.baseline, out / 'baseline')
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
        if not apath.exists():
            continue
        st_s, st_a = sp.stat(), apath.stat()
        if time.time() - st_a.st_mtime < 5:          # still being written
            continue
        sig[k] = f'{st_s.st_size}:{int(st_s.st_mtime)}:{st_a.st_size}:{int(st_a.st_mtime)}'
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
        zid, mid = (int(v) for v in k.split('_'))
        sp, apath = src_dir / f'{k}.png', ai_dir / f'{k}.png'
        has_ai = apath.exists() and k in sig
        zp, used = base.get(k, (None, ''))
        with Image.open(sp) as im:
            sw = im.size[0]
        nm = names.get(zid, f'Zone {zid}')
        if per_zone[str(zid)] > 1:
            nm += f' · map {mid}'
        row = {'key': k, 'zone': zid, 'map': mid, 'name': nm, 'used': used, 'sw': sw,
               'src': uri(sp), 'ai': uri(apath) if has_ai else '',
               'aipath': str(apath).replace('\\', '/'),
               'ref': uri(zp) if used == 'remapster' else ''}
        if has_ai:
            with Image.open(apath) as im:
                row['w'], row['h'] = im.size
            st = apath.stat()
            row['kb'] = round(st.st_size / 1024)
            row['aiv'] = int(st.st_mtime)
            row['m'] = cache.get(k, {}).get('m')
        if k in installed:
            i = installed[k]
            same = has_ai and i.get('ai_bytes') == st.st_size and i.get('ai_mtime') == int(st.st_mtime)
            row['inst'] = {'on': i.get('installed', ''), 'stale': not same}
        if k in grok:
            row['g'] = grok[k]
        maps.append(row)

    build = {'time': time.strftime('%Y-%m-%d %H:%M'), 'commit': git_commit(),
             'src': str(src_dir).replace('\\', '/'), 'ai': str(ai_dir).replace('\\', '/'),
             'stamp': f'{int(time.time()):x}'}
    page = (HERE / 'review.html').read_text(encoding='utf-8')
    page = page.replace('/*MAPS*/[]', json.dumps(maps, separators=(',', ':')))
    page = page.replace('/*BUILD*/{}', json.dumps(build))
    (out / 'index.html').write_text(page, encoding='utf-8')

    done = sum(1 for m in maps if m['ai'])
    print(f'{len(maps)} maps, {done} upscaled, {len(maps) - done} waiting')
    print((out / 'index.html').resolve().as_uri())


if __name__ == '__main__':
    main()
