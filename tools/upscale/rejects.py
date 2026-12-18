"""
UberMap - record the upscales the review turned down, and what to tell the
Grok Bot when it redoes them.

    tools/upscale/.venv/Scripts/python -I tools/upscale/rejects.py BACKUP.json
        [--triage tools/upscale/build/triage.json] [--out tools/upscale/rejected.json]
        [--jobs tools/upscale/build/redo_jobs.json] [--src G:/test]

BACKUP.json is the review page's "Back up progress" file (or the bare store
it holds). Each picture marked "needs work" had an upscale turned down: the
file its verdict names (the page records it with the verdict), or, for a
verdict given before the page did that, the file triage.json shows for the
picture. Run this before triage.py picks up the redos, so that file is still
the one shown.

Writes:

  --out    rejected.json: {picture: [{file, size, mtime, at, on, notes, marks}]}.
           triage.py leaves these files out, and any upscale of the picture
           older than 'at' (when the backup was saved), so a redo (or, until
           one comes, nothing: 'waiting') takes the place of what was turned
           down; the review page lists the picture to review again once a redo
           is in.
  --jobs   one Grok Bot job for each picture newly recorded here:
           {key, source, note, same, rejected}. The note says what the
           reviewer wrote and marked and what the measures found wrong with
           the upscale turned down.

A verdict on a copy (a key dupes.json folds into another picture, from before
the page listed pictures) is left out and named: the picture's own verdict is
the one that counts.
"""

import argparse
import calendar
import json
import os
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent

CAT = {'text': 'label or text garbled', 'missing': 'lost from the original', 'extra': 'invented, not on the original',
       'shape': 'shape or edge changed', 'shift': 'moved or misaligned', 'colour': 'colour or shading wrong',
       'icon': 'icon or symbol wrong', 'blur': 'blurry or smeared', 'other': ''}
TEXTURE = ("Keep the parchment's own texture: every stain, crease and patch of mottling exactly where the "
           "original has it; do not smooth the paper or paint a new grain over it.")
TONE = "Match the original's colours exactly; the paper must not become paler or less yellow."
GRID = 'Every ruler and grid line must sit exactly where the original has it.'


def norm(path):
    return os.path.normcase(os.path.normpath(str(path)))


def cell(x, y):
    """The game ruler's cell for a point on the 512 map (lib/zonegrid.lua)."""
    c, r = (x - 16) // 32, (y - 16) // 32
    return None if c < 0 or r < 0 or c > 14 or r > 14 else f'{chr(65 + c)}-{r + 1}'


def note(said, marks, m, align):
    """What the Grok Bot is told about the upscale turned down."""
    parts = ['The previous upscale of this map was turned down in review.']
    if said:
        parts.append(f'Reviewer: "{said}".')
    out = []
    for k in marks:
        what = '; '.join(x for x in [CAT.get(k.get('cat') or '', ''), (k.get('text') or '').strip()] if x)
        out.append(f"cell {cell(k['x'], k['y']) or 'margin'} (x {k['x']}, y {k['y']} on the 512 original): "
                   f"{what or 'marked as wrong'}")
    if out:
        parts.append('Reviewer marks: ' + '; '.join(out) + '. Match the original exactly at these places.')
    meas = []
    m = m or {}
    if 'tex_corr' in m and ('texture' in m.get('problems', []) or m['tex_corr'] < 0.9 or 'texture' in said):
        lost = ', '.join(m.get('tex_at', [])[:6])
        meas.append(f"paper texture matched the original at only {m['tex_corr']} (a faithful upscale scores 0.95 "
                    f"or more) at {m['tex_energy']}x its strength" + (f', lost most at cells {lost}' if lost else ''))
    if m.get('tone', 0) >= 4:
        meas.append(f"overall colour drifted by delta E {m['tone']}")
    align = align or {}
    if (align.get('before') or 0) > 1.5:
        sx, sy = align.get('scale') or [None, None]
        meas.append(f"ruler lines were up to {align['before']} px off at 2048 (scale {sx} wide, {sy} tall)")
    if m.get('draw_bad'):
        meas.append('drawing changed at cells ' + ', '.join(m['draw_bad'][:6]))
    if meas:
        parts.append('Measured against the original: ' + '; '.join(meas) + '.')
    parts.append(TEXTURE)
    low = said.lower()
    if m.get('tone', 0) >= 4 or 'light' in low or 'colo' in low:
        parts.append(TONE)
    if 'grid' in low or 'shift' in low:
        parts.append(GRID)
    return ' '.join(parts)


def main():
    ap = argparse.ArgumentParser(description='Record the upscales the review turned down.')
    ap.add_argument('backup', help="the review page's backup file (or a bare store)")
    ap.add_argument('--triage', default=str(HERE / 'build' / 'triage.json'))
    ap.add_argument('--out', default=str(HERE / 'rejected.json'))
    ap.add_argument('--jobs', default=str(HERE / 'build' / 'redo_jobs.json'))
    ap.add_argument('--src', default='G:/test', help="the game's maps, <zone>_<map>.png")
    a = ap.parse_args()

    data = json.loads(Path(a.backup).read_text(encoding='utf-8'))
    store = data['store'] if isinstance(data.get('store'), dict) and data.get('kind') else data
    try:                                        # when the verdicts were given: the backup's own time
        at = calendar.timegm(time.strptime(data['saved'][:19], '%Y-%m-%dT%H:%M:%S')) \
            if data.get('saved') else int(Path(a.backup).stat().st_mtime)      # 'saved' is UTC
    except ValueError:
        at = int(Path(a.backup).stat().st_mtime)
    tri = json.loads(Path(a.triage).read_text(encoding='utf-8'))
    pics, measured = tri['pictures'], tri.get('measured', {})
    by_file = {norm(f): r for f, r in measured.items()}
    copy_of = {c: k for k, p in pics.items() for c in p.get('same', [])}
    out_p = Path(a.out)
    rejected = json.loads(out_p.read_text(encoding='utf-8')) if out_p.exists() else {}

    jobs, copies, unknown, missing = [], [], [], []
    today = time.strftime('%Y-%m-%d')
    for key, e in store.items():
        if not isinstance(e, dict) or e.get('verdict') != 'changes':
            continue
        if key not in pics:
            (copies if key in copy_of else unknown).append(key)
            continue
        p = pics[key]
        file = e.get('on') or p.get('file')
        if not file:
            continue                            # nothing was shown: the verdict says nothing about an upscale
        if not Path(file).exists():
            missing.append(f'{key} ({file})')
            continue
        st = Path(file).stat()
        rj = rejected.setdefault(key, [])
        if any(norm(r['file']) == norm(file) and r.get('size') == st.st_size and r.get('mtime') == int(st.st_mtime)
               for r in rj):
            continue                            # recorded on an earlier run
        said = (e.get('notes') or '').strip()
        marks = [{f: k.get(f) for f in ('x', 'y', 'w', 'h', 'cat', 'text') if k.get(f) not in (None, '')}
                 for k in e.get('marks', []) if not k.get('done')]
        rj.append({'file': str(file), 'size': st.st_size, 'mtime': int(st.st_mtime), 'at': at, 'on': today,
                   'notes': said, 'marks': marks})
        meas = by_file.get(norm(file)) or (p if norm(p.get('file', '')) == norm(file) else {})
        jobs.append({'key': key, 'source': str(Path(a.src) / f'{key}.png'),
                     'note': note(said, marks, meas.get('m'), meas.get('align')),
                     'same': p.get('same', []), 'rejected': str(file)})

    out_p.write_text(json.dumps(dict(sorted(rejected.items(), key=lambda kv: tuple(int(v) for v in kv[0].split('_')))),
                                indent=1, ensure_ascii=False) + '\n', encoding='utf-8')
    Path(a.jobs).parent.mkdir(parents=True, exist_ok=True)
    Path(a.jobs).write_text(json.dumps(jobs, indent=1, ensure_ascii=False), encoding='utf-8')
    print(f'{len(jobs)} upscale(s) newly turned down; {sum(len(v) for v in rejected.values())} recorded in all -> {out_p}')
    print(f'{len(jobs)} Grok Bot job(s) -> {a.jobs}')
    if copies:
        print(f"left out, a copy's verdict (its picture's own verdict counts): {' '.join(copies)}")
    if unknown:
        print(f"left out, not a picture in {a.triage}: {' '.join(unknown)}")
    if missing:
        print(f"left out, the upscale is gone: {', '.join(missing)}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
