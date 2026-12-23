"""How well each coastal map's shore sits on the world's: of its drawn sea, the share on the world's sea; of
its painted land, the share on the world's land. python coastscore.py <atlas.json> [<atlas.json> ...]"""
import sys, json, math
files = sys.argv[1:]; sys.argv = sys.argv[:1]
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import z2w
from shape import SEA, shape
W, H = 5504, 3072
LAND = cv2.resize(np.load('out/land.npy'), (W, H), interpolation=cv2.INTER_NEAREST)
def place(A):
    L = [l for l in A['layers'] if l['id'] == 'present'][0]['world']; Y = L['w'] / W; out = {}
    for z in A['zones']:
        if z['layer'] != 'present': continue
        p = z['pose']; s = p.get('s', 1); X, Zz = p['cx'] + p['tx'], p['cz'] + p['tz']
        out[z['id']] = ((X - L['x0']) / Y, (L['z0'] - Zz) / Y, Y / s, -math.degrees(p['theta']))
    return out
res = {}
for f in files:
    A = json.load(open(f, encoding='utf8')); pl = place(A)
    for z in A['zones']:
        if z['layer'] != 'present' or z['kind'] != 'field': continue
        for sh in z['sheets']:
            if not sh['overview']: continue
            try: t = np.load(f'out/t_{sh["key"]}.npy')
            except FileNotFoundError: continue
            if (t[0] > 0).sum() < 1500 or (t[0] < 0).sum() < 1500: continue
            shape(sh['key']); sea = SEA[sh['key']]; land = t[1] > 0
            n = sea.shape[0]; k = sh['w'] / n / sh['ppy']
            G = np.vstack([z2w(z, pl[z['id']]), [0, 0, 1]]) @ np.array([[k, 0, sh['x0']], [0, -k, sh['z0']], [0, 0, 1]])
            def share(m, want):
                ys, xs = np.nonzero(m[::4, ::4]); P = np.stack([xs * 4, ys * 4, np.ones_like(xs)], 1) @ G[:2].T
                P = np.round(P).astype(int); ok = (P[:, 0] >= 0) & (P[:, 0] < W) & (P[:, 1] >= 0) & (P[:, 1] < H)
                v = np.zeros(len(P), bool); v[ok] = LAND[P[ok, 1], P[ok, 0]] == want; return v.mean()
            res.setdefault((z['name'], sh['key']), []).append((share(sea > 0, 0), share(land & (sea == 0), 1)))
print(f"{'map':28s}" + ''.join(f'  sea on sea / land on land ({i + 1})' for i in range(len(files))))
for (name, k), v in res.items():
    print(f'{name[:20] + " " + k:28s}' + ''.join(f'        {a:4.0%}  /  {b:4.0%}        ' for a, b in v))
for i in range(len(files)):
    a = np.mean([v[i][0] for v in res.values()]); b = np.mean([v[i][1] for v in res.values()])
    print(f'mean ({i + 1}): sea on sea {a:.0%}, land on land {b:.0%}')
