"""Per map, its coast fit at several world scales side by side: out/strip<n>.jpg. python strip.py tag1 tag2 ... -- key ..."""
import sys, json
a = sys.argv[1:]; i = a.index('--'); tags, keys = a[:i], a[i + 1:]
sys.argv = sys.argv[:1]
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from review import tile, Z, A
pls = {t: {int(k): v for k, v in json.load(open(f'out/place{t}.json')).items()} for t in tags}
rows = []
for k in keys:
    z = [z for z in A['zones'] for s in z['sheets'] if s['key'] == k][0]; sh = [s for s in z['sheets'] if s['key'] == k][0]
    rows.append(np.hstack([tile(z, sh, pls[t][z['id']], size=330, pad=1.3) for t in tags]))
for j in range(0, len(rows), 4): cv2.imwrite(f'out/strip{j // 4}.jpg', np.vstack(rows[j:j + 4]), [cv2.IMWRITE_JPEG_QUALITY, 88])
