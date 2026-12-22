--[[
* UberMap travel routes: the dashed lines drawn between cities on the world map.
*
* Each route joins two zone points, named by their label in lib/points.lua.
* Where the overview is showing instead of the zone points, it joins the
* overview icons of the groups the two points belong to (Port Jeuno's is
* Jeuno's nation art), so a route is on the map at every zoom.  It is not drawn
* on a zone map.
*
*   from, to - the two points' labels
*   time     - which map it is drawn on, as in lib/points.lua
*   kind     - what travels it, e.g. 'airship'
*   bend     - the curve's shape, as points the line is drawn towards, each
*              { u, v }: u is how far along the straight line from 'from' to
*              'to', and v how far off it to the left of travel, both as
*              fractions of its length.  None is a straight line, one an arc
*              and two an S.  Given against the line rather than as map pixels,
*              a route keeps its shape whichever markers it joins and wherever
*              they are moved.
*   via      - in place of 'bend', points the line passes through, given the
*              same way, and drawn as a smooth curve through them: for a ship
*              whose way round a coast is more than one bend can follow
*   loops    - in place of 'to' and its shape: a route that goes out from its
*              one point and back, as a tour boat does.  Each loop is the
*              points it passes through, as { x, y } world-map pixels off the
*              point, since one point gives no line to measure against.  The
*              loops are drawn only where the zone point is, not on the
*              overview.
*   name     - what the route is called: the name it shows while pointed at,
*              and its chart's tab
*   zone     - the game's id of the zone a passenger rides in, the airship or
*              ship itself.  Its map ('map', 0 unless given) is the route's
*              chart, assets/zones/<zone>_<map>.png: a click on the line, or A
*              on it, glides into the chart the way a zone point glides into
*              its zone map.  The zone's vendors in lib/vendors.lua are listed
*              down the left of it, since a chart has no grid to put them on.
*              A ship that is a zone each way, with a crew each way, names
*              both, as { going, coming }: the chart is the first's, and each
*              crew is listed under its own zone's name.  A route with no
*              zone, or whose chart is not on disk, is only a line and takes no
*              click.
*   span     - how many world-map pixels wide the chart lands, as in
*              lib/zonemaps.lua; that file's own span unless given
*
* Each shape is fitted to the route as the game's own chart of it draws it: an
* airship's bend to the chart's dots, and a ship's way through the sea lanes
* the world map's coasts leave it, following the chart's way round.
--]]

return {
    { from = "Port San d'Oria", to = "Port Jeuno", kind = "airship", time = "present",
      name = "San d'Oria-Jeuno Airship", zone = 223,
      bend = { { 0.588, 0.234 } } },
    { from = "Port Bastok", to = "Port Jeuno", kind = "airship", time = "present",
      name = "Bastok-Jeuno Airship", zone = 224,
      bend = { { 0.425, 0.24 } } },
    { from = "Port Windurst", to = "Port Jeuno", kind = "airship", time = "present",
      name = "Windurst-Jeuno Airship", zone = 225,
      bend = { { 0.62, -0.285 } } },
    { from = "Kazham", to = "Port Jeuno", kind = "airship", time = "present",
      name = "Kazham-Jeuno Airship", zone = 226,
      bend = { { 0.449, -0.249 } } },

    -- Down Gustaberg's west coast, through the strait above the Altepa
    -- Desert, along the south and between Windurst and Elshimo, then up
    -- Bibiki Bay's east side to Mhaura.  The pirates' crossings (227, 228) are
    -- the same ships, crew and all.
    { from = "Selbina", to = "Mhaura", kind = "ship", time = "present",
      name = "Selbina-Mhaura Ferry", zone = { 220, 221 },
      via = { { -0.028, -0.033 }, { -0.066, -0.138 }, { -0.043, -0.267 }, { 0.057, -0.366 },
              { 0.233, -0.414 }, { 0.483, -0.396 }, { 0.743, -0.323 }, { 0.901, -0.25 },
              { 0.979, -0.175 }, { 1.015, -0.073 } } },
    -- Across the open sea, then in among the islands west of Halvung and up
    -- through the mouth of Al Zahbi's harbour.
    { from = "Mhaura", to = "Al Zahbi", kind = "ship", time = "present",
      name = "Mhaura-Al Zahbi Ferry", zone = { 46, 47 },
      via = { { 0.059, -0.038 }, { 0.214, -0.084 }, { 0.371, -0.092 }, { 0.507, -0.039 },
              { 0.58, -0.071 }, { 0.651, -0.073 }, { 0.7, -0.1 }, { 0.739, -0.11 },
              { 0.785, -0.087 }, { 0.827, -0.049 }, { 0.868, -0.009 }, { 0.901, -0.001 },
              { 0.946, 0.003 } } },
    -- Out of the same harbour mouth, north up the channel past Mount Zhayolm
    -- and across to Nashmau.
    { from = "Al Zahbi", to = "Nashmau", kind = "ship", time = "present",
      name = "Al Zahbi-Nashmau Ferry", zone = { 58, 59 },
      via = { { 0.089, 0.07 }, { 0.157, 0.136 }, { 0.246, 0.1 }, { 0.344, 0.002 },
              { 0.437, -0.058 }, { 0.569, -0.018 }, { 0.75, 0.016 }, { 0.898, 0.014 } } },

    -- Out of the Sunset Docks and back, three ways as the chart draws them:
    -- east round Maliyakaleya Reef, south-east towards Purgonorgo Isle, and
    -- south down the coast round Dhalmel Rock.  Held in the bay's west half,
    -- clear of the ferry coming up its east side.
    { from = "Bibiki Bay", kind = "ship", time = "present",
      name = "Manaclipper", zone = 3,
      loops = {
          { { 20, 28 }, { 60, 44 }, { 120, 46 }, { 162, 32 }, { 140, 14 }, { 80, 8 }, { 35, 6 } },
          { { 34, 30 }, { 75, 72 }, { 112, 116 }, { 132, 150 }, { 146, 138 }, { 118, 92 },
            { 78, 48 }, { 42, 20 } },
          { { 26, 36 }, { 32, 80 }, { 34, 118 }, { 50, 150 }, { 72, 138 }, { 66, 96 },
            { 58, 56 }, { 40, 24 } },
      } },
};
