--[[
* UberMap - the Home Point markers, placed on the crystals themselves.
*
* tools/homepoints.mjs loads this into VanaCore's MCP Lua state and drives it
* one GM !pos at a time; nothing in the addon requires it.  Uberwarp's
* homepoint.xml gives the spot of every home point, which is its crystal's
* own.  The run stands the player on each in turn and reads the 'Home Point #N'
* NPCs the client then holds.  A crystal's position, carried onto the game's
* own map the way tools/guides.lua carries a landing, is where the marker of
* every row for that number goes.
*
* A home point's warp would set the player down a couple of yalms in front of
* its crystal (the server's homepoint.lua); a GM's !pos goes anywhere, needs
* neither gil nor the home points registered, and lands on the crystal.
*
* parse_xml(), plan(), crystals(), next_stop() and, with a stand-in for the
* game's map table, row_stop() read no game and are checked by
* test/test_homepoints.lua.
--]]

local M = { };

-- How far from a stop, in yalms, a crystal can be and still be the stop's: a
-- stop is the crystal's own spot.
M.NEAR = 6;

--[[
* Uberwarp's homepoint.xml, as a list of { alias, zone, x, y, z }: x, y on the
* map plane and z the height, the client's order (the file's posx, posy,
* posz).  Al Zahbi's entry, at 0, 0, 0, is a home point the server has no
* place for, and is left out.
--]]
function M.parse_xml(text)
    local out = { };
    for line in text:gmatch('[^\r\n]+') do
        local alias = line:match('alias="([^"]*)"');
        local zone  = tonumber(line:match('zone="(%d+)"') or '');
        local x     = tonumber(line:match('posx="([^"]*)"') or '');
        local y     = tonumber(line:match('posy="([^"]*)"') or '');
        local z     = tonumber(line:match('posz="([^"]*)"') or '');
        if (alias ~= nil and zone ~= nil and x ~= nil and y ~= nil and z ~= nil
            and not (x == 0 and y == 0 and z == 0)) then
            table.insert(out, { alias = alias, zone = zone, x = x, y = y, z = z });
        end
    end
    return out;
end

-- A zone name to compare by: any case, and no '#' (Uberwarp's 'Riverne -
-- Site #A01' is the map's 'Riverne - Site A01').
function M.norm(name)
    return (name:lower():gsub('#', ''):gsub('%s+', ' '));
end

--[[
* Zone name -> zone id, from the xml's entries: each alias names its zone, and
* a zone's second home point on is filed under the name with its number on the
* end ('Ru'Aun Gardens2').
--]]
function M.zone_ids(entries)
    local ids = { };
    for _, e in ipairs(entries) do
        ids[M.norm(e.alias)] = e.zone;
    end
    for _, e in ipairs(entries) do
        local base = e.alias:match('^(.*%D)[2-9]$');
        if (base ~= nil and ids[M.norm(base)] == nil) then
            ids[M.norm(base)] = e.zone;
        end
    end
    return ids;
end

-- The crystal a row is for: 'Home Point #3 (M)' is the NPC 'Home Point #3'.
function M.number(label)
    return tonumber((label or ''):match('^Home Point #(%d+)') or '');
end

--[[
* The zones to visit, one per zone id: every home row of 'warps', with the
* xml's spots in that zone as the stops to stand on.  A row is in the zone its
* own 'zone' names, or else its key.  Windurst Waters' rows hang off three
* keys and are visited once, under the first key in name order (patch_row
* reaches the shared list from any of them).  The zone 'here' goes first,
* since the run starts in it; the rest go by name.  Returns the zones, and
* the rows that can't be visited, each with a note saying why.
--]]
function M.plan(warps, entries, here)
    local ids  = M.zone_ids(entries);
    local keys = { };
    for key in pairs(warps) do
        table.insert(keys, key);
    end
    table.sort(keys);
    local by, list, lost, seen = { }, { }, { }, { };
    for _, key in ipairs(keys) do
        for _, row in ipairs(warps[key]) do
            if (row.type == 'home' and not seen[row]) then
                seen[row] = true;
                local name = row.zone or key;
                local zid  = row.zid or ids[M.norm(name)];
                local r = { key = key, label = row.label, n = M.number(row.label), pos = row.pos,
                            map = row.map, xy = row.xy, zid = row.zid };
                if (zid == nil) then
                    r.note = ('homepoint.xml has no home point in a zone named %q'):format(name);
                    table.insert(lost, r);
                elseif (r.n == nil) then
                    r.note = 'the label names no Home Point number';
                    table.insert(lost, r);
                else
                    local z = by[zid];
                    if (z == nil) then
                        z = { zid = zid, name = name, rows = { }, stops = { } };
                        by[zid] = z;
                        table.insert(list, z);
                    end
                    table.insert(z.rows, r);
                end
            end
        end
    end
    for _, e in ipairs(entries) do
        local z = by[e.zone];
        if (z ~= nil) then
            table.insert(z.stops, { alias = e.alias, x = e.x, y = e.y, z = e.z });
        end
    end
    table.sort(list, function (a, b)
        if ((a.zid == here) ~= (b.zid == here)) then
            return a.zid == here;
        end
        return a.name < b.name;
    end);
    for i, z in ipairs(list) do
        z.i, z.found, z.visited = i, { }, { };
        table.sort(z.stops, function (a, b) return a.alias < b.alias; end);
    end
    return list, lost;
end

--[[
* The home point crystals among 'entities' (tables as vana.game.entity gives
* them) that are in zone 'zid': { n, x, y, z } each.  An NPC's server id holds
* its zone (0x01000000 + zone * 4096 + its index), which tells one the client
* still holds from the zone before apart from this zone's own.
--]]
function M.crystals(entities, zid)
    local out = { };
    for _, e in ipairs(entities) do
        local n = (e.name ~= nil) and tonumber(e.name:match('^Home Point #(%d+)$') or '') or nil;
        if (n ~= nil and e.id ~= nil and math.floor(e.id / 4096) % 4096 == zid
            and not (e.x == 0 and e.y == 0 and e.z == 0)) then
            table.insert(out, { n = n, x = e.x, y = e.y, z = e.z });
        end
    end
    return out;
end

--[[
* The next stop of zone i to stand on: one not stood on yet and with no
* crystal found within NEAR of it, so a crystal already seen from somewhere
* else isn't gone to again.  { done = true } when none is left.
--]]
function M.next_stop(i)
    local z = M.list[i];
    for k, s in ipairs(z.stops) do
        if (not z.visited[k]) then
            local seen = false;
            for _, c in pairs(z.found) do
                if (math.sqrt((c.x - s.x) ^ 2 + (c.y - s.y) ^ 2) <= M.NEAR) then
                    seen = true;
                    break;
                end
            end
            if (not seen) then
                z.visited[k] = true;
                return { k = k, alias = s.alias, x = s.x, y = s.y, z = s.z };
            end
        end
    end
    return { done = true };
end

--[[
* Once the xml's stops are used up: a spot to look for a crystal still not
* found, from where its row's marker puts it now, carried back off the game's
* map (the row's map, or the zone's first).  The xml has a spot or two that no
* crystal stands near (Lower Jeuno's second), and a marker placed by hand is
* close enough for the crystal to show.  The height is 'h', the player's own,
* which the xml doesn't give here.  Each row is tried once; { done = true }
* when none is left.
--]]
function M.row_stop(i, h)
    local z = M.list[i];
    z.tried = z.tried or { };
    for _, row in ipairs(z.rows) do
        if (z.found[row.n] == nil and row.xy ~= nil and not z.tried[row.n]) then
            z.tried[row.n] = true;
            local f = M.md.floor(z.zid, row.map);
            if (f ~= nil) then
                local x, y = M.md.to_world(f, row.xy[1] * M.md.SIZE, row.xy[2] * M.md.SIZE);
                return { alias = row.label .. '\'s marker', x = x, y = y, z = h };
            end
        end
    end
    return { done = true };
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
* homepoint.xml), with forward slashes.  Returns the plan, the rows left out
* of it and the state.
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
    local _, here = vana.game.self();
    local lost;
    M.list, lost = M.plan(dofile(o.root .. '/lib/warps.lua'), M.parse_xml(read(o.xml)), here);
    local out = { };
    for i, z in ipairs(M.list) do
        local labels = { };
        for _, r in ipairs(z.rows) do
            table.insert(labels, r.label);
        end
        out[i] = { i = i, zid = z.zid, name = z.name, rows = #z.rows, stops = #z.stops, labels = labels };
    end
    local st = M.state();
    st.list, st.lost, st.near = out, lost, M.NEAR;
    return st;
end

--[[
* Where the player is, for the runner's polls: the zone (-1 between zones),
* whether a zone is still loading, and the position (x, y the map plane, z
* the height).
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
    };
end

--[[
* One crystal of the zone the player is in, carried onto the game's map: the
* map it stands on (the zone's collision says, where the zone has several),
* u, v on it and the grid square as <pos> would name it.  A 'fail' says why it
* can't be placed.
--]]
function M.measure(zid, c)
    local md = M.md;
    local m  = { n = c.n, x = c.x, y = c.y, z = c.z };
    local zone = md.zone(zid);
    if (zone == nil) then
        m.fail = ('the game has no map of zone %d'):format(zid);
        return m;
    end
    local floor = md.floor_at(c.x, c.y, c.z);
    if (#zone.floors == 1) then
        floor = zone.floors[1].floor;
    end
    local f = (floor ~= nil) and zone.by_floor[floor] or nil;
    m.floor = floor or -1;
    -- Pso'Xja's crystal stands where the collision says map 0, and the zone's
    -- maps are 1 to 16: the game has no map of that spot to put a marker on.
    if (f == nil and floor ~= nil) then
        m.fail = ('the game has no map of where the crystal stands (map %d, not one of the zone\'s %d)')
                 :format(floor, #zone.floors);
        return m;
    elseif (f == nil) then
        m.fail = ('the game cannot say which of the zone\'s %d maps the crystal is on'):format(#zone.floors);
        return m;
    end
    local mx, my = md.to_map(f, c.x, c.y);
    m.u, m.v = round4(mx / md.SIZE), round4(my / md.SIZE);
    if (m.u < 0 or m.u > 1 or m.v < 0 or m.v > 1) then
        m.fail = ('the crystal is off its map, at %.4f, %.4f'):format(m.u, m.v);
        return m;
    end
    m.grid = '(' .. md.grid(f, c.x, c.y) .. ')';
    return m;
end

--[[
* Reads the crystals the client holds in zone i, measuring each one not met
* before; only while the player is in that zone, since which map a crystal is
* on is asked of the zone's collision.  Returns how far the nearest is from
* the player (-1: none yet) and the numbers found so far.
--]]
function M.look(i)
    local z  = M.list[i];
    local id, zid = vana.game.self();
    local me = (id ~= nil) and vana.game.entity_by_id(id) or nil;
    local out = { near = -1, found = { } };
    if (me ~= nil and zid == z.zid) then
        local all = { };
        for k = 0, vana.game.entity_count() - 1 do
            local e = vana.game.entity(k);
            if (e ~= nil and e.name ~= nil and e.name:find('^Home Point #')) then
                table.insert(all, e);
            end
        end
        for _, c in ipairs(M.crystals(all, zid)) do
            local d = math.sqrt((c.x - me.x) ^ 2 + (c.y - me.y) ^ 2);
            if (out.near < 0 or d < out.near) then
                out.near = d;
            end
            if (z.found[c.n] == nil) then
                z.found[c.n] = M.measure(zid, c);
            end
        end
    end
    for n in pairs(z.found) do
        table.insert(out.found, n);
    end
    table.sort(out.found);
    return out;
end

--[[
* What to write to each row of zone i, from the crystals found: the row's
* crystal by its number, the map by guides.decide's rule, whether the row's
* grid reference agrees with the game's and how far its marker moves.  A row
* whose crystal wasn't found or couldn't be measured isn't written.  Also the
* crystals found, and the numbers of any that no row is for.
--]]
function M.rows(i)
    local z = M.list[i];
    local zone, floors = M.md.zone(z.zid), nil;
    if (zone ~= nil) then
        floors = { };
        for _, fl in ipairs(zone.floors) do
            floors[fl.floor] = true;
        end
    end
    local rows, want = { }, { };
    for _, row in ipairs(z.rows) do
        want[row.n] = true;
        local c = z.found[row.n];
        local w;
        if (c == nil) then
            w = { write = false, note = ('the game showed no Home Point #%d in the zone'):format(row.n) };
        elseif (c.fail ~= nil) then
            w = { write = false, note = c.fail };
        else
            w = M.guides.decide(row, z.zid, c.floor, M.zm, M.zg, floors);
            w.u, w.v, w.grid, w.floor = c.u, c.v, c.grid, c.floor;
            w.pos_ok = (row.pos == nil) or (row.pos == c.grid);
            w.moved  = row.xy and round4(math.sqrt((row.xy[1] - c.u) ^ 2 + (row.xy[2] - c.v) ^ 2)) or -1;
        end
        w.key, w.label, w.n, w.pos, w.map_was = row.key, row.label, row.n, row.pos or '', row.map or -1;
        table.insert(rows, w);
    end
    z.result = rows;
    local crystals, extra = { }, { };
    for n, c in pairs(z.found) do
        table.insert(crystals, c);
        if (not want[n]) then
            table.insert(extra, n);
        end
    end
    table.sort(crystals, function (a, b) return a.n < b.n; end);
    table.sort(extra);
    return { rows = rows, crystals = crystals, extra = extra };
end

--[[
* Writes zone i's rows, as rows() decided them, to lib/warps.lua, one line
* each, through zonegrid.patch_row: the file is read afresh, so an edit made
* while the run goes is kept.  Returns how many were written and, for any
* row patch_row couldn't find, why.
--]]
function M.save(i)
    local z   = M.list[i];
    local out = { n = 0, errors = { } };
    if (z.result == nil) then
        return out;
    end
    local path = M.root .. '/lib/warps.lua';
    local src  = read(path);
    for _, w in ipairs(z.result) do
        if (w.write) then
            local patched, err = M.zg.patch_row(src, w.key, { type = 'home', label = w.label },
                                                w.map, { w.u, w.v });
            if (patched == nil) then
                w.write, w.note = false, err;
                table.insert(out.errors, { label = w.label, note = err });
            else
                src, out.n = patched, out.n + 1;
            end
        end
    end
    if (out.n > 0) then
        local f = assert(io.open(path, 'wb'), 'cannot write ' .. path);
        f:write(src);
        f:close();
    end
    return out;
end

return M;
