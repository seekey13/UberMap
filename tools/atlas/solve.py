"""UberMap atlas - where each zone goes, from its zone lines.

Every zone keeps its own coordinates, in yalms, so its maps fit it already
(build.py puts each map at the scale its zone's collision mesh is at).  The
atlas gives each zone one pose: a turn theta about the zone's centre c and a
shift t,

    world = R(theta) (p - c) + c + t,    R(theta) = [[cos, -sin], [sin, cos]]

with x east and z north, so theta turns counter-clockwise.

A connection is a zone line from A into B and the line from B back through
it.  Laid out right, the two line boxes are next to each other and face each
other, so the fit pulls on:

  gap      the two boxes' centres apart.  Up to the connection's slack it
           costs almost nothing: zones often don't line up end to end, and the
           player is taken to have walked the difference.  Past the slack it
           costs in full, so what doesn't close round a loop of zones is
           shared among the loop's connections, not dumped on one.
  facing   the way out through A's line against the way out through B's,
           turned: they should point opposite ways.  This is what can turn a
           zone, a dungeon most of all, whose entrance faces some other way
           from the field's door to it.
  north    each zone's turn, towards 0.  Nearly every zone shares the game's
           north: with none turned, three connections in four face each other
           to 15 degrees.  So a dungeon turns only where its doors ask it to
           (never just to shorten a walk), and fields and cities hardly at all.

Each connection pulls with a weight by the kinds of zone it joins (WEIGHT):
two fields' shared border is long and in plain sight, so it holds, and what a
loop of zones can't close goes into the city gates and the caves, where a
gap reads as the walk through a tunnel.  A pair of zones joined more than
once whose lines can't all be right at once (an arena's rooms are copies,
each with its own door) keeps the largest set that can (consistent()); the
rest are loose: drawn and followed, but pulling next to nothing.
  pin      a pose from an earlier build, if asked to keep it, so adding a
           region doesn't move the zones already laid out.
  world    the zone's place on the game's world map (UberMap's own map and
           its zone and region points), as a rough guide for what the open
           air doesn't place.  The core (core(): the anchor and every field
           and town reached from it over field and town borders) is placed
           by its borders alone and sets how many yalms a pixel of the world
           map is and where it lies.  Off the core, fields and towns joined
           by their borders (clusters(): the Altepa deserts, an island) are
           pulled as one, by the middle of them all, so the world map sets
           where they lie and their borders how they lie together; every
           other zone's centre, past world_slack yalms from its place, is
           pulled towards it, a dungeon whose doors place it only lightly
           (world_door).  The world map isn't to scale, so those places are
           first shifted as the core round them was (warped()).  The zone lines can't say that Kuzotz is
           another island from Gustaberg (Korroloka Tunnel runs under the
           sea between them, and its own yalms are a fraction of the way);
           the world map can.  A connection the world map puts further apart
           than the two zones' own size and twice world_slack can reach
           (Zeruhn Mines' door into Korroloka, on the far side of the sea;
           the Hall of the Gods' into the sky) is a long way through: it
           pulls like a loose one, so the walk goes into it and not into the
           zones round it, and it doesn't carry the core across.

Two more keep the fit from closing gaps in ways the game can't mean:

  backwards  a door whose way out points back past square to the other
             side's (facing over 90 degrees) costs heavily, from a little
             short of square (backwards_from) so the fit stops short of it.  Without it a
             dungeon whose two doors are nearer together than the fields
             they open on are would sooner turn right round than leave its
             gaps as walks.
  apart      two zones' walkable ground doesn't overlap unless they're near
             neighbours (NEAR: a way from one into the other through at most
             one zone between): a dungeon may lie under the fields and towns
             round its doors (Zeruhn Mines under Bastok Markets) and a town
             in its field, but nothing lies on a region it has no near way
             into (Dangruf Wadi in the Altepa deserts), and two fields never
             lie on each other (both are the surface).  Each zone's ground is sampled (grounds), and a sample
             lying deeper than apart_tol inside another's ground costs the
             excess.  A long tunnel (Korroloka, to the Altepa deserts) then
             leaves its far fields off the near ones, at the price of more
             assumed travel.

One zone, the anchor, is held at no turn and no shift (none is, if the pins
say where everything goes: anchor None).  Plain least squares (no robust
loss): a robust one let single connections give way by hundreds of yalms
rather than share a loop's misfit.  It is fitted by Levenberg-Marquardt with
every term's derivative written out, summed straight into the 3 x 3 blocks of
the zones it joins (_System): with 150 zones and thousands of pairs of
grounds, numeric derivatives would take hours.

Least squares only slides downhill, and a zone lying on another can't slide
out past it.  So the fit goes in three steps: the connections alone; then,
for each group of zones that hangs off the rest by one zone (the Altepa
deserts off Korroloka Tunnel, and Korroloka with them off Zeruhn Mines) or
off nothing (an island), and each zone with ground on its own, a search of
shifts on rings of distances and bearings, the best kept and fitted if it
lowers the whole cost, over and over until none does; then the fit with
everything.
"""

import collections
import math

import numpy as np
from scipy.optimize import least_squares

DEFAULTS = dict(
    slack=25.0,          # yalms a connection's two lines may sit apart at almost no cost
    inside=0.03,         # what a yalm costs inside the slack, as a share of one outside it
    facing=200.0,         # yalms of gap one unit of facing error (two opposite-ways vectors' sum) is worth
    north=dict(field=8000.0, city=8000.0, dungeon=2000.0, arena=200.0),   # yalms a radian of turn is worth
    pin=2.0,             # yalms a yalm of drift from a pinned pose is worth (radians: x 100)
    loose=0.02,          # the weight of a connection consistent() leaves out
    backwards=400.0,     # yalms a door turned past backwards_from is worth, per unit of cosine past it
    world=2.0,           # yalms a yalm of a zone's centre past world_slack from its world-map place is worth
    world_door=0.1,      # that, for a dungeon or an arena whose doors place it, as a share of world
    world_slack=400.0,   # yalms a zone's centre may sit from its world-map place at no cost
    backwards_from=75.0,  # degrees of facing error the backwards cost starts at, so the fit stays short of square
    apart=200.0,         # yalms a yalm of one zone's ground inside another's is worth (rms over samples)
    apart_tol=15.0,      # yalms deep one zone's ground may lie in another's at no cost (a shared edge)
    rounds=30,           # how many times over the search for shifts may go at most
)

# A connection's weight by the kinds of the two zones (sorted, '-' joined);
# any connection to an arena takes 'arena'.
WEIGHT = {'field-field': 6.0, 'city-city': 5.0, 'city-field': 3.0, 'arena': 0.3}
WEIGHT_ELSE = 1.0


def weight(ka, kb, table=None):
    t = dict(WEIGHT, **(table or {}))
    if 'arena' in (ka, kb):
        return t['arena']
    return t.get('-'.join(sorted((ka, kb))), t.get('else', WEIGHT_ELSE))


def consistent(conns, tol):
    """The largest subset of one zone pair's connections that a single pose
    could close, each within tol: tries the turn and shift every two of them
    call for (so not a mirror image, which keeps distances too) and keeps
    the most it closes, then the closest.  Indices into conns."""
    n = len(conns)
    if n < 2:
        return list(range(n))
    A = np.array([c['pa'] for c in conns], float)
    B = np.array([c['pb'] for c in conns], float)
    best = ([0], 0.0)
    for i in range(n):
        for j in range(i + 1, n):
            u, v = A[j] - A[i], B[j] - B[i]
            if abs(np.hypot(*u) - np.hypot(*v)) > tol:
                continue
            R = rot(math.atan2(u[0] * v[1] - u[1] * v[0], u @ v))
            off = np.hypot(*((A - (A[i] + A[j]) / 2) @ R.T + (B[i] + B[j]) / 2 - B).T)
            keep = [int(k) for k in np.nonzero(off <= tol)[0]]
            if i in keep and j in keep and (-len(keep), off[keep].sum()) < (-len(best[0]), best[1]):
                best = (keep, float(off[keep].sum()))
    return best[0]


def rot(theta):
    c, s = math.cos(theta), math.sin(theta)
    return np.array([[c, -s], [s, c]])


def place(pose, centre, p):
    """A zone point p (2,) or (n, 2) in world coordinates."""
    theta, tx, tz = pose
    c = np.asarray(centre, float)
    return (np.asarray(p, float) - c) @ rot(theta).T + c + np.array([tx, tz])


def unplace(pose, centre, w):
    """A world point w (2,) or (n, 2) in the zone's own coordinates."""
    theta, tx, tz = pose
    c = np.asarray(centre, float)
    return (np.asarray(w, float) - c - np.array([tx, tz])) @ rot(theta) + c


# Zones this many connections apart or fewer may lie on each other (but two
# fields never do).
NEAR = 2


def ground_pairs(grounds, kinds=None, conns=None, near=NEAR):
    """The ordered pairs (a, b) of zones with ground whose ground must stay
    apart, a's samples tried in b: two fields, or two zones more than 'near'
    connections apart.  Without kinds and connections, every pair."""
    zs = sorted(grounds)
    if kinds is None or conns is None:
        return [(a, b) for a in zs for b in zs if a != b]
    adj = collections.defaultdict(set)
    for c in conns:
        adj[c['za']].add(c['zb'])
        adj[c['zb']].add(c['za'])

    def close(a):
        seen, ring = {a}, {a}
        for _ in range(near):
            ring = {n for u in ring for n in adj[u]} - seen
            seen |= ring
        return seen
    within = {a: close(a) for a in zs}
    return [(a, b) for a in zs for b in zs if a != b and
            ((kinds.get(a) == 'field' and kinds.get(b) == 'field') or b not in within[a])]


class Raster:
    """How deep each spot lies inside a zone's ground: a grid of depths,
    yalms, over zone coordinates (arr[r, c] is at x = x0 + c*res,
    z = z0 - r*res), read between its points; 0 off its edge."""

    def __init__(self, x0, z0, res, arr):
        self.x0, self.z0, self.res = float(x0), float(z0), float(res)
        self.arr = np.pad(np.asarray(arr, np.float32), 1)

    def __call__(self, q, slope=False):
        """The depth at points q (..., 2); with 'slope', its slope too."""
        c = (q[..., 0] - self.x0) / self.res + 1.0
        r = (self.z0 - q[..., 1]) / self.res + 1.0
        h, w = self.arr.shape
        ok = (c >= 0) & (r >= 0) & (c < w - 1) & (r < h - 1)
        c, r = np.where(ok, c, 0.0), np.where(ok, r, 0.0)
        ci, ri = c.astype(np.intp), r.astype(np.intp)
        fc, fr = c - ci, r - ri
        flat, at = self.arr.ravel(), ri * w + ci
        v00, v01, v10, v11 = flat[at], flat[at + 1], flat[at + w], flat[at + w + 1]
        top, low = v00 + (v01 - v00) * fc, v10 + (v11 - v10) * fc
        d = np.where(ok, top + (low - top) * fr, 0.0)
        if not slope:
            return d
        gx = ((v01 - v00) * (1 - fr) + (v11 - v10) * fr) / self.res
        gz = -(low - top) / self.res
        return d, np.stack([np.where(ok, gx, 0.0), np.where(ok, gz, 0.0)], -1)


def depth_slope(g, q):
    """The depth of points q (m, 2) in ground g, and its slope (m, 2)."""
    f, h = g['depth'], 0.5
    if isinstance(f, Raster):
        return f(q, True)
    gx = (np.asarray(f(q + [h, 0.0]), float) - np.asarray(f(q - [h, 0.0]), float)) / (2 * h)
    gz = (np.asarray(f(q + [0.0, h]), float) - np.asarray(f(q - [0.0, h]), float)) / (2 * h)
    return np.asarray(f(q), float), np.stack([gx, gz], -1)


def reach(g):
    """A ground's centre and radius, zone coordinates: past it, it has none."""
    if 'reach' not in g:
        pts = np.asarray(g['pts'], float)
        c = pts.mean(0)
        g['reach'] = (c, float(np.hypot(*(pts - c).T).max()) + 40.0)
    return g['reach']


def inside_depth(P, centres, grounds, a, b):
    """How deep each of a's ground samples lies in b's ground, yalms."""
    ga, gb = grounds[a], grounds[b]
    (ca, ra), (cb, rb) = reach(ga), reach(gb)
    if math.hypot(*(place(P[a], centres[a], ca) - place(P[b], centres[b], cb))) > ra + rb:
        return np.zeros(len(ga['pts']))
    w = place(P[a], centres[a], ga['pts'])
    return np.asarray(gb['depth'](unplace(P[b], centres[b], w)), float)


def overlaps(P, centres, grounds, tol=None, pairs=None):
    """[ (a, b, share, deepest) ]: the share of a's ground samples deeper
    than tol inside b's, and the deepest, for each pair (all, if not given)
    where any is."""
    tol = DEFAULTS['apart_tol'] if tol is None else tol
    out = []
    for a, b in (ground_pairs(grounds) if pairs is None else pairs):
        d = inside_depth(P, centres, grounds, a, b)
        if (d > tol).any():
            out.append((a, b, float((d > tol).mean()), float(d.max())))
    return out


def initial(zones, conns, anchor):
    """A starting pose for every zone: no turn, and shifts that close the
    connections of a spanning tree grown from the anchor, then from each
    zone no tree has reached yet (each further east)."""
    adj = collections.defaultdict(list)
    for c in conns:
        adj[c['za']].append(c)
        adj[c['zb']].append(c)
    pose, east = {}, 0.0
    for root in ([anchor] if anchor is not None else []) + sorted(zones, key=lambda z: (-len(adj[z]), z)):
        if root in pose:
            continue
        pose[root] = (0.0, east, 0.0)
        queue = collections.deque([root])
        while queue:
            u = queue.popleft()
            for c in adj[u]:
                v = c['zb'] if c['za'] == u else c['za']
                if v in pose:
                    continue
                pu, pv = (c['pa'], c['pb']) if c['za'] == u else (c['pb'], c['pa'])
                t = np.array(pose[u][1:]) + np.asarray(pu) - np.asarray(pv)
                pose[v] = (0.0, float(t[0]), float(t[1]))
                queue.append(v)
        east = max(p[1] for p in pose.values()) + 3000.0
    return pose


def parts(zones, conns):
    """The sets of zones joined to each other by connections that aren't
    loose or a long way through, largest first."""
    adj = collections.defaultdict(set)
    for c in conns:
        if not c.get('loose') and not c.get('far'):
            adj[c['za']].add(c['zb'])
            adj[c['zb']].add(c['za'])
    out, seen = [], set()
    for z in sorted(zones):
        if z not in seen:
            out.append(_spread(adj, z))
            seen |= out[-1]
    return sorted(out, key=lambda s: (-len(s), min(s)))


def groups(zones, conns, anchor):
    """The sets of zones that hang off the rest by one zone v: each part the
    anchor can't reach without v, with v (if it's joined to it) and without.
    Loose connections and long ways through don't hold zones together."""
    adj = collections.defaultdict(set)
    for c in conns:
        if not c.get('loose') and not c.get('far'):
            adj[c['za']].add(c['zb'])
            adj[c['zb']].add(c['za'])
    out = set()
    root = anchor if anchor is not None else max(zones, key=lambda z: (len(adj[z]), -z))
    for v in zones:
        if v == root:
            continue
        seen, todo = {root, v}, [root]
        while todo:
            u = todo.pop()
            for n in adj[u] - seen:
                seen.add(n)
                todo.append(n)
        rest = [z for z in zones if z not in seen]
        while rest:
            part, todo = {rest[0]}, [rest[0]]
            while todo:
                u = todo.pop()
                for n in (adj[u] - {v}) - part:
                    part.add(n)
                    todo.append(n)
            rest = [z for z in rest if z not in part]
            out.add(frozenset(part))
            if part & adj[v]:
                out.add(frozenset(part | {v}))
    return [set(g) for g in sorted(out, key=lambda g: (len(g), sorted(g)))]


RING = (150.0, 300.0, 500.0, 750.0, 1000.0, 1400.0, 1800.0, 2400.0, 3000.0)
BEARINGS = 16


SURFACE = ('field', 'city')


def _spread(adj, root):
    """Every zone reached from root over adj, root with them."""
    seen, todo = {root}, [root]
    while todo:
        for n in adj[todo.pop()] - seen:
            seen.add(n)
            todo.append(n)
    return seen


def _surface(kinds, conns):
    """Which fields and towns border which, long ways through aside."""
    adj = collections.defaultdict(set)
    for c in conns:
        if not c.get('loose') and not c.get('far') and kinds.get(c['za']) in SURFACE and kinds.get(c['zb']) in SURFACE:
            adj[c['za']].add(c['zb'])
            adj[c['zb']].add(c['za'])
    return adj


def core(zones, kinds, conns, anchor):
    """The anchor and every field and town reached from it over borders
    between fields and towns: what the zone lines place well."""
    return _spread(_surface(kinds, conns), anchor) & set(zones)


def clusters(zones, kinds, conns, held):
    """The sets of two or more fields and towns outside 'held' joined to
    each other by their borders."""
    adj = _surface(kinds, conns)
    out, seen = [], set(held)
    for z in sorted(zones):
        if z not in seen and kinds.get(z) in SURFACE:
            got = _spread(adj, z) & set(zones)
            seen |= got
            if len(got) > 1:
                out.append(got)
    return out


def world_fit(world, at):
    """The world map's pixels in atlas yalms: (s, X0, Z0, px0, py0), so that
    pixel (px, py) is at x = X0 + s (px - px0), z = Z0 - s (py - py0) (the
    map's y runs south).  'at' gives each zone's centre in the atlas; a robust
    fit, so zones put wrong by their lines barely count."""
    zs = [z for z in world if z in at]
    if len(zs) < 3:
        return None
    px = np.array([world[z][:2] for z in zs], float)
    W = np.array([at[z] for z in zs], float)
    px0, py0 = px.mean(0)
    d = px - [px0, py0]
    s0 = float(np.sqrt(((W - W.mean(0)) ** 2).sum() / max((d ** 2).sum(), 1e-9)))

    def r(v):
        s_, X0, Z0 = v
        return np.concatenate([W[:, 0] - (X0 + s_ * d[:, 0]), W[:, 1] - (Z0 - s_ * d[:, 1])])
    v = least_squares(r, [s0, *W.mean(0)], loss='soft_l1', f_scale=300.0).x
    return (float(v[0]), float(v[1]), float(v[2]), float(px0), float(py0))


def warped(spot, at, near=200.0, base=1500.0):
    """The world map's places ('spot', atlas yalms) for the zones not in
    'at', shifted by how far the zones round them that are ('at', placed by
    their borders) came from their own: the world map isn't to scale, so what
    lies by Jeuno there goes by where Jeuno went.  Zones 'near' yalms off
    count nearly in full; past 'base' the shift fades out."""
    held = [z for z in at if z in spot]
    out = dict(spot)
    if held:
        S0 = np.array([spot[z] for z in held], float)
        D = np.array([at[z] for z in held], float) - S0
        for z in spot:
            if z not in at:
                w = 1.0 / (((S0 - spot[z]) ** 2).sum(1) + near ** 2) ** 2
                shift = (w[:, None] * D).sum(0) / (w.sum() + 1.0 / base ** 4)
                out[z] = (float(spot[z][0] + shift[0]), float(spot[z][1] + shift[1]))
    return out


def _perp(v):
    return np.stack([-v[..., 1], v[..., 0]], -1)


class _System:
    """The whole cost at a set of poses, and its derivatives.

    Poses are an (n, 3) array X of (theta, tx, tz), one row a zone, in the
    order of self.zones; 'free' marks the rows that may move."""

    def __init__(self, zones, centres, kinds, conns, anchor, o, north, pins, grounds, gpairs):
        self.zones = sorted(zones)
        self.at = {z: i for i, z in enumerate(self.zones)}
        n = len(self.zones)
        self.o, self.grounds = o, grounds
        self.cen = np.array([centres[z] for z in self.zones], float).reshape(n, 2)
        self.free = np.array([z != anchor for z in self.zones], bool)
        self.north = np.array([north.get(kinds.get(z, 'field'), north['field']) for z in self.zones], float)
        self.pin = np.array([z in pins for z in self.zones], bool)
        self.pinned = np.array([pins.get(z, (0.0, 0.0, 0.0)) for z in self.zones], float).reshape(n, 3)
        self.load(conns)
        # what the world map says (solve() fills these in)
        self.target = np.zeros((n, 4))      # x, z, slack, weight
        self.aimed = np.zeros(n, bool)
        self.sets = []                      # (rows, targets (k, 2), slack)
        # grounds: samples about the centre, and a circle round them
        self.pts, self.mid, self.rad = {}, np.zeros((n, 2)), np.zeros(n)
        for z, g in grounds.items():
            i = self.at[z]
            c, r = reach(g)
            self.pts[i] = np.asarray(g['pts'], float) - self.cen[i]
            self.mid[i], self.rad[i] = c - self.cen[i], r
        self.few = {i: p[::max(1, len(p) // 120)] for i, p in self.pts.items()}
        self.pairs = np.array([(self.at[a], self.at[b]) for a, b in gpairs], int).reshape(-1, 2)

    def load(self, conns):
        def arr(key):
            return np.array([(0.0, 0.0) if c.get(key) is None else c[key] for c in conns],
                            float).reshape(len(conns), 2)
        self.ia = np.array([self.at[c['za']] for c in conns], int)
        self.ib = np.array([self.at[c['zb']] for c in conns], int)
        self.pa, self.pb = arr('pa') - self.cen[self.ia], arr('pb') - self.cen[self.ib]
        self.da, self.db = arr('da'), arr('db')
        # a door with no facing known only pulls by its gap
        self.faced = np.array([float(c.get('da') is not None and c.get('db') is not None) for c in conns])
        self.w = np.array([c['w'] for c in conns], float)
        self.slack = np.array([c['slack'] for c in conns], float)

    @staticmethod
    def turn(X):
        c, s = np.cos(X[:, 0]), np.sin(X[:, 0])
        return np.stack([np.stack([c, -s], -1), np.stack([s, c], -1)], -2)

    def near(self, X, R, pairs):
        """The pairs whose grounds' circles meet."""
        if not len(pairs):
            return pairs
        m = np.einsum('nij,nj->ni', R, self.mid) + self.cen + X[:, 1:]
        d = np.hypot(*(m[pairs[:, 0]] - m[pairs[:, 1]]).T)
        return pairs[d <= self.rad[pairs[:, 0]] + self.rad[pairs[:, 1]]]

    @staticmethod
    def pull(e, slack, w):
        """Residuals w * (what of e is past the slack), and their slopes."""
        d = np.maximum(np.hypot(*e.T), 1e-9)
        f = np.maximum(0.0, d - slack) / d
        M = (w * f)[..., None, None] * np.eye(2) + np.where(
            d > slack, w * slack / d ** 3, 0.0)[:, None, None] * e[:, :, None] * e[:, None, :]
        return (w * f)[..., None] * e, M

    def __call__(self, X, apart=True, full=False):
        """The cost at X; with 'full', (cost, J'r, J'J) over the 3n poses."""
        n, o = len(self.zones), self.o
        R = self.turn(X)
        G, H = np.zeros((n, 3)), np.zeros((n, n, 3, 3)) if full else None
        cost = 0.0

        def add(ia, ib, r, Ja, Jb):
            """Residuals r (m, k) between zones ia and ib, J (m, k, 3)."""
            np.add.at(G, ia, np.einsum('mki,mk->mi', Ja, r))
            np.add.at(H, (ia, ia), np.einsum('mki,mkj->mij', Ja, Ja))
            np.add.at(G, ib, np.einsum('mki,mk->mi', Jb, r))
            np.add.at(H, (ib, ib), np.einsum('mki,mkj->mij', Jb, Jb))
            ab = np.einsum('mki,mkj->mij', Ja, Jb)
            np.add.at(H, (ia, ib), ab)
            np.add.at(H, (ib, ia), ab.transpose(0, 2, 1))

        if len(self.ia):
            ia, ib = self.ia, self.ib
            qa, qb = np.einsum('mij,mj->mi', R[ia], self.pa), np.einsum('mij,mj->mi', R[ib], self.pb)
            e = qa + self.cen[ia] + X[ia, 1:] - qb - self.cen[ib] - X[ib, 1:]
            d = np.maximum(np.hypot(*e.T), 1e-9)
            f = np.maximum(0.0, d - self.slack) / d + o['inside']
            r = (self.w * f)[:, None] * e
            ua, ub = np.einsum('mij,mj->mi', R[ia], self.da), np.einsum('mij,mj->mi', R[ib], self.db)
            wf = self.w * self.faced * o['facing']
            s = wf[:, None] * (ua + ub)
            # ua . ub = -cos(facing error): past backwards_from it costs heavily
            wb = self.w * self.faced * o['backwards']
            past = np.einsum('mi,mi->m', ua, ub) + math.cos(math.radians(o['backwards_from']))
            k = np.where(past > 0, wb * past, 0.0)
            cost += float((r ** 2).sum() + (s ** 2).sum() + (k ** 2).sum())
            if full:
                M = (self.w * f)[:, None, None] * np.eye(2) + np.where(
                    d > self.slack, self.w * self.slack / d ** 3, 0.0)[:, None, None] * e[:, :, None] * e[:, None, :]
                Ja = np.concatenate([np.einsum('mij,mj->mi', M, _perp(qa))[:, :, None], M], 2)
                Jb = np.concatenate([-np.einsum('mij,mj->mi', M, _perp(qb))[:, :, None], -M], 2)
                add(ia, ib, r, Ja, Jb)
                Ja, Jb = np.zeros((len(ia), 3, 3)), np.zeros((len(ia), 3, 3))
                Ja[:, :2, 0], Jb[:, :2, 0] = wf[:, None] * _perp(ua), wf[:, None] * _perp(ub)
                on = np.where(past > 0, wb, 0.0)
                Ja[:, 2, 0] = on * np.einsum('mi,mi->m', _perp(ua), ub)
                Jb[:, 2, 0] = on * np.einsum('mi,mi->m', ua, _perp(ub))
                add(ia, ib, np.concatenate([s, k[:, None]], 1), Ja, Jb)

        each = np.arange(n)
        r = self.north * X[:, 0] * self.free
        cost += float((r ** 2).sum())
        if full:
            G[:, 0] += self.north * r
            H[each, each, 0, 0] += self.north ** 2
        if self.pin.any():
            wp = o['pin'] * np.array([100.0, 1.0, 1.0])
            r = (X - self.pinned) * wp * (self.pin & self.free)[:, None]
            cost += float((r ** 2).sum())
            if full:
                G += r * wp
                for i in range(3):
                    H[each, each, i, i] += np.where(self.pin, wp[i] ** 2, 0.0)
        if self.aimed.any():
            i = np.nonzero(self.aimed)[0]
            r, M = self.pull((self.cen + X[:, 1:])[i] - self.target[i, :2], self.target[i, 2],
                             self.target[i, 3])
            cost += float((r ** 2).sum())
            if full:
                G[i, 1:] += np.einsum('mki,mk->mi', M, r)
                H[i, i, 1:, 1:] += np.einsum('mki,mkj->mij', M, M)
        for rows, aim, slack in self.sets:
            e = (self.cen[rows] + X[rows, 1:] - aim).mean(0)
            r, M = self.pull(e[None], np.array([slack]), np.array([o['world'] * len(rows)]))
            cost += float((r ** 2).sum())
            if full:
                J = np.zeros((2, 3))
                J[:, 1:] = M[0] / len(rows)
                G[rows] += r[0] @ J
                H[np.ix_(rows, rows)] += J.T @ J
        if apart and o['apart'] > 0:
            for a, b in self.near(X, R, self.pairs):
                p = self.pts[a]
                wa = p @ R[a].T
                v = wa + self.cen[a] + X[a, 1:] - self.cen[b] - X[b, 1:]
                q = v @ R[b] + self.cen[b]
                g = self.grounds[self.zones[b]]
                if not full:
                    d = np.asarray(g['depth'](q), float)
                    cost += o['apart'] ** 2 * float((np.maximum(0.0, d - o['apart_tol']) ** 2).sum()) / len(p)
                    continue
                d, slope = depth_slope(g, q)
                on = d > o['apart_tol']
                if not on.any():
                    continue
                w = o['apart'] / math.sqrt(len(p))
                r = w * (d[on] - o['apart_tol'])
                cost += float((r ** 2).sum())
                gw = w * slope[on] @ R[b].T              # the slope along the atlas's axes
                Ja = np.concatenate([(gw * _perp(wa[on])).sum(1)[:, None], gw], 1)
                Jb = np.concatenate([-(gw * _perp(v[on])).sum(1)[:, None], -gw], 1)
                G[a] += r @ Ja
                G[b] += r @ Jb
                H[a, a] += Ja.T @ Ja
                H[b, b] += Jb.T @ Jb
                H[a, b] += Ja.T @ Jb
                H[b, a] += Jb.T @ Ja
        if not full:
            return cost
        return cost, G.reshape(-1), H.transpose(0, 2, 1, 3).reshape(3 * n, 3 * n)

    def fit(self, X, apart=True, tries=400):
        """Levenberg-Marquardt from X."""
        X = X.copy()
        move = np.repeat(self.free, 3)
        cost, G, H = self(X, apart, True)
        lam, still = 1e-3, 0
        for _ in range(tries):
            h = H[np.ix_(move, move)]
            try:
                step = -np.linalg.solve(h + lam * np.diag(np.maximum(np.diag(h), 1e-6)), G[move])
            except np.linalg.LinAlgError:
                lam *= 10
                continue
            D = np.zeros(X.size)
            D[move] = step
            D = D.reshape(X.shape)
            # no step turns a zone more than a quarter radian or takes it
            # further than a zone's width: past that the terms bend
            big = max(np.abs(D[:, 0]).max() / 0.25, np.abs(D[:, 1:]).max() / 1500.0, 1.0)
            Y = X + D / big
            c = self(Y, apart)
            if c < cost:
                gain = (cost - c) / max(cost, 1e-12)
                X = Y
                cost, G, H = self(X, apart, True)
                lam = max(lam / 4, 1e-9)
                still = still + 1 if gain < 1e-6 else 0
                if still >= 3 or cost < 1e-9:
                    break
            else:
                lam *= 5
                if lam > 1e9:
                    break
        return X

    def shifts(self, X, rows, T):
        """How much the cost changes when the zones 'rows' are shifted by
        each of T (k, 2), everything else staying."""
        o, R = self.o, self.turn(X)
        inside = np.zeros(len(self.zones), bool)
        inside[rows] = True
        out = np.zeros(len(T))
        T0 = np.concatenate([np.zeros((1, 2)), T])
        cross = inside[self.ia] != inside[self.ib] if len(self.ia) else np.zeros(0, bool)
        if cross.any():
            ia, ib = self.ia[cross], self.ib[cross]
            e = np.einsum('mij,mj->mi', R[ia], self.pa[cross]) + self.cen[ia] + X[ia, 1:] \
                - np.einsum('mij,mj->mi', R[ib], self.pb[cross]) - self.cen[ib] - X[ib, 1:]
            sign = np.where(inside[ia], 1.0, -1.0)
            v = e[None] + T0[:, None] * sign[None, :, None]
            d = np.maximum(np.hypot(v[..., 0], v[..., 1]), 1e-9)
            r = self.w[cross] * (np.maximum(0.0, d - self.slack[cross]) + o['inside'] * d)
            c = (r ** 2).sum(1)
            out += c[1:] - c[0]
        pin = inside & self.pin & self.free
        if pin.any():
            e = (X - self.pinned)[pin, 1:]
            c = o['pin'] ** 2 * ((e[None] + T0[:, None]) ** 2).sum((1, 2))
            out += c[1:] - c[0]
        aim = inside & self.aimed
        if aim.any():
            e = (self.cen + X[:, 1:] - self.target[:, :2])[aim][None] + T0[:, None]
            c = ((self.target[aim, 3] * np.maximum(0.0, np.hypot(e[..., 0], e[..., 1]) - self.target[aim, 2])) ** 2).sum(1)
            out += c[1:] - c[0]
        for sr, to, slack in self.sets:
            share = inside[sr].mean()
            if share > 0:
                e = (self.cen[sr] + X[sr, 1:] - to).mean(0)[None] + T0 * share
                c = (o['world'] * len(sr) * np.maximum(0.0, np.hypot(*e.T) - slack)) ** 2
                out += c[1:] - c[0]
        if o['apart'] > 0 and len(self.pairs):
            pr = self.pairs[inside[self.pairs[:, 0]] != inside[self.pairs[:, 1]]]
            m = np.einsum('nij,nj->ni', R, self.mid) + self.cen + X[:, 1:]
            sign = np.where(inside[pr[:, 0]], 1.0, -1.0)
            gap = (m[pr[:, 0]] - m[pr[:, 1]])[None] + T0[:, None] * sign[None, :, None]
            meet = np.hypot(gap[..., 0], gap[..., 1]) <= self.rad[pr[:, 0]] + self.rad[pr[:, 1]]
            c = np.zeros(len(T0))
            for j in np.nonzero(meet.any(0))[0]:
                a, b = pr[j]
                ks = np.nonzero(meet[:, j])[0]
                v = self.few[a] @ R[a].T + self.cen[a] + X[a, 1:] - self.cen[b] - X[b, 1:]
                q = (v[None] + (T0[ks] * sign[j])[:, None]) @ R[b] + self.cen[b]
                d = np.asarray(self.grounds[self.zones[b]]['depth'](q.reshape(-1, 2)), float).reshape(len(ks), -1)
                c[ks] += o['apart'] ** 2 * (np.maximum(0.0, d - o['apart_tol']) ** 2).mean(1)
            out += c[1:] - c[0]
        return out


def solve(zones, centres, kinds, conns, anchor, opts=None, pins=None, grounds=None, log=None, world=None, frame=None):
    """{ zone: (theta, tx, tz) } and a report.

    zones    zone ids to place
    centres  { zone: (x, z) } each zone's turning centre, zone coordinates
    kinds    { zone: 'field' | 'city' | 'dungeon' | 'arena' }
    conns    [ { za, zb, pa, pb, da, db, slack?, weight?, loose?, far? } ]:
             pa the line's centre in za, da the unit way out through it (None
             for a door only the gap is known of), likewise pb, db in zb;
             weight scales everything the connection pulls with
    anchor   the zone held at (0, 0, 0), or None if the pins hold the rest
    pins     { zone: (theta, tx, tz) } poses to stay near (optional)
    grounds  { zone: { pts: (n, 2) samples of its ground, zone coordinates;
               depth: f((m, 2) zone points) -> (m,) yalms inside it, best a
               Raster } } for the zones whose ground must stay apart (optional)
    log      a list the moves the search made are added to, as text
    world    { zone: (px, py, slack x) } its place on the world map, and how
             many times world_slack it may stray (a region's point, not the
             zone's own, is looser) (optional)
    frame    a dict the world map's fit is left in: s, X0, Z0, px0, py0 (see
             world_fit) and at, { zone: (x, z) } its places in the atlas
    """
    o = dict(DEFAULTS, **(opts or {}))
    north = dict(DEFAULTS['north'], **o.get('north', {}))
    pins = {z: p for z, p in (pins or {}).items() if z in zones}
    # copies: reach() keeps each ground's circle in it, for this run only
    grounds = {z: dict(pts=g['pts'], depth=g['depth']) for z, g in (grounds or {}).items()
               if z in zones and len(g['pts'])}
    C = [dict(c, slack=float(c.get('slack', o['slack'])), w=float(c.get('weight', 1.0))) for c in conns]
    S = _System(zones, centres, kinds, C, anchor, o, north, pins, grounds, ground_pairs(grounds, kinds, conns))
    start = initial(zones, conns, anchor)
    X = np.array([pins.get(z, start[z]) if anchor is None else start[z] for z in S.zones], float)

    def poses(X):
        return {z: tuple(float(v) for v in X[i]) for i, z in enumerate(S.zones)}

    def say(text):
        if log is not None:
            log.append(text)

    def lying_on(X):
        """Zones whose ground lies on another's past the tolerance."""
        out = set()
        near = [(S.zones[a], S.zones[b]) for a, b in S.near(X, S.turn(X), S.pairs)]
        for a, b, share, _ in overlaps(poses(X), centres, grounds, o['apart_tol'], near):
            if share >= 0.002:
                out |= {a, b}
        return out

    if S.free.any():
        X = S.fit(X, apart=False)
        if world and o['world'] > 0 and anchor is not None:
            # the core sets the world map's scale, and the world map says which
            # links are a long way through, which may cut the core short
            size = {z: reach(g)[1] - 40.0 for z, g in grounds.items()}
            wf = None
            for _ in range(6):
                held = core(zones, kinds, C, anchor)
                at = {z: tuple(S.cen[S.at[z]] + X[S.at[z], 1:]) for z in held}
                wf = world_fit({z: w for z, w in world.items() if z in held}, at)
                if not wf:
                    break
                s_, X0, Z0, px0, py0 = wf
                spot = {z: (X0 + s_ * (w[0] - px0), Z0 - s_ * (w[1] - py0)) for z, w in world.items()}
                new = 0
                for c in C:
                    if c.get('far') or c['za'] not in spot or c['zb'] not in spot:
                        continue
                    far = math.hypot(*np.subtract(spot[c['za']], spot[c['zb']]))
                    if far - size.get(c['za'], 0.0) - size.get(c['zb'], 0.0) > 2 * o['world_slack']:
                        c['w'] *= 1.0 if c.get('loose') else o['loose']
                        c['far'] = True
                        new += 1
                        say(f"a long way through: {c.get('a')} - {c.get('b')} "
                            f"(the world map has them {far:.0f} yalms apart)")
                if not new:
                    break
                S.load(C)
                X = S.fit(X, apart=False)
            if wf:
                say(f'world map: {s_:.2f} yalms a pixel')
                spot = warped(spot, {z: tuple(S.cen[S.at[z]] + X[S.at[z], 1:]) for z in held})
                if frame is not None:
                    frame.update(s=s_, X0=X0, Z0=Z0, px0=px0, py0=py0, at=spot)
                whole = clusters(zones, kinds, C, held)
                grouped = set().union(*whole) if whole else set()
                # a dungeon whose doors lead to a field or town goes by them
                doors = set()
                for part in parts(zones, C):
                    if any(kinds.get(z) in SURFACE for z in part):
                        doors |= {z for z in part if kinds.get(z) not in SURFACE}
                for z, w in world.items():
                    if z in S.at and z not in held and z not in grouped:
                        S.target[S.at[z]] = (*spot[z], o['world_slack'] * w[2],
                                             o['world'] * (o['world_door'] if z in doors else 1.0))
                        S.aimed[S.at[z]] = True
                for g in whole:
                    own = [z for z in sorted(g) if z in spot and world[z][2] <= 1.0]
                    if own:
                        S.sets.append((np.array([S.at[z] for z in own]), np.array([spot[z] for z in own]),
                                       0.25 * o['world_slack']))
                # what only the world map places starts at its place there
                for part in parts(zones, C):
                    sure = [z for z in part if z in spot]
                    if anchor not in part and sure:
                        t = np.mean([np.subtract(spot[z], S.cen[S.at[z]]) - X[S.at[z], 1:] for z in sure], 0)
                        X[[S.at[z] for z in part], 1:] += t
                X = S.fit(X, apart=False)
        if grounds and o['apart'] > 0:
            # search from the connections' own layout, where what overlaps
            # still overlaps whole, before fitting the overlap in
            cands = groups(zones, C, anchor) + [{z} for z in sorted(grounds)]
            cands = [g for g in cands if anchor not in g and len(g) < len(S.zones)]
            T = np.array([(r * math.cos(2 * math.pi * k / BEARINGS), r * math.sin(2 * math.pi * k / BEARINGS))
                          for r in RING for k in range(BEARINGS)])
            cost = S(X)
            for _ in range(int(o['rounds'])):
                on = lying_on(X)
                if not on:
                    break
                moves = []
                for g in cands:
                    if g & on:
                        d = S.shifts(X, np.array([S.at[z] for z in sorted(g)]), T)
                        k = int(np.argmin(d))
                        if d[k] < -1e-3 * cost:
                            moves.append((float(d[k]), k, g))
                moves.sort(key=lambda m: m[0])
                # the best moves of groups that share no zone, together; if
                # they don't pay together, the best alone
                many, used = [], set()
                for m in moves:
                    if not m[2] & used:
                        many.append(m)
                        used |= m[2]
                done = False
                for batch in ([many[:6]] if len(many) > 1 else []) + [[m] for m in many[:3]]:
                    Y = X.copy()
                    for _, k, g in batch:
                        Y[[S.at[z] for z in g], 1:] += T[k]
                    Y = S.fit(Y)
                    c = S(Y)
                    if c < cost * (1 - 1e-4):
                        for _, k, g in batch:
                            say(f"moved {sorted(g)} {math.hypot(*T[k]):.0f} yalms bearing "
                                f"{math.degrees(math.atan2(*T[k])) % 360:.0f}")
                        say(f'   cost {cost:.0f} -> {c:.0f}')
                        X, cost, done = Y, c, True
                        break
                if not done:
                    break
            X = S.fit(X)
    P = poses(X)
    report = []
    for c in C:
        A, B = P[c['za']], P[c['zb']]
        e = place(A, centres[c['za']], c['pa']) - place(B, centres[c['zb']], c['pb'])
        face = None
        if c.get('da') is not None and c.get('db') is not None:
            # the angle between A's way out and B's way in
            face = math.degrees(math.acos(float(np.clip(
                -(rot(A[0]) @ np.asarray(c['da'], float)) @ (rot(B[0]) @ np.asarray(c['db'], float)), -1, 1))))
        report.append(dict(za=c['za'], zb=c['zb'], a=c.get('a'), b=c.get('b'), far=c.get('far', False),
                           gap=float(math.hypot(*e)), slack=c['slack'], facing=face))
    return P, report
