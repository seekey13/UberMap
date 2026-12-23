"""UberMap - a world map patched together from the zone maps.

Every zone's coordinates are its own, in yalms, so each zone's maps already
fit together; between zones, the zone lines say where they meet.  A zone line
from A into B sets the player down at a spot in B, and the line back sets them
down at a spot in A: both spots are just inside the border the two zones
share, so laid out right, those two spots are next to each other.  Each zone
gets one offset (no turn, no scale: north is up and a yalm is a yalm in every
zone) and a least-squares fit over every such pair of spots finds them.
Every zone line is taken as a way the player really walked, so every pair is
pulled together; up to TOL yalms apart costs nothing (the spots are a few
yalms in from the border, either side of it), and past that the fit shares
what doesn't close round a loop of zones among the lines of the loop rather
than letting one line give.

Only open world and city zones are drawn.  Dungeons join in the fit with a
token weight, so they only place what they are the one way to (Ranguemont
Pass, Kuftal Tunnel...), and are left off the picture.  (Keeping zones from
overlapping was tried as a second term in the fit; it pulled the zone lines
apart without clearing the overlaps, most of which are a town inside its
field's mesh.)  Regions no zone line
reaches (Aht Urhgan, Elshimo, Tavnazia, Adoulin) are put where the world map
in lib/points.lua has them, at the scale the main continent fits it at.

Each map is cut to its zone's walkable ground and a margin round it: the
collision mesh (tools/vector/mesh.py) flooded from where the server puts
people (walk.py), so the land past a zone line or an invisible wall is left
off.  Where two zones' cuts meet, the pixel goes to the zone it is deeper
inside.  tools/world/check.py checks that every map's art is at the scale and
place its mesh is.

Run from the addon's folder with the vector pipeline's Python (numpy, scipy,
opencv, pillow):
    python -I tools/world/patchwork.py [--scale 0.4] [--server dir] [--dll file]

Writes tools/world/build/: world.png (the patchwork, see-through where no map
is), world_preview.jpg, world_labels.jpg (zone names and the zone lines'
pairs drawn on) and placements.json (each zone's offset and each sheet's
place, in yalms).
"""

import argparse
import collections
import csv
import heapq
import json
import math
import os
import re
import sys

import numpy as np
import cv2
from PIL import Image, ImageDraw, ImageFont
from scipy.optimize import least_squares
from scipy.sparse import lil_matrix

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ADDON, 'tools', 'vector'))

import gamedata as gd  # noqa: E402
import mesh  # noqa: E402
import walk  # noqa: E402

Image.MAX_IMAGE_PIXELS = None

# Zones the picture leaves out though the server calls them a city or open
# ground: boats and airships, arenas, Abyssea's copies, Escha, the Mog Garden
# and other rooms, the sky, and the past ([S]), which would sit on the present.
EXCLUDE = {
    0, 1, 3, 32, 33, 43, 44, 46, 47, 58, 59, 70, 71, 130, 189, 199, 214, 219,
    223, 224, 225, 226, 227, 228, 251, 280, 284, 285, 288, 289,
    15, 45, 132, 215, 216, 217, 218, 253, 254, 255,    # Abyssea
    136, 137, *range(80, 99),                          # the past
}

# How far a pair of arrival spots may sit apart at no cost, in yalms.
TOL = 30.0
# Where a city's cut and an open zone's overlap, the city counts as this
# many yalms deeper inside: an open zone's mesh often carries a stand-in of
# the town beside it (Selbina in Valkurm), and the city's map is the one
# that draws that ground.
CITY_FIRST = 40.0
# A zone line through a dungeon counts this much of one between drawn zones.
DUNGEON_WEIGHT = 0.05
# Spots of one zone line pair further apart than this, once the pair's offset
# is fitted, are left unmatched (several lines into the same zone).
MATCH = 120.0
# How far past its walkable ground a map is drawn, in yalms.
MARGIN = 60.0
# Walkable ground further than this from every spot the server puts someone
# on is left out, in yalms: where the collision runs on past an invisible
# wall (a desert, open sea floor) nothing else stops the flood.
REACH = 120.0
# The coarse grid the cuts are worked out on, in yalms a cell.
CELL = 4.0


def norm(name):
    return re.sub(r'[^a-z0-9]', '', name.lower())


# ---------------------------------------------------------------------------
# Data.
# ---------------------------------------------------------------------------

def load(opt):
    d = {}
    d['table'] = gd.map_table(open(opt.dll, 'rb').read())
    d['settings'] = gd.zone_settings(open(os.path.join(opt.server, 'sql', 'zone_settings.sql'), encoding='utf8').read())
    d['lines'] = gd.zonelines(open(os.path.join(opt.server, 'sql', 'zonelines.sql'), encoding='utf8').read())
    d['points'] = world_points(open(os.path.join(ADDON, 'lib', 'points.lua'), encoding='utf8').read())
    d['approved'] = set()
    idx = os.path.join(opt.archive, 'index.csv')
    if os.path.exists(idx):
        with open(idx, encoding='utf8') as fh:
            for row in csv.DictReader(fh):
                if row.get('review') == 'approved':
                    d['approved'].add(row['key'])
    return d


def drawn_zones(d):
    """The zones the picture draws: the server's cities and open ground, less
    EXCLUDE, that the map table has a map of."""
    return {z for z, (t, n) in d['settings'].items()
            if t & (gd.CITY | gd.OUTDOORS) and z not in EXCLUDE and z in d['table']}


def world_points(text):
    """{ norm(label): (x, y) } of the present world map's zone points."""
    out = {}
    for m in re.finditer(r'x\s*=\s*(\d+),\s*y\s*=\s*(\d+),\s*label\s*=\s*"([^"]+)"[^}]*time\s*=\s*"present"', text):
        out.setdefault(norm(m[3]), (float(m[1]), float(m[2])))
    return out


def sheet_file(key, opt, approved):
    """The best picture of map <zone>_<floor> there is: the addon's own, an
    approved upscale from the archive (grid already aligned), the game's."""
    for p, ok in ((os.path.join(ADDON, 'assets', 'zones', key + '.png'), True),
                  (os.path.join(opt.archive, 'aligned', key + '.png'), key in approved),
                  (os.path.join(opt.originals, key + '.png'), True)):
        if ok and os.path.exists(p):
            return p
    return None


# ---------------------------------------------------------------------------
# Walkable ground.
# ---------------------------------------------------------------------------

def sheet_rect(row):
    """The map's grid (16..496 of its 512 units) in the zone's x, z: x0, x1,
    z0, z1."""
    k = row['scale'] / 5.0
    xa, xb = (16 + row['ox']) / k, (496 + row['ox']) / k
    za, zb = -(496 + row['oy']) / k, -(16 + row['oy']) / k
    return xa, xb, za, zb


def walk_mask(zone, floor, row, m, seeds, cache, floor_any):
    """The map's walkable ground, 512 across on its own grid, kept in
    <cache>/<key>.npz while the mesh and the seeds are the same."""
    key = f'{zone}_{floor}'
    stamp = np.array([len(m['tris']), len(seeds), int(seeds.sum() * 1000) if len(seeds) else 0,
                      row['scale'], row['ox'], row['oy'], int(floor_any)], np.int64)
    path = os.path.join(cache, key + '.npz')
    if os.path.exists(path):
        z = np.load(path)
        if np.array_equal(z['stamp'], stamp):
            return np.unpackbits(z['mask'])[:512 * 512].reshape(512, 512).astype(bool)
    g = walk.walkable(m, row, 1, seeds, floor_any=floor_any)
    edge = np.zeros_like(g)
    edge[16:496, 16:496] = True
    g &= edge
    os.makedirs(cache, exist_ok=True)
    np.savez_compressed(path, stamp=stamp, mask=np.packbits(g))
    return g


def near(row, seeds, yalms):
    """Where on the map (512 across) lies within 'yalms' of a seed."""
    m = np.ones((512, 512), np.uint8)
    c, r = walk.map_frame(row, 1)(seeds[:, 0], seeds[:, 1])
    ok = (c >= 0) & (c < 512) & (r >= 0) & (r < 512)
    m[np.round(r[ok]).astype(int).clip(0, 511), np.round(c[ok]).astype(int).clip(0, 511)] = 0
    return cv2.distanceTransform(m, cv2.DIST_L2, 5) <= yalms * row['scale'] / 5.0


def mask_xz(s):
    """The zone x, z of every walkable cell of a sheet (n, 2)."""
    v, u = np.nonzero(s['walk'])
    row = s['row']
    k = row['scale'] / 5.0
    return np.stack([(u + 0.5 + row['ox']) / k, -(v + 0.5 + row['oy']) / k], -1)


def pick_sheets(zone, d, opt, files, cache, spots):
    """The zone's maps to draw, biggest walkable ground first.  A map whose
    ground is mostly under one already picked (a cave under the field, a
    close-up) is left out.  A map with no walkable ground found (no mesh, no
    spots on it) is drawn whole, behind its neighbours."""
    floors = d['table'].get(zone, {})
    m = mesh.zone_mesh(zone, os.path.join(cache, 'mesh'), files)
    pts = spots.get(zone, np.zeros((0, 4)))
    seeds = pts[:, [0, 2]]
    cands = []
    for floor, row in floors.items():
        key = f'{zone}_{floor}'
        path = sheet_file(key, opt, d['approved'])
        if path is None:
            continue
        g = None
        if m is not None and len(seeds):
            floor_any = not (m['map'] == floor).any() and len(floors) == 1
            g = walk_mask(zone, floor, row, m, seeds, os.path.join(cache, 'walk'), floor_any)
            g &= near(row, seeds, REACH)
            if g.sum() < 20:
                g = None
        cands.append(dict(zone=zone, floor=floor, key=key, row=row, file=path, walk=g,
                          city=bool(d['settings'][zone][0] & gd.CITY)))
    if not cands:
        return []
    cells = {}
    for c in cands:
        if c['walk'] is None:
            cells[c['key']] = set()
            continue
        xz = mask_xz(c)
        cells[c['key']] = set(map(tuple, np.floor(xz / 8.0).astype(int).tolist()))
    cands.sort(key=lambda c: -len(cells[c['key']]))
    picked, union = [], set()
    for c in cands:
        own = cells[c['key']]
        if not own:
            if not picked:
                picked.append(c)
            continue
        if len(own & union) > 0.25 * len(own):
            continue
        picked.append(c)
        union |= own
    return picked


# ---------------------------------------------------------------------------
# The fit.
# ---------------------------------------------------------------------------

def register(a, b):
    """The offset o (= T_B - T_A) that best puts the spots a (in A) onto the
    spots b (in B), a + T_A ~ b + T_B, and the pairs it matches: a translation
    found by trying every pair's own and keeping the one that matches most
    spots closest."""
    a, b = np.asarray(a), np.asarray(b)
    best = None
    for i in range(len(a)):
        for j in range(len(b)):
            o = a[i] - b[j]
            dist = np.linalg.norm(a[:, None, :] - b[None, :, :] - o, axis=2)
            cost = np.minimum(dist.min(1), MATCH).sum() + np.minimum(dist.min(0), MATCH).sum()
            if best is None or cost < best[0]:
                best = (cost, o)
    o = best[1]
    dist = np.linalg.norm(a[:, None, :] - b[None, :, :] - o, axis=2)
    pairs = []
    for i in range(len(a)):
        j = int(dist[i].argmin())
        if dist[i, j] < MATCH and int(dist[:, j].argmin()) == i:
            pairs.append((i, j))
    if pairs:
        o = np.mean([a[i] - b[j] for i, j in pairs], axis=0)
    return o, pairs


def dedupe(pts, r=2.0):
    out = []
    for p in pts:
        if all(math.hypot(p[0] - q[0], p[1] - q[1]) > r for q in out):
            out.append(p)
    return out


def edges(d, nodes):
    """Each pair of zones a zone line joins both ways, among 'nodes': (A, B,
    a spots in A, b spots in B, matched pairs, offset)."""
    arrive = collections.defaultdict(list)
    for _, fz, tz, x, z in d['lines']:
        if fz in nodes and tz in nodes and fz != tz:
            arrive[(fz, tz)].append((x, z))
    out = []
    for (fz, tz) in list(arrive):
        if fz < tz and (tz, fz) in arrive:
            a = dedupe(arrive[(tz, fz)])     # spots in fz, coming from tz
            b = dedupe(arrive[(fz, tz)])     # spots in tz, coming from fz
            o, pairs = register(a, b)
            out.append(dict(A=fz, B=tz, a=a, b=b, pairs=pairs, offset=o))
    return out


def solve(nodes, es, drawn):
    """Each node's offset T (x, z), by component.  Returns { zone: (x, z) },
    a component number for each, and each matched pair's residual."""
    adj = collections.defaultdict(list)
    for e in es:
        if e['pairs']:
            adj[e['A']].append(e)
            adj[e['B']].append(e)
    # components and a starting layout from a spanning tree that prefers
    # links between drawn zones
    comp, T = {}, {}
    order = sorted(nodes, key=lambda z: (z not in drawn, z))
    nc = 0
    for root in order:
        if root in comp:
            continue
        comp[root] = nc
        T[root] = np.zeros(2)
        heap = []
        def push(u):
            for e in adj[u]:
                v = e['B'] if e['A'] == u else e['A']
                if v not in comp:
                    cost = 0 if (u in drawn and v in drawn) else 1
                    heapq.heappush(heap, (cost, id(e), u, v, e))
        push(root)
        while heap:
            _, _, u, v, e = heapq.heappop(heap)
            if v in comp:
                continue
            comp[v] = nc
            T[v] = T[u] + (e['offset'] if e['A'] == u else -e['offset'])
            push(v)
        nc += 1
    zs = sorted(nodes)
    ix = {z: i for i, z in enumerate(zs)}
    IA, IB, PA, PB, Wt = [], [], [], [], []
    for e in es:
        w = 1.0 if (e['A'] in drawn and e['B'] in drawn) else DUNGEON_WEIGHT
        for i, j in e['pairs']:
            IA.append(ix[e['A']])
            IB.append(ix[e['B']])
            PA.append(e['a'][i])
            PB.append(e['b'][j])
            Wt.append(w)
    IA, IB = np.array(IA), np.array(IB)
    PA, PB, Wt = np.array(PA, float), np.array(PB, float), np.array(Wt)
    anchors = {}
    for z in zs:
        anchors.setdefault(comp[z], z)
    AI = np.array([ix[z] for z in anchors.values()])
    AT = np.array([T[z] for z in anchors.values()])
    x0 = np.concatenate([T[z] for z in zs])

    def resid(x):
        X = x.reshape(-1, 2)
        e = (X[IA] + PA) - (X[IB] + PB)
        n = np.maximum(np.hypot(e[:, 0], e[:, 1]), 1e-9)
        # nothing inside TOL, then straight on: the length past TOL, in the
        # pair's direction
        f = np.maximum(0.0, 1.0 - TOL / n)
        r = (Wt * f)[:, None] * e
        return np.concatenate([r.ravel(), (1e-3 * (X[AI] - AT)).ravel()])

    J = lil_matrix((2 * len(IA) + 2 * len(AI), 2 * len(zs)), dtype=int)
    for n_, (ia, ib) in enumerate(zip(IA, IB)):
        # past TOL a pair's two residuals each depend on both axes (its length)
        for k in (0, 1):
            for c in (0, 1):
                J[2 * n_ + k, 2 * ia + c] = 1
                J[2 * n_ + k, 2 * ib + c] = 1
    for n_, ia in enumerate(AI):
        for k in (0, 1):
            J[2 * len(IA) + 2 * n_ + k, 2 * ia + k] = 1
    sol = least_squares(resid, x0, jac_sparsity=J, x_scale=100.0, max_nfev=5000)
    X = sol.x.reshape(-1, 2)
    out = {z: X[ix[z]] for z in zs}
    res = []
    for e in es:
        for i, j in e['pairs']:
            v = (out[e['A']] + e['a'][i]) - (out[e['B']] + e['b'][j])
            res.append((e['A'], e['B'], float(np.hypot(*v))))
    return out, comp, res


# ---------------------------------------------------------------------------
# Laying out.
# ---------------------------------------------------------------------------

def centroid(sheets, T):
    pts = [mask_xz(s).mean(0) for s in sheets if s['walk'] is not None]
    if not pts:
        xa, xb, za, zb = sheet_rect(sheets[0]['row'])
        pts = [np.array([(xa + xb) / 2, (za + zb) / 2])]
    return np.mean(pts, 0) + T


def place_regions(drawn_sheets, T, comp, d, names):
    """Move every component but the biggest to where the world map has it.
    The biggest is fitted to its points (scale s and offset, y down), and the
    rest use the same s.  A region with no points sits west of the rest."""
    by = collections.defaultdict(list)
    for z in drawn_sheets:
        by[comp[z]].append(z)
    main = max(by, key=lambda c: len(by[c]))
    pts = d['points']

    def pairs(c):
        out = []
        for z in by[c]:
            p = pts.get(norm(names[z]))
            if p is not None:
                out.append((centroid(drawn_sheets[z], T[z]), np.array(p)))
        return out

    P = pairs(main)
    W = np.array([w for w, _ in P])
    M = np.array([m for _, m in P])
    # m_x = s*x + tx, m_y = -s*z + ty
    A = np.zeros((2 * len(P), 3))
    y = np.zeros(2 * len(P))
    A[0::2, 0], A[0::2, 1], y[0::2] = W[:, 0], 1, M[:, 0]
    A[1::2, 0], A[1::2, 2], y[1::2] = -W[:, 1], 1, M[:, 1]
    s, tx, ty = np.linalg.lstsq(A, y, rcond=None)[0]
    fit = dict(scale=float(s), tx=float(tx), ty=float(ty),
               rms=float(np.sqrt(np.mean((A @ np.array([s, tx, ty]) - y) ** 2))))
    moved = {}
    for c in by:
        if c == main:
            continue
        P = pairs(c)
        if P:
            # the offset that best lands this region's zones on their points
            want = np.mean([np.array([(m[0] - tx) / s, -(m[1] - ty) / s]) - w for w, m in P], axis=0)
        else:
            want = None
        moved[c] = want
    # a region with no points: west of everything, one after another
    allx = [centroid(drawn_sheets[z], T[z])[0] for z in by[main]]
    west = min(allx) - 4000.0
    for c, want in moved.items():
        zones_c = [z for z in T if comp.get(z) == c]
        if want is None:
            cz = np.mean([centroid(drawn_sheets[z], T[z]) for z in by[c]], axis=0)
            want = np.array([west, np.mean([centroid(drawn_sheets[z], T[z])[1] for z in by[main]])]) - cz
            west -= 6000.0
        for z in zones_c:
            T[z] = T[z] + want
    return fit, main


# ---------------------------------------------------------------------------
# Drawing.
# ---------------------------------------------------------------------------

def cuts(sheets, T, bounds):
    """Which sheet each cell of the coarse grid shows (-1 none): a sheet's
    score at a cell is how far the cell is outside its ground (yalms, minus
    how deep inside), off its grid it has none; the lowest under MARGIN wins."""
    X0, X1, Z0, Z1 = bounds
    H, W = int((Z1 - Z0) / CELL) + 1, int((X1 - X0) / CELL) + 1
    best = np.full((H, W), MARGIN, np.float32)
    lab = np.full((H, W), -1, np.int32)
    for n, s in enumerate(sheets):
        t = T[s['zone']]
        xa, xb, za, zb = sheet_rect(s['row'])
        c0, c1 = int((xa + t[0] - X0) / CELL), int((xb + t[0] - X0) / CELL) + 1
        r0, r1 = int((Z1 - (zb + t[1])) / CELL), int((Z1 - (za + t[1])) / CELL) + 1
        c0, r0, c1, r1 = max(c0, 0), max(r0, 0), min(c1, W), min(r1, H)
        if c1 <= c0 or r1 <= r0:
            continue
        g = np.zeros((r1 - r0, c1 - c0), np.uint8)
        if s['walk'] is not None:
            row = s['row']
            k = row['scale'] / 5.0
            # map units -> this window's cells
            M = np.array([[1 / (k * CELL), 0, (row['ox'] / k + t[0] - X0) / CELL - c0],
                          [0, 1 / (k * CELL), (row['oy'] / k + Z1 - t[1]) / CELL - r0]], np.float64)
            w = cv2.warpAffine(s['walk'].astype(np.float32), M, (c1 - c0, r1 - r0), flags=cv2.INTER_LINEAR)
            g = (w > 0.25).astype(np.uint8)
        if not g.any():
            # no ground known: the whole grid, but behind everything else
            score = np.full(g.shape, MARGIN * 0.9, np.float32)
        else:
            out = cv2.distanceTransform(1 - g, cv2.DIST_L2, 5) * CELL
            ins = cv2.distanceTransform(g, cv2.DIST_L2, 5) * CELL
            score = np.where(g > 0, -ins, out).astype(np.float32)
            if s.get('city'):
                score -= CITY_FIRST
        win_b, win_l = best[r0:r1, c0:c1], lab[r0:r1, c0:c1]
        take = score < win_b
        win_b[take] = score[take]
        win_l[take] = n
    return lab


def render(sheets, T, bounds, lab, r):
    X0, X1, Z0, Z1 = bounds
    H, W = int(round((Z1 - Z0) * r)), int(round((X1 - X0) * r))
    canvas = np.zeros((H, W, 4), np.uint8)
    for n, s in enumerate(sheets):
        cells = np.argwhere(lab == n)
        if not len(cells):
            continue
        t = T[s['zone']]
        row = s['row']
        k = row['scale'] / 5.0
        img = np.array(Image.open(s['file']).convert('RGBA'))
        P = img.shape[1]
        a = r * 512.0 / (P * k)
        bx = ((row['ox']) / k + t[0] - X0) * r
        by = (Z1 - t[1] + row['oy'] / k) * r
        # the window of the canvas this sheet's cut covers
        rr0, cc0 = cells.min(0)
        rr1, cc1 = cells.max(0) + 1
        y0, x0 = int(rr0 * CELL * r), int(cc0 * CELL * r)
        y1, x1 = min(int(math.ceil(rr1 * CELL * r)), H), min(int(math.ceil(cc1 * CELL * r)), W)
        M = np.array([[a, 0, bx - x0], [0, a, by - y0]], np.float64)
        interp = cv2.INTER_AREA if a < 1 else cv2.INTER_LINEAR
        if a < 1:
            # shrink first so INTER_AREA does the work warpAffine can't
            small = cv2.resize(img, (max(1, int(round(img.shape[1] * a))), max(1, int(round(img.shape[0] * a)))),
                               interpolation=cv2.INTER_AREA)
            sa = small.shape[1] / img.shape[1]
            M = np.array([[a / sa, 0, bx - x0], [0, a / sa, by - y0]], np.float64)
            img = small
            interp = cv2.INTER_LINEAR
        warped = cv2.warpAffine(img, M, (x1 - x0, y1 - y0), flags=interp, borderMode=cv2.BORDER_CONSTANT,
                                borderValue=(0, 0, 0, 0))
        # the cut at full size
        sub = (lab[rr0:rr1, cc0:cc1] == n).astype(np.uint8)
        mask = cv2.resize(sub, (int(round((cc1 - cc0) * CELL * r)), int(round((rr1 - rr0) * CELL * r))),
                          interpolation=cv2.INTER_NEAREST)[:y1 - y0, :x1 - x0]
        mh, mw = mask.shape
        region = canvas[y0:y0 + mh, x0:x0 + mw]
        sel = (mask > 0) & (warped[:mh, :mw, 3] > 0)
        region[sel] = warped[:mh, :mw][sel]
    return canvas


def seams(canvas, lab, r, colour=(40, 28, 18, 255)):
    """A thin line where one zone's cut meets another's."""
    zl = lab.copy()
    edge = np.zeros(lab.shape, bool)
    edge[:, 1:] |= (zl[:, 1:] != zl[:, :-1]) & (zl[:, 1:] >= 0) & (zl[:, :-1] >= 0)
    edge[1:, :] |= (zl[1:, :] != zl[:-1, :]) & (zl[1:, :] >= 0) & (zl[:-1, :] >= 0)
    big = cv2.resize(edge.astype(np.uint8), (canvas.shape[1], canvas.shape[0]), interpolation=cv2.INTER_NEAREST)
    canvas[big > 0] = colour


# ---------------------------------------------------------------------------
# Main.
# ---------------------------------------------------------------------------

def main():
    client = os.path.normpath(os.path.join(ADDON, '..', '..', '..', '..'))
    if '.claude' in ADDON:   # a worktree inside the addon
        client = os.path.normpath(os.path.join(ADDON[:ADDON.index('.claude')], '..', '..', '..', '..'))
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--scale', type=float, default=0.4, help='pixels a yalm (open-ground maps are 0.2 at 512 px)')
    ap.add_argument('--server', default='R:/CatsEyeXI-Dev/catseyexi')
    ap.add_argument('--dll', default=os.path.join(client, 'Game', 'FINAL FANTASY XI', 'FFXiMain.dll'))
    ap.add_argument('--game', default=os.path.join(client, 'Game', 'FINAL FANTASY XI'))
    ap.add_argument('--overlay', default=os.path.join(client, 'Ashita', 'polplugins', 'DATs', 'catseyexi'))
    ap.add_argument('--originals', default='G:/test', help="the game's own maps, <zone>_<map>.png")
    ap.add_argument('--archive', default='G:/test/not_warp_upscales', help='upscales not in assets/zones')
    ap.add_argument('--out', default=os.path.join(HERE, 'build'))
    opt = ap.parse_args()
    os.makedirs(opt.out, exist_ok=True)

    d = load(opt)
    names = {z: n.replace('_', ' ') for z, (t, n) in d['settings'].items()}
    for z, n in [(231, "Northern San d'Oria"), (230, "Southern San d'Oria"), (232, "Port San d'Oria"),
                 (233, "Chateau d'Oraguille"), (243, "Ru'Lude Gardens"), (121, "The Sanctuary of Zi'Tah"),
                 (122, "Ro'Maeve"), (127, "Behemoth's Dominion"), (48, 'Al Zahbi')]:
        names[z] = n
    drawn = drawn_zones(d)
    nodes = {z for z, (t, n) in d['settings'].items() if z not in EXCLUDE and z in d['table']}

    files = mesh.Files(game=opt.game, overlays=[opt.overlay])
    spots = walk.spots(opt.server)
    sheets_by = {}
    for z in sorted(drawn):
        ss = pick_sheets(z, d, opt, files, opt.out, spots)
        if ss:
            sheets_by[z] = ss
        print(f'{z:4d} {names[z]:32s}', ', '.join(f"{s['key']} ({os.path.basename(os.path.dirname(s['file']))}"
                                                  f"{'' if s['walk'] is not None else ', whole'})"
                                                  for s in ss) or 'no map', flush=True)
    drawn = set(sheets_by)

    es = edges(d, nodes)
    T, comp, res = solve(nodes, es, drawn)
    fit, main_c = place_regions(sheets_by, T, comp, d, names)

    # report the fit
    res_d = [r for r in res if r[0] in drawn and r[1] in drawn]
    vals = np.array([r[2] for r in res_d])
    print(f'\n{len(es)} zone pairs joined both ways; {len(res_d)} spot pairs between drawn zones:'
          f' median {np.median(vals):.1f} yalms apart, 90% under {np.percentile(vals, 90):.1f}, worst {vals.max():.1f}')
    worst = sorted(res_d, key=lambda r: -r[2])[:12]
    for a, b, v in worst:
        print(f'   {v:7.1f}  {names[a]} - {names[b]}')
    print(f'world map fit: {fit["scale"]:.4f} px a yalm, rms {fit["rms"]:.1f} px')

    # the picture
    sheets = [s for z in sorted(sheets_by) for s in sheets_by[z]]
    xs, zs = [], []
    for s in sheets:
        t = T[s['zone']]
        if s['walk'] is not None:
            p = mask_xz(s) + t
            xs += [p[:, 0].min() - MARGIN, p[:, 0].max() + MARGIN]
            zs += [p[:, 1].min() - MARGIN, p[:, 1].max() + MARGIN]
        else:
            xa, xb, za, zb = sheet_rect(s['row'])
            xs += [xa + t[0], xb + t[0]]
            zs += [za + t[1], zb + t[1]]
    bounds = (min(xs) - 50, max(xs) + 50, min(zs) - 50, max(zs) + 50)
    lab = cuts(sheets, T, bounds)
    canvas = render(sheets, T, bounds, lab, opt.scale)
    seams(canvas, lab, opt.scale)
    Image.fromarray(canvas).save(os.path.join(opt.out, 'world.png'), optimize=False)
    print(f'world.png {canvas.shape[1]} x {canvas.shape[0]}')

    # a preview and a labelled copy
    bg = Image.new('RGB', (canvas.shape[1], canvas.shape[0]), (22, 30, 44))
    bg.paste(Image.fromarray(canvas), mask=Image.fromarray(canvas[:, :, 3]))
    k = min(1.0, 6000 / max(bg.size))
    prev = bg.resize((int(bg.size[0] * k), int(bg.size[1] * k)), Image.LANCZOS) if k < 1 else bg
    prev.save(os.path.join(opt.out, 'world_preview.jpg'), quality=88)
    X0, X1, Z0, Z1 = bounds
    S = opt.scale * k
    dr = ImageDraw.Draw(prev)
    try:
        font = ImageFont.truetype('arialbd.ttf', max(11, int(18 * S / 0.15)))
    except OSError:
        font = ImageFont.load_default()
    for e in es:
        if e['A'] in drawn and e['B'] in drawn:
            for i, j in e['pairs']:
                pa = T[e['A']] + e['a'][i]
                pb = T[e['B']] + e['b'][j]
                A = ((pa[0] - X0) * S, (Z1 - pa[1]) * S)
                B = ((pb[0] - X0) * S, (Z1 - pb[1]) * S)
                dr.line([A, B], fill=(255, 40, 40), width=2)
                for p in (A, B):
                    dr.ellipse([p[0] - 3, p[1] - 3, p[0] + 3, p[1] + 3], fill=(255, 220, 0))
    for z, ss in sheets_by.items():
        c = centroid(ss, T[z])
        p = ((c[0] - X0) * S, (Z1 - c[1]) * S)
        dr.text(p, names[z], fill=(255, 255, 255), font=font, anchor='mm', stroke_width=2, stroke_fill=(0, 0, 0))
    prev.save(os.path.join(opt.out, 'world_labels.jpg'), quality=88)

    out = dict(
        scale=opt.scale, bounds=dict(x0=X0, x1=X1, z0=Z0, z1=Z1), world_map_fit=fit,
        zones={str(z): dict(name=names[z], offset=[float(T[z][0]), float(T[z][1])], region=int(comp[z]),
                            sheets=[s['key'] for s in sheets_by[z]], files=[s['file'] for s in sheets_by[z]])
               for z in sorted(sheets_by)},
        residuals=[dict(a=names[a], b=names[b], yalms=round(v, 1)) for a, b, v in sorted(res_d, key=lambda r: -r[2])],
    )
    with open(os.path.join(opt.out, 'placements.json'), 'w', encoding='utf8') as fh:
        json.dump(out, fh, indent=1)


if __name__ == '__main__':
    main()
