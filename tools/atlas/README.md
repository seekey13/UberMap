# Zone atlas

The viewer behind the published zone atlas (https://claude.ai/artifact/SiFCfpEwBMH3MCcK9WCuZD), and the
tool that works out what each map is cropped to in its patchwork.

- `site/`: the page (`index.html`, `app.js`, `style.css`). Its data and pictures are only in the artifact:
  `data/atlas.json`, `data/outlines.json`, `data/shapes.json`, `img/`, `thumb/`.
- `shape.py`: finds the drawn ground of a map (`core`) and, where the map draws a coast, the land inside it
  (`land`), by taking the shared parchment texture away and sorting what is left by colour.
- `export.py`: writes both, as polygons in zone yalms, to `build/site/data/shapes.json`.

To rebuild the shapes, put the artifact's `data/` and `thumb/` in `build/site/`, then:

    pip install numpy opencv-python-headless
    python3 export.py                     # all maps, about half a minute
    python3 shape.py look field           # contact sheets in build/out/ (field, city, dungeon or sheet keys)

`shape.py` names the few maps that need a hint: `ERASE` for lettering that touches a passage, `WHOLE_LAND`
for maps kept as they are out to the coast.

## Placement on the world map

`align/` lays every zone of the present and the past on `assets/Present_Map.jpg` (`Past_Map.jpg` is the same
drawing, moved and scaled). One scale serves the Middle Lands, 5.8 yalms to a pixel; the world map draws the
Near East larger, so its lands have scales of their own (`YE` in `solve.py`). A zone's place comes from matching
the shore on its map to the world's coast, keeping its ground on land, bringing zone lines together, and, weakly,
the labels in `lib/points.lua`. `FIX` holds the few zones placed by hand. A zone's `pose` in `atlas.json` then has
`s`, its scale, and a layer has `world`, the picture under it.

Run after `export.py`, from `build/`, on an `atlas.json` and `shapes.json` as published or as just exported:

    cp site/data/shapes.json out/shapes_full.json
    python3 ../align/coast.py             # shore of each map
    python3 ../align/eastmask.py          # land of the Near East
    python3 ../align/solve.py 480         # out/place.json, under a minute
    python3 ../align/poses.py             # into site/data/atlas.json
    python3 ../align/trim.py              # crops painted land to the world's coast, into site/data/shapes.json

The world pictures are `world/present.webp` (4096 wide) and `world/past.webp` (3072 wide).

`align/place.json` is the published placement: zone id to [x, y in map pixels, degrees clockwise, yalms to a pixel].
Copy it to `out/place.json` and skip `coast.py` and `solve.py` to rebuild the published page. A new solve lands close to it
(about 10 pixels off in the middle case), not on it.
