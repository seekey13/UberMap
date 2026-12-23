"""One tile per coastal map: the world map round the zone, the world's coast (green), the map's own
coast (red: its painted land; blue: its sea), drawn at a pose. out/review_<tag><n>.jpg

python review.py <tag> live            the poses in site/data/atlas.json (Y from its world rect)
python review.py <tag> place <file>    a placement file: zone id -> [px, py, deg cw, yalms per px]"""
import sys, json, math
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import Z, A, SHP, z2w
from shape import SEA, shape, KEYS, SH
W, H = 5504, 3072
WM = cv2.imread('../../../assets/Present_Map.jpg')
LAND = cv2.resize(np.load('out/land.npy'), (W, H), interpolation=cv2.INTER_NEAREST)
def live_place():
    L = [l for l in A['layers'] if l['id'] == 'present'][0]['world']
    Y = L['w'] / W
    out = {}
    for z in A['zones']:
        if z['layer'] != 'present': continue
        p = z['pose']; s = p.get('s', 1)
        X, Zz = p['cx'] + p['tx'], p['cz'] + p['tz']           # where the centre lands, yalms
        out[z['id']] = ((X - L['x0']) / Y, (L['z0'] - Zz) / Y, -math.degrees(p['theta']), Y / s)
    return out
def tile(z, sh, pl, size=420, pad=1.15):
    M = z2w(z, (pl[0], pl[1], pl[3], pl[2]))         # zone yalms -> world px (z2w takes Y before the turn)
    n = 1024; k = sh['w'] / n / sh['ppy']
    Pg = np.array([[k, 0, sh['x0']], [0, -k, sh['z0']], [0, 0, 1]])
    G = np.vstack([M, [0, 0, 1]]) @ Pg                 # page px -> world px
    cr = np.array([[0, 0, 1], [n, 0, 1], [0, n, 1], [n, n, 1]]) @ G[:2].T
    c = cr.mean(0); half = (cr.max(0) - cr.min(0)).max() / 2 * pad
    x0, y0 = c - half; f = size / (2 * half)
    V = np.array([[f, 0, -x0 * f], [0, f, -y0 * f], [0, 0, 1]])
    im = cv2.warpAffine(WM, V[:2], (size, size), flags=cv2.INTER_AREA, borderValue=(200, 200, 200))
    land = cv2.warpAffine(LAND, V[:2], (size, size), flags=cv2.INTER_NEAREST)
    cs, _ = cv2.findContours(land, cv2.RETR_LIST, cv2.CHAIN_APPROX_NONE)
    cv2.drawContours(im, cs, -1, (0, 150, 0), 2, cv2.LINE_AA)
    T = V @ G
    _, landm, _ = shape(sh['key'])
    sea = SEA.get(sh['key'])
    if sea is not None and sea.any():
        s2 = cv2.warpAffine(sea, T[:2], (size, size), flags=cv2.INTER_NEAREST)
        cs, _ = cv2.findContours(s2, cv2.RETR_LIST, cv2.CHAIN_APPROX_NONE)
        cv2.drawContours(im, cs, -1, (220, 90, 0), 1, cv2.LINE_AA)
    if landm is not None:
        l2 = cv2.warpAffine(landm, T[:2], (size, size), flags=cv2.INTER_NEAREST)
        cs, _ = cv2.findContours(l2, cv2.RETR_LIST, cv2.CHAIN_APPROX_NONE)
        cv2.drawContours(im, cs, -1, (0, 0, 230), 2, cv2.LINE_AA)
    pg = (cr @ np.array([[f, 0], [0, f]]) - [x0 * f, y0 * f]).astype(np.int32)[[0, 1, 3, 2]]
    cv2.polylines(im, [pg], True, (90, 90, 90), 1, cv2.LINE_AA)
    cv2.rectangle(im, (0, 0), (size, 18), (255, 255, 255), -1)
    cv2.putText(im, f"{sh['key']} {z['name'][:22]}  Y={pl[3]:.2f} r={pl[2]:.0f}", (4, 13), 0, .42, (0, 0, 150), 1, cv2.LINE_AA)
    return im
if __name__ == '__main__':
    tag, mode = sys.argv[1], sys.argv[2]
    pl = live_place() if mode == 'live' else {int(k): v for k, v in json.load(open(sys.argv[3])).items()}
    keys = sys.argv[4:] if len(sys.argv) > 4 else None
    tiles = []
    for z in A['zones']:
        if z['layer'] != 'present' or z['id'] not in pl: continue
        for sh in z['sheets']:
            if not sh['overview']: continue
            if keys and sh['key'] not in keys: continue
            if not keys:
                s = SHP.get(sh['key'], {})
                if 'land' not in s or z['kind'] != 'field': continue
            tiles.append(tile(z, sh, pl[z['id']]))
    cols = 4; tiles += [np.zeros_like(tiles[0])] * (-len(tiles) % cols)
    rows = [np.hstack(tiles[i:i + cols]) for i in range(0, len(tiles), cols)]
    for j in range(0, len(rows), 3):
        cv2.imwrite(f'out/review_{tag}{j // 3}.jpg', np.vstack(rows[j:j + 3]), [cv2.IMWRITE_JPEG_QUALITY, 88])
    print(len(tiles), 'tiles')
