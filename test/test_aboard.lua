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

local src = assert(io.open('ubermap.lua', 'rb')):read('*a'):gsub('\r', '');
local function cut(from, to)
    local i0 = assert(src:find(from, 1, true), from);
    local i1 = assert(src:find(to, i0, true), to);
    return src:sub(i0, i1 - 1);
end
local code = cut('-- The vendors aboard a route whose chart is up', '\n--[[\n* The legend:')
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
    calls, chosen = { }, { };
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

print('test_aboard: ok');
