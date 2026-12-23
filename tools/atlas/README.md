# Zone atlas

A map of maps: every connected zone map CatsEyeXI uses, laid out whole and
joined where the zone lines meet, in a web viewer. Click a map to turn the
view to that map's own north. Click a zone line, ship, airship or Cavernous
Maw to go to the map it leads to.

It holds three layers:

- **Present**, laid out on the addon's own world map.
- **Past**, the `[S]` zones, each where its present-day counterpart is.
- **Other realms**, the places on no map (the Promyvions and their spires,
  Abyssea), packed in rows.

## Building it

Run from the addon's folder with the vector pipeline's Python (numpy, scipy,
opencv, pillow; see tools/vector):

```
python -I tools/atlas/build.py              # the site, from the cached checks
python -I tools/atlas/build.py --only Past  # lay out and report one layer, write nothing
python -I tools/atlas/build.py --check      # also check new maps' scale against their mesh
python -I tools/atlas/build.py --pin        # keep zones already laid out where they were
python -I tools/atlas/build.py --pin-from old/atlas.json   # ... where a saved build had them
python -I tools/atlas/build.py --no-images  # keep the pictures already in the site
python -I tools/atlas/test_atlas.py
```

It writes `tools/atlas/build/` (git-ignored):

- `site/`: the viewer (`index.html`, `app.js`, `style.css` from `web/`), its
  data (`data/`), the pictures (`img/`) and small ones for the patchwork,
  packed 16 to a file (`thumb/`). The folder is self-contained: serve it
  (`python -m http.server` in it) or put it online as is.
- `report.txt`: everything the layout had to say (below).
- `preview-<layer>.jpg`: each layer drawn without a browser.
- `thumb/`: each patchwork map's thumb on its own, which the site's are packed
  from.
- `cache/`: the zones' collision meshes, their walkable ground and the
  scale checks (`check.json`).

`web/mock.py` makes a small made-up site to work on the viewer with.

## Which zones go in

`atlas.json` says. With `"connected": true` every zone the server's
`zonelines.sql` joins to another goes in. The rest of the choice:

| key | what it does |
|---|---|
| `regions` | server region names (`REGION_TYPE`, from `src/map/utils/zoneutils.cpp`) whose zones go in, for an atlas of a part of the world (with `connected` off) |
| `add`, `drop` | zone ids to add or leave out: `add` holds the zones reached only by a door or a warp |
| `drop_regions` | regions to leave out: Adoulin and Ulbuka, which the server has but CatsEyeXI doesn't open |
| `layers` | the canvases, below |
| `ways` | the file of links that aren't zone lines, below |

Zones with no zone line and no entry in `ways.json` (Dynamis, Assault,
Salvage, Limbus, ships under way) aren't connected, so they aren't in.

**Layers.** A zone goes to the first layer that lists it (`zones`) or whose
`match` fits its server name, else to the first layer with neither. `points`
names the time in `lib/points.lua` whose points guide the layer, `anchor` the
zone held still, north up. `like` puts each zone where its counterpart in
another layer is. `pull` lists the kinds of way that pull on the layout as a
zone line does (default `["door"]`).

**Ways** (`ways.json`): ships, airships, doors, maws and warps. An end is
`[zone, x, y, z]` from the server's script, or a dock's name in
`transport.sql`. `{"table": "maws"}` stands for every Cavernous Maw pair in
the server's `maws.lua`. `oneway` is for a way with no way back.

**The rest** of `atlas.json`:

| key | what it does |
|---|---|
| `title` | the atlas's name in the viewer |
| `names` | `{ "zone id": "name" }` where the server's name won't do |
| `point_names` | `{ "zone id": "label" }`: the zone's label in `lib/points.lua`, if it isn't its name |
| `region_of`, `region_names` | a zone's region, and a region's name, where the server's won't do |
| `art` | `{ "zone_floor": "path" }` to pick a picture, e.g. when the addon's own art is numbered differently from the game's map table (Dangruf Wadi's `191_0.png` is the game's map 1) |
| `skip` | maps (`zone_floor`) to leave out: the two the game's files hold a "Dummy Map" for |
| `map_names` | a map's tab name (`zone_floor`), where the game gives two maps of a zone the same number |
| `overview` | `{ "zone id": ["zone_floor", ...] }`: the maps the patchwork shows for a zone, instead of the automatic pick |
| `slack` | `{ "line id": yalms }`: how far a connection's two lines may sit apart and still count as touching (default 25) |
| `ignore` | line ids whose connection shouldn't pull on the layout |
| `unpin` | zone ids `--pin` leaves free |
| `world` | the world-map points file, relative to the addon (default `lib/points.lua`) |
| `solve` | the fit's weights (see solve.py's `DEFAULTS`; `weight` for its `WEIGHT`); also `apart_kinds`, the kinds of zone kept apart (default all) |

## Reading the report

For each layer, `report.txt` lists:

- every connection's gap and facing error, widest first;
- each zone turned more than 3 degrees;
- how far each zone lies from its place on the world map;
- the moves the search made, and the overlaps left.

Then, for the whole atlas: lines with no way back, lines that lead out of it,
zones cut off from the rest, and the scale verdicts. A new zone needs a point
on the world map (`lib/points.lua`) for the guide to place it. Without one,
its links alone do.

## How it works

1. **Zone lines.** The server's `zonelines.sql` gives only where a line sets
   the player down. The line itself, the box the player walks into, is in the
   zone's own DAT, in a chunk the client calls RID (`rid.py`), under the same
   four-character id. Each box has a position, a turn and a size, so it also
   gives the way out through the line. A line from A into B and the line back
   from B make a connection: each must be the one nearest where the other
   sets the player down.
2. **Maps at their scale.** Each map's art is placed in yalms by the game's own
   map table in FFXiMain.dll, the same numbers the game uses to put you on the
   map. A grid square is 40 yalms on a city map, 80 on most caves and 160 on
   a field. `--check` tests every picture against the zone's collision mesh
   (`register.py`): its walkable rim must fall on the art's edges at scale 1,
   and an upscale must keep the game map's layout exactly. Where the paint
   doesn't follow the ground (field slopes, a wadi's plateau), the rim fit
   can't judge, and the viewer says so. Turn on "walkable ground" to compare
   by eye. Arenas the game has no map of get one drawn from their mesh.
3. **Ground and floors.** The mesh, flooded from where the server puts people
   (`walk.py`), gives each map its walkable outline. That outline decides which
   floor a zone line is on, which of a zone's stacked maps the patchwork shows,
   and the area each map's content covers.
4. **Layout** (`solve.py`). Each zone gets one turn and shift so that its
   connections meet. Up to the slack a gap is nearly free: zones don't line up
   end to end, and the difference is walking the player is assumed to have
   done. Past the slack it costs in full, so what a loop of zones can't close
   is shared out:
   - Field borders hold hardest, then city streets, then city gates, then caves.
   - Fields and cities stay north up.
   - Nearly every zone shares the game's north. A dungeon turns only where its
     doors ask it to, never just to shorten a walk.
   - When an arena's doors lead to copies of the same room, only the set of
     lines that could all be true at once pulls on the layout.
   - No door faces backwards: past 75 degrees of facing error it costs
     heavily. Otherwise a dungeon whose doors are closer together than the
     fields they open onto would turn right round. Gusgen Mines did this.
   - Ground stays apart. Two fields never overlap. Any two zones more than two
     links apart don't either. A dungeon may lie under the fields and towns
     around its doors (Zeruhn Mines under Bastok Markets), but not under a
     region it has no near way into. Ground is clipped at the zone's own
     lines first, because the collision runs on past a border.
   - Least squares can't slide a zone out past one it lies on. So it first fits
     the connections alone. It then searches shifts on rings of distances and
     bearings for each group of zones hanging off the rest by one zone, and
     for each zone alone, keeping the best. Then it fits again.
5. **World map** (`lib/points.lua`, the addon's own world map). The zone lines
   can't say that Kuzotz is another island from Gustaberg: Korroloka Tunnel
   runs under the sea, and its own yalms cover a fraction of the way. So:
   - The core is the anchor plus every field and town reached over field and
     town borders. Those borders alone place the core, and the core sets the
     world map's scale.
   - Fields and towns off the core that share borders (the Altepa deserts, an
     island) are pulled as one, by the middle of them all. The world map says
     where they lie, and their borders how they lie together.
   - Every other zone is pulled towards its world-map point once it strays
     more than 400 yalms from it. A dungeon whose doors place it is pulled only
     lightly, so it sits at its doors.
   - The world map isn't to scale, so those points are first shifted by as much
     as the core around them came out from its own.
   - A connection the world map puts far further apart than the two zones'
     size allows is a long way through. Zeruhn Mines to Korroloka is one. It
     still shows as assumed travel, but it hardly pulls, so the walk goes into
     the tunnel, not into the zones around it.
   - A zone with no point of its own falls back to its region's point, but
     only if no link places it.

## The viewer's data

`data/atlas.json`:

- `layers[]`: `id, name`.
- `zones[]`: `id, slug, name, region, kind, layer, pose {theta, tx, tz, cx,
  cz}, center, extent, sheets[]`. A zone point p goes to world coordinates as
  `R(theta)(p - c) + c + t`, with x east and z north.
- `sheets[]`: `key, floor, label, img, thumb, w, h, x0, z0, ppy, overview,
  source, scale_check {art, mesh, scale}, clip`. Pixel (u, v) is zone
  `x = x0 + u/ppy, z = z0 - v/ppy`. Only a map the patchwork shows has a
  `thumb`: a file, or its place in one, `{src, x, y, w, h}`.
- `lines[]`: `id, zone, to, floor, x, z, width, dir, land, conn`.
- `connections[]`: `a, b, gap, slack, loose`.
- `ways[]`: `id, kind, a, b, oneway`, each end `{zone, x, z, floor}`.
- `outside`: the zones lines lead to that the atlas doesn't hold.

`data/outlines.json` holds each map's walkable outline, fetched when "walkable
ground" is turned on.

The patchwork draws the thumbs, and fetches a map's full picture once it is
drawn bigger than its thumb. In a zone's own view, a zone with several maps
has an "All maps" tab. It draws every map whole, then each one's content
clipped to its ground, so stacked floors don't hide each other. Following a
zone line opens the map of the floor it lands on.
