"""Icon lab: draw the shared shop and guild icons against the game's own.

Each icon type has a reference, build/base/icons/ref_<name>.png: every copy of
that icon on the city maps, aligned on the pixel grid, and the median taken
(28 x 28 px, the icon near the middle).  A glyph is drawn as plain SVG in
components.py (GLYPHS), or as a draft in build/icon_lab/draft/<name>.svg,
which wins while it exists.

  python -I icon_lab.py grid NAME        the reference, pixel by pixel
  python -I icon_lab.py fit NAME...      draw, compare, print where it differs;
                                         writes build/icon_lab/<name>.png
  python -I icon_lab.py sheet [NAME...]  every icon on one sheet, build/icon_lab.png
  python -I icon_lab.py refine [--pull=P] NAME...
                                         nudge every number in the draft to fit
                                         the game better (a copy is kept as .bak);
                                         a larger pull (default 0.05) keeps a
                                         hand-drawn curve closer to as drawn
  python -I icon_lab.py adopt NAME...    copy the drafts into components.py (GLYPHS)
  python -I icon_lab.py raw [NAME...]    each adopted icon alone, transparent, 10 px a
                                         map pixel: build/icon_lab/raw/NN_<name>.png
  python -I icon_lab.py measure          the tile colours, from the references

A guild icon may also have a clean high-resolution picture of the game's own
art, build/base/icons/hires/<name>.png (33 x 33: a 2 px red frame round a
28 px cream square, the same design at 1.75 times the map's size).  Where one
exists, fit and refine compare the drawing with it too, as ink coverage, so
its slightly different colours do not count.

Units: one unit is one map pixel.  The origin is the top-left corner of the
16 x 16 tile (for a guild icon, of the cream square inside the red frame).
"""

import json
import os
import re
import sys

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import components as C  # noqa: E402
import vector as V  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.join(HERE, 'build', 'base', 'icons')
LAB = os.path.join(HERE, 'build', 'icon_lab')
DRAFT = os.path.join(LAB, 'draft')
N = 28          # reference size
UP = 12         # zoom on the sheets


def refs():
    return json.load(open(os.path.join(REF, 'refs.json'), encoding='utf-8'))


def ref_img(name):
    return np.asarray(Image.open(os.path.join(REF, f'ref_{name}.png')).convert('RGB')).astype(np.float32) / 255


def glyph(name):
    p = os.path.join(DRAFT, name + '.svg')
    if os.path.exists(p):
        return open(p, encoding='utf-8').read()
    return C.GLYPHS[name][1]


def style(name):
    return refs()[name]['style']


def paper_of(ref):
    """The map's paper round the icon: the median of the reference's border."""
    b = np.concatenate([ref[:2].reshape(-1, 3), ref[-2:].reshape(-1, 3), ref[:, :2].reshape(-1, 3),
                        ref[:, -2:].reshape(-1, 3)])
    return np.median(b, 0)


def svg_doc(inner, ox, oy, size, up, paper):
    """A size x size px picture (drawn at 'up' px a pixel), the tile's origin at (ox, oy)."""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
            f'width="{size * up}" height="{size * up}" viewBox="0 0 {size} {size}">'
            f'<rect width="{size}" height="{size}" fill="{V.hexc(paper)}"/>'
            f'<g transform="translate({ox} {oy})">{inner}</g></svg>')


def render(inner, ox, oy, paper, up=1, size=N):
    return V.render(svg_doc(inner, ox, oy, size, up, paper), size=size * up, background=V.hexc(paper))


def tile_origin(name, ref):
    """Where the tile sits in the reference: the integer offset at which the
    plain tile (no glyph) agrees best along its edges and shadow."""
    st = style(name)
    paper = paper_of(ref)
    blank = render(C.icon_tile(st, C.ICON), 0, 0, paper, size=N)
    g = C.ICON_GRID[st]
    best = (1e9, 0, 0)
    for oy in range(2, 10):
        for ox in range(2, 10):
            sh = np.roll(blank, (oy, ox), (0, 1))
            m = np.zeros((N, N), bool)
            x0, y0, x1, y1 = ox + g[0] - 1, oy + g[1] - 1, ox + g[2] + 1, oy + g[3] + 1
            m[y0:y1, x0:x1] = True
            m[y0 + 3:y1 - 3, x0 + 3:x1 - 3] = False     # edges only: the glyph is inside
            e = float(np.abs(sh - ref)[m].mean())
            if e < best[0]:
                best = (e, ox, oy)
    return best[1], best[2]


def icon_svg(name):
    st = style(name)
    return C.icon_tile(st, C.ICON) + C.paint(glyph(name), st, C.ICON)


def compare(name):
    ref = ref_img(name)
    ox, oy = tile_origin(name, ref)
    paper = paper_of(ref)
    out = render(icon_svg(name), ox, oy, paper)
    g = C.ICON_GRID[style(name)]
    box = (ox + g[0], oy + g[1], ox + g[2] + 1, oy + g[3] + 1)    # the tile and its shadow
    return ref, out, (ox, oy), box, paper


HIRES = os.path.join(REF, 'hires')
HI_O, HI_S, HI_N = 2, 28 / 16, 33     # the tile's corner in the picture, its scale, the picture's size
HI_INK, HI_CREAM = '#2c324c', '#f4f2dc'


def hires_img(name):
    p = os.path.join(HIRES, name + '.png')
    if not os.path.exists(p):
        return None
    return np.asarray(Image.open(p).convert('RGB')).astype(np.float32) / 255


def render_hires(inner, up=1):
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
           f'width="{HI_N * up}" height="{HI_N * up}" viewBox="0 0 {HI_N} {HI_N}">'
           f'<rect width="{HI_N}" height="{HI_N}" fill="{C.ICON["red"]}"/>'
           f'<g transform="translate({HI_O} {HI_O}) scale({HI_S})">{inner}</g></svg>')
    return V.render(svg, size=HI_N * up, background=C.ICON['red'])


def coverage(img, cream, ink):
    """How much ink each pixel holds, 0 (tile) .. 1 (darkest ink)."""
    c, k = np.array(V_hex(cream), np.float32), np.array(V_hex(ink), np.float32)
    d = c - k
    return np.clip(((c - img) @ d) / float(d @ d), 0, 1.2)


HI_BOX = (HI_O + 1, HI_O + 1, HI_O + 27, HI_O + 27)    # inside the bevel


def hires_cov(name, svg=None):
    """(game, drawing) as ink coverage over the high-resolution square, or None."""
    hi = hires_img(name)
    if hi is None:
        return None
    st = style(name)
    out = render_hires(C.icon_tile(st, C.ICON) + C.paint(glyph(name) if svg is None else svg, st, C.ICON))
    x0, y0, x1, y1 = HI_BOX
    return (coverage(hi, HI_CREAM, HI_INK)[y0:y1, x0:x1],
            coverage(out, C.ICON['cream'], C.ICON['ink'])[y0:y1, x0:x1])


def lum(a):
    return a @ np.array([0.299, 0.587, 0.114], np.float32)


def de(a, b):
    import cv2
    la = cv2.cvtColor(a.astype(np.float32), cv2.COLOR_RGB2LAB)
    lb = cv2.cvtColor(b.astype(np.float32), cv2.COLOR_RGB2LAB)
    return np.sqrt(((la - lb) ** 2).sum(-1))


RAMP = None


def ramp_code(c):
    """Two letters for one pixel: '..' the tile's cream, 'LL' the pale glyph
    colour, '##' the darkest ink, 1-9 the greys @g1..@g9, 'NV' the navy tile, 'Yy' yellow
    (y darker), 'RR' red, 'gg' the gold shadow, '  ' the map's paper."""
    global RAMP
    if RAMP is None:
        P = C.ICON
        RAMP = [('..', P['cream']), ('LL', P['light']), ('##', P['ink']), ('NV', P['navy']), ('YY', P['yellow']),
                ('Yd', P['yellow_dark']), ('RR', P['red']), ('gg', P['shadow'])]
        RAMP += [(f' {i}', V.hexc(np.array(V_hex(P['ink'])) + (np.array(V_hex(P['light'])) - np.array(V_hex(P['ink']))) * i / 10))
                 for i in range(1, 10)]
    best = min(RAMP, key=lambda t: float(((np.array(V_hex(t[1])) - c) ** 2).sum()))
    return best[0]


def V_hex(h):
    h = h.lstrip('#')
    return [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]


def cmd_grid(names):
    for name in names:
        ref = ref_img(name)
        ox, oy = tile_origin(name, ref)
        paper = paper_of(ref)
        g = C.ICON_GRID[style(name)]
        print(f'{name} ({style(name)}, {refs()[name]["n"]} copies)  tile origin in ref ({ox}, {oy})')
        print('    ' + ''.join(f'{x:3d}' for x in range(g[0], g[2] + 1)))
        for y in range(g[1], g[3] + 1):
            row = []
            for x in range(g[0], g[2] + 1):
                c = ref[oy + y, ox + x]
                code = '  ' if float(((c - paper) ** 2).sum()) < 0.004 else ramp_code(c)
                row.append(' ' + code)
            print(f'{y:3d} ' + ''.join(row))
        print('lightness 0-99 (same cells):')
        for y in range(g[1], g[3] + 1):
            print(f'{y:3d} ' + ''.join(f'{int(lum(ref[oy + y, ox + x]) * 99):3d}' for x in range(g[0], g[2] + 1)))


def cmd_fit(names):
    os.makedirs(LAB, exist_ok=True)
    res = {}
    for name in names:
        ref, out, (ox, oy), box, paper = compare(name)
        d = de(ref, out)
        x0, y0, x1, y1 = box
        dd = d[y0:y1, x0:x1]
        dl = (lum(out) - lum(ref))[y0:y1, x0:x1]
        res[name] = (float(dd.mean()), float(np.percentile(dd, 95)))
        print(f'{name}: dE mean {dd.mean():.1f}  p95 {np.percentile(dd, 95):.1f}  max {dd.max():.1f}')
        print('  where the drawing differs (lightness, drawn minus game):  . within 8   + lighter   - darker'
              '  (doubled: over 25)')
        print('    ' + ''.join(f'{x - ox:3d}' for x in range(x0, x1)))
        for y in range(y0, y1):
            row = ''
            for x in range(x0, x1):
                v = (lum(out[y, x]) - lum(ref[y, x])) * 99
                row += '  .' if abs(v) < 8 else ('  +' if 0 < v < 25 else ' ++' if v > 0 else '  -' if v > -25 else ' --')
            print(f'{y - oy:3d} ' + row)
        hc = hires_cov(name)
        if hc is not None:
            g, d = hc
            e = d - g
            print(f'  high-res: ink coverage off by {np.abs(e).mean():.3f} mean, {np.percentile(np.abs(e), 95):.3f} p95'
                  '   (grid below: + drawing has more ink, - less; . within 0.25, doubled over 0.6)')
            for y in range(e.shape[0]):
                print('   ' + ''.join('.' if abs(v) < 0.25 else ('+' if v < 0.6 else '#') if v > 0 else
                                       ('-' if v > -0.6 else '=') for v in e[y]))
        _panel(name, ref, out, (ox, oy), paper).save(os.path.join(LAB, name + '.png'))
    return res


def _zoom(a, up=UP):
    return Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)).resize((a.shape[1] * up, a.shape[0] * up),
                                                                             Image.NEAREST)


def _grid(im, up=UP, ox=0, oy=0):
    d = ImageDraw.Draw(im)
    for t in range(0, im.width, up):
        d.line([(t, 0), (t, im.height)], fill=(150, 150, 150))
    for t in range(0, im.height, up):
        d.line([(0, t), (im.width, t)], fill=(150, 150, 150))
    return im


def _panel(name, ref, out, origin, paper):
    """Game | drawing at 1x | the drawing itself, zoomed | where they differ."""
    ox, oy = origin
    crisp = render(icon_svg(name), ox, oy, paper, up=UP)
    d = lum(out) - lum(ref)
    heat = np.ones(ref.shape, np.float32)
    k = np.clip(np.abs(d) * 4, 0, 1)
    heat[d > 0] = (1 - k[d > 0, None]) * 1 + k[d > 0, None] * np.array([0.2, 0.4, 1.0])
    heat[d < 0] = (1 - k[d < 0, None]) * 1 + k[d < 0, None] * np.array([1.0, 0.25, 0.2])
    ims = [_grid(_zoom(ref)), _grid(_zoom(out)), Image.fromarray((np.clip(crisp, 0, 1) * 255).astype(np.uint8)),
           _grid(_zoom(heat))]
    W = N * UP
    p = Image.new('RGB', (4 * W + 30, W + 18), 'white')
    dr = ImageDraw.Draw(p)
    for i, (im, cap) in enumerate(zip(ims, ['game', 'drawn, 1x', 'drawn', 'blue: drawn lighter, red: darker'])):
        p.paste(im, (i * (W + 10), 18))
        dr.text((i * (W + 10) + 2, 2), f'{name}  {cap}' if i == 0 else cap, fill='black')
    hi = hires_img(name)
    if hi is None:
        return p
    U2 = W // HI_N
    out = render_hires(icon_svg(name))
    crisp = render_hires(icon_svg(name), up=U2)
    g, d = hires_cov(name)
    e = np.zeros((HI_N, HI_N))
    x0, y0, x1, y1 = HI_BOX
    e[y0:y1, x0:x1] = d - g
    heat = np.ones((HI_N, HI_N, 3), np.float32)
    k = np.clip(np.abs(e) * 1.5, 0, 1)[..., None]
    heat = np.where(e[..., None] > 0, (1 - k) + k * np.array([1.0, 0.25, 0.2]), (1 - k) + k * np.array([0.2, 0.4, 1.0]))
    row = [_grid(_zoom(hi, U2), U2), _grid(_zoom(out, U2), U2),
           Image.fromarray((np.clip(crisp, 0, 1) * 255).astype(np.uint8)), _grid(_zoom(heat, U2), U2)]
    q = Image.new('RGB', (p.width, p.height + HI_N * U2 + 22), 'white')
    q.paste(p, (0, 0))
    dq = ImageDraw.Draw(q)
    for i, (im, cap) in enumerate(zip(row, ['high-res game art', 'drawn at that size', 'drawn',
                                            'red: drawing has more ink, blue: less'])):
        q.paste(im, (i * (W + 10), p.height + 20))
        dq.text((i * (W + 10) + 2, p.height + 4), cap, fill='black')
    return q


def cmd_sheet(names):
    os.makedirs(LAB, exist_ok=True)
    rows = []
    for name in names:
        ref, out, origin, box, paper = compare(name)
        rows.append(_panel(name, ref, out, origin, paper))
    W = rows[0].width
    sheet = Image.new('RGB', (W, sum(r.height + 6 for r in rows)), 'white')
    y = 0
    for r in rows:
        sheet.paste(r, (0, y))
        y += r.height + 6
    sheet.save(os.path.join(HERE, 'build', 'icon_lab.png'))
    print('build/icon_lab.png')


NUM = re.compile(r'(?<![@\w.])-?\d+(?:\.\d+)?')


DETAIL = 8.0        # how much more a pixel that stands out counts, per unit of lightness
DETAIL_NOISE = 0.06  # differences up to this are the map's compression, not detail


def detail_weight(name, ref, ox, oy, paper):
    """Each pixel's weight in the fit: 1, plus more the further it stands out
    from the median of its 3 x 3 neighbourhood.  A lone pixel or a 1 px line
    (a tail tip, the gap between two feet) is outvoted by its neighbours, so it
    counts for several pixels and the fit stops trading it for the big shapes.
    Measured on the glyph alone (the game's icon less the plain tile), so the
    tile's own edge and shadow do not count as detail."""
    blank = render(C.icon_tile(style(name), C.ICON), ox, oy, paper)
    L = lum(ref) - lum(blank)
    p = np.pad(L, 1, mode='edge')
    h, w = L.shape
    med = np.median(np.stack([p[y:y + h, x:x + w] for y in range(3) for x in range(3)]), 0)
    return 1 + DETAIL * np.maximum(np.abs(L - med) - DETAIL_NOISE, 0)


def _err(name, svg, ref, ox, oy, paper, box, weight=None):
    st = style(name)
    out = render(C.icon_tile(st, C.ICON) + C.paint(svg, st, C.ICON), ox, oy, paper)
    x0, y0, x1, y1 = box
    e = ((out - ref) ** 2).sum(-1)
    if weight is not None:
        e = e * weight
    return float(e[y0:y1, x0:x1].sum())


def cmd_refine(names, rounds=4, pull=0.05):
    """Coordinate descent on the draft's numbers: each moves by +-step while
    that lowers the squared difference at 1x (weighted toward the pixels that
    stand out, detail_weight); steps halve each round.  A small pull back
    toward the drawn value keeps the shapes as drawn.  It only moves what is
    drawn: a missing feature has to be drawn in, and a straight edge stays
    straight."""
    for name in names:
        p = os.path.join(DRAFT, name + '.svg')
        svg = open(p, encoding='utf-8').read()
        open(p + '.bak', 'w', encoding='utf-8').write(svg)
        ref, _out, (ox, oy), box, paper = compare(name)
        wt = detail_weight(name, ref, ox, oy, paper)
        parts = NUM.split(svg)
        orig = [float(v) for v in NUM.findall(svg)]
        vals = list(orig)
        def make(v):
            out = parts[0]
            for k, x in enumerate(v):
                out += _fmt(x) + parts[k + 1]
            return out
        hi = hires_img(name) is not None
        def cost(v):
            svg = make(v)
            c = _err(name, svg, ref, ox, oy, paper, box, wt)
            if hi:
                g, d = hires_cov(name, svg)
                c += 0.25 * float(((d - g) ** 2).sum())
            return c + pull * sum((a - b) ** 2 for a, b in zip(v, orig))
        best = cost(vals)
        start = best
        step = 0.3
        for _ in range(rounds):
            moved = True
            while moved:
                moved = False
                for k in range(len(vals)):
                    for d in (step, -step):
                        t = list(vals)
                        t[k] = round(t[k] + d, 3)
                        c = cost(t)
                        if c < best - 1e-6:
                            vals, best, moved = t, c, True
                            break
            step /= 2
        open(p, 'w', encoding='utf-8').write(make(vals))
        print(f'{name}: error {start:.3f} -> {best:.3f}')
    cmd_fit(names)


def _fmt(x):
    return f'{x:.2f}'.rstrip('0').rstrip('.') if abs(x - round(x)) > 1e-9 else str(int(round(x)))


GROUPS = {'shop': 'shop: cream tile, navy glyph', 'navy': 'navy tile, pale glyph',
          'chocobo': 'chocobo: navy tile, yellow bird', 'guild': 'guild: red frame, cream tile, navy glyph'}


def cmd_adopt(names):
    """Write the drafts into components.GLYPHS, one SVG element a line."""
    p = os.path.join(HERE, 'components.py')
    src = open(p, encoding='utf-8').read()
    a = src.index('GLYPHS = {\n')
    b = src.index('\n}\n', a) + 3
    out = ['GLYPHS = {']
    for st in GROUPS:
        out.append(f'    # {GROUPS[st]}')
        for name, (s, svg) in C.GLYPHS.items():
            if s != st:
                continue
            if name in names:
                svg = glyph(name)
            els = [e.strip() for e in re.split(r'(?<=>)\s*', svg.strip()) if e.strip()]
            if not els:
                out.append(f"    '{name}': ('{st}', ''),")
                continue
            out.append(f"    '{name}': ('{st}',")
            for k, e in enumerate(els):
                pre = '               (' if k == 0 and len(els) > 1 else '                '
                post = ')),' if k == len(els) - 1 and len(els) > 1 else ''
                out.append(f"{pre}'{e}'{post}" if len(els) > 1 else f"               '{e}'),")
    out.append('}\n')
    open(p, 'w', encoding='utf-8', newline='\n').write(src[:a] + '\n'.join(out) + src[b:])
    print('adopted', ', '.join(names))


def cmd_raw(names, up=10):
    """Each icon as components.py has it (not the draft), on its own, for review."""
    out = os.path.join(LAB, 'raw')
    os.makedirs(out, exist_ok=True)
    for i, name in enumerate(C.GLYPHS, 1):
        if names and name not in names:
            continue
        x0, y0, x1, y1 = C.ICON_GRID[C.GLYPHS[name][0]]
        w, h = x1 - x0 + 1, y1 - y0 + 1
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
               f'width="{w * up}" height="{h * up}" viewBox="{x0} {y0} {w} {h}">{C.icon_inner(name, C.ICON)}</svg>')
        a = V.render(svg, size=w * up)
        Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8), 'RGBA').save(os.path.join(out, f'{i:02d}_{name}.png'))
    print(out)


def cmd_measure():
    """Median colours of the tile parts, over every reference of each style."""
    R = refs()
    acc = {}
    for name, r in R.items():
        ref = ref_img(name)
        ox, oy = tile_origin(name, ref)
        st = r['style']
        for part, (x0, y0, x1, y1) in C.ICON_PARTS[st].items():
            acc.setdefault(st + ':' + part, []).append(ref[oy + y0:oy + y1, ox + x0:ox + x1].reshape(-1, 3))
    for k, v in sorted(acc.items()):
        print(k, V.hexc(np.median(np.concatenate(v), 0)))


def main():
    cmd, names = sys.argv[1], sys.argv[2:]
    opts = {a[2:].split('=')[0]: float(a.split('=')[1]) for a in names if a.startswith('--')}
    names = [a for a in names if not a.startswith('--')]
    if cmd not in ('measure', 'raw') and not names:
        names = list(refs())
    if cmd == 'grid':
        cmd_grid(names)
    elif cmd == 'fit':
        cmd_fit(names)
    elif cmd == 'sheet':
        cmd_sheet(names)
    elif cmd == 'refine':
        cmd_refine(names, pull=opts.get('pull', 0.05))
    elif cmd == 'adopt':
        cmd_adopt(names)
    elif cmd == 'raw':
        cmd_raw(names)
    elif cmd == 'measure':
        cmd_measure()
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main()
