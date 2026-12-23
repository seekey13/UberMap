"""Draw a box of the world map with the zones as the viewer crops them. python look.py <place|live> <out.jpg> x0,y0,x1,y1 [width] [shapes.json]"""
import sys, json, math
sys.path[:0] = ['../align', '..']
import compose as C
src, out, box = sys.argv[1], sys.argv[2], [float(v) for v in sys.argv[3].split(',')]
Wd = int(sys.argv[4]) if len(sys.argv) > 4 else 1600
if len(sys.argv) > 5: C.SHP = json.load(open(sys.argv[5]))
if src == 'live':
    sys.argv = sys.argv[:1]
    from review import live_place
    pl = live_place()
else:
    pl = {int(k): v for k, v in json.load(open(src)).items()}
place = {i: (p[0], p[1], p[3], p[2]) for i, p in pl.items() if C.Z[i]['layer'] == 'present'}
C.render(place, box, out, W=Wd, labels=True)
# the zone-line links, red where the two lines sit further apart than 300 yalms
import cv2, numpy as np
im = cv2.imread(out); x0, y0, x1, y1 = box; f = Wd / (x1 - x0)
LN = {l['id']: l for l in C.A['lines']}
def wpx(zid, x, zz):
    if zid not in place: return None
    M = C.z2w(C.Z[zid], place[zid]); return M[:, :2] @ [x, zz] + M[:, 2]
gaps = []
for c in C.A['connections']:
    a, b = LN[c['a']], LN[c['b']]
    pa, pb = wpx(a['zone'], a['x'], a['z']), wpx(b['zone'], b['x'], b['z'])
    if pa is None or pb is None: continue
    d = float(np.hypot(*(pa - pb)))
    Ya = place[a['zone']][2]; gaps.append(d * Ya)
    col = (0, 0, 220) if d * Ya > 300 else (0, 160, 0)
    P = lambda p: (int((p[0] - x0) * f), int((p[1] - y0) * f))
    cv2.line(im, P(pa), P(pb), col, 2, cv2.LINE_AA)
cv2.imwrite(out, im)
g = sorted(gaps); print('links', len(g), 'median gap', round(g[len(g) // 2]), 'p90', round(g[len(g) * 9 // 10]), 'max', round(g[-1]), 'yalms')
