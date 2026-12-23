"""Overlap of field and city ground (as cropped) between zones of a placement. python overlap.py <place.json> [ids]"""
import sys, json
f = sys.argv[1]; ids = [int(v) for v in sys.argv[2:]]; sys.argv = sys.argv[:1]
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
import compose as C
pl = {int(k): v for k, v in json.load(open(f)).items()}
W, H = 5504, 3072
def mask(i):
    z = C.Z[i]; p = pl[i]; M = C.z2w(z, (p[0], p[1], p[3], p[2])); m = np.zeros((H // 2, W // 2), np.uint8)
    for r in C.ringpts(z, M, 'core'): cv2.fillPoly(m, [np.round(r / 2).astype(np.int32)], 1)
    return m
zs = [i for i in pl if C.Z[i]['layer'] == 'present' and C.Z[i]['kind'] in ('field', 'city') and (not ids or i in ids or True)]
ms = {i: mask(i) for i in zs}
out = []
for a in zs:
    for b in zs:
        if a < b and (not ids or a in ids or b in ids):
            o = int((ms[a] & ms[b]).sum())
            if o: out.append((o / min(ms[a].sum(), ms[b].sum()), C.Z[a]['name'], C.Z[b]['name']))
for o, a, b in sorted(out, reverse=True)[:25]: print(f'{o:5.0%}  {a} / {b}')
