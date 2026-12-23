"""Tests for tools/atlas: the RID reader, the pairing, the way out and the
solver on made-up zones, and (when the game and server are there) the real
zone lines of North Gustaberg.

    python -I tools/atlas/test_atlas.py
"""

import importlib.util
import math
import os
import struct
import sys
import unittest

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, '..', 'vector'))

import rid  # noqa: E402
import solve as S  # noqa: E402

# by path: tools/vector, on the path for mesh, has a build.py of its own
_spec = importlib.util.spec_from_file_location('atlas_build', os.path.join(HERE, 'build.py'))
B = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(B)


def entry(name, link, pos, ry, size, flag):
    b = struct.pack('<9f', *pos, 0.0, ry, 0.0, *size)
    b += name.encode('latin1') + link.encode('latin1').ljust(4, b'\x00') + b'j\x00\x00\x00'
    b += struct.pack('<I', flag) + b'\x00' * 12
    assert len(b) == rid.ENTRY
    return b


def chunk(entries):
    head = b'f_gu' + b'\x00' * 12 + b'RID\x00' + b'\x00' * (rid.HEAD - 0x14)
    return head + b''.join(entries)


class Rid(unittest.TestCase):
    def test_parse(self):
        b = chunk([entry('z2y0', 'z6k1', (660.0, -3.0, 302.7), 0.0, (10, 10, 2), 0),
                   entry('z2y1', '', (660.0, -2.5, 306.2), 4.71, (1, 6, 5), 1)])
        e = rid.parse_chunk(b)
        self.assertEqual([x['name'] for x in e], ['z2y0', 'z2y1'])
        self.assertEqual(e[0]['link'], 'z6k1')
        self.assertEqual(e[1]['link'], '')
        self.assertEqual(e[0]['flag'], 0)
        self.assertEqual(e[1]['flag'], 1)
        self.assertAlmostEqual(e[0]['pos'][2], 302.7, places=4)
        self.assertEqual(e[0]['size'], (10.0, 10.0, 2.0))

    def test_not_rid(self):
        self.assertEqual(rid.parse_chunk(b'f_gu' + b'\x00' * 100), [])

    def test_ids(self):
        # zonelines.sql's id for North Gustaberg's line to Port Bastok
        self.assertEqual(rid.fourcc(813249146), 'z2y0')
        self.assertEqual(rid.zoneline_id('z2y0'), 813249146)


class WayOut(unittest.TestCase):
    def line(self, x, z, ry, size):
        return dict(x=x, z=z, ry=ry, size=size)

    def test_thin_z(self):
        # thin along local z at no turn: through it is north-south; the
        # landing spot is north of it, so out is south
        ln = self.line(660, 302.7, 0.0, (10, 10, 2))
        lands = {'z2y1': dict(pos=(660, -2.5, 306.2))}
        np.testing.assert_allclose(B.way_out(ln, lands, (0, 0)), [0, -1], atol=1e-9)

    def test_thin_x_turned(self):
        # thin along local x turned a quarter: local x is (cos, -sin) = (0, -1)
        ln = self.line(460, 157, math.pi / 2, (2, 8, 14))
        lands = {'z4t1': dict(pos=(460, -41.7, 160.6))}
        np.testing.assert_allclose(B.way_out(ln, lands, (0, 0)), [0, -1], atol=1e-6)

    def test_square_box_uses_landing(self):
        ln = self.line(10, 0, 0.0, (5, 5, 5))
        lands = {'a': dict(pos=(4, 0, 0))}
        np.testing.assert_allclose(B.way_out(ln, lands, (0, 0)), [1, 0], atol=1e-9)

    def test_no_landing_uses_centre(self):
        ln = self.line(0, 50, 0.0, (10, 10, 2))
        np.testing.assert_allclose(B.way_out(ln, {}, (0, 0)), [0, 1], atol=1e-9)


class Pair(unittest.TestCase):
    def test_mutual_nearest(self):
        # two doors between zones 1 and 2; each line lands beside the other
        # zone's line back through the same door
        lines = [dict(id='a1', zone=1, to=2, x=0, z=0, land=(100, 2)),
                 dict(id='a2', zone=1, to=2, x=0, z=50, land=(100, 52)),
                 dict(id='b1', zone=2, to=1, x=100, z=0, land=(0, 3)),
                 dict(id='b2', zone=2, to=1, x=100, z=50, land=(1, 48)),
                 dict(id='c', zone=1, to=9, x=0, z=0, land=(0, 0))]
        got = sorted((a['id'], b['id']) for a, b in B.pair(lines, {1, 2}))
        self.assertEqual(got, [('a1', 'b1'), ('a2', 'b2')])

    def test_too_far(self):
        lines = [dict(id='a', zone=1, to=2, x=0, z=0, land=(500, 500)),
                 dict(id='b', zone=2, to=1, x=0, z=0, land=(0, 0))]
        self.assertEqual(B.pair(lines, {1, 2}), [])


# dungeons free to turn, as an atlas may ask for in its 'solve'
FREE = dict(facing=12.0, north=dict(dungeon=3.0))


class Solve(unittest.TestCase):
    def conn(self, za, zb, pa, pb, da):
        da = np.asarray(da, float)
        return dict(za=za, zb=zb, pa=pa, pb=pb, da=da, db=-da, slack=0.0)

    def test_shift(self):
        # zone 2's door at its own (0, 0) is at zone 1's (500, 0)
        conns = [self.conn(1, 2, (500, 0), (0, 0), (1, 0)),
                 self.conn(1, 2, (500, 100), (0, 100), (1, 0))]
        P, rep = S.solve([1, 2], {1: (0, 0), 2: (0, 0)}, {1: 'field', 2: 'field'}, conns, 1)
        self.assertAlmostEqual(P[2][0], 0.0, places=3)
        self.assertAlmostEqual(P[2][1], 500.0, delta=0.5)
        self.assertAlmostEqual(P[2][2], 0.0, delta=0.5)
        self.assertLess(max(r['gap'] for r in rep), 1.0)

    def test_dungeon_turns(self):
        # a dungeon whose two doors only line up turned a quarter: its doors
        # at its (0, 0) and (0, 100) belong at the field's (500, 0) and (400, 0)
        conns = [self.conn(1, 2, (500, 0), (0, 0), (0, 1)),
                 self.conn(1, 2, (400, 0), (0, 100), (0, 1))]
        conns[0]['db'] = np.array([-1.0, 0.0])
        conns[1]['db'] = np.array([-1.0, 0.0])
        P, rep = S.solve([1, 2], {1: (0, 0), 2: (0, 50)}, {1: 'field', 2: 'dungeon'}, conns, 1, FREE)
        self.assertAlmostEqual(math.degrees(P[2][0]), 90.0, delta=3.0)
        self.assertLess(max(r['gap'] for r in rep), 5.0)

    def test_dungeon_stays_north(self):
        # doors that face right with nobody turned, at the wrong distance: the
        # dungeon keeps the game's north and the walk takes the rest
        conns = [self.conn(1, 2, (500, 0), (0, 0), (1, 0)),
                 self.conn(1, 2, (400, 0), (0, 100), (1, 0))]
        P, rep = S.solve([1, 2], {1: (0, 0), 2: (0, 50)}, {1: 'field', 2: 'dungeon'}, conns, 1)
        self.assertLess(abs(math.degrees(P[2][0])), 5.0)

    def test_field_stays_north(self):
        # the same misfit for a field: north holds it, the gap gives instead
        conns = [self.conn(1, 2, (500, 0), (0, 0), (0, 1)),
                 self.conn(1, 2, (400, 0), (0, 100), (0, 1))]
        P, _ = S.solve([1, 2], {1: (0, 0), 2: (0, 50)}, {1: 'field', 2: 'field'}, conns, 1)
        self.assertLess(abs(math.degrees(P[2][0])), 20.0)

    def test_slack_is_free(self):
        # a loop that's 40 short: with a slack of 25 on each of its three
        # connections it closes at no gap past the slack
        conns = [dict(za=1, zb=2, pa=(100, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=25),
                 dict(za=2, zb=3, pa=(100, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=25),
                 dict(za=1, zb=3, pa=(240, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=25)]
        P, rep = S.solve([1, 2, 3], {1: (0, 0), 2: (0, 0), 3: (0, 0)}, {1: 'field', 2: 'field', 3: 'field'},
                         conns, 1)
        self.assertLess(max(r['gap'] for r in rep), 26.0)

    def test_place(self):
        p = S.place((math.pi / 2, 10, 0), (0, 0), [[1, 0]])
        np.testing.assert_allclose(p, [[10, 1]], atol=1e-9)

    def test_unplace(self):
        pose, c = (0.7, 30, -20), (5, 8)
        w = S.place(pose, c, [[1, 2], [-40, 9]])
        np.testing.assert_allclose(S.unplace(pose, c, w), [[1, 2], [-40, 9]], atol=1e-9)

    def test_no_turning_back(self):
        # Gusgen: the dungeon's doors are 100 apart and the wrong way round for
        # the field's, 300 apart.  Turned right round it would close more of
        # the gap with both doors facing back; it must keep its doors facing.
        conns = [dict(za=1, zb=2, pa=(0, 300), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=0.0),
                 dict(za=1, zb=2, pa=(0, 0), pb=(15, 100), da=(1, 0), db=(-1, 0), slack=0.0)]
        P, rep = S.solve([1, 2], {1: (0, 150), 2: (0, 50)}, {1: 'field', 2: 'dungeon'}, conns, 1, FREE)
        self.assertLess(max(r['facing'] for r in rep), 90.0)
        # and without the rule it would turn right round (what the rule is for)
        P, rep = S.solve([1, 2], {1: (0, 150), 2: (0, 50)}, {1: 'field', 2: 'dungeon'}, conns, 1,
                         dict(FREE, backwards=0.0))
        self.assertGreater(max(r['facing'] for r in rep), 150.0)

    def disc(self, radius=100.0):
        g = np.mgrid[-radius:radius + 1:10, -radius:radius + 1:10].reshape(2, -1).T
        pts = g[np.hypot(g[:, 0], g[:, 1]) < radius]
        return dict(pts=pts, depth=lambda q: np.maximum(0.0, radius - np.hypot(q[:, 0], q[:, 1])))

    def test_fields_apart(self):
        # two round fields whose doors would put one on top of the other: their
        # ground stays apart and the connection takes the walk
        conns = [dict(za=1, zb=2, pa=(0, 0), pb=(-20, 0), da=(1, 0), db=(-1, 0), slack=0.0)]
        grounds = {1: self.disc(), 2: self.disc()}
        P, rep = S.solve([1, 2], {1: (0, 0), 2: (0, 0)}, {1: 'field', 2: 'field'}, conns, 1, grounds=grounds)
        self.assertGreater(P[2][1], 140.0)
        self.assertLess(max([s for _, _, s, _ in S.overlaps(P, {1: (0, 0), 2: (0, 0)}, grounds)] + [0]), 0.05)
        # without ground they sit on each other
        P, rep = S.solve([1, 2], {1: (0, 0), 2: (0, 0)}, {1: 'field', 2: 'field'}, conns, 1)
        self.assertLess(rep[0]['gap'], 1.0)

    def test_groups(self):
        # 1 - 2 - 3 - {4, 5}: 3 hangs off 2, and 4 and 5 off 3
        conns = [dict(za=1, zb=2), dict(za=2, zb=3), dict(za=3, zb=4), dict(za=3, zb=5), dict(za=4, zb=5)]
        g = S.groups([1, 2, 3, 4, 5], conns, 1)
        self.assertIn({3, 4, 5}, g)
        self.assertIn({4, 5}, g)
        self.assertNotIn({4}, g)        # 4 is held by 5 as well as 3
        self.assertFalse(any(1 in x for x in g))

    def test_groups_of_islands(self):
        # 8 - 9 hang off nothing: a group of their own, never one with zone 2
        conns = [dict(za=1, zb=2), dict(za=2, zb=3), dict(za=8, zb=9)]
        g = S.groups([1, 2, 3, 8, 9], conns, 1)
        self.assertIn({8, 9}, g)
        self.assertFalse(any(x & {8, 9} and x & {1, 2, 3} for x in g))

    def test_consistent(self):
        def doors(a, b):
            return [dict(pa=p, pb=q) for p, q in zip(a, b)]
        # a turned copy closes whole; a mirrored one only two at a time
        ell = [(0, 0), (100, 0), (0, 60)]
        self.assertEqual(S.consistent(doors(ell, [(5, 5), (5, 105), (-55, 5)]), 10), [0, 1, 2])
        self.assertEqual(len(S.consistent(doors(ell, [(0, 0), (100, 0), (0, -60)]), 10)), 2)
        # three right doors among three wrong ones, the wrong ones first
        a = [(0, 0), (500, 0), (900, 400), (0, 900), (100, 900), (0, 1000)]
        b = [(700, 5), (60, 800), (-300, -300), (0, 0), (100, 0), (0, 100)]
        self.assertEqual(S.consistent(doors(a, b), 10), [3, 4, 5])

    def test_derivatives(self):
        # every term's written-out derivative against a numeric one, and what
        # shifts() says a move costs against the cost itself
        rng = np.random.default_rng(1)
        zs, kinds = [1, 2, 3, 4], {1: 'field', 2: 'dungeon', 3: 'field', 4: 'city'}
        cen = {z: tuple(rng.normal(0, 50, 2)) for z in zs}

        def way():
            a = rng.uniform(0, 2 * math.pi)
            return (math.cos(a), math.sin(a))
        C = [dict(za=a, zb=b, pa=rng.normal(0, 100, 2), pb=rng.normal(0, 100, 2), da=way(), db=way(), slack=20.0, w=1.3)
             for a, b in ((1, 2), (2, 3), (3, 4), (1, 4))]
        C.append(dict(za=2, zb=4, pa=(1.0, 2.0), pb=(50.0, 60.0), da=None, db=None, slack=5.0, w=1.0))
        yy, xx = np.mgrid[0:81, 0:81]
        depth = S.Raster(-160, 160, 4, np.maximum(0, 120 - np.hypot(xx - 40, yy - 40) * 4))
        pts = rng.uniform(-100, 100, (60, 2))
        o = dict(S.DEFAULTS)
        sy = S._System(zs, cen, kinds, C, 1, o, o['north'], {3: (0.1, 20, 30)}, {z: dict(pts=pts, depth=depth) for z in zs},
                       [(a, b) for a in zs for b in zs if a != b])
        sy.target[1], sy.aimed[1] = (500, 300, 50, 1.5), True
        sy.sets.append((np.array([2, 3]), np.array([[300.0, 0], [0, 300.0]]), 40.0))
        X = np.array([[0, 0, 0], [0.3, 40, 20], [-0.2, -60, 35], [1.1, 10, -70]], float)
        cost, G, H = sy(X, True, True)
        self.assertAlmostEqual(cost, sy(X), delta=1e-6 * cost)
        for i in range(3, 12):
            h = 1e-6 if i % 3 == 0 else 1e-4
            a, b = X.ravel().copy(), X.ravel().copy()
            a[i] += h
            b[i] -= h
            num = (sy(a.reshape(4, 3)) - sy(b.reshape(4, 3))) / (4 * h)
            self.assertAlmostEqual(G[i] / num, 1.0, delta=1e-4)
        sy.few = sy.pts      # shifts() tries fewer samples; the same here
        T = np.array([[30.0, -20.0], [200.0, 100.0]])
        for t, d in zip(T, sy.shifts(X, np.array([1, 2]), T)):
            Y = X.copy()
            Y[[1, 2], 1:] += t
            self.assertAlmostEqual((sy(Y) - cost) / d, 1.0, delta=1e-6)

    def test_past_follows_pins(self):
        # no anchor: the pins say where everything goes, and what has none
        # goes by its connection
        conns = [self.conn(1, 2, (500, 0), (0, 0), (1, 0)), self.conn(2, 3, (100, 0), (0, 0), (1, 0))]
        kinds = {1: 'field', 2: 'field', 3: 'field'}
        P, _ = S.solve([1, 2, 3], {z: (0, 0) for z in kinds}, kinds, conns, None,
                       pins={1: (0, 1000, 1000), 2: (0, 1500, 1000)})
        self.assertAlmostEqual(P[1][1], 1000.0, delta=1.0)
        self.assertAlmostEqual(P[3][1], 1600.0, delta=2.0)
        self.assertAlmostEqual(P[3][2], 1000.0, delta=2.0)

    def test_near_may_overlap(self):
        # a dungeon may lie on its field and that field's town, not on a far
        # field; two fields never
        kinds = {1: 'field', 2: 'dungeon', 3: 'city', 4: 'field', 5: 'field'}
        conns = [dict(za=1, zb=2), dict(za=1, zb=3), dict(za=1, zb=4), dict(za=4, zb=5)]
        grounds = {z: {} for z in kinds}
        pairs = set(S.ground_pairs(grounds, kinds, conns))
        self.assertNotIn((2, 1), pairs)
        self.assertNotIn((2, 3), pairs)  # two steps: dungeon and town share the field
        self.assertIn((1, 4), pairs)     # fields, though joined
        self.assertIn((2, 5), pairs)     # three steps away

    def test_core(self):
        # fields and towns over their own borders; a desert reached only
        # through a dungeon isn't in it
        kinds = {1: 'field', 2: 'city', 3: 'dungeon', 4: 'field', 5: 'field'}
        conns = [dict(za=1, zb=2), dict(za=1, zb=3), dict(za=3, zb=4), dict(za=1, zb=5, loose=True)]
        self.assertEqual(S.core([1, 2, 3, 4, 5], kinds, conns, 1), {1, 2})

    def test_world_fit(self):
        # three zones 5 yalms a pixel apart, the map's y running south
        world = {1: (100, 100), 2: (200, 100), 3: (100, 300)}
        at = {1: (0.0, 0.0), 2: (500.0, 0.0), 3: (0.0, -1000.0)}
        s_, X0, Z0, px0, py0 = S.world_fit(world, at)
        self.assertAlmostEqual(s_, 5.0, places=3)
        for z, (px, py) in world.items():
            np.testing.assert_allclose((X0 + s_ * (px - px0), Z0 - s_ * (py - py0)), at[z], atol=1e-3)

    def test_warped(self):
        # 1 and 2 came out 300 east of their map places: 3, by them, goes
        # with them; 4, far off, hardly; and they themselves stay
        spot = {1: (0, 0), 2: (0, 500), 3: (100, 250), 4: (20000, 0)}
        w = S.warped(spot, {1: (300, 0), 2: (300, 500)})
        self.assertEqual((w[1], w[2]), (spot[1], spot[2]))
        self.assertAlmostEqual(w[3][0], 400, delta=15)
        self.assertAlmostEqual(w[3][1], 250, delta=15)
        self.assertLess(abs(w[4][0] - 20000), 1)

    def test_world_sends_island_off(self):
        # field 3 hangs off field 1 by a dungeon whose doors are close; the
        # world map has 3 far east: it goes east, and the dungeon's door to
        # the near side is a long way through, not pulling 1's neighbour 4
        kinds = {1: 'field', 2: 'dungeon', 3: 'field', 4: 'field', 5: 'field'}
        conns = [dict(za=1, zb=2, pa=(100, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=0.0),
                 dict(za=2, zb=3, pa=(50, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=0.0),
                 dict(za=1, zb=4, pa=(0, 100), pb=(0, 0), da=(0, 1), db=(0, -1), slack=0.0),
                 dict(za=1, zb=5, pa=(0, -100), pb=(0, 0), da=(0, -1), db=(0, 1), slack=0.0)]
        cen = {z: (0, 0) for z in kinds}
        world = {1: (100, 100, 1), 4: (100, 80, 1), 5: (100, 120, 1), 2: (130, 100, 1), 3: (600, 100, 1)}
        log = []
        P, rep = S.solve(list(kinds), cen, kinds, conns, 1, world=world, log=log)
        self.assertGreater(P[3][1], 1500.0)
        self.assertTrue(any(r['far'] for r in rep))
        self.assertLess(max(r['gap'] for r in rep if {r['za'], r['zb']} & {4, 5}), 1.0)

    def test_group_moves_clear(self):
        # field 3 hangs off dungeon 2, whose far door would put 3 right on
        # field 1: the search moves 3 clear and leaves the tunnel the walk
        conns = [dict(za=1, zb=2, pa=(0, 0), pb=(0, 0), da=(1, 0), db=(-1, 0), slack=0.0),
                 dict(za=2, zb=3, pa=(-30, 0), pb=(0, 0), da=(-1, 0), db=(1, 0), slack=0.0)]
        grounds = {1: self.disc(), 3: self.disc()}
        cen = {1: (0, 0), 2: (0, 0), 3: (0, 0)}
        log = []
        P, rep = S.solve([1, 2, 3], cen, {1: 'field', 2: 'dungeon', 3: 'field'}, conns, 1,
                         grounds=grounds, log=log)
        d = math.hypot(*(S.place(P[3], cen[3], (0, 0)) - S.place(P[1], cen[1], (0, 0))))
        self.assertGreater(d, 170.0)
        self.assertLess(max([s for _, _, s, _ in S.overlaps(P, cen, grounds, None, [(1, 3), (3, 1)])] + [0]), 0.01)


class EdgeAlpha(unittest.TestCase):
    def test_border_black_only(self):
        rgb = np.full((20, 20, 3), 200, np.uint8)
        rgb[:3] = 0            # torn edge, touches the border
        rgb[10:12, 10:12] = 0  # ink inside the paper
        a = B.edge_alpha(rgb)
        self.assertEqual(int(a[0, 5]), 0)
        self.assertEqual(int(a[10, 10]), 255)
        self.assertEqual(int(a[15, 15]), 255)


class RealData(unittest.TestCase):
    """North Gustaberg's lines out of its own DAT, when the game is here."""

    def setUp(self):
        import mesh
        game = os.path.join(B.CLIENT, 'Game', 'FINAL FANTASY XI')
        if not os.path.exists(os.path.join(game, 'VTABLE.DAT')):
            self.skipTest('no game folder')
        self.files = mesh.Files(game=game, overlays=[os.path.join(B.CLIENT, 'Ashita', 'polplugins', 'DATs', 'catseyexi')])

    def test_north_gustaberg(self):
        e = {x['name']: x for x in rid.zone_rid(106, self.files)}
        self.assertIn('z2y0', e)
        self.assertEqual(e['z2y0']['link'], 'z6k1')
        self.assertAlmostEqual(e['z2y0']['pos'][0], 660.0, delta=0.5)
        # the landing spot of the line in from Port Bastok, as zonelines.sql has it
        self.assertAlmostEqual(e['z2y1']['pos'][2], 306.236, delta=0.01)


if __name__ == '__main__':
    unittest.main()
