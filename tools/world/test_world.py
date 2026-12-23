"""
UberMap - tests for the world patchwork, on made-up data (no game data needed).

    python -I tools/world/test_world.py

  - the map table read out of a made-up FFXiMain.dll, and to_map
  - zonelines.sql and zone_settings.sql rows read
  - a pair of zones' arrival spots registered: the offset found though one
    spot has no partner, and the pairs matched
  - the fit: a loop of zones that closes is laid out within TOL; one that
    doesn't close by 300 yalms shares the gap round the loop rather than
    letting one line take it all
  - Adoulin's zone files (83635 + zone from 256)
  - a spot's height on the mesh
  - register's shift and scale search: a picture moved and enlarged is found
    moved and enlarged by as much

Prints each check and exits 1 if any fails.
"""

import os
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, '..', 'vector'))

import gamedata as gd  # noqa: E402
import mesh  # noqa: E402
import patchwork as pw  # noqa: E402
import register as R  # noqa: E402
import walk  # noqa: E402

FAILED = []


def check(name, ok, detail=''):
    print(('ok   ' if ok else 'FAIL ') + name + (f'  ({detail})' if detail else ''))
    if not ok:
        FAILED.append(name)


def row(zone, floor, scale, ox, oy, place=0):
    return struct.pack('<hbBBbhhhh', zone, floor, place, 0, scale, 0, 0, ox, oy)


def test_map_table():
    data = (b'junk' * 10 + row(100, 0, 1, -312, -248) + row(101, 0, 1, -200, -248)
            + row(102, 0, 1, -256, -248) + row(238, 1, 4, -240, -328) + row(238, 2, 4, -304, -120)
            + row(0, 0, 0, 0, 0) + b'tail')
    t = gd.map_table(data)
    check('map table: every zone read', sorted(t) == [100, 101, 102, 238], str(sorted(t)))
    check('map table: a zone of two maps', sorted(t[238]) == [1, 2])
    r = t[238][2]
    check('map table: scale and offsets', (r['scale'], r['ox'], r['oy']) == (4, -304, -120), str(r))
    mx, my = gd.to_map(t[100][0], -559.963, -602.479)
    # West Ronfaure's La Theine exit, (200, 368) in the game's map units
    check('to_map: a known spot', abs(mx - 200.0) < 0.5 and abs(my - 368.5) < 0.5, f'{mx:.1f}, {my:.1f}')


def test_sql():
    zl = gd.zonelines("INSERT INTO `zonelines` VALUES (808465274,108,106,-518.867,35.538,588.640,50);\n")
    check('zonelines: from, to, x, z', zl == [(808465274, 108, 106, -518.867, 588.64)], str(zl))
    zs = gd.zone_settings("INSERT INTO `zone_settings` VALUES (230,1,'127.0.0.1',54230,'Southern_San_dOria',"
                          "0,0,0,0,0,0.00,0);\n")
    check('zone_settings: type and name', zs == {230: (1, 'Southern_San_dOria')}, str(zs))


def test_register():
    rng = np.random.default_rng(1)
    a = [(100.0, 50.0), (140.0, -30.0), (-60.0, 10.0)]
    off = np.array([1200.0, -800.0])
    b = [tuple(np.array(p) - off + rng.normal(0, 8, 2)) for p in a]
    a.append((900.0, 900.0))          # a spot with no partner
    o, pairs = pw.register(a, b)
    check('register: offset found', np.hypot(*(o - off)) < 10, f'{o.round(1)}')
    check('register: pairs matched', sorted(pairs) == [(0, 0), (1, 1), (2, 2)], str(pairs))


def edge(A, B, a, b):
    return dict(A=A, B=B, a=[a], b=[b], pairs=[(0, 0)], offset=np.array(a) - np.array(b))


def test_solve():
    # three zones, each 1000 yalms east of the last, and back round to the
    # first: the loop closes
    es = [edge(1, 2, (500, 0), (-500, 0)), edge(2, 3, (500, 0), (-500, 0)), edge(1, 3, (1000, 20), (-1000, 20))]
    T, comp, res = pw.solve({1, 2, 3}, es, {1, 2, 3})
    worst = max(r[2] for r in res)
    check('solve: a loop that closes, within TOL', worst <= pw.TOL + 1e-3, f'{worst:.2f}')
    check('solve: one component', len(set(comp.values())) == 1)
    # the same loop 300 yalms short: shared out, not left on one line
    es[2] = edge(1, 3, (1000, 20), (-700, 20))
    T, comp, res = pw.solve({1, 2, 3}, es, {1, 2, 3})
    worst = max(r[2] for r in res)
    check('solve: a loop 300 short shares the gap', worst < 200, f'worst {worst:.1f}')


def test_zone_file():
    check('zone files: before Adoulin', mesh.zone_file(255) == 355)
    check('zone files: Adoulin on', mesh.zone_file(256) == 83891 and mesh.zone_file(260) == 83895)


def test_heights():
    # a floor at height 5 (the mesh's up), a roof above it at 12
    tri = np.array([[[0, 5, 0], [10, 5, 0], [0, 5, 10]], [[0, 12, 0], [10, 12, 0], [0, 12, 10]]], np.float32)
    m = {'tris': tri}
    h = sorted(walk.heights_at(m, 2.0, 2.0))
    check('heights: every surface over a spot', np.allclose(h, [5, 12]), str(h))
    d, share = walk.on_mesh(m, np.array([[2.0, -5.5, 2.0, 2], [20.0, -5.0, 20.0, 2]]))
    check('on_mesh: on the floor, and off the mesh', abs(d[0] - 0.5) < 1e-6 and np.isinf(d[1]) and share == 0.5,
          f'{d}, {share}')


def test_search():
    S = 512
    yy, xx = np.mgrid[0:S, 0:S]
    base = ((np.hypot(xx - 256, yy - 256) // 1 % 37) < 2).astype(np.float32)
    base += ((xx * 3 + yy) % 53 < 2)
    # the 'art': the base enlarged 4% about the centre and moved 6 right, 3 down
    art = R.scaled(base, 1.04)
    art = np.roll(np.roll(art, 3, axis=0), 6, axis=1)
    v, s, dx, dy = R.search(art, base, np.exp(np.arange(-0.06, 0.0601, 0.01)), 16)
    check('search: scale and shift found', abs(s - 1.04) < 0.011 and (dx, dy) == (6, 3), f'{s:.3f} {dx},{dy}')


if __name__ == '__main__':
    for t in (test_map_table, test_sql, test_register, test_solve, test_zone_file, test_heights, test_search):
        t()
    if FAILED:
        print(f'{len(FAILED)} failed')
        sys.exit(1)
    print('all passed')
