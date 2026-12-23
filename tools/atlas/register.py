"""UberMap atlas - does each map's art sit where the map table says?

The patchwork puts a map down in yalms through the game's map table (scale and
offset, tools/place.lua's to_map) and cuts it to the zone's collision mesh,
which is in yalms already.  That only works if the art is drawn at the scale
and place the table gives.  This checks it against the mesh: the mesh's
walkable ground is drawn onto the map through the table, and the scale and
shift that best line the ground's edges up with the edges in the picture are
searched for.  A map that's right comes out at scale 1 and shift 0.

The search: the picture's edges (Sobel on its luminance) against the ground's
rim, both blurred a little, as normalised cross-correlation over shifts (FFT)
for each scale in turn about the map's centre; first coarse at 512, then fine
at 1024 around the coarse best.  The score at the table's own placing is kept
too, so a best that isn't really better than the table (a map whose paint
doesn't follow the ground) isn't taken for a misplaced one.
"""

import numpy as np
import cv2
from PIL import Image

import mesh
import walk

# The map's grid: the 16-unit border round it holds the letters and the torn
# edge, not the zone.
GRID0, GRID1 = 16, 496
# How near a server spot the ground's edge must be to count, in yalms.
NEAR = 60.0


def art_edges(path, up):
    S = 512 * up
    img = np.array(Image.open(path).convert('RGBA'))
    a = img[:, :, 3:4].astype(np.float32) / 255
    rgb = img[:, :, :3].astype(np.float32) * a + 128 * (1 - a)   # see-through as mid grey
    g = cv2.cvtColor(rgb.astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    g = cv2.resize(g, (S, S), interpolation=cv2.INTER_AREA)
    g = cv2.GaussianBlur(g, (0, 0), 0.8 * up)
    e = np.hypot(cv2.Sobel(g, cv2.CV_32F, 1, 0, ksize=3), cv2.Sobel(g, cv2.CV_32F, 0, 1, ksize=3))
    e = np.minimum(e, np.percentile(e, 99) + 1e-6)
    m = np.zeros_like(e)
    m[GRID0 * up:GRID1 * up, GRID0 * up:GRID1 * up] = 1
    return e * m


def rim(ground, up, near=None):
    """The ground's edge, blurred; only where 'near' (a mask) is, if given."""
    g = ground.astype(np.uint8)
    k = np.ones((3, 3), np.uint8)
    r = (cv2.dilate(g, k) - cv2.erode(g, k)).astype(np.float32)
    if near is not None:
        r *= near
    return cv2.GaussianBlur(r, (0, 0), 0.7 * up)


def near_seeds(row, up, seeds, yalms):
    """Where on the map is within 'yalms' of a seed: the edge of the ground
    far from anyone is the land past a zone line, not the zone's edge."""
    S = 512 * up
    m = np.ones((S, S), np.uint8)
    c, r = walk.map_frame(row, up)(seeds[:, 0], seeds[:, 1])
    ok = (c >= 0) & (c < S) & (r >= 0) & (r < S)
    m[np.round(r[ok]).astype(int).clip(0, S - 1), np.round(c[ok]).astype(int).clip(0, S - 1)] = 0
    d = cv2.distanceTransform(m, cv2.DIST_L2, 5)
    return (d <= yalms * row['scale'] / 5.0 * up).astype(np.float32)


def scaled(img, s):
    S = img.shape[0]
    c = S / 2.0
    M = np.array([[s, 0, c - s * c], [0, s, c - s * c]], np.float32)
    return cv2.warpAffine(img, M, (S, S), flags=cv2.INTER_LINEAR)


def ncc_map(a, b):
    """Normalised cross-correlation of b moved by every shift against a:
    out[dy, dx] for b shifted by (dx, dy), FFT-wrapped (shifts kept small)."""
    a = a - a.mean()
    b = b - b.mean()
    na, nb = np.linalg.norm(a), np.linalg.norm(b)
    if na == 0 or nb == 0:
        return np.zeros(a.shape, np.float32)
    F = np.fft.rfft2(a) * np.conj(np.fft.rfft2(b))
    return (np.fft.irfft2(F, s=a.shape) / (na * nb)).astype(np.float32)


def best_shift(c, reach):
    """The best (value, dx, dy) of an ncc_map within 'reach' pixels."""
    H, W = c.shape
    ys = np.r_[0:reach + 1, H - reach:H]
    xs = np.r_[0:reach + 1, W - reach:W]
    sub = c[np.ix_(ys, xs)]
    i, j = np.unravel_index(int(sub.argmax()), sub.shape)
    dy, dx = ys[i], xs[j]
    dy = dy - H if dy > H // 2 else dy
    dx = dx - W if dx > W // 2 else dx
    return float(sub[i, j]), int(dx), int(dy)


def search(edges, rimmap, scales, reach):
    best = None
    for s in scales:
        v, dx, dy = best_shift(ncc_map(edges, scaled(rimmap, s)), reach)
        if best is None or v > best[0]:
            best = (v, float(s), dx, dy)
    return best


def ground(m, row, up, seeds, floor_any=False):
    """The map's walkable ground (walk.walkable) on its own grid, 512*up."""
    return walk.walkable(m, row, up, seeds, floor_any=floor_any)


def check(m, row, path, seeds, floor_any=False, near=None):
    """{ scale, dx, dy (map units), score, table (the score at the table's own
    placing), ground (share of the map that's walkable) } for the art at
    'path' against mesh m on map row 'row', the ground flooded from 'seeds'
    (x, z); only its edge near 'near' (x, z; default the seeds) counts."""
    near = seeds if near is None else near
    out = {}
    g1 = ground(m, row, 1, seeds, floor_any)
    out['ground'] = float(g1.mean())
    if g1.sum() < 50:
        out.update(scale=None, dx=None, dy=None, score=None, table=None)
        return out
    # coarse, at 512: the best few scales, the table's own always among them
    e1, r1 = art_edges(path, 1), rim(g1, 1, near_seeds(row, 1, near, NEAR))
    coarse = []
    for s in np.exp(np.arange(np.log(0.7), np.log(1.43), 0.01)):
        v, dx, dy = best_shift(ncc_map(e1, scaled(r1, s)), 24)
        coarse.append((v, s))
    coarse.sort(reverse=True)
    picks = [1.0]
    for v, s in coarse:
        if len(picks) >= 4:
            break
        if all(abs(np.log(s / p)) > 0.02 for p in picks):
            picks.append(s)
    # fine, at 1024 round each
    g2 = ground(m, row, 2, seeds, floor_any)
    e2, r2 = art_edges(path, 2), rim(g2, 2, near_seeds(row, 2, near, NEAR))
    best = None
    for p in picks:
        b = search(e2, r2, p * np.exp(np.arange(-0.012, 0.0121, 0.002)), 56)
        if best is None or b[0] > best[0]:
            best = b
    v, s, dx, dy = best
    table = float(ncc_map(e2, r2)[0, 0])
    out.update(scale=round(s, 4), dx=dx / 2.0, dy=dy / 2.0, score=round(v, 4), table=round(table, 4))
    return out


def verdict(c, tol_s=0.008, tol_d=1.5):
    """'ok', 'off' (the best is clearly better than the table and not at it),
    'unsure' (the best isn't at the table but barely beats it) or 'no ground'."""
    if c.get('scale') is None:
        return 'no ground'
    at = abs(c['scale'] - 1) <= tol_s and abs(c['dx']) <= tol_d and abs(c['dy']) <= tol_d
    if at:
        return 'ok'
    if c['table'] <= 0 or c['score'] > 1.25 * c['table']:
        return 'off'
    return 'unsure'


def overlay(m, row, path, out, seeds, fit=None, floor_any=False):
    """The art with the walkable ground's rim drawn on at the table's placing
    (red) and, if given and not the table's, at the fitted one (cyan); the
    seeds as blue dots."""
    up = 2
    S = 512 * up
    img = np.array(Image.open(path).convert('RGB').resize((S, S), Image.LANCZOS))
    g = ground(m, row, up, seeds, floor_any).astype(np.uint8)
    k = np.ones((3, 3), np.uint8)
    r = (cv2.dilate(g, k) - g) > 0
    img[r] = (255, 0, 0)
    if fit and fit.get('scale') and (fit['scale'] != 1 or fit['dx'] or fit['dy']):
        rf = scaled(r.astype(np.float32), fit['scale'])
        M = np.float32([[1, 0, fit['dx'] * up], [0, 1, fit['dy'] * up]])
        rf = cv2.warpAffine(rf, M, (S, S)) > 0.3
        img[rf] = (0, 255, 255)
    c, r = walk.map_frame(row, up)(seeds[:, 0], seeds[:, 1])
    for ci, ri in zip(np.round(c).astype(int), np.round(r).astype(int)):
        if 0 <= ri < S and 0 <= ci < S:
            img[max(ri - 1, 0):ri + 2, max(ci - 1, 0):ci + 2] = (0, 0, 255)
    Image.fromarray(img).save(out, quality=85)


# ---------------------------------------------------------------------------
# The art against the game's own map, and the server's spots on the art.
# ---------------------------------------------------------------------------

def gray(path, S):
    img = np.array(Image.open(path).convert('RGBA'))
    a = img[:, :, 3:4].astype(np.float32) / 255
    rgb = img[:, :, :3].astype(np.float32) * a
    g = cv2.cvtColor(rgb.astype(np.uint8), cv2.COLOR_RGB2GRAY).astype(np.float32)
    return cv2.resize(g, (S, S), interpolation=cv2.INTER_AREA)


def art_vs_original(path, original, up=2):
    """Scale and shift (map units) that line the game's own map up with the
    art: two drawings of one picture, so their edges agree closely when the
    art keeps the game's layout."""
    S = 512 * up
    def feat(p):
        g = cv2.GaussianBlur(gray(p, S), (0, 0), 1.0 * up)
        e = np.hypot(cv2.Sobel(g, cv2.CV_32F, 1, 0), cv2.Sobel(g, cv2.CV_32F, 0, 1))
        e = np.minimum(e, np.percentile(e, 99) + 1e-6)
        m = np.zeros_like(e)
        m[GRID0 * up:GRID1 * up, GRID0 * up:GRID1 * up] = 1
        return e * m
    a, b = feat(path), feat(original)
    best = search(a, b, np.exp(np.arange(-0.03, 0.0301, 0.0025)), 16 * up)
    v, s, dx, dy = best
    return dict(scale=round(s, 4), dx=dx / up, dy=dy / up, score=round(v, 4))


def spots_on_art(path, row, spots_xz, up=2, reach=12.0, step=0.5):
    """The scale (about the map's centre) and shift (map units) that put the
    server's spots on the most uniform colour of the art: people stand on the
    paths and streets, which a map paints in one colour, so the spots' colours
    are closest together when the art is placed right.  Returns the best and
    the spread there and at the table's placing (smaller is tighter)."""
    S = 512 * up
    img = np.array(Image.open(path).convert('RGB').resize((S, S), Image.LANCZOS)).astype(np.float32)
    img = cv2.GaussianBlur(img, (0, 0), 0.75 * up)
    k = row['scale'] / 5.0
    px = spots_xz[:, 0] * k - row['ox']
    py = -spots_xz[:, 1] * k - row['oy']
    on = (px > GRID0) & (px < GRID1) & (py > GRID0) & (py < GRID1)
    px, py = px[on], py[on]
    if len(px) < 20:
        return None
    shifts = np.arange(-reach, reach + 0.01, step)
    DX, DY = np.meshgrid(shifts, shifts)
    DX, DY = DX.ravel(), DY.ravel()

    # each spot also looked at a few map units off, the same way at every
    # placing: the ratio of the two spreads is low only where the spots sit
    # on a colour their surroundings don't share, and shrinking the cloud
    # (which evens out both) doesn't win
    rng = np.random.default_rng(0)
    ang = rng.uniform(0, 2 * np.pi, len(px))
    jx, jy = 6.0 * np.cos(ang), 6.0 * np.sin(ang)

    def sample(qx, qy):
        X = ((qx[None, :] + DX[:, None]) * up).clip(0, S - 1)
        Y = ((qy[None, :] + DY[:, None]) * up).clip(0, S - 1)
        x0, y0 = np.floor(X).astype(int), np.floor(Y).astype(int)
        x1, y1 = np.minimum(x0 + 1, S - 1), np.minimum(y0 + 1, S - 1)
        fx, fy = (X - x0)[..., None], (Y - y0)[..., None]
        c = (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x1] * fx * (1 - fy)
             + img[y1, x0] * (1 - fx) * fy + img[y1, x1] * fx * fy)
        med = np.median(c, axis=1, keepdims=True)
        d = np.linalg.norm(c - med, axis=2)
        d.sort(axis=1)
        return d[:, :int(0.7 * d.shape[1])].mean(1)

    def spread(s):
        qx = 256 + s * (px - 256)
        qy = 256 + s * (py - 256)
        return sample(qx, qy) / np.maximum(sample(qx + jx, qy + jy), 1e-6)

    best = None
    table = None
    for s in np.exp(np.arange(-0.1, 0.1001, 0.005)):
        sp = spread(s)
        i = int(sp.argmin())
        if best is None or sp[i] < best[0]:
            best = (float(sp[i]), float(s), float(DX[i]), float(DY[i]))
        if abs(np.log(s)) < 1e-9:
            table = float(sp[int(np.argmin(np.abs(DX) + np.abs(DY)))])
    return dict(scale=round(best[1], 4), dx=best[2], dy=best[3], spread=round(best[0], 3),
                table=round(table, 3), n=int(len(px)))
