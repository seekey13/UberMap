--[[
* UberMap - the Survival Guide markers, placed by taking every guide's warp.
*
* tools/guides.mjs loads this into VanaCore's MCP Lua state and drives it one
* warp at a time; nothing in the addon requires it.  At each landing the player
* stands exactly where the server's teleport put them (its setPos), and that
* spot carried onto the game's own map is where the guide's marker goes.
*
* The carrying is the game's: its map table, which VanaMaps' mapdata.lua reads
* out of the running client, gives the map unit a position lands on, and the
* zone's collision gives which of the zone's maps it is.  A map is 512 units
* with its grid 16 in and 32 to a square, the same frame lib/zonegrid.lua's
* u, v are fractions of, so u, v are those units over 512.
*
* plan() and decide() read no game and are checked by test/test_guides.lua.
--]]

local M = { };

-- The server sends nobody whose guide is further off than this, in yalms:
-- survival_guide.lua's player:checkDistance(npc) <= 6.
M.NEAR = 6;

--[[
* Uberwarp's survivalguide.xml, as alias -> zone id: the zone each /uw sg
* destination is in, so a landing can be checked against it.
--]]
function M.parse_xml(text)
    local out = { };
    for line in text:gmatch('[^\r\n]+') do
        local alias = line:match('alias="([^"]*)"');
        local zone  = tonumber(line:match('zone="(%d+)"') or '');
        if (alias ~= nil and zone ~= nil) then
            out[alias] = zone;
        end
    end
    return out;
end

--[[
* The guides to warp to, one per destination: every guide row of 'warps' under
* the alias its /uw carries, the row's own 'zone' or else its key.  Lower
* Delkfutt's Tower is two rows (its own point and the Delkfutt Tower one) and
* one warp.  In name order, with the zone 'here' last: the server sends nobody
* to the zone they stand in, so that one is reached at the end of the round.
--]]
function M.plan(warps, zones, here)
    local by, list = { }, { };
    for key, rows in pairs(warps) do
        for _, row in ipairs(rows) do
            if (row.type == 'guide') then
                local alias = row.zone or key;
                local d = by[alias];
                if (d == nil) then
                    d = { alias = alias, zid = zones[alias], rows = { } };
                    by[alias] = d;
                    table.insert(list, d);
                end
                table.insert(d.rows, { key = key, label = row.label, pos = row.pos,
                                       map = row.map, xy = row.xy, zid = row.zid });
            end
        end
    end
    table.sort(list, function (a, b)
        if ((a.zid == here) ~= (b.zid == here)) then
            return b.zid == here;
        end
        return a.alias < b.alias;
    end);
    for i, d in ipairs(list) do
        d.i = i;
        table.sort(d.rows, function (a, b) return a.key < b.key; end);
    end
    return list;
end

--[[
* What to write to one row of a destination, given the zone the warp landed in
* and the game's map ('floor') it stands on.  'map' follows the editor's rule:
* the floor where the row's zone map draws the zone as several sheets, left off
* where it draws one, and as it was where the point has no zone map at all.
* A landing on no sheet of the zone map is not written, since its marker would
* sit on the wrong art: { write = false, note = why }.
*
* 'floors' is the set of the game's own map numbers for the zone.  A zone map
* of one sheet whose number is not among them (Dangruf Wadi's art is 191_0, the
* game's maps there are 1 and 14) numbers its art its own way, so the two can't
* be compared, and its one sheet is taken to be the map stood on.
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
                 note  = ('its zone map is of zone %d, the warp landed in %d'):format(zone, zid) };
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
             note  = ('it stands on map %s, which its zone map has no sheet for'):format(tostring(floor)) };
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
* addon's folder), mapdata (VanaMaps' mapdata.lua) and xml (Uberwarp's
* survivalguide.xml), with forward slashes.  Returns the plan and the state.
--]]
function M.init(o)
    M.root = o.root;
    M.zg   = dofile(o.root .. '/lib/zonegrid.lua');
    M.zm   = dofile(o.root .. '/lib/zonemaps.lua');
    M.md   = dofile(o.mapdata);
    local ok, why = M.md.load();
    if (not ok) then
        error('the game map table: ' .. tostring(why));
    end
    local _, here = vana.game.self();
    M.list = M.plan(dofile(o.root .. '/lib/warps.lua'), M.parse_xml(read(o.xml)), here);
    -- Which guides the character has registered, the way the map greys its
    -- rows: the server sends nobody to one they have never stood at.
    local unlocks = dofile(o.root .. '/lib/unlocks.lua');
    unlocks.load(o.xml:match('^(.*[/\\])'));
    local raw   = vana.game.player().homepoints;
    local masks = (type(raw) == 'string' and #raw >= 64) and { raw:byte(1, 64) } or nil;
    local out = { };
    for i, d in ipairs(M.list) do
        out[i] = { i = i, alias = d.alias, zid = d.zid or -1, rows = #d.rows,
                   registered = unlocks.known('guide', d.alias, masks) };
    end
    local st = M.state();
    st.gil  = vana.game.player().gil;
    st.list = out;
    return st;
end

-- How far the zone's Survival Guide is, in yalms, or nil before it has spawned.
function M.guide()
    local g = vana.game.entity_by_name('Survival Guide');
    return g and g.distance_yalms or nil;
end

--[[
* Where the player is, for the runner's polls: the zone (-1 between zones),
* whether a zone is still loading, the position (x, y the map plane, z the
* height) and how far the guide is.
--]]
function M.state()
    local id, zone = vana.game.self();
    local me = (id ~= nil) and vana.game.entity_by_id(id) or nil;
    return {
        zone    = (me ~= nil) and zone or -1,
        loading = vana.game.zoning() or vana.game.loading() ~= nil,
        x       = me and me.x or 0,
        y       = me and me.y or 0,
        z       = me and me.z or 0,
        guide   = M.guide() or -1,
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
    local r = { alias = d.alias, zid = zid, x = x, y = y, z = z, guide = M.guide() or -1 };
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
    if (f == nil) then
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
        local w = M.decide(row, zid, floor, M.zm, M.zg, floors);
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
            local out, err = M.zg.patch_row(src, w.key, { type = 'guide', label = w.label },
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
