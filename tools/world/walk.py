"""UberMap world patchwork - the ground a player can walk, from the mesh.

A zone's collision goes on well past where anyone can walk: the land past a
zone line, the hills behind an invisible wall.  Its ground faces up all the
same, so ground alone is the zone and its surroundings.  The walkable part is
what can be reached on foot from where the server puts players, NPCs and
monsters, without crossing a wall: a flood over the ground, walls cut out,
from those spots.

The spots double as the check that the mesh is in the server's yalms: each
should stand on a triangle of the mesh, at its height.
"""

import os
import re
from collections import defaultdict

import numpy as np
import cv2
from scipy import ndimage

import mesh


def zone_of(entity_id):
    return (entity_id >> 12) & 0xFFF


def spots(server):
    """{ zone: float array (n, 4) of x, height, z, kind } of where the server
    puts someone: kind 0 a zone line's arrival, 1 an NPC with a name, 2 a
    monster's spawn; less the ones parked at 0, 0, 0 or 1, 1, 1 (not placed).
    Height is the server's y (smaller is higher)."""
    out = defaultdict(list)
    sql = os.path.join(server, 'sql')
    text = open(os.path.join(sql, 'zonelines.sql'), encoding='utf8').read()
    for m in re.finditer(r"VALUES \(\d+,\d+,(\d+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+),", text):
        out[int(m[1])].append((float(m[2]), float(m[3]), float(m[4]), 0))
    text = open(os.path.join(sql, 'npc_list.sql'), encoding='utf8', errors='replace').read()
    for m in re.finditer(r"VALUES \((\d+),'([^']*)','[^']*',\d+,(-?[\d.]+),(-?[\d.]+),(-?[\d.]+),", text):
        name = m[2]
        if name.startswith('_') or name.startswith('NPC[') or name.startswith('blank'):
            continue
        out[zone_of(int(m[1]))].append((float(m[3]), float(m[4]), float(m[5]), 1))
    text = open(os.path.join(sql, 'mob_spawn_points.sql'), encoding='utf8', errors='replace').read()
    for m in re.finditer(r"VALUES \((\d+),\d+,'[^']*','[^']*',\d+,(-?[\d.]+),(-?[\d.]+),(-?[\d.]+),", text):
        out[zone_of(int(m[1]))].append((float(m[2]), float(m[3]), float(m[4]), 2))
    res = {}
    for z, pts in out.items():
        a = np.array(pts, np.float64)
        xyz = a[:, :3]
        parked = (np.abs(xyz).sum(1) < 0.01) | (np.abs(xyz - 1).sum(1) < 0.01)
        res[z] = a[~parked]
    return res


def heights_at(m, x, z):
    """The heights (up) of every mesh triangle over the point x, z."""
    tris = m['tris']
    lo, hi = tris[:, :, [0, 2]].min(1), tris[:, :, [0, 2]].max(1)
    sel = np.nonzero((lo[:, 0] <= x) & (hi[:, 0] >= x) & (lo[:, 1] <= z) & (hi[:, 1] >= z))[0]
    if not len(sel):
        return np.zeros(0)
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
    return h[inside]


def on_mesh(m, pts, tol=2.5):
    """For spots (x, server y, z): how far each is from the nearest mesh
    surface straight above or below it (inf if none), with the mesh's height
    taken as -y (the server's y grows downward).  And the share within tol."""
    d = np.full(len(pts), np.inf)
    for i, (x, y, z) in enumerate(pts[:, :3]):
        h = heights_at(m, x, z)
        if len(h):
            d[i] = np.abs(h - (-y)).min()
    return d, float((d <= tol).mean()) if len(d) else float('nan')


def walkable(m, row, up, seeds_xz, floor_any=False, close=2):
    """The walkable ground of map 'row' on its own grid, 512*up across: the
    floor cells of mesh.cells() (floors cut wherever they climb more than a
    walkable step, so a bank's flat top or the field behind a wall is a cell
    of its own) that hold a seed (x, z), with the holes in them filled (a
    tree, a house) and gaps under 'close' cells closed.  floor_any: take every
    triangle as this map's (a zone whose pieces name no map)."""
    S = 512 * up
    if floor_any:
        m = dict(m, map=np.full(len(m['tris']), int(row['floor']), np.int16))
    lab = mesh.cells(m, row, up=up)
    # cells() numbers the floor cells first; a steep cell is any other.  Tell
    # them apart by the height jump rule: floor cells are where cells() saw a
    # floor triangle on top.
    tris = m['tris']
    ny = mesh.normals(tris)[:, 1]
    if not len(seeds_xz):
        return np.zeros((S, S), bool)
    c, r = map_frame(row, up)(seeds_xz[:, 0], seeds_xz[:, 1])
    c, r = np.round(c).astype(int), np.round(r).astype(int)
    floor = _floor_mask(m, row, up)
    keep = set()
    for ci, ri in zip(c, r):
        if not (0 <= ri < S and 0 <= ci < S):
            continue
        win_l = lab[max(ri - 2, 0):ri + 3, max(ci - 2, 0):ci + 3]
        win_f = floor[max(ri - 2, 0):ri + 3, max(ci - 2, 0):ci + 3]
        ids = win_l[(win_l > 0) & win_f]
        if len(ids):
            keep.add(int(np.bincount(ids).argmax()))
    if not keep:
        return np.zeros((S, S), bool)
    reach = np.isin(lab, list(keep))
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * close + 1, 2 * close + 1))
    reach = cv2.morphologyEx(reach.astype(np.uint8), cv2.MORPH_CLOSE, k) > 0
    return ndimage.binary_fill_holes(reach)


def _floor_mask(m, row, up, slope=0.7):
    """Where the map's top surface is a floor (cells()'s rule), 512*up."""
    S = 512 * up
    tris = m['tris']
    ny = mesh.normals(tris)[:, 1]
    k = row['scale'] / 5.0
    mx = (tris[..., 0] * k - row['ox']) * up
    my = (-tris[..., 2] * k - row['oy']) * up
    P = np.stack([mx, my], -1)
    on = (m['map'] == int(row['floor'])) & ((P > -S) & (P < 2 * S)).all((1, 2)) & (ny > -slope)
    idx = np.nonzero(on)[0]
    out = np.zeros((S, S), np.int8)
    if not len(idx):
        return out.astype(bool)
    pts = np.round(P * 16).astype(np.int32)
    order = idx[np.argsort(tris[idx, :, 1].max(1))]
    for i in order:
        v = 1 if ny[i] >= slope else 0
        cv2.fillConvexPoly(out, pts[i], v, lineType=cv2.LINE_8, shift=4)
        if not v:
            cv2.polylines(out, [pts[i]], True, 0, 1, lineType=cv2.LINE_8, shift=4)
    return out.astype(bool)


def map_frame(row, up):
    """frame() for a map's own grid, 512*up across."""
    k = row['scale'] / 5.0

    def f(x, z):
        return (x * k - row['ox']) * up, (-z * k - row['oy']) * up
    return f
