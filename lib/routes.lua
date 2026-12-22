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
*   name     - what the route is called: the name it shows while pointed at,
*              and its chart's tab
*   zone     - the game's id of the zone a passenger rides in, the airship or
*              ship itself.  Its map ('map', 0 unless given) is the route's
*              chart, assets/zones/<zone>_<map>.png: a click on the line, or A
*              on it, glides into the chart the way a zone point glides into
*              its zone map.  The zone's vendors in lib/vendors.lua are listed
*              down the left of it, since a chart has no grid to put them on.
*              A route with no zone, or whose chart is not on disk, is only a
*              line and takes no click.
*   span     - how many world-map pixels wide the chart lands, as in
*              lib/zonemaps.lua; that file's own span unless given
*
* Each shape is fitted to the route as a reference picture of the world map
* draws it.
--]]

return {
    { from = "Port San d'Oria", to = "Port Jeuno", kind = "airship", time = "present",
      name = "San d'Oria-Jeuno Airship", zone = 223,
      bend = { { 0.588, 0.234 } } },
};
