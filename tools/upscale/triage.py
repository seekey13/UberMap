"""
UberMap - the automated first pass over the AI upscales.

    tools/upscale/.venv/Scripts/python -I tools/upscale/triage.py
        [KEY ...] [--src G:/test] [--ai G:/test/ai_2048]
        [--results DIR ...] [--aligned DIR] [--out FILE]
        [--rejected tools/upscale/rejected.json] [--picked tools/upscale/picked.json]
        [--allow-enlarged] [--every-map] [--jobs N] [--force]

Goes through every distinct picture that a warp lands on (the sheets of
lib/zonemaps.lua, read by warps.py; dupes.json folds the game's copies of one
picture into the key that stands for them), and for each:

  1. gathers its upscales: <ai>/<key>.png of every copy, and <results>/<key>-*.png
     for every copy from each --results folder (the Grok Bot's results, and
     redo.py's native 2K ones), less those the review turned down
     (rejected.json, written by rejects.py: a file counts as turned down while
     its size and time are the ones recorded) and, for a picture turned down,
     any upscale older than the turn-down: it waits for a redo.  A picture in
     picked.json has the one upscale the user chose there instead, turned
     down or not, while the file's size and time are the ones recorded:
     {picture: {file, size, mtime, verdict, on, why}}.  The review page takes
     the pick's verdict as given.
  2. measures each one's grid (align.py) and, when the ruler's lines are off,
     writes the upscale rescaled into place to <aligned>/<file>.png
  3. measures what it then is (build_review.measure: the grid kept, the
     drawing, the tone, the border, the parchment's texture), and whether the
     upscale is native 2048 or a smaller picture enlarged (native.py, on the
     file as it came)
  4. for a picture turned down, holds back a redo that is enlarged: only a
     native 2048 one counts as the redo (--allow-enlarged takes them too)
  5. keeps the best: one that passes over one that fails, then native over
     enlarged, then the lower score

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
Name keys to redo only those; --force measures everything again.  The report
holds only the warp pictures; --every-map covers every picture again, and a
KEY outside the warp sheets needs it.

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
import native as NV             # noqa: E402
import warps as W               # noqa: E402

HERE = Path(__file__).resolve().parent
KEY = re.compile(r'^(-?\d+)_(\d+)$')
BOT = re.compile(r'^(-?\d+_\d+)-\d{8}-\d{6}-\d+$')     # the Grok Bot's <key>-<date>-<time>-<ms>.png
VERSION = f'm{B.MEASURES}a2'                            # bump a1 when align.py changes what it writes
MAPUP = Path.home() / 'MapUpscale'
RESULTS = [MAPUP / 'results', MAPUP / 'native_2k']      # the Grok Bot's, then redo.py's


def key_order(k):
    return tuple(int(v) for v in k.split('_'))


def candidates(keys, ai_dir, results_dirs):
    """{key: [upscale paths]} from --ai and every --results folder."""
    out = {k: [] for k in keys}
    for k in keys:
        p = Path(ai_dir) / f'{k}.png'
        if p.exists():
            out[k].append(p)
    for d in results_dirs:
        if d and Path(d).is_dir():
            for p in sorted(Path(d).glob('*.png')):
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


def load_picked(path):
    """{picture: pick} from picked.json, or {} without one.  A pick is the upscale
    the user chose for a picture: {file, size, mtime, verdict, on, why}."""
    p = Path(path)
    return json.loads(p.read_text(encoding='utf-8')) if p.exists() else {}


def picked_file(pick, files):
    """The one of files a pick names, while its size and time are the ones
    recorded (a new file written to the same path is a new upscale), or None."""
    for f in files:
        st = Path(f).stat()
        if norm(f) == norm(pick['file']) and pick.get('size') in (None, st.st_size) \
                and pick.get('mtime') in (None, int(st.st_mtime)):
            return f
    return None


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


def native_job(path):
    """Only the native test, for an upscale measured before it existed."""
    try:
        return path, NV.high_band_db(path)
    except Exception:                           # unreadable: the full job reports it
        return path, None


def job(args):
    """Align, then measure, one upscale against its own game map."""
    key, game, upscale, out = args
    try:
        native_db = NV.high_band_db(upscale)    # the file as it came: rescaling softens it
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
            'm': m, 'pass': not m['problems'], 'native_db': native_db}
    except Exception as e:                      # a half-written file, an unreadable one
        return {'key': key, 'file': str(upscale), 'error': f'{type(e).__name__}: {e}'}


def rank(c):
    """Best first: a pass, native 2048 (an enlarged upscale is a stopgap; a
    native one that fails a check is not put in place of one that passes), the
    lower score, one that needed no rescaling (each resampling softens it a
    little), the texture nearer the game's, the grid nearer its place."""
    return (0 if c.get('pass') else 1, 0 if NV.is_native(c.get('native_db')) else 1, c['m']['score'],
            0 if c['align']['status'] == 'ok' else 1, -c['m']['tex_corr'], c['m'].get('grid_err') or 0)


def held_back(c, rejections, allow_enlarged=False):
    """Whether to hold back this upscale of a picture the review turned down:
    a redo made since the turn-down that is a smaller picture enlarged.  Only a
    native 2048 redo is put up for review again."""
    if allow_enlarged or not rejections or NV.is_native(c.get('native_db')):
        return False
    last = max((r.get('at') or 0 for r in rejections), default=0)
    return Path(c['file']).stat().st_mtime > last


def main():
    ap = argparse.ArgumentParser(description='The automated first pass over the AI upscales.')
    ap.add_argument('keys', nargs='*', help='only these pictures (any copy names its picture)')
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    ap.add_argument('--ai', default='G:/test/ai_2048', help='the upscales, <zone>_<map>.png')
    ap.add_argument('--results', nargs='*', default=[str(R) for R in RESULTS],
                    help="folders of <zone>_<map>-<time>.png upscales: the Grok Bot's results "
                         "and redo.py's native 2K ones (none given: neither)")
    ap.add_argument('--aligned', default=str(HERE / 'build' / 'aligned'), help='where aligned upscales go')
    ap.add_argument('--dupes', default=str(D.DEFAULT))
    ap.add_argument('--out', default=str(HERE / 'build' / 'triage.json'))
    ap.add_argument('--rejected', default=str(HERE / 'rejected.json'),
                    help="the upscales the review turned down (rejects.py); '' for none")
    ap.add_argument('--picked', default=str(HERE / 'picked.json'),
                    help="the upscale the user chose for a picture, over the ranking and any turn-down; '' for none")
    ap.add_argument('--allow-enlarged', action='store_true',
                    help='put an enlarged redo of a turned-down picture up for review too')
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    ap.add_argument('--force', action='store_true', help='measure everything again')
    ap.add_argument('--every-map', action='store_true',
                    help="every picture, not only those a warp lands on (lib/zonemaps.lua)")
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
    all_keys = list(keys)
    to_keep = D.load(a.dupes)
    if not to_keep:
        print(f'(no {a.dupes}: run dupes.py to fold copies of one picture together)')
    same = {}
    for k in keys:
        same.setdefault(to_keep.get(k, k), []).append(k)
    total = len(same)
    if not a.every_map:
        scope = W.pictures(to_keep)
        same = {p: v for p, v in same.items() if p in scope}
        keys = [k for p in same for k in same[p]]
        keys.sort(key=key_order)
    pictures = sorted(same, key=key_order)
    if a.keys:
        want = {to_keep.get(k, k) for k in a.keys}
        unknown = want - set(pictures)
        if unknown:
            if not a.every_map and not (unknown - {to_keep.get(k, k) for k in all_keys}):
                sys.exit(f"not a warp picture: {' '.join(sorted(unknown))} (--every-map to include it)")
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
    # a pick stands over the ranking and over any turn-down: the picture shows that upscale alone
    picked = load_picked(a.picked) if a.picked else {}
    pinned, lost = {}, []
    for pic, pk in picked.items():
        if pic not in same:
            continue
        f = picked_file(pk, [f for k in same[pic] for f in cands[k]] + turned.get(pic, []))
        if f is None:
            lost.append(f"{pic} ({pk['file']})")
            continue
        pinned[pic] = pk
        m = BOT.match(f.stem)
        of = m.group(1) if m else f.stem          # the copy whose upscale it is
        for k in same[pic]:
            cands[k] = [f] if k == of else []
        if pic in turned:
            turned[pic] = [x for x in turned[pic] if x != f]
            if not turned[pic]:
                del turned[pic]
    old = json.loads(out.read_text(encoding='utf-8')) if out.exists() else {}
    cache = {} if a.force else old.get('measured', {})

    # every upscale of the wanted pictures, measured unless its figures are current
    jobs, measured, natives = [], {}, []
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
                    if c.get('native_db') is None:
                        natives.append(str(f))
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
    if natives:
        print(f'testing {len(natives)} upscale(s) for native 2048...')
        with ProcessPoolExecutor(a.jobs) as pool:
            for f, db in pool.map(native_job, natives, chunksize=4):
                measured[f] = {**measured[f], 'native_db': db}

    # one verdict per picture
    old_pics = old.get('pictures', {})
    pics = {}
    for pic in pictures:
        if pic not in want:
            if pic in old_pics and (a.every_map or pic in same):
                pics[pic] = old_pics[pic]
            continue
        cs = [measured[str(f)] for k in same[pic] for f in cands[k]
              if str(f) in measured and 'error' not in measured[str(f)]]
        rec = {'same': [k for k in same[pic] if k != pic]}
        if pic in pinned:
            rec['picked'] = {f: pinned[pic].get(f) for f in ('file', 'verdict', 'on', 'why')}
        if rejected.get(pic):
            rec['rejected'] = [{f: r.get(f) for f in ('file', 'on', 'notes', 'marks')}
                               for r in rejected[pic]]
            held = [] if pic in pinned else [c for c in cs if held_back(c, rejected[pic], a.allow_enlarged)]
            if held:
                rec['held'] = [{'file': c['file'], 'native_db': c.get('native_db')} for c in held]
                cs = [c for c in cs if c not in held]
        if not cs:
            rec['verdict'] = 'waiting'
            pics[pic] = rec
            continue
        best = min(cs, key=rank)
        rec.update({
            'verdict': ('pass' if best['align']['status'] == 'ok' else 'aligned') if best['pass'] else 'review',
            'from': best['key'], 'file': best['file'], 'image': best['image'],
            'align': best['align'], 'm': best['m'], 'native_db': best.get('native_db'),
            'others': [{'file': c['file'], 'pass': c['pass'], 'score': c['m']['score'],
                        'align': c['align']['status'], 'problems': c['m']['problems'],
                        'native_db': c.get('native_db')}
                       for c in sorted(cs, key=rank) if c is not best],
        })
        pics[pic] = rec

    keep_files = {str(f) for k in keys for f in cands[k]} | {str(f) for fs in turned.values() for f in fs}
    report = {'time': time.strftime('%Y-%m-%d %H:%M'), 'version': VERSION,
              'scope': 'every map' if a.every_map else 'warps',
              'src': str(src).replace('\\', '/'), 'ai': str(ai).replace('\\', '/'),
              'results': [str(d).replace('\\', '/') for d in a.results],
              'aligned': str(aligned).replace('\\', '/'),
              'pictures': pics,
              'measured': {f: r for f, r in {**cache, **measured}.items() if f in keep_files}}
    out.write_text(json.dumps(report, indent=0), encoding='utf-8')

    counts = {}
    for p in pics.values():
        counts[p['verdict']] = counts.get(p['verdict'], 0) + 1
    what = f'{len(pics)} pictures' if a.every_map else f'{len(pics)} warp pictures ({total} in all)'
    print(f"{what}, {len(keys)} game maps: " +
          ', '.join(f'{counts.get(v, 0)} {v}' for v in ('pass', 'aligned', 'review', 'waiting')))
    if turned:
        n = sum(len(v) for v in turned.values())
        print(f'  {n} upscale(s) of {len(turned)} picture(s) left out: the review turned them down')
    if pinned:
        print(f"  {len(pinned)} picture(s) on the upscale the user picked (picked.json): {' '.join(pinned)}")
    if lost:
        print(f"  pick(s) ignored, the file is gone or has changed: {', '.join(lost)}")
    held = [p for p in pics.values() if p.get('held')]
    if held:
        print(f"  {sum(len(p['held']) for p in held)} enlarged redo(s) of {len(held)} turned-down picture(s) "
              f'held back: only a native 2048 redo counts')
    up = [p for p in pics.values() if p.get('file')]
    nat = sum(1 for p in up if NV.is_native(p.get('native_db')))
    print(f'  native 2048: {nat} of {len(up)} upscaled pictures; {len(up) - nat} enlarged from smaller '
          f'(native_queue.py lists them for redo.py)')
    probs = {}
    for p in pics.values():
        if p['verdict'] == 'review':
            for n in p['m']['problems']:
                probs[n] = probs.get(n, 0) + 1
    if probs:
        print('  review, by problem: ' + ', '.join(f'{n} {c}' for n, c in sorted(probs.items(), key=lambda x: -x[1])))
    other = [(k, p) for k, p in pics.items() if p.get('file') and Path(p['file']).parent.resolve() != ai.resolve()]
    if other:
        print(f'  {len(other)} picture(s) use a Grok Bot or redo.py result')
    alt = [(k, p) for k, p in pics.items() if p.get('from') and p['from'] != k]
    if alt:
        print(f"  {len(alt)} picture(s) use a copy's upscale: " +
              ' '.join(f"{k}<-{p['from']}" for k, p in sorted(alt, key=lambda x: key_order(x[0]))))
    print(f'-> {out}')


if __name__ == '__main__':
    main()
