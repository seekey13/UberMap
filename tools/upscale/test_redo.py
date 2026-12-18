"""
UberMap - tests for redo.py's native-2048-only rules, with no network and no game data.

    tools/upscale/.venv/Scripts/python -I tools/upscale/test_redo.py

Synthetic pictures: per-pixel noise (plus a few lines) at 2048 is native; noise
at 1024 enlarged to 2048 is not.  Checks that a smaller or enlarged result is
refused and never saved, a 4096 one is shrunk, G:\\test and R:\\ are never
written, HTTP 402 stops the run, the queue selection skips what is published,
and one map runs end to end into a temp --out and nowhere else.

Prints each check and exits 1 if any fails.
"""

import base64
import io
import json
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import redo as R  # noqa: E402

FAILED = []


def check(name, ok, detail=''):
    print(('ok    ' if ok else 'FAIL  ') + name + (f'  ({detail})' if detail else ''))
    if not ok:
        FAILED.append(name)


def noisy(size, seed=1):
    rng = np.random.default_rng(seed)
    arr = rng.integers(0, 256, (size, size, 3), dtype=np.uint8)
    im = Image.fromarray(arr, 'RGB')
    d = ImageDraw.Draw(im)
    for g in range(0, size, size // 16):
        d.line([(g, 0), (g, size)], fill=(40, 30, 20), width=1)
        d.line([(0, g), (size, g)], fill=(40, 30, 20), width=1)
    return im


def png(im):
    buf = io.BytesIO()
    im.save(buf, format='PNG', compress_level=1)
    return buf.getvalue()


def reset_state():
    R.stop.clear()
    R.stop_reason.clear()
    R.empty_run[0] = 0


def files(root):
    return sorted(p.relative_to(root).as_posix() for p in Path(root).rglob('*') if p.is_file())


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    blob2048 = png(noisy(2048))

    # 1. a 1024 picture is refused and nothing is written
    d1 = tmp / 't1'
    d1.mkdir()
    try:
        R.save_native(png(noisy(1024)), d1 / 'a.png')
        refused = False
    except R.NotNativeError:
        refused = True
    check('1024 blob refused with NotNativeError', refused)
    check('1024 blob writes no file', files(d1) == [], str(files(d1)))

    # 2. a native 2048 picture is accepted and saved as 2048 RGB
    dest = d1 / 'b.png'
    native, db = R.save_native(blob2048, dest)
    with Image.open(dest) as im:
        check('2048 noisy blob saved as 2048 RGB', im.size == (2048, 2048) and im.mode == 'RGB')
    check('2048 noisy blob reports native size and a native dB', native == [2048, 2048] and db >= -16, f'{native} {db}')
    check('no .part file left behind', files(d1) == ['b.png'], str(files(d1)))

    # 3. a 2048 picture enlarged from 1024 is refused by the high-band test
    fake = noisy(1024).resize((2048, 2048), Image.Resampling.LANCZOS)
    try:
        R.save_native(png(fake), d1 / 'c.png')
        refused = None
    except R.NotNativeError as exc:
        refused = str(exc)
    check('enlarged 2048 blob refused', refused is not None and 'enlarged' in refused, str(refused))
    check('enlarged 2048 blob leaves no file', files(d1) == ['b.png'], str(files(d1)))

    # 4. a 4096 picture is accepted and shrunk to 2048
    dest4 = d1 / 'd.png'
    native4, db4 = R.save_native(png(noisy(4096, seed=2)), dest4)
    with Image.open(dest4) as im:
        check('4096 blob shrunk to 2048 RGB', im.size == (2048, 2048) and im.mode == 'RGB' and native4 == [4096, 4096],
              f'{native4} {db4}')

    # 5. assert_safe_write
    for bad in ('G:/test/x.png', 'G:/TEST/ai_2048/x.png', 'R:/x.png'):
        try:
            R.assert_safe_write(Path(bad))
            ok = False
        except RuntimeError:
            ok = True
        check(f'assert_safe_write refuses {bad}', ok)
    try:
        R.assert_safe_write(tmp / 'ok.png')
        ok = True
    except RuntimeError:
        ok = False
    check('assert_safe_write allows a temp dir', ok)

    # 6. HTTP 402 stops the run with the credit message
    reset_state()
    real_urlopen = urllib.request.urlopen

    def deny(req, timeout=None):
        raise urllib.error.HTTPError(R.API, 402, 'Payment Required', {}, io.BytesIO(b'no credit'))

    urllib.request.urlopen = deny
    try:
        try:
            R.post_edit('k', b'x', 'p', '2k', 1, 'test')
            raised = False
        except R.AuthError:
            raised = True
    finally:
        urllib.request.urlopen = real_urlopen
    check('HTTP 402 raises AuthError', raised)
    check('HTTP 402 sets stop', R.stop.is_set())
    check('HTTP 402 gives the credit reason', R.stop_reason == ['out of Grok API credit (HTTP 402)'], str(R.stop_reason))
    reset_state()

    # 7. the queue
    qdir = tmp / 't7'
    qdir.mkdir()
    queue_file = qdir / 'queue.json'
    queue_file.write_text(json.dumps([
        {'key': '1_0', 'note': 'one', 'problems': ['grid'], 'extra': 5},
        {'key': '2_0', 'note': '', 'problems': []},
        {'key': '3_0', 'note': 'three', 'problems': ['texture']},
        {'key': '4_0', 'note': '', 'problems': ['tone']},
    ]), encoding='utf-8')
    out7 = qdir / 'out'
    out7.mkdir()
    (out7 / 'redo_log.jsonl').write_text(
        json.dumps({'key': '2_0', 'published': 'x.png'}) + '\n'
        + json.dumps({'key': '3_0', 'published': None}) + '\n', encoding='utf-8')
    queue = R.load_queue(queue_file, required=True)
    sel = R.select_keys([], True, queue, out7)
    check('--all skips published keys, keeps order',
          [e['key'] for e in sel] == ['1_0', '3_0', '4_0'], str([e['key'] for e in sel]))
    sel = R.select_keys([], True, queue, out7, limit=2)
    check('--limit takes the first N remaining', [e['key'] for e in sel] == ['1_0', '3_0'])
    sel = R.select_keys(['4_0', '9_9'], False, queue, out7)
    check('explicit keys use the queue entry, else empty',
          sel[0]['problems'] == ['tone'] and sel[1] == {'key': '9_9', 'note': '', 'problems': []})
    p_note, _ = R.build_prompt(['grid'], 'my note')
    p_plain, extra = R.build_prompt(['grid'])
    check('a note is appended to the base prompt verbatim', p_note == R.BASE_PROMPT + ' my note')
    check('without a note the problems build the prompt', extra and p_plain.endswith(extra[0]))
    check('the base prompt asks for native 2048', 'natively at 2048 by 2048' in R.BASE_PROMPT)

    # 8. one map end to end, into a temp --out only
    reset_state()
    work = tmp / 't8'
    originals = work / 'originals'
    originals.mkdir(parents=True)
    Image.new('RGB', (512, 512), (200, 180, 120)).save(originals / '4_2.png')
    q8 = work / 'queue.json'
    q8.write_text(json.dumps([{'key': '4_2', 'note': 'Keep the grid.', 'problems': []}]), encoding='utf-8')
    out8 = work / 'out'
    sent = []

    def fake_post(api_key, raw, prompt, resolution, n, label):
        sent.append((prompt, resolution, n))
        return 200, json.dumps({'data': [{'b64_json': base64.b64encode(blob2048).decode()}]})

    saved = (R.post_edit, R.run_checker, R.load_key, R.ROOT)
    R.post_edit = fake_post
    R.run_checker = lambda game, cand, regrid_out=None: {'pass': True, 'score': 0.1, 'problems': []}
    R.load_key = lambda: 'key'
    R.ROOT = originals
    try:
        R.main(['--queue', str(q8), '--out', str(out8), '--input', 'orig', '--workers', '1', '4_2'])
    finally:
        R.post_edit, R.run_checker, R.load_key, R.ROOT = saved
    got = files(work)
    pngs = [f for f in got if f.startswith('out/4_2-') and f.endswith('.png') and '/candidates/' not in f]
    sides = [f for f in got if f.startswith('out/4_2-') and f.endswith('.json')]
    check('end to end: one published png, one sidecar', len(pngs) == 1 and len(sides) == 1, str(got))
    check('end to end: one candidate and the log', any(f.startswith('out/candidates/4_2-') for f in got)
          and 'out/redo_log.jsonl' in got, str(got))
    check('end to end: nothing outside originals and out',
          all(f.startswith(('originals/', 'out/', 'queue.json')) for f in got), str(got))
    check('end to end: asked for 2k with the note',
          sent and sent[0][1] == '2k' and sent[0][0].endswith('Keep the grid.'), str(sent[:1])[:120])
    if pngs and sides:
        side = json.loads((work / sides[0]).read_text(encoding='utf-8'))
        stem = Path(pngs[0]).stem
        import re
        check('published name matches the triage pattern', re.match(r'^(-?\d+_\d+)-\d{8}-\d{6}-\d+$', stem) is not None, stem)
        check('sidecar fields', side['status'] == 'pass' and side['native_size'] == '2048x2048'
              and side['final_size'] == '2048x2048' and side['job_id'] == stem and side['attempts'] == 1
              and side['source'] == 'redo.py' and side['resolution'] == '2k', str(side))
        with Image.open(work / pngs[0]) as im:
            check('published image is 2048 RGB', im.size == (2048, 2048) and im.mode == 'RGB')
    line = json.loads((out8 / 'redo_log.jsonl').read_text(encoding='utf-8').splitlines()[0])
    check('log line has published and native_dbs', line['published'] and line['native_dbs'] and line['key'] == '4_2')
    check('a rerun with --all would skip it', R.published_keys(out8) == {'4_2'})
    reset_state()

    # canary: a 1024 answer stops the run before more requests
    work9 = tmp / 't9'
    (work9 / 'originals').mkdir(parents=True)
    for k in ('1_0', '2_0', '3_0'):
        Image.new('RGB', (512, 512), (200, 180, 120)).save(work9 / 'originals' / f'{k}.png')
    (work9 / 'queue.json').write_text(json.dumps([{'key': k} for k in ('1_0', '2_0', '3_0')]), encoding='utf-8')
    small = png(noisy(1024))
    calls = []

    def small_post(api_key, raw, prompt, resolution, n, label):
        calls.append(label)
        return 200, json.dumps({'data': [{'b64_json': base64.b64encode(small).decode()}]})

    R.post_edit, R.run_checker, R.load_key, R.ROOT = small_post, saved[1], lambda: 'key', work9 / 'originals'
    R.run_checker = lambda game, cand, regrid_out=None: {'pass': True, 'score': 0.1, 'problems': []}
    try:
        R.main(['--queue', str(work9 / 'queue.json'), '--out', str(work9 / 'out'), '--input', 'orig',
                '--workers', '1', '--all'])
    finally:
        R.post_edit, R.run_checker, R.load_key, R.ROOT = saved
    check('canary: a 1024 answer stops the run after one request', len(calls) == 1 and R.stop.is_set(), str(calls))
    check('canary: stop reason names the size', R.stop_reason and 'not native 2048' in R.stop_reason[0]
          and '1024x1024' in R.stop_reason[0], str(R.stop_reason))
    check('canary: nothing published', not (work9 / 'out' / 'redo_log.jsonl').exists()
          and not [f for f in files(work9 / 'out') if not f.startswith('candidates/')], str(files(work9)))
    reset_state()

if FAILED:
    print(f'\n{len(FAILED)} FAILED: ' + ', '.join(FAILED))
    sys.exit(1)
print('\nall ok')
