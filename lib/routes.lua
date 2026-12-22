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
*
* Each shape is fitted to the route as a reference picture of the world map
* draws it.
--]]

return {
    { from = "Port San d'Oria", to = "Port Jeuno", kind = "airship", time = "present",
      bend = { { 0.588, 0.234 } } },
};
