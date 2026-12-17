"""Standard parts every map shares, drawn from plain geometry rather than
traced: the compass (circles and triangles), the title ribbon (one end
piece, mirrored, with a middle that stretches to the title's width), the
arrow that points off the map at an exit (one head, on a shaft of any length),
the leader from a label to what it names (one stroke, wherever it runs)
and the shop and guild icons (one tile, one glyph per mark, placed wherever
that mark is painted).

Each is a function from its measurements to SVG.  The measurements are fitted
to the game's own maps by build.py ('base' for the compass, ribbon and arrow,
'icons' for the icons), so the parts sit where the game draws them, at the
same weight."""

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


# ---------------------------------------------------------------------------
# Leader.
# ---------------------------------------------------------------------------

# The line from a label to what it names: one to three straight strokes.  The
# game draws every leader alike, a brown line a pixel wide: across 51 leaders
# on 17 maps the ink across the stroke, where it crosses bare paper, is
# (0.283, 0.415, 0.554) OD x px per channel, half of them within a tenth of
# that.  'colour', multiplied over the paper 'w' wide, puts that ink back at
# the map's own size (measured on the stroke as resvg draws it).
LEADER = {'w': 1.0, 'colour': '#b89b7f'}


def leader_svg(P, L=LEADER):
    """A leader through P (label end first): straight strokes with round ends
    and joins, for a group that multiplies over the paper."""
    d = 'M' + 'L'.join(f'{_f(x)} {_f(y)}' for x, y in P)
    return (f'<path fill="none" stroke="{L["colour"]}" stroke-width="{_f(L["w"])}" '
            f'stroke-linecap="round" stroke-linejoin="round" d="{d}"/>')


# ---------------------------------------------------------------------------
# Shop and guild icons.
# ---------------------------------------------------------------------------

# Every icon is a 16 x 16 px tile with a glyph on it.  The game draws four
# kinds of tile: 'shop' (cream), 'navy', 'chocobo' (navy, a paler left edge)
# and 'guild' (cream inside a 1 px red frame, so 18 x 18).  Each casts a 1 px
# gold shadow down and to the right, and has a faint bevel: a tinted left
# column and bottom row (a guild tile: a grey top row and right column inside
# the frame).  Units are map pixels, the origin the cream or navy square's
# top-left corner.  Colours measured on the game's maps (icon_lab.py measure).
ICON = {
    'cream': '#efe8d3', 'light': '#f6eed6', 'ink': '#1a2337', 'navy': '#2e3442',
    'yellow': '#f5c531', 'yellow_dark': '#a37b46', 'red': '#b5181e', 'shadow': '#c4901e',
    'shop_left': '#f1e9d5', 'shop_bottom': '#e5dbc8',
    'navy_left': '#343846', 'navy_bottom': '#2d3142',
    'chocobo_left': '#575a5b', 'chocobo_bottom': '#3a3d43',
    'guild_top': '#efedc9', 'guild_right': '#e7e1cd',
}

# The extent each kind of icon covers, shadow included (x0, y0, x1, y1, inclusive).
ICON_GRID = {'shop': (0, 0, 16, 16), 'navy': (0, 0, 16, 16), 'chocobo': (0, 0, 16, 16), 'guild': (-1, -1, 17, 17)}

# Where icon_lab.py measures each colour (x0, y0, x1, y1, exclusive).
ICON_PARTS = {
    'shop': {'cream': (2, 1, 14, 3), 'shop_left': (0, 2, 1, 14), 'shop_bottom': (2, 15, 14, 16),
             'shadow': (16, 2, 17, 15)},
    'navy': {'navy': (2, 1, 14, 3), 'navy_left': (0, 2, 1, 14), 'navy_bottom': (2, 15, 14, 16),
             'shadow': (16, 2, 17, 15)},
    'chocobo': {'navy': (2, 1, 14, 2), 'chocobo_left': (0, 2, 1, 14), 'chocobo_bottom': (2, 15, 14, 16),
                'shadow': (16, 2, 17, 15)},
    'guild': {'cream': (2, 1, 14, 3), 'red': (-1, -1, 17, 0), 'guild_top': (1, 0, 14, 1),
              'guild_right': (15, 2, 16, 14), 'shadow': (17, 2, 18, 15)},
}


def icon_tile(style, P):
    """The tile without its glyph: shadow, square, bevel (and a guild's frame)."""
    r = lambda x, y, w, h, c: f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{P[c]}"/>'
    if style == 'guild':
        return (r(0, 0, 18, 18, 'shadow') + r(-1, -1, 18, 18, 'red') + r(0, 0, 16, 16, 'cream')
                + r(0, 0, 16, 1, 'guild_top') + r(15, 0, 1, 16, 'guild_right'))
    fill = 'cream' if style == 'shop' else 'navy'
    return (r(1, 1, 16, 16, 'shadow') + r(0, 0, 16, 16, fill)
            + r(0, 0, 1, 16, style + '_left') + r(0, 15, 16, 1, style + '_bottom'))


def _mix(a, b, t):
    a, b = (np.array([int(h.lstrip('#')[i:i + 2], 16) for i in (0, 2, 4)], float) for h in (a, b))
    return '#%02x%02x%02x' % tuple(int(round(v)) for v in a + (b - a) * t)


def paint(svg, style, P):
    """A glyph's SVG with its colour names filled in.  A glyph names colours,
    never writes them: @ink (the darkest navy), @light (a navy tile's pale
    glyph), @cream (the tile), @navy, @yellow, @yellow_dark, @red, and
    @g1 .. @g9: greys from ink (1) to light (9)."""
    import re
    def col(m):
        k = m.group(1)
        if k[0] == 'g' and k[1:].isdigit():
            return _mix(P['ink'], P['light'], int(k[1:]) / 10)
        return P[k]
    return re.sub(r'@(\w+)', col, svg)


# The glyphs, drawn on the game's own icons with icon_lab.py.  (style, SVG)
GLYPHS = {
    # shop: cream tile, navy glyph
    'goblet': ('shop',
               ('<g id="goblet-half" fill="@ink">'
                '<path d="M8,1.4 H5.2 Q4.1,1.48 4.25,2.5 V5.6 Q4.2,6.9 4.88,8.4 L7,8.9 H8 Z"/>'
                '<path d="M4.1,6.39 C2.6,6.15 2.58,6.67 3.85,8.1 C3.9,9.26 5.53,10.25 7.2,10.6" fill="none" stroke="@ink" stroke-width="1" stroke-linecap="round"/>'
                '<path d="M8,8.5 H7 V10.2 Q5.6,10.72 5.36,11.39 Q6.4,11.76 6.47,12.62 Q6.3,13.2 5.46,13.5 Q4,13.8 4.38,14.2 V14.6 H8 Z"/>'
                '</g>'
                '<use href="#goblet-half" transform="translate(16 0) scale(-1 1)"/>')),
    'sword': ('shop',
               ('<g stroke="@ink" fill="none">'
                '<line x1="13.2" y1="2.8" x2="5.9" y2="10.35" stroke-width="2.4"/>'
                '<line x1="4.35" y1="9.1" x2="6.94" y2="11.8" stroke-width="1.76"/>'
                '<line x1="5.75" y1="10.5" x2="2.27" y2="13.68" stroke-width="1.12"/>'
                '</g>'
                '<polygon fill="@ink" points="14.5,1.5 14.05,3.65 12.35,1.95"/>')),
    'tunic': ('shop',
               ('<g id="tunic-half">'
                '<polygon fill="@ink" points="8.2,2.62 6.92,2.7 6.09,1.73 5.53,2.1 3.45,3.15 2.76,3.4 1.1,5.7 2.33,6.9 5.09,6.1 5.09,5.9 5.1,10.8 4.7,11.8 4.7,14.35 8.24,14.35"/>'
                '<rect x="5.1" y="8.95" width="3.4" height="0.4" fill="@cream"/>'
                '</g>'
                '<use href="#tunic-half" transform="translate(15.85 0) scale(-1 1)"/>')),
    'bag': ('shop',
               ('<path fill="@ink" d="M7.6,1.5 H11.8 V2.7 L10.3,3.58 V5.9 H8.7 V7.5 Q9.4,8.8 9.59,11.05 Q9.4,14.7 5.92,14.62 Q2,14.85 1.7,11.72 L2,10.53 L6.2,6.08 L7.4,3.86 Z"/>'
                '<path fill="none" stroke="@ink" stroke-width="1.3" d="M9.5,5.94 H11.6 Q13.4,6.1 13.3,8.3 T12.4,10.5"/>')),
    'lamp': ('shop',
               ('<g id="lamp-half" fill="@ink">'
                '<polygon points="8.2,1.3 7.7,1.4 7.36,2.2 7.19,3.6 6.34,4 5.91,5.3 3.16,6.2 2.04,7 2.6,7.9 8.2,7.7"/>'
                '<polygon points="8.2,11.2 3.4,11.24 3.29,13.2 5.0,13.6 5.6,14.6 8.2,14.6"/>'
                '</g>'
                '<use href="#lamp-half" transform="translate(16 0) scale(-1 1)"/>'
                '<circle cx="8" cy="11.06" r="3.65" fill="@ink"/>'
                '<ellipse cx="8" cy="10.05" rx="2.35" ry="1.8" fill="@cream"/>')),
    'cabinet': ('shop',
               ('<rect x="2.4" y="1.3" width="11.4" height="1.75" fill="@ink"/>'
                '<g fill="@g3">'
                '<rect x="3" y="2.9" width="2" height="8"/>'
                '<rect x="11.3" y="2.9" width="1.8" height="8"/>'
                '<rect x="3" y="2.9" width="10.1" height="0.7"/>'
                '<rect x="7.3" y="2.9" width="1.6" height="8"/>'
                '<rect x="6.1" y="6.7" width="4.3" height="1.7"/>'
                '</g>'
                '<rect x="2.8" y="10.3" width="10.6" height="3" fill="@ink"/>'
                '<rect x="3.9" y="12.8" width="1.1" height="1.55" fill="@ink"/>'
                '<rect x="11" y="12.8" width="1.3" height="1.55" fill="@ink"/>')),
    'scroll': ('shop',
               ('<path fill="@ink" d="M7.2,1.7 Q7.8,1 8.59,1.45 L14.4,6.75 Q15,7.8 14.66,8.62 L8.8,14.46 Q8.2,14.88 7.41,14.45 L1.8,10.3 Q1.2,8.8 2.1,8.5 Z"/>'
                '<path d="M6,4.54 Q10.4,6.6 14.3,8.68" fill="none" stroke="@g4" stroke-width="0.85" stroke-linecap="round"/>'
                '<ellipse cx="13.5" cy="7.5" rx="0.55" ry="0.72" fill="@g6"/>'
                '<g stroke="@g4" stroke-width="1.25" stroke-linecap="round" fill="none">'
                '<path d="M4,8 Q5.8,7.88 7.7,8.2"/>'
                '<path d="M4.2,9.2 Q5.4,9.15 6.56,9.9"/>'
                '</g>'
                '<circle cx="8.96" cy="10.64" r="1.02" fill="@g6"/>')),
    'gem': ('shop',
               ('<path fill="@ink" d="M5.65,3 H10.7 Q11.8,2.8 12.46,3.7 L13.4,4.9 Q13.85,5.4 13.93,6 V8.3 Q13.85,8.8 13.55,9.51 L8.6,13.7 Q8,14.16 7.1,13.78 L2.3,9.5 Q1.8,8.8 1.8,8.3 V6 Q1.8,5.4 2.31,4.9 L3.3,3.99 Q4.2,3 5.65,3 Z"/>'
                '<path d="M10.6,5.89 H5.4 Q3.7,5.7 3.1,6.75 Q3.7,8.1 5.4,8.1 H10.6" fill="none" stroke="@g5" stroke-width="1.25" stroke-linecap="round"/>')),
    'guitar': ('shop',
               ('<g transform="translate(7.9 7.9) rotate(45.49)" fill="@ink">'
                '<circle cx="0.23" cy="3.28" r="3.2"/>'
                '<circle cx="0.26" cy="5.34" r="3.2"/>'
                '<rect x="-0.7" y="-7" width="1.4" height="8"/>'
                '<rect x="-1.15" y="-9.57" width="2.15" height="3.42" rx="0.3"/>'
                '<circle cx="0.3" cy="3.46" r="1.25" fill="@cream"/>'
                '<rect x="-1.04" y="5.97" width="2.3" height="0.5" fill="@cream"/>'
                '</g>')),
    'wizardhat': ('shop',
               ('<path fill="@ink" d="M13.1,2.1 C11.2,2.6 9.6,3.4 8.2,4.5 C6.6,6 5.1,7.6 4.75,9.2 C4.6,10.3 4.2,10.9 3.55,11.3 C2.8,11.7 2.1,12.3 2.1,13.5 C3.6,12.6 5.4,12.21 8.11,12.21 C10.6,12.21 12.6,12.5 14.86,13.1 C13.6,11.78 13.05,11.3 12.2,10.5 C11.5,9.5 11.12,8.3 11.2,6.6 C11.3,4.9 12.12,3.4 13.1,2.1 Z"/>'
                '<line x1="14.5" y1="6.9" x2="11.7" y2="9.1" stroke="@ink" stroke-width="1.5" stroke-linecap="round"/>')),
    'jug': ('shop',
               ('<path fill="@ink" d="M4.1,3.6 L10.2,3.6 L10.2,8 Q11.4,8.6 11.4,10.5 L11.4,13.4 Q11.4,14.4 10.4,14.4 L3.9,14.4 Q2.9,14.4 2.9,13.4 L2.9,10 Q2.9,8.5 4.4,8 Z"/>'
                '<rect fill="@cream" x="5.2" y="10.6" width="4.7" height="1.8"/>'
                '<circle cx="11.4" cy="2.1" r="1.1" fill="none" stroke="@ink" stroke-width="0.9"/>'
                '<line x1="9.6" y1="3.8" x2="11" y2="2.6" stroke="@ink" stroke-width="1"/>')),
    # navy tile, pale glyph
    'keys': ('navy',
               ('<ellipse fill="@g8" cx="7.86" cy="3.77" rx="3.12" ry="2.77"/>'
                '<ellipse fill="@ink" cx="7.94" cy="3.81" rx="1.73" ry="1.32"/>'
                '<g fill="@light">'
                '<circle cx="6.75" cy="6.2" r="1.3"/>'
                '<circle cx="7.95" cy="5.75" r="1.3"/>'
                '<circle cx="9.11" cy="6.2" r="1.3"/>'
                '</g>'
                '<g stroke="@light" stroke-width="1.54" stroke-linecap="round" fill="none">'
                '<line x1="5.6" y1="7.4" x2="2.8" y2="13.2"/>'
                '<line x1="10.15" y1="8.04" x2="13" y2="13.2"/>'
                '</g>'
                '<rect fill="@g7" x="7.05" y="7" width="1.8" height="7.4" rx="0.14"/>'
                '<rect fill="@light" x="8.3" y="10.95" width="0.82" height="0.7"/>'
                '<rect fill="@light" x="8.11" y="13.16" width="1.27" height="1.23"/>')),
    'gavel': ('navy',
               ('<line x1="7.26" y1="3.08" x2="4.8" y2="5.72" stroke="@light" stroke-width="4.1" stroke-linecap="round"/>'
                '<line x1="7.15" y1="5.5" x2="14.71" y2="12.2" stroke="@light" stroke-width="1.34"/>'
                '<rect fill="@g6" x="2.36" y="10.66" width="5.2" height="4"/>'
                '<rect fill="@light" x="1.6" y="12.6" width="6.54" height="1.56"/>'
                '<rect fill="@light" x="2.75" y="10" width="4.15" height="0.85"/>')),
    'caduceus': ('navy',
               ('<g fill="@g3">'
                '<polygon points="3.11,2 8.19,1.05 8.76,4.96 5.89,6.1 3.12,3.96"/>'
                '<polygon points="9.94,2.2 12.53,2 13.7,3.9 12,5.5 8.96,5.38"/>'
                '<rect x="6" y="5.2" width="3.15" height="8.4"/>'
                '</g>'
                '<g fill="@light">'
                '<polygon points="1.41,3.75 5.66,4.1 4.5,5.4 1.3,6.5"/>'
                '<polygon points="10,4.7 14,3.3 13.79,5.65 9.25,5.7"/>'
                '<rect x="6.9" y="5.38" width="1.3" height="9.24"/>'
                '<circle cx="7.49" cy="2.79" r="1.15"/>'
                '</g>')),
    'anchor': ('navy',
               ('<g stroke="@light" fill="none">'
                '<line x1="8.23" y1="4.14" x2="8.15" y2="13.04" stroke-width="2.1"/>'
                '<line x1="4.62" y1="5.31" x2="11.9" y2="5.31" stroke-width="1.1"/>'
                '<path d="M2.8 10 A5.8 5.2 0.07 0 0 13.8 10" stroke-width="1.9"/>'
                '<circle cx="8.15" cy="3.04" r="1.18" stroke-width="1"/>'
                '</g>')),
    # chocobo: navy tile, yellow bird
    'chocobo': ('chocobo',
               ('<g fill="@yellow">'
                '<path d="M10.1,1.36 C11.6,0.9 13.6,1.23 14.2,2.6 C15,3.56 14.95,5 14.2,6 L12.3,6.1 C11.9,4.9 11.47,3.6 10.53,2.6 Z"/>'
                '<path d="M2.2,3.59 C2.9,2.3 4.05,1.46 4.95,1.26 C5.9,1.54 6.64,2.6 6.9,4.12 L6.8,6.56 L4.4,5.25 C3.4,5.51 2.15,5.7 1.55,5 C1.6,4.4 1.8,3.9 2.31,3.4 Z"/>'
                '<path d="M4.6,6.3 C7,5.35 10.5,5.2 13.05,5 C13.9,5.6 14,6.4 13.78,7.12 L14.9,7.36 L14.1,8.19 C13.9,8.54 13.4,9.4 12.45,9.7 C10.6,10.3 8.4,10.46 6.75,10.4 C5,9.9 3.9,9.2 3.73,8 C3.8,7.2 4.1,6.5 4.75,6 Z"/>'
                '<path d="M10.4,9.56 L12.9,9.68 C12.7,11.03 12.4,11.8 11.62,12.6 L11.6,13.9 L7.4,13.9 C8.2,12.9 8.9,12.4 10.18,11.88 C10,11.1 10.6,10.4 10.4,9.6 Z"/>'
                '</g>'
                '<g fill="@yellow_dark">'
                '<rect x="5.38" y="13.35" width="4" height="1.62" rx="0.45"/>'
                '<rect x="9.68" y="13.65" width="3.45" height="1.4" rx="0.6"/>'
                '</g>'
                '<circle fill="@ink" cx="4.24" cy="4.1" r="0.26"/>')),
    # guild: red frame, cream tile, navy glyph
    'hide': ('guild',
               ('<g id="hide-half" fill="@ink">'
                '<polygon points="7.74,2.29 8.89,2.29 9.31,2.91 9.89,3.66 10.29,3.89 11.83,3.89 12,3.43 13.2,2.86 14,2.86 14.29,3.6 14,4.23 12.8,5.09 12.31,5.43 12.31,11.03 12.69,11.89 13.26,12.57 14,13.26 14,14 12.57,14 11.77,13.14 9.09,13.14 9.09,13.71 7.74,13.71"/>'
                '</g>'
                '<use href="#hide-half" transform="translate(16.17 0) scale(-1 1)"/>'
                '<ellipse cx="6.86" cy="6" rx="0.51" ry="0.29" fill="@cream"/>'
                '<ellipse cx="10.86" cy="6" rx="0.46" ry="0.29" fill="@cream"/>'
                '<ellipse cx="9.43" cy="7.43" rx="0.29" ry="0.57" fill="@cream"/>'
                '<ellipse cx="5.71" cy="8.86" rx="0.46" ry="0.29" fill="@cream"/>'
                '<ellipse cx="10" cy="9.71" rx="0.63" ry="0.29" fill="@cream"/>'
                '<ellipse cx="7.43" cy="11.14" rx="0.51" ry="0.29" fill="@cream"/>'
                '<ellipse cx="10.86" cy="11.71" rx="0.51" ry="0.29" fill="@cream"/>')),
    'axe': ('guild',
               ('<polygon fill="@ink" points="1.37,3.26 4,3.26 5.14,1.71 7.89,1.71 8.8,2.4 9.09,2.63 9.09,5.43 7.09,5.66 6.23,6.4 5.49,7.43 5.14,8.69 4.8,9.6 4.17,8.74 1.37,4.34"/>'
                '<line x1="7.21" y1="3.92" x2="14.39" y2="14.66" stroke="@ink" stroke-width="1.56"/>'
                '<polygon fill="@cream" points="6.29,4.57 6.86,4.57 6.86,5.37 6.29,5.09"/>')),
    'anvil': ('guild',
               ('<polygon fill="@ink" points="1.37,4.8 14.6,4.8 14.6,8.7 3.69,8.7 1.37,6.4"/>'
                '<rect fill="@g5" x="5.03" y="8.57" width="8.9" height="0.9"/>'
                '<polygon fill="@ink" points="5.8,9.71 12.95,9.71 13.89,10.63 14.46,11.4 14.6,11.9 14.6,12.65 11.7,12.65 11.7,11.9 7.3,11.9 7.3,12.65 3.9,12.65 3.9,11.86 4.6,11.14 5.2,10.57"/>'
                '<rect fill="@cream" x="4.62" y="5.83" width="0.3" height="2.9"/>')),
    'flask': ('guild',
               ('<g transform="translate(-0.2 0)">'
                '<polygon fill="@ink" points="6.84,1.45 9.16,1.45 9.16,6.4 12.0,13.14 12.0,15.0 4.0,15.0 4.0,13.14 6.84,6.4"/>'
                '<rect fill="@ink" x="6.29" y="3.43" width="3.42" height="0.65"/>'
                '<rect fill="@g5" x="6.84" y="2.86" width="2.32" height="0.57"/>'
                '<rect fill="@cream" x="6.46" y="10.4" width="3.08" height="1.1"/>'
                '</g>')),
    'ring': ('guild',
               ('<g transform="rotate(-45.15 8.3 8.7)">'
                '<ellipse cx="8.82" cy="8.03" rx="7.47" ry="4.24" fill="@ink"/>'
                '<ellipse cx="8.72" cy="9.48" rx="5.62" ry="1.5" fill="@cream"/>'
                '<g stroke="@cream" stroke-width="1.1" stroke-linecap="round">'
                '<line x1="4.7" y1="6" x2="6.2" y2="6"/>'
                '<line x1="9" y1="5.8" x2="9.2" y2="5.8"/>'
                '<line x1="12" y1="5.9" x2="13.4" y2="5.9"/>'
                '</g>'
                '</g>')),
    'loaf': ('guild',
               '<path fill="@ink" d="M1.71,8.86 C1.71,7.31 2.29,6.29 4.00,5.71 L4.80,5.71 L5.14,7.31 L5.71,7.31 L5.37,5.14 L8.23,5.14 L8.74,6.86 L9.31,6.86 L8.86,4.57 L10.74,4.69 L11.43,5.14 L11.43,7.03 L12.00,7.03 L12.00,5.31 L13.14,5.83 C13.94,6.29 14.29,7.43 14.29,8.86 A6.29 3.54 0 0 1 1.71,8.86 Z"/>'),
    'fish': ('guild',
               ('<path fill="@ink" d="M2.3,1.05 C5,1.9 9.45,3.7 10.6,5.7 L11.7,8.5 C12.6,8.2 12.5,9.65 12.2,11 L15.8,12.86 L14.4,13.5 L13.5,14.14 L12.5,15 C10.5,11.96 8.5,12.1 7.2,10.9 C5.6,9.2 3.8,8.1 3.27,7.3 C3.6,5.45 1.6,3.9 1.4,2.14 Z"/>'
                '<line x1="5.92" y1="4.67" x2="3.45" y2="5.45" stroke="@g6" stroke-width="1.2"/>')),
    'spool': ('guild',
               ('<line x1="2.96" y1="1.82" x2="14.53" y2="14.16" stroke="@ink" stroke-width="1.1" stroke-linecap="round"/>'
                '<ellipse cx="8.73" cy="7.2" rx="5.01" ry="2.9" transform="rotate(45 8.2 7.2)" fill="@ink"/>'
                '<path d="M2.6,13.14 C2.4,11.6 3.27,10.3 4.47,10.2 C5.7,10.25 6.45,11.2 7.3,12.1 C8.2,12.38 9.5,12.06 9.86,11.34" fill="none" stroke="@g4" stroke-width="1.5" stroke-linecap="round"/>')),
    'skull': ('guild',
               ('<g transform="translate(0 -0.2)">'
                '<g id="skull-half" fill="@ink">'
                '<polygon points="6.86,4.11 6.63,3.77 6.00,3.37 4.57,3.37 3.71,3.66 2.86,4.00 2.40,4.51 1.83,5.09 1.71,5.43 1.26,6.40 1.26,7.14 2.06,6.80 2.40,6.06 3.43,5.94 4.00,5.66 5.71,5.66 5.71,4.57"/>'
                '<polygon points="8.00,3.94 6.86,3.94 6.46,4.57 6.29,5.71 5.71,6.29 5.03,6.86 5.03,9.14 6.40,9.14 6.40,10.29 5.14,10.29 5.26,11.14 5.71,11.66 5.71,12.97 6.86,12.97 6.80,14.29 7.49,14.29 7.49,12.97 8.00,12.97"/>'
                '</g>'
                '<use href="#skull-half" transform="translate(16 0) scale(-1 1)"/>'
                '</g>')),
    'wheel': ('guild',
               ('<g stroke="@ink" fill="none">'
                '<circle cx="8.2" cy="7.85" r="6.4" stroke-width="1.3"/>'
                '<line x1="8.2" y1="1.2" x2="8.2" y2="14.5" stroke-width="1.5"/>'
                '<line x1="2.2" y1="7.85" x2="14.2" y2="7.85" stroke-width="1.6"/>'
                '<line x1="3.9" y1="3.55" x2="12.5" y2="12.15" stroke-width="1.15"/>'
                '<line x1="12.5" y1="3.55" x2="3.9" y2="12.15" stroke-width="1.15"/>'
                '</g>'
                '<circle cx="8.2" cy="7.85" r="1.8" fill="@ink"/>'
                '<circle cx="8.2" cy="7.85" r="1.0" fill="@g8"/>')),
    'shovel': ('guild',
               ('<polygon fill="@ink" points="3.6,7.3 5.4,9.2 7.6,9.0 7.7,13.2 6.7,14.7 2.5,14.9 2.2,8.6"/>'
                '<line x1="7.35" y1="9.15" x2="12.3" y2="4.2" stroke="@ink" stroke-width="1.1"/>'
                '<line x1="12.2" y1="5.9" x2="12.2" y2="2.4" stroke="@ink" stroke-width="1.1"/>'
                '<polyline fill="none" stroke="@yellow_dark" stroke-width="1.2" points="12.2,0.7 12.3,2.5 14.3,3.8 15.1,5.5"/>'
                '<line x1="13.1" y1="5.4" x2="16" y2="5.4" stroke="@yellow_dark" stroke-width="1.1"/>')),
    'pick': ('guild',
               ('<path fill="@ink" d="M0.7,9.0 Q3.6,1.9 10.6,2.4 Q6.8,7.4 0.7,9.0 Z"/>'
                '<line x1="8.2" y1="6.8" x2="16" y2="14.6" stroke="@ink" stroke-width="1.7"/>')),
    'tophat': ('guild',
               ('<rect fill="@navy" x="3.6" y="0.3" width="8.8" height="10" rx="1.4"/>'
                '<rect fill="@navy" x="-0.1" y="9" width="16.2" height="5.4" rx="2.7"/>'
                '<rect fill="@g8" x="4.6" y="10.8" width="6.9" height="1.2" rx="0.3"/>')),
    'cocoon': ('guild',
               ('<rect fill="@navy" x="7.8" y="2" width="2.8" height="4" rx="1.2"/>'
                '<rect fill="@navy" x="5" y="4.3" width="8" height="9.3" rx="3.4"/>'
                '<rect fill="@navy" x="8.6" y="13" width="1.8" height="1.9" rx="0.7"/>'
                '<rect fill="@cream" x="6.2" y="7" width="1.9" height="1.8" rx="0.3"/>'
                '<rect fill="@cream" x="10" y="7" width="2" height="1.7" rx="0.3"/>'
                '<rect fill="@cream" x="8" y="9.1" width="2" height="1.4" rx="0.3"/>'
                '<rect fill="@cream" x="6" y="11" width="2" height="1" rx="0.3"/>'
                '<rect fill="@cream" x="10" y="11" width="2" height="1" rx="0.3"/>'
                '<rect fill="@cream" x="8" y="4.8" width="1" height="1" rx="0.2"/>')),
    'book': ('guild',
               ('<path fill="@navy" d="M6.6,4 H11.9 Q13,4 13,5.1 V14 H6.6 Q5,14 5,12.4 V5.6 Q5,4 6.6,4 Z"/>'
                '<rect fill="@cream" x="7" y="5" width="5" height="1.75" rx="0.2"/>'
                '<rect fill="@g5" x="7" y="11" width="5" height="1.9" rx="0.2"/>')),
}
ICONS = [(name, st) for name, (st, _) in GLYPHS.items()]
ICON_STYLE = {name: st for name, st in ICONS}


def icon_inner(name, P):
    st, svg = GLYPHS[name]
    return icon_tile(st, P) + paint(svg, st, P)


def icon_defs(P, names=None):
    """Each icon once, as a <symbol> spanning its tile and shadow."""
    out = []
    for name in names or GLYPHS:
        x0, y0, x1, y1 = ICON_GRID[GLYPHS[name][0]]
        out.append(f'<symbol id="icon-{name}" viewBox="{x0} {y0} {x1 - x0 + 1} {y1 - y0 + 1}">'
                   f'{icon_inner(name, P)}</symbol>')
    return ''.join(out)


def icon_use(name, x, y, scale=1.0):
    """The icon with its tile's top-left corner at (x, y), 'scale' map px a unit."""
    x0, y0, x1, y1 = ICON_GRID[GLYPHS[name][0]]
    return (f'<use href="#icon-{name}" x="{_f(x + x0 * scale)}" y="{_f(y + y0 * scale)}" '
            f'width="{_f((x1 - x0 + 1) * scale)}" height="{_f((y1 - y0 + 1) * scale)}"/>')
