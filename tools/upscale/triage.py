"""
UberMap - the automated first pass over the AI upscales.

    tools/upscale/.venv/Scripts/python -I tools/upscale/triage.py
        [KEY ...] [--src G:/test] [--ai G:/test/ai_2048]
        [--results C:/Users/dcich/MapUpscale/results] [--aligned DIR] [--out FILE]
        [--rejected tools/upscale/rejected.json] [--jobs N] [--force]

Goes through every distinct picture (dupes.json folds the game's copies of one
picture into the key that stands for them), and for each:

  1. gathers its upscales: <ai>/<key>.png of every copy, and the Grok Bot's
     <results>/<key>-*.png for every copy, less those the review turned down
     (rejected.json, written by rejects.py: a file counts as turned down while
     its size and time are the ones recorded) and, for a picture turned down,
     any upscale older than the turn-down: it waits for a redo
  2. measures each one's grid (align.py) and, when the ruler's lines are off,
     writes the upscale rescaled into place to <aligned>/<file>.png
  3. measures what it then is (build_review.measure: the grid kept, the
     drawing, the tone, the border, the parchment's texture)
  4. keeps the best: one that passes over one that fails, then the lower score

and gives the picture a verdict:

  pass      the upscale passes as it is
  aligned   it passes once rescaled into place (the aligned file is the one
            to use)
  review    it fails a check that rescaling does not fix (offgrid: its
            ruler lines are off and rescaling could not bring them within
            align.FIXED_TOL): look at it, and send it back to Grok if the
            measures are right
  waiting   there is no upscale yet, or every one was turned down (a redo
            is due)

Writes <out> (default tools/upscale/build/triage.json), read by
build_review.py (the page then lists one row per picture, the image to judge
being the one triage kept) and by install.py.  Each upscale's figures are
kept against its file's size and time, so a rerun only measures what is new.
Name keys to redo only those; --force measures everything again.

Needs Pillow and NumPy.
"""

import argparse
import json
import os
import re
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import align as AL              # noqa: E402
import build_review as B        # noqa: E402
import dupes as D               # noqa: E402

HERE = Path(__file__).resolve().parent
KEY = re.compile(r'^(-?\d+)_(\d+)$')
BOT = re.compile(r'^(-?\d+_\d+)-\d{8}-\d{6}-\d+$')     # the Grok Bot's <key>-<date>-<time>-<ms>.png
VERSION = f'm{B.MEASURES}a2'                            # bump a1 when align.py changes what it writes


def key_order(k):
    return tuple(int(v) for v in k.split('_'))


def candidates(keys, ai_dir, results_dir):
    """{key: [upscale paths]} from --ai and the Grok Bot's results."""
    out = {k: [] for k in keys}
    for k in keys:
        p = Path(ai_dir) / f'{k}.png'
        if p.exists():
            out[k].append(p)
    if results_dir and Path(results_dir).is_dir():
        for p in sorted(Path(results_dir).glob('*.png')):
            m = BOT.match(p.stem)
            if m and m.group(1) in out:
                out[m.group(1)].append(p)
    return out


def norm(path):
    return os.path.normcase(os.path.normpath(str(path)))


def load_rejected(path):
    """{picture: [rejection]} from rejects.py's file, or {} without one."""
    p = Path(path)
    return json.loads(p.read_text(encoding='utf-8')) if p.exists() else {}


def is_rejected(path, rejections):
    """Whether to leave this upscale out of a picture the review turned down:
    it is the file turned down, not since replaced (a new file written to the
    same path is a new upscale), or it is older than the turn-down (the review
    asked for a redo, not for the next best of what was there)."""
    path = Path(path)
    st = path.stat()
    for r in rejections:
        if norm(r['file']) == norm(path) and r.get('size') in (None, st.st_size) \
                and r.get('mtime') in (None, int(st.st_mtime)):
            return True
    last = max((r.get('at') or 0 for r in rejections), default=0)
    return st.st_mtime <= last


def sig(*paths):
    parts = [VERSION]
    for p in paths:
        st = Path(p).stat()
        parts.append(f'{st.st_size}:{int(st.st_mtime)}')
    return '|'.join(parts)


def aligned_name(path):
    """The aligned file's name: the upscale's own (<key>.png for one from
    --ai, <key>-<time>.png for a Grok Bot result), so they never collide."""
    return f'{Path(path).stem}.png'


def job(args):
    """Align, then measure, one upscale against its own game map."""
    key, game, upscale, out = args
    try:
        r = AL.align(game, upscale, out)
        image = out if r['status'] == 'aligned' else upscale
        if r['status'] != 'aligned' and Path(out).exists():
            Path(out).unlink()                  # left from an earlier, worse file
        m = B.measure(game, image)
        if r['status'] == 'unfixed':            # off, and rescaling could not bring it within tolerance
            m['problems'] = m['problems'] + ['offgrid']
            m['score'] = round(m['score'] + 3 + (r['after'] or r['before'])['err'] / 2, 2)
        return {'key': key, 'file': str(upscale), 'image': str(image), 'align': {
            'status': r['status'],
            'before': r['before']['err'], 'after': (r['after'] or {}).get('err'),
            'scale': [r['before']['axes'][ax].get('scale') for ax in 'xy'],
            'bend': max((r['before']['axes'][ax].get('bend') or 0) for ax in 'xy')},
            'm': m, 'pass': not m['problems']}
    except Exception as e:                      # a half-written file, an unreadable one
        return {'key': key, 'file': str(upscale), 'error': f'{type(e).__name__}: {e}'}


def rank(c):
    """Best first: a pass, the lower score, one that needed no rescaling (each
    resampling softens it a little), the texture nearer the game's, the grid
    nearer its place."""
    return (0 if c.get('pass') else 1, c['m']['score'], 0 if c['align']['status'] == 'ok' else 1,
            -c['m']['tex_corr'], c['m'].get('grid_err') or 0)


def main():
    ap = argparse.ArgumentParser(description='The automated first pass over the AI upscales.')
    ap.add_argument('keys', nargs='*', help='only these pictures (any copy names its picture)')
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    ap.add_argument('--ai', default='G:/test/ai_2048', help='the upscales, <zone>_<map>.png')
    ap.add_argument('--results', default='C:/Users/dcich/MapUpscale/results',
                    help="the Grok Bot's upscales, <zone>_<map>-<time>.png ('' for none)")
    ap.add_argument('--aligned', default=str(HERE / 'build' / 'aligned'), help='where aligned upscales go')
    ap.add_argument('--dupes', default=str(D.DEFAULT))
    ap.add_argument('--out', default=str(HERE / 'build' / 'triage.json'))
    ap.add_argument('--rejected', default=str(HERE / 'rejected.json'),
                    help="the upscales the review turned down (rejects.py); '' for none")
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    ap.add_argument('--force', action='store_true', help='measure everything again')
    a = ap.parse_args()

    src, ai, aligned, out = Path(a.src), Path(a.ai), Path(a.aligned), Path(a.out)
    for p in (src, ai):
        if not p.is_dir():
            sys.exit(f'no folder {p}')
    if Path(a.aligned).resolve().is_relative_to(src.resolve()):
        sys.exit(f'--aligned must not be inside {src}: the game maps and upscales there are read only')
    aligned.mkdir(parents=True, exist_ok=True)
    out.parent.mkdir(parents=True, exist_ok=True)

    keys = sorted((p.stem for p in src.glob('*.png') if KEY.match(p.stem)), key=key_order)
    to_keep = D.load(a.dupes)
    if not to_keep:
        print(f'(no {a.dupes}: run dupes.py to fold copies of one picture together)')
    same = {}
    for k in keys:
        same.setdefault(to_keep.get(k, k), []).append(k)
    pictures = sorted(same, key=key_order)
    if a.keys:
        want = {to_keep.get(k, k) for k in a.keys}
        unknown = want - set(pictures)
        if unknown:
            sys.exit(f"no game map for: {' '.join(sorted(unknown))}")
    else:
        want = set(pictures)

    cands = candidates(keys, ai, a.results)
    rejected = load_rejected(a.rejected) if a.rejected else {}
    turned = {}                                 # picture -> its candidates turned down
    for pic in pictures:
        rj = rejected.get(pic, [])
        for k in same[pic]:
            keep = []
            for f in cands[k]:
                (turned.setdefault(pic, []) if rj and is_rejected(f, rj) else keep).append(f)
            cands[k] = keep
    old = json.loads(out.read_text(encoding='utf-8')) if out.exists() else {}
    cache = {} if a.force else old.get('measured', {})

    # every upscale of the wanted pictures, measured unless its figures are current
    jobs, measured = [], {}
    for pic in pictures:
        if pic not in want:
            continue
        for k in same[pic]:
            for f in cands[k]:
                if time.time() - f.stat().st_mtime < 5:
                    continue                    # still being written
                o = aligned / aligned_name(f)
                s = sig(src / f'{k}.png', f)
                c = cache.get(str(f))
                if c and c.get('sig') == s and 'error' not in c and \
                        (c['align']['status'] != 'aligned' or o.exists()):
                    measured[str(f)] = c
                else:
                    jobs.append((k, str(src / f'{k}.png'), str(f), str(o), s))
    if jobs:
        print(f'measuring {len(jobs)} upscale(s) on {a.jobs} process(es)...')
        t0 = time.time()
        with ProcessPoolExecutor(a.jobs) as pool:
            for i, (j, r) in enumerate(zip(jobs, pool.map(job, [j[:4] for j in jobs], chunksize=2)), 1):
                r['sig'] = j[4]
                measured[r['file']] = r
                if 'error' in r:
                    print(f"  {r['file']}: {r['error']}")
                if i % 50 == 0:
                    print(f'  {i}/{len(jobs)}  {time.time() - t0:.0f} s')

    # one verdict per picture
    old_pics = old.get('pictures', {})
    pics = {}
    for pic in pictures:
        if pic not in want:
            if pic in old_pics:
                pics[pic] = old_pics[pic]
            continue
        cs = [measured[str(f)] for k in same[pic] for f in cands[k]
              if str(f) in measured and 'error' not in measured[str(f)]]
        rec = {'same': [k for k in same[pic] if k != pic]}
        if rejected.get(pic):
            rec['rejected'] = [{f: r.get(f) for f in ('file', 'on', 'notes', 'marks')}
                               for r in rejected[pic]]
        if not cs:
            rec['verdict'] = 'waiting'
            pics[pic] = rec
            continue
        best = min(cs, key=rank)
        rec.update({
            'verdict': ('pass' if best['align']['status'] == 'ok' else 'aligned') if best['pass'] else 'review',
            'from': best['key'], 'file': best['file'], 'image': best['image'],
            'align': best['align'], 'm': best['m'],
            'others': [{'file': c['file'], 'pass': c['pass'], 'score': c['m']['score'],
                        'align': c['align']['status'], 'problems': c['m']['problems']}
                       for c in sorted(cs, key=rank) if c is not best],
        })
        pics[pic] = rec

    keep_files = {str(f) for k in keys for f in cands[k]} | {str(f) for fs in turned.values() for f in fs}
    report = {'time': time.strftime('%Y-%m-%d %H:%M'), 'version': VERSION,
              'src': str(src).replace('\\', '/'), 'ai': str(ai).replace('\\', '/'),
              'results': (a.results or '').replace('\\', '/'), 'aligned': str(aligned).replace('\\', '/'),
              'pictures': pics,
              'measured': {f: r for f, r in {**cache, **measured}.items() if f in keep_files}}
    out.write_text(json.dumps(report, indent=0), encoding='utf-8')

    counts = {}
    for p in pics.values():
        counts[p['verdict']] = counts.get(p['verdict'], 0) + 1
    print(f"{len(pics)} pictures ({len(keys)} game maps): " +
          ', '.join(f'{counts.get(v, 0)} {v}' for v in ('pass', 'aligned', 'review', 'waiting')))
    if turned:
        n = sum(len(v) for v in turned.values())
        print(f'  {n} upscale(s) of {len(turned)} picture(s) left out: the review turned them down')
    probs = {}
    for p in pics.values():
        if p['verdict'] == 'review':
            for n in p['m']['problems']:
                probs[n] = probs.get(n, 0) + 1
    if probs:
        print('  review, by problem: ' + ', '.join(f'{n} {c}' for n, c in sorted(probs.items(), key=lambda x: -x[1])))
    other = [(k, p) for k, p in pics.items() if p.get('file') and Path(p['file']).parent.resolve() != ai.resolve()]
    if other:
        print(f'  {len(other)} picture(s) use a Grok Bot result')
    alt = [(k, p) for k, p in pics.items() if p.get('from') and p['from'] != k]
    if alt:
        print(f"  {len(alt)} picture(s) use a copy's upscale: " +
              ' '.join(f"{k}<-{p['from']}" for k, p in sorted(alt, key=lambda x: key_order(x[0]))))
    print(f'-> {out}')


if __name__ == '__main__':
    main()
