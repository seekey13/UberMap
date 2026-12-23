"""UberMap - a zone's collision mesh, for tools/vector.

The game's maps were painted over the zones' own ground, so on some of them
the paint's clear edge is the rim of the ground a player can walk, and the
collision the game walks the player on has that edge too, sharp and exact
where the picture is soft.  A map that says so in maps.json takes its fill's
outline from it where the two agree.  On others the paint has slopes in it,
or a river the collision doesn't follow, so this is per map.

Read from the game's DATs, no game running.  A zone's file is id zone + 100
(83635 + zone from zone 256, Adoulin's, on),
found through VTABLE/FTABLE the way tools/gamemaps.lua finds a map's (CatsEye's
overlay folder first).  Its collision is the chunk of kind 0x1C, which is
scrambled; unscrambled it holds a grid of the zone, each cell a list of
pieces, each piece a mesh and the record that places it: a 4x4 matrix, its
inverse, and the number of the map the piece is drawn on (the floor of the
game's map table, the same number tools/place.lua reads).  The layout is
Vulture's (public domain, in xathei/Pathfinder's dat.cs); the map number is
this file's reading of the record.

Coordinates are the server's: x, h (height, up), z; the map plane is x, z, and
place.lua's to_map puts a spot on the map.
"""

import os
import struct

import numpy as np
import cv2

HERE = os.path.dirname(os.path.abspath(__file__))
CLIENT = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..', '..', '..'))
GAME = os.path.join(CLIENT, 'Game', 'FINAL FANTASY XI')
OVERLAYS = [os.path.join(CLIENT, 'Ashita', 'polplugins', 'DATs', 'catseyexi')]

# The collision's scrambling key, by its header's byte 7.
KEY = bytes([
    0xE2, 0xE5, 0x06, 0xA9, 0xED, 0x26, 0xF4, 0x42, 0x15, 0xF4, 0x81, 0x7F, 0xDE, 0x9A, 0xDE, 0xD0,
    0x1A, 0x98, 0x20, 0x91, 0x39, 0x49, 0x48, 0xA4, 0x0A, 0x9F, 0x40, 0x69, 0xEC, 0xBD, 0x81, 0x81,
    0x8D, 0xAD, 0x10, 0xB8, 0xC1, 0x88, 0x15, 0x05, 0x11, 0xB1, 0xAA, 0xF0, 0x0F, 0x1E, 0x34, 0xE6,
    0x81, 0xAA, 0xCD, 0xAC, 0x02, 0x84, 0x33, 0x0A, 0x19, 0x38, 0x9E, 0xE6, 0x73, 0x4A, 0x11, 0x5D,
    0xBF, 0x85, 0x77, 0x08, 0xCD, 0xD9, 0x96, 0x0D, 0x79, 0x78, 0xCC, 0x35, 0x06, 0x8E, 0xF9, 0xFE,
    0x66, 0xB9, 0x21, 0x03, 0x20, 0x29, 0x1E, 0x27, 0xCA, 0x86, 0x82, 0xE6, 0x45, 0x07, 0xDD, 0xA9,
    0xB6, 0xD5, 0xA2, 0x03, 0xEC, 0xAD, 0x62, 0x45, 0x2D, 0xCE, 0x79, 0xBD, 0x8F, 0x2D, 0x10, 0x18,
    0xE6, 0x0A, 0x6F, 0xAA, 0x6F, 0x46, 0x84, 0x32, 0x9F, 0x29, 0x2C, 0xC2, 0xF0, 0xEB, 0x18, 0x6F,
    0xF2, 0x3A, 0xDC, 0xEA, 0x7B, 0x0C, 0x81, 0x2D, 0xCC, 0xEB, 0xA1, 0x51, 0x77, 0x2C, 0xFB, 0x49,
    0xE8, 0x90, 0xF7, 0x90, 0xCE, 0x5C, 0x01, 0xF3, 0x5C, 0xF4, 0x41, 0xAB, 0x04, 0xE7, 0x16, 0xCC,
    0x3A, 0x05, 0x54, 0x55, 0xDC, 0xED, 0xA4, 0xD6, 0xBF, 0x3F, 0x9E, 0x08, 0x93, 0xB5, 0x63, 0x38,
    0x90, 0xF7, 0x5A, 0xF0, 0xA2, 0x5F, 0x56, 0xC8, 0x08, 0x70, 0xCB, 0x24, 0x16, 0xDD, 0xD2, 0x74,
    0x95, 0x3A, 0x1A, 0x2A, 0x74, 0xC4, 0x9D, 0xEB, 0xAF, 0x69, 0xAA, 0x51, 0x39, 0x65, 0x94, 0xA2,
    0x4B, 0x1F, 0x1A, 0x60, 0x52, 0x39, 0xE8, 0x23, 0xEE, 0x58, 0x39, 0x06, 0x3D, 0x22, 0x6A, 0x2D,
    0xD2, 0x91, 0x25, 0xA5, 0x2E, 0x71, 0x62, 0xA5, 0x0B, 0xC1, 0xE5, 0x6E, 0x43, 0x49, 0x7C, 0x58,
    0x46, 0x19, 0x9F, 0x45, 0x49, 0xC6, 0x40, 0x09, 0xA2, 0x99, 0x5B, 0x7B, 0x98, 0x7F, 0xA0, 0xD0,
])

# A piece's record: 0xC0 bytes, the matrix first, the map's number at +0xA4.
RECORD = 0xC0
# What a cached zone was read by: a change to parse() bumps it.
FORMAT = 3


# ---------------------------------------------------------------------------
# The game's files.
# ---------------------------------------------------------------------------

class Files:
    """The game's folder as the game reads it: an overlay's copy of a file
    before the game's own, tables included."""

    def __init__(self, game=GAME, overlays=OVERLAYS):
        self.roots = [o for o in overlays if os.path.exists(os.path.join(o, 'FTABLE.DAT'))] + [game]
        self.tables = {}
        for n in range(1, 13):
            v, f = ('VTABLE.DAT', 'FTABLE.DAT') if n == 1 else (f'ROM{n}/VTABLE{n}.DAT', f'ROM{n}/FTABLE{n}.DAT')
            v, f = self.read(v), self.read(f)
            if v is not None and f is not None:
                self.tables[n] = (v, f)

    def read(self, rel):
        for r in self.roots:
            p = os.path.join(r, rel)
            if os.path.exists(p):
                with open(p, 'rb') as fh:
                    return fh.read()
        return None

    def rel(self, fid):
        """'ROM/1/41.DAT' for a file id, or None."""
        for n, (v, f) in sorted(self.tables.items()):
            if 0 <= fid < len(v) and v[fid] == n and fid * 2 + 2 <= len(f):
                w = f[fid * 2] | f[fid * 2 + 1] << 8
                return 'ROM%s/%d/%d.DAT' % ('' if n == 1 else n, w // 128, w % 128)
        return None


def chunks(data):
    """(offset, kind, size) of each chunk: a 16-byte head, a name, then a word
    whose low 7 bits are the kind and next 19 the size in 16-byte units."""
    off = 0
    while off + 16 <= len(data):
        w = struct.unpack_from('<I', data, off + 4)[0]
        kind, size = w & 0x7F, ((w >> 7) & 0x7FFFF) * 16
        if size == 0:
            break
        yield off, kind, size
        off += size


def unscramble(d):
    """The collision chunk's body as written: runs of 16 to 23 bytes, picked by
    a key that steps on, are inverted, and each placed model's name XORed."""
    a = np.frombuffer(bytes(d), np.uint8).copy()
    if a[3] != 0x1B:
        return a.tobytes()
    n = int(struct.unpack_from('<I', a, 0)[0]) & 0xFFFFFF
    key, step, pos = KEY[a[7] ^ 0xFF], 0, 8
    while pos < n:
        run = ((key >> 4) & 7) + 16
        if key & 1 and pos + run < n:
            a[pos:pos + run] ^= 0xFF
        step += 1
        key += step
        pos += run
    for i in range(int(struct.unpack_from('<I', a, 4)[0]) & 0xFFFFFF):
        a[0x20 + i * 0x64:0x20 + i * 0x64 + 16] ^= 0x55
    return a.tobytes()


# ---------------------------------------------------------------------------
# The collision.
# ---------------------------------------------------------------------------

def parse(d):
    """The triangles of an unscrambled collision chunk: a dict of
        tris  float32 [N, 3, 3]  world x, h, z of each corner, wound so
                                 the normal (normals()) points out of the
                                 solid: up from a floor, down from a ceiling
        map   int16 [N]          the map the piece is drawn on (-1 unknown)
        surf  uint8 [N]          the top two bits of each of the triangle's four
                                 indices (three corners and its normal): what
                                 the ground is (grass, rock, a river's bed ...)
        see   bool [N]           the piece lets sight through (it blocks only
                                 walking: a fence, a rail)
    A piece the grid lists in several cells is taken once."""
    i32 = lambda o: struct.unpack_from('<i', d, o)[0]
    mesh = i32(8)
    nlists, lists, grid = i32(mesh + 0x08), i32(mesh + 0x0C), i32(mesh + 0x10)
    recs, nrec = i32(mesh + 0x14), i32(mesh + 0x18)
    # The pieces are in the grid's cell lists, stored one after another, each
    # a cell's spot then (record, mesh) pairs, ended by a zero; the grid points
    # into them, but some zones (Port Jeuno) leave the grid empty, so they're
    # read in order.  They end where the grid starts: a layout this doesn't
    # know shows as lists that don't.
    if not (0 < lists < grid <= len(d)):
        return None
    pairs, e = [], lists
    for _ in range(nlists):
        lst = []
        while e < grid and i32(e) != 0:
            lst.append(i32(e))
            e += 4
        e += 4
        pairs += zip(lst[1::2], lst[2::2])
    if e != grid:
        return None
    seen = set()
    tris, maps, surf, see = [], [], [], []
    for rec, geo in pairs:
        if (rec, geo) in seen or not (0 < rec < len(d) and 0 < geo < len(d)):
            continue
        seen.add((rec, geo))
        M = np.frombuffer(d, '<f4', 16, rec).reshape(4, 4).astype(np.float64)
        vo, no, to = i32(geo), i32(geo + 4), i32(geo + 8)
        tc, fl = struct.unpack_from('<hh', d, geo + 12)
        nv = (no - vo) // 12
        if tc <= 0 or nv <= 0:
            continue
        V = np.frombuffer(d, '<f4', nv * 3, vo).reshape(-1, 3).astype(np.float64)
        W = (np.c_[V, np.ones(nv)] @ M)[:, :3]
        W[:, 1] = -W[:, 1]
        R = np.frombuffer(d, '<u2', tc * 4, to).reshape(-1, 4)
        T = np.minimum(R[:, :3] & 0x3FFF, nv - 1)
        # a mirroring placement turns the triangles over: put them back, so
        # a floor faces up and a ceiling down (as the stored normals say)
        if np.linalg.det(M[:3, :3]) < 0:
            T = T[:, ::-1]
        if recs <= rec < recs + nrec * RECORD and (rec - recs) % RECORD == 0:
            enc = struct.unpack_from('<I', d, rec + 0xA4)[0]
            mid = ((enc >> 3) & 7) | (((enc >> 26) & 3) << 3)
        else:
            mid = -1
        tris.append(W[T].astype(np.float32))
        maps.append(np.full(tc, mid, np.int16))
        surf.append(((R[:, 0] >> 14) | (R[:, 1] >> 14) << 2 | (R[:, 2] >> 14) << 4
                     | (R[:, 3] >> 14) << 6).astype(np.uint8))
        see.append(np.full(tc, bool(fl & 1)))
    if not tris:
        return None
    return {'tris': np.concatenate(tris), 'map': np.concatenate(maps), 'surf': np.concatenate(surf),
            'see': np.concatenate(see)}


def zone_file(zone):
    """The file id of a zone's model and collision."""
    return zone + 100 if zone < 256 else 83635 + zone


def zone_mesh(zone, cache=None, files=None):
    """A zone's collision (see parse), or None when the game has none.  Kept as
    <cache>/<zone>.npz, keyed on the DAT's size and time and FORMAT."""
    files = files or Files()
    rel = files.rel(zone_file(zone))
    if rel is None:
        return None
    src = next((os.path.join(r, rel) for r in files.roots if os.path.exists(os.path.join(r, rel))), None)
    if src is None:
        return None
    st = os.stat(src)
    stamp = np.array([st.st_size, int(st.st_mtime), FORMAT], np.int64)
    path = os.path.join(cache, f'{zone}.npz') if cache else None
    if path and os.path.exists(path):
        z = np.load(path)
        if z['stamp'].shape == stamp.shape and np.array_equal(z['stamp'], stamp):
            return {k: z[k] for k in ('tris', 'map', 'surf', 'see')}
    with open(src, 'rb') as fh:
        data = fh.read()
    out = None
    for off, kind, size in chunks(data):
        if kind == 0x1C:
            out = parse(unscramble(data[off + 16:off + size]))
            break
    if out is not None and path:
        os.makedirs(cache, exist_ok=True)
        np.savez_compressed(path, stamp=stamp, **out)
    return out


# ---------------------------------------------------------------------------
# On a map.
# ---------------------------------------------------------------------------

def to_map(row, x, z):
    """World x, z on the map, in its 512 units (tools/place.lua's to_map)."""
    k = float(row['scale']) / 5
    return x * k - float(row['ox']), -(z * k) - float(row['oy'])


def normals(tris):
    n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)


def ground(m, row, up=4, slope=0.5, select=None):
    """The ground of map 'row' (an index.tsv row: zone, floor, scale, ox, oy) as
    a mask 512*up across: every triangle of the map's own pieces that faces up
    by at least 'slope' (the cosine: walls and ceilings left out), filled.
    'select' narrows the triangles further (a bool array over them)."""
    S = 512 * up
    out = np.zeros((S, S), np.uint8)
    if m is None:
        return out.astype(bool)
    tris = m['tris']
    sel = (m['map'] == int(row['floor'])) & (normals(tris)[:, 1] >= slope)
    if select is not None:
        sel &= select
    mx, my = to_map(row, tris[sel, :, 0], tris[sel, :, 2])
    P = np.stack([mx, my], -1) * up
    # only what lands on the map, and not so far off that the fixed-point
    # coordinates overflow
    on = ((P > -S) & (P < 2 * S)).all((1, 2))
    pts = np.round(P[on] * 16).astype(np.int32)
    for p in pts:
        cv2.fillConvexPoly(out, p, 1, lineType=cv2.LINE_8, shift=4)
    return out.astype(bool)


def cells(m, row, up=4, slope=0.7, rise=1.5):
    """The map seen from above, cut into cells along every edge the zone's
    collision has: a label image 512*up across, 0 where the map has none of
    the zone.  What shows from above is the highest of the map's own
    triangles that faces up (a floor) or is too steep to stand on (a slope, a
    wall seen edge on); ceilings, facing down, are seen through.  A floor is
    cut where it climbs more than 'rise' yalms plus a walkable slope's worth
    from one pixel to the next (a ledge, a bridge over a path); each patch of
    slope and wall is a cell of its own.  So the ground a player walks, the
    cliff below it and the plateau above are three cells, and a picture that
    paints any of them has its edge on theirs."""
    S = 512 * up
    lab = np.zeros((S, S), np.int32)
    if m is None:
        return lab
    tris = m['tris']
    ny = normals(tris)[:, 1]
    mx, my = to_map(row, tris[..., 0], tris[..., 2])
    P = np.stack([mx, my], -1) * up
    on = (m['map'] == int(row['floor'])) & ((P > -S) & (P < 2 * S)).all((1, 2)) & (ny > -slope)
    idx = np.nonzero(on)[0]
    if not len(idx):
        return lab
    pts = np.round(P * 16).astype(np.int32)
    # the top triangle under each pixel: all drawn, lowest first.  A wall
    # stood straight up is a line from above, with nothing to fill: its edges
    # are drawn too (an invisible wall at a zone's edge stands on the floor)
    order = idx[np.argsort(tris[idx, :, 1].max(1))]
    floor_tri = np.zeros(len(tris), bool)
    floor_tri[idx] = ny[idx] >= slope
    ids = np.full((S, S), -1, np.int32)
    for i in order:
        cv2.fillConvexPoly(ids, pts[i], int(i), lineType=cv2.LINE_8, shift=4)
        if not floor_tri[i]:
            cv2.polylines(ids, [pts[i]], True, int(i), 1, lineType=cv2.LINE_8, shift=4)
    have = ids >= 0
    floor = have & floor_tri[np.maximum(ids, 0)]
    steep = have & ~floor
    # a floor's height there, from its triangle's plane h = a x + b y + c
    fl = idx[floor_tri[idx]]
    p, h = P[fl], tris[fl, :, 1].astype(np.float64)
    A = np.stack([p[..., 0], p[..., 1], np.ones(p.shape[:2])], -1)
    ok = np.abs(np.linalg.det(A)) > 1e-9
    coef = np.zeros((len(fl), 3))
    coef[ok] = np.linalg.solve(A[ok], h[ok][..., None])[..., 0]
    coef[~ok, 2] = h[~ok].mean(1)
    table = np.zeros((len(tris), 3), np.float32)
    table[fl] = coef
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    c = table[np.maximum(ids, 0)]
    H = np.where(floor, c[..., 0] * xx + c[..., 1] * yy + c[..., 2], np.nan).astype(np.float32)
    del c, xx, yy
    # a pixel is 5 / (scale * up) yalms across; a walkable slope climbs a
    # little more than that over one
    climb = rise + 1.5 * 5 / (float(row['scale']) * up)
    cut = np.zeros((S, S), bool)
    for dy, dx in ((0, 1), (1, 0)):
        jump = np.abs(H[:S - dy, :S - dx] - H[dy:, dx:]) > climb
        cut[:S - dy, :S - dx] |= jump
        cut[dy:, dx:] |= jump
    n1, lab1 = cv2.connectedComponents((floor & ~cut).astype(np.uint8), connectivity=4)
    _, lab2 = cv2.connectedComponents(steep.astype(np.uint8), connectivity=4)
    lab = np.where(lab1 > 0, lab1, np.where(lab2 > 0, lab2 + n1 - 1, 0))
    return lab.astype(np.int32)


def vote(lab, r, share=0.5):
    """The cells (cells()) that mask r paints 'share' of, as one mask."""
    area = np.bincount(lab.ravel())
    inside = np.bincount(lab[r].ravel(), minlength=len(area))
    keep = inside >= share * np.maximum(area, 1)
    keep[0] = False
    return keep[lab]


def disk(r):
    r = max(int(round(r)), 0)
    return cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * r + 1, 2 * r + 1))


def tidy(g, up=4, soft=0.6, speck=1.5):
    """A ground mask as the painter would draw it: the cracks between
    triangles closed, specks and pinholes under 'speck' map units across
    gone, and the edge eased over 'soft' map units, so a cliff's stepped
    faces read as one line."""
    m = cv2.morphologyEx(g.astype(np.uint8), cv2.MORPH_CLOSE, disk(up / 2))
    a = (speck * up) ** 2
    for hole in (False, True):
        n, lab, st, _ = cv2.connectedComponentsWithStats((1 - m) if hole else m, connectivity=4 if hole else 8)
        small = np.nonzero(st[:, cv2.CC_STAT_AREA] < a)[0]
        small = small[small > 0]
        if len(small):
            m[np.isin(lab, small)] = 1 if hole else 0
    if soft > 0:
        m = cv2.GaussianBlur(m.astype(np.float32), (0, 0), soft * up) > 0.5
    return m.astype(bool)


def edge(m):
    m = m.astype(np.uint8)
    return (m - cv2.erode(m, np.ones((3, 3), np.uint8))).astype(bool)


def agreement(r, g, up=4, near=1.5, band=3.0):
    """How well ground g explains mask r's edge: (the share of r's edge that
    runs within 'near' map units of g's edge, the share of the pixels within
    'band' of r's edge where r and g agree).  The first alone favours a ground
    with edges everywhere; the second shows its stray edges up."""
    er, eg = edge(r), edge(g)
    if not er.any() or not eg.any():
        return 0.0, 0.0
    dg = cv2.distanceTransform((~eg).astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    dr = cv2.distanceTransform((~er).astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    b = dr <= band * up
    return float((dg[er] <= near * up).mean()), float((r[b] == g[b]).mean())


def snap(r, g, ink=None, up=4, reach=3.0):
    """Mask r (traced from the picture) with its edge moved onto g's (the
    ground) wherever the two run within 'reach' map units of each other.
    Where they part by more (paint the ground doesn't explain, ground that was
    never painted) r stands.  Ground r lacks is taken only where 'ink' (a
    bool mask, the same size) says the picture has some paint.  Returns the
    mask and the share of it that changed."""
    rr = reach * up
    dist = lambda m: cv2.distanceTransform((~m).astype(np.uint8), cv2.DIST_L2, cv2.DIST_MASK_PRECISE)
    # nothing away from r's own edge: a narrow strip of ground elsewhere is
    # not this edge's
    er = edge(r)
    near = dist(er) <= rr
    # paint more than 'reach' from any ground, and ground more than 'reach'
    # from any paint, are the two parting: r stands there, and for 'reach'
    # around, so that a trail painted on past the ground's end keeps its root
    # (and a spur of ground never painted grows no stub)
    stands = lambda far: cv2.dilate(far.astype(np.uint8), disk(rr)).astype(bool)
    add = g & ~r & near & ~stands(g & ~r & (dist(r) > rr))
    if ink is not None:
        add &= ink
    cut = r & ~g & near & ~stands(r & ~g & (dist(g) > rr))
    # a sliver between the two edges lies against r's edge; a patch of
    # something else a little way in (a hole in the ground, a ledge beside
    # it) does not, and is the picture's business
    touch = cv2.dilate(er.astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
    for part in (add, cut):
        n, lab = cv2.connectedComponents(part.astype(np.uint8), connectivity=8)
        if n > 1:
            ok = np.zeros(n, bool)
            ok[np.unique(lab[part & touch])] = True
            ok[0] = False
            part &= ok[lab]
    out = (r | add) & ~cut
    return out, float((add | cut).sum()) / max(float(r.sum()), 1.0)
