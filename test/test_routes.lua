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

-- lib/routes.lua: every route joins two zone points on its own map, each
-- in a group with an overview icon on that map, so it can be drawn at every
-- zoom, and its bends are { u, v } pairs.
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
for _, r in ipairs(routes) do
    local name = ('%s - %s'):format(tostring(r.from), tostring(r.to));
    assert(r.time == 'present' or r.time == 'past', name .. ': time');
    assert(type(r.kind) == 'string', name .. ': kind');
    assert(r.from ~= r.to, name .. ': joins a point to itself');
    for _, label in ipairs({ r.from, r.to }) do
        local ic = points[r.time .. '|' .. label];
        assert(ic ~= nil, ('%s: no %s point %q'):format(name, r.time, label));
        assert(overview[r.time .. '|' .. ic.group],
               ('%s: %q has no overview icon'):format(name, ic.group));
    end
    for _, bend in ipairs(r.bend or { }) do
        assert(type(bend[1]) == 'number' and type(bend[2]) == 'number' and bend[3] == nil,
               name .. ': a bend is { u, v }');
    end
    -- A route with a chart: a name for it, the zone's id, its art on disk as
    -- the zone maps' is, and no name used twice, since it is the chart's key
    -- among the zone maps.
    if (r.zone ~= nil) then
        assert(type(r.zone) == 'number' and r.zone > 0, name .. ': zone');
        assert(type(r.name) == 'string' and r.name ~= '', name .. ': a route with a zone needs a name');
        assert(r.map == nil or (type(r.map) == 'number' and r.map >= 0), name .. ': map');
        assert(r.span == nil or (type(r.span) == 'number' and r.span > 0), name .. ': span');
        local path = ('assets/zones/%d_%d.png'):format(r.zone, r.map or 0);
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
local glow, ink = 0, 0;
for _, d in ipairs(drawn) do
    if (d[5] == R.GLOW) then
        glow = glow + 1;
        assert(d[6] == R.WIDTH + R.HALO * 2);
    elseif (d[5] == R.INK) then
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

-- Two points of one city meet in one icon zoomed out, so there is nothing to
-- draw between them there, though there is zoomed in.
R.list = { { from = 'Port Jeuno', to = 'Lower Jeuno', kind = 'test', time = 'present' } };
assert(#look(0.35, 1750, 1215) == 0);
assert(#look(1.5, 1750, 1215) > 0);

print('test_routes: ok');
