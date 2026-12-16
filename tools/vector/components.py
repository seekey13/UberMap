"""Standard parts every map shares, drawn from plain geometry rather than
traced: the compass (circles and triangles), the title ribbon (one end
piece, mirrored, with a middle that stretches to the title's width) and the
arrow that points off the map at an exit (one head, on a shaft of any length).

Each is a function from its measurements to SVG.  The measurements are fitted
to the game's own maps by build.py ('base'), so the parts sit where the game
draws them, at the same weight."""

import math

import numpy as np


def _f(v):
    return f'{v:.2f}'.rstrip('0').rstrip('.')


def _pts(P):
    return ' '.join(f'{_f(x)},{_f(y)}' for x, y in P)


def _hex(c):
    return '#%02x%02x%02x' % tuple(int(round(max(0.0, min(1.0, float(v))) * 255)) for v in c)


# ---------------------------------------------------------------------------
# Compass.
# ---------------------------------------------------------------------------

# measured on the main family's template: centre, rings, the four points and
# the four diagonal points between them (see fit_compass in build.py)
COMPASS = {
    'cx': 432.8, 'cy': 432.65,
    'r_outer': 31.05, 'w_outer': 1.7,
    'r_inner': 24.15, 'w_inner': 1.75,
    'notch': 8.0,                   # where a point's sides meet, on the diagonal
    'w_point': 1.75,                # outline of a point's pale half
    'spike_half': 3.5,              # a spike's half-width where it leaves the ring
    'tip_north': 59.3, 'tip': 47.0,     # how far the spikes reach: north's is longer
    'w_spike': 1.6,
    'diag_tip': 30.6, 'diag_base': 6.6, 'w_diag': 1.5,
    'od_ink': 0.39, 'od_fill': 0.45,
}
AXES = [(0.0, -1.0), (1.0, 0.0), (0.0, 1.0), (-1.0, 0.0)]     # N, E, S, W


def compass_shapes(P):
    """The compass as plain shapes, centre at (cx, cy): a list of
    ('poly' | 'line' | 'circle', points or (centre, r), 'fill' | 'stroke' kind, width)."""
    c = np.array([P['cx'], P['cy']])
    out = []
    # diagonal points: thin triangles from the outer ring to the axes, under the rest
    for k in range(4):
        u0, u1 = np.array(AXES[k]), np.array(AXES[(k + 1) % 4])
        d = (u0 + u1) / math.sqrt(2)
        tip = c + P['diag_tip'] * d
        out.append(('line', [c + P['diag_base'] * u0, tip, c + P['diag_base'] * u1], 'diag', P['w_diag']))
    out.append(('circle', (c, P['r_inner']), 'ring', P['w_inner']))
    out.append(('circle', (c, P['r_outer']), 'ring', P['w_outer']))
    for k in range(4):
        u = np.array(AXES[k])
        cw = np.array(AXES[(k + 1) % 4])          # the clockwise side is the dark half
        ccw = -cw
        tip = c + P['r_outer'] * u
        n_cw = c + P['notch'] * (u + cw) / math.sqrt(2)
        n_ccw = c + P['notch'] * (u + ccw) / math.sqrt(2)
        out.append(('poly', [c, tip, n_ccw], 'paper', 0))            # the pale half hides what is under it
        out.append(('line', [tip, n_ccw, c], 'point', P['w_point']))
        out.append(('poly', [c, tip, n_cw], 'fill', 0))
        # the spike beyond the ring: an outlined triangle
        h = P['spike_half']
        base = c + (P['r_outer'] - 0.6) * u
        reach = P['tip_north'] if k == 0 else P['tip']
        out.append(('line', [base + h * ccw, c + reach * u, base + h * cw], 'spike', P['w_spike']))
    return out


def compass_svg(P, ink, fill, paper='#ffffff', gid='compass'):
    """The compass as one group, its colours what it multiplies the paper by:
    'ink' for its lines, 'fill' for the dark halves of its points."""
    parts = []
    for kind, geo, role, w in compass_shapes(P):
        if kind == 'circle':
            (x, y), r = geo
            parts.append(f'<circle cx="{_f(x)}" cy="{_f(y)}" r="{_f(r)}" fill="none" stroke="{ink}" '
                         f'stroke-width="{_f(w)}"/>')
        elif kind == 'poly':
            col = paper if role == 'paper' else fill
            parts.append(f'<polygon points="{_pts(geo)}" fill="{col}"/>')
        else:
            parts.append(f'<polyline points="{_pts(geo)}" fill="none" stroke="{ink}" stroke-width="{_f(w)}" '
                         f'stroke-linejoin="round" stroke-linecap="round"/>')
    # isolated, so the pale halves cover the lines under them before the whole
    # compass multiplies the map
    return f'<g id="{gid}" style="isolation:isolate">{"".join(parts)}</g>'


# ---------------------------------------------------------------------------
# Title ribbon.
# ---------------------------------------------------------------------------

def smooth(P):
    """An open Catmull-Rom curve through P as cubic Beziers; three points in a
    line at either end of a run keep that run straight."""
    P = [np.asarray(p, float) for p in P]
    n = len(P)
    if n == 2:
        return f'M{_f(P[0][0])} {_f(P[0][1])}L{_f(P[1][0])} {_f(P[1][1])}'
    out = [f'M{_f(P[0][0])} {_f(P[0][1])}']
    for i in range(n - 1):
        p0, p1, p2, p3 = P[max(i - 1, 0)], P[i], P[i + 1], P[min(i + 2, n - 1)]
        c1 = p1 + (p2 - p0) / 6
        c2 = p2 - (p3 - p1) / 6
        out.append(f'C{_f(c1[0])} {_f(c1[1])} {_f(c2[0])} {_f(c2[1])} {_f(p2[0])} {_f(p2[1])}')
    return ''.join(out)


# The ribbon's left end, in units of the map's pixels, from the outer top-left
# corner of its band; the right end is this mirrored.  Measured on the median
# of the 558 main maps that have one.  'dark' lines are its outline, 'light'
# the second line of each rolled edge.
RIBBON_END = [
    # the band's top-left corner, its left side, the corner under it and the
    # wave of the ribbon folding back
    ('dark', [(4.5, 1.15), (2.6, 2.0), (1.3, 3.0), (0.3, 4.2), (-0.3, 5.6), (-0.6, 7.5), (-0.6, 9.0),
              (-0.6, 29.5), (-0.6, 31.0), (-0.3, 33.0), (0.5, 34.3), (1.8, 35.4), (3.2, 36.2), (5.0, 36.5),
              (7.0, 36.4), (9.5, 35.8), (12.0, 34.8), (14.0, 33.4), (16.0, 32.5), (18.5, 32.3), (21.0, 32.8),
              (23.0, 33.5), (24.5, 34.4)]),
    ('light', [(8.0, 3.5), (5.5, 3.6), (3.7, 4.1), (2.4, 5.0), (1.4, 6.0), (0.2, 6.8), (-0.6, 7.8)]),
    # the band's lower edge turning down into its side
    ('light', [(7.0, 24.5), (4.0, 24.8), (2.0, 25.7), (1.0, 26.6), (0.0, 27.4), (-0.6, 28.2)]),
    ('dark', [(7.0, 26.7), (5.0, 27.0), (4.0, 27.5), (3.0, 27.9), (2.0, 28.5), (1.0, 29.2), (0.0, 29.9),
              (-0.6, 30.6)]),
    ('light', [(-0.3, 31.2), (0.9, 32.5), (2.2, 33.4), (3.8, 34.1), (5.5, 34.4)]),
    # the fold's far side, and the lower edge of the tail running back to the curl
    ('dark', [(24.5, 26.8), (24.5, 28.5), (24.5, 35.0), (24.5, 36.5), (24.1, 38.0), (23.0, 39.0),
              (21.3, 40.0), (18.5, 40.6), (16.0, 41.2), (13.0, 41.8), (10.0, 42.4), (7.0, 42.6), (4.0, 42.5),
              (2.0, 42.1), (0.0, 41.7), (-2.0, 41.1), (-4.0, 40.4), (-6.0, 39.6), (-8.0, 39.2),
              (-10.0, 38.7), (-12.0, 38.4), (-15.0, 38.1), (-18.0, 38.3), (-21.0, 38.5), (-23.0, 38.8),
              (-24.5, 39.5), (-26.0, 40.5), (-27.4, 42.0)]),
    ('light', [(22.6, 27.5), (22.3, 30.0), (22.1, 32.3)]),
    ('light', [(24.3, 34.6), (23.0, 35.6), (22.0, 36.8), (20.5, 37.9), (18.5, 38.6), (16.0, 39.4),
               (13.0, 39.6), (10.0, 40.2), (7.0, 40.4), (4.0, 40.2), (2.0, 39.6), (0.0, 39.2), (-2.0, 38.5),
               (-4.0, 37.6), (-6.0, 37.2), (-8.0, 36.6), (-10.0, 36.1), (-12.0, 35.7), (-14.0, 35.6),
               (-16.0, 35.7), (-18.0, 36.0), (-20.0, 36.2), (-22.0, 36.5), (-24.0, 36.8), (-26.0, 37.8),
               (-27.8, 39.4)]),
    # the tail: its top edge, its far end and the curl under it
    ('dark', [(-0.6, 20.0), (-2.0, 19.5), (-4.7, 19.0), (-7.2, 18.1), (-10.0, 17.3), (-12.0, 16.7),
              (-14.0, 16.4), (-18.0, 16.4), (-20.0, 16.6), (-22.0, 17.4), (-24.0, 18.5), (-25.5, 20.0),
              (-26.6, 21.4), (-27.3, 23.0), (-27.8, 25.0), (-28.1, 27.0), (-28.2, 29.0), (-28.2, 37.0),
              (-28.0, 40.0), (-27.6, 42.5), (-27.0, 44.6), (-26.0, 46.0), (-24.5, 46.8), (-22.0, 46.9),
              (-20.2, 46.4), (-19.0, 45.4), (-18.5, 44.0), (-18.5, 42.0), (-18.5, 40.0), (-18.6, 38.6)]),
    ('light', [(-24.0, 21.6), (-22.6, 20.0), (-20.8, 18.8), (-18.0, 18.5), (-14.0, 18.5), (-11.5, 18.8),
               (-8.6, 19.9), (-6.0, 20.5), (-4.0, 20.9)]),
]
# the band's straight lines between the two ends: (kind, y, where it starts)
RIBBON_BAND = [('dark', 1.15, 4.5), ('light', 3.5, 8.0), ('light', 24.5, 7.0), ('dark', 26.7, 7.0)]
# the shadow inside the band's lower corner, where it turns under
RIBBON_SHADE = [(4.5, 27.3), (2.0, 28.5), (0.0, 29.9), (-0.6, 30.8), (0.9, 32.5), (2.2, 33.4), (3.8, 34.1),
                (5.0, 34.2), (4.6, 31.5)]
RIBBON = {'w_dark': 1.2, 'w_light': 0.9, 'dx': 0.0, 'dy': 0.0}
# inside the band, between its rolled edges: where the title goes
RIBBON_INSIDE = (1.0, 4.4, 23.6)    # (in from each side, top, bottom)


def ribbon_svg(x, y, width, P, dark, light, shade, gid=None, band=True):
    """The title ribbon with its band's outer top-left corner at (x, y) and
    'width' from there to the outer top-right one; the band stretches, the ends
    keep their shape.  band=False leaves out the band's straight lines."""
    def flip(pts):
        return [(width - px, py) for px, py in pts]
    by = {'dark': [], 'light': []}
    for kind, pts in RIBBON_END:
        by[kind] += [smooth(pts), smooth(flip(pts))]
    for kind, yy, x0 in RIBBON_BAND if band else []:
        by[kind].append(f'M{_f(x0)} {_f(yy)}H{_f(width - x0)}')
    w = {'dark': P['w_dark'], 'light': P['w_light']}
    col = {'dark': dark, 'light': light}
    shades = ''.join(f'<polygon points="{_pts(p)}" fill="{shade}"/>' for p in (RIBBON_SHADE, flip(RIBBON_SHADE)))
    paths = ''.join(f'<path fill="none" stroke="{col[k]}" stroke-width="{_f(w[k])}" stroke-linecap="round" '
                    f'stroke-linejoin="round" d="{"".join(d)}"/>' for k, d in (('light', by['light']),
                                                                              ('dark', by['dark'])))
    ident = f' id="{gid}"' if gid else ''
    return f'<g{ident} transform="translate({_f(x)} {_f(y)})">{shades}{paths}</g>'


# ---------------------------------------------------------------------------
# Exit arrow.
# ---------------------------------------------------------------------------

# One head for every arrow, in units of the map's pixels, pointing along +x
# with its tip at the origin: 'head' from the tip to the middle of its back,
# 'half' across from the axis to either back corner, and 'barb' how far those
# corners sweep back past the middle.  The shaft runs from the tail to the
# head, 'w_shaft' wide.  Measured on 39 maps' arrows, which agree within a fifth
# of a pixel: the game draws one arrow everywhere (see fit_arrow_shape).
ARROW = {'head': 8.06, 'half': 2.93, 'barb': 1.18, 'w_shaft': 1.92, 'od': 0.477}


def arrow_head(P, hid='arrow-head'):
    """The head as one shape, for <defs>: every arrow on a map uses it."""
    L, h, b = P['head'], P['half'], P['barb']
    return (f'<path id="{hid}" d="M0 0L{_f(-L - b)} {_f(-h)}L{_f(-L)} 0L{_f(-L - b)} {_f(h)}Z"/>')


def arrow_svg(tip, tail, P, colour, hid='arrow-head'):
    """An arrow from 'tail' to 'tip' in one colour: the shared head, turned and
    placed at the tip, and a straight shaft back to the tail."""
    tip, tail = np.asarray(tip, float), np.asarray(tail, float)
    d = tip - tail
    length = float(np.hypot(*d))
    deg = math.degrees(math.atan2(d[1], d[0]))
    shaft = ''
    if length > P['head']:
        shaft = (f'<path d="M{_f(-length)} 0H{_f(-P["head"])}" fill="none" stroke="{colour}" '
                 f'stroke-width="{_f(P["w_shaft"])}" stroke-linecap="round"/>')
    return (f'<g transform="translate({_f(tip[0])} {_f(tip[1])}) rotate({_f(deg)})" fill="{colour}">'
            f'<use href="#{hid}"/>{shaft}</g>')
