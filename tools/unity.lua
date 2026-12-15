--[[
* UberMap - the Unity Concord markers, placed by taking every Unity warp.
*
* tools/unity.mjs loads this into VanaCore's MCP Lua state and drives it one
* warp at a time; nothing in the addon requires it.  Each warp is taken from a
* Unity Concord the way the map's own row takes it, with /uw uc: Uberwarp
* answers the Concord's menu, the server takes 100 accolades and sets the
* player down at the spot its unity.lua names for the zone (its setPos).  That
* spot, carried onto the game's own map the way tools/guides.lua carries a
* guide's landing, is where the zone's Unity marker goes.  Nothing stands at
* the landing to go on from, so the runner puts the player back beside the
* Concord with !pos after each one.
*
* parse_xml(), zone_id(), plan() and concord() read no game and are checked by
* test/test_unity.lua.
--]]

local M = { };

-- How far from the Concord, in yalms, a warp can be asked for: the reach of
-- an NPC's talk, the same as a Survival Guide's.
M.NEAR = 6;

-- Accolades a warp: the server's unity.lua, delCurrency('unity_accolades', 100).
M.COST = 100;

--[[
* The Unity Concord NPCs, by name, with the zone each stands in: the NPCs the
* server's scripts hand to xi.unity.onTrigger.  Windurst Woods has two.
--]]
M.CONCORDS = {
    ['Urbiolaine']       = 230, -- Southern San d'Oria
    ['Igsli']            = 235, -- Bastok Markets
    ['Teldro-Kesdrodo']  = 241, -- Windurst Woods
    ['Yonolala']         = 241, -- Windurst Woods
    ['Nunaarl Bthtrogg'] = 256, -- Western Adoulin
};

--[[
* Uberwarp's unitywarp.xml, as alias -> { param, bitflag, n }: the menu option
* the first entry of that alias answers with, the bit of the Concord's menu
* Uberwarp reads it as unlocked by (nil: none, it is always offered), and how
* many entries carry the alias.  Five destinations are listed twice (the
* Concord's menu has them on two pages, and the server lands both on the same
* spot); /uw takes the first.
--]]
function M.parse_xml(text)
    local out = { };
    for line in text:gmatch('[^\r\n]+') do
        local alias = line:match('alias="([^"]*)"');
        local param = tonumber(line:match('param="(%d+)"') or '');
        if (alias ~= nil and param ~= nil) then
            if (out[alias] == nil) then
                out[alias] = { param = param, bitflag = tonumber(line:match('bitflag="(%d+)"') or ''), n = 0 };
            end
            out[alias].n = out[alias].n + 1;
        end
    end
    return out;
end

--[[
* The server's scripts/globals/unity.lua, as menu option -> the spot its warp
* sets the player down: { x, y, z, zone }, x, y on the map plane and z the
* height (the client's order; the file's is x, height, then the plane's other
* axis), and 'zone' the xi.zone name.  Read from the warp block only, one
* entry a line.  Every warp taken in game has landed on its spot to well
* under a hundredth of a yalm, so a GM's !pos there stands in for a warp that
* can't be taken.
--]]
function M.parse_server(text)
    local block = text:match('%-%- Unity Warp(.-)\n%s*},') or '';
    local out = { };
    for line in block:gmatch('[^\r\n]+') do
        local p, x, h, y, zone = line:match('%[%s*(%d+)%]%s*=%s*{%s*(%-?[%d.]+),%s*(%-?[%d.]+),%s*(%-?[%d.]+),%s*%d+,%s*xi%.zone%.([%w_]+)');
        if (p ~= nil) then
            out[tonumber(p)] = { x = tonumber(x), y = tonumber(y), z = tonumber(h), zone = zone };
        end
    end
    return out;
end

-- Whether the server's xi.zone name for a spot is the zone 'alias' names:
-- 'IFRITS_CAULDRON' is "Ifrit's Cauldron".
function M.same_zone(const, alias)
    local function norm(s) return (s:upper():gsub('[^%u%d]', '')); end
    return norm(const) == norm(alias);
end

--[[
* The game's id for the zone 'name', by 'find' (vana.gamedata.find('zones', _)
* in game): as written, or else with its apostrophes taken out, since the
* game's own names have none ('Ifrits Cauldron', 'The Sanctuary of ZiTah').
--]]
function M.zone_id(find, name)
    local id = find(name);
    if (id == nil and name:find('\'')) then
        id = find((name:gsub('\'', '')));
    end
    return id;
end

--[[
* The destinations to warp to, one per alias: every Unity row of 'warps' under
* the alias its /uw carries, the row's own 'zone' or else its key.  Each
* carries its zone ('zone_of' gives it from the alias), whether Uberwarp's xml
* lists it, and the key item lib/unlocks.lua's UNITY_KEYS gates it on, if any.
* In name order: every warp starts from a Concord in a city, so where the
* player stands doesn't change which can be taken.
--]]
function M.plan(warps, aliases, zone_of, keys)
    local by, list = { }, { };
    for key, rows in pairs(warps) do
        for _, row in ipairs(rows) do
            if (row.type == 'unity') then
                local alias = row.zone or key;
                local d = by[alias];
                if (d == nil) then
                    local x = aliases[alias];
                    d = { alias = alias, zid = zone_of(alias), param = x and x.param,
                          bitflag = x and x.bitflag, listed = x ~= nil, ki = keys[alias], rows = { } };
                    by[alias] = d;
                    table.insert(list, d);
                end
                table.insert(d.rows, { key = key, label = row.label, pos = row.pos,
                                       map = row.map, xy = row.xy, zid = row.zid });
            end
        end
    end
    table.sort(list, function (a, b) return a.alias < b.alias; end);
    for i, d in ipairs(list) do
        d.i = i;
        table.sort(d.rows, function (a, b) return a.key < b.key; end);
    end
    return list;
end

--[[
* The nearest Unity Concord among 'entities' (tables as vana.game.entity gives
* them) that stands in zone 'zid', and how far it is on the map plane from
* 'me': { name, d, x, y, z }, or nil.  An NPC's server id holds its zone
* (0x01000000 + zone * 4096 + its index), so one the client still holds from
* the zone before isn't taken for this zone's; one with no position yet isn't
* taken either.
--]]
function M.concord(entities, zid, me)
    local best;
    for _, e in ipairs(entities) do
        if (e.name ~= nil and M.CONCORDS[e.name] == zid and e.id ~= nil
            and math.floor(e.id / 4096) % 4096 == zid
            and not (e.x == 0 and e.y == 0 and e.z == 0)) then
            local d = math.sqrt((e.x - me.x) ^ 2 + (e.y - me.y) ^ 2);
            if (best == nil or d < best.d) then
                best = { name = e.name, d = d, x = e.x, y = e.y, z = e.z };
            end
        end
    end
    return best;
end

-- Whether bit n of 'bits' (a string of the game's bits, as vana.game.key_items
-- gives them) is set.  Arithmetic rather than a bit library, so the plain Lua
-- the tests run under has it too.
function M.has_bit(bits, n)
    local byte = (bits or ''):byte(math.floor(n / 8) + 1);
    return byte ~= nil and math.floor(byte / 2 ^ (n % 8)) % 2 == 1;
end

--[[
* ---------------------------------------------------------------------------
* In the game.
* ---------------------------------------------------------------------------
--]]

local function read(path)
    local f = assert(io.open(path, 'rb'), 'cannot read ' .. path);
    local text = f:read('*a');
    f:close();
    return text;
end

local function round4(n)
    return math.floor(n * 10000 + 0.5) / 10000;
end

--[[
* Loads the data and the game's map table.  'o' holds the paths: root (this
* addon's folder), mapdata (VanaMaps' mapdata.lua), xml (Uberwarp's
* unitywarp.xml) and, for --pos, server (the server's scripts/globals/
* unity.lua), with forward slashes.  Returns the plan and the state; with
* 'server', each destination carries the spot its warp lands on, if the
* server has one under that menu option and zone.
--]]
function M.init(o)
    M.root   = o.root;
    M.zg     = dofile(o.root .. '/lib/zonegrid.lua');
    M.zm     = dofile(o.root .. '/lib/zonemaps.lua');
    M.guides = dofile(o.root .. '/tools/guides.lua');
    M.md     = dofile(o.mapdata);
    local ok, why = M.md.load();
    if (not ok) then
        error('the game map table: ' .. tostring(why));
    end
    local unlocks = dofile(o.root .. '/lib/unlocks.lua');
    local find = function (name) return vana.gamedata.find('zones', name); end
    M.list = M.plan(dofile(o.root .. '/lib/warps.lua'), M.parse_xml(read(o.xml)),
                    function (alias) return M.zone_id(find, alias); end, unlocks.UNITY_KEYS);
    local spots = (o.server ~= nil) and M.parse_server(read(o.server)) or { };
    -- The four the map turns down without their key item: whether it's carried.
    local bits = vana.game.key_items();
    local out = { };
    for i, d in ipairs(M.list) do
        local s = (d.param ~= nil) and spots[d.param] or nil;
        out[i] = { i = i, alias = d.alias, zid = d.zid or -1, rows = #d.rows, listed = d.listed,
                   bitflag = d.bitflag or -1, key = d.ki and d.ki.name, key_id = d.ki and d.ki.id,
                   carried = (d.ki == nil) or (bits ~= nil and M.has_bit(bits, d.ki.id)),
                   spot = (s ~= nil and M.same_zone(s.zone, d.alias)) and s or nil };
    end
    local st = M.state();
    st.list = out;
    return st;
end

-- The nearest Unity Concord of the zone the player is in, or nil.
function M.near_concord()
    local id, zid = vana.game.self();
    local me = (id ~= nil) and vana.game.entity_by_id(id) or nil;
    if (me == nil) then
        return nil;
    end
    local all = { };
    for name in pairs(M.CONCORDS) do
        local e = vana.game.entity_by_name(name);
        if (e ~= nil) then
            table.insert(all, e);
        end
    end
    return M.concord(all, zid, me);
end

--[[
* Where the player is, for the runner's polls: the zone (-1 between zones),
* whether a zone is still loading, the position (x, y the map plane, z the
* height), how far the zone's Concord is (-1: none in the zone), and the
* character's Unity (0 before joining one) and accolades, as the server last
* sent them.
--]]
function M.state()
    local id, zone = vana.game.self();
    local me = (id ~= nil) and vana.game.entity_by_id(id) or nil;
    local c  = M.near_concord();
    local u  = vana.game.player().unity or { };
    return {
        zone      = (me ~= nil) and zone or -1,
        loading   = vana.game.zoning() or vana.game.loading() ~= nil,
        x         = me and me.x or 0,
        y         = me and me.y or 0,
        z         = me and me.z or 0,
        concord   = c and c.d or -1,
        npc       = c and c.name or '',
        unity     = u.faction or 0,
        accolades = u.points or 0,
    };
end

--[[
* The landing, measured for destination i and decided for each of its rows:
* the zone, the position, the game's map and the u, v on it, the grid square as
* <pos> would name it, and per row what save() will write.  A 'fail' says why
* nothing of it can be written.
--]]
function M.measure(i)
    local d  = M.list[i];
    local md = M.md;
    local id, zid = vana.game.self();
    local me = vana.game.entity_by_id(id);
    local x, y, z = me.x, me.y, me.z;
    local r = { alias = d.alias, zid = zid, x = x, y = y, z = z };
    d.result = r;
    if (zid ~= d.zid) then
        r.fail = ('landed in zone %d, not %s'):format(zid, tostring(d.zid));
        return r;
    end
    local zone = md.zone(zid);
    if (zone == nil) then
        r.fail = ('the game has no map of zone %d'):format(zid);
        return r;
    end
    -- One map is the answer whatever the collision says; more, and it has to.
    local floor = md.floor_at(x, y, z);
    if (#zone.floors == 1) then
        floor = zone.floors[1].floor;
    end
    local f = (floor ~= nil) and zone.by_floor[floor] or nil;
    r.floor, r.floors = floor or -1, #zone.floors;
    -- The server's Aydeewa Subterrane spot is up on the roots, where the
    -- collision says map 0 and the game says 'There is no map for this area.'
    if (f == nil and floor ~= nil) then
        r.fail = ('the game has no map of where it lands (map %d, not one of the zone\'s %d)')
                 :format(floor, #zone.floors);
        return r;
    elseif (f == nil) then
        r.fail = ('the game cannot say which of the zone\'s %d maps this is'):format(#zone.floors);
        return r;
    end
    local mx, my = md.to_map(f, x, y);
    r.u, r.v = round4(mx / md.SIZE), round4(my / md.SIZE);
    if (r.u < 0 or r.u > 1 or r.v < 0 or r.v > 1) then
        r.fail = ('landed off the map, at %.4f, %.4f'):format(r.u, r.v);
        return r;
    end
    r.grid = '(' .. md.grid(f, x, y) .. ')';
    r.rows = { };
    local floors = { };
    for _, fl in ipairs(zone.floors) do
        floors[fl.floor] = true;
    end
    for _, row in ipairs(d.rows) do
        local w = M.guides.decide(row, zid, floor, M.zm, M.zg, floors);
        w.key, w.label, w.pos, w.map_was = row.key, row.label, row.pos or '', row.map or -1;
        w.pos_ok = (row.pos == nil) or (row.pos == r.grid);
        w.moved  = row.xy and round4(math.sqrt((row.xy[1] - r.u) ^ 2 + (row.xy[2] - r.v) ^ 2)) or -1;
        table.insert(r.rows, w);
    end
    return r;
end

--[[
* Writes destination i's measured u, v to its rows in lib/warps.lua, one line
* each, through zonegrid.patch_row: the file is read afresh, so an edit made
* while the run goes is kept.  Returns how many rows were written.
--]]
function M.save(i)
    local r = M.list[i].result;
    if (r == nil or r.fail ~= nil) then
        return 0;
    end
    local path = M.root .. '/lib/warps.lua';
    local src  = read(path);
    local n    = 0;
    for _, w in ipairs(r.rows) do
        if (w.write) then
            local out, err = M.zg.patch_row(src, w.key, { type = 'unity', label = w.label },
                                            w.map, { r.u, r.v });
            if (out == nil) then
                w.write, w.note = false, err;
            else
                src, n = out, n + 1;
            end
        end
    end
    if (n > 0) then
        local f = assert(io.open(path, 'wb'), 'cannot write ' .. path);
        f:write(src);
        f:close();
    end
    r.written = n;
    return n;
end

return M;
