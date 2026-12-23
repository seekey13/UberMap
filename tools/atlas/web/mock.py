"""Write a mock atlas site to tools/atlas/build/mock-site/ for testing the viewer.

Run with a Python that has Pillow:  python -I tools/atlas/web/mock.py
"""
import json
import math
import random
import shutil
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
OUT = HERE.parent / "build" / "mock-site"
SLACK = 25.0
SIZE = 1024


def rot(theta, x, z):
    c, s = math.cos(theta), math.sin(theta)
    return c * x - s * z, s * x + c * z


def blob(cx, cz, rx, rz, n=28, jitter=0.12, seed=1):
    rnd = random.Random(seed)
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        k = 1 + rnd.uniform(-jitter, jitter)
        pts.append([round(cx + rx * k * math.cos(a), 1), round(cz + rz * k * math.sin(a), 1)])
    return pts


OUTLINES = {}   # sheet key -> polygons, written to data/outlines.json


def sheet(key, floor, label, ppy, overview, clip_r, outline_r, source="upscale", seed=1, no_outline=False,
          thumb=True):
    half = SIZE / ppy / 2
    if not no_outline:
        OUTLINES[key] = [blob(0, 0, half * outline_r, half * outline_r * 0.95, seed=seed)]
    return {
        "key": key, "floor": floor, "label": label, "img": f"img/{key}.png", "w": SIZE, "h": SIZE,
        "x0": -half, "z0": half, "ppy": ppy, "overview": overview, "source": source,
        "scale_check": {"art": "exact", "mesh": "agrees", "scale": 1.0} if source != "mesh" else None,
        "thumb": f"thumb/{key}.webp" if thumb else None,
        "clip": [blob(0, 0, half * clip_r, half * clip_r * 0.97, seed=seed + 50, jitter=0.05)] if clip_r else [],
    }


def zone(zid, slug, name, region, kind, theta, t, sheets, layer="present"):
    half = SIZE / sheets[0]["ppy"] / 2
    return {
        "id": zid, "layer": layer, "slug": slug, "name": name, "region": region, "kind": kind,
        "pose": {"theta": theta, "tx": t[0], "tz": t[1], "cx": 0.0, "cz": 0.0},
        "center": [0.0, 0.0], "extent": [-half, -half, half, half], "sheets": sheets,
    }


def draw_image(path, name, floor_label, ppy, tint):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    mask = Image.new("L", (SIZE, SIZE), 0)
    md = ImageDraw.Draw(mask)
    rnd = random.Random(name)
    edge = []
    n = 80
    for i in range(n):
        a = 2 * math.pi * i / n
        # squarish torn border
        r = 1 / max(abs(math.cos(a)), abs(math.sin(a)))
        k = (SIZE / 2 - 18 + rnd.uniform(-9, 9)) * r
        edge.append((SIZE / 2 + k * math.cos(a), SIZE / 2 + k * math.sin(a)))
    edge = [(min(max(x, 6), SIZE - 6), min(max(y, 6), SIZE - 6)) for x, y in edge]
    md.polygon(edge, fill=255)
    fill = Image.new("RGBA", (SIZE, SIZE), tint)
    img.paste(fill, (0, 0), mask)
    d = ImageDraw.Draw(img)
    step = int(round(64))
    for i in range(0, SIZE + 1, step):
        d.line([(i, 0), (i, SIZE)], fill=(120, 90, 50, 70), width=1)
        d.line([(0, i), (SIZE, i)], fill=(120, 90, 50, 70), width=1)
    # blank-margin hint: content disc
    d.ellipse([SIZE * 0.14, SIZE * 0.14, SIZE * 0.86, SIZE * 0.86], outline=(90, 60, 30, 200), width=4)
    font = ImageFont.truetype("C:/Windows/Fonts/arial.ttf", 54)
    small = ImageFont.truetype("C:/Windows/Fonts/arial.ttf", 30)
    d.text((SIZE / 2, SIZE / 2), name, font=font, fill=(60, 40, 20, 255), anchor="mm")
    d.text((SIZE / 2, SIZE / 2 + 56), f"{floor_label}  ppy {ppy}", font=small, fill=(60, 40, 20, 255), anchor="mm")
    # big N arrow at the top (north is up in the zone's own map)
    d.polygon([(SIZE / 2, 40), (SIZE / 2 + 40, 150), (SIZE / 2, 125), (SIZE / 2 - 40, 150)], fill=(168, 85, 27, 255))
    d.text((SIZE / 2, 180), "N", font=ImageFont.truetype("C:/Windows/Fonts/arialbd.ttf", 56),
           fill=(168, 85, 27, 255), anchor="mm")
    img.save(path)


def main():
    if OUT.exists():
        # empty it rather than remove it: a server started inside the folder keeps the folder itself busy
        for child in OUT.iterdir():
            shutil.rmtree(child) if child.is_dir() else child.unlink()
    (OUT / "data").mkdir(parents=True)
    (OUT / "img").mkdir()
    (OUT / "thumb").mkdir()
    for f in ("index.html", "app.js", "style.css"):
        shutil.copy(HERE / f, OUT / f)

    zones = [
        zone(106, "north-gustaberg", "North Gustaberg", "Gustaberg", "field", 0.0, (0, 0),
             [sheet("106_0", 0, "Map 1", 0.8, True, 0.62, 0.55, seed=1)]),
        zone(107, "south-gustaberg", "South Gustaberg", "Gustaberg", "field", 0.0, (0, -1275),
             [sheet("107_0", 0, "Map 1", 0.8, True, 0.62, 0.55, seed=2)]),
        zone(236, "port-bastok", "Port Bastok", "Bastok", "city", 0.0, (1000, 0),
             [sheet("236_0", 0, "Map 1", 1.6, True, 0.7, 0.6, seed=3)]),
        zone(200, "korroloka-tunnel", "Korroloka Tunnel", "Movalpolos", "dungeon", 0.6, (1250, -1300),
             [sheet("200_0", 0, "Floor 1", 1.0, True, 0.7, 0.6, seed=4),
              sheet("200_1", 1, "Floor 2", 1.0, False, 0.5, 0.45, seed=5, thumb=False)]),
        zone(120, "west-gustaberg", "West Gustaberg", "Gustaberg", "field", 0.0, (-1000, 0),
             [sheet("120_0", 0, "Map 1", 0.8, True, 0.62, 0.0, seed=6, no_outline=True)]),
    ]
    # the past shares the present's frame; other realms have a frame of their own
    zones += [
        zone(1106, "past-north-gustaberg", "North Gustaberg (Past)", "Gustaberg", "field", 0.0, (0, 0),
             [sheet("1106_0", 0, "Map 1", 0.8, True, 0.62, 0.55, seed=11)], "past"),
        zone(1236, "past-port-bastok", "Port Bastok (Past)", "Bastok", "city", 0.0, (1000, 0),
             [sheet("1236_0", 0, "Map 1", 1.6, True, 0.7, 0.6, seed=12)], "past"),
        zone(2000, "mirror-hall", "Mirror Hall", "Realm of Mirrors", "dungeon", 0.3, (0, 0),
             [sheet("2000_0", 0, "Map 1", 1.0, True, 0.7, 0.6, seed=13)], "other-realms"),
        zone(2001, "mirror-annex", "Mirror Annex", "Realm of Mirrors", "dungeon", -0.2, (1100, 100),
             [sheet("2001_0", 0, "Map 1", 1.0, True, 0.7, 0.6, seed=14)], "other-realms"),
    ]
    # many small zones far from the originals: regions fold shut, region names show when zoomed out
    names = ["Ro'Maeve Mock", "B\u00e9arn Mock"] + [f"Mock Isle {i + 1}" for i in range(58)]
    for i, name in enumerate(names):
        r, c = divmod(i, 10)
        zones.append(zone(300 + i, "mock-" + str(i), name, "Mockland " + "ABC"[i // 20], "field", 0.0,
                          (5000 + c * 700, 2500 - r * 700),
                          [sheet(f"{300 + i}_0", 0, "Map 1", 1.6, True, 0.7, 0.6, seed=100 + i)]))
    by_id = {z["id"]: z for z in zones}

    def to_world(zid, x, zz):
        z = by_id[zid]
        X, Z = rot(z["pose"]["theta"], x, zz)
        return X + z["pose"]["tx"], Z + z["pose"]["tz"]

    def to_zone(zid, X, Z):
        z = by_id[zid]
        return rot(-z["pose"]["theta"], X - z["pose"]["tx"], Z - z["pose"]["tz"])

    lines, connections = [], []

    def make_line(lid, zid, to, floor, world, wdir, land=None, width=10.0):
        x, zz = to_zone(zid, *world)
        d = rot(-by_id[zid]["pose"]["theta"], *wdir)
        lines.append({"id": lid, "zone": zid, "to": to, "floor": floor, "x": round(x, 1), "z": round(zz, 1),
                      "width": width, "dir": [round(d[0], 4), round(d[1], 4)],
                      "land": land or [0.0, 0.0], "conn": None})

    def pair(id_a, za, fa, wa, dira, id_b, zb, fb, wb, dirb):
        ia = (wa[0] - dira[0] * 8, wa[1] - dira[1] * 8)
        ib = (wb[0] - dirb[0] * 8, wb[1] - dirb[1] * 8)
        make_line(id_a, za, zb, fa, wa, dira, [round(v, 1) for v in to_zone(zb, *ib)])
        make_line(id_b, zb, za, fb, wb, dirb, [round(v, 1) for v in to_zone(za, *ia)])
        idx = len(connections)
        for l in lines[-2:]:
            l["conn"] = idx
        gap = math.dist(wa, wb)
        connections.append({"a": id_a, "b": id_b, "gap": round(gap, 1), "slack": SLACK})

    pair("n0", 106, 0, (100, -630), (0, -1), "s0", 107, 0, (100, -640), (0, 1))
    pair("n1", 106, 0, (500, 0), (1, 0), "p0", 236, 0, (690, 0), (-1, 0))          # big gap: assumed travel
    pair("n2", 106, 0, (-490, 100), (-1, 0), "w0", 120, 0, (-500, 100), (1, 0))
    pair("s1", 107, 0, (630, -1275), (1, 0), "k0", 200, 0, (640, -1275), (-1, 0))
    make_line("n3", 106, 108, 0, (-300, 580), (0, 1))                               # to outside zone
    make_line("k1", 200, 106, 1, to_world(200, 200, 150), (0, 1), land=[0.0, -450.0])  # one-way, floor 2

    pair("pn0", 1106, 0, (500, 0), (1, 0), "pp0", 1236, 0, (690, 0), (-1, 0))        # in the Past
    pair("m0", 2000, 0, (450, 0), (1, 0), "m1", 2001, 0, (640, 0), (-1, 0))          # in other realms

    def way(wid, kind, za, xa, ya, zb, xb, yb, fa=0, fb=0, oneway=False):
        return {"id": wid, "kind": kind, "a": {"zone": za, "x": xa, "z": ya, "floor": fa},
                "b": {"zone": zb, "x": xb, "z": yb, "floor": fb}, "oneway": oneway}

    ways = [
        way("w0", "airship", 236, 0, 250, 120, 0, 250),                  # across the map: curved solid link
        way("w1", "ship", 107, -250, -200, 236, 200, 200),
        way("w2", "door", 106, -150, 300, 200, 100, 100, fb=1),           # to the floor 2 map (thumb-less)
        way("w3", "maw", 106, 200, 200, 1106, 200, 200),                 # present <-> past
        way("w4", "warp", 236, 100, -200, 2000, 0, 0, oneway=True),      # present -> other realms, one way
        way("w5", "warp", 1106, -200, -200, 1236, 100, -100),            # within the Past
        way("w6", "door", 106, 0, 0, 106, 50, 50),                       # same zone: must be ignored
        way("w7", "airship", 2000, -200, 150, 2001, 100, -150),          # within other realms
    ]

    data = {
        "title": "Bastok, Gustaberg and Movalpolos (mock)", "built": "2026-12-22",
        "layers": [{"id": "present", "name": "Present"}, {"id": "past", "name": "Past"},
                   {"id": "other-realms", "name": "Other realms"}],
        "regions": ["Gustaberg", "Bastok", "Movalpolos"],
        "zones": zones, "lines": lines, "connections": connections, "ways": ways,
        "outside": {"108": {"name": "Konschtat Highlands", "region": "Zulkheim"}},
    }
    (OUT / "data" / "atlas.json").write_text(json.dumps(data, indent=1), encoding="utf-8")
    (OUT / "data" / "outlines.json").write_text(json.dumps(OUTLINES), encoding="utf-8")

    tints = {"field": (240, 225, 185, 255), "city": (226, 232, 205, 255), "dungeon": (222, 206, 214, 255)}
    past_tint = (205, 215, 232, 255)
    for z in zones:
        for sh in z["sheets"]:
            tint = past_tint if z["layer"] == "past" else tints[z["kind"]]
            # the generated grid zones share one picture: only the name differs and nobody reads it there
            if z["id"] >= 302 and z["id"] < 400 and (OUT / "img" / "302_0.png").exists():
                shutil.copy(OUT / "img" / "302_0.png", OUT / sh["img"])
            else:
                draw_image(OUT / sh["img"], z["name"], sh["label"], sh["ppy"], tint)
            if sh["thumb"]:
                Image.open(OUT / sh["img"]).resize((512, 512), Image.LANCZOS).save(OUT / sh["thumb"], "WEBP")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
