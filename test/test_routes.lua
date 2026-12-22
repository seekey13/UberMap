--[[
* Self-check for the travel routes: the curve and dash math in lib/mapmath.lua,
* lib/routes.lua against the points it names, and where ubermap.lua draws
* them.  Run with any Lua 5.1+ / LuaJIT:
*     lua test/test_routes.lua
--]]

local m = assert(loadfile('lib/mapmath.lua'))();

local function near(a, b, eps)
    return math.abs(a - b) < (eps or 1e-6);
end

-- No bend is the straight line: just the two ends.
local pts = m.route_points(0, 0, 100, 0, nil);
assert(#pts == 2 and pts[1][1] == 0 and pts[2][1] == 100);

-- A bend's v is to the left of travel.  Heading east on a screen, whose y runs
-- down, left is north: up the screen, so y goes negative.
pts = m.route_points(0, 0, 100, 0, { { 0.5, 0.25 } });
assert(#pts == 3 and near(pts[2][1], 50) and near(pts[2][2], -25));
-- Heading south, left is east.
pts = m.route_points(0, 0, 0, 100, { { 0.5, 0.25 } });
assert(near(pts[2][1], 25) and near(pts[2][2], 50));
-- The bend is against the line, so it turns and scales with it: the same
-- bend between other ends lands at the same place relative to them.
local a = m.route_points(10, 20, 110, 20, { { 0.3, 0.1 } })[2];
local b = m.route_points(10, 20, 210, 20, { { 0.3, 0.1 } })[2];
assert(near(a[1], 40) and near(a[2], 10) and near(b[1], 70) and near(b[2], 0));

-- A Bezier curve starts and ends on its end points, and a quadratic's middle
-- is halfway between the chord's middle and the control point.
pts = { { 0, 0 }, { 50, -40 }, { 100, 0 } };
local x, y = m.bezier(pts, 0);
assert(near(x, 0) and near(y, 0));
x, y = m.bezier(pts, 1);
assert(near(x, 100) and near(y, 0));
x, y = m.bezier(pts, 0.5);
assert(near(x, 50) and near(y, -20));
-- Two bends make a cubic, which still lands on its ends.
x, y = m.bezier(m.route_points(0, 0, 90, 30, { { 0.3, 0.2 }, { 0.7, -0.2 } }), 1);
assert(near(x, 90) and near(y, 30));

-- The trace runs end to end, its lengths only grow, and no segment is longer
-- than the step asked for.
local poly = m.trace(pts, 4);
assert(near(poly[1][1], 0) and near(poly[#poly][1], 100) and poly[1][3] == 0);
for i = 2, #poly do
    local seg = poly[i][3] - poly[i - 1][3];
    assert(seg > 0 and seg <= 4 + 1e-9);
end
-- Nor where the curve runs fastest: a lopsided one, its control points bunched
-- at one end, covers most of its length in a small part of t.
for _, bent in ipairs({ { { 0, 0 }, { 5, 0 }, { 300, 0 } },
                        { { 0, 0 }, { 2, 1 }, { 4, -1 }, { 400, 30 } } }) do
    local p = m.trace(bent, 4);
    for i = 2, #p do
        assert(p[i][3] - p[i - 1][3] <= 4 + 1e-9);
    end
end
-- A straight line's length is the distance between its ends.
local line = m.trace({ { 0, 0 }, { 100, 0 } }, 4);
assert(near(line[#line][3], 100));

-- Leaving a round marker is r from its centre, a square one at its edge: on
-- a diagonal that is further out than r.  Both are measured from the start.
assert(near(m.leave(line, 10, false, false), 10, 1e-3));
assert(near(m.leave(line, 10, false, true), 90, 1e-3));
assert(near(m.leave(line, 10, true, false), 10, 1e-3));
local diag = m.trace({ { 0, 0 }, { 100, 100 } }, 4);
assert(near(m.leave(diag, 10, false, false), 10, 1e-3));
assert(near(m.leave(diag, 10, true, false), 10 * math.sqrt(2), 1e-3));
-- A marker of no size is left at once; one the line never leaves gives nil.
assert(m.leave(line, 0, false, false) == 0);
assert(m.leave(line, 200, false, false) == nil);

-- Dashes start and end the run on whole dashes, every dash is the length
-- asked for, and no gap is shorter than asked for.
local d = m.dashes(line, 10, 90, 6, 5);
assert(#d == 7);
assert(near(d[1][1], 10) and near(d[#d][3], 90));
for i, s in ipairs(d) do
    assert(near(s[3] - s[1], 6) and near(s[2], 0) and near(s[4], 0));
    if (i > 1) then
        assert(s[1] - d[i - 1][3] >= 5 - 1e-9);
    end
end
-- Too short for two dashes is one in the middle; too short for one is none.
d = m.dashes(line, 40, 50, 6, 5);
assert(#d == 1 and near(d[1][1], 42) and near(d[1][3], 48));
assert(#m.dashes(line, 40, 45, 6, 5) == 0);
-- On a curve the dashes stay on it.
d = m.dashes(poly, 0, poly[#poly][3], 6, 5);
for _, s in ipairs(d) do
    for _, p in ipairs({ { s[1], s[2] }, { s[3], s[4] } }) do
        -- The quadratic above is y = -0.8 x (1 - x / 100), for x 0..100.
        assert(near(p[2], -0.8 * p[1] * (1 - p[1] / 100), 0.5));
    end
end

-- A point along the polyline is that far along it, held to its ends.
x, y = m.poly_at(line, 37);
assert(near(x, 37, 1e-6) and near(y, 0));
x, y = m.poly_at(line, -5);
assert(near(x, 0) and near(y, 0));
x, y = m.poly_at(line, 500);
assert(near(x, 100) and near(y, 0));
x, y = m.poly_at(poly, poly[#poly][3] / 2);
assert(near(x, 50, 0.5) and near(y, -20, 0.5));
-- The distance to the polyline is to its stretch s0..s1 only: off the end of
-- the stretch it is to the stretch's end, not the line's.
assert(near(m.poly_dist(line, 50, 7, 0, 100), 7));
assert(near(m.poly_dist(line, 50, -3, 0, 100), 3));
assert(near(m.poly_dist(line, 5, 0, 10, 90), 5));
assert(near(m.poly_dist(line, 95, 4, 10, 90), math.sqrt(25 + 16)));
assert(near(m.poly_dist(line, 50, 0, 10, 90), 0));
assert(m.poly_dist(line, 50, 0, 60, 60) == math.huge);
-- On a curve: the top of the arc is on it, and a point above it as far off.
assert(near(m.poly_dist(poly, 50, -20, 0, poly[#poly][3]), 0, 0.2));
assert(near(m.poly_dist(poly, 50, -30, 0, poly[#poly][3]), 10, 0.2));

-- A curve through points passes through every one of them, in order: each
-- piece runs from one point to the next, and the trace meets each in turn.
local wavy = { { 0, 0 }, { 100, 50 }, { 200, 0 }, { 300, 80 } };
local segs = m.through(wavy);
assert(#segs == 3);
for i, s in ipairs(segs) do
    assert(#s == 4 and s[1][1] == wavy[i][1] and s[1][2] == wavy[i][2]
           and s[4][1] == wavy[i + 1][1] and s[4][2] == wavy[i + 1][2]);
end
local path = m.trace_path(segs, 4);
assert(path[1][3] == 0 and near(path[1][1], 0) and near(path[#path][1], 300) and near(path[#path][2], 80));
for i = 2, #path do
    local seg = path[i][3] - path[i - 1][3];
    assert(seg > 0 and seg <= 4 + 1e-9);
end
for _, p in ipairs(wavy) do
    assert(m.poly_dist(path, p[1], p[2], 0, path[#path][3]) < 1e-6);
end
-- Points on a line, however unevenly spaced, give that line, run one way: a
-- centripetal spline neither doubles back nor overshoots between them.
path = m.trace_path(m.through({ { 0, 0 }, { 1, 0 }, { 100, 0 }, { 104, 0 } }), 2);
for i = 2, #path do
    assert(near(path[i][2], 0) and path[i][1] >= path[i - 1][1] - 1e-9);
end
assert(near(path[#path][1], 104) and near(path[#path][3], 104, 1e-6));
-- Two points are the straight line between them; a loop that ends where it
-- starts comes back to it.
path = m.trace_path(m.through({ { 0, 0 }, { 30, 40 } }), 4);
assert(near(path[#path][3], 50, 1e-6));
path = m.trace_path(m.through({ { 0, 0 }, { 50, 20 }, { 60, 60 }, { 0, 0 } }), 4);
assert(near(path[#path][1], 0) and near(path[#path][2], 0));

-- lib/routes.lua: every route joins two zone points on its own map, each
-- in a group with an overview icon on that map, so it can be drawn at every
-- zoom, and its bends are { u, v } pairs.  A route of loops has one point and
-- no 'to'.
local data = assert(loadfile('lib/points.lua'))();
local overview, points = { }, { };
for _, g in ipairs(data.groups) do
    for _, ic in ipairs(g.icons) do
        overview[ic.time .. '|' .. ic.label] = true;
    end
end
for _, ic in ipairs(data.points) do
    points[ic.time .. '|' .. ic.label] = ic;
end
local routes = assert(loadfile('lib/routes.lua'))();
assert(#routes > 0);
local function pair(p)
    return type(p) == 'table' and type(p[1]) == 'number' and type(p[2]) == 'number' and p[3] == nil;
end
for _, r in ipairs(routes) do
    local name = ('%s - %s'):format(tostring(r.from), tostring(r.to or 'loops'));
    assert(r.time == 'present' or r.time == 'past', name .. ': time');
    assert(type(r.kind) == 'string', name .. ': kind');
    assert(r.from ~= r.to, name .. ': joins a point to itself');
    -- Two ends, or one and its loops; and one shape at most.
    assert((r.to ~= nil) ~= (r.loops ~= nil), name .. ': a "to" or "loops", not both or neither');
    assert(((r.bend and 1 or 0) + (r.via and 1 or 0) + (r.loops and 1 or 0)) <= 1,
           name .. ': one of bend, via and loops');
    for _, label in ipairs({ r.from, r.to }) do
        local ic = points[r.time .. '|' .. label];
        assert(ic ~= nil, ('%s: no %s point %q'):format(name, r.time, label));
        assert(overview[r.time .. '|' .. ic.group],
               ('%s: %q has no overview icon'):format(name, ic.group));
    end
    for _, bend in ipairs(r.bend or { }) do
        assert(pair(bend), name .. ': a bend is { u, v }');
    end
    for _, p in ipairs(r.via or { }) do
        assert(pair(p), name .. ': a via point is { u, v }');
    end
    if (r.loops ~= nil) then
        assert(#r.loops > 0, name .. ': no loops');
        for _, loop in ipairs(r.loops) do
            assert(#loop > 0, name .. ': an empty loop');
            for _, p in ipairs(loop) do
                assert(pair(p), name .. ': a loop point is { x, y }');
            end
        end
    end
    -- A route with a chart: a name for it, the zone's id, its art on disk as
    -- the zone maps' is, and no name used twice, since it is the chart's key
    -- among the zone maps.  A ship that is a zone each way names both, and
    -- its chart is the first's.
    if (r.zone ~= nil) then
        local zids = (type(r.zone) == 'table') and r.zone or { r.zone };
        assert(#zids > 0, name .. ': zone');
        for i, zid in ipairs(zids) do
            assert(type(zid) == 'number' and zid > 0, name .. ': zone');
            for j = 1, i - 1 do
                assert(zids[j] ~= zid, name .. ': a zone named twice');
            end
        end
        assert(type(r.name) == 'string' and r.name ~= '', name .. ': a route with a zone needs a name');
        assert(r.map == nil or (type(r.map) == 'number' and r.map >= 0), name .. ': map');
        assert(r.span == nil or (type(r.span) == 'number' and r.span > 0), name .. ': span');
        local path = ('assets/zones/%d_%d.png'):format(zids[1], r.map or 0);
        local f = io.open(path, 'rb');
        assert(f, ('%s: no chart at %s'):format(name, path));
        assert(f:read(8) == '\137PNG\r\n\26\n', path .. ' is not a PNG');
        f:close();
    end
end
for i, r in ipairs(routes) do
    for j = i + 1, #routes do
        assert(r.name == nil or r.name ~= routes[j].name, ('two routes named %q'):format(tostring(r.name)));
    end
end
-- Nor one a zone map already has: it would open that zone's map instead.
local ZM = assert(loadfile('lib/zonemaps.lua'))();
for _, r in ipairs(routes) do
    assert(r.name == nil or ZM.zones[r.name] == nil, ('%q is a zone map\'s name'):format(tostring(r.name)));
end
-- The San d'Oria-Jeuno airship's chart is the game's map of the airship.
assert(routes[1].zone == 223 and routes[1].name == "San d'Oria-Jeuno Airship");
-- Every airship and ship a passenger rides has its route, under its zone's id.
local charted = { };
for _, r in ipairs(routes) do
    for _, zid in ipairs((type(r.zone) == 'table') and r.zone or { r.zone }) do
        charted[zid] = r;
    end
end
for _, zid in ipairs({ 223, 224, 225, 226, 220, 221, 46, 47, 58, 59, 3 }) do
    assert(charted[zid] ~= nil, ('no route rides zone %d'):format(zid));
end
assert(charted[220] == charted[221] and charted[46] == charted[47] and charted[58] == charted[59]);
assert(charted[3].from == 'Bibiki Bay' and charted[3].loops ~= nil);

-- ubermap.lua draws the routes over the world map and under its markers, and
-- loads them softly like the other overlays.  A route is pointed at where no
-- marker is, so its own hit test is settled against the markers'.
local src = assert(io.open('ubermap.lua')):read('*a');
local at_routes = src:find('ROUTES.draw(origin_x, origin_y, view_w, view_h, over_map);', 1, true);
local at_icons  = src:find('local hot_ic = ROUTES.settle(draw_icons(', 1, true);
local at_image  = src:find("imgui.Image(tonumber(ffi.cast('uint32_t', ui.texture))", 1, true);
assert(at_routes and at_icons and at_image);
assert(at_image < at_routes and at_routes < at_icons);
assert(src:find("('%s/lib/routes.lua'):fmt(addon.path)", 1, true));

--[[
* Which markers a route is drawn between, run for real: ubermap.lua's own
* icon_visible and ROUTES block, cut out of the file and run against the real
* points and routes, with ImGui's draw list stubbed to record the lines.
--]]
src = src:gsub('\r', '');
local function cut(from, to)
    local i0 = assert(src:find(from, 1, true), from);
    local i1 = assert(src:find(to, i0, true), to);
    return src:sub(i0, i1 - 1);
end
local code = cut('local function icon_visible(ic)', '\nlocal function notify(')
          .. cut('local ROUTES = {', '\n--[[\n* Draws every icon centred')
          .. '\nreturn ROUTES;';

local ICONS, OVERVIEW = { }, { };
for _, g in ipairs(data.groups) do
    OVERVIEW[g.name] = true;
    for _, ic in ipairs(g.icons) do
        ic.group = g.name;
        table.insert(ICONS, ic);
    end
end
for _, ic in ipairs(data.points) do
    table.insert(ICONS, ic);
end
local function icon(label, group)
    for _, ic in ipairs(ICONS) do
        if (ic.label == label and ic.time == 'present' and (ic.group == group or group == nil)) then
            return ic;
        end
    end
end

local ui, drawn, dim = { time = 'present' }, { }, { };
-- The cursor, the charts whose art is "on disk", and the names written.
local mouse, art, names = { -1000, -1000 }, { }, { };
local ZONES = { extra = { } };
function ZONES.get(label)
    return (ZONES.extra[label] ~= nil and art[label]) and { entry = ZONES.extra[label] } or nil;
end
local env = setmetatable({
    addon = { path = '.' }, ui = ui, mm = m, ICONS = ICONS, OVERVIEW = OVERVIEW,
    ZONES = ZONES, LABEL_GAP = 1,
    ZOOM_POINTS = tonumber(src:match('local ZOOM_POINTS = ([%d%.]+);')),
    notify = function (msg) error(msg); end,
    icon_dim = function (ic) return dim[ic] == true; end,
    SCALE = { px = function (ic) return ic.size or 50; end },
    text_size = function (text) return #text * 7, 13; end,
    outlined_text = function (_, x, y, text) table.insert(names, { x, y, text }); end,
    imgui = {
        GetMousePos = function () return mouse[1], mouse[2]; end,
        GetWindowDrawList = function ()
            return { AddLine = function (_, p0, p1, col, w)
                table.insert(drawn, { p0[1], p0[2], p1[1], p1[2], col, w });
            end };
        end,
    },
}, { __index = _G });
string.fmt = string.fmt or string.format;
local chunk;
if (setfenv ~= nil) then
    chunk = assert(loadstring(code));
    setfenv(chunk, env);
else
    chunk = assert(load(code, 'routes', 't', env));
end
local R = chunk();
assert(#R.list == #routes);
-- Loading puts each route's chart among the zone maps, under its name, and
-- gives it the handle that stands in for a marker.
local air = R.list[1];
local chart = ZONES.extra["San d'Oria-Jeuno Airship"];
assert(chart ~= nil and chart.id == 223 and #chart.sheets == 1 and chart.sheets[1].map == 0);
assert(air.handle ~= nil and air.handle.route == air and air.handle.label == air.name
       and air.handle.time == 'present' and air.handle.group == nil);

-- Looks at world (cx, cy) at 'zoom' through a 1400x800 view, and draws, with
-- the cursor over the map unless 'off' says it isn't.
local function look(zoom, cx, cy, off)
    ui.zoom = zoom;
    ui.pan_x = m.pan_for(cx, zoom, 1400);
    ui.pan_y = m.pan_for(cy, zoom, 800);
    drawn, names = { }, { };
    R.draw(0, 0, 1400, 800, not off);
    return drawn;
end

local sdo, jeuno = icon("Port San d'Oria"), icon('Port Jeuno');
-- Zoomed in, a route joins the two zone points themselves..
look(1.0, 1400, 1060);
assert(R.marker("Port San d'Oria") == sdo and R.marker('Port Jeuno') == jeuno);
assert(#drawn > 20);
-- ..every dash in ink, the first clear of its marker by CLEAR..
local sx = m.to_screen(sdo.x, ui.pan_x, ui.zoom, 0);
local sy = m.to_screen(sdo.y, ui.pan_y, ui.zoom, 0);
assert(near(math.sqrt((drawn[1][1] - sx) ^ 2 + (drawn[1][2] - sy) ^ 2),
            sdo.size / 2 + R.CLEAR, 0.5));
for _, d in ipairs(drawn) do
    assert(d[5] == R.INK);
end
-- ..and faded once both ends are, though not while one is still lit.
dim[jeuno] = true;
look(1.0, 1400, 1060);
assert(drawn[1][5] == R.INK);
dim[sdo] = true;
look(1.0, 1400, 1060);
assert(drawn[1][5] == R.INK_DIM);
dim = { };

-- Zoomed out, it joins the nation icons of the points' groups instead.
look(0.35, 1400, 1060);
assert(R.marker("Port San d'Oria") == icon("San d'Oria", 'Nations'));
assert(R.marker('Port Jeuno') == icon('Jeuno', 'Nations'));
assert(#drawn > 5);

-- Off the view, under a zone map and on the past map it is not drawn.
assert(#look(2.0, 4500, 2500) == 0);
ui.zone = { a = 0.5 };
assert(#look(1.0, 1400, 1060) == 0 and R.marker('Port Jeuno') == nil);
ui.zone = nil;
ui.time = 'past';
assert(#look(1.0, 1400, 1060) == 0);
ui.time = 'present';

--[[
* Pointing at a route.  Only one whose chart is on disk can be: it takes the
* cursor within REACH of a dash's edge, and settled against the markers it is
* what a click goes into.  Pointed at, by the cursor or the pad, it glows and
* shows its name over its middle.
--]]
local h = air.handle;
-- Its chart not on disk: drawn, but nothing to point at.
look(1.0, 1400, 1060);
assert(#drawn > 20 and #R.shown == 0 and R.under == nil);
art[air.name] = true;
look(1.0, 1400, 1060);
assert(#R.shown == 1 and R.shown[1] == h);
-- The handle is at the middle of the line as drawn, between the two ports.
local function on_screen(p)
    return m.to_screen(p.x, ui.pan_x, ui.zoom, 0), m.to_screen(p.y, ui.pan_y, ui.zoom, 0);
end
local ax, ay = on_screen(sdo);
local bx, by = on_screen(jeuno);
local curve = m.trace(m.route_points(ax, ay, bx, by, air.bend), R.STEP);
local hx, hy = on_screen(h);
assert(m.poly_dist(curve, hx, hy, 0, curve[#curve][3]) < 0.5);
assert(sdo.x < h.x and h.x < jeuno.x);
-- Plain, nothing glows and no name is written.
for _, d in ipairs(drawn) do
    assert(d[5] == R.INK and d[6] == R.WIDTH);
end
assert(#names == 0);

-- The cursor on it, or a little off it, finds it; further off it does not.
mouse = { hx, hy };
look(1.0, 1400, 1060);
assert(R.under == air);
mouse = { hx, hy + R.WIDTH / 2 + R.REACH - 1 };
look(1.0, 1400, 1060);
assert(R.under == air);
mouse = { hx, hy + 40 };
look(1.0, 1400, 1060);
assert(R.under == nil);
-- Nor off the map, nor in the middle of a drag.
mouse = { hx, hy };
look(1.0, 1400, 1060, true);
assert(R.under == nil);
ui.dragging = true;
look(1.0, 1400, 1060);
assert(R.under == nil);
ui.dragging = false;

-- A marker under the cursor wins; with none, the route's handle is what a
-- click acts on.
look(1.0, 1400, 1060);
assert(R.settle(jeuno) == jeuno and R.hot == nil);
assert(R.settle(nil) == h and R.hot == air);
-- Settled, it glows under its ink on the next frame, its name over its middle.
look(1.0, 1400, 1060);
-- Its own dashes, that is: the other routes in view stay plain.
local function on_air(d)
    return m.poly_dist(curve, (d[1] + d[3]) / 2, (d[2] + d[4]) / 2, 0, curve[#curve][3]) < 1;
end
local glow, ink = 0, 0;
for _, d in ipairs(drawn) do
    if (d[5] == R.GLOW) then
        glow = glow + 1;
        assert(d[6] == R.WIDTH + R.HALO * 2 and on_air(d));
    elseif (d[5] == R.INK and on_air(d)) then
        ink = ink + 1;
    end
end
assert(glow > 0 and glow == ink and drawn[1][5] == R.GLOW);
assert(#names == 1 and names[1][3] == air.name);
assert(near(names[1][1] + #air.name * 7 / 2, hx, 0.01) and names[1][2] < hy);
-- With the pad driving, the cursor's route is not lit, the pad's landing is.
ui.gp_active = true;
look(1.0, 1400, 1060);
assert(#names == 0);
ui.gp_icon = h;
R.settle(jeuno);
look(1.0, 1400, 1060);
assert(#names == 1 and drawn[1][5] == R.GLOW);
-- Faded back with both its markers, it takes neither the cursor nor the pad.
dim[sdo], dim[jeuno] = true, true;
look(1.0, 1400, 1060);
assert(#R.shown == 0 and R.under == nil and #names == 0 and drawn[1][5] == R.INK_DIM);
dim = { };
ui.gp_active, ui.gp_icon = false, nil;
R.settle(nil);

-- Zoomed out it is pointed at between the nation icons, and its handle goes
-- with it; under a zone map's glide the handle stays where the zone was laid
-- out round it.
look(0.35, 1400, 1060);
assert(#R.shown == 1);
local out_x = h.x;
look(1.0, 1400, 1060);
assert(h.x ~= out_x);
local in_x = h.x;
ui.zone = { a = 0 };
look(0.35, 1400, 1060);
assert(h.x == in_x);
ui.zone = nil;
art[air.name] = nil;

--[[
* The ferries and the Manaclipper, each drawn alone.  A ferry is led through
* its 'via' points; the Manaclipper goes out round its loops from Bibiki Bay
* and back.  Either takes the cursor on any of its line, and its handle sits
* on its first curve.
--]]
local function route(name)
    for _, r in ipairs(R.list) do
        if (r.name == name) then
            return r;
        end
    end
    error('no route ' .. name);
end
local all = R.list;
local ferry, mana = route('Selbina-Mhaura Ferry'), route('Manaclipper');
-- A ferry that is a zone each way opens the outbound zone's chart.
assert(ZONES.extra[ferry.name].id == 220 and ZONES.extra[mana.name].id == 3);

-- Draws 'r' alone at 'zoom' over the middle of its box, with its chart on
-- disk, and gives back its screen curves: those the handle and the cursor
-- are measured against.
local function alone(r, zoom)
    R.list = { r };
    art[r.name] = true;
    look(1.0, 2700, 1500);
    local x0, y0, x1, y1 = R.box(r);
    look(zoom, (x0 + x1) / 2, (y0 + y1) / 2);
    local a = R.marker(r.from);
    local b = (r.loops ~= nil) and a or R.marker(r.to);
    local paths = { };
    for _, c in ipairs(R.curves(r, a, b, -ui.pan_x, -ui.pan_y, ui.zoom)) do
        table.insert(paths, m.trace_path(c.segs, R.STEP));
    end
    return paths, x0, y0, x1, y1;
end
local function on_paths(paths, x, y)
    local best = math.huge;
    for _, p in ipairs(paths) do
        best = math.min(best, m.poly_dist(p, x, y, 0, p[#p][3]));
    end
    return best;
end

-- The ferry runs through every via point, and its box holds the whole line
-- with little to spare.
ui.zoom = 1.0;
local selbina, mhaura = R.marker('Selbina'), R.marker('Mhaura');
local lane = m.route_points(selbina.x, selbina.y, mhaura.x, mhaura.y, ferry.via);
assert(#lane == #ferry.via + 2);
local world = m.trace_path(R.curves(ferry, selbina, mhaura, 0, 0, 1)[1].segs, 2);
for _, p in ipairs(lane) do
    assert(m.poly_dist(world, p[1], p[2], 0, world[#world][3]) < 1e-6);
end
local paths, x0, y0, x1, y1 = alone(ferry, 1.0);
local lx0, ly0, lx1, ly1 = math.huge, math.huge, -math.huge, -math.huge;
for _, p in ipairs(lane) do
    lx0, lx1 = math.min(lx0, p[1]), math.max(lx1, p[1]);
    ly0, ly1 = math.min(ly0, p[2]), math.max(ly1, p[2]);
end
local chord = math.sqrt((mhaura.x - selbina.x) ^ 2 + (mhaura.y - selbina.y) ^ 2);
assert(x0 <= lx0 and y0 <= ly0 and x1 >= lx1 and y1 >= ly1);
assert(lx0 - x0 < chord * 0.1 and ly0 - y0 < chord * 0.1
       and x1 - lx1 < chord * 0.1 and y1 - ly1 < chord * 0.1);
-- Drawn on that line, its handle on it too, and the cursor there finds it.
assert(#drawn > 20 and #R.shown == 1 and R.shown[1] == ferry.handle);
for _, d in ipairs(drawn) do
    assert(on_paths(paths, d[1], d[2]) < 0.5 and on_paths(paths, d[3], d[4]) < 0.5);
end
hx, hy = on_screen(ferry.handle);
assert(on_paths(paths, hx, hy) < 0.5);
mouse = { hx, hy };
look(ui.zoom, (x0 + x1) / 2, (y0 + y1) / 2);
assert(R.under == ferry);
mouse = { -1000, -1000 };

-- The Manaclipper: one curve a loop, each out from Bibiki Bay and back to it,
-- every loop point inside its box.
local bibiki = R.marker('Bibiki Bay');
local loops = R.curves(mana, bibiki, bibiki, 0, 0, 1);
assert(#loops == #mana.loops and #loops > 1);
for i, c in ipairs(loops) do
    local p = m.trace_path(c.segs, 2);
    assert(near(p[1][1], bibiki.x) and near(p[1][2], bibiki.y));
    assert(near(p[#p][1], bibiki.x) and near(p[#p][2], bibiki.y));
    for _, o in ipairs(mana.loops[i]) do
        assert(m.poly_dist(p, bibiki.x + o[1], bibiki.y + o[2], 0, p[#p][3]) < 1e-6);
    end
end
paths, x0, y0, x1, y1 = alone(mana, 1.0);
for _, loop in ipairs(mana.loops) do
    for _, o in ipairs(loop) do
        local x, y = bibiki.x + o[1], bibiki.y + o[2];
        assert(x0 <= x and x <= x1 and y0 <= y and y <= y1);
    end
end
-- Zoomed in its loops are drawn, every dash on one of them, and its handle
-- sits on the first..
assert(#paths == #mana.loops and #drawn > 20);
for _, d in ipairs(drawn) do
    assert(on_paths(paths, d[1], d[2]) < 0.5 and on_paths(paths, d[3], d[4]) < 0.5);
end
assert(#R.shown == 1 and R.shown[1] == mana.handle);
hx, hy = on_screen(mana.handle);
assert(on_paths({ paths[1] }, hx, hy) < 0.5);
-- ..and the cursor on the last loop finds it as well.
local last = paths[#paths];
local mid = last[math.floor(#last / 2)];
mouse = { mid[1], mid[2] };
look(ui.zoom, (x0 + x1) / 2, (y0 + y1) / 2);
assert(R.under == mana);
mouse = { -1000, -1000 };
-- Zoomed out to the overview it is not drawn at all, nor pointed at: its
-- loops would hang off the region's icon.
look(0.35, (x0 + x1) / 2, (y0 + y1) / 2);
assert(#drawn == 0 and #R.shown == 0 and R.under == nil);
-- On the past map neither route has a box to frame.
ui.time = 'past';
assert(R.box(mana) == nil and R.box(ferry) == nil);
ui.time = 'present';
art[ferry.name], art[mana.name] = nil, nil;
R.list = all;

-- Two points of one city meet in one icon zoomed out, so there is nothing to
-- draw between them there, though there is zoomed in.
R.list = { { from = 'Port Jeuno', to = 'Lower Jeuno', kind = 'test', time = 'present' } };
assert(#look(0.35, 1750, 1215) == 0);
assert(#look(1.5, 1750, 1215) > 0);

print('test_routes: ok');
