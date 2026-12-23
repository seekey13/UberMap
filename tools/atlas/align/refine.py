"""Refine coastal maps' poses near a placement: shift and turn each to maximise the mean of (its drawn sea on
the world's sea, its painted land on the world's land). python refine.py <place.json> <out.json> [radius px] [keys]"""
import sys, json
src, dst = sys.argv[1], sys.argv[2]; R = float(sys.argv[3]) if len(sys.argv) > 3 else 80; keys = sys.argv[4:]
sys.argv = sys.argv[:1]
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import z2w, Z, A
from shape import SEA, shape
W, H = 5504, 3072
LAND = cv2.resize(np.load('out/land.npy'), (W, H), interpolation=cv2.INTER_NEAREST)
pl = {int(k): v for k, v in json.load(open(src)).items()}
TURN, GAIN = .004, .03     # cost of a degree of turn; least gain worth a move
def pts(m, sh):
    ys, xs = np.nonzero(m[::3, ::3]); n = m.shape[0]; k = sh['w'] / n / sh['ppy']
    return np.stack([sh['x0'] + xs * 3 * k, sh['z0'] - ys * 3 * k], 1)     # zone yalms
def score(z, p, S, Lp):
    M = z2w(z, (p[0], p[1], p[3], p[2]))
    def share(P, want):
        q = np.round(P @ M[:, :2].T + M[:, 2]).astype(int)
        ok = (q[:, 0] >= 0) & (q[:, 0] < W) & (q[:, 1] >= 0) & (q[:, 1] < H)
        v = np.zeros(len(q), bool); v[ok] = LAND[q[ok, 1], q[ok, 0]] == want; return v.mean()
    a, b = share(S, 0), share(Lp, 1); return (a + b) / 2 - TURN * abs(p[2]), a, b
out = dict(pl)
for z in A['zones']:
    if z['layer'] != 'present' or z['kind'] != 'field' or z['id'] not in pl: continue
    for sh in z['sheets']:
        if not sh['overview'] or (keys and sh['key'] not in keys): continue
        try: t = np.load(f'out/t_{sh["key"]}.npy')
        except FileNotFoundError: continue
        if (t[0] > 0).sum() < 1500 or (t[0] < 0).sum() < 1500: continue
        shape(sh['key']); sea = SEA[sh['key']] > 0
        S, Lp = pts(sea, sh), pts((t[1] > 0) & ~sea, sh)
        p0 = pl[z['id']]; best = (score(z, p0, S, Lp), p0)
        for step, rad in ((8, R), (2, 10)):
            c = best[1]
            for dx in np.arange(-rad, rad + .1, step):
                for dy in np.arange(-rad, rad + .1, step):
                    for r in range(-8, 9, 2) if step == 8 else (c[2] - 1, c[2], c[2] + 1):
                        p = [c[0] + dx, c[1] + dy, r, c[3]]
                        s = score(z, p, S, Lp)
                        if s[0] > best[0][0] + 1e-9: best = (s, p)
        s0 = score(z, p0, S, Lp)
        print(f"{z['name'][:22]:22s} {sh['key']:6s} {s0[0]:.2f} ({s0[1]:.0%}/{s0[2]:.0%}) -> {best[0][0]:.2f} ({best[0][1]:.0%}/{best[0][2]:.0%})  moved {np.hypot(best[1][0]-p0[0], best[1][1]-p0[1]):.0f}px r {p0[2]}->{best[1][2]}")
        if best[0][0] - s0[0] >= GAIN: out[z['id']] = [float(best[1][0]), float(best[1][1]), int(best[1][2]), best[1][3]]
        else: print('   kept')
json.dump(out, open(dst, 'w'))
