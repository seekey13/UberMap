--[[
* UberMap - every warp marker placed from the data, with no game running.
*
* Run from the addon's folder, with any Lua 5.1+ (LuaJIT included):
*     luajit tools/place.lua [--dry] [--only home,guide,...] [--uberwarp dir] [--server dir] [--dll file]
*
* Each row of lib/warps.lua gets the spot its warp is about, read from a file:
*
*   home     Uberwarp's homepoint.xml: the crystal's own spot (posx, posy).
*            'Zone' is Home Point #1, 'Zone2' #2 and so on.
*   guide    Uberwarp's survivalguide.xml: the guide's spot.
*   unity    the server's scripts/globals/unity.lua: where each Unity warp sets
*            the player down, under the menu option unitywarp.xml gives it.
*   abyssea  the server's sql/npc_list.sql: the zone's Cavernous Maw.
*   conflux  Uberwarp's abysseaconflux.xml: where the conflux's warp lands
*            (landx, landy, which are the bits of a float).
*   runic    the server's scripts/globals/teleports.lua: where the Chamber of
*            Passage sets the player down at each staging point.
*
* A spot goes onto the game's own map with the game's map table, which this
* reads out of FFXiMain.dll on disk: the table VanaMaps reads out of the
* running client, rows of 14 bytes (see vanamaps/mapdata.lua).  So u, v are
* exactly what the game would give, and the grid reference is the one <pos>
* names there.  Each row gets 'xy', its 'pos' set to that grid reference, and
* 'map' where the zone map draws the zone as several sheets.
*
* The one thing the files can't say is which of a zone's maps a spot is on
* (the game asks the zone's collision).  The row's own 'map' says, or else the
* zone map's one sheet of that zone, or else the zone's only map; failing
* those, the map the spot lands in the row's grid square on.
*
* Everything above main() reads no files of its own and is checked by
* test/test_place.lua.
--]]

local M = { };

M.TYPES = { 'home', 'guide', 'unity', 'abyssea', 'conflux', 'runic' };

-- A map is 512 of its own units across, with a 32-unit grid starting 16 in.
M.SIZE = 512;

--[[
* Spots the data gets wrong, by type and the data's name for the spot (a Home
* Point's homepoint.xml alias, 'Lower Jeuno2'; else the row's zone): 'from' is
* the wrong spot, 'to' the right one.  Kept here, with the reason, so a run
* doesn't undo them.  A fix is made only while the data still gives 'from'.
* Data that gives 'to' needs none; data that gives anything else leaves the
* row as it is, so the fix gets looked at again.
--]]
M.FIXES = {
    -- The server lands this warp at Z +87.5, on roots the game has no map of.
    -- -87.5 is beside the Survival Guide, in (H-10), the square the row
    -- always named: a sign slip.  Uberwarp refuses this warp, so it hasn't
    -- been taken in game.
    ['unity|Aydeewa Subterrane'] = { from = { x = 9.5, y = 87.5 }, to = { x = 9.5, y = -87.5 } },
    -- Older copies of homepoint.xml (Uberwarp's of October 2025, the one
    -- beside this checkout) put Home Point #2 where no crystal stands.  The
    -- game has it at (18, 54), in (I-5), as newer copies do.
    ['home|Lower Jeuno2'] = { from = { x = -3.3237, y = -12.058 }, to = { x = 18, y = 54 } },
};

-- Whether a spot is at a FIXES entry's 'from' or 'to'.
function M.at(s, p)
    return math.abs(s.x - p.x) < 0.001 and math.abs(s.y - p.y) < 0.001;
end

--[[
* ---------------------------------------------------------------------------
* The game's map table.
* ---------------------------------------------------------------------------
--]]

local function u8(s, i)  return s:byte(i) or 0; end
local function s8(s, i)  local v = u8(s, i); return v >= 128 and v - 256 or v; end
local function s16(s, i) local v = u8(s, i) + u8(s, i + 1) * 256; return v >= 32768 and v - 65536 or v; end

--[[
* The map table out of FFXiMain.dll's bytes: { zones = { [zid] = { floors,
* by_floor } }, rows = n }, floors in the game's own order, or nil and why.
* Each row:  +0 int16 zone  +2 int8 floor  +3 uint8 its place in the list
* +4 uint8 flags, whose low four bits pick the base of the map's file id
* +5 int8 scale (0 ends the table)  +8 int16 the map's file id, from that base
* +10 int16 x offset  +12 int16 y offset.
* The DLL is packed, so the code that points at the table can't be read on
* disk; the table itself is plain data, and starts with West Ronfaure, East
* Ronfaure and La Theine Plateau (zones 100, 101, 102), map 0 each.
--]]
M.FILE_BASE = { [0] = 0x14C0, [1] = 0xD02F, [2] = 0xD417 };
M.FILE_BASE_ELSE = 0x1592;

function M.map_table(bytes)
    local at, init = nil, 1;
    while (true) do
        local i = bytes:find('\100\0\0', init, true);
        if (i == nil) then
            break;
        end
        if (s16(bytes, i + 14) == 101 and u8(bytes, i + 16) == 0
            and s16(bytes, i + 28) == 102 and u8(bytes, i + 30) == 0 and s8(bytes, i + 5) ~= 0) then
            at = i;
            break;
        end
        init = i + 1;
    end
    if (at == nil) then
        return nil, 'no map table in it (West Ronfaure, East Ronfaure and La Theine Plateau not found in a row)';
    end
    local zones, n = { }, 0;
    while (n < 4000) do
        local p = at + n * 14;
        if (p + 13 > #bytes) then
            break;
        end
        local scale = s8(bytes, p + 5);
        if (scale == 0) then
            break;
        end
        local f = { zone = s16(bytes, p), floor = s8(bytes, p + 2), place = u8(bytes, p + 3),
                    scale = math.abs(scale), ox = s16(bytes, p + 10), oy = s16(bytes, p + 12),
                    file = s16(bytes, p + 8) + (M.FILE_BASE[u8(bytes, p + 4) % 16] or M.FILE_BASE_ELSE) };
        local z = zones[f.zone];
        if (z == nil) then
            z = { id = f.zone, floors = { }, by_floor = { } };
            zones[f.zone] = z;
        end
        if (z.by_floor[f.floor] == nil) then
            table.insert(z.floors, f);
            z.by_floor[f.floor] = f;
        end
        n = n + 1;
    end
    for _, z in pairs(zones) do
        table.sort(z.floors, function (a, b) return a.place < b.place; end);
    end
    return { zones = zones, rows = n };
end

-- A spot of the world on a map, in the map's 512 units: x, y the map plane.
function M.to_map(f, x, y)
    local k = f.scale / 5;
    return x * k - f.ox, -(y * k) - f.oy;
end

local function trunc(v) return v >= 0 and math.floor(v) or math.ceil(v); end

-- The grid square the game's <pos> names for a spot, e.g. '(G-10)', or nil
-- off the grid.  The game rounds before taking the offset off.
function M.grid(f, x, y)
    local k   = f.scale / 5;
    local px  = trunc(x * k + 0.5) - f.ox;
    local py  = -trunc(y * k + 0.5) - f.oy;
    local col = math.floor((px - 16) / 32);
    local row = math.floor((py - 16) / 32) + 1;
    if (col < 0 or col > 25 or row < 1 or row > 99) then
        return nil;
    end
    return ('(%s-%d)'):format(string.char(65 + col), row);
end

local function round4(n)
    return math.floor(n * 10000 + 0.5) / 10000;
end

-- A spot on map f: u, v as fractions of the map, and its grid square.
function M.on_map(f, x, y)
    local mx, my = M.to_map(f, x, y);
    return round4(mx / M.SIZE), round4(my / M.SIZE), M.grid(f, x, y);
end

--[[
* ---------------------------------------------------------------------------
* The data files.
* ---------------------------------------------------------------------------
--]]

-- An unsigned 32-bit number read as the float whose bits it is.
function M.float(n)
    n = tonumber(n);
    local sign = (n >= 2 ^ 31) and -1 or 1;
    local e    = math.floor(n / 2 ^ 23) % 256;
    local frac = n % 2 ^ 23;
    if (e == 0) then
        return sign * frac * 2 ^ -149;
    end
    return sign * (1 + frac / 2 ^ 23) * 2 ^ (e - 127);
end

--[[
* An Uberwarp xml, as a list of its entries: { alias, param, bitflag, zone,
* x, y, h, lx, ly }.  x, y are posx, posy, on the map plane (posz is the
* height); lx, ly are landx, landy as floats.  A field the file leaves out is
* nil.
--]]
function M.parse_xml(text)
    local out = { };
    -- An entry commented out is not one Uberwarp reads.
    text = text:gsub('<!%-%-.-%-%->', '');
    for line in text:gmatch('[^\r\n]+') do
        local alias = line:match('<entry[^>]-alias="([^"]*)"');
        if (alias ~= nil) then
            local function num(name) return tonumber(line:match(name .. '="([^"]*)"') or ''); end
            local lx, ly = num('landx'), num('landy');
            table.insert(out, { alias = alias, param = num('param'), bitflag = num('bitflag'), zone = num('zone'),
                                x = num('posx'), y = num('posy'), h = num('posz'),
                                lx = lx and M.float(lx), ly = ly and M.float(ly) });
        end
    end
    return out;
end

-- A name to compare zones by: any case, no '#' ('Riverne - Site #A01').
function M.norm(name)
    return (name:lower():gsub('#', ''):gsub('%s+', ' '));
end

-- A name as the server's constants spell it: 'IFRITS_CAULDRON' and
-- "Ifrit's Cauldron" both come to 'IFRITSCAULDRON'.
function M.const(name)
    return (name:upper():gsub('[^%u%d]', ''));
end

-- The server's scripts/enum/zone.lua, as M.const(name) -> zone id.
function M.parse_zones(text)
    local out = { };
    for name, id in text:gmatch('\n%s*([%u%d_]+)%s*=%s*(%d+)') do
        out[M.const(name)] = tonumber(id);
    end
    return out;
end

--[[
* The server's scripts/globals/unity.lua, as menu option -> where its warp sets
* the player down: { x, y, zone }, x, y on the map plane (the file's order is
* x, the height, then the plane's other axis) and 'zone' the xi.zone name.
* Read from the warp block only.
--]]
function M.parse_unity(text)
    local block = text:match('%-%- Unity Warp(.-)\n%s*},') or '';
    local out = { };
    for line in block:gmatch('[^\r\n]+') do
        local p, x, _, y, zone = line:match('%[%s*(%d+)%]%s*=%s*{%s*(%-?[%d.]+),%s*(%-?[%d.]+),%s*(%-?[%d.]+),%s*%d+,%s*xi%.zone%.([%w_]+)');
        if (p ~= nil) then
            out[tonumber(p)] = { x = tonumber(x), y = tonumber(y), zone = zone };
        end
    end
    return out;
end

-- The server's scripts/globals/teleports.lua, as teleport name -> { x, y,
-- zid }: '[ids.NYZUL_SP] = { x, height, y, rot, zone }'.
function M.parse_teleports(text)
    local out = { };
    for name, x, y, zid in text:gmatch('%[ids%.([%w_]+)%]%s*=%s*{%s*(%-?[%d.]+),%s*%-?[%d.]+,%s*(%-?[%d.]+),%s*%d+,%s*(%d+)%s*}') do
        out[name] = { x = tonumber(x), y = tonumber(y), zid = tonumber(zid) };
    end
    return out;
end

--[[
* The NPCs of the server's sql/npc_list.sql named 'name' (as the server spells
* it, 'Cavernous_Maw'): { zid, x, y } each.  An NPC's id holds its zone
* (0x01000000 + zone * 4096 + its index); the file's order is x, the height,
* then the plane's other axis.
--]]
function M.parse_npcs(text, name)
    local out = { };
    local pat = "VALUES %((%d+),'" .. name:gsub('%p', '%%%0') .. "','[^']*',%-?[%d.]+,(%-?[%d.]+),%-?[%d.]+,(%-?[%d.]+),";
    for id, x, y in text:gmatch(pat) do
        table.insert(out, { zid = math.floor(tonumber(id) / 4096) % 4096, x = tonumber(x), y = tonumber(y) });
    end
    return out;
end

--[[
* ---------------------------------------------------------------------------
* Each row's spot.
* ---------------------------------------------------------------------------
--]]

-- The number at the end of a label: 'Home Point #3 (M)' and 'Conflux #3' are 3.
local function number(label)
    return tonumber((label or ''):match('#(%d+)') or '');
end

-- An xml's entries by M.norm(alias), the first of each alias.
local function by_alias(entries)
    local out = { };
    for _, e in ipairs(entries or { }) do
        local k = M.norm(e.alias);
        if (out[k] == nil) then
            out[k] = e;
        end
    end
    return out;
end

--[[
* Where row 'row' of point 'key' goes: { zid, x, y } (x, y on the map plane),
* or nil and why.  'd' holds the data the row's type reads: d.xml[type] (the
* parsed xml: homepoint, survivalguide, unitywarp, abysseaconflux), d.unity,
* d.teleports, d.zones and d.maws (the server's).
--]]
function M.spot(row, key, d)
    local alias = row.zone or key;
    local t = row.type;
    if (t == 'home') then
        local n = number(row.label);
        if (n == nil) then
            return nil, 'the label names no Home Point number';
        end
        local e = by_alias(d.xml.home)[M.norm(alias .. (n > 1 and n or ''))];
        if (e == nil or e.x == nil) then
            return nil, ('homepoint.xml has no %q'):format(alias .. (n > 1 and n or ''));
        end
        if (e.x == 0 and e.y == 0 and e.h == 0) then
            return nil, ('homepoint.xml has %q at 0, 0, 0: no place for it'):format(e.alias);
        end
        return { zid = e.zone, x = e.x, y = e.y, name = e.alias };
    elseif (t == 'guide') then
        local e = by_alias(d.xml.guide)[M.norm(alias)];
        if (e == nil or e.x == nil) then
            return nil, ('survivalguide.xml has no %q'):format(alias);
        end
        if (e.x == 0 and e.y == 0 and e.h == 0) then
            return nil, ('survivalguide.xml has %q at 0, 0, 0: no place for it'):format(e.alias);
        end
        return { zid = e.zone, x = e.x, y = e.y };
    elseif (t == 'unity') then
        local e = by_alias(d.xml.unity)[M.norm(alias)];
        if (e == nil) then
            return nil, ('unitywarp.xml has no %q'):format(alias);
        end
        if (e.param == nil) then
            return nil, ('unitywarp.xml gives %q no menu option'):format(e.alias);
        end
        local s = (d.unity or { })[e.param];
        if (s == nil) then
            return nil, ('the server\'s unity.lua has no warp under option %d'):format(e.param);
        end
        if (M.const(s.zone) ~= M.const(alias)) then
            return nil, ('option %d of the server\'s unity.lua lands in %s'):format(e.param, s.zone);
        end
        return { zid = d.zones[M.const(s.zone)], x = s.x, y = s.y };
    elseif (t == 'abyssea') then
        local zid = d.zones[M.const(alias)];
        local found = { };
        for _, m in ipairs(d.maws or { }) do
            if (m.zid == zid) then
                table.insert(found, m);
            end
        end
        if (#found ~= 1) then
            return nil, ('npc_list has %d Cavernous Maws in %s'):format(#found, alias);
        end
        return { zid = zid, x = found[1].x, y = found[1].y };
    elseif (t == 'conflux') then
        local n = number(row.label);
        for _, e in ipairs(d.xml.conflux or { }) do
            if (e.zone == row.zid and tonumber(e.alias) == n and e.lx ~= nil) then
                return { zid = e.zone, x = e.lx, y = e.ly };
            end
        end
        return nil, ('abysseaconflux.xml has no conflux %s in zone %s'):format(tostring(n), tostring(row.zid));
    elseif (t == 'runic') then
        local name = (alias:match('^(%a+)') or ''):upper() .. '_SP';
        local s = (d.teleports or { })[name];
        if (s == nil) then
            return nil, ('the server\'s teleports.lua has no %s'):format(name);
        end
        return { zid = s.zid, x = s.x, y = s.y };
    end
    return nil, 'no data for a row of type ' .. tostring(t);
end

--[[
* ---------------------------------------------------------------------------
* Which map, and what to write.
* ---------------------------------------------------------------------------
--]]

-- How far, as a fraction of the map, a spot can be from a row's marker and
-- still be taken to be on the marker's map when its grid square differs (a
-- spot on a grid line: Halvung's guide).
M.NEAR = 0.02;

--[[
* Which of the game's maps of zone 'zone' (a map_table zone) spot 's' of
* 'row' is on: the only one; the row's own 'map'; the zone map's one sheet of
* that zone; or else, of the sheets (or all the maps where the zone map has
* none of them), the one that puts the spot in the row's own grid square, the
* nearest to the row's marker if several do, or failing that the one nearest
* the marker, within M.NEAR.  Returns the floor, or nil and why.
--]]
function M.floor_for(row, s, zone, entry, zg, grid)
    if (#zone.floors == 1) then
        return zone.floors[1];
    end
    if (row.map ~= nil and zone.by_floor[row.map] ~= nil) then
        return zone.by_floor[row.map];
    end
    local sheets = { };
    for _, sh in ipairs(entry and zg.sheets(entry, grid) or { }) do
        if (sh.zone == s.zid and zone.by_floor[sh.map] ~= nil) then
            table.insert(sheets, zone.by_floor[sh.map]);
        end
    end
    if (#sheets == 1) then
        return sheets[1];
    end
    local pool = (#sheets > 1) and sheets or zone.floors;
    local in_sq, in_d, n, near, near_d = nil, nil, 0, nil, nil;
    for _, f in ipairs(pool) do
        local u, v, g = M.on_map(f, s.x, s.y);
        if (g ~= nil and u >= 0 and u <= 1 and v >= 0 and v <= 1) then
            local dist = row.xy and math.sqrt((row.xy[1] - u) ^ 2 + (row.xy[2] - v) ^ 2) or 0;
            if (g == row.pos) then
                n = n + 1;
                if (in_sq == nil or dist < in_d) then
                    in_sq, in_d = f, dist;
                end
            end
            if (row.xy ~= nil and (near == nil or dist < near_d)) then
                near, near_d = f, dist;
            end
        end
    end
    if (in_sq ~= nil and (n == 1 or row.xy ~= nil)) then
        return in_sq;
    end
    if (in_sq == nil and near ~= nil and near_d <= M.NEAR) then
        return near;
    end
    return nil, ('it can\'t tell which of the zone\'s %d maps the spot is on'):format(#zone.floors);
end

--[[
* What to write to a row whose spot is on the game's map 'floor' of zone
* 'zid'.  'map' follows the editor's rule: the floor where the row's zone map
* draws the zone as several sheets, left off where it draws one, and as it was
* where the point has no zone map at all.  A spot on no sheet of the zone map
* is not written, since its marker would sit on the wrong art:
* { write = false, note = why }.
*
* 'floors' is the set of the game's own map numbers for the zone.  A zone map
* of one sheet whose number is not among them (Dangruf Wadi's art is 191_0, the
* game's maps there are 1 and 14) numbers its art its own way, so the two can't
* be compared, and its one sheet is taken to be the map the spot is on.
--]]
function M.decide(row, zid, floor, zonemaps, zg, floors)
    local entry = zonemaps.zones[row.key];
    if (entry == nil) then
        return { write = true, map = row.map, note = 'no zone map' };
    end
    local sheets = zg.sheets(entry, zonemaps.grid);
    local zone   = row.zid or entry.id;
    if (zone ~= zid) then
        return { write = false,
                 note  = ('its zone map is of zone %d, the spot is in %d'):format(zone, zid) };
    end
    local n = zg.zone_sheets(sheets, zone);
    if (n == 0) then
        return { write = true, map = row.map };
    end
    for _, s in ipairs(sheets) do
        if (s.zone == zone and s.map == floor) then
            return { write = true, map = (n > 1) and floor or nil };
        end
    end
    if (n == 1 and floors ~= nil) then
        for _, s in ipairs(sheets) do
            if (s.zone == zone and not floors[s.map]) then
                return { write = true, map = nil,
                         note = ('its one sheet is map %d, a number the game has no map by'):format(s.map) };
            end
        end
    end
    return { write = false,
             note  = ('it is on map %s, which its zone map has no sheet for'):format(tostring(floor)) };
end

--[[
* Every row of 'warps' whose type is in 'types' (a set), placed: { type, key,
* label, row, u, v, grid, map, moved, write, note }.  A row hung off several
* keys (Windurst Waters' halves) is placed once.  'd' is the data M.spot
* reads, plus d.maps (M.map_table's) and d.zonemaps, d.zg (lib/zonemaps.lua,
* lib/zonegrid.lua).
--]]
function M.place(warps, types, d)
    local keys = { };
    for key in pairs(warps) do
        table.insert(keys, key);
    end
    table.sort(keys);
    local out, seen = { }, { };
    for _, key in ipairs(keys) do
        for _, row in ipairs(warps[key]) do
            if (types[row.type] and not seen[row]) then
                seen[row] = true;
                local r = { type = row.type, key = key, label = row.label, row = row, write = false };
                table.insert(out, r);
                local s, why = M.spot(row, key, d);
                local fix = s and M.FIXES[row.type .. '|' .. (s.name or row.zone or key)];
                if (fix ~= nil) then
                    if (M.at(s, fix.from)) then
                        s.x, s.y, r.fixed = fix.to.x, fix.to.y, true;
                    elseif (not M.at(s, fix.to)) then
                        s, why = nil, ('the data has it at %.4f, %.4f, which M.FIXES doesn\'t expect: '
                                       .. 'check the fix'):format(s.x, s.y);
                    end
                end
                local zone = s and d.maps.zones[s.zid];
                if (s == nil) then
                    r.note = why;
                elseif (zone == nil) then
                    r.note = ('the game has no map of zone %s'):format(tostring(s.zid));
                else
                    local entry = d.zonemaps.zones[key];
                    local probe = { map = row.map, pos = row.pos, xy = row.xy };
                    local f, fwhy = M.floor_for(probe, s, zone, entry, d.zg, d.zonemaps.grid);
                    if (f == nil) then
                        r.note = fwhy;
                    else
                        r.u, r.v, r.grid = M.on_map(f, s.x, s.y);
                        if (r.grid == nil or r.u < 0 or r.u > 1 or r.v < 0 or r.v > 1) then
                            r.note = ('the spot is off map %d, at %.4f, %.4f'):format(f.floor, r.u, r.v);
                        else
                            local floors = { };
                            for _, fl in ipairs(zone.floors) do
                                floors[fl.floor] = true;
                            end
                            local w = M.decide({ key = key, map = row.map, zid = row.zid }, s.zid, f.floor,
                                               d.zonemaps, d.zg, floors);
                            r.write, r.map = w.write, w.map;
                            if (not w.write) then
                                r.note = w.note;
                            end
                            r.moved = row.xy and round4(math.sqrt((row.xy[1] - r.u) ^ 2 + (row.xy[2] - r.v) ^ 2)) or nil;
                        end
                    end
                end
            end
        end
    end
    return out;
end

-- Whether placing r changes its row: a new spot, grid reference or map.
function M.changes(r)
    local row = r.row;
    return r.write and (row.xy == nil or row.xy[1] ~= r.u or row.xy[2] ~= r.v
                        or row.pos ~= r.grid or row.map ~= r.map);
end

--[[
* ---------------------------------------------------------------------------
* The run.
* ---------------------------------------------------------------------------
--]]

local function read(path)
    local f = io.open(path, 'rb');
    if (f == nil) then
        return nil;
    end
    local text = f:read('*a');
    f:close();
    return text;
end

-- The first of 'paths' that holds 'file' (or is a file, with none).
local function first(paths, file)
    for _, p in ipairs(paths) do
        local f = io.open(p .. (file or ''), 'rb');
        if (f ~= nil) then
            f:close();
            return p;
        end
    end
    return nil;
end

local function main(argv)
    local root = (argv[0]:match('^(.*)[/\\][^/\\]*$') or '.') .. '/..';
    local opt  = { types = { } };
    local i = 1;
    while (i <= #argv) do
        local a = argv[i];
        if (a == '--dry') then
            opt.dry = true;
        elseif (a == '--only' or a == '--uberwarp' or a == '--server' or a == '--dll') then
            opt[a:sub(3)] = assert(argv[i + 1], a .. ' needs a value');
            i = i + 1;
        else
            error('unknown option ' .. a .. '\nusage: luajit tools/place.lua [--dry] [--only '
                  .. table.concat(M.TYPES, ',') .. '] [--uberwarp dir] [--server dir] [--dll file]');
        end
        i = i + 1;
    end
    local known = { };
    for _, t in ipairs(M.TYPES) do
        known[t] = true;
    end
    for t in (opt.only or table.concat(M.TYPES, ',')):gmatch('[^,%s]+') do
        if (not known[t]) then
            error(('--only: no type %q (the types are %s)'):format(t, table.concat(M.TYPES, ',')));
        end
        opt.types[t] = true;
    end

    local dll = opt.dll or first({ root .. '/../../../../Game/FINAL FANTASY XI/FFXiMain.dll',
                                   'C:/Program Files (x86)/PlayOnline/SquareEnix/FINAL FANTASY XI/FFXiMain.dll' });
    local uw  = opt.uberwarp or first({ 'G:/VanaCore/resources/ashitahelper/uberwarp',
                                        root .. '/../../../resources/ashitahelper/uberwarp' }, '/homepoint.xml');
    local srv = opt.server or root .. '/../../../../../catseyexi';
    assert(dll ~= nil, 'no FFXiMain.dll found: name it with --dll');
    assert(uw ~= nil, 'no Uberwarp xml folder found: name it with --uberwarp');

    local maps = assert(M.map_table(assert(read(dll), 'cannot read ' .. dll)));
    local function xml(name)
        local text = read(uw .. '/' .. name);
        return text and M.parse_xml(text) or nil;
    end
    local function server(path)
        local text = read(srv .. '/' .. path);
        if (text == nil) then
            print(('  (no %s/%s: rows that need it are left as they are)'):format(srv, path));
        end
        return text or '';
    end
    print(('map table: %d maps of %d zones, from %s'):format(maps.rows, (function ()
        local n = 0; for _ in pairs(maps.zones) do n = n + 1; end return n; end)(), dll));
    print(('uberwarp:  %s'):format(uw));
    print(('server:    %s'):format(srv));
    local d = {
        xml       = { home = xml('homepoint.xml'), guide = xml('survivalguide.xml'),
                      unity = xml('unitywarp.xml'), conflux = xml('abysseaconflux.xml') },
        zones     = M.parse_zones(server('scripts/enum/zone.lua')),
        unity     = M.parse_unity(server('scripts/globals/unity.lua')),
        teleports = M.parse_teleports(server('scripts/globals/teleports.lua')),
        maws      = M.parse_npcs(server('sql/npc_list.sql'), 'Cavernous_Maw'),
        maps      = maps,
        zonemaps  = dofile(root .. '/lib/zonemaps.lua'),
        zg        = dofile(root .. '/lib/zonegrid.lua'),
    };

    local path = root .. '/lib/warps.lua';
    local src  = assert(read(path), 'cannot read ' .. path);
    local placed = M.place(dofile(path), opt.types, d);
    local count, changed, left = { }, 0, { };
    print('');
    for _, r in ipairs(placed) do
        count[r.type] = count[r.type] or { rows = 0, placed = 0 };
        count[r.type].rows = count[r.type].rows + 1;
        if (r.write) then
            local ok = true;
            if (M.changes(r)) then
                local out, why = d.zg.patch_row(src, r.key, { type = r.type, label = r.label },
                                                r.map, { r.u, r.v }, r.grid);
                if (out == nil) then
                    ok, r.note = false, why;
                    table.insert(left, r);
                else
                    src, changed = out, changed + 1;
                    local was = r.row.pos or '-';
                    print(('%-8s %-24s %-27s %-7s%s %.4f, %.4f%s  %s%s'):format(r.type, r.key, r.label,
                          was, was ~= r.grid and ('-> ' .. r.grid) or '', r.u, r.v,
                          r.map and (' map ' .. r.map) or '', r.moved and ('moved ' .. r.moved) or 'new',
                          r.fixed and '  (fixed spot, see M.FIXES)' or ''));
                end
            end
            if (ok) then
                count[r.type].placed = count[r.type].placed + 1;
            end
        else
            table.insert(left, r);
        end
    end
    if (#left > 0) then
        print('\nleft as they are:');
        for _, r in ipairs(left) do
            print(('%-8s %-24s %-27s %s'):format(r.type, r.key, r.label, r.note or '?'));
        end
    end
    print('');
    for _, t in ipairs(M.TYPES) do
        if (count[t] ~= nil) then
            print(('%-8s %d of %d rows placed'):format(t, count[t].placed, count[t].rows));
        end
    end
    if (opt.dry) then
        print(('%d rows would change (--dry: nothing written)'):format(changed));
    elseif (changed > 0) then
        local f = assert(io.open(path, 'wb'), 'cannot write ' .. path);
        f:write(src);
        f:close();
        print(('%d rows changed in lib/warps.lua'):format(changed));
    else
        print('lib/warps.lua already matches the data');
    end
end

-- Run as a script, not loaded by another (test/test_place.lua is one).
if (arg ~= nil and arg[0] ~= nil and (arg[0]:match('^place%.lua$') or arg[0]:match('[/\\]place%.lua$'))) then
    main(arg);
end

return M;
