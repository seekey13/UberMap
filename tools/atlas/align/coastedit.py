"""Data for the coast editor (tools/atlas/coastedit): the world map and every map that draws a coast,
each at its pose, for a person to line the coasts up by hand. Run from tools/atlas/build.

  python ../align/coastedit.py            -> coast-site/{data/coast.json, world/present.webp, img/<key>.webp}

A pose here is the sheet's own: its picture's centre at world px (x, y) of the 5504 x 3072 world map,
turned deg clockwise, at ypp yalms to a world px. Sheets of one zone move together unless the sheet
is placed on its own (sheets.json). Read the edits back with editpull.py."""
import sys, json, os, math
sys.path[:0] = ['../align', '..']
import numpy as np, cv2
from PIL import Image
from compose import Z, A, SHP, z2w, SHEETS, sheet_c
W, H = 5504, 3072
OUT = 'coast-site'
FIELDS = ['103_0', '105_0', '107_0', '110_0', '111_0', '113_0', '115_0', '116_0', '118_0', '120_0', '126_0',
          '24_0', '25_0', '4_1', '4_2', '51_0', '52_1', '52_2', '61_0', '79_1', '79_2', '79_3', '79_4', '54_11']
TOWNS = ['248_0', '249_0', '236_0', '240_0', '246_0', '250_0', '252_0', '50_0', '53_0']
SUB = {'4_1': 'Bibiki Bay', '4_2': 'Purgonorgo Isle', '52_1': 'Map 1', '52_2': 'Map 2, Tandjana Islet',
       '79_1': 'Map 1', '79_2': 'Map 2', '79_3': 'Map 3', '79_4': 'Map 4', '54_11': 'Overview'}
EAST = {'West Aht Urhgan', 'Mamool Ja Savagelands', 'Halvung Territory', 'Arrapago Islands', 'Ruins of Alzadaal'}
SHEET = {sh['key']: (z, sh) for z in A['zones'] for sh in z['sheets']}

def pose_of(z, sh, PL):
    """[x, y, deg, ypp] of the sheet's centre"""
    if sh['key'] in SHEETS: return [float(v) for v in SHEETS[sh['key']]]
    px, py, deg, ypp = PL[str(z['id'])]
    M = z2w(z, (px, py, ypp, deg)); c = M[:, :2] @ np.array(sheet_c(sh)) + M[:, 2]
    return [round(float(c[0]), 2), round(float(c[1]), 2), float(deg), float(ypp)]

def coast(sh):
    out = []
    for r in (SHP.get(sh['key']) or {}).get('land') or []:
        p = np.array(r, float).reshape(-1, 2)
        u = np.c_[(p[:, 0] - sh['x0']) * sh['ppy'] / sh['w'], (sh['z0'] - p[:, 1]) * sh['ppy'] / sh['h']]
        q = cv2.approxPolyDP((u * 1024).astype(np.float32).reshape(-1, 1, 2), 1.5, True)[:, 0] / 1024
        if len(q) > 2: out.append([round(float(v), 4) for v in q.ravel()])
    return out

if __name__ == '__main__':
    PL = json.load(open('out/place.json'))
    os.makedirs(f'{OUT}/data', exist_ok=True); os.makedirs(f'{OUT}/img', exist_ok=True); os.makedirs(f'{OUT}/world', exist_ok=True)
    wm = f'{OUT}/world/present.webp'
    if not os.path.exists(wm): Image.open('../../../assets/Present_Map.jpg').convert('RGB').save(wm, quality=82, method=6)
    sheets = []
    for kind, keys in (('field', FIELDS), ('town', TOWNS)):
        for k in keys:
            z, sh = SHEET[k]
            im = f'{OUT}/img/{k}.webp'
            if not os.path.exists(im):
                a = Image.open(f"site/{sh['img']}").convert('RGB')
                if a.width > 1024: a = a.resize((1024, 1024), Image.LANCZOS)
                a.save(im, quality=80, method=6)
            sheets.append(dict(key=k, zone=z['id'], name=z['name'], sub=SUB.get(k, ''), kind=kind,
                               land='east' if z['region'] in EAST else 'middle', region=z['region'],
                               img=f'img/{k}.webp', size=[round(sh['w'] / sh['ppy'], 1), round(sh['h'] / sh['ppy'], 1)],
                               pose=pose_of(z, sh, PL), apart=k in SHEETS, coast=coast(sh)))
    # zone lines that join two maps in here: line them up and the maps sit as the game has them
    on = {s['key'] for s in sheets}
    def where(zid, floor, x, zz):
        z = Z.get(zid)
        if not z: return None
        for sh in z['sheets']:
            if sh['key'] not in on: continue
            if len([q for q in z['sheets'] if q['key'] in on]) > 1 and sh['floor'] != floor: continue
            u, v = (x - sh['x0']) * sh['ppy'] / sh['w'], (sh['z0'] - zz) * sh['ppy'] / sh['h']
            if 0 <= u <= 1 and 0 <= v <= 1: return dict(key=sh['key'], u=round(u, 4), v=round(v, 4))
        return None
    LN = {l['id']: l for l in A['lines']}; links = []
    for c in A['connections']:
        a_, b_ = LN[c['a']], LN[c['b']]
        pa, pb = where(a_['zone'], a_['floor'], a_['x'], a_['z']), where(b_['zone'], b_['floor'], b_['x'], b_['z'])
        if pa and pb and pa['key'] != pb['key']: links.append(dict(a=pa, b=pb, loose=bool(c.get('loose'))))
    for w in A['ways']:
        if w['kind'] != 'door': continue
        pa, pb = where(w['a']['zone'], w['a']['floor'], w['a']['x'], w['a']['z']), where(w['b']['zone'], w['b']['floor'], w['b']['x'], w['b']['z'])
        if pa and pb and pa['key'] != pb['key']: links.append(dict(a=pa, b=pb, loose=False))
    data = dict(world=dict(img='world/present.webp', w=W, h=H), lands={'middle': 'Middle Lands', 'east': 'Near East'}, sheets=sheets, links=links)
    json.dump(data, open(f'{OUT}/data/coast.json', 'w'), separators=(',', ':'))
    print(len(sheets), 'sheets;', len(links), 'links;', sum(len(s['coast']) for s in sheets), 'coast rings;', os.path.getsize(f'{OUT}/data/coast.json'), 'bytes')
