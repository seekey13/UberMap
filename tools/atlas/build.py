"""UberMap atlas - a map of maps, joined where the zone lines meet.

Builds tools/atlas/build/site/: the web viewer (tools/atlas/web), its data
(data/atlas.json) and every map picture it draws (img/*.webp).  Which zones
go in is tools/atlas/atlas.json's business (see README.md there); this does
the same thing for any set of them:

  1. Zone lines.  Each zone's lines are read from its own DAT (rid.py): the
     box the player walks into, where it is, which way it faces and how wide
     it is, named by the id zonelines.sql knows the line by, so the SQL says
     where it leads.  A line from A into B and the line from B back through
     it make a connection: the one whose box is nearest where A's line sets
     the player down in B, if A's line is likewise nearest where it sets them
     down in A.
  2. Maps.  Each of a zone's maps from the game's map table, with the best
     art there is (an explicit pick in atlas.json, the addon's own, an
     approved upscale, the game's own).  The map table puts the art in yalms;
     tools/vector/mesh.py's collision mesh is in yalms too, and register.py
     checks each art's scale against it (--check; kept in build/cache).  A
     zone the game has no map of (an arena) gets one drawn from its mesh.
  3. Ground.  Where on each map a player can walk: the mesh flooded from
     where the server puts people (walk.py).  It gives each line its floor,
     each map its outline, and the patchwork which maps to show for a zone
     whose maps lie on top of each other.
  4. Poses.  The zones are laid out a layer at a time (the present, the past,
     realms on no map).  solve.py gives each zone a turn and a shift so its
     connections meet, within a slack ('assumed travel'), with its ground
     clear of the zones it has no near way into, and, where the open air
     can't place it (an island reached by tunnel or ship), near its point on
     UberMap's world map (lib/points.lua).  A layer 'like' another (the past)
     puts each zone where its counterpart there is.
  5. Ways.  What links two zones besides a zone line: ships, airships, doors
     and warps the server's scripts work (ways.json).
  6. Site.  The viewer, its data and the pictures (with a thumb of each map
     the patchwork shows), plus build/preview-<layer>.jpg (the patchwork
     drawn here, to look at without a browser) and build/report.txt.

Run from the addon's folder with the vector pipeline's Python (numpy, scipy,
opencv, pillow):
    python -I tools/atlas/build.py [--check] [--pin] [--no-images] [--only Past]
"""

import argparse
import csv
import datetime
import hashlib
import json
import math
import os
import re
import shutil
import sys
import time
from multiprocessing import Pool

import numpy as np
import cv2
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.normpath(os.path.join(HERE, '..', '..'))
ROOT = ADDON[:ADDON.index(os.sep + '.claude')] if (os.sep + '.claude') in ADDON else ADDON
CLIENT = os.path.normpath(os.path.join(ROOT, '..', '..', '..', '..'))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ADDON, 'tools', 'vector'))

import gamedata as gd  # noqa: E402
import mesh  # noqa: E402
import register as R  # noqa: E402
import rid  # noqa: E402
import solve as S  # noqa: E402
import walk  # noqa: E402

Image.MAX_IMAGE_PIXELS = None

# Walkable ground further than this from every spot the server puts someone
# on is left out, yalms (the collision runs on past invisible walls).
REACH = 120.0
# How far round its walkable ground a map's content reaches, yalms: the clip
# the patchwork draws each map's content within, over other maps' margins.
MARGIN = 35.0
# A line's landing spot in its own zone is taken as the way in only this
# near the line, yalms.
NEAR_LAND = 30.0
# A connection's two lines must be within this of each other's landing, yalms.
PAIR = 80.0
# A map counts as a stand-in for one already shown when this share of its
# ground lies under that one's.
COVERED = 0.25
# What a cached result was made by: bump on a change to how it's made.
FORMAT = 3
# About how many points of a field's ground the solver keeps apart from other
# fields' (solve.py, 'apart').
SAMPLES = 400
# The longest side of a map's thumb, which the patchwork draws until it's
# looked at closer, pixels.
THUMB = 512
# How many thumbs go on a side of one picture of them (sprites()).
SPRITE = 4
# The kinds of zone whose ground the solver keeps apart (solve.py, 'apart':
# fields from each other, and any zone from those it has no way into).
APART = ('field', 'city', 'dungeon', 'arena')


def slug(name):
    return re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-')


def region_name(r):
    return r.replace('_', ' ').title()


def plain(name):
    """A name without case, spaces and marks, to match the server's
    (San_dOria) with the addon's (San d'Oria)."""
    return re.sub(r'[^a-z0-9]', '', name.lower())


# ---------------------------------------------------------------------------
# Data.
# ---------------------------------------------------------------------------

def load(opt):
    d = {}
    d['table'] = gd.map_table(open(opt.dll, 'rb').read())
    d['settings'] = gd.zone_settings(open(os.path.join(opt.server, 'sql', 'zone_settings.sql'), encoding='utf8').read())
    d['sql'] = {r[0]: r for r in gd.zonelines(open(os.path.join(opt.server, 'sql', 'zonelines.sql'), encoding='utf8').read())}
    d['regions'] = gd.regions(opt.server)
    d['region_order'] = gd.region_order(opt.server)
    d['labels'] = labels(os.path.join(ADDON, 'lib'))
    d['approved'] = set()
    idx = os.path.join(opt.archive, 'index.csv')
    if os.path.exists(idx):
        with open(idx, encoding='utf8') as fh:
            for row in csv.DictReader(fh):
                if row.get('review') == 'approved':
                    d['approved'].add(row['key'])
    return d


def labels(lib):
    """{ plain(name): name } of every zone the addon's own tables name, so
    the atlas spells them as it does."""
    out = {}
    for f in ('points', 'zonemaps', 'levels', 'warps'):
        path = os.path.join(lib, f + '.lua')
        if os.path.exists(path):
            with open(path, encoding='utf8') as fh:
                for m in re.finditer(r'label = "([^"]+)"|\["([^"]+)"\]\s*=', fh.read()):
                    out.setdefault(plain(m[1] or m[2]), m[1] or m[2])
    return out


def scope(cfg, d):
    """The zones the atlas draws: those of cfg's regions, and with
    'connected' every zone a zone line joins to another, plus 'add', less
    'drop' and 'drop_regions'."""
    zs = {z for z, r in d['regions'].items() if r in cfg.get('regions', [])}
    if cfg.get('connected'):
        zs |= {z for r in d['sql'].values() if r[1] != r[2] and {r[1], r[2]} <= set(d['settings']) for z in r[1:3]}
    zs |= set(cfg.get('add', []))
    zs -= set(cfg.get('drop', []))
    zs -= {z for z, r in d['regions'].items() if r in cfg.get('drop_regions', [])}
    return sorted(z for z in zs if z in d['settings'] and z)


POINT_ROW = re.compile(r'\{ file = "[^"]+", x =\s*(\d+), y =\s*(\d+), label = "([^"]+)"[^}]*?time = "(\w+)"')


def world_points(path, when='present'):
    """UberMap's world-map points (lib/points.lua): { plain(label): (px, py) }
    on the present or past map, zones and regions both (zone labels are
    their names, region labels the region's; a zone's own point comes first)."""
    out = {}
    if not path or not os.path.exists(path):
        return out
    with open(path, encoding='utf8') as fh:
        for m in POINT_ROW.finditer(fh.read()):
            if m[4] == when:
                out.setdefault(plain(m[3]), (int(m[1]), int(m[2])))
    return out


def zone_name(z, d, cfg):
    s = d['settings'][z][1]
    return cfg.get('names', {}).get(str(z)) or d['labels'].get(plain(s)) or s.replace('_', ' ')


def region_label(r, cfg):
    return cfg.get('region_names', {}).get(r) or region_name(r)


def zone_region(z, d, cfg):
    return region_label(cfg.get('region_of', {}).get(str(z)) or d['regions'].get(z, 'ELSEWHERE'), cfg)


# ---------------------------------------------------------------------------
# Zone lines.
# ---------------------------------------------------------------------------

def zone_lines(z, entries, d):
    """The zone's lines out ([dict]) and its landing spots ({ name: entry })
    from its RID entries; and the SQL lines out of it the DAT has no box for."""
    lands = {e['name']: e for e in entries if e['flag'] == 1}
    lines, seen = [], set()
    for e in entries:
        s = d['sql'].get(rid.zoneline_id(e['name']))
        if e['flag'] != 0 or s is None or s[1] != z or s[2] in (0, z) or e['name'] in seen:
            continue
        seen.add(e['name'])
        x, y, zz = e['pos']
        lines.append(dict(id=e['name'], zone=z, to=s[2], x=x, y=y, z=zz, ry=e['rot'][1], size=e['size'],
                          land=(s[3], s[4])))
    missing = [rid.fourcc(i) for i, s in d['sql'].items() if s[1] == z and s[2] not in (0, z)
               and rid.fourcc(i) not in seen]
    return lines, lands, missing


def way_out(line, lands, centre):
    """The unit way out through a line, zone coordinates (x, z).

    A box is thin across the way through it: its local x turns to
    (cos ry, -sin ry) and its local z to (sin ry, cos ry).  Which of the two
    ways along that is out: away from the landing spot beside the line (where
    the line back sets the player down), or away from the zone's centre."""
    sx, _, sz = line['size']
    ry = line['ry']
    p = np.array([line['x'], line['z']])
    near = [np.array([e['pos'][0], e['pos'][2]]) for e in lands.values()]
    near = [q for q in near if np.hypot(*(q - p)) < NEAR_LAND]
    inward = min(near, key=lambda q: np.hypot(*(q - p))) if near else np.asarray(centre, float)
    v = p - inward
    if min(sx, sz) < 0.6 * max(sx, sz):
        axis = np.array([math.cos(ry), -math.sin(ry)]) if sx < sz else np.array([math.sin(ry), math.cos(ry)])
        return axis if axis @ v >= 0 else -axis
    n = np.hypot(*v)
    return v / n if n > 1e-6 else np.array([0.0, 1.0])


def pair(lines, inside):
    """Connections: (line in A, line in B) for lines both ways between zones
    of the atlas, each the other's nearest (see the module's notes).  A line
    may set the player down up to PAIR yalms from the way back, or 2.5 times
    that where it is the only one each way (La Vaule [S]'s, 107)."""
    by = {}
    for ln in lines:
        by.setdefault((ln['zone'], ln['to']), []).append(ln)

    def dist(land, ln):
        return math.hypot(land[0] - ln['x'], land[1] - ln['z'])

    out = []
    for (a, b), la in by.items():
        if a > b or b not in inside or (b, a) not in by:
            continue
        lb = by[(b, a)]
        most = PAIR * 2.5 if len(la) == len(lb) == 1 else PAIR
        for x in la:
            y = min(lb, key=lambda m: dist(x['land'], m))
            back = min(la, key=lambda m: dist(y['land'], m))
            if back is x and dist(x['land'], y) < most and dist(y['land'], x) < most:
                out.append((x, y))
    return out


# ---------------------------------------------------------------------------
# Maps and ground.
# ---------------------------------------------------------------------------

def art_for(key, cfg, opt, approved):
    """(path, source) of the best art of map 'key', or (None, None)."""
    pick = cfg.get('art', {}).get(key)
    if pick:
        p = pick if os.path.isabs(pick) else os.path.join(ADDON, pick)
        return p, 'upscale'
    for p, ok, src in ((os.path.join(ADDON, 'assets', 'zones', key + '.png'), True, 'upscale'),
                       (os.path.join(opt.archive, 'aligned', key + '.png'), key in approved, 'upscale'),
                       (os.path.join(opt.originals, key + '.png'), True, 'game')):
        if ok and os.path.exists(p):
            return p, src
    return None, None


def under(m, x, z):
    """(heights up, map numbers) of the mesh's triangles over x, z."""
    tris = m['tris']
    lo, hi = tris[:, :, [0, 2]].min(1), tris[:, :, [0, 2]].max(1)
    sel = np.nonzero((lo[:, 0] <= x) & (hi[:, 0] >= x) & (lo[:, 1] <= z) & (hi[:, 1] >= z))[0]
    if not len(sel):
        return np.zeros(0), np.zeros(0, int)
    t = tris[sel].astype(np.float64)
    a, b, c = t[:, 0], t[:, 1], t[:, 2]
    v0, v1 = b[:, [0, 2]] - a[:, [0, 2]], c[:, [0, 2]] - a[:, [0, 2]]
    v2 = np.array([x, z]) - a[:, [0, 2]]
    den = v0[:, 0] * v1[:, 1] - v1[:, 0] * v0[:, 1]
    ok = np.abs(den) > 1e-9
    den = np.where(ok, den, 1)
    u = (v2[:, 0] * v1[:, 1] - v1[:, 0] * v2[:, 1]) / den
    v = (v0[:, 0] * v2[:, 1] - v2[:, 0] * v0[:, 1]) / den
    inside = ok & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6)
    h = a[:, 1] + u * (b[:, 1] - a[:, 1]) + v * (c[:, 1] - a[:, 1])
    return h[inside], m['map'][sel][inside].astype(int)


def floor_at(m, x, y, z, sheets):
    """Which of the zone's sheets a spot (server x, y, z) is on: the map
    number of the mesh under it nearest its height, else the sheet whose
    ground holds it, else the first."""
    if len(sheets) == 1:
        return sheets[0]['floor']
    floors = {s['floor'] for s in sheets}
    if m is not None:
        h, mp = under(m, x, z)
        if len(h):
            order = np.argsort(np.abs(h - (-y)))
            for i in order:
                if abs(h[i] + y) > 12:
                    break
                if int(mp[i]) in floors:
                    return int(mp[i])
    for s in sheets:
        if s['walk'] is not None:
            c, r = map_xy(s['row'], x, z)
            if 0 <= int(r) < 512 and 0 <= int(c) < 512 and s['walk'][int(r), int(c)]:
                return s['floor']
    return sheets[0]['floor']


def map_xy(row, x, z):
    """A zone spot on a map's 512 units."""
    k = row['scale'] / 5.0
    return x * k - row['ox'], -z * k - row['oy']


def zone_xy(row, mx, my):
    """A map's 512 units back to zone x, z."""
    k = row['scale'] / 5.0
    return (mx + row['ox']) / k, -(my + row['oy']) / k


def mesh_row(m, seeds):
    """A made-up map table row for a zone the game draws no map of: its
    reachable ground (triangles near the seeds) fitted into the grid."""
    t = m['tris']
    cx, cz = t[:, :, 0].mean(1), t[:, :, 2].mean(1)
    near = np.zeros(len(t), bool)
    for sx, sz in seeds:
        near |= np.hypot(cx - sx, cz - sz) < REACH * 2
    if not near.any():
        near[:] = True
    mp = m['map'][near]
    mp = mp[mp >= 0]
    floor = int(np.bincount(mp).argmax()) if len(mp) else 0
    x0, x1 = t[near][:, :, 0].min() - 20, t[near][:, :, 0].max() + 20
    z0, z1 = t[near][:, :, 2].min() - 20, t[near][:, :, 2].max() + 20
    x0, x1, z0, z1 = float(x0), float(x1), float(z0), float(z1)
    k = 480.0 / max(x1 - x0, z1 - z0)
    return dict(zone=-1, floor=floor, place=1, scale=5.0 * k, ox=x0 * k - 16, oy=-z1 * k - 16)


def walk_mask(key, row, m, seeds, floor_any, cache):
    """The map's walkable ground on its 512 grid (bool), cached."""
    h = hashlib.sha1(np.asarray(seeds, np.float64).tobytes()).hexdigest()[:12]
    stamp = f"{FORMAT}:{len(m['tris'])}:{h}:{row['scale']}:{row['ox']}:{row['oy']}:{row['floor']}:{int(floor_any)}"
    path = os.path.join(cache, 'walk', key + '.npz')
    if os.path.exists(path):
        z = np.load(path)
        if str(z['stamp']) == stamp:
            return np.unpackbits(z['mask'])[:512 * 512].reshape(512, 512).astype(bool)
    g = walk.walkable(m, row, 1, np.asarray(seeds, float), floor_any=floor_any)
    edge = np.zeros_like(g)
    edge[16:496, 16:496] = True
    g &= edge
    # only ground within REACH of a seed
    near = np.ones((512, 512), np.uint8)
    c, r = map_xy(row, np.asarray(seeds)[:, 0], np.asarray(seeds)[:, 1])
    ok = (c >= 0) & (c < 512) & (r >= 0) & (r < 512)
    near[np.round(r[ok]).astype(int).clip(0, 511), np.round(c[ok]).astype(int).clip(0, 511)] = 0
    g &= cv2.distanceTransform(near, cv2.DIST_L2, 5) <= REACH * row['scale'] / 5.0
    os.makedirs(os.path.dirname(path), exist_ok=True)
    np.savez_compressed(path, stamp=np.array(stamp), mask=np.packbits(g))
    return g


def polygons(mask, row, grow=0.0, eps=1.0, least=40.0):
    """The outlines of a 512 mask, grown by 'grow' yalms, as polygons in zone
    coordinates (rounded to 0.1 yalm)."""
    g = mask.astype(np.uint8)
    if grow > 0:
        r = int(round(grow * row['scale'] / 5.0))
        if r > 0:
            k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * r + 1, 2 * r + 1))
            pad = r + 2
            g = cv2.copyMakeBorder(g, pad, pad, pad, pad, cv2.BORDER_CONSTANT, value=0)
            g = cv2.dilate(g, k)
            g = cv2.morphologyEx(g, cv2.MORPH_CLOSE, k)
            off = pad
        else:
            off = 0
    else:
        off = 0
    cs, _ = cv2.findContours(g, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    out = []
    for c in cs:
        if cv2.contourArea(c) < least:
            continue
        c = cv2.approxPolyDP(c, eps, True)[:, 0, :].astype(float) - off
        x, z = zone_xy(row, c[:, 0], c[:, 1])
        out.append([[round(float(a), 1), round(float(b), 1)] for a, b in zip(x, z)])
    return out


def zone_sheets(z, d, cfg, opt, m, seeds, cache):
    """The zone's maps: dict(key, floor, row, file, source, walk)."""
    rows = d['table'].get(z, {})
    skip = set(cfg.get('skip', []))
    out = []
    for floor, row in sorted(rows.items(), key=lambda kv: kv[1]['place']):
        key = f'{z}_{floor}'
        if key in skip:
            continue
        path, src = art_for(key, cfg, opt, d['approved'])
        if path:
            out.append(dict(key=key, floor=floor, row=row, file=path, source=src))
    if not out and m is not None and len(seeds):
        row = mesh_row(m, seeds)
        out.append(dict(key=f'{z}_mesh', floor=row['floor'], row=row, file=None, source='mesh'))
    for s in out:
        s['walk'] = None
        if m is not None and len(seeds):
            floor_any = not (m['map'] == s['floor']).any()
            g = walk_mask(s['key'], s['row'], m, seeds, floor_any, cache)
            if g.sum() >= 20:
                s['walk'] = g
    return out


def beyond_lines(walk, row, lines):
    """The ground of a map with what lies past the zone's own lines taken out:
    the collision runs on past a border into the next zone's ground, which
    would read as the two overlapping."""
    v, u = np.nonzero(walk)
    if not len(u) or not lines:
        return walk
    x, z = zone_xy(row, u + 0.5, v + 0.5)
    out = np.zeros(len(u), bool)
    for ln in lines:
        d = np.asarray(ln['dir'], float)
        along = (x - ln['x']) * d[0] + (z - ln['z']) * d[1]
        across = -(x - ln['x']) * d[1] + (z - ln['z']) * d[0]
        out |= (along > 0) & (along < REACH + 30) & (np.abs(across) < max(ln['size'][0], ln['size'][2]) / 2 + 40)
    g = walk.copy()
    g[v[out], u[out]] = False
    return g


def ground_of(sheets, lines=()):
    """A zone's ground for solve.py's 'apart' term: samples of it, in zone
    coordinates, and how deep (yalms) any zone point lies inside it: all its
    maps' ground together, on one grid."""
    own = [(s['row'], beyond_lines(s['walk'], s['row'], lines)) for s in sheets if s['walk'] is not None]
    own = [(row, g) for row, g in own if g.any()]
    if not own:
        return dict(pts=np.zeros((0, 2)), depth=S.Raster(0, 0, 1, np.zeros((2, 2))))
    ends = []
    for row, g in own:
        v, u = np.nonzero(g)
        x, z = zone_xy(row, np.array([u.min(), u.max() + 1.0]), np.array([v.min(), v.max() + 1.0]))
        ends.append((x[0], x[1], z[1], z[0]))
    x0, x1 = min(e[0] for e in ends), max(e[1] for e in ends)
    z0, z1 = min(e[2] for e in ends), max(e[3] for e in ends)
    res = max(min(5.0 / row['scale'] for row, _ in own), max(x1 - x0, z1 - z0) / 640.0)
    xs, zs = np.arange(x0 - 2 * res, x1 + 2 * res, res), np.arange(z1 + 2 * res, z0 - 2 * res, -res)
    grid = np.zeros((len(zs), len(xs)), np.uint8)
    for row, g in own:
        c, _ = map_xy(row, xs, 0.0)
        _, r = map_xy(row, 0.0, zs)
        c, r = np.floor(c).astype(int), np.floor(r).astype(int)
        okc, okr = (c >= 0) & (c < 512), (r >= 0) & (r < 512)
        grid[np.ix_(okr, okc)] |= g[np.ix_(r[okr], c[okc])].astype(np.uint8)
    if not grid.any():
        return dict(pts=np.zeros((0, 2)), depth=S.Raster(0, 0, 1, np.zeros((2, 2))))
    dist = cv2.distanceTransform(np.pad(grid, 1), cv2.DIST_L2, 5)[1:-1, 1:-1] * res
    v, u = np.nonzero(grid)
    step = max(1, int(math.sqrt(len(u) / SAMPLES)))
    keep = (u % step == 0) & (v % step == 0)
    keep = keep if keep.any() else np.ones(len(u), bool)
    return dict(pts=np.stack([xs[u[keep]], zs[v[keep]]], -1), depth=S.Raster(xs[0], zs[0], res, dist))


def cells(s):
    """The 8-yalm cells of zone x, z a sheet's ground covers."""
    if s['walk'] is None:
        return set()
    v, u = np.nonzero(s['walk'])
    x, zz = zone_xy(s['row'], u + 0.5, v + 0.5)
    return set(zip(np.floor(x / 8).astype(int).tolist(), np.floor(zz / 8).astype(int).tolist()))


def pick_overview(sheets, nlines, forced):
    """Which sheets the patchwork shows for a zone: most zone lines first,
    then most ground; a sheet mostly under one already picked (another floor
    of the same rooms) is left to the floor tabs."""
    if forced:
        return [s for s in sheets if s['key'] in forced]
    own = {s['key']: cells(s) for s in sheets}
    order = sorted(sheets, key=lambda s: (-nlines.get(s['floor'], 0), -len(own[s['key']])))
    picked, union = [], set()
    for s in order:
        c = own[s['key']]
        if not c:
            if not picked:
                picked.append(s)
            continue
        if len(c & union) > COVERED * len(c):
            continue
        picked.append(s)
        union |= c
    return picked


# ---------------------------------------------------------------------------
# Pictures.
# ---------------------------------------------------------------------------

def edge_alpha(rgb, core=40, soft=110, band=3):
    """Alpha that makes a game map's black torn edge see-through (the rule of
    tools/upscale/install.py's edge_alpha: black joined to the border goes,
    with a short ramp so the edge is smooth)."""
    lum = rgb.max(-1).astype(np.float32)
    dark = lum < core
    lab, _ = ndimage.label(dark)
    border = set(np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))) - {0}
    reach = np.isin(lab, list(border))
    ring = ndimage.binary_dilation(reach, iterations=band) & ~reach
    alpha = np.full(lum.shape, 255, np.uint8)
    ramp = np.clip((lum - core) / (soft - core), 0, 1) * 255
    alpha[ring] = np.rint(ramp[ring]).astype(np.uint8)
    alpha[reach] = 0
    return alpha


def mesh_picture(s, m, seeds, px=1024):
    """A map drawn from the mesh for a zone the game has none of: the
    walkable ground in the game maps' parchment, shaded by height."""
    row = s['row']
    up = px // 512
    k = row['scale'] / 5.0 * up
    tris = m['tris']
    if (m['map'] == s['floor']).any():
        tris = tris[m['map'] == s['floor']]
    ny = mesh.normals(tris)[:, 1]
    tris = tris[ny > 0.5]
    hmap = np.full((px, px), np.nan, np.float32)
    P = np.stack([(tris[..., 0] * k - row['ox'] * up), (-tris[..., 2] * k - row['oy'] * up)], -1)
    pts = np.round(P * 16).astype(np.int32)
    order = np.argsort(tris[:, :, 1].max(1))
    for i in order:
        tmp = np.zeros((px, px), np.uint8)
        cv2.fillConvexPoly(tmp, pts[i], 1, lineType=cv2.LINE_8, shift=4)
        hmap[tmp > 0] = float(tris[i, :, 1].mean())
    walk_big = cv2.resize(s['walk'].astype(np.uint8), (px, px), interpolation=cv2.INTER_NEAREST) > 0 \
        if s['walk'] is not None else ~np.isnan(hmap)
    h = np.where(np.isnan(hmap), np.nanmean(hmap) if np.isfinite(hmap).any() else 0, hmap)
    gy, gx = np.gradient(cv2.GaussianBlur(h, (0, 0), 1.5))
    shade = np.clip(0.85 + 0.12 * (-gx - gy) / (k + 1e-6), 0.6, 1.1)
    lo, hi = np.percentile(h[walk_big], [2, 98]) if walk_big.any() else (0, 1)
    t = np.clip((h - lo) / max(hi - lo, 1e-6), 0, 1)
    low, high = np.array([214, 196, 152], np.float32), np.array([240, 228, 196], np.float32)
    rgb = (low[None, None] * (1 - t[..., None]) + high[None, None] * t[..., None]) * shade[..., None]
    img = np.zeros((px, px, 4), np.uint8)
    img[..., :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    body = cv2.morphologyEx(walk_big.astype(np.uint8), cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
    img[..., 3] = body * 255
    edge = cv2.morphologyEx(body, cv2.MORPH_GRADIENT, np.ones((3, 3), np.uint8)) > 0
    img[edge] = (92, 64, 34, 255)
    return Image.fromarray(img, 'RGBA')


def picture(s, m, seeds, out_dir, opt):
    """Writes the sheet's picture to img/<key>.webp; returns its size."""
    if s['source'] == 'mesh':
        im = mesh_picture(s, m, seeds)
    else:
        im = Image.open(s['file'])
        if s['source'] == 'game' or im.mode in ('RGB', 'L'):
            rgb = np.asarray(im.convert('RGB'))
            im = Image.fromarray(np.dstack([rgb, edge_alpha(rgb)]), 'RGBA')
        else:
            im = im.convert('RGBA')
    if max(im.size) > opt.max_px:
        f = opt.max_px / max(im.size)
        im = im.resize((round(im.size[0] * f), round(im.size[1] * f)), Image.LANCZOS)
    os.makedirs(out_dir, exist_ok=True)
    im.save(os.path.join(out_dir, s['key'] + '.webp'), 'WEBP', quality=opt.quality, method=6)
    return im.size


# ---------------------------------------------------------------------------
# The scale check (register.py against the mesh), cached.
# ---------------------------------------------------------------------------

CHECK = {}


def check_init(opt, spots):
    CHECK['opt'], CHECK['spots'] = opt, spots


def check_one(job):
    z, key, floor, row, art, src = job
    opt = CHECK['opt']
    files = mesh.Files(game=opt.game, overlays=[opt.overlay])
    m = mesh.zone_mesh(z, os.path.join(opt.cache, 'mesh'), files)
    pts = CHECK['spots'].get(z, np.zeros((0, 4)))
    out = dict(key=key)
    orig = os.path.join(opt.originals, key + '.png')
    if src == 'game':
        out['art'] = 'is the game map'
    elif os.path.exists(orig):
        out['art'] = R.art_vs_original(art, orig)
    if m is None or not len(pts):
        return out
    d, share = walk.on_mesh(m, pts)
    out['spots'], out['on_mesh'] = int(len(pts)), round(share, 3)
    seeds = pts[:, [0, 2]]
    near = pts[pts[:, 3] > 0][:, [0, 2]]
    try:
        c = R.check(m, row, art, seeds, floor_any=not (m['map'] == floor).any(),
                    near=near if len(near) >= 20 else seeds)
        out.update(rim=c, verdict=R.verdict(c))
    except Exception as e:   # noqa: BLE001
        out['error'] = repr(e)
    return out


def scale_checks(sheets_by, opt, spots, run):
    """{ key: result } from build/cache/check.json, running the sheets not
    in it (or whose art or row changed) when 'run'."""
    path = os.path.join(opt.cache, 'check.json')
    done = json.load(open(path, encoding='utf8')) if os.path.exists(path) else {}
    jobs = []
    for z, ss in sheets_by.items():
        for s in ss:
            if s['source'] == 'mesh':
                continue
            stamp = f"{FORMAT}:{os.path.getmtime(s['file']):.0f}:{s['row']}"
            if done.get(s['key'], {}).get('stamp') == stamp:
                continue
            if run:
                jobs.append(((z, s['key'], s['floor'], s['row'], s['file'], s['source']), stamp))
    if jobs:
        print(f'checking {len(jobs)} maps against their mesh ...', flush=True)
        stamps = {j[1]: st for j, st in jobs}
        with Pool(min(opt.jobs, len(jobs)), initializer=check_init, initargs=(opt, spots)) as pool:
            for r in pool.imap_unordered(check_one, [j for j, _ in jobs]):
                r['stamp'] = stamps[r['key']]
                done[r['key']] = r
                c = r.get('rim') or {}
                print(f"   {r['key']:8s} {r.get('verdict', r.get('error', 'no mesh'))}  scale {c.get('scale')}"
                      f"  shift {c.get('dx')},{c.get('dy')}  spots on mesh {r.get('on_mesh')}", flush=True)
        os.makedirs(opt.cache, exist_ok=True)
        with open(path, 'w', encoding='utf8') as fh:
            json.dump(done, fh, indent=1)
    return done


def check_text(r):
    """What the checks found, for the viewer: { art, mesh, scale }.

    art    'exact' when the art keeps the game's own map's layout (scale 1,
           no shift; the game's map and its table go together), 'game' when
           it is the game's map, 'off' or None (not checked)
    mesh   'agrees' when the mesh's walkable rim, placed by the table, lines
           up with the art's edges at scale 1 (register.verdict 'ok'),
           'unsure' when the fit can't tell (the paint doesn't follow the
           ground: slopes, plateau tops, a cave under a field), None
    scale  the rim fit's best scale"""
    if not r:
        return None
    a = r.get('art')
    if a == 'is the game map':
        art = 'game'
    elif isinstance(a, dict):
        art = 'exact' if abs(a['scale'] - 1) <= 0.005 and abs(a['dx']) <= 1 and abs(a['dy']) <= 1 else 'off'
    else:
        art = None
    c = r.get('rim') or {}
    mesh_v = None if c.get('scale') is None else ('agrees' if r.get('verdict') == 'ok' else 'unsure')
    return dict(art=art, mesh=mesh_v, scale=c.get('scale'))


# ---------------------------------------------------------------------------
# A look without a browser.
# ---------------------------------------------------------------------------

def preview(atlas, layer, site, out, longest=5200):
    """One layer's patchwork drawn as the viewer draws it (whole maps, then
    each map's content over the others' margins), with the lines, links and
    ways; its longer side 'longest' pixels, or a third of a pixel a yalm."""
    zones = {z['id']: z for z in atlas['zones'] if z['layer'] == layer}
    order = {'field': 0, 'city': 1, 'dungeon': 2, 'arena': 3}
    sheets = [(z, s) for z in sorted(zones.values(), key=lambda z: order[z['kind']])
              for s in z['sheets'] if s['overview']]

    def world(z, pts):
        p = z['pose']
        return S.place((p['theta'], p['tx'], p['tz']), (p['cx'], p['cz']), pts)

    def corners(s):
        x1, z1 = s['x0'] + s['w'] / s['ppy'], s['z0'] - s['h'] / s['ppy']
        return np.array([[s['x0'], s['z0']], [x1, s['z0']], [x1, z1], [s['x0'], z1]])

    every = np.concatenate([world(z, corners(s)) for z, s in sheets])
    (X0, Z0), (X1, Z1) = every.min(0), every.max(0)
    k = min(1 / 3, longest / max(X1 - X0, Z1 - Z0))
    W, H = int((X1 - X0) * k) + 1, int((Z1 - Z0) * k) + 1
    canvas = Image.new('RGBA', (W, H), (191, 227, 238, 255))
    pics = {}

    def screen(z, pts):
        w = world(z, pts)
        return np.stack([(w[:, 0] - X0) * k, (Z1 - w[:, 1]) * k], -1)

    def paste(z, s, clip):
        t = s['thumb']
        im = pics.setdefault(t['src'], None) or Image.open(os.path.join(site, t['src'])).convert('RGBA')
        pics[t['src']] = im
        im = im.crop((t['x'], t['y'], t['x'] + t['w'], t['y'] + t['h']))
        q = screen(z, corners(s))
        x, y = np.floor(q.min(0)).astype(int)
        w, h = np.ceil(q.max(0)).astype(int) - (x, y) + 1
        # pixel -> screen, then PIL wants screen -> pixel
        F = np.eye(3)
        F[:2, 0], F[:2, 1], F[:2, 2] = (q[1] - q[0]) / im.size[0], (q[3] - q[0]) / im.size[1], q[0] - (x, y)
        layer_ = im.transform((int(w), int(h)), Image.AFFINE, tuple(np.linalg.inv(F)[:2].ravel()),
                              resample=Image.BICUBIC)
        if clip and s['clip']:
            mask = Image.new('L', layer_.size, 0)
            dr = ImageDraw.Draw(mask)
            for poly in s['clip']:
                dr.polygon([tuple(p) for p in screen(z, poly) - (x, y)], fill=255)
            layer_.putalpha(Image.fromarray(np.minimum(np.asarray(layer_)[:, :, 3], np.asarray(mask))))
        cx, cy = max(0, -int(x)), max(0, -int(y))
        canvas.alpha_composite(layer_, (max(0, int(x)), max(0, int(y))), (cx, cy))

    for clip in (False, True):
        for z, s in sheets:
            paste(z, s, clip)
    dr = ImageDraw.Draw(canvas)
    f = max(1.0, k / 0.15)
    lines = {ln['id']: ln for ln in atlas['lines']}
    pink, brown = (214, 18, 126, 255), (150, 72, 20, 255)
    for w in atlas['ways']:
        ends = [screen(zones[w[e]['zone']], [[w[e]['x'], w[e]['z']]])[0] for e in 'ab' if w[e]['zone'] in zones]
        if len(ends) == 2:
            dr.line([tuple(p) for p in ends], fill=brown, width=round(f))
        for p in ends:
            dr.ellipse([p[0] - 3 * f, p[1] - 3 * f, p[0] + 3 * f, p[1] + 3 * f], fill=brown)
    for c in atlas['connections']:
        a, b = lines[c['a']], lines[c['b']]
        if a['zone'] in zones and not c['loose']:
            dr.line([tuple(screen(zones[e['zone']], [[e['x'], e['z']]])[0]) for e in (a, b)], fill=pink, width=round(1.5 * f))
    for ln in atlas['lines']:
        if ln['zone'] in zones:
            z, p, d = zones[ln['zone']], np.array([ln['x'], ln['z']]), np.array(ln['dir'])
            half = np.array([-d[1], d[0]]) * max(ln['width'], 12 / k / 6) / 2
            col = pink if ln['conn'] is not None else (110, 110, 110, 255)
            dr.line([tuple(q) for q in screen(z, [p - half, p + half])], fill=col, width=round(2 * f))
            dr.line([tuple(q) for q in screen(z, [p, p + d * 2.5 / k])], fill=col, width=round(1.5 * f))
    try:
        font = ImageFont.truetype('arialbd.ttf', round(13 * f))
    except OSError:
        font = ImageFont.load_default()
    for z in zones.values():
        p = screen(z, [z['center']])[0]
        dr.text(tuple(p), z['name'], fill=(19, 36, 46, 255), font=font, anchor='mm', stroke_width=2,
                stroke_fill=(251, 251, 242, 255))
    canvas.convert('RGB').save(out, quality=88)
    return W, H


# ---------------------------------------------------------------------------
# Zones, read in worker processes.
# ---------------------------------------------------------------------------

WORK = {}


def work_init(opt, cfg, d, spots, spare):
    WORK.update(opt=opt, cfg=cfg, d=d, spots=spots, spare=spare,
                files=mesh.Files(game=opt.game, overlays=[opt.overlay]))


def read_zone(z):
    """Everything about one zone but its place: its lines, landings and maps
    with their walkable ground, which maps the patchwork shows, its centre
    and extent, and the floor of each of its ends of 'ways' (WORK's spare)."""
    opt, cfg, d = WORK['opt'], WORK['cfg'], WORK['d']
    lines, lands, missing = zone_lines(z, rid.zone_rid(z, WORK['files']), d)
    m = mesh.zone_mesh(z, os.path.join(opt.cache, 'mesh'), WORK['files'])
    pts = WORK['spots'].get(z, np.zeros((0, 4)))
    ends = WORK['spare'].get(z, [])
    seeds = [tuple(p) for p in pts[:, [0, 2]]]
    seeds += [(ln['x'], ln['z']) for ln in lines] + [(e['pos'][0], e['pos'][2]) for e in lands.values()]
    seeds += [(x, zz) for x, _, zz in ends]
    sheets = zone_sheets(z, d, cfg, opt, m, seeds, opt.cache)
    for ln in lines:
        ln['floor'] = floor_at(m, ln['x'], ln['y'], ln['z'], sheets) if sheets else 0
    r = dict(id=z, name=zone_name(z, d, cfg), region=zone_region(z, d, cfg), kind=gd.kind(d['settings'][z][0]),
             lines=lines, lands=lands, missing=missing, seeds=seeds, sheets=sheets,
             floors=[floor_at(m, *p, sheets) if sheets else 0 for p in ends])

    # which maps the patchwork shows, and the zone's centre and extent
    nl = {}
    for ln in lines:
        nl[ln['floor']] = nl.get(ln['floor'], 0) + 1
    ov = pick_overview(sheets, nl, cfg.get('overview', {}).get(str(z))) if sheets else []
    r['overview'] = {s['key'] for s in ov}
    got = []
    for s in ov:
        if s['walk'] is not None:
            v, u = np.nonzero(s['walk'])
            got.append(np.stack(zone_xy(s['row'], u + 0.5, v + 0.5), -1))
    if got:
        P = np.concatenate(got)
        r['centre'], lo, hi = P.mean(0), P.min(0) - MARGIN, P.max(0) + MARGIN
    elif ov:
        a, b = np.array(zone_xy(ov[0]['row'], 16, 496)), np.array(zone_xy(ov[0]['row'], 496, 16))
        r['centre'], lo, hi = (a + b) / 2, np.minimum(a, b), np.maximum(a, b)
    else:
        q = np.array(seeds or [(0.0, 0.0)])
        r['centre'], lo, hi = q.mean(0), q.min(0) - 50, q.max(0) + 50
    r['extent'] = [float(lo[0]), float(lo[1]), float(hi[0]), float(hi[1])]
    for ln in lines:
        ln['dir'] = way_out(ln, lands, r['centre'])
    r['ground'] = ground_of(ov, lines)
    return r


def draw_sheet(job):
    """Writes one sheet's picture, and its thumb if the patchwork shows it;
    ( key, size )."""
    z, s, seeds, thumb, site, opt = job
    img, small = os.path.join(site, 'img', s['key'] + '.webp'), os.path.join(opt.out, 'thumb', s['key'] + '.webp')
    if not (opt.no_images and os.path.exists(img)):
        m = None
        if s['source'] == 'mesh':
            m = mesh.zone_mesh(z, os.path.join(opt.cache, 'mesh'), WORK['files'])
        size = picture(s, m, seeds, os.path.dirname(img), opt)
        if os.path.exists(small):
            os.remove(small)
    else:
        with Image.open(img) as im:
            size = im.size
    if thumb and not os.path.exists(small):
        os.makedirs(os.path.dirname(small), exist_ok=True)
        with Image.open(img) as im:
            f = min(1.0, THUMB / max(im.size))
            im.convert('RGBA').resize((round(im.size[0] * f), round(im.size[1] * f)), Image.LANCZOS).save(
                small, 'WEBP', quality=95, method=4)
    return s['key'], size


def sprites(keys, name, opt):
    """Packs the thumbs of a layer's sheets into site/thumb/<name>-<n>.webp,
    SPRITE x SPRITE to a picture, so the viewer fetches a few files, not
    hundreds; { key: dict(src, x, y, w, h) }."""
    out, step = {}, SPRITE * SPRITE
    folder = os.path.join(opt.out, 'site', 'thumb')
    os.makedirs(folder, exist_ok=True)
    for n in range(0, len(keys), step):
        file = f'{name}-{n // step + 1}.webp'
        some = keys[n:n + step]
        rows = -(-len(some) // SPRITE)
        big = Image.new('RGBA', (SPRITE * THUMB, rows * THUMB), (0, 0, 0, 0))
        for i, key in enumerate(some):
            x, y = i % SPRITE * THUMB, i // SPRITE * THUMB
            with Image.open(os.path.join(opt.out, 'thumb', key + '.webp')) as im:
                big.paste(im.convert('RGBA'), (x, y))
                out[key] = dict(src='thumb/' + file, x=x, y=y, w=im.size[0], h=im.size[1])
        big.save(os.path.join(folder, file), 'WEBP', quality=opt.quality, method=6)
    return out


# ---------------------------------------------------------------------------
# Ways: what links two zones besides a zone line.
# ---------------------------------------------------------------------------

def load_ways(path, d, inside, server):
    """[ dict(kind, a, b, oneway) ], a and b (zone, x, y, z), from the ways
    file: an end is [zone, x, y, z] or the name of a dock in transport.sql,
    and an entry with 'table' stands for every Cavernous Maw pair in the
    server's maws.lua.  Only those with both ends in the atlas."""
    out = []
    if not path or not os.path.exists(path):
        return out
    docks = gd.docks(server)
    with open(path, encoding='utf8') as fh:
        rows = json.load(fh)
    for w in rows:
        if w.get('table') == 'maws':
            maws = gd.maws(server)
            # each maw's entry says where it sets the player down on the far
            # side, so a maw stands where its far side's entry points
            out += [dict(kind=w['kind'], a=(z, *maws[to][:3]), b=(to, *maws[z][:3]), oneway=False)
                    for z, (_, _, _, to) in sorted(maws.items()) if to in maws and maws[to][3] == z and z > to]
            continue
        a, b = (docks[w[k]] if isinstance(w[k], str) else (int(w[k][0]), *map(float, w[k][1:])) for k in ('a', 'b'))
        out.append(dict(kind=w['kind'], a=a, b=b, oneway=bool(w.get('oneway'))))
    return [w for w in out if w['a'][0] in inside and w['b'][0] in inside]


# ---------------------------------------------------------------------------
# Layers: the zones drawn on one canvas, and where they go on it.
# ---------------------------------------------------------------------------

def assign_layers(cfg, zones, d):
    """{ zone: index of its layer }: the first layer that lists the zone or
    whose 'match' its server name fits, else the first layer with neither."""
    layers = cfg.get('layers') or [dict(name='Zones')]
    rest = next((i for i, y in enumerate(layers) if 'zones' not in y and 'match' not in y), 0)
    out = {}
    for z in zones:
        out[z] = next((i for i, y in enumerate(layers) if z in y.get('zones', ())
                       or ('match' in y and re.search(y['match'], d['settings'][z][1]))), rest)
    return layers, out


def recentre(pose, c1, c2):
    """The pose about centre c2 that puts points where 'pose' about c1 does."""
    t = S.place(pose, c1, c2) - np.asarray(c2, float)
    return (pose[0], float(t[0]), float(t[1]))


def counterpart(z, d):
    """The present-day zone a [S] zone is the past of, or None."""
    name = d['settings'][z][1]
    if not name.endswith('_[S]'):
        return None
    return next((q for q, (_, n) in d['settings'].items() if n == name[:-4]), None)


def zone_conns(Z, zones, ways, cfg, pull):
    """The connections between these zones as solve() takes them: their
    zone lines both ways, then the ways of a kind in 'pull'."""
    sopt, slack, ignore = cfg.get('solve', {}), cfg.get('slack', {}), set(cfg.get('ignore', []))
    std = sopt.get('slack', S.DEFAULTS['slack'])
    out = []
    for a, b in pair([ln for z in zones for ln in Z[z]['lines']], set(zones)):
        if a['id'] in ignore or b['id'] in ignore:
            continue
        w = S.weight(Z[a['zone']]['kind'], Z[b['zone']]['kind'], sopt.get('weight'))
        out.append(dict(za=a['zone'], zb=b['zone'], a=a['id'], b=b['id'], pa=(a['x'], a['z']), pb=(b['x'], b['z']),
                        da=a['dir'], db=b['dir'], weight=w, loose=False,
                        slack=float(slack.get(a['id'], slack.get(b['id'], std)))))
    # a zone pair's connections that can't all be right at once: the largest
    # set that can be pulls, the rest are loose
    by_pair = {}
    for c in out:
        by_pair.setdefault((c['za'], c['zb']), []).append(c)
    for group in by_pair.values():
        keep = set(S.consistent(group, 2 * group[0]['slack']))
        for i, c in enumerate(group):
            if i not in keep:
                c['loose'] = True
                c['weight'] *= sopt.get('loose', S.DEFAULTS['loose'])
    lines = len(out)
    zs = set(zones)
    for i, w in enumerate(ways):
        (za, xa, _, ya), (zb, xb, _, yb) = w['a'], w['b']
        if w['kind'] in pull and za in zs and zb in zs and not w['oneway']:
            out.append(dict(za=za, zb=zb, a=f'w{i}', b=f'w{i}', pa=(xa, ya), pb=(xb, yb), da=None, db=None,
                            weight=S.weight(Z[za]['kind'], Z[zb]['kind'], sopt.get('weight')), loose=False, slack=std))
    return out, lines


def pack(Z, zones, conns, poses, gap=100.0):
    """Moves the parts of a layer nothing places against each other (no
    connection, no world map) into rows, largest first, so that no part's
    maps lie on another's; changes poses."""
    def corners(z):
        out = [[e[i], e[j]] for e in [Z[z]['extent']] for i in (0, 2) for j in (1, 3)]
        for s in Z[z]['sheets']:
            if s['key'] in Z[z]['overview']:
                k = s['row']['scale'] / 5.0
                x, zz = s['row']['ox'] / k, -s['row']['oy'] / k
                out += [[x + i, zz - j] for i in (0, 512 / k) for j in (0, 512 / k)]
        return S.place(poses[z], Z[z]['centre'], out)
    parts = []
    for part in S.parts(zones, [dict(c, loose=False, far=False) for c in conns]):
        w = np.concatenate([corners(z) for z in part])
        parts.append((part, w.min(0), w.max(0)))
    parts.sort(key=lambda p: -float(np.prod(p[2] - p[1])))
    width = 1.5 * math.sqrt(sum(float(np.prod(hi - lo + gap)) for _, lo, hi in parts))
    x = z0 = depth = 0.0
    for part, lo, hi in parts:
        if x > 0 and x + hi[0] - lo[0] > width:
            x, z0, depth = 0.0, z0 - depth - gap, 0.0
        for z in part:
            th, tx, tz = poses[z]
            poses[z] = (th, tx + x - lo[0], tz + z0 - hi[1])
        x += hi[0] - lo[0] + gap
        depth = max(depth, hi[1] - lo[1])


def lay_out(layer, zones, Z, ways, cfg, d, opt, done, say):
    """{ zone: pose } for a layer, its connections and their report.  'done'
    is { layer name: (poses, connections, report) } of those already laid
    out, for a layer drawn 'like' one of them."""
    sopt = cfg.get('solve', {})
    conns, lines = zone_conns(Z, zones, ways, cfg, layer.get('pull', ['door']))
    centres, kinds = {z: tuple(Z[z]['centre']) for z in zones}, {z: Z[z]['kind'] for z in zones}
    grounds = {z: Z[z]['ground'] for z in zones if kinds[z] in tuple(sopt.get('apart_kinds', APART))}
    opts = {k: v for k, v in sopt.items() if k not in ('apart_kinds', 'weight', 'loose')}
    pins = {}
    prev = opt.pin_from or os.path.join(opt.out, 'site', 'data', 'atlas.json')
    if (opt.pin or opt.pin_from) and os.path.exists(prev):
        with open(prev, encoding='utf8') as fh:
            for pz in json.load(fh)['zones']:
                p = pz['pose']
                if pz['id'] in kinds and pz['id'] not in set(cfg.get('unpin', [])):
                    pins[pz['id']] = recentre((p['theta'], p['tx'], p['tz']), (p['cx'], p['cz']), centres[pz['id']])
    world, by_region = {}, []
    if layer.get('points'):
        wp = world_points(os.path.join(ADDON, cfg.get('world') or 'lib/points.lua'), layer['points'])
        linked = {c[k] for c in conns if not c['loose'] for k in ('za', 'zb')}
        for z in zones:
            p = wp.get(plain(cfg.get('point_names', {}).get(str(z), Z[z]['name'])))
            q = wp.get(plain(Z[z]['region']))
            if p:
                world[z] = (*p, 1.0)
            elif q and z not in linked:
                # a region's point is too rough for a zone its links place
                world[z] = (*q, 2.0)
                by_region.append(z)
    moves, frame = [], {}
    t0 = time.time()
    if layer.get('like'):
        # the same lands at another time: each zone where its counterpart is
        # (they share their coordinates), the others by their connections;
        # what is a long way through there is here too
        base, _, was = done[layer['like']]
        twin = {z: counterpart(z, d) for z in zones}
        for z in zones:
            if twin[z] in base:
                pins[z] = recentre(base[twin[z]], Z[twin[z]]['centre'], centres[z])
        far = {frozenset((r['za'], r['zb'])) for r in was if r['far']}
        for c in conns:
            if frozenset((twin[c['za']], twin[c['zb']])) in far:
                c['far'] = True
                c['weight'] *= S.DEFAULTS['loose']
        poses, report = S.solve(zones, centres, kinds, conns, None, opts, pins, grounds, moves)
    else:
        parts = [zones] if world else S.parts(zones, [dict(c, loose=False) for c in conns])
        poses, reports = {}, {}
        for part in parts:
            part = sorted(part)
            mine = [c for c in conns if c['za'] in part]
            anchor = layer.get('anchor') if layer.get('anchor') in part else \
                max(part, key=lambda z: sum(z in (c['za'], c['zb']) for c in mine))
            P, rep = S.solve(part, centres, kinds, mine, anchor, opts, pins, grounds, moves, world, frame)
            poses.update(P)
            reports.update(zip(map(id, mine), rep))
        report = [reports[id(c)] for c in conns]
        if not world:
            pack(Z, zones, conns, poses)

    # the report
    name = {z: Z[z]['name'] for z in zones}
    say(f"\n== {layer['name']}: {len(zones)} zones, {lines} connections, {len(conns) - lines} doors that pull "
        f"({time.time() - t0:.0f} s)")
    joined = sum(r['gap'] <= r['slack'] + 1 for r in report)
    say(f'   {joined} of {len(report)} join within their slack')
    for c, r in sorted(zip(conns, report), key=lambda cr: -cr[1]['gap']):
        flag = 'assumed travel' if r['gap'] > r['slack'] + 1 else 'joins'
        flag += ' (loose)' if c['loose'] else ' (a long way through)' if r['far'] else ''
        face = '    -' if r['facing'] is None else f"{r['facing']:5.1f}"
        say(f"   {r['gap']:6.1f} yalms  facing {face} deg  {name[r['za']]} ({r['a']}) - {name[r['zb']]} ({r['b']})  {flag}")
    for z in zones:
        if abs(poses[z][0]) > math.radians(3):
            say(f'   {name[z]} turned {math.degrees(poses[z][0]):+.1f} deg')
    if world:
        held = S.core(zones, kinds, [dict(c, far=r['far']) for c, r in zip(conns, report)], layer['anchor'])
        say('   placed by their borders alone: ' + ', '.join(name[z] for z in zones if z in held))
        off = {z: math.hypot(*(np.array(centres[z]) + poses[z][1:] - frame['at'][z])) for z in zones
               if z in frame.get('at', {})}
        for z in sorted(off, key=lambda z: -off[z]):
            say(f"   {off[z]:6.0f} yalms from its world-map place: {name[z]}{' (core)' if z in held else ''}")
        for z in by_region:
            say(f"   {name[z]}: no world-map point of its own, placed by {Z[z]['region']}'s")
        for z in zones:
            if z not in world:
                say(f'   {name[z]}: not on the world map, placed by its links')
    for m_ in moves:
        say('   ' + m_)
    for a, b, share, deep in S.overlaps(poses, centres, grounds, sopt.get('apart_tol'),
                                        S.ground_pairs(grounds, kinds, conns)):
        if share >= 0.01:
            say(f'   {name[a]} lies {share:.0%} over {name[b]} (up to {deep:.0f} yalms in)')
    return poses, conns[:lines], report


# ---------------------------------------------------------------------------
# Main.
# ---------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--config', default=os.path.join(HERE, 'atlas.json'))
    ap.add_argument('--out', default=os.path.join(HERE, 'build'))
    ap.add_argument('--server', default='R:/CatsEyeXI-Dev/catseyexi')
    ap.add_argument('--dll', default=os.path.join(CLIENT, 'Game', 'FINAL FANTASY XI', 'FFXiMain.dll'))
    ap.add_argument('--game', default=os.path.join(CLIENT, 'Game', 'FINAL FANTASY XI'))
    ap.add_argument('--overlay', default=os.path.join(CLIENT, 'Ashita', 'polplugins', 'DATs', 'catseyexi'))
    ap.add_argument('--originals', default='G:/test', help="the game's own maps, <zone>_<map>.png")
    ap.add_argument('--archive', default='G:/test/not_warp_upscales', help='upscales not in assets/zones')
    ap.add_argument('--check', action='store_true', help="check each map's scale against its mesh (slow; cached)")
    ap.add_argument('--pin', action='store_true', help="keep the zones of the last build where they were")
    ap.add_argument('--pin-from', help="keep the zones where this atlas.json (a saved build's) had them")
    ap.add_argument('--no-images', action='store_true', help='keep the pictures already in the site')
    ap.add_argument('--only', help='lay out and report this layer (and what it is like) and stop')
    ap.add_argument('--max-px', type=int, default=2048)
    ap.add_argument('--quality', type=int, default=80)
    ap.add_argument('--jobs', type=int, default=min(8, os.cpu_count() or 4))
    opt = ap.parse_args()
    opt.cache = os.path.join(opt.out, 'cache')
    site = os.path.join(opt.out, 'site')
    with open(opt.config, encoding='utf8') as fh:
        cfg = json.load(fh)

    d = load(opt)
    zones = scope(cfg, d)
    inside = set(zones)
    layers, layer_of = assign_layers(cfg, zones, d)
    wpath = cfg.get('ways')
    ways = load_ways(os.path.join(os.path.dirname(os.path.abspath(opt.config)), wpath) if wpath else None,
                     d, inside, opt.server)
    if opt.only:
        want = {opt.only} | {y.get('like') for y in layers if y['name'] == opt.only}
        zones = [z for z in zones if layers[layer_of[z]]['name'] in want]
        inside = set(zones)
        ways = [w for w in ways if w['a'][0] in inside and w['b'][0] in inside]
    print(f"{len(zones)} zones: " + ', '.join(f"{sum(layer_of[z] == i for z in zones)} in {y['name']}"
                                              for i, y in enumerate(layers)), flush=True)
    spots = walk.spots(opt.server)
    spare = {}
    for w in ways:
        for k in 'ab':
            spare.setdefault(w[k][0], []).append(tuple(w[k][1:]))
    Z = {}
    os.makedirs(os.path.join(opt.cache, 'mesh'), exist_ok=True)
    with Pool(opt.jobs, initializer=work_init, initargs=(opt, cfg, d, spots, spare)) as pool:
        for r in pool.imap(read_zone, zones):
            z = r['id']
            Z[z] = r
            print(f"{z:4d} {r['name']:28s} {r['kind']:8s} {len(r['lines'])} lines  maps "
                  + ', '.join(f"{s['key']}({s['source']}{'' if s['walk'] is not None else ', no ground'})"
                              for s in r['sheets'])
                  + (f"  [no box for {', '.join(r['missing'])}]" if r['missing'] else ''), flush=True)
        for w in ways:
            for k in 'ab':
                z = w[k][0]
                w['floor_' + k] = Z[z]['floors'][spare[z].index(tuple(w[k][1:]))]

        # poses, a layer at a time (one 'like' another after it)
        text, done = [], {}

        def say(s):
            text.append(s)
            print(s, flush=True)
        for i in sorted(range(len(layers)), key=lambda i: 'like' in layers[i]):
            zs = [z for z in zones if layer_of[z] == i]
            if zs:
                done[layers[i]['name']] = lay_out(layers[i], zs, Z, ways, cfg, d, opt, done, say)
        if opt.only:
            return
        poses = {z: p for P, _, _ in done.values() for z, p in P.items()}
        conns = [c for _, C, _ in done.values() for c in C]
        report = [r for _, C, rep in done.values() for r in rep[:len(C)]]

        # the scale check
        checks = scale_checks({z: r['sheets'] for z, r in Z.items()}, opt, spots, opt.check)

        # the site: the viewer, the pictures, the data
        if os.path.isdir(os.path.join(HERE, 'web')):
            os.makedirs(site, exist_ok=True)
            for f in os.listdir(os.path.join(HERE, 'web')):
                if f.endswith(('.html', '.js', '.css')):
                    shutil.copy2(os.path.join(HERE, 'web', f), os.path.join(site, f))
        jobs = [(z, dict(s, walk=s['walk'] if s['source'] == 'mesh' else None), Z[z]['seeds'],
                 s['key'] in Z[z]['overview'], site, opt) for z in zones for s in Z[z]['sheets']]
        sizes = dict(pool.imap_unordered(draw_sheet, jobs))
    keep = {s['key'] for z in zones for s in Z[z]['sheets']}
    shown = {k for z in zones for k in Z[z]['overview']}
    thumbs = {}
    for i, y in enumerate(layers):
        thumbs.update(sprites([s['key'] for z in zones if layer_of[z] == i for s in Z[z]['sheets']
                               if s['key'] in Z[z]['overview']], slug(y['name']), opt))
    for folder, want in ((os.path.join(site, 'img'), {k + '.webp' for k in keep}),
                         (os.path.join(site, 'thumb'), {os.path.basename(t['src']) for t in thumbs.values()}),
                         (os.path.join(opt.out, 'thumb'), {k + '.webp' for k in thumbs})):
        for f in os.listdir(folder):
            if f not in want:
                os.remove(os.path.join(folder, f))
    conn_ix = {}
    for i, c in enumerate(conns):
        conn_ix[c['a']] = conn_ix[c['b']] = i
    out_zones, outlines = [], {}
    slugs = {slug(y['name']) for y in layers} | {'patchwork'}
    for z in zones:
        r = Z[z]
        th, tx, tz = poses[z]
        sheets = []
        for s in r['sheets']:
            row, size = s['row'], sizes[s['key']]
            k = row['scale'] / 5.0
            if s['walk'] is not None:
                outlines[s['key']] = polygons(s['walk'], row)
            sheets.append(dict(
                key=s['key'], floor=s['floor'],
                label=cfg.get('map_names', {}).get(s['key'])
                or (f"Map {s['row']['place']}" if s['source'] != 'mesh' else 'Drawn from the mesh'),
                img=f"img/{s['key']}.webp", thumb=thumbs.get(s['key']),
                w=size[0], h=size[1],
                x0=round(row['ox'] / k, 3), z0=round(-row['oy'] / k, 3), ppy=round(size[0] * k / 512.0, 6),
                overview=s['key'] in r['overview'], source=s['source'],
                scale_check=check_text(checks.get(s['key'])),
                clip=polygons(s['walk'], row, grow=MARGIN, eps=2.0) if s['walk'] is not None else []))
        sl = slug(r['name'])
        while sl in slugs:
            sl += '-' + str(z)
        slugs.add(sl)
        out_zones.append(dict(
            id=z, slug=sl, name=r['name'], region=r['region'], kind=r['kind'], layer=slug(layers[layer_of[z]]['name']),
            pose=dict(theta=round(th, 6), tx=round(tx, 3), tz=round(tz, 3),
                      cx=round(float(r['centre'][0]), 3), cz=round(float(r['centre'][1]), 3)),
            center=[round(float(r['centre'][0]), 1), round(float(r['centre'][1]), 1)],
            extent=[round(v, 1) for v in r['extent']], sheets=sheets))
    out_lines, outside = [], {}
    for ln in (ln for z in zones for ln in Z[z]['lines']):
        sx, _, sz = ln['size']
        out_lines.append(dict(id=ln['id'], zone=ln['zone'], to=ln['to'], floor=ln['floor'],
                              x=round(ln['x'], 2), z=round(ln['z'], 2), width=round(max(sx, sz), 1),
                              dir=[round(float(ln['dir'][0]), 4), round(float(ln['dir'][1]), 4)],
                              land=[round(ln['land'][0], 2), round(ln['land'][1], 2)],
                              conn=conn_ix.get(ln['id'])))
        if ln['to'] not in inside and ln['to'] in d['settings']:
            outside[str(ln['to'])] = dict(name=zone_name(ln['to'], d, cfg), region=zone_region(ln['to'], d, cfg))
    out_ways = [dict(id=f'w{i}', kind=w['kind'], oneway=w['oneway'], **{
        k: dict(zone=w[k][0], x=round(w[k][1], 1), z=round(w[k][3], 1), floor=w['floor_' + k]) for k in 'ab'})
        for i, w in enumerate(ways)]
    order = {region_label(r, cfg): i for i, r in enumerate(d['region_order'])}
    regions = sorted({Z[z]['region'] for z in zones}, key=lambda r: (order.get(r, 999), r))
    atlas = dict(title=cfg.get('title', 'Zone atlas'), built=datetime.date.today().isoformat(),
                 layers=[dict(id=slug(y['name']), name=y['name']) for i, y in enumerate(layers)
                         if any(layer_of[z] == i for z in zones)],
                 regions=regions, zones=out_zones, lines=out_lines,
                 connections=[dict(a=c['a'], b=c['b'], gap=round(r_['gap'], 1), slack=c['slack'],
                                   loose=c['loose'] or r_['far']) for c, r_ in zip(conns, report)],
                 ways=out_ways, outside=outside)
    os.makedirs(os.path.join(site, 'data'), exist_ok=True)
    for name, data in (('atlas', atlas), ('outlines', outlines)):
        with open(os.path.join(site, 'data', name + '.json'), 'w', encoding='utf8') as fh:
            json.dump(data, fh, separators=(',', ':'))

    for ln in out_lines:
        if ln['conn'] is None and ln['to'] in inside:
            say(f"   one way: {Z[ln['zone']]['name']} {ln['id']} -> {Z[ln['to']]['name']}")
    for z, name in outside.items():
        say(f"   leads out of the atlas: {name['name']} ({z})")
    apart = S.parts(zones, [dict(za=ln['zone'], zb=ln['to']) for ln in out_lines if ln['to'] in inside]
                    + [dict(za=w['a']['zone'], zb=w['b']['zone']) for w in out_ways])
    say(f'   {len(apart)} part(s) once ships, doors and warps are counted'
        + ''.join('; cut off: ' + ', '.join(Z[z]['name'] for z in sorted(p)) for p in apart[1:]))
    for k_, r_ in sorted(checks.items()):
        if k_ in keep:
            t = check_text(r_) or {}
            say(f"   scale {k_:8s} art {t.get('art')}  mesh {t.get('mesh')} ({t.get('scale')})"
                f"  spots on mesh {r_.get('on_mesh')}")
    with open(os.path.join(opt.out, 'report.txt'), 'w', encoding='utf8') as fh:
        fh.write('\n'.join(text) + '\n')
    for y in atlas['layers']:
        W, H = preview(atlas, y['id'], site, os.path.join(opt.out, f"preview-{y['id']}.jpg"))
        print(f"preview-{y['id']}.jpg {W}x{H}")
    n, size = 0, 0
    for root, _, fs in os.walk(site):
        n += len(fs)
        size += sum(os.path.getsize(os.path.join(root, f)) for f in fs)
    print(f'site: {site}  {n} files, {size / 1e6:.0f} MB')


if __name__ == '__main__':
    main()
