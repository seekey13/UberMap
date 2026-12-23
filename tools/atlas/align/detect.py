"""Which maps draw sea: blue wash (big pieces) and the dark shore band, for every overview sheet of present and past."""
import sys, json
sys.path[:0] = ['..']
from shape import *
def one(k):
    z, s = SH[k]
    d, im, al = diff(k)
    L3, a3, b3 = [G(d[..., i], 3.5) for i in range(3)]
    page = np.zeros((N, N), np.uint8); page[52:-52, 52:-52] = 1
    blue = U((b3 < -2.6) & (a3 < 1.5) & (a3 - b3 > 1.5) & (L3 < 0.5)) & page
    band = big_only(U((b3 < -4.2) & (L3 < -2) & (a3 < 2)) & page, 900)
    sea = big_only(opn(clo(blue, 6), 5), 2500)
    return k, int(sea.sum()), int(band.sum())
if __name__ == '__main__':
    ks = [k for k in KEYS if SH[k][0]['layer'] != 'other-realms']
    with Pool(4) as p: R_ = p.map(one, ks, chunksize=4)
    out = {k: dict(zone=SH[k][0]['name'], kind=SH[k][0]['kind'], layer=SH[k][0]['layer'], sea=a, band=b) for k, a, b in R_}
    json.dump(out, open('out/seadetect.json', 'w'), indent=0)
    for k, v in sorted(out.items(), key=lambda kv: -kv[1]['sea']):
        if v['sea'] > 0 or v['band'] > 0: print(k, v['zone'], v['kind'], v['layer'], v['sea'], v['band'])
