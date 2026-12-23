"""UberMap world patchwork - is every map at the scale the zone's mesh is?

The patchwork draws a map in yalms through the game's map table and cuts it
to the zone's mesh, so the map's art, the table and the mesh have to agree.
For every map of every zone the patchwork draws, three tests, each sure where
the others aren't:

  mesh   the mesh is in the server's yalms: the server's spots (zone line
         arrivals, NPCs, monster spawns) stand on it, at their height.  A
         mesh even 5% off in scale would leave almost none of them on it.
  art    the art the patchwork uses (an upscale, a Remapster sheet) keeps the
         game's own map's layout: scale and shift between the two, from their
         edges.  The game's own map and its own map table go together (it's
         how the game puts the player on the map).
  rim    the art straight against the mesh: the scale and shift that best line
         the walkable ground's edge up with the art's edges.  Sure where the
         paint follows the ground (cities, most fields); where it doesn't (a
         forest painted over walkable floor) it can't tell, and says so.

Run from the addon's folder with the vector pipeline's Python:
    python -I tools/world/check.py [--jobs 6] [--only 100_0,238_1]

Writes tools/world/build/register/: report.md, report.json and <map>.jpg (the
art with the walkable ground's edge at the table's placing in red, the rim
fit's in cyan where it differs, the server's spots in blue).
"""

import argparse
import json
import os
import sys
import warnings
from multiprocessing import Pool

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, '..', 'vector'))

import gamedata as gd  # noqa: E402
import mesh  # noqa: E402
import patchwork as pw  # noqa: E402
import register as R  # noqa: E402
import walk  # noqa: E402

warnings.filterwarnings('ignore')

OPT = None
SPOTS = None


def init(opt, spots):
    global OPT, SPOTS
    OPT, SPOTS = opt, spots


def one(job):
    zone, floor, row, art = job
    opt = OPT
    files = mesh.Files(game=opt.game, overlays=[opt.overlay])
    m = mesh.zone_mesh(zone, os.path.join(opt.out, 'mesh'), files)
    key = f'{zone}_{floor}'
    out = dict(key=key, zone=zone, floor=floor, art=art)
    pts = SPOTS.get(zone, np.zeros((0, 4)))
    if m is None:
        out['mesh'] = None
        return out
    d, share = walk.on_mesh(m, pts)
    out['mesh'] = dict(spots=int(len(pts)), on=round(share, 3),
                       median=round(float(np.median(d[np.isfinite(d)])), 2) if np.isfinite(d).any() else None)
    orig = os.path.join(opt.originals, key + '.png')
    if os.path.exists(orig) and os.path.normcase(os.path.abspath(orig)) != os.path.normcase(os.path.abspath(art)):
        out['art'] = R.art_vs_original(art, orig)
    else:
        out['art'] = 'is the original'
    seeds = pts[:, [0, 2]]
    near = pts[pts[:, 3] > 0][:, [0, 2]]
    floor_any = not (m['map'] == floor).any()
    try:
        c = R.check(m, row, art, seeds, floor_any=floor_any, near=near if len(near) >= 20 else seeds)
    except Exception as e:   # noqa: BLE001
        c = dict(error=repr(e))
    out['rim'] = c
    out['rim_verdict'] = rim_verdict(c)
    try:
        R.overlay(m, row, art, os.path.join(opt.out, 'register', key + '.jpg'), seeds,
                  c if out['rim_verdict'] != 'agrees' else None, floor_any=floor_any)
    except Exception:   # noqa: BLE001
        pass
    return out


def rim_verdict(c):
    if c.get('scale') is None:
        return 'no ground'
    at = abs(c['scale'] - 1) <= 0.02 and abs(c['dx']) <= 2 and abs(c['dy']) <= 2
    if at or c['table'] >= 0.85 * c['score']:
        return 'agrees'
    return 'differs'


def verdict(r):
    if r.get('mesh') is None:
        return 'no mesh'
    bad = []
    if r['mesh']['on'] < 0.8:
        bad.append('mesh')
    a = r['art']
    if isinstance(a, dict) and (abs(a['scale'] - 1) > 0.005 or abs(a['dx']) > 1 or abs(a['dy']) > 1):
        bad.append('art')
    return 'ok' if not bad else 'CHECK ' + '+'.join(bad)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    client = os.path.normpath(os.path.join(pw.ADDON[:pw.ADDON.index('.claude')] if '.claude' in pw.ADDON else pw.ADDON,
                                           '..', '..', '..', '..'))
    ap.add_argument('--jobs', type=int, default=6)
    ap.add_argument('--only', default='')
    ap.add_argument('--server', default='R:/CatsEyeXI-Dev/catseyexi')
    ap.add_argument('--dll', default=os.path.join(client, 'Game', 'FINAL FANTASY XI', 'FFXiMain.dll'))
    ap.add_argument('--game', default=os.path.join(client, 'Game', 'FINAL FANTASY XI'))
    ap.add_argument('--overlay', default=os.path.join(client, 'Ashita', 'polplugins', 'DATs', 'catseyexi'))
    ap.add_argument('--originals', default='G:/test')
    ap.add_argument('--archive', default='G:/test/not_warp_upscales')
    ap.add_argument('--out', default=os.path.join(HERE, 'build'))
    opt = ap.parse_args()
    os.makedirs(os.path.join(opt.out, 'register'), exist_ok=True)
    d = pw.load(opt)
    spots = walk.spots(opt.server)
    drawn = pw.drawn_zones(d)
    only = set(filter(None, opt.only.split(',')))
    jobs = []
    for z in sorted(drawn):
        for floor, row in sorted(d['table'][z].items()):
            key = f'{z}_{floor}'
            if only and key not in only:
                continue
            art = pw.sheet_file(key, opt, d['approved'])
            if art:
                jobs.append((z, floor, row, art))
    print(f'{len(jobs)} maps', flush=True)
    res = []
    with Pool(opt.jobs, initializer=init, initargs=(opt, spots)) as pool:
        for r in pool.imap_unordered(one, jobs):
            r['verdict'] = verdict(r)
            res.append(r)
            a = r.get('art')
            a = 'orig' if not isinstance(a, dict) else f"{a['scale']:.3f} {a['dx']:+.1f},{a['dy']:+.1f}"
            mm = r.get('mesh') or {}
            c = r.get('rim') or {}
            print(f"{r['key']:7s} {r['verdict']:12s} mesh {mm.get('on', '-')}  art {a}  rim "
                  f"{c.get('scale')} {c.get('dx')},{c.get('dy')} {r.get('rim_verdict')}", flush=True)
    res.sort(key=lambda r: (r['zone'], r['floor']))
    with open(os.path.join(opt.out, 'register', 'report.json'), 'w', encoding='utf8') as fh:
        json.dump(res, fh, indent=1)
    names = {z: n.replace('_', ' ') for z, (t, n) in d['settings'].items()}
    lines = ['| map | zone | verdict | spots on mesh | art vs game map (scale, shift) | rim fit (scale, shift) | rim |',
             '|---|---|---|---|---|---|---|']
    for r in res:
        a = r.get('art')
        a = 'is the game map' if not isinstance(a, dict) else f"{a['scale']:.3f}, {a['dx']:+.1f} {a['dy']:+.1f}"
        mm = r.get('mesh') or {}
        c = r.get('rim') or {}
        rim = '-' if c.get('scale') is None else f"{c['scale']:.3f}, {c['dx']:+.1f} {c['dy']:+.1f}"
        lines.append(f"| {r['key']} | {names.get(r['zone'], r['zone'])} | {r['verdict']} | "
                     f"{mm.get('on', '-')} of {mm.get('spots', 0)} | {a} | {rim} | {r.get('rim_verdict')} |")
    with open(os.path.join(opt.out, 'register', 'report.md'), 'w', encoding='utf8') as fh:
        fh.write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()
