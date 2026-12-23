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
