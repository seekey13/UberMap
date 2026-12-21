"""
UberMap - which of the game's maps are the same picture.

    tools/upscale/.venv/Scripts/python -I tools/upscale/dupes.py
        [--src G:/test] [--baseline main] [--out tools/upscale/dupes.json]

The game stores some maps more than once: the four ship maps (220_0, 221_0,
227_0, 228_0) are one file, and a [S] zone often carries its present-day
twin's map, compressed again.  Each such group needs one upscale, measured,
reviewed and installed once.  This finds the groups among --src's
<zone>_<map>.png and writes them to --out:

  identical      the same pixels
  recompressed   the same picture stored again: no 4 px block of the map
                 differs in brightness (or opacity) by more than NEAR levels.
                 Separately compressed copies differ by 8.3 at most (their
                 noise is mostly in one colour channel, which averaging the
                 three evens out); the closest different maps (two floors of
                 one dungeon, a room changed) by 20 or more.

Each group keeps one key, the one UberMap draws when one of them is (the
--baseline ref's assets/zones lists those), else the first.  triage.py,
build_review.py and install.py read the file: the kept key stands for the
group, and install.py writes its upscale to every member.

Needs Pillow and NumPy.
"""

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
KEY = re.compile(r'^(-?\d+)_(\d+)$')
NEAR = 12
DEFAULT = HERE / 'dupes.json'


def key_order(k):
    return tuple(int(v) for v in k.split('_'))


def baseline_sheets(ref):
    """The keys UberMap draws: those ref ships art for in assets/zones."""
    try:
        tree = subprocess.run(['git', 'ls-tree', '--name-only', ref, 'assets/zones/'], cwd=ROOT,
                              capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return set()
    return {Path(p).stem for p in tree.splitlines() if p.endswith('.png') and KEY.match(Path(p).stem)}


def find_groups(src_dir, used=frozenset()):
    """[{'keep': key, 'same': [keys], 'recompressed': [keys]}] for each set of
    maps in src_dir that are one picture, ordered by the kept key."""
    keys = sorted((p.stem for p in Path(src_dir).glob('*.png') if KEY.match(p.stem)), key=key_order)
    by_hash, blocks = {}, {}
    for k in keys:
        with Image.open(Path(src_dir) / f'{k}.png') as im:
            im = im.convert('RGBA')
            if im.size != (512, 512):
                im = im.resize((512, 512), Image.BOX)
            a = np.asarray(im)
        h = hashlib.sha1(a.tobytes()).hexdigest()
        if h in by_hash:
            by_hash[h].append(k)
            continue
        by_hash[h] = [k]
        b = np.asarray(im.resize((128, 128), Image.BOX), dtype=np.float32)
        blocks[k] = np.concatenate([b[..., :3].mean(-1).ravel(), b[..., 3].ravel()])

    parent = {}

    def find(x):
        while parent.get(x, x) != x:
            x = parent[x]
        return x

    def join(a, b):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[max(ra, rb, key=key_order)] = min(ra, rb, key=key_order)

    first = [v[0] for v in by_hash.values()]
    for v in by_hash.values():
        for k in v[1:]:
            join(v[0], k)
    M = np.stack([blocks[k] for k in first])
    near = set()
    for i in range(len(first) - 1):
        d = np.abs(M[i + 1:] - M[i]).max(1)
        for j in np.nonzero(d <= NEAR)[0]:
            join(first[i], first[i + 1 + j])
            near.add((first[i], first[i + 1 + j]))

    pixels = {k: h for h, v in by_hash.items() for k in v}
    groups = {}
    for k in keys:
        groups.setdefault(find(k), []).append(k)
    out = []
    for members in groups.values():
        if len(members) < 2:
            continue
        members.sort(key=key_order)
        keep = next((k for k in members if k in used), members[0])
        same = [k for k in members if k != keep]
        out.append({'keep': keep, 'same': same,
                    'recompressed': [k for k in same if pixels[k] != pixels[keep]]})
    out.sort(key=lambda g: key_order(g['keep']))
    return out


def load(path=DEFAULT):
    """{key: kept key} for every map in a group, kept keys included; {} when
    there is no dupes.json."""
    p = Path(path)
    if not p.exists():
        return {}
    out = {}
    for g in json.loads(p.read_text(encoding='utf-8'))['groups']:
        out[g['keep']] = g['keep']
        for k in g['same']:
            out[k] = g['keep']
    return out


def members(path=DEFAULT):
    """{kept key: [the others]}."""
    p = Path(path)
    if not p.exists():
        return {}
    return {g['keep']: g['same'] for g in json.loads(p.read_text(encoding='utf-8'))['groups']}


def main():
    ap = argparse.ArgumentParser(description='Find the game maps that are the same picture.')
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    ap.add_argument('--baseline', default='main', help='git ref whose assets/zones lists the maps UberMap draws')
    ap.add_argument('--out', default=str(DEFAULT))
    a = ap.parse_args()
    groups = find_groups(a.src, frozenset(baseline_sheets(a.baseline)))
    n = sum(1 + len(g['same']) for g in groups)
    total = sum(1 for p in Path(a.src).glob('*.png') if KEY.match(p.stem))
    if not total:
        sys.exit(f'no <zone>_<map>.png in {a.src}')
    Path(a.out).write_text(json.dumps({'src': str(a.src).replace('\\', '/'), 'near': NEAR, 'groups': groups},
                                      indent=1) + '\n', encoding='utf-8')
    rec = sum(len(g['recompressed']) for g in groups)
    print(f'{total} maps: {len(groups)} groups hold {n} of them ({rec} recompressed copies), '
          f'so {total - n + len(groups)} distinct pictures')
    for g in groups:
        tag = '' if not g['recompressed'] else f"   (recompressed: {' '.join(g['recompressed'])})"
        print(f"  {g['keep']:>7} = {' '.join(g['same'])}{tag}")
    print(f'-> {a.out}')


if __name__ == '__main__':
    main()
