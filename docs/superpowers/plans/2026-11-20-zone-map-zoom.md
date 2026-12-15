# Zone Map Zoom — Plan

> Steps 1–10 are done. 135 zone points open their own map: the 93 Remapster
> draws a map for, and 42 more on the game's own maps (see
> [Still open](#still-open)). The art ships in `assets/zones/`, Remapster's
> reduced to 256 colours. Steps 4–8 have been checked by unit tests, a stubbed
> smoke run, and the markers checked against the icons drawn in the art. The
> editor has also been used in game to place the pilot markers. See
> [As built](#as-built) for where the code differs from the design below, and
> [Still open](#still-open) for what is left.

**Goal:** Selecting a zone on the world map glides the view into that zone's
own map, then shows every warp destination (Home Points, Survival Guide, Unity
Concord, Abyssea maw, Confluxes, Runic Portals) as a marker at its real spot on
the zone map. Clicking a marker sends the warp. Zooming back out, or pressing B
or Esc, returns to the world map.

**Reference:** OpenMap, a WoW addon in Lua. The parts we borrow:

- **One continuous view.** OpenMap never cuts from one map to another. Every
  zone image is placed in world coordinates, so going into a zone is a zoom on
  one canvas.
- **Switching by zoom, with hysteresis.** A zone takes over at 90% of its fit
  zoom and lets go below 70%, so the map does not flicker at the boundary.
- **Glides on click.** A click glides the view in over about 0.4 s, with an
  eased zoom on a log scale.
- **Fixed-size pins.** Markers keep the same size on screen at every zoom. Only
  their positions move.

The parts we leave out: baked tile pyramids, minimap blending, territory masks.
UberMap has about 150 zones and a handful of images each, so a crossfade is
enough.

## Decisions

- **Art: the Remapster pack** (`github.com/AkadenTK/remapster_maps`,
  `minimaps/ffxidb/`), licensed **CC BY-SA 4.0**. We may ship it as long as we:
  - credit Remapster and link both the repo and the license
    (`assets/zones/NOTICE.md` and the README)
  - say what we changed (resizing, re-encoding)
  - keep our edited copies under CC BY-SA
  - don't imply Remapster endorses UberMap

  The license covers the images only; the Lua code stays MIT. It does not
  cover Square Enix's rights in the maps the art is drawn from, which is the
  same grey area the shipped world maps are in. Your own art can replace any
  file later, one zone at a time, and keeps whatever license you give it.
- **Positions are stored in grid and u/v terms, never pixels.** Replacing an
  image never moves a marker, as long as the new art keeps the in-game grid
  layout. Art with a different layout sets its own `grid`.
- **Click (or A) enters a zone.** Wheel auto-enter was planned as an option
  behind `cfg.zone_auto`, off by default, but it was not built (see
  [As built](#as-built)).
- **The warp list stays** as a panel docked on the zone view, linked to the
  markers.
- **Placement starts at cell centres** from the existing `(K-9)` references.
  The editor refines them to exact `xy` over time.

### What the Remapster files look like

- Each file is named `<zone id>_<map index>.png`, using the game's own IDs.
  A one-map zone is `_0`. A multi-map zone uses the game's map indices
  (Caedarva Mire is `79_1`..`79_4`; Windurst Waters is `238_1` for north and
  `238_2` for south).
- Each image is 2048×2048 and about 7 MB on disk. Most are RGBA; Windurst
  Waters' two are RGB.
- **The player chooses the size in memory.** The config panel's **Full Size
  Zone Maps** switch (`cfg.zone_full`, on by default) loads the files at full
  size. Off, it loads them at 1024 on a side (`ZONES.HALF`), which is a quarter
  of the texture memory: 4 MB instead of 16 MB each once decoded. The scaling
  is D3DX's own, done as the texture is created from the file. Flipping the
  switch drops the cached zone textures (`ZONES.tex`), so the next zone loads
  at the new size.
- **The art lives in the repo, reduced to 256 colours** (decided 2026-12-04).
  - Only the sheets that hold a warp are added: 100 of the pack's 287 files.
  - As Remapster publishes them, those 100 come to 657 MB.
  - Lossless recompression was tried first (oxipng, with zopfli too). It saved
    only about 5%, because the painted paper texture is already about as
    compressed as PNG gets.
  - Each file is now a 256-colour palette with alpha: Pillow's fast octree
    quantizer, Floyd–Steinberg dithered, then oxipng. That is about 15% of the
    original, 93 MB in all.
  - The cost shows only up close. Smooth paper shading turns a little blotchy,
    and a few tints shift (Caedarva's sea loses some of its blue). At the size
    a zone opens, the art is hard to tell from the original.
  - pngquant-grade quantizing (libimagequant) avoided the blotches but came to
    about 42%. Half size at 1024 px came to about 28% and looked soft when
    zoomed in.
  - NOTICE.md records both changes, as CC BY-SA requires.
  - The loader still handles a missing file by falling back to the warp list.
- The 15×15 grid sits inside a border half a cell wide: grid origin at 1/32 of
  the image, cells 1/16 wide. This matches the 512 px in-game maps (16 px
  border, 32 px cells). I measured it on West Ronfaure: column A is centred at
  64/1024 and row 15 at 960/1024.

## Zones with more than one map

FFXI splits some zones into several maps, and the same grid reference (say
K-9) exists on each one. A grid reference alone therefore can't place a warp.

- **Sheets.** A zone in `lib/zonemaps.lua` lists its **sheets**, the maps shown
  as tabs. A sheet is named by its game zone ID and map index, for example
  `79_2`, which is also the Remapster file name. Only sheets that hold a warp
  are listed: Caedarva has four maps, but warps land on two.
- **Which sheet a row is on.** Its zone is the row's `zid` if it has one,
  otherwise the zone of the entry. Its map is the row's `map` if set, otherwise
  that zone's first sheet.
- **Confluxes get the Abyssea map as their own tab.** Conflux grid references
  are places inside the Abyssea area, and those rows already carry its `zid`.
  So Konschtat Highlands opens with two tabs: `108_0` (the Highlands) and
  `15_0` (Abyssea - Konschtat). The confluxes land at their real positions
  instead of at nonsense spots on the Highlands map.
- **One zone, two world-map points.** North and South Windurst Waters each have
  an entry with the same two sheets. `start` picks which tab each one opens on.
- **The rule the tests enforce.** If a row's zone has more than one sheet, the
  row must say which with `map`. A missing `map` silently falls to the first
  sheet, and that is easy to get wrong: Caedarva's Survival Guide (G-6) turned
  out to be on map 2, not map 1, when checked against the art.
- **The UI:**
  - A tab strip along the zone view, showing each sheet's name and a warp count
    badge (`zonegrid.counts`).
  - Switching tabs crossfades in place. LB/RB cycle tabs on a gamepad.
  - A zone opens on the sheet the player stands on (if the game exposes it),
    else the last one viewed, else `start`, else the first
    (`zonegrid.open_sheet`).
  - The warp list covers every sheet, grouped under sheet headers. Hovering or
    picking a row on another sheet switches to that tab first, then lights the
    marker.
  - Rows on no sheet are listed in the panel only.
  - The world-map zoom lines up with the zone's first sheet. The other sheets
    are reached by tab, not stitched together, because they are often other
    floors or overlapping areas.

## Design

### 1. One canvas

The zone map is a quad drawn inside the world map, centred on the zone's point
and `span` world pixels wide (`mapmath.zone_rect`). All view state (`zoom`,
`pan_x`, `pan_y`) stays in world-map pixels the whole time, so there is no
coordinate conversion at the switch. Being "in a zone" only decides which image
is drawn in that rect and which markers go on top of it. Markers convert u/v to
world coordinates (`mapmath.uv_to_world`) and then to screen coordinates with
the existing `to_screen`.

`MAX_ZOOM` becomes per-tier. Inside a zone, the cap is two screen pixels per
pixel of the zone image, not of the world map.

### 2. State: `ui.zone`

`ui.zone` holds:

- `label`: the point the user went into
- `si`: the current sheet index
- `t`: the transition progress, from 0 (world) to 1 (zone)
- `from` and `to`: the glide's end views, each `{cx, cy, zoom}`

While `ui.zone ~= nil` the zone tier is on screen. As the gpnav decision record
does, there is no separate level variable. The last sheet viewed is remembered
per label for the session.

### 3. The transition

- **Into a zone:** `mapmath.glide` over 0.45 s, from the current view to
  `rect_fit` of the zone quad. The zoom moves on a log scale, and the centre is
  weighted by how far the zoom has come, so the target grows into the middle
  instead of sliding past it. Over the last 40% (`mapmath.fade`), the zone
  image fades in on the quad above the world map, using the alpha of ImGui's
  `AddImage`.
- **Out of a zone:** wheeling below `ZONE_LEAVE` × fit (`mapmath.zone_hold`),
  or pressing B or Esc, plays the glide in reverse, landing on the zone point's
  group.
- **Loading:** a zone's textures start loading when its point is hovered or
  gets gamepad focus. An LRU cache keeps 4 textures.
- **Fallback:** a point with no art (`ZONES.get` returns nil) keeps today's
  warp list on the world map.

### 4. Warp markers

- `zonegrid.layout` returns each marker's u/v. Rows that resolve to the same
  spot get `fan_i` and `fan_n`, and `zonegrid.fan` rings them in screen pixels.
- Markers use the existing type icons at `POINT_SIZE`, in the same normal,
  teal, grey and red states, through `warp_lit` and `warp_known`.
- Click sends `warp_cmd`, and right-click toggles the favorite.
- Hovering a panel row lights its marker, and hovering a marker lights its row.
  They are matched through `layout`'s `index`.

### 5. Editor (`/um edit`)

- Inside a zone, ctrl+drag a marker to set its exact `xy`, in u/v, written back
  to `warps.lua`. Its `map` is the sheet it was dropped on.
- On the world map, a `span` slider controls how the zone quad lines up.

### 6. Gamepad

- A on a zone point enters the zone.
- Inside a zone, the D-pad walks the markers through `gpnav.pick`, A warps,
  B leaves, and LB/RB switch sheets.

### 7. Past/present

Past-only zones (`[S]`) get their own entries. Switching era while in a zone
leaves the zone first.

## Data files

`lib/zonemaps.lua` is keyed by point label:

```lua
["Caedarva Mire"] = { id = 79, span = 120, start = 1, sheets = {
    { map = 1, name = 'Map 1' },
    { map = 2, name = 'Map 2' },
} },
["Konschtat Highlands"] = { id = 108, sheets = {
    { map = 0 },
    { zone = 15, map = 0, name = 'Abyssea - Konschtat' },
} },
```

In `lib/warps.lua`, rows gain an optional `map = <game map index>`, and later
`xy = { u, v }`.

## Work breakdown

| # | Step | Files | Tests | Status |
|---|------|-------|-------|--------|
| 1 | Pure math: `zone_rect`, u/v↔world, `rect_fit`, `zone_hold`, `glide`, `ease`, `fade`, `pan_for`/`centre_of` | `lib/mapmath.lua` | `test/test_zonezoom.lua` | **done** |
| 2 | Grid ref → u/v, sheets, row→sheet, layout + fan, counts, opening sheet | `lib/zonegrid.lua` | `test/test_zonegrid.lua` | **done** |
| 3 | Data file (6 pilot points), `map` on the multi-map rows, `ZONES.load` / `ZONES.get` with the no-art fallback, NOTICE, Full Size Zone Maps switch | `lib/zonemaps.lua`, `lib/warps.lua`, `ubermap.lua`, `assets/zones/NOTICE.md` | `test/test_zonegrid.lua` data checks, `test/test_config.lua` | **done** |
| 4 | `ui.zone` state, texture LRU (created at `ZONES.size()`), preload on hover | `ubermap.lua` | — | **done** |
| 5 | Glide + crossfade render path in `draw_map`, per-tier max zoom | `ubermap.lua` | — (in game) | **done**, not yet seen in game |
| 6 | Markers, tabs, click to warp, linked panel | `ubermap.lua`, `lib/zonegrid.lua` (`panel`, `here_key`) | `test_zonegrid.lua` (panel order, headers, `here_key`) | **done** |
| 7 | Gamepad tier + LB/RB | `lib/gpnav.lua`, `nav` | `test_gpnav.lua` (`pick`, every pilot marker reachable), `test_gpad.lua`, `test_kbd.lua` | **done** |
| 8 | Editor: exact `xy` + `map`, `span` slider | `ubermap.lua`, `lib/zonegrid.lua` (`patch_row`, `patch_span`, `uv_ref`) | `test_zonegrid.lua` (every real row patches; the patched files still load) | **done** |
| 9 | Pilot art: `102_0 108_0 117_0 15_0 132_0 45_0 79_1 79_2 238_1 238_2`; then the rest, auditing `map` on every multi-map zone | `assets/zones/`, `lib/zonemaps.lua`, `lib/warps.lua` | the data test fails any multi-map row with no `map`, and any listed sheet with no file | **done**: 93 points, 100 sheets |
| 10 | README section + credits, decision record | `README.md`, this file | — | **done** |

## As built

Steps 4–8 follow the design above, with these decisions and departures.

### State and textures

- **`ui.zone` carries more than the design listed.** Besides `label`, `si`,
  `t`, `from` and `to`, it holds:
  - the glide's direction and start time (`dir`, `at`)
  - the art's alpha (`a`)
  - the previous sheet and crossfade start (`prev`, `xf`), for tab switches
  - the frame's markers and the lit one (`marks`, `hot_i`, `row_hot`)
  - the panel's row positions and dock height (`row_y`, `dock_y`)
  - a mouse press in flight (`press`, `moving`)
  - the set of assets already tried (`tried`)

  The comment above the `ZONES` functions in `ubermap.lua` lists them all.
- **Everything hangs off `ZONES`.** `ubermap.lua`'s main chunk is one local
  short of Lua's 200, and `draw_map` is close to LuaJIT's 60 upvalues. So
  every new function is a field of `ZONES`, and `draw_map` reaches the zone
  code only through `ZONES` and `ui`.
- **Texture safety.**
  - The LRU (`ZONES.KEEP` = 4, keyed by asset) never evicts a texture drawn
    this frame. ImGui draws later than Lua queues the image, so freeing one
    mid-frame would be a use after free.
  - For the same reason, flipping **Full Size Zone Maps** only marks the
    cache stale (`ZONES.stale`). The textures are dropped at the head of the
    next frame.
  - Each asset is tried at most once per visit (`zone.tried`, and
    `ZONES.hover_tried` for preloads). Without that, a zone with more sheets
    than `KEEP` would evict and reload every frame, and a missing file would
    be retried every frame.
- **Preload waits** `ZONES.DWELL` (0.15 s) of hover or pad focus before it
  loads anything, so sweeping the mouse across the map loads nothing.

### Moving between tiers

- **Leaving only starts from a settled zone.** B, Esc or the wheel do nothing
  while the glide is still running.
- **The glide out lands on the zone point's group**, framed the way a group
  click frames it (`zoom_to_group`). It falls back to the whole map. The pad's
  selection lands back on the zone point, so A goes straight back in.
- **Sending a warp keeps the zone.** The map closes as it always has, but
  `ui.zone` stays, so the map reopens on the same zone and sheet. A search, an
  era switch, or leaving clears it.
- **No `cfg.zone_auto`.** Wheel auto-enter was left out. A click or A is the
  only way in, and the wheel only leaves (below `ZONE_LEAVE` × fit). It can be
  added later without touching the rest.
- **Per-tier max zoom** is `ZONES.cap`: `MAX_ZOOM` × the art's width ÷ the
  quad's width, and never less than the fit zoom. `ZONES.clamp` keeps the
  view's centre on the quad.

### The panel and the tabs

- **The panel docks on the left, under the tabs.** It is the same
  `draw_warp_popup` with the zone's rows (`ZONES.rows` → `zonegrid.panel`). A
  click elsewhere on the map does not close it.
  - Rows are grouped by sheet in tab order, each group under a sheet heading.
    Rows on no sheet come last, under "Not on these maps".
  - A zone whose rows all sit on its one sheet shows no headings.
- **Markers, rows and pad selection share one index**, the panel row
  (`zonegrid.panel`'s order). Hovering a row on another sheet switches to that
  tab first.
- **The tab strip** has a "World map" tab at the left that leaves the zone,
  then one tab per sheet with its warp count.

### Gamepad and keyboard

- **The shoulders are the game's except on a zone map.** `gpnav.tabs` hands
  LB/RB to the zone tier only while `ui.zone` is set. On the world map, and
  whenever the favorites widget is up, they go to the client as before.
- **The keyboard gets the same pair.** `[` and `]` step the tabs, like LB/RB.
  The plan did not list them.
- **The D-pad walks markers** by `gpnav.pick`. A row with no marker on this
  sheet lands on the marker nearest the middle of the view. **Y** opens the
  favorite menu for the lit row, anchored to the row in the docked panel.

### Opening sheet

- **`zonegrid.here_key` answers only when one sheet is in the player's zone.**
  The game's party data gives the zone ID (`GetMemberZone`), not the map index.
  So where two or more sheets share that zone (Caedarva's `79_1` and `79_2`),
  the zone falls through to the last sheet viewed, then `start`. Konschtat
  Highlands still opens on `108_0` when you stand in it, because only one of
  its sheets is zone 108.

### Editor

- **Write-back patches one line, it never regenerates the file.** `warps.lua`
  and `zonemaps.lua` are written by hand and full of comments.
  - `zonegrid.patch_row` finds the row by type and label inside the zone's
    block and rewrites only its `map` and `xy` fields. It follows
    `["Zone"] = shared` to the shared list.
  - `zonegrid.patch_span` rewrites or inserts `span`.
  - Both keep the file's CRLF or LF endings, and both are tested against the
    real files.
- **`map` is written only for a zone with more than one sheet.** The count
  comes from the data (`zonegrid.sheets`), not from the art on disk, so a
  missing PNG cannot change what gets written.
- **The span slider** sits in the world-map edit panel, under the point fields.
  While a zone point with art is selected, its first sheet is laid over the
  world map at half alpha inside an accent outline, so you can drag until the
  two line up. It saves on release.

## Still open

- **Points with no zone map.** 137 points hold warps and 135 open a zone map.
  - **No Remapster map (42):** done 2026-12-15 with the game's own maps.
    Kazham, Rabao, Fei'Yin, Cape Teriggan, the Altepa deserts, most `[S]` zones
    and the rest now have entries in `lib/zonemaps.lua`, 47 sheets in all.
    `tools/gamemaps.lua` draws their art out of the game's files, as 512 px
    lossless PNGs (11.5 MB). Six are 256-colour pictures in the game already;
    the other 41 were reduced to 256 colours like the Remapster art, so the 47
    ship at 4.6 MB. Better art for any of them only needs its file replaced,
    since the grid is the in-game map's.
    Each sheet was picked as `place.lua` picks a row's map. Every pick was
    then checked against the art:
    - Carpenters' Landing's map 0 is an untitled copy of map 1, the one the
      game lists, so the sheet is map 1.
    - Fei'Yin's three maps share one grid, so Home Point #2's square fits all
      three. It names map 15 by hand, the one that draws its passage.
    - Quicksand Caves' two Home Points and Den of Rancor's Home Point #1 stand
      where no map draws anything. Theirs is the only map that puts them in
      their square, so they stay on it.
  - **Pso'Xja:** its Home Point row has no grid reference.
  - **Delkfutt Tower:** the point holds Upper Delkfutt's Home Point and Lower
    Delkfutt's Survival Guide, two zones. A row's zone comes from its `zid`,
    but `zid` also gates which zone the warp can be sent from (the confluxes),
    so it can't be borrowed for this. Its own map would need a separate field.
  - **No point of their own:** Adoulin's areas, Ra'Kaznar Inner Court, and
    Upper and Lower Delkfutt's Tower have warps but no point on the world map.
- **Grid references the art disagrees with.** The audit cut each Home Point,
  Survival Guide and Runic Portal row's grid square, and the squares around it,
  from its map and looked for the icon.
  - On the multi-map zones, that is how each row's map was picked. Exactly one
    map had the icon for every row but two:
    - Bhaflau's Mamool Ja portal: no seal is drawn, but its label is on map 2.
    - Garlaige's Unity Concord: not drawn, and its square is the entrance on
      map 1.
  - On the single-map zones, 95 of the 113 rows it could check matched. Unity
    Concords aren't drawn. The 18 misses:
    - **Port Bastok, Home Point #1** is drawn at (L-6), by North Gate, but
      `warps.lua` says (J-7). Check in game and fix the row or drag the
      marker.
    - **Uleguerand Range** has no Home Point crystals drawn, so its five can't
      be checked against the art.
    - **Outdoor Survival Guides** (12 of them) are at outposts, which Remapster
      draws as an outpost marker rather than the book icon. All of them line
      up with their outpost.
- Can Ashita read the map index the player stands on? Today `here_key` works
  from the zone ID alone (see [Opening sheet](#opening-sheet)). If Ashita
  exposes the map index, multi-sheet zones could open on the right sheet too.
- Default `span` is 120 world pixels. It will need tuning per zone in game,
  with the editor's Span slider.
- **The docked panel may cover the art's left edge** on a narrow window, since
  it docks on the left of the view rather than beside the quad. Check this in
  game. If it is a problem, the fit could leave room for the panel.
- Steps 4–8 still need a fuller look in game. In particular:
  - the glide's feel
  - the shade's strength
  - how D3DX's scaling looks with Full Size Zone Maps off
