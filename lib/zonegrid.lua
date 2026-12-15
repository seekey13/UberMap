--[[
* UberMap - zone map grid and sheets.
*
* Kept free of Ashita/D3D dependencies so it can be exercised outside the game
* by test_zonegrid.lua.
*
* Positions on a zone map are u, v: 0..1 across the image, so the same data
* lands in the same place whatever size the art is drawn or shipped at, and
* replacing an image never moves a marker.
*
* A zone can be several sheets - Caedarva Mire is two for the warps it holds,
* Windurst Waters north and south.  A sheet is named by the game's own zone id
* and map index, '<zone>_<map>', which is also how the Remapster pack names its
* files.  A warp row says which sheet it is on with:
*   zid  - the zone it stands in, when that is not the marker's (the Abyssea
*          confluxes, whose grid references are places inside the Abyssea area)
*   map  - the game's map index within that zone, when the zone has more than
*          one sheet
--]]

local G = { };

-- FFXI's map grid: fifteen columns A..O and fifteen rows 1..15, drawn inside
-- a border half a cell wide.  On the 512px in-game maps that is a 16px border
-- and 32px cells, and the Remapster art keeps the same proportions at 2048.
G.DEFAULT = { ox = 1 / 32, oy = 1 / 32, cell_w = 1 / 16, cell_h = 1 / 16, n = 15 };

local A = string.byte('A');

--[[
* '(K-9)' or 'K-9' -> 11, 9.  nil for anything else, including a reference off
* the grid, so a typo cannot land a marker outside the map.
--]]
function G.parse(pos, grid)
    if (type(pos) ~= 'string') then
        return nil;
    end
    local l, n = pos:match('^%((%u)%-(%d+)%)$');
    if (l == nil) then
        l, n = pos:match('^(%u)%-(%d+)$');
    end
    if (l == nil) then
        return nil;
    end
    local size = (grid or G.DEFAULT).n;
    local col, row = l:byte() - A + 1, tonumber(n);
    if (col < 1 or col > size or row < 1 or row > size) then
        return nil;
    end
    return col, row;
end

-- The centre of a cell, in u, v.
function G.cell_uv(col, row, grid)
    grid = grid or G.DEFAULT;
    return grid.ox + (col - 0.5) * grid.cell_w,
           grid.oy + (row - 0.5) * grid.cell_h;
end

--[[
* Where a warp row sits on its sheet, in u, v.  An exact 'xy' = { u, v }, set
* in the editor, wins over the grid reference, which only says which cell.
* nil when the row has neither: it is listed in the panel but not drawn.
--]]
function G.row_uv(row, grid)
    if (type(row.xy) == 'table' and row.xy[1] and row.xy[2]) then
        return row.xy[1], row.xy[2];
    end
    local col, r = G.parse(row.pos, grid);
    if (col == nil) then
        return nil;
    end
    return G.cell_uv(col, r, grid);
end

function G.key(zone, map)
    return ('%d_%d'):format(zone, map);
end

--[[
* A zonemaps.lua entry's sheets, filled out: each gets its zone, map, key,
* file and grid, defaulted from the entry and the data file's own grid.
--]]
function G.sheets(entry, base_grid)
    local out = { };
    for i, s in ipairs(entry.sheets or { }) do
        local zone = s.zone or entry.id;
        local map  = s.map or 0;
        out[i] = {
            zone = zone,
            map  = map,
            key  = G.key(zone, map),
            name = s.name,
            file = s.file or (G.key(zone, map) .. '.png'),
            grid = s.grid or entry.grid or base_grid or G.DEFAULT,
        };
    end
    return out;
end

--[[
* Which of 'sheets' a warp row is on, by index, or nil when it is on none of
* them.  The zone is the row's zid if it has one, else the entry's; the map is
* the row's own if it names one, else the first sheet of that zone.
--]]
function G.row_sheet(entry, sheets, row)
    local zone = row.zid or entry.id;
    for i, s in ipairs(sheets) do
        if (s.zone == zone and (row.map == nil or row.map == s.map)) then
            return i;
        end
    end
    return nil;
end

-- How many sheets of 'sheets' belong to 'zone'.  Above one, a row in that
-- zone has to say which with 'map', or it lands on the first by default.
function G.zone_sheets(sheets, zone)
    local n = 0;
    for _, s in ipairs(sheets) do
        if (s.zone == zone) then
            n = n + 1;
        end
    end
    return n;
end

--[[
* The offset, in screen pixels, of the i'th of n markers sharing one spot.
* One marker sits on the spot; more spread evenly round a ring of radius r,
* starting at twelve o'clock, so each stays clickable.
--]]
function G.fan(i, n, r)
    if (n <= 1) then
        return 0, 0;
    end
    local a = (i - 1) / n * 2 * math.pi - math.pi / 2;
    return math.cos(a) * r, math.sin(a) * r;
end

--[[
* The markers one sheet draws: every row of 'rows' on sheet 'si' that has a
* position, as { row, index, u, v, fan_i, fan_n }.  'index' is the row's place
* in 'rows', which is how the panel and the marker find each other.  Rows that
* resolve to the same spot share it as a fan.
--]]
function G.layout(entry, sheets, rows, si)
    local sheet = sheets[si];
    if (sheet == nil) then
        return { };
    end
    local out, spots = { }, { };
    for i, row in ipairs(rows) do
        if (G.row_sheet(entry, sheets, row) == si) then
            local u, v = G.row_uv(row, sheet.grid);
            if (u ~= nil) then
                local k = ('%.4f,%.4f'):format(u, v);
                spots[k] = spots[k] or { };
                local m = { row = row, index = i, u = u, v = v };
                table.insert(spots[k], m);
                table.insert(out, m);
            end
        end
    end
    for _, list in pairs(spots) do
        for j, m in ipairs(list) do
            m.fan_i, m.fan_n = j, #list;
        end
    end
    return out;
end

--[[
* Warps per sheet, for the tab badges: counts[si] for each sheet, plus
* counts.off for rows that land on no sheet and are only in the panel.
--]]
function G.counts(entry, sheets, rows)
    local counts = { off = 0 };
    for i = 1, #sheets do
        counts[i] = 0;
    end
    for _, row in ipairs(rows) do
        local si = G.row_sheet(entry, sheets, row);
        if (si ~= nil) then
            counts[si] = counts[si] + 1;
        else
            counts.off = counts.off + 1;
        end
    end
    return counts;
end

--[[
* The sheet a zone opens on: the one the player stands on if it is one of
* these, else the one last looked at, else the entry's 'start', else the
* first.  Each is a sheet key or index, or nil when unknown.
--]]
function G.open_sheet(entry, sheets, here_key, last_key)
    for _, want in ipairs({ here_key, last_key }) do
        if (want ~= nil) then
            for i, s in ipairs(sheets) do
                if (s.key == want) then
                    return i;
                end
            end
        end
    end
    local start = entry.start;
    if (type(start) == 'number' and sheets[start] ~= nil) then
        return start;
    end
    return (#sheets > 0) and 1 or nil;
end

--[[
* The key of the sheet the player stands on, for open_sheet, or nil when that
* cannot be told.  The game says which zone the player is in but not which of
* its maps, so this only answers where exactly one sheet is of that zone: stood
* inside Abyssea - Konschtat, Konschtat Highlands opens on the Abyssea sheet,
* while Caedarva Mire's three maps leave it to the last one looked at.
--]]
function G.here_key(sheets, zid)
    local key = nil;
    for _, s in ipairs(sheets) do
        if (s.zone == zid) then
            if (key ~= nil) then
                return nil;
            end
            key = s.key;
        end
    end
    return key;
end

--[[
* The warp panel's rows for a zone map: 'rows' regrouped sheet by sheet, in tab
* order, keeping each sheet's rows in the order the data lists them, then the
* rows on no sheet last.  Returns the list, the sheet each row is on (nil for
* the ones on none), and heads: heads[i] = si where a header for sheet si goes
* above row i, with #sheets + 1 standing for the rows on no sheet.  A zone of
* one sheet with every row on it gets no headers: the tab already names it.
*
* The panel, the markers and the pad all index rows by their place in this
* list, which is how a marker and its row find each other.
--]]
function G.panel(entry, sheets, rows)
    local out, on, heads = { }, { }, { };
    local n = #sheets;
    local where = { };
    local off = false;
    for i, row in ipairs(rows) do
        where[i] = G.row_sheet(entry, sheets, row);
        off = off or (where[i] == nil);
    end
    for si = 1, n + 1 do
        local first = true;
        for i, row in ipairs(rows) do
            local w = where[i];
            if (w == si or (si > n and w == nil)) then
                if (first and (n > 1 or off)) then
                    heads[#out + 1] = si;
                end
                first = false;
                table.insert(out, row);
                on[#out] = w;
            end
        end
    end
    return out, on, heads;
end

--[[
* The grid reference of u, v, as '(K-9)', or nil off the grid.  For the
* editor's readout, so a placement can be checked against the game's own map.
--]]
function G.uv_ref(u, v, grid)
    grid = grid or G.DEFAULT;
    local col = math.floor((u - grid.ox) / grid.cell_w) + 1;
    local row = math.floor((v - grid.oy) / grid.cell_h) + 1;
    if (col < 1 or col > grid.n or row < 1 or row > grid.n) then
        return nil;
    end
    return ('(%s-%d)'):format(string.char(A + col - 1), row);
end

--[[
* ---------------------------------------------------------------------------
* Writing the editor's placements back.
* ---------------------------------------------------------------------------
*
* lib/warps.lua and lib/zonemaps.lua are written by hand and commented, so they
* are patched a line at a time rather than written out afresh the way
* lib/points.lua is: the one line that changed is rewritten and every other
* byte, comments included, is left as it was.  Both files keep a row on one
* line, which is what makes that safe; a row that is not found is reported
* rather than guessed at.
--]]

-- The file as lines, each without its ending, and the ending to put back:
-- a checkout on Windows can carry either.
local function split(src)
    local nl = src:find('\r\n', 1, true) and '\r\n' or '\n';
    local lines = { };
    for line in (src .. '\n'):gmatch('(.-)\r?\n') do
        table.insert(lines, line);
    end
    -- The split adds one empty line past a file that ends in a newline.
    if (lines[#lines] == '') then
        table.remove(lines);
    end
    return lines, nl;
end

local function join(lines, nl)
    return table.concat(lines, nl) .. nl;
end

-- '["Konschtat Highlands"] = ...' -> the name and what follows the '='.
local function keyed(line)
    return line:match('^%s*%["(.-)"%]%s*=%s*(.-)%s*$');
end

--[[
* The line a key's table opens on: '["Key"] = {' opens it in place, and
* '["Key"] = name,' points at 'local name = {' further up, which is how the two
* Windurst Waters points share one list.
--]]
local function block_at(lines, key)
    for i, line in ipairs(lines) do
        local name, rest = keyed(line);
        if (name == key) then
            if (rest:sub(1, 1) == '{') then
                return i;
            end
            local var = rest:match('^([%a_][%w_]*)%s*,?$');
            if (var == nil) then
                return nil;
            end
            for j, l in ipairs(lines) do
                if (l:match('^local%s+' .. var .. '%s*=%s*{')) then
                    return j;
                end
            end
            return nil;
        end
    end
    return nil;
end

local function field(line, name)
    return line:match(name .. "%s*=%s*'([^']*)'") or line:match(name .. '%s*=%s*"([^"]*)"');
end

--[[
* Sets a warp row's 'map' and 'xy' in the source of lib/warps.lua: 'key' is the
* point label the row hangs off, 'row' says which by its type and label, 'map'
* is nil for a row of a one-map zone, and 'xy' is { u, v }.  'pos', if given,
* is the grid reference to set, e.g. '(K-9)': it replaces the row's own, or
* goes in after the label of a row that has none.  Returns the new source, or
* nil and why.
--]]
function G.patch_row(src, key, row, map, xy, pos)
    local lines, nl = split(src);
    local at = block_at(lines, key);
    if (at == nil) then
        return nil, ('no rows for %q'):format(key);
    end
    local depth = 0;
    for i = at, #lines do
        local line = lines[i];
        if (i > at and field(line, 'type') == row.type and field(line, 'label') == row.label) then
            if (pos ~= nil) then
                local set = ("pos = '%s'"):format(pos):gsub('%%', '%%%%');
                local n;
                line, n = line:gsub("pos%s*=%s*'[^']*'", set, 1);
                if (n == 0) then
                    line = line:gsub("(label%s*=%s*(['\"]).-%2)", '%1, ' .. set, 1);
                end
            end
            -- Old values out first, so the first '}' left is the row's own.
            line = line:gsub(',%s*xy%s*=%s*%b{}', ''):gsub(',%s*map%s*=%s*%d+', '');
            local head, tail = line:match('^(%s*{.-)(%s*}.*)$');
            if (head == nil) then
                return nil, ('%q: the row is not on one line'):format(row.label);
            end
            if (map ~= nil) then
                head = head .. (', map = %d'):format(map);
            end
            if (xy ~= nil) then
                head = head .. (', xy = { %.4f, %.4f }'):format(xy[1], xy[2]);
            end
            lines[i] = head .. tail;
            return join(lines, nl);
        end
        -- Braces inside a comment would throw the count off, so they go first.
        local code = line:gsub('%-%-.*$', '');
        local _, opens  = code:gsub('{', '');
        local _, closes = code:gsub('}', '');
        depth = depth + opens - closes;
        if (i > at and depth <= 0) then
            break;
        end
    end
    return nil, ('%q has no %s row %q'):format(key, tostring(row.type), tostring(row.label));
end

--[[
* Sets a zone map's 'span' in the source of lib/zonemaps.lua, on the line its
* entry opens on.  Returns the new source, or nil and why.
--]]
function G.patch_span(src, key, span)
    local lines, nl = split(src);
    for i, line in ipairs(lines) do
        if (keyed(line) == key) then
            local n = ('%d'):format(math.floor(span + 0.5));
            local out, hit = line:gsub('(span%s*=%s*)[%d%.]+', '%1' .. n, 1);
            if (hit == 0) then
                out, hit = line:gsub('(id%s*=%s*%d+%s*,)', '%1 span = ' .. n .. ',', 1);
            end
            if (hit == 0) then
                out, hit = line:gsub('(=%s*{)', '%1 span = ' .. n .. ',', 1);
            end
            if (hit == 0) then
                return nil, ('%q: no place for a span'):format(key);
            end
            lines[i] = out;
            return join(lines, nl);
        end
    end
    return nil, ('no zone map for %q'):format(key);
end

return G;
