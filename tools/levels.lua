--[[
* UberMap - the level range of every zone on the map, from the server's mob data.
*
* Run from the addon's folder, with any Lua 5.1+ (LuaJIT included):
*     luajit tools/levels.lua [--dry] [--server dir]
*
* Writes lib/levels.lua: for each point label of lib/points.lua, the level
* bands of the mobs you would level on there, and the server's exp table.  Do
* not edit that file by hand: put a correction in M.FIXES and run this again.
*
*   sql/mob_groups.sql       each group's zone and its minimum and maximum level.
*   sql/mob_spawn_points.sql each spawn point, and the group it spawns.
*   sql/mob_pools.sql        each group's pool, whose mobType says whether the
*                            mob is a notorious monster, a battlefield mob...
*   scripts/enum/zone.lua    the zone names and ids.
*   sql/exp_table.sql        the exp table /check reads.
*
* A group counts when it respawns, is not lottery, windowed or scripted, has a
* level no higher than a job can reach, is no notorious, fished, called,
* battlefield or event mob, and has a spawn point.  Each spawn point adds one to
* its group, spread evenly over the group's levels, and what falls above the
* level a job can reach is dropped.  A zone's levels then fall into bands (see
* M.bands), each trimmed of its outliers.
*
* Everything above main() reads no files of its own.
--]]

local M = { };

-- A level more than this above the last one with mobs starts a new band: mobs
-- either side of a gap that wide are not the same place to level.
M.GAP = 4;

-- A band holding less than this share of a zone's weight is stray mobs, not a
-- place to level.
M.MIN_SHARE = 0.10;

-- A zone shows its heaviest bands, up to this many: a dungeon whose deeper
-- floors hold much higher mobs shows both.
M.MAX_BANDS = 2;

-- A band is trimmed to these percentiles of its weight, so that a few
-- unusually low or high mobs don't stretch the range.
M.TRIM_LO = 0.10;
M.TRIM_HI = 0.90;

-- Group spawntype bits that make a mob no one levels on: lottery, windowed and
-- scripted spawns.
M.SPAWN_SKIP = 0x20 + 0x40 + 0x80;

-- A group whose lowest level is above this is fought in item-level gear, not
-- levelled on: a job stops at 99.  It is what keeps the Locus mobs (133-139)
-- that share King Ranperre's Tomb, Bibiki Bay and the like with early mobs off
-- those zones' lines.  A group that only reaches past it keeps the share of its
-- weight at or below it, so no band ends above a level the search box can name.
M.MAX_LEVEL = 99;

-- Pool mobType bits that do the same: notorious (0x02), fished (0x04), called
-- (0x08), battlefield (0x10) and event (0x20) mobs.
M.TYPE_SKIP = 0x02 + 0x04 + 0x08 + 0x10 + 0x20;

-- Point labels the zone enum can't find by name: the label's zones, as the
-- enum's constant names.
M.ALIAS = {
    ["Delkfutt Tower"] = { 'LOWER_DELKFUTTS_TOWER', 'MIDDLE_DELKFUTTS_TOWER', 'UPPER_DELKFUTTS_TOWER' },
};

--[[
* Bands the data gets wrong, by point label: the bands that replace the
* computed ones, { { lo, hi }, ... } lowest first.  Kept here, with the
* reason, so a run doesn't undo them.  For example:
*     -- The server has this zone's mobs at their retail levels, which the
*     -- players here find too high.
*     ["Some Zone"] = { { 20, 30 } },
--]]
M.FIXES = {
};

-- True when the bit mask 'mask' shares a bit with 'n' (no bit library: Lua 5.1
-- has none).
local function has(n, mask)
    local bit = 1;
    while (bit <= mask) do
        if (math.floor(mask / bit) % 2 == 1 and math.floor(n / bit) % 2 == 1) then
            return true;
        end
        bit = bit * 2;
    end
    return false;
end
M.has = has;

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
* ---------------------------------------------------------------------------
* The SQL.
* ---------------------------------------------------------------------------
--]]

--[[
* The fields of one VALUES (...) tuple, as strings: a quoted string without
* its quotes (and with its \' and \\ undone), anything else as written.  Commas
* inside quotes don't split.
--]]
function M.split(s)
    local out, i, n = { }, 1, #s;
    while (i <= n + 1) do
        if (s:sub(i, i) == "'") then
            local buf, j = { }, i + 1;
            while (j <= n) do
                local c = s:sub(j, j);
                if (c == '\\') then
                    table.insert(buf, s:sub(j + 1, j + 1));
                    j = j + 2;
                elseif (c == "'") then
                    if (s:sub(j + 1, j + 1) == "'") then
                        table.insert(buf, "'");
                        j = j + 2;
                    else
                        break;
                    end
                else
                    table.insert(buf, c);
                    j = j + 1;
                end
            end
            table.insert(out, table.concat(buf));
            i = s:find(',', j, true);
            if (i == nil) then
                break;
            end
            i = i + 1;
        else
            local j = s:find(',', i, true);
            table.insert(out, s:sub(i, (j or n + 1) - 1));
            if (j == nil) then
                break;
            end
            i = j + 1;
        end
    end
    return out;
end

-- Each row of table 'name' in a server .sql file, as its list of fields.
function M.rows(text, name)
    local out = { };
    local head = 'INSERT INTO `' .. name .. '` VALUES (';
    for line in text:gmatch('[^\r\n]+') do
        if (line:sub(1, #head) == head) then
            local body = line:sub(#head + 1):match('^(.*)%)%s*;%s*$');
            if (body ~= nil) then
                table.insert(out, M.split(body));
            end
        end
    end
    return out;
end

--[[
* The weight of every level in every zone: { [zid] = { [level] = weight } }.
* 'groups', 'spawns' and 'pools' are M.rows of the three tables.
--]]
function M.histograms(groups, spawns, pools)
    local mobtype = { };
    for _, r in ipairs(pools) do
        mobtype[tonumber(r[1])] = tonumber(r[15]) or 0;
    end
    local count = { };
    for _, r in ipairs(spawns) do
        local key = (math.floor(tonumber(r[1]) / 4096) % 4096) .. '|' .. r[5];
        count[key] = (count[key] or 0) + 1;
    end
    local hist = { };
    for _, r in ipairs(groups) do
        local zid, gid = tonumber(r[3]), tonumber(r[1]);
        local lo, hi = tonumber(r[10]), tonumber(r[11]);
        local n = count[zid .. '|' .. gid];
        if (n ~= nil and tonumber(r[5]) > 0 and not has(tonumber(r[6]), M.SPAWN_SKIP)
            and lo > 0 and math.min(lo, hi) <= M.MAX_LEVEL
            and not has(mobtype[tonumber(r[2])] or 0, M.TYPE_SKIP)) then
            if (hi < lo) then
                lo, hi = hi, lo;
            end
            local h = hist[zid];
            if (h == nil) then
                h = { };
                hist[zid] = h;
            end
            local each = n / (hi - lo + 1);
            for l = lo, math.min(hi, M.MAX_LEVEL) do
                h[l] = (h[l] or 0) + each;
            end
        end
    end
    return hist;
end

-- The exp table's rows (level -44..15) in level order, 20 integers each.
function M.parse_exp(text)
    local rows = { };
    for _, r in ipairs(M.rows(text, 'exp_table')) do
        local row = { level = tonumber(r[1]) };
        for i = 2, #r do
            row[i - 1] = tonumber(r[i]);
        end
        table.insert(rows, row);
    end
    table.sort(rows, function (a, b) return a.level < b.level; end);
    return rows;
end

--[[
* ---------------------------------------------------------------------------
* Bands.
* ---------------------------------------------------------------------------
--]]

--[[
* The bands of a level histogram { [level] = weight }: { { lo, hi }, ... }
* lowest first, or an empty list where there is no weight.  The populated
* levels split into runs at gaps of more than M.GAP; runs under M.MIN_SHARE of
* the weight go; the M.MAX_BANDS heaviest stay; each is trimmed to its
* M.TRIM_LO..M.TRIM_HI percentiles.
--]]
function M.bands(hist)
    local levels, total = { }, 0;
    for l, w in pairs(hist) do
        if (w > 0) then
            table.insert(levels, l);
            total = total + w;
        end
    end
    if (total == 0) then
        return { };
    end
    table.sort(levels);
    local runs, cur, prev = { }, nil, nil;
    for _, l in ipairs(levels) do
        if (cur == nil or l > prev + M.GAP) then
            cur = { levels = { }, weight = 0 };
            table.insert(runs, cur);
        end
        table.insert(cur.levels, l);
        cur.weight = cur.weight + hist[l];
        prev = l;
    end
    local kept = { };
    for _, r in ipairs(runs) do
        if (r.weight >= M.MIN_SHARE * total) then
            table.insert(kept, r);
        end
    end
    table.sort(kept, function (a, b)
        if (a.weight ~= b.weight) then
            return a.weight > b.weight;
        end
        return a.levels[1] < b.levels[1];
    end);
    while (#kept > M.MAX_BANDS) do
        table.remove(kept);
    end
    table.sort(kept, function (a, b) return a.levels[1] < b.levels[1]; end);
    local out = { };
    for _, r in ipairs(kept) do
        local lo, hi, cum = nil, nil, 0;
        for _, l in ipairs(r.levels) do
            cum = cum + hist[l];
            -- The small allowance keeps float sums from missing a threshold
            -- they exactly reach.
            if (lo == nil and cum >= M.TRIM_LO * r.weight - 1e-9) then
                lo = l;
            end
            if (hi == nil and cum >= M.TRIM_HI * r.weight - 1e-9) then
                hi = l;
            end
        end
        table.insert(out, { lo, hi });
    end
    return out;
end

-- The zone ids of point label 'label': { zid, ... }, empty if none.
function M.zones_of(label, zones)
    local out = { };
    if (M.ALIAS[label] ~= nil) then
        for _, name in ipairs(M.ALIAS[label]) do
            assert(zones[M.const(name)] ~= nil, 'M.ALIAS: no zone ' .. name);
            table.insert(out, zones[M.const(name)]);
        end
    elseif (zones[M.const(label)] ~= nil) then
        table.insert(out, zones[M.const(label)]);
    end
    return out;
end

--[[
* The bands of every label: { [label] = bands } for those that have any, and
* the list of labels that have none.  Labels are the given list's, each once.
--]]
function M.levels(labels, zones, hist)
    local out, none = { }, { };
    for _, label in ipairs(labels) do
        local pooled = { };
        for _, zid in ipairs(M.zones_of(label, zones)) do
            for l, w in pairs(hist[zid] or { }) do
                pooled[l] = (pooled[l] or 0) + w;
            end
        end
        local b = M.FIXES[label] or M.bands(pooled);
        if (#b > 0) then
            out[label] = b;
        else
            table.insert(none, label);
        end
    end
    return out, none;
end

-- The text of lib/levels.lua: 'bands' is M.levels' first result, 'exp' the
-- exp table's rows.  Keys are sorted, so the same data gives the same text.
function M.render(bands, exp)
    local keys = { };
    for k in pairs(bands) do
        table.insert(keys, k);
    end
    table.sort(keys);
    local o = { };
    table.insert(o, [==[
--[[
* UberMap - the level range of each zone on the map, and the exp table.
*
* Generated by tools/levels.lua from the server's mob data (sql/mob_groups.sql,
* sql/mob_spawn_points.sql, sql/mob_pools.sql, sql/exp_table.sql): the levels
* of the mobs that respawn in each zone, without notorious, fished, called,
* battlefield or event mobs, in bands with their outliers trimmed.  Do not edit
* by hand: put a correction in FIXES in the tool, and run, from the addon's
* folder:
*     luajit tools/levels.lua --server <the server's folder>
--]]
return {
    -- point label -> its mobs' level bands, lowest first: { lo, hi } each
    zones = {]==]);
    for _, k in ipairs(keys) do
        local parts = { };
        for _, b in ipairs(bands[k]) do
            table.insert(parts, ('{ %d, %d }'):format(b[1], b[2]));
        end
        table.insert(o, ('        [%q] = { %s },'):format(k, table.concat(parts, ', ')));
    end
    table.insert(o, [[
    },
    -- The server's exp_table, which /check reads: exp[d + 45][b + 1] is the
    -- base exp of a mob d levels above you (d = -44..15) for players of
    -- levels 5b+1..5b+5.
    exp = {]]);
    for _, row in ipairs(exp) do
        table.insert(o, '        { ' .. table.concat(row, ', ') .. ' },');
    end
    table.insert(o, '    },\n}\n');
    return (table.concat(o, '\n'):gsub('\r', ''));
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

local function main(argv)
    local root = (argv[0]:match('^(.*)[/\\][^/\\]*$') or '.') .. '/..';
    local opt  = { };
    local i = 1;
    while (i <= #argv) do
        local a = argv[i];
        if (a == '--dry') then
            opt.dry = true;
        elseif (a == '--server') then
            opt.server = assert(argv[i + 1], a .. ' needs a value');
            i = i + 1;
        else
            error('unknown option ' .. a .. '\nusage: luajit tools/levels.lua [--dry] [--server dir]');
        end
        i = i + 1;
    end
    local srv = opt.server or root .. '/../../../../../catseyexi';
    local function server(path)
        return assert(read(srv .. '/' .. path), 'cannot read ' .. srv .. '/' .. path);
    end

    local zones  = M.parse_zones(server('scripts/enum/zone.lua'));
    local hist   = M.histograms(M.rows(server('sql/mob_groups.sql'), 'mob_groups'),
                                M.rows(server('sql/mob_spawn_points.sql'), 'mob_spawn_points'),
                                M.rows(server('sql/mob_pools.sql'), 'mob_pools'));
    local rows   = M.parse_exp(server('sql/exp_table.sql'));
    assert(#rows == 60, 'exp_table.sql has ' .. #rows .. ' rows, not 60');
    local exp = { };
    for _, r in ipairs(rows) do
        assert(#r == 20, 'an exp_table row has ' .. #r .. ' columns, not 20');
        table.insert(exp, r);
    end

    local labels, seen = { }, { };
    for _, p in ipairs(dofile(root .. '/lib/points.lua').points) do
        if (not seen[p.label]) then
            seen[p.label] = true;
            table.insert(labels, p.label);
        end
    end
    table.sort(labels);
    local bands, none = M.levels(labels, zones, hist);

    local nb = 0;
    for _ in pairs(bands) do
        nb = nb + 1;
    end
    print(('server: %s'):format(srv));
    print(('%d point labels, %d with levels, %d without'):format(#labels, nb, #none));
    print('');
    for _, label in ipairs(labels) do
        if (bands[label] ~= nil) then
            local parts = { };
            for _, b in ipairs(bands[label]) do
                table.insert(parts, b[1] .. '-' .. b[2]);
            end
            print(('%-32s %s%s'):format(label, table.concat(parts, ', '), M.FIXES[label] and '  (fixed)' or ''));
        end
    end
    print('\nno levels (no zone of that name, or no mobs counted):');
    for _, label in ipairs(none) do
        print('  ' .. label);
    end

    local text = M.render(bands, exp);
    local path = root .. '/lib/levels.lua';
    print('');
    if (opt.dry) then
        print('--dry: nothing written');
    elseif (read(path) == text) then
        print('lib/levels.lua already matches the data');
    else
        local f = assert(io.open(path, 'wb'), 'cannot write ' .. path);
        f:write(text);
        f:close();
        print('lib/levels.lua written');
    end
end

-- Run as a script, not loaded by another.
if (arg ~= nil and arg[0] ~= nil and (arg[0]:match('^levels%.lua$') or arg[0]:match('[/\\]levels%.lua$'))) then
    main(arg);
end

return M;
