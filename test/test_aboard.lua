--[[
* Self-check for a travel route's chart: the vendors aboard listed down its
* left, and the pad on it.  ubermap.lua's own VENDORS.aboard* and the route
* branches of ZONES.seat and ZONES.act, cut out of the file and run against a
* stubbed ImGui, lib/vana.lua and the real lib/vendors.lua.  Run with any Lua
* 5.1+ / LuaJIT, from the addon root:
*     lua test/test_aboard.lua
--]]

package.path = './?.lua;' .. package.path;
string.fmt = string.fmt or string.format;

-- The draw list records every call; the mouse is wherever the test puts it.
local calls = { };
local dl = setmetatable({ }, { __index = function (_, k)
    return function (_, ...) table.insert(calls, { k, ... }); end;
end });
local mouse, clicked = { -100, -100 }, false;
package.loaded['imgui'] = {
    GetWindowDrawList = function () return dl; end,
    CalcTextSize = function (t) return #tostring(t) * 7, 13; end,
    SetCursorPos = function () end,
    InvisibleButton = function () return false; end,
    IsMouseClicked = function (b) return b == 0 and clicked; end,
    PushFont = function () end, PopFont = function () end,
};
local st = dofile('lib/vana.lua');
-- Which rows are drawn lit, by their id.
local chosen = { };
local row = st.row;
st.row = function (d, id, x, y, w, h, on, hov)
    chosen[id] = on;
    return row(d, id, x, y, w, h, on, hov);
end
-- The headings drawn in a frame, in order: the real one draws spaced letters,
-- so what it writes cannot be read back from the draw list.
local heads = { };
local heading = st.heading;
st.heading = function (d, x, y, text, ...)
    table.insert(heads, text);
    return heading(d, x, y, text, ...);
end

local src = assert(io.open('ubermap.lua', 'rb')):read('*a'):gsub('\r', '');
local function cut(from, to)
    local i0 = assert(src:find(from, 1, true), from);
    local i1 = assert(src:find(to, i0, true), to);
    return src:sub(i0, i1 - 1);
end
local code = cut('function VENDORS.aboard_of(zone)', '\n--[[\n* The legend:')
          .. cut('function ZONES.seat(view_w, view_h)', '\n--[[\n* The vendors on the sheet shown')
          .. '\nreturn VENDORS;';

local data = dofile('lib/vendors.lua');
local VENDORS = { lib = dofile('lib/vendor.lua'), data = data, scroll = 0, page = 100 };
local left = 0;
local ZONES = { leave = function () left = left + 1; end, sheet = function () end,
                rows = function () return nil; end, send = function () end };
local ui = { style = st, gp_active = false, hot = false };
local env = setmetatable({
    imgui = package.loaded['imgui'], ui = ui, VENDORS = VENDORS, ZONES = ZONES,
    gpn = dofile('lib/gpnav.lua'), mm = dofile('lib/mapmath.lua'),
    POPUP_PAD = 8, POPUP_ROW = 24, UI_MARGIN = 20,
}, { __index = _G });
local chunk;
if (setfenv ~= nil) then
    chunk = assert(loadstring(code));
    setfenv(chunk, env);
else
    chunk = assert(load(code, 'aboard', 't', env));
end
chunk();

local function chart(zid)
    return { ic = { route = { zone = zid } }, dir = 0, dock_y = 60,
             z = { sheets = { { } } }, si = 1 };
end
local function draw()
    calls, chosen, heads = { }, { }, { };
    VENDORS.listed = false;
    VENDORS.aboard(0, 0, 1400, 800, mouse[1], mouse[2]);
end
local function wrote(text)
    for _, c in ipairs(calls) do
        if (c[1] == 'AddText' and c[4] == text) then
            return true;
        end
    end
    return false;
end

-- The San d'Oria-Jeuno airship has nobody aboard: the plate says so, the
-- legend stays down, and the pad has nothing to walk, open or scroll.
assert(data.zones[223] == nil);
local air = chart(223);
ui.zone = air;
draw();
assert(wrote('Vendors aboard') == false and wrote('No vendors aboard'));
-- The one heading over the lot is still drawn, for the plate to hang from.
assert(#heads == 1 and heads[1] == 'Vendors aboard');
assert(VENDORS.listed == false);
ui.gp_active = true;
VENDORS.scroll = 50;
ZONES.seat(1400, 800);
for _, act in ipairs({ 'down', 'a', 'right' }) do
    ZONES.act(act, 1400, 800);
end
assert(VENDORS.sel == nil and VENDORS.gp_i == nil and VENDORS.scroll == 50);
ZONES.act('b', 1400, 800);
assert(left == 1);
ui.gp_active = false;

-- The ship bound for Selbina has two: a row each, with what each sells, and
-- the legend comes up with them.
local ship = chart(220);
ui.zone = ship;
local list = data.zones[220].vendors;
assert(#list == 2);
draw();
assert(wrote('Maera') and wrote('Rajmonda') and wrote('Items') and wrote('Food'));
assert(VENDORS.listed == true);
-- One zone, so the one heading over both.
assert(#heads == 1 and heads[1] == 'Vendors aboard');

-- A click on a row opens its panel and holds the map still; a second shuts it.
local pitch = math.max(24, st.S(st.BODY) + st.S(8));
mouse = { 40, 60 + pitch * 2 + 2 };
clicked = true;
draw();
assert(VENDORS.sel ~= nil and VENDORS.sel.v == list[2] and VENDORS.sel.zid == 220
       and VENDORS.sel.zone == ship and VENDORS.gp_i == 2);
assert(ui.hot);
draw();
assert(VENDORS.sel == nil and VENDORS.gp_i == 2);
clicked = false;

-- The pad: landing lights the first vendor with its panel open, up and down
-- walk and wrap with the panel following, A shuts and reopens it, and left and
-- right scroll it a page, never above the top.
VENDORS.gp_i = nil;
ui.gp_active = true;
ZONES.seat(1400, 800);
assert(VENDORS.gp_i == 1 and VENDORS.sel.v == list[1]);
ZONES.act('down', 1400, 800);
assert(VENDORS.gp_i == 2 and VENDORS.sel.v == list[2]);
ZONES.act('down', 1400, 800);
assert(VENDORS.gp_i == 1 and VENDORS.sel.v == list[1]);
ZONES.act('up', 1400, 800);
assert(VENDORS.gp_i == 2 and VENDORS.sel.v == list[2]);
ZONES.act('a', 1400, 800);
assert(VENDORS.sel == nil and VENDORS.gp_i == 2);
-- Shut, the pad's row is still lit, and a cursor parked on the other row
-- does not light that one too.
mouse = { 40, 60 + pitch + 2 };
draw();
assert(chosen['##ubermap_aboard.2'] == true and chosen['##ubermap_aboard.1'] == false);
assert(wrote('Maera') and #calls > 0);
ZONES.seat(1400, 800);
assert(VENDORS.sel == nil);
ZONES.act('a', 1400, 800);
assert(VENDORS.sel.v == list[2]);
VENDORS.scroll = 0;
ZONES.act('right', 1400, 800);
assert(VENDORS.scroll == 100);
ZONES.act('left', 1400, 800);
ZONES.act('left', 1400, 800);
assert(VENDORS.scroll == 0);
ZONES.act('y', 1400, 800);
ZONES.act('lb', 1400, 800);
assert(VENDORS.sel.v == list[2]);

-- Mid-glide nothing is drawn and no press acts.
ship.dir = 1;
ZONES.act('down', 1400, 800);
assert(VENDORS.gp_i == 2);
draw();
assert(#calls == 0);

-- A ferry is a zone each way with a crew each way: no heading over the lot,
-- but one over each crew with its zone's name, and every vendor written.
ui.gp_active = false;
VENDORS.sel, VENDORS.gp_i = nil, nil;
mouse, clicked = { -100, -100 }, false;
ship.dir = 0;
local ferry = chart({ 220, 221 });
ui.zone = ferry;
local crew = { data.zones[220].vendors[1], data.zones[220].vendors[2],
               data.zones[221].vendors[1], data.zones[221].vendors[2] };
assert(#crew == 4 and data.zones[220].name == 'Ship bound for Selbina'
       and data.zones[221].name == 'Ship bound for Mhaura');
draw();
assert(#heads == 2 and heads[1] == 'Ship bound for Selbina'
       and heads[2] == 'Ship bound for Mhaura');
assert(wrote('Vendors aboard') == false);
for _, v in ipairs(crew) do
    assert(wrote(v.name));
end
assert(VENDORS.listed == true);

-- Rows sit below their headings: with a heading before rows 1 and 3, row i's
-- top is the dock plus a pitch for each row above it and each heading at or
-- above it.  A click inside row 3 opens the first vendor of the second zone,
-- and a second shuts it.
local function top(i)
    return 60 + pitch * (i - 1 + ((i >= 3) and 2 or 1));
end
mouse = { 40, top(3) + 2 };
clicked = true;
draw();
assert(VENDORS.sel ~= nil and VENDORS.sel.v == crew[3] and VENDORS.sel.zid == 221
       and VENDORS.sel.zone == ferry and VENDORS.gp_i == 3);
draw();
assert(VENDORS.sel == nil and VENDORS.gp_i == 3);
-- Row 2 is the last of the first zone, just above the second heading.
mouse = { 40, top(2) + 2 };
draw();
assert(VENDORS.sel.v == crew[2] and VENDORS.sel.zid == 220 and VENDORS.gp_i == 2);
clicked = false;

-- The pad walks all four rows across both zones, wrapping, headings not being
-- rows.
VENDORS.sel, VENDORS.gp_i = nil, nil;
mouse = { -100, -100 };
ui.gp_active = true;
ZONES.seat(1400, 800);
assert(VENDORS.gp_i == 1 and VENDORS.sel.v == crew[1] and VENDORS.sel.zid == 220);
ZONES.act('down', 1400, 800);
ZONES.act('down', 1400, 800);
assert(VENDORS.gp_i == 3 and VENDORS.sel.v == crew[3] and VENDORS.sel.zid == 221);
ZONES.act('down', 1400, 800);
ZONES.act('down', 1400, 800);
assert(VENDORS.gp_i == 1 and VENDORS.sel.v == crew[1] and VENDORS.sel.zid == 220);
ZONES.act('up', 1400, 800);
assert(VENDORS.gp_i == 4 and VENDORS.sel.v == crew[4] and VENDORS.sel.zid == 221);
ui.gp_active = false;

-- Two zones with nobody aboard either way: the one heading and the plate's
-- line, and the pad has nothing to walk.
VENDORS.sel, VENDORS.gp_i = nil, nil;
assert(data.zones[223] == nil and data.zones[224] == nil);
ui.zone = chart({ 223, 224 });
draw();
assert(#heads == 1 and heads[1] == 'Vendors aboard' and wrote('No vendors aboard'));
assert(VENDORS.listed == false);
ui.gp_active = true;
for _, act in ipairs({ 'down', 'up', 'a' }) do
    ZONES.act(act, 1400, 800);
end
assert(VENDORS.sel == nil and VENDORS.gp_i == nil);
ui.gp_active = false;

print('test_aboard: ok');
