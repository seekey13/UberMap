"""
UberMap - the work list for the native 2K round: every picture whose upscale
is not native 2048, in the order to redo them.

    tools/upscale/.venv/Scripts/python -I tools/upscale/native_queue.py
        [--triage tools/upscale/build/triage.json] [--rejected tools/upscale/rejected.json]
        [--out tools/upscale/build/native_queue.json] [--every-map]

Reads triage.py's report (run triage.py first) and rejected.json, and writes
the queue redo.py works through (redo.py --all).  Only the pictures a warp
lands on (lib/zonemaps.lua, via warps.py) are listed; --every-map lists them
all, with "used" telling the warp ones apart.

    [{"key", "why", "used", "same", "note", "problems", "native_db"}, ...]

In this order:

  1. pictures the review turned down, waiting for a redo; their note is what
     the reviewer said and marked, and what was measured on the upscale
     turned down (rejects.note, the same text the Grok Bot was sent)
  2. every other picture whose chosen upscale is a smaller picture enlarged
     (native.py), approved or not: an approval of one is good for now only

and within each, those failing the automated checks first, then zone order.
A picture whose upscale is native 2048 already is left out, so running this
again after a round shrinks the queue.
"""

import argparse
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import native as NV             # noqa: E402
import rejects as RJ            # noqa: E402
import warps as W               # noqa: E402
import dupes as D               # noqa: E402

HERE = Path(__file__).resolve().parent


def norm(path):
    return os.path.normcase(os.path.normpath(str(path)))


def key_order(k):
    return tuple(int(v) for v in k.split('_'))


def build_queue(pics, measured, rejected, used):
    """The queue entries, in order, from triage's pictures and measures; used
    is the set of pictures in the warp scope."""
    by_file = {norm(f): r for f, r in measured.items()}
    turned, enlarged = [], []
    for k, p in pics.items():
        if p.get('file') and NV.is_native(p.get('native_db')):
            continue                            # native 2048 already
        entry = {'key': k, 'used': k in used,
                 'same': p.get('same', []), 'native_db': p.get('native_db'),
                 'problems': list((p.get('m') or {}).get('problems', []))}
        rj = rejected.get(k)
        if rj and not p.get('file'):
            last = rj[-1]
            meas = by_file.get(norm(last['file']), {})
            entry.update(why='turned down', problems=list((meas.get('m') or {}).get('problems', [])),
                         note=RJ.note(last.get('notes') or '', last.get('marks') or [],
                                      meas.get('m'), meas.get('align')))
            turned.append(entry)
        elif p.get('file'):
            entry.update(why='enlarged', note='')
            enlarged.append(entry)
        # no upscale and never turned down: nothing to redo from (does not happen today)

    def order(e):
        return (0 if e['used'] else 1, 0 if pics[e['key']].get('verdict') == 'review' else 1, key_order(e['key']))
    return sorted(turned, key=order) + sorted(enlarged, key=order)


def main():
    ap = argparse.ArgumentParser(description='The work list for the native 2K round.')
    ap.add_argument('--triage', default=str(HERE / 'build' / 'triage.json'))
    ap.add_argument('--rejected', default=str(HERE / 'rejected.json'))
    ap.add_argument('--out', default=str(HERE / 'build' / 'native_queue.json'))
    ap.add_argument('--dupes', default=str(D.DEFAULT))
    ap.add_argument('--every-map', action='store_true',
                    help='every picture, not only those a warp lands on')
    a = ap.parse_args()

    tri = json.loads(Path(a.triage).read_text(encoding='utf-8'))
    pics, measured = tri['pictures'], tri.get('measured', {})
    if any(p.get('file') and 'native_db' not in p for p in pics.values()):
        sys.exit(f'{a.triage} has no native measures: run triage.py first')
    rp = Path(a.rejected)
    rejected = json.loads(rp.read_text(encoding='utf-8')) if rp.exists() else {}
    scope = W.pictures(D.load(a.dupes))
    if not a.every_map:
        pics = {k: p for k, p in pics.items() if k in scope}
    queue = build_queue(pics, measured, rejected, scope)

    out = Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(queue, indent=1, ensure_ascii=False), encoding='utf-8')
    up = [p for p in pics.values() if p.get('file')]
    nat = sum(1 for p in up if NV.is_native(p.get('native_db')))
    t = sum(1 for e in queue if e['why'] == 'turned down')
    print(f'{len(pics)} pictures: {nat} native 2048, {len(queue)} to redo '
          f'({t} turned down in review, {len(queue) - t} enlarged)'
          + ('' if a.every_map else ' in the warp scope'))
    print(f'-> {out}')


if __name__ == '__main__':
    main()
