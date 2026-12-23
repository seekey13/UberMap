"""The widest zone-line gaps of a placement, in yalms. python gaps.py [place.json] [n]"""
import sys, json
sys.path[:0] = ['../align', '..']
import numpy as np
import compose as C
f = sys.argv[1] if len(sys.argv) > 1 else 'out/place.json'; n = int(sys.argv[2]) if len(sys.argv) > 2 else 40
pl = {int(k): v for k, v in json.load(open(f)).items()}
LN = {l['id']: l for l in C.A['lines']}
def w(zid, x, zz):
    p = pl[zid]; M = C.z2w(C.Z[zid], (p[0], p[1], p[3], p[2])); return M[:, :2] @ [x, zz] + M[:, 2]
rows = []
for c in C.A['connections']:
    a, b = LN[c['a']], LN[c['b']]
    if a['zone'] not in pl or b['zone'] not in pl: continue
    d = float(np.hypot(*(w(a['zone'], a['x'], a['z']) - w(b['zone'], b['x'], b['z'])))) * pl[a['zone']][3]
    rows.append((d, C.Z[a['zone']]['name'], C.Z[b['zone']]['name'], C.Z[a['zone']]['layer'], c['loose']))
rows.sort(reverse=True)
seen = set()
for d, a, b, l, loose in rows:
    if (b, a) in seen or l != 'present': continue
    seen.add((a, b))
    if len(seen) > n: break
    print(f'{d:7.0f}  {a} - {b}' + ('  (loose)' if loose else ''))
