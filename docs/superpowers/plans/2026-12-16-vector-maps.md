# Vector Zone Maps: Roadmap

> Planning only; nothing is built yet. A spike on 2026-12-16 tested the first
> step against the game's own maps. Its findings are under
> [What the spike found](#what-the-spike-found).

**Goal:** Every zone map becomes a clean vector drawing, made from the map the
game itself ships and faithful to its painted look. On top of it, the addon
draws data that stays the same size on screen at every zoom:

1. place names
2. zone lines you click to go to the next map
3. NPCs you can search for
4. later, a route from where you stand to where you want to go, across zones

**Why vectors, and why the game's maps:**

- **Crisp at any zoom.** The game's maps are 512 px. Remapster's are 2048 but
  cover only some sheets, and have their own style.
- **Text becomes data.** A label painted into a raster grows and blurs as you
  zoom. A label stored as data is drawn at a fixed size, can be searched, and
  can be clicked.
- **One style everywhere.** All 829 maps go through one pipeline, so every
  zone looks alike.
- **One coordinate space.** The vector is drawn in the game's own 512 map
  units. `tools/place.lua`'s `to_map` already projects world positions into
  that space, so zone lines, NPCs, the player and routes land on the art with
  no extra transform.

## What the spike found

The spike scripts ran against every map in the game's map table, read with
`tools/gamemaps.lua`'s own decoder. They were throwaway and are not in the
repo.

- **829 maps.** 682 are DXT3, which is lossy and compresses in 4×4 blocks, so
  even the "originals" carry block artefacts. 147 are 8-bit. Sizes: 803 at
  512², 25 at 256², and 1 at 1024².
- **One shared parchment.** Take the per-pixel median of all 803 maps at 512²
  and you get a clean sheet: paper, grid, A–O / 1–15 frame, torn edges and a
  compass. On the median map, 93% of pixels are within ±12 levels of it.
- **589 maps sit on that template exactly** (their frame band matches). The
  other 214 are:
  - other parchment families: the cities, Promyvion, the boats and airships,
    Whitegate, Adoulin and Dynamis, each with its own frame
  - world maps and non-map artwork (cut-scene stills), under the table's
    negative zone ids
- **The compass is a single glyph.** On all 589 maps it is found in one of
  two spots: (380,368) on 468 maps and (28,368) on 121.
- **A map is paper × ink.** Divide a map by the template and the grid and the
  paper grain drop out completely. What is left is a clean ink layer: fills,
  rims, labels and leader lines.
  - Some art is lighter than the paper rather than darker: Ru'Hmet's
    corridors and Carpenters' Landing's pale paths. That is a second,
    lightening layer.
  - Share of the drawn content that is lightening: 11% on Carpenters'
    Landing, 42% on Ru'Hmet.
- **The shading reduces to a profile.** A walkable fill's look is its colour
  as a function of distance from its edge. Grauberg's is ten numbers:

  | Distance from edge (px at 512) | Ink (r, g, b multiply) |
  | --- | --- |
  | 1.5 | 0.87, 0.75, 0.60 |
  | 2 – 3 | 0.81, 0.63, 0.43 (the dark rim) |
  | 5 | 0.92, 0.77, 0.51 |
  | 8 | 0.97, 0.88, 0.64 |
  | centre | 0.99, 0.95, 0.83 |

  The spike rebuilt the walkable areas from three parts:

  - a traced outline
  - that profile, drawn as stacked strokes clipped to the outline
  - multiply blending over the paper

  Inside the walkable areas it came within a mean ΔE of 5.5 of the source,
  and it stays crisp when rendered at 2048.
- **Generic colour tracing is not the answer.**
  - Run on raw pixels (vtracer), it flattened the shading into blobs, wiped
    out the italic labels and lost the pale paths.
  - Run on the clean ink layer, it did better on fills but still doubled the
    mountain glyphs.
  - So line art needs centreline strokes, and text has to become data.

## The target drawing

One SVG per map sheet, `viewBox="0 0 512 512"`, in the game's map units.

| Layer | What | Made from | Shared or per map | Kind |
| --- | --- | --- | --- | --- |
| 0 Paper | Parchment grain, torn edges | The family's median, with grid, compass and banner painted out | Shared: one per family | Raster, the only one |
| 1 Frame | Grid, A–O / 1–15 rulers, border | Generated | Shared | Vector |
| 2 Fills | Walkable areas, water, terrain | Ink layer: outline plus a style profile per fill class | Per map | Vector, multiply |
| 3 Lines | Mountain glyphs, rivers, walls, leader lines, arrows | Ink layer: centrelines with stroke width and colour | Per map | Vector, multiply |
| 4 Light | Pale corridors and paths | The lightening layer | Per map | Vector, screen |
| 5 Symbols | Compass, title banner, city shop icons, POI dots | Traced once, placed by template matching | Shared art, placed per map | Vector |
| 6 Text | Title, place names | Transcribed: string, anchor, size, angle, style | Per map, as data | Drawn live by the addon |

Faithfulness is checked by rendering layers 0–5 plus the text at 512 and
comparing with the source map pixel by pixel.

## Phases

### Phase 1: Faithful vector base maps

This is the first step, and everything else stands on it. The pipeline is
offline and dev-only (`tools/vector/`, which `.gitattributes` already keeps out
of releases).

1. **Extract.** Every map in the table, lossless, with its zone, floor, file,
   kind, scale and offset. This is `tools/gamemaps.lua` pointed at all maps
   rather than at the missing sheets. The spike did exactly this in 46 s.
2. **Template families.** Cluster maps by their frame band and take a median
   per family. Clean each family's paper by painting out the grid, compass and
   banner. Build the frame and grid as generated vectors.
3. **Symbol library.**
   - Trace the compass, the title banner (curl, a middle that stretches, curl),
     arrows, POI dots and city shop icons by hand, once each.
   - Find their placements on every map by template matching, and record each
     one per map.
   - Mask them out of the ink.
4. **Ink separation.** Divide by the paper for the multiply layer, and take
   what is lighter than the paper as the lightening layer. Denoise the DXT3
   block edges before anything is traced.
5. **Classify the ink** into fills (by hue: green, orange, brown, blue, grey),
   lines, text and symbols. Fills are what survives a morphological opening.
   Lines and text are what it removes. Text is told from lines by its
   component shape and colour.
6. **Fills.**
   - Outline: a sub-pixel contour at 4×, lightly smoothed so the edge stays
     ragged and hand-drawn rather than blobby. Holes are kept.
   - Style: measure each fill class's colour-by-distance profile on that map.
   - Draw: stacked strokes clipped to the outline, with enough bands to show
     no steps.
7. **Lines.** Skeletonise, turn the skeleton into strokes with a width taken
   from the distance transform and the ink's colour, then smooth into Béziers.
   Mountain glyphs repeat, so these may come out better as symbols too.
8. **Text becomes data.**
   - Detect the label boxes automatically.
   - Transcribe them once, by OCR or by a vision model, then review every one
     by eye.
   - Record each label's string, anchor, size, angle and style (the title's
     small caps, or the labels' italic).
   - Pick open-licence lookalike fonts.
   - Keep each label's traced glyphs as a fallback for an exact match.
9. **Compose and check.**
   - Build the SVG.
   - Render it at 512 and score it against the source: ΔE, plus a structural
     score.
   - Make a review page with the original and the vector side by side, at 1×
     and 4×.
   - A per-map overrides file takes hand fixes, so a re-run never loses them.
10. **Bake and ship.**
    - Render layers 0–5 to PNG at 2048, plus half- and quarter-size copies.
      VanaCore samples only a texture's top mip level, as vanamaps' `maptex.lua`
      notes, so those copies are needed.
    - The addon draws the text layer live.
    - Swap the PNGs into `assets/zones/` one sheet at a time, behind a config
      switch until they are trusted. Markers already store grid/uv positions,
      not pixels, so they stay put.

**Pilot set:** the three maps from the screenshots, which cover the outdoor,
dungeon and [S] styles:

- Carpenters' Landing `2_1`
- Garden of Ru'Hmet `35_1`
- Grauberg `89_0`

Add one city and one multi-floor dungeon. The pilot passes when these look
right side by side at 1× and 4×. Then batch the 153 sheets UberMap ships,
then the rest.

### Phase 2: Zone lines as clickable exits

- **Data.**
  - The server's `sql/zonelines.sql` gives each line's source zone, target
    zone and arrival point (x, y, z, facing). 844 rows.
  - It does not give where the line's trigger is. The arrival point of A→B is
    a close stand-in for where B's line back to A is.
  - VanaCore's `vanamaps` already ships `exits.lua`: each exit's position,
    height, target zone and floor, built from the same SQL plus exit boxes.
    Check its licence and where it came from before reusing it. Failing that,
    re-derive it.
- **Floor.** Work out which sheet of a multi-floor zone a 3D point is on. Every
  later phase needs this.
- **UI.**
  - An exit is an annotative marker: an arrow plus the target zone's name.
  - Clicking it glides to the neighbour's map, centred on the arrival point,
    with a ring where you come out. Back returns you.
  - The painted "Jugner Forest ←" labels become the exits themselves once
    the text is data.

### Phase 3: Data layer and search

- **Places.** The labels from Phase 1 step 8 are already searchable data.
- **NPCs.**
  - Source: the server's `sql/npc_list.sql`: name, zone, position and flags.
  - Keep only NPCs you can see and target, and de-duplicate them.
  - Store them in per-zone files, loaded on demand.
  - The server's data is the truth, not the retail wiki: CatsEye moves some
    NPCs.
- **Later:** mob spawns and notorious monsters from `sql/mob_spawn_points.sql`.
- **Search.**
  - Widen the current search (`lib/fuzzy.lua`) to cover places and NPCs.
  - A result glides to its zone and pulses its marker.
- **Drawing rules.**
  - Markers stay a fixed size on screen.
  - At low zoom, they declutter by priority and gather into clusters.
  - Each kind of marker has its own layer toggle.

### Phase 4: Navigation

- **Zone graph.**
  - Zones are the nodes. Zone lines are the edges, plus the warps Uberwarp can
    send, each with a cost.
  - Dijkstra over it gives the chain of zones, and which exit to take in each.
- **Paths inside a zone.**
  - The server's navmeshes are the robust source. This checkout's `navmeshes/`
    folder is empty, so they would have to be fetched.
  - Offline, project the navmesh onto each floor's sheet and reduce it to a
    small waypoint graph per zone.
  - In game, A* over that graph in Lua.
  - Fallback: Phase 1's walkable fills as a 2D grid. That breaks on bridges
    and overlapping floors.
- **Drawing the route.** A polyline in map units, drawn at a fixed width with
  chevrons. A leg list names each zone change.
- **Live guidance.**
  - Show progress from the player's position.
  - Re-route when they leave the path.
  - Point an arrow at the next exit.
  - Offer "take me to" from any search result.

## Decisions to make

Each comes with a recommendation.

| # | Question | Recommendation |
| --- | --- | --- |
| D1 | How does the vector reach the screen? ImGui draws textures and convex polygons, not SVG. | **Bake to PNG offline first**, with text drawn live. A later option: a LuaJIT rasterizer that draws compact vector data into a texture at load time, at exactly the size on screen. `maptex.lua` shows that making textures at runtime works. That would mean tiny downloads and sharpness at any zoom. |
| D2 | What language for the pipeline? | **Python** (NumPy, OpenCV, resvg), dev-only in `tools/vector/`. Image work in plain Lua is impractical. The addon and the DAT readers stay Lua. |
| D3 | What becomes of Remapster? | Keep it until vector sheets pass review, then retire it. That gives one style, and one source to license. |
| D4 | Where does text live? | As data, drawn live. Baking it in would undo the annotative point. |
| D5 | Licensing | The vectors derive from Square Enix's art, the same footing as the 47 game maps shipped now. Reusing vanamaps' data waits on its licence. |

## Risks

- **Fidelity against cleanliness.**
  - The hand-drawn edges are ragged. Smooth them too much and the map reads
    as clip-art.
  - The spike's first pass was too smooth, and its second followed the
    ragged edge better.
  - Thresholds in step 9 keep this honest.
- **DXT3 artefacts** on 682 maps. Denoise before tracing, or the 4×4 blocks
  get traced.
- **Labels are a lot of manual work.** Expect thousands across all maps. Make
  the review page fast, and do the shipped sheets first.
- **Multi-floor zones** need a reliable way to tell which floor a point is
  on, for exits, NPCs and routes alike.
- **Texture memory.** 2048 sheets at 16 MB each once decoded. Keep the
  existing cache and the **Full Size Zone Maps** switch.

## Milestones

1. **Pipeline skeleton:** `tools/vector/` with extract, families, cleaned
   paper and generated frame. Output: one paper per family, `frame.svg`, and a
   family report.
2. **Fills and lines on the pilot five,** with the side-by-side review page.
3. **Text as data on the pilot,** and an addon renderer for labels.
4. **Pilot in game:** baked PNGs behind a config switch.
5. **Batch** the 153 shipped sheets, then every map.
6. **Phase 2:** exits. Then Phase 3: search. Then Phase 4: routes.
