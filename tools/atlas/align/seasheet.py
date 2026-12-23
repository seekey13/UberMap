"""Contact sheets of maps with the detected sea tinted: out/sea<N>.jpg. Args: field|city|keys..."""
import sys
sys.path[:0] = ['..']
from shape import *
def one(k, n=300):
    z, s = SH[k]
    d, im, al = diff(k)
    L3, a3, b3 = [G(d[..., i], 3.5) for i in range(3)]
    page = np.zeros((N, N), np.uint8); page[52:-52, 52:-52] = 1
    blue = U((b3 < -2.6) & (a3 < 1.5) & (a3 - b3 > 1.5) & (L3 < 0.5)) & page
    sea = big_only(opn(clo(blue, 6), 5), 2500)
    o = im.copy(); o[sea > 0] = (o[sea > 0] * .45 + np.array([255, 120, 0]) * .55).astype(np.uint8)
    o = cv2.resize(o, (n, n), interpolation=cv2.INTER_AREA)
    cv2.rectangle(o, (0, 0), (n, 16), (255, 255, 255), -1)
    cv2.putText(o, f"{k} {z['name'][:24]}", (3, 12), 0, .4, (0, 0, 160), 1, cv2.LINE_AA)
    return o
if __name__ == '__main__':
    a = sys.argv[1:]
    ks = [k for k in KEYS if SH[k][0]['layer'] != 'other-realms' and SH[k][0]['kind'] == a[0]] if a[0] in ('field', 'city', 'dungeon') else a
    with Pool(4) as p: V = p.map(one, ks, chunksize=2)
    cols = 6; V += [np.zeros_like(V[0])] * (-len(V) % cols)
    rows = [np.hstack(V[i:i + cols]) for i in range(0, len(V), cols)]
    for j in range(0, len(rows), 4): cv2.imwrite(f'out/sea_{a[0] if a[0] in ("field","city","dungeon") else "pick"}{j // 4}.jpg', np.vstack(rows[j:j + 4]), [cv2.IMWRITE_JPEG_QUALITY, 85])
    print(len(ks), (len(rows) + 3) // 4)
