"""Install approved AI upscales into assets/zones.

Usage (from the addon folder):

    tools/upscale/.venv/Scripts/python.exe -I tools/upscale/install.py \
        [KEY ...] [--feedback FILE ...] [--passed] [options]

KEY is a map key such as 103_0 (zone id, underscore, map number). Keys also
come from review-page feedback files: any line starting "Approved (" is read as
"Approved (3): 2_1 89_0 245_0".

Groups and triage. The game stores some maps several times (dupes.json,
written by dupes.py): a key given here stands for its whole picture, and the
one upscale is installed to every member of the group. A picture is converted
once and the same bytes are written to each file. The upscale comes from
triage.json (written by triage.py) when that has an image for the picture,
which may be an aligned copy or a Grok Bot result outside --ai; otherwise from
<ai>/<picture key>.png, or failing that the first group member that has one.
Keys named on the command line or in feedback are installed whatever their
triage verdict; --passed adds only the pictures triage passed or aligned. A
picture whose upscales the review turned down (rejected.json) and that has no
redo yet is skipped: there is nothing to install for it.

Warp sheets only. By default an upscale is installed only to the sheet files a
warp lands on (lib/zonemaps.lua, read by warps.py): for each member of a
picture's group, the sheet its map is (warps.sheet_for), written under that
sheet's key. So the upscale of the game's 191_1 is installed as 191_0 and
replaces the Remapster file, and its manifest entry is 191_0. A member with no
sheet is not written; a picture with no sheet at all is skipped ("not a warp
sheet"), and so is one of the maps a sheet is drawn from with others (29_1,
29_2: sheet 29_0, 30_1, 30_2: sheet 30_0) but the one warps.PICKED names
for it (29_1 and 30_1, the user's pick).
--every-map writes every group member under its own key, as before, and
--passed then considers every picture.

Each AI file (2048x2048 RGB PNG) gets its torn edge back as transparency
(edge_alpha: the game paints it black where its texture is see-through, and
the upscales keep the black), is reduced to 256 colours and
recompressed with oxipng exactly as the Remapster art was, then written to
<zones>/<key>.png, replacing a file of that name. Every install is recorded in
the manifest (installed.json: one entry per key, with the source used), and the
"AI upscales" section of NOTICE.md (between <!-- ai-upscales:start --> and
<!-- ai-upscales:end -->) is rewritten from it. A source whose size, mtime and
path match the manifest is skipped unless --force is given; a file touched in
the last 5 seconds is skipped as unfinished.

Options:
  --feedback FILE   read approved keys from a saved review page (repeatable)
  --passed          also install every picture triage passed or aligned
                    (warp pictures only, unless --every-map)
  --every-map       install to every group member under its own key, not only
                    to warp sheets
  --triage FILE     triage.json (default <addon>/tools/upscale/build/triage.json;
                    ignored if the default file is missing)
  --no-triage       do not read triage.json
  --dupes FILE      dupes.json (default tools/upscale/dupes.json)
  --ai DIR          AI upscales (default G:/test/ai_2048)
  --zones DIR       destination (default <addon>/assets/zones)
  --notice FILE     NOTICE file (default <zones>/NOTICE.md)
  --manifest FILE   manifest (default <addon>/tools/upscale/installed.json)
  --baseline REF    git ref holding the pre-AI art (default main)
  --revert KEY ...  put back the baseline file for each KEY and every other
                    member of its group (or delete it if the baseline has
                    none) and drop it from the manifest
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

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dupes as D  # noqa: E402
import warps as W  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent.parent
TRIAGE = ROOT / 'tools' / 'upscale' / 'build' / 'triage.json'
KEY_RE = re.compile(r'^\d+_\d+$')
START = '<!-- ai-upscales:start -->'
END = '<!-- ai-upscales:end -->'
ANCHOR = "These images are Square Enix's."
SIZE = 2048
EDGE_CORE = 40     # edge_alpha: brightest channel under this, joined to the border: see-through
EDGE_SOFT = 110    # ...and alpha ramps to opaque by this, within EDGE_BAND px of it
EDGE_BAND = 3


def key_order(key):
    zone, num = key.split('_')
    return int(zone), int(num)


def _spread(m):
    """m grown by one pixel in the four directions."""
    n = m.copy()
    n[1:] |= m[:-1]
    n[:-1] |= m[1:]
    n[:, 1:] |= m[:, :-1]
    n[:, :-1] |= m[:, 1:]
    return n


def edge_alpha(rgb):
    """Alpha for an RGB sheet (H x W x 3 uint8): its torn edge made see-through.

    The game draws the torn edge round its parchment, and the one-pixel frame
    of its city maps, in black where the texture is see-through; its PNGs and
    the upscales keep the black and lose the alpha. Black here is every pixel
    whose brightest channel is under EDGE_CORE and that joins the sheet's
    border through other such pixels (4-connected): it gets alpha 0. Dark ink
    inside the paper (Palborough's blot) does not touch the border and stays.
    Within EDGE_BAND pixels of that, alpha ramps up from EDGE_CORE to
    EDGE_SOFT so the edge is smooth, not stepped.
    """
    import numpy as np
    lum = rgb.max(-1).astype(np.float32)
    dark = lum < EDGE_CORE
    reach = np.zeros_like(dark)
    reach[0] = reach[-1] = True
    reach[:, 0] = reach[:, -1] = True
    reach &= dark
    while True:
        grown = _spread(reach) & dark
        if (grown == reach).all():
            break
        reach = grown
    band = reach
    for _ in range(EDGE_BAND):
        band = _spread(band)
    band &= ~reach
    alpha = np.full(lum.shape, 255, np.uint8)
    ramp = np.clip((lum - EDGE_CORE) / (EDGE_SOFT - EDGE_CORE), 0, 1) * 255
    alpha[band] = np.rint(ramp[band]).astype(np.uint8)
    alpha[reach] = 0
    return alpha


def convert(path):
    """AI file -> optimised 256-colour PNG bytes, or an error string."""
    from PIL import Image
    import numpy as np
    import oxipng
    try:
        with Image.open(path) as im:
            if im.size != (SIZE, SIZE):
                return None, 'size %dx%d, not %d' % (im.size[0], im.size[1], SIZE)
            rgb = np.asarray(im.convert('RGB'))
            rgba = Image.fromarray(np.dstack([rgb, edge_alpha(rgb)]), 'RGBA')
            q = rgba.quantize(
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
        'smaller, and approved by eye against the original, then given a '
        'see-through torn edge where the game\'s map is black, reduced to '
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
    ap.add_argument('--passed', action='store_true')
    ap.add_argument('--every-map', action='store_true')
    ap.add_argument('--triage')
    ap.add_argument('--no-triage', action='store_true')
    ap.add_argument('--dupes', default=str(D.DEFAULT))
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
    kept = D.load(a.dupes)
    mems = D.members(a.dupes)

    def group(k):
        """(picture key, [picture key + the other members])."""
        pic = kept.get(k, k)
        return pic, [pic] + sorted(mems.get(pic, []), key=key_order)

    if a.revert:
        bad = [k for k in a.revert if not KEY_RE.match(k)]
        if bad:
            sys.exit('bad key(s): %s' % ' '.join(bad))
        every = []
        for k in a.revert:
            for m in group(k)[1]:
                if m not in every:
                    every.append(m)
        extra = [m for m in every if m not in a.revert]
        if extra:
            print('reverting whole groups; also reverting: %s' % ' '.join(extra))
        restored, deleted = [], []
        for k in every:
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
            'would have ' if a.dry_run else '', len(every),
            ' '.join(restored) or '-', ' '.join(deleted) or '-'))
        if not a.dry_run:
            save_manifest(mpath, manifest)
            update_notice(notice, manifest)
        return

    triage = None
    if not a.no_triage:
        tp = Path(a.triage) if a.triage else TRIAGE
        if tp.exists():
            triage = json.loads(tp.read_text(encoding='utf-8')).get('pictures', {})
        elif a.triage:
            sys.exit('triage file not found: %s' % tp)
    if a.passed and triage is None:
        sys.exit('--passed needs triage.json (not found, or --no-triage given)')

    keys = list(a.keys)
    for f in a.feedback:
        keys += read_feedback(f)
    bad = [k for k in keys if not KEY_RE.match(k)]
    if bad:
        sys.exit('bad key(s): %s' % ' '.join(bad))
    pics = sorted({group(k)[0] for k in keys}, key=key_order)
    from_passed = []
    if a.passed:
        in_scope = None if a.every_map else W.pictures(kept)
        for p, rec in triage.items():
            if in_scope is not None and group(p)[0] not in in_scope:
                continue
            if rec.get('verdict') in ('pass', 'aligned') and p not in pics:
                from_passed.append(group(p)[0])
        from_passed = sorted(set(from_passed) - set(pics), key=key_order)
        pics = sorted(set(pics) | set(from_passed), key=key_order)
    if not pics:
        sys.exit('no keys given (use KEY, --feedback FILE or --passed)')

    def find_source(pic, dests):
        rec = (triage or {}).get(pic)
        if rec and rec.get('image'):
            return Path(rec['image'])
        if rec and rec.get('rejected'):
            return None                 # turned down in review (rejected.json): wait for its redo
        for k in dests:
            if (ai / (k + '.png')).exists():
                return ai / (k + '.png')
        return ai / (pic + '.png')

    todo, skipped = [], []     # todo: (picture, dests, source)
    for pic in pics:
        members = group(pic)[1]
        dests = members
        if not a.every_map:
            dests = []
            for m in members:
                d = W.sheet_for(m)
                if d and d not in dests:
                    dests.append(d)
            if not dests:
                shared = next((W.shared_sheet(m) for m in members if W.shared_sheet(m)), None)
                if shared and W.PICKED.get(shared):
                    skipped.append((pic, 'sheet %s shows %s, the map picked for it (warps.PICKED)' % (
                        shared, W.PICKED[shared])))
                elif shared:
                    skipped.append((pic, 'sheet %s is drawn from %s: pick one' % (
                        shared, ' and '.join(W.GAME_MAPS[shared]))))
                else:
                    skipped.append((pic, 'not a warp sheet'))
                continue
        src = find_source(pic, members)
        if src is None:
            skipped.append((pic, 'turned down in review, waiting for a redo'))
            continue
        if not src.exists():
            skipped.append((pic, 'no AI file'))
            continue
        st = src.stat()
        if time.time() - st.st_mtime < 5:
            skipped.append((pic, 'still being written'))
            continue
        sp = str(src).replace('\\', '/')
        current = all(
            (m := manifest.get(k)) and m['ai_bytes'] == st.st_size
            and m['ai_mtime'] == int(st.st_mtime) and m.get('source') == sp
            and (zones / (k + '.png')).exists() for k in dests)
        if not a.force and current:
            skipped.append((pic, 'already installed'))
            continue
        todo.append((pic, dests, src))

    def verdict(pic):
        rec = (triage or {}).get(pic)
        return rec.get('verdict') if rec else None

    if a.dry_run:
        print('would install %d picture(s) to %d file(s), %d from --passed' % (
            len(todo), sum(len(d) for _, d, _ in todo), len(from_passed)))
        for pic, dests, src in todo:
            v = verdict(pic)
            print('  %s -> %s\n    source %s%s' % (
                pic, ' '.join(dests), str(src).replace('\\', '/'),
                '\n    triage %s' % v if v else ''))
        for pic, why in skipped:
            print('would skip %s (%s)' % (pic, why))
        return

    zones.mkdir(parents=True, exist_ok=True)
    done, total = {}, 0
    if todo:
        with ProcessPoolExecutor(max_workers=max(1, a.jobs)) as ex:
            results = list(ex.map(convert, [str(s) for _, _, s in todo]))
        today = datetime.date.today().isoformat()
        for (pic, dests, src), (data, err) in zip(todo, results):
            if err:
                skipped.append((pic, err))
                continue
            st = src.stat()
            for k in dests:
                dest = zones / (k + '.png')
                tmp = zones / (k + '.png.tmp')
                tmp.write_bytes(data)
                os.replace(tmp, dest)
                kind = replaced_kind(blobs.get(k))
                manifest[k] = {'ai_bytes': st.st_size,
                               'ai_mtime': int(st.st_mtime),
                               'bytes': len(data), 'replaced': kind,
                               'installed': today,
                               'source': str(src).replace('\\', '/')}
                done[k] = kind
                total += len(data)
        save_manifest(mpath, manifest)
        update_notice(notice, manifest)

    print('installed %d file(s) from %d picture(s) (%d picture(s) from '
          '--passed), skipped %d, %.1f MB written' % (
              len(done), len({p for p, ds, _ in todo if any(d in done for d in ds)}),
              len([p for p in from_passed if p in done]),
              len(skipped), total / 1e6))
    for kind in ('remapster', 'game', None):
        ks = [k for k, v in done.items() if v == kind]
        if ks:
            print('  replaced %s: %s' % (kind or 'nothing (new)', ' '.join(ks)))
    for pic, why in skipped:
        print('  skipped %s: %s' % (pic, why))


if __name__ == '__main__':
    main()
