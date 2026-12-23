"""Bring the coast editor's placements back: pin the zones the person placed, place the sheets they set
apart, and draw the markup image (the world map with every placed coast on it). Run from tools/atlas/build.

  python ../align/editpull.py <edits.json> [--write]

edits.json: {key: {x, y, deg, ypp, apart, done, note}, world: {land: {k, tx, ty}}} as the editor's "Copy
placements" gives it, or the rows of its database collections "sheets" and "world" in one list ({id, data} or
{id, ...fields}). A sheet's saved ypp is ignored: its size is locked to its zone mesh, so its scale is its
editor seed's times its land's world-map size k. A sheet with no placement of its own sits at its seed, moved
with its land's world-map size (k, tx, ty), as in the editor. Without --write it only reports and draws
out/markup.png; with it, anchors.json and sheets.json are updated (then run solve.py, poses.py, trim.py)."""
import sys, json, math, os
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import Z, A, SHP, SHEETS, sheet_c
HERE = os.path.dirname(os.path.abspath(__file__))
SHEET = {sh['key']: (z, sh) for z in A['zones'] for sh in z['sheets']}

EDITOR = json.load(open('coast-site/data/coast.json'))      # the editor's seeds: each sheet's land and pose
SEED = {s['key']: s for s in EDITOR['sheets']}

def load(p):
    """the person's placements, and each land's world-map size {land: (k, tx, ty)}"""
    d = json.load(open(p))
    if isinstance(d, list):                       # database rows
        d = {r.get('id'): (r.get('data') or {k: v for k, v in r.items() if k != 'id'}) for r in d}
    world = d.get('world') if isinstance(d.get('world'), dict) else {L: d[L] for L in EDITOR['lands'] if L in d}
    LW = {L: (1.0, 0.0, 0.0) for L in EDITOR['lands']}
    for L, v in world.items():
        if L in LW and float(v.get('k', 0)) > 0: LW[L] = (float(v['k']), float(v.get('tx', 0)), float(v.get('ty', 0)))
    d = {k: v for k, v in d.items() if k in SHEET and k in SEED}
    for k, e in d.items():                        # a saved scale is ignored: the size is the mesh's
        y = SEED[k]['pose'][3] * LW[SEED[k]['land']][0]
        if abs(float(e.get('ypp', y)) - y) > 1e-6: print(f"scale {k}: saved {e['ypp']} ignored, locked at {y:g}")
        e['ypp'] = y
    for k, s in SEED.items():                     # a land scaled: its untouched maps moved with it
        k_, tx, ty = LW[s['land']]
        if k in d or (k_, tx, ty) == (1.0, 0.0, 0.0): continue
        x0, y0, deg, ypp = s['pose']
        d[k] = dict(x=x0 / k_ + tx, y=y0 / k_ + ty, deg=deg, ypp=ypp * k_, apart=bool(s.get('apart')), done=False, note='', seed=True)
    for L, (k_, tx, ty) in LW.items():
        y0 = next(s['pose'][3] for s in EDITOR['sheets'] if s['land'] == L)
        print(f"world map size {EDITOR['lands'][L]}: {k_ * 100:.1f}% = {y0 * k_:g} yalms per world-map px (start {y0:g})")
    return d

def zone_pose(z, sh, e):
    """the zone's [x, y, deg, ypp] (its centre in world px) from a sheet placed at e"""
    a = math.radians(e['deg']); k = 1 / e['ypp']; C, S = math.cos(a) * k, math.sin(a) * k
    sc, c = sheet_c(sh), z['center']; dx, dz = c[0] - sc[0], c[1] - sc[1]
    return [round(e['x'] + C * dx + S * dz, 2), round(e['y'] + S * dx - C * dz, 2), round(e['deg'], 2), round(e['ypp'], 4)]

def markup(E, out):
    """world map, each placed field map's land in light green, its coast in magenta (dashed until marked aligned)"""
    im = cv2.imread('../../../assets/Present_Map.jpg'); fill = im.copy()
    lines = []
    for key, e in E.items():
        z, sh = SHEET[key]
        a = math.radians(e['deg']); k = 1 / e['ypp']; C, S = math.cos(a) * k, math.sin(a) * k; sc = sheet_c(sh)
        M = np.array([[C, S, e['x'] - C * sc[0] - S * sc[1]], [S, -C, e['y'] - S * sc[0] + C * sc[1]]])
        for r in (SHP.get(key) or {}).get('land') or []:
            p = np.array(r, float).reshape(-1, 2); q = p @ M[:, :2].T + M[:, 2]
            if z['kind'] == 'field': cv2.fillPoly(fill, [np.round(q * 8).astype(np.int32)], (60, 160, 40), cv2.LINE_AA, 3)
            u = np.c_[(p[:, 0] - sh['x0']) * sh['ppy'] / sh['w'], (sh['z0'] - p[:, 1]) * sh['ppy'] / sh['h']]
            for i in range(len(q)):          # leave out the frame: segments along the picture's edge
                j = (i + 1) % len(q); a_, b_ = u[i], u[j]
                if any((a_[t] < .035 and b_[t] < .035) or (a_[t] > .965 and b_[t] > .965) for t in (0, 1)): continue
                lines.append((q[i], q[j], bool(e.get('done'))))
    im = cv2.addWeighted(fill, .18, im, .82, 0)
    for p, q, done in lines:
        if done: cv2.line(im, tuple(np.round(p * 8).astype(int)), tuple(np.round(q * 8).astype(int)), (126, 18, 214), 3, cv2.LINE_AA, 3)
        else:
            n = max(1, int(np.hypot(*(q - p)) / 10))
            for t in range(0, n, 2):
                a_, b_ = p + (q - p) * t / n, p + (q - p) * min(t + 1, n) / n
                cv2.line(im, tuple(np.round(a_ * 8).astype(int)), tuple(np.round(b_ * 8).astype(int)), (126, 18, 214), 3, cv2.LINE_AA, 3)
    cv2.imwrite(out, im)

if __name__ == '__main__':
    E = load(sys.argv[1]); write = '--write' in sys.argv
    anchors = json.load(open(f'{HERE}/anchors.json')); sheets = dict(SHEETS)
    for key, e in sorted(E.items()):
        z, sh = SHEET[key]
        if e.get('note'): print(f"note {key} {z['name']}: {e['note']}")
        if e.get('apart'):
            sheets[key] = [round(e['x'], 2), round(e['y'], 2), round(e['deg'], 2), round(e['ypp'], 4)]
            print('apart ', key, z['name'], sheets[key], 'moved with the world map' if e.get('seed') else '')
        else:
            sheets.pop(key, None)
            p = zone_pose(z, sh, e)
            old = anchors.get(str(z['id']))
            anchors[str(z['id'])] = p
            print('anchor', key, z['name'], old, '->', p, 'aligned' if e.get('done') else '', 'moved with the world map' if e.get('seed') else '')
    markup(E, 'out/markup.png'); print('drew out/markup.png')
    if write:
        open(f'{HERE}/anchors.json', 'w').write('{\n' + ',\n'.join(f' "{k}": {json.dumps(v)}' for k, v in sorted(anchors.items(), key=lambda t: int(t[0]))) + '\n}\n')
        open(f'{HERE}/sheets.json', 'w').write('{\n' + ',\n'.join(f'  "{k}": {json.dumps(v)}' for k, v in sheets.items()) + '\n}\n')
        print('wrote anchors.json, sheets.json')
