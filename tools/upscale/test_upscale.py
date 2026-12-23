"""
UberMap - tests for the upscale checks, on made-up maps (no game data needed).

    tools/upscale/.venv/Scripts/python -I tools/upscale/test_upscale.py

A fake game map (mottled paper, the ruler's grid, a few ink strokes) is
enlarged to 2048 and then damaged the ways Grok damages them:

  - stretched unevenly down one axis and shifted: align.py must find each
    line's offset and rescale it back within align.FIXED_TOL
  - its paper smoothed: build_review.texture_check must say the texture is
    gone, while an undamaged copy keeps it
  - stored twice, once with compression-like noise, beside a second floor that
    differs by one room: dupes.find_groups must pair the first two only

and the review's turn-downs (rejects.py, triage.is_rejected): the upscale
turned down and any older one are left out; a redo, or a new file written
over the one turned down, is not.  The note to the Grok Bot names the
reviewer's marks by cell.

and native 2048 (native.py): paper drawn at 2048 passes, the same paper drawn
at 1024 and enlarged does not; triage holds back an enlarged redo of a
picture turned down, and ranks a native upscale over an enlarged one only
among those that pass.

and the torn edge (install.edge_alpha): black joined to the sheet's border,
cracks included, turns see-through with a soft rim, ink inside the paper does
not, and install writes it into the 256-colour PNG.

Prints each check and exits 1 if any fails.
"""

import io
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import align as AL              # noqa: E402
import build_review as B        # noqa: E402
import dupes as D               # noqa: E402
import install as IN            # noqa: E402
import native as NV             # noqa: E402
import rejects as RJ            # noqa: E402
import triage as T              # noqa: E402
import warps as W               # noqa: E402

FAILED = []


def check(name, ok, detail=''):
    print(('ok    ' if ok else 'FAIL  ') + name + (f'  ({detail})' if detail else ''))
    if not ok:
        FAILED.append(name)


def fake_map(seed=1, room=None):
    """A 512 px map: mottled parchment, the 16 + 16 ruler lines, some ink."""
    rng = np.random.default_rng(seed)
    base = np.array([217, 187, 121], dtype=np.float64)
    mott = np.asarray(Image.fromarray((rng.random((64, 64)) * 255).astype(np.uint8))
                      .resize((512, 512), Image.BICUBIC).filter(ImageFilter.GaussianBlur(6)), dtype=np.float64)
    grain = rng.normal(0, 3, (512, 512))
    img = base[None, None, :] * (0.8 + 0.4 * (mott[..., None] / 255)) + grain[..., None]
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), 'RGB')
    d = ImageDraw.Draw(im)
    for g in AL.GRID:
        d.line([(g, 16), (g, 496)], fill=(150, 120, 70), width=1)
        d.line([(16, g), (496, g)], fill=(150, 120, 70), width=1)
    d.rectangle([180, 200, 300, 260], outline=(90, 60, 30), width=3)
    d.line([(200, 300), (340, 380)], fill=(90, 60, 30), width=3)
    if room:
        d.rectangle(room, outline=(90, 60, 30), width=3)
    return im


def stretch(im2048, sy, ty, bend):
    """Resample so content at y lands at y*sy + ty + bend*sin(pi*y/2048):
    a stretch, a shift and a gentle bow down the y axis."""
    y = np.arange(2048, dtype=np.float64)
    fwd = y * sy + ty + bend * np.sin(np.pi * y / 2048)
    src = np.interp(y, fwd, y)          # each output row's source row: the forward map inverted
    A = np.asarray(im2048, dtype=np.float64)
    return Image.fromarray(np.clip(AL.resample_axis(A, src, 0) + 0.5, 0, 255).astype(np.uint8), 'RGB')


def test_align(tmp):
    game = fake_map()
    gp = tmp / 'game.png'
    game.save(gp)
    big = game.resize((2048, 2048), Image.LANCZOS)
    # centred so the frame stays inside the canvas: ~4 px off at the edges, plus a 3 px bow
    bad = stretch(big, 1.004, -4.1, 3.0)
    bp, op = tmp / 'bad.png', tmp / 'aligned.png'
    bad.save(bp)

    s, lines = AL.measure_grid(game.resize((2048, 2048), Image.BICUBIC), bad)
    check('align: all lines found', s['measurable'] and len(lines['x']) == 16 and len(lines['y']) == 16,
          f"{len(lines['x'])} across, {len(lines['y'])} down")
    check('align: x untouched', max(abs(v) for v in s['axes']['x']['off']) < 0.6,
          f"worst {max(abs(v) for v in s['axes']['x']['off']):.2f} px")
    check('align: y found off', s['axes']['y']['scale'] > 1.002 and s['err'] > 3, f"err {s['err']} px")

    r = AL.align(gp, bp, op)
    check('align: status aligned', r['status'] == 'aligned', r['status'])
    after = r['after']['err'] if r['after'] else None
    check('align: within FIXED_TOL after', after is not None and after <= AL.FIXED_TOL, f'{r["before"]["err"]} -> {after} px')
    check('align: wrote the image', op.exists())

    r2 = AL.align(gp, op, tmp / 'again.png')
    check('align: aligned image is ok', r2['status'] == 'ok', f"{r2['status']}, err {r2['before']['err']}")

    # a clean enlargement must not be touched
    cp = tmp / 'clean.png'
    big.save(cp)
    r3 = AL.align(gp, cp, tmp / 'clean_out.png')
    check('align: clean upscale left alone', r3['status'] == 'ok' and not (tmp / 'clean_out.png').exists(),
          f"err {r3['before']['err']} px")


def test_texture(tmp):
    game = fake_map(2)
    alpha = np.ones((512, 512), bool)
    kept = game.resize((2048, 2048), Image.LANCZOS).resize((512, 512), Image.BOX)
    c, e, lost, _ = B.texture_check(game, kept, alpha)
    check('texture: kept when kept', c >= B.TEX_CORR and e >= B.TEX_ENERGY, f'corr {c:.2f}, strength {e:.2f}')

    # smooth the paper away but keep the ink and the grid: paint flat paper with new grain
    rng = np.random.default_rng(9)
    flat = np.array([222, 196, 140], dtype=np.float64)[None, None, :] + rng.normal(0, 3, (512, 512, 1))
    flat = Image.fromarray(np.clip(flat, 0, 255).astype(np.uint8), 'RGB')
    ink = np.asarray(game.convert('L'), dtype=np.float64) < 160
    mix = np.where(ink[..., None], np.asarray(game), np.asarray(flat))
    smooth = Image.fromarray(mix.astype(np.uint8), 'RGB')
    c2, e2, lost2, at = B.texture_check(game, smooth, alpha)
    check('texture: lost when repainted', c2 < B.TEX_CORR, f'corr {c2:.2f}, strength {e2:.2f}, {lost2:.0%} of blocks lost')


def test_dupes(tmp):
    src = tmp / 'maps'
    src.mkdir()
    a = fake_map(3)
    a.save(src / '10_1.png')
    a.save(src / '20_1.png')                                    # identical
    noisy = np.asarray(a, dtype=np.int16).copy()
    noisy[..., 2] += np.random.default_rng(4).integers(-6, 7, noisy.shape[:2])   # blue-channel noise, as DXT leaves
    Image.fromarray(np.clip(noisy, 0, 255).astype(np.uint8), 'RGB').save(src / '30_1.png')
    fake_map(3, room=[380, 100, 430, 150]).save(src / '10_2.png')  # another floor: one room more
    fake_map(5).save(src / '40_0.png')                          # unrelated
    groups = D.find_groups(src, frozenset({'20_1'}))
    check('dupes: one group', len(groups) == 1, str(groups))
    if groups:
        g = groups[0]
        check('dupes: keeps the key UberMap draws', g['keep'] == '20_1', g['keep'])
        check('dupes: identical and recompressed copies together', sorted(g['same']) == ['10_1', '30_1'], str(g['same']))
        check('dupes: recompressed copy named', g['recompressed'] == ['30_1'], str(g['recompressed']))
        check('dupes: a different floor stays apart', '10_2' not in g['same'])


def test_rejects(tmp):
    import os
    old, other, redo = tmp / 'rj_old.png', tmp / 'rj_other.png', tmp / 'rj_redo.png'
    for f in (old, other, redo):
        f.write_bytes(b'x' * 10)
    t0 = 1_800_000_000
    os.utime(other, (t0 - 50, t0 - 50))
    os.utime(old, (t0 - 100, t0 - 100))
    os.utime(redo, (t0 + 100, t0 + 100))
    st = old.stat()
    rj = [{'file': str(old).replace('\\', '/'), 'size': st.st_size, 'mtime': int(st.st_mtime), 'at': t0}]
    check('rejects: the upscale turned down is left out', T.is_rejected(old, rj))
    check('rejects: an older upscale is left out', T.is_rejected(other, rj))
    check('rejects: a redo counts', not T.is_rejected(redo, rj))
    old.write_bytes(b'y' * 12)                                  # a new upscale written over the old file
    os.utime(old, (t0 + 200, t0 + 200))
    check('rejects: a new file at the same path counts', not T.is_rejected(old, rj))
    st = other.stat()
    pick = {'file': str(other).replace('\\', '/'), 'size': st.st_size, 'mtime': int(st.st_mtime)}
    check('picks: the file picked is found, turned down or not', T.picked_file(pick, [redo, other]) == other)
    check('picks: no other file stands in for it', T.picked_file(pick, [redo]) is None)
    other.write_bytes(b'z' * 14)                                # a new upscale written over the picked file
    check('picks: a new file at the same path is not the pick', T.picked_file(pick, [other]) is None)
    n = RJ.note('missing arrows', [{'x': 134, 'y': 169, 'cat': 'missing', 'text': 'arrows'}],
                {'tex_corr': 0.5, 'tex_energy': 0.6, 'tex_at': ['C-3'], 'problems': ['texture'], 'tone': 2},
                {'before': 3.2, 'scale': [1.0, 1.003]})
    check('rejects: note names the mark by cell', 'cell D-5 (x 134, y 169' in n, n[:120])
    check('rejects: note gives the texture measure', 'texture matched the original at only 0.5' in n)
    check('rejects: note leaves out a tone that is fine', 'delta E' not in n)


def paper(n, seed=3):
    """Parchment drawn at n px: a fine grain a pixel or two across, and ink lines."""
    rng = np.random.default_rng(seed)
    grain = Image.fromarray(np.clip(128 + rng.normal(0, 40, (n, n)), 0, 255).astype(np.uint8))
    g = np.asarray(grain.filter(ImageFilter.GaussianBlur(0.8)), dtype=np.float64)
    img = np.stack([200 + (g - 128) * 0.4, 170 + (g - 128) * 0.4, 110 + (g - 128) * 0.3], -1)
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), 'RGB')
    d = ImageDraw.Draw(im)
    for i in range(1, 15):
        d.line([(i * n // 15, 0), (i * n // 15, n)], fill=(150, 120, 70), width=max(1, n // 1024))
    return im


def test_native(tmp):
    native = paper(2048)
    enlarged = paper(1024).resize((2048, 2048), Image.LANCZOS)
    dn, de = NV.high_band_db(native), NV.high_band_db(enlarged)
    check('native: paper drawn at 2048 is native', NV.is_native(dn), f'{dn} dB')
    check('native: paper drawn at 1024 and enlarged is not', not NV.is_native(de), f'{de} dB')
    big = paper(4096).resize((2048, 2048), Image.LANCZOS)
    check('native: drawn larger and shrunk to 2048 is native', NV.is_native(NV.high_band_db(big)))
    check('native: is_native gives a plain bool (JSON)', type(NV.is_native(dn)) is bool and type(dn) is float)

    import os
    f = tmp / 'nv_redo.png'
    f.write_bytes(b'x')
    t0 = 1_800_000_000
    os.utime(f, (t0 + 100, t0 + 100))
    rj = [{'file': 'old.png', 'at': t0}]
    check('native: an enlarged redo of a turned-down picture is held back',
          T.held_back({'file': str(f), 'native_db': -24.0}, rj))
    check('native: a native redo is not held back', not T.held_back({'file': str(f), 'native_db': -10.0}, rj))
    check('native: --allow-enlarged takes it', not T.held_back({'file': str(f), 'native_db': -24.0}, rj, True))
    check('native: nothing is held back for a picture not turned down', not T.held_back({'file': str(f), 'native_db': -24.0}, []))

    def cand(ok, db, score=1.0):
        return {'pass': ok, 'native_db': db, 'm': {'score': score, 'tex_corr': 0.9}, 'align': {'status': 'ok'}}
    pe, pn, fn = cand(True, -24.0, 0.5), cand(True, -10.0, 0.9), cand(False, -10.0, 0.1)
    check('native: a native pass beats an enlarged pass', min([pe, pn], key=T.rank) is pn)
    check('native: an enlarged pass beats a native fail', min([pe, fn], key=T.rank) is pe)


FIXTURE = """--[[ notes { with braces } and -- dashes
  sheets = { { map = 99 } }
--]]
return {
    zones = {
        -- ["Ghost"] = { id = 7, sheets = { { map = 0 } } },
        ["Ru'Aun Gardens"] = { id = 130, start = 2, sheets = {
            { map = 0 },
            { zone = 15, map = 1, name = 'Abyssea - Konschtat' },   -- trailing { comment
            { map = 3 },
        } },
        ["Dangruf Wadi"] = { id = 191, sheets = { { map = 0 } } },
        ["Riverne - Site B01"] = { id = 29, sheets = { { map = 0 } } },
        ["Two"] = { id = 5, sheets = { { map = 1 }, { zone = 130, map = 0, name = 'Again' } } },
    },
}
"""

ROUTES_FIXTURE = """--[[ zone = 9, in a comment
--]]
return {
    { from = "A", to = "B", kind = "airship", name = "A-B", zone = 223,
      bend = { { 0.5, 0.2 } } },
    { from = "C", to = "D", kind = "ship", zone = 220, map = 2 },
    { from = "E", to = "F", kind = "walk" },   -- zone = 1, in a comment
    { from = "G", to = "H", kind = "ship", zone = { 46, 47 },
      via = { { 0.5, -0.1 }, { 0.8, 0.2 } } },
    { from = "I", kind = "ship", zone = 3, loops = { { { 10, 20 }, { 30, 5 } } } },
}
"""


def test_warps(tmp):
    f = tmp / 'zonemaps.lua'
    f.write_text(FIXTURE, encoding='utf-8')
    keys = W.sheet_keys(f)
    check('warps: sheet keys, zone order, zone override, no comments',
          keys == ['5_1', '15_1', '29_0', '130_0', '130_3', '191_0'], str(keys))
    check('warps: game keys alias the Remapster-named sheets',
          W.game_keys(f) == {'5_1', '15_1', '29_1', '29_2', '130_0', '130_3', '191_1'}, str(sorted(W.game_keys(f))))
    check('warps: pictures fold copies',
          W.pictures({'5_1': '4_1', '130_3': '130_3'}, f) == {'4_1', '15_1', '29_1', '29_2', '130_0', '130_3', '191_1'})
    check('warps: sheet_for', (W.sheet_for('5_1', f), W.sheet_for('191_1', f), W.sheet_for('29_1', f, {}),
                               W.sheet_for('9_9', f)) == ('5_1', '191_0', None, None))
    check('warps: sheet_for the map picked for a shared sheet, not the other',
          (W.sheet_for('29_1', f, {'29_0': '29_1'}), W.sheet_for('29_2', f, {'29_0': '29_1'})) == ('29_0', None))
    check('warps: shared_sheet', (W.shared_sheet('29_2', f), W.shared_sheet('191_1', f)) == ('29_0', None))
    sub = tmp / 'with_routes'
    sub.mkdir()
    (sub / 'zonemaps.lua').write_text(FIXTURE, encoding='utf-8')
    (sub / 'routes.lua').write_text(ROUTES_FIXTURE, encoding='utf-8')
    keys = W.sheet_keys(sub / 'zonemaps.lua')
    check('warps: a route naming a zone adds its chart, map 0 or its own, the first of two zones, '
          'and one naming none adds nothing',
          keys == ['3_0', '5_1', '15_1', '29_0', '46_0', '130_0', '130_3', '191_0', '220_2', '223_0'],
          str(keys))
    real = W.sheet_keys()
    check('warps: the real zonemaps and routes have 163 sheets', len(real) == 163, str(len(real)))
    check('warps: the real keys include the odd ones',
          all(k in real for k in ('15_0', '238_1', '238_2', '191_0', '223_0', '220_0', '3_0', '1_0')))
    check('warps: a two-way ship\'s chart is its first zone\'s, not its second\'s',
          all(k in real for k in ('46_0', '58_0')) and not any(k in real for k in ('47_0', '59_0', '221_0')))


def test_edge_alpha(tmp):
    paper = np.zeros((64, 64, 3), np.uint8)
    paper[...] = (200, 170, 110)
    paper[:, :6] = (2, 0, 0)            # torn edge, black as the game paints it
    paper[30, 6:20] = (0, 0, 0)         # a crack running in from it
    paper[40:46, 40:46] = (10, 5, 0)    # an ink blot inside the paper
    paper[10, 6] = (82, 40, 10)         # dim rim pixel beside the edge
    paper[10, 30] = (82, 40, 10)        # same colour, far from the edge
    a = IN.edge_alpha(paper)
    check('edge alpha: black joined to the border is see-through',
          a[:, :6].max() == 0 and a[30, 6:20].max() == 0, str(a[30, :22].tolist()))
    check('edge alpha: dark ink inside the paper stays opaque', a[40:46, 40:46].min() == 255)
    check('edge alpha: a dim pixel beside the edge ramps, one far from it does not',
          (a[10, 6], a[10, 30]) == (153, 255), str((a[10, 6], a[10, 30])))
    check('edge alpha: paper stays opaque', a[5:25, 10:60].min() >= 153 and a[50:, 50:].min() == 255)

    sheet = np.zeros((IN.SIZE, IN.SIZE, 3), np.uint8)
    sheet[...] = (200, 170, 110)
    sheet[:, :24] = 0
    sheet[:8] = 0
    f = tmp / 'edge.png'
    Image.fromarray(sheet).save(f)
    data, err = IN.convert(str(f))
    with Image.open(io.BytesIO(data)) as im:
        out = np.asarray(im.convert('RGBA'))[..., 3]
        mode, trns = im.mode, 'transparency' in im.info
    check('edge alpha: install writes it into the 256-colour PNG',
          err is None and mode == 'P' and trns and out[:, :24].max() == 0
          and out[:8].max() == 0 and out[100:, 100:].min() >= 254,
          '%s %s %s' % (err, mode, trns))


def main():
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        test_align(tmp)
        test_texture(tmp)
        test_dupes(tmp)
        test_rejects(tmp)
        test_native(tmp)
        test_warps(tmp)
        test_edge_alpha(tmp)
    print(f"\n{'all passed' if not FAILED else f'{len(FAILED)} failed: ' + ', '.join(FAILED)}")
    sys.exit(1 if FAILED else 0)


if __name__ == '__main__':
    main()
