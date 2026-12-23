"""Fit each coastal map's shore to the world map's coast with the scale free: out/fitscale.json.

For every map whose coast template (coast.py, out/t_<key>.npy) has both shore sides, search yalms per
world pixel Y, a turn and a shift near the zone's world-map label, scoring the map's shore band
(+1 land side, -1 sea side) against the world's signed coast. Prints each map's best Y and how
sharply the score peaks there."""
import sys, json, re
from multiprocessing import Pool
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import Z, A
from pts import P
cv2.setNumThreads(1)
W, H = 5504, 3072
Q = 2                                   # world px per search cell
LAND = np.load('out/land.npy')          # 2752 x 1536, 1 = land
di = cv2.distanceTransform(LAND, cv2.DIST_L2, 5) - cv2.distanceTransform(1 - LAND, cv2.DIST_L2, 5)
SG = np.tanh(di / 5).astype(np.float32)  # half-res px
n_ = lambda s: re.sub(r'[^a-z0-9]', '', s.lower().replace('the ', ''))
def label(z):
    c = [(p[1], p[2]) for p in P if n_(p[0]) == n_(z['name'].replace(' [S]', '')) and p[3] == 'present']
    return np.array(c[0], float) if c else None
YS = np.geomspace(4, 24, 41)
ROTS = np.arange(-12, 12.1, 3)
import os
if os.environ.get('FIT_Y'): YS = np.array([float(v) for v in os.environ['FIT_Y'].split(',')]); ROTS = np.arange(-12, 12.1, 1.5)
if os.environ.get('FIT_ROT'): ROTS = np.arange(-float(os.environ['FIT_ROT']), float(os.environ['FIT_ROT']) + .01, 1.0)
# FIT_NEAR='key:x,y;key:x,y' searches round another point than the zone's label
NEAR = {k: np.array([float(v) for v in xy.split(',')]) for k, xy in (q.split(':') for q in os.environ.get('FIT_NEAR', '').split(';') if q)}
def fit(args):
    k, near, R = args
    zid = [z for z in A['zones'] for s in z['sheets'] if s['key'] == k][0]['id']
    z = Z[zid]; sh = [s for s in z['sheets'] if s['key'] == k][0]
    t = np.load(f'out/t_{k}.npy')[0].astype(np.float32)   # 1024 x 1024 over the page
    n = t.shape[0]
    c = np.array(z['center'], float)
    best = []
    for Y in YS:
        row = []
        for r in ROTS:
            # page px -> zone yalms -> world px (about the zone centre, at 0,0) -> search cells
            k_ = sh['w'] / n / sh['ppy']
            Pg = np.array([[k_, 0, sh['x0']], [0, -k_, sh['z0']], [0, 0, 1]])
            a = np.radians(r); C, S = np.cos(a) / Y, np.sin(a) / Y
            M = np.array([[C, S, -(C * c[0] + S * c[1])], [S, -C, -(S * c[0] - C * c[1])], [0, 0, 1]])
            G = np.diag([1 / Q, 1 / Q, 1]) @ M @ Pg
            cr = np.array([[0, 0, 1], [n, 0, 1], [0, n, 1], [n, n, 1]]) @ G[:2].T
            o = np.floor(cr.min(0)).astype(int); wh = np.ceil(cr.max(0)).astype(int) - o + 1
            G2 = G.copy(); G2[:2, 2] -= o
            tt = cv2.warpAffine(t, G2[:2], (int(wh[0]), int(wh[1])), flags=cv2.INTER_AREA)
            norm = np.abs(tt).sum()
            if norm < 30: row.append((-9, 0, 0)); continue
            # window: the zone centre within R world px of 'near'
            cx, cy = near / Q                      # centre in cells
            x0 = int(cx - R / Q + o[0]); y0 = int(cy - R / Q + o[1])
            ww, hh = int(2 * R / Q) + tt.shape[1], int(2 * R / Q) + tt.shape[0]
            win = np.full((hh, ww), -1, np.float32)
            X0, Y0 = max(x0, 0), max(y0, 0); X1, Y1 = min(x0 + ww, SG.shape[1]), min(y0 + hh, SG.shape[0])
            win[Y0 - y0:Y1 - y0, X0 - x0:X1 - x0] = SG[Y0:Y1, X0:X1]
            m = cv2.matchTemplate(win, tt, cv2.TM_CCORR) / norm
            _, v, _, p = cv2.minMaxLoc(m)
            # centre of zone in world px
            pos = (float((x0 + p[0] - o[0]) * Q), float((y0 + p[1] - o[1]) * Q))
            row.append((float(v), pos[0], pos[1]))
        j = int(np.argmax([q[0] for q in row]))
        best.append((float(Y), float(ROTS[j]), *row[j]))
    return k, z['name'], best
if __name__ == '__main__':
    R = float(sys.argv[1]) if len(sys.argv) > 1 else 300
    keys = sys.argv[2:]
    jobs = []
    for z in A['zones']:
        if z['layer'] != 'present' or z['kind'] != 'field': continue
        for s in z['sheets']:
            if not s['overview'] and s['key'] not in keys: continue
            try: t = np.load(f'out/t_{s["key"]}.npy')[0]
            except FileNotFoundError: continue
            if (t > 0).sum() < 1500 or (t < 0).sum() < 1500: continue
            if keys and s['key'] not in keys: continue
            near = NEAR.get(s['key'], label(z))
            if near is None: print('no label', z['name']); continue
            jobs.append((s['key'], near, R))
    with Pool(4) as p: res = p.map(fit, jobs)
    out = {}
    for k, name, best in res:
        b = max(best, key=lambda q: q[2])
        sc = np.array([q[2] for q in best])
        # Ys within 0.02 of the top score: how well the scale is pinned
        ok = [q[0] for q in best if q[2] >= b[2] - 0.02]
        out[k] = dict(zone=name, Y=b[0], rot=b[1], score=b[2], x=b[3], y=b[4], Yrange=[min(ok), max(ok)], curve=[[round(q[0], 2), round(q[2], 3)] for q in best])
        print(f"{k:6s} {name[:22]:22s} Y={b[0]:5.2f} [{min(ok):5.2f}-{max(ok):5.2f}] rot={b[1]:+5.1f} score={b[2]:.3f} at ({b[3]:.0f},{b[4]:.0f})")
    tag = os.environ.get('FIT_TAG', '')
    json.dump(out, open(f'out/fitscale{tag}.json', 'w'), indent=0)
    if tag:   # a placement file for review.py: zone id -> [px, py, deg cw, Y]
        ids = {s['key']: z['id'] for z in A['zones'] for s in z['sheets']}
        best = {}
        for k, v in out.items():
            i = ids[k]
            if i not in best or v['score'] > best[i][4]: best[i] = [v['x'], v['y'], v['rot'], v['Y'], v['score']]
        json.dump({i: b[:4] for i, b in best.items()}, open(f'out/place{tag}.json', 'w'))
