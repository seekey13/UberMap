"""Each sheet blended over the world map at its pose, its traced coast in red. Run from tools/atlas/build.

python overlay.py <out.jpg> <place.json> <key>[@x,y,deg,ypp] ...
  place.json: zone id -> [px, py, deg cw, yalms per world px] (the solver's file)
  key@x,y,deg,ypp: place that sheet on its own: its centre at world px (x, y), turned deg clockwise
Env: OV_PAD (tile margin, default 1.3), OV_ALPHA (sheet opacity, default .55), OV_SIZE (tile px, 520)."""
import sys, json, os, math
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from compose import Z, A, SHP, z2w, SHEETS
W, H = 5504, 3072
WM = cv2.imread('../../../assets/Present_Map.jpg')
SHEET = {sh['key']: (z, sh) for z in A['zones'] for sh in z['sheets']}
PAD = float(os.environ.get('OV_PAD', 1.3)); ALPHA = float(os.environ.get('OV_ALPHA', .55)); SIZE = int(os.environ.get('OV_SIZE', 520))

def sheet_px_to_world(z, sh, pl):
    """2x3: sheet image px (u, v) -> world px, for zone pose pl = (px, py, deg, ypp)"""
    M = z2w(z, (pl[0], pl[1], pl[3], pl[2]))
    P = np.array([[1 / sh['ppy'], 0, sh['x0']], [0, -1 / sh['ppy'], sh['z0']], [0, 0, 1]])
    return (np.vstack([M, [0, 0, 1]]) @ P)[:2]

def sheet_pose_to_affine(sh, x, y, deg, ypp):
    """2x3 for a sheet placed on its own: centre at (x, y), deg clockwise, ypp yalms per world px"""
    a = math.radians(deg); k = 1 / (sh['ppy'] * ypp); C, S = math.cos(a) * k, math.sin(a) * k
    cu, cv = sh['w'] / 2, sh['h'] / 2
    return np.array([[C, -S, x - (C * cu - S * cv)], [S, C, y - (S * cu + C * cv)]])

def tile(key, G):
    z, sh = SHEET[key]
    img = cv2.imread(f"site/{sh['img']}")
    cr = np.array([[0, 0, 1], [sh['w'], 0, 1], [0, sh['h'], 1], [sh['w'], sh['h'], 1]]) @ G.T
    c = cr.mean(0); half = (cr.max(0) - cr.min(0)).max() / 2 * PAD
    x0, y0 = c - half; s = SIZE / (2 * half)
    T = np.array([[s, 0, -x0 * s], [0, s, -y0 * s], [0, 0, 1]])
    base = cv2.warpAffine(WM, T[:2], (SIZE, SIZE), borderValue=(40, 30, 20))
    Gi = (T @ np.vstack([G, [0, 0, 1]]))[:2]
    Gi_img = Gi @ np.diag([sh['w'] / img.shape[1], sh['h'] / img.shape[0], 1])
    warped = cv2.warpAffine(img, Gi_img, (SIZE, SIZE))
    mask = cv2.warpAffine(np.full(img.shape[:2], 255, np.uint8), Gi_img, (SIZE, SIZE)) > 0
    out = base.copy(); out[mask] = (base[mask] * (1 - ALPHA) + warped[mask] * ALPHA).astype(np.uint8)
    for r in (SHP.get(key) or {}).get('land') or []:
        p = np.array(r, float).reshape(-1, 2)                      # zone yalms
        u = np.c_[(p[:, 0] - sh['x0']) * sh['ppy'], (sh['z0'] - p[:, 1]) * sh['ppy'], np.ones(len(p))]
        q = (u @ Gi.T).astype(np.int32)
        cv2.polylines(out, [q], True, (40, 40, 230), 1, cv2.LINE_AA)
    cv2.putText(out, f"{key} {z['name']}", (6, 18), cv2.FONT_HERSHEY_SIMPLEX, .5, (0, 0, 0), 3)
    cv2.putText(out, f"{key} {z['name']}", (6, 18), cv2.FONT_HERSHEY_SIMPLEX, .5, (255, 255, 255), 1)
    return out

if __name__ == '__main__':
    out, PL = sys.argv[1], {int(k): v for k, v in json.load(open(sys.argv[2])).items()}
    tiles = []
    for a in sys.argv[3:]:
        key, _, pose = a.partition('@')
        z, sh = SHEET[key]
        if not pose and key in SHEETS: pose = ','.join(map(str, SHEETS[key]))
        G = sheet_pose_to_affine(sh, *map(float, pose.split(','))) if pose else sheet_px_to_world(z, sh, PL[z['id']])
        tiles.append(tile(key, G))
    cols = min(3, len(tiles)); rows = -(-len(tiles) // cols)
    grid = np.full((rows * SIZE, cols * SIZE, 3), 30, np.uint8)
    for i, t in enumerate(tiles): grid[(i // cols) * SIZE:(i // cols + 1) * SIZE, (i % cols) * SIZE:(i % cols + 1) * SIZE] = t
    cv2.imwrite(out, grid, [cv2.IMWRITE_JPEG_QUALITY, 88])
