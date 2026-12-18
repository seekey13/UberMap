"""Install approved AI upscales into assets/zones.

Usage (from the addon folder):

    tools/upscale/.venv/Scripts/python.exe -I tools/upscale/install.py \
        [KEY ...] [--feedback FILE ...] [options]

KEY is a map key such as 103_0 (zone id, underscore, map number). Keys also
come from review-page feedback files: any line starting "Approved (" is read as
"Approved (3): 2_1 89_0 245_0".

Each AI file (2048x2048 RGB PNG in --ai) is reduced to 256 colours and
recompressed with oxipng exactly as the Remapster art was, then written to
<zones>/<key>.png, replacing a file of that name. Every install is recorded in
the manifest (installed.json), and the "AI upscales" section of NOTICE.md
(between <!-- ai-upscales:start --> and <!-- ai-upscales:end -->) is rewritten
from it. An AI file whose size and mtime match the manifest is skipped unless
--force is given; a file touched in the last 5 seconds is skipped as unfinished.

Options:
  --feedback FILE   read approved keys from a saved review page (repeatable)
  --ai DIR          AI upscales (default G:/test/ai_2048)
  --zones DIR       destination (default <addon>/assets/zones)
  --notice FILE     NOTICE file (default <zones>/NOTICE.md)
  --manifest FILE   manifest (default <addon>/tools/upscale/installed.json)
  --baseline REF    git ref holding the pre-AI art (default main)
  --revert KEY ...  put back the baseline file for each KEY (or delete it if
                    the baseline has none) and drop it from the manifest
  --dry-run         say what would happen, write nothing
  --force           reinstall even if the manifest says it is current
  --jobs N          parallel conversions (default: CPU count - 1)
"""

import argparse
import datetime
import io
import json
import os
import re
import subprocess
import sys
import textwrap
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
KEY_RE = re.compile(r'^\d+_\d+$')
START = '<!-- ai-upscales:start -->'
END = '<!-- ai-upscales:end -->'
ANCHOR = "These images are Square Enix's."
SIZE = 2048


def key_order(key):
    zone, num = key.split('_')
    return int(zone), int(num)


def convert(path):
    """AI file -> optimised 256-colour PNG bytes, or an error string."""
    from PIL import Image
    import oxipng
    try:
        with Image.open(path) as im:
            if im.size != (SIZE, SIZE):
                return None, 'size %dx%d, not %d' % (im.size[0], im.size[1], SIZE)
            q = im.convert('RGBA').quantize(
                colors=256, method=Image.Quantize.FASTOCTREE,
                dither=Image.Dither.FLOYDSTEINBERG)
    except Exception as e:
        return None, 'unreadable: %s' % e
    buf = io.BytesIO()
    q.save(buf, 'PNG')
    data = oxipng.optimize_from_memory(
        buf.getvalue(), level=4, strip=oxipng.StripChunks.safe())
    return data, None


def git(*args, text=False):
    return subprocess.run(['git', *args], cwd=ROOT, capture_output=True,
                          check=True, text=text).stdout


def baseline_blobs(ref):
    """{key: blob id} for assets/zones/*.png at ref."""
    try:
        out = git('ls-tree', ref, 'assets/zones/', text=True)
    except subprocess.CalledProcessError as e:
        sys.exit('git ls-tree %s failed: %s' % (ref, e.stderr))
    blobs = {}
    for line in out.splitlines():
        meta, name = line.split('\t', 1)
        m = re.match(r'^assets/zones/(\d+_\d+)\.png$', name)
        if m:
            blobs[m.group(1)] = meta.split()[2]
    return blobs


def replaced_kind(blob):
    from PIL import Image
    if blob is None:
        return None
    data = git('cat-file', '-p', blob)
    with Image.open(io.BytesIO(data)) as im:
        return 'remapster' if im.width >= SIZE else 'game'


def read_feedback(path):
    keys = []
    for line in Path(path).read_text(encoding='utf-8').splitlines():
        m = re.match(r'^\s*Approved \(\d+\):\s*(.*)$', line)
        if m:
            keys += [k for k in m.group(1).split() if KEY_RE.match(k)]
    return keys


def load_manifest(path):
    if path.exists():
        return json.loads(path.read_text(encoding='utf-8'))
    return {}


def save_manifest(path, manifest):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(manifest, indent=1, sort_keys=True) + '\n',
                    encoding='utf-8', newline='\n')


def plural(n, one, many):
    return '%d %s' % (n, one if n == 1 else many)


def notice_block(manifest):
    keys = sorted(manifest, key=key_order)
    n = len(keys)
    count = lambda kind: sum(1 for k in keys if manifest[k]['replaced'] == kind)
    r, g = count('remapster'), count('game')
    w = n - r - g
    one = n == 1
    if one:
        head = ('This file is neither Remapster\'s nor the game\'s map as the '
                'game ships it. It is an AI upscale')
        who = 'It is'
    else:
        head = ('These %d files are neither Remapster\'s nor the game\'s maps '
                'as the game ships them. Each is an AI upscale' % n)
        who = 'They are'
    tail_w = ('%d is a map UberMap does not draw yet' if w == 1 else
              '%d are maps UberMap does not draw yet') % w
    prose = (
        head + ' of the game\'s own map, drawn with Grok (xAI) image '
        'generation, enlarged to 2048×2048 with Lanczos where Grok drew it '
        'smaller, and approved by eye against the original, then reduced to '
        '256 colours and recompressed with oxipng the same '
        'way as the Remapster art. ' + who + ' **not** under CC BY-SA. Where '
        'a file of the same name is listed above, the upscale has replaced '
        'it: %d replace%s Remapster\'s art, %d replace%s the game\'s 512 px '
        'maps, and %s.' % (r, 's' if r == 1 else '', g, 's' if g == 1 else '',
                          tail_w))
    wrapped = textwrap.fill(prose, 78)
    names = textwrap.fill(', '.join('`%s`' % k for k in keys), 78)
    return '%s\n## AI upscales\n\n%s\n\n%s\n%s\n' % (START, wrapped, names, END)


def update_notice(path, manifest):
    if not path.exists():
        print('NOTICE not found, not updated: %s' % path)
        return
    raw = path.read_bytes().decode('utf-8')
    crlf = '\r\n' in raw
    text = raw.replace('\r\n', '\n')
    pat = re.compile(re.escape(START) + r'.*?' + re.escape(END) + r'\n*',
                     re.S)
    block = notice_block(manifest) + '\n' if manifest else ''
    if pat.search(text):
        text = pat.sub(lambda m: block, text, count=1)
    elif block:
        if ANCHOR not in text:
            sys.exit('NOTICE has no line "%s" to insert before' % ANCHOR)
        text = text.replace(ANCHOR, block + ANCHOR, 1)
    if crlf:
        text = text.replace('\n', '\r\n')
    path.write_bytes(text.encode('utf-8'))


def main():
    ap = argparse.ArgumentParser(
        description='Install approved AI upscales into assets/zones.')
    ap.add_argument('keys', nargs='*')
    ap.add_argument('--feedback', action='append', default=[])
    ap.add_argument('--ai', default='G:/test/ai_2048')
    ap.add_argument('--zones', default=str(ROOT / 'assets' / 'zones'))
    ap.add_argument('--notice')
    ap.add_argument('--manifest', default=str(ROOT / 'tools' / 'upscale' / 'installed.json'))
    ap.add_argument('--baseline', default='main')
    ap.add_argument('--revert', nargs='+', metavar='KEY')
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--force', action='store_true')
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    a = ap.parse_args()

    ai, zones = Path(a.ai), Path(a.zones)
    notice = Path(a.notice) if a.notice else zones / 'NOTICE.md'
    mpath = Path(a.manifest)
    manifest = load_manifest(mpath)
    blobs = baseline_blobs(a.baseline)

    if a.revert:
        bad = [k for k in a.revert if not KEY_RE.match(k)]
        if bad:
            sys.exit('bad key(s): %s' % ' '.join(bad))
        restored, deleted = [], []
        for k in a.revert:
            dest = zones / (k + '.png')
            if k in blobs:
                restored.append(k)
                if not a.dry_run:
                    dest.write_bytes(git('cat-file', '-p', blobs[k]))
            else:
                deleted.append(k)
                if not a.dry_run and dest.exists():
                    dest.unlink()
            manifest.pop(k, None)
        print('%sreverted %d: restored %s; deleted %s' % (
            'would have ' if a.dry_run else '', len(a.revert),
            ' '.join(restored) or '-', ' '.join(deleted) or '-'))
        if not a.dry_run:
            save_manifest(mpath, manifest)
            update_notice(notice, manifest)
        return

    keys = list(a.keys)
    for f in a.feedback:
        keys += read_feedback(f)
    bad = [k for k in keys if not KEY_RE.match(k)]
    if bad:
        sys.exit('bad key(s): %s' % ' '.join(bad))
    keys = sorted(set(keys), key=key_order)
    if not keys:
        sys.exit('no keys given (use KEY or --feedback FILE)')

    todo, skipped = [], []
    for k in keys:
        p = ai / (k + '.png')
        if not p.exists():
            skipped.append((k, 'no AI file'))
            continue
        st = p.stat()
        if time.time() - st.st_mtime < 5:
            skipped.append((k, 'still being written'))
            continue
        m = manifest.get(k)
        if (not a.force and m and m['ai_bytes'] == st.st_size
                and m['ai_mtime'] == int(st.st_mtime)):
            skipped.append((k, 'already installed'))
            continue
        todo.append(k)

    if a.dry_run:
        print('would install %d: %s' % (len(todo), ' '.join(todo) or '-'))
        for k, why in skipped:
            print('would skip %s (%s)' % (k, why))
        return

    zones.mkdir(parents=True, exist_ok=True)
    paths = [str(ai / (k + '.png')) for k in todo]
    done, total = {}, 0
    if todo:
        with ProcessPoolExecutor(max_workers=max(1, a.jobs)) as ex:
            results = list(ex.map(convert, paths))
        today = datetime.date.today().isoformat()
        for k, (data, err) in zip(todo, results):
            if err:
                skipped.append((k, err))
                continue
            src = ai / (k + '.png')
            st = src.stat()
            dest = zones / (k + '.png')
            tmp = zones / (k + '.png.tmp')
            tmp.write_bytes(data)
            os.replace(tmp, dest)
            kind = replaced_kind(blobs.get(k))
            manifest[k] = {'ai_bytes': st.st_size, 'ai_mtime': int(st.st_mtime),
                           'bytes': len(data), 'replaced': kind,
                           'installed': today}
            done[k] = kind
            total += len(data)
        save_manifest(mpath, manifest)
        update_notice(notice, manifest)

    print('installed %d, skipped %d, %.1f MB written' % (
        len(done), len(skipped), total / 1e6))
    for kind in ('remapster', 'game', None):
        ks = [k for k, v in done.items() if v == kind]
        if ks:
            print('  replaced %s: %s' % (kind or 'nothing (new)', ' '.join(ks)))
    for k, why in skipped:
        print('  skipped %s: %s' % (k, why))


if __name__ == '__main__':
    main()
