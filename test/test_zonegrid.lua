--[[
* Self-check for zone map placement: grid references to positions, which sheet
* a warp row is on, the fan for rows sharing a spot, and the data in
* lib/zonemaps.lua against points.lua and warps.lua.  Run with any Lua 5.1+:
*     lua test/test_zonegrid.lua
--]]

local G      = assert(loadfile('lib/zonegrid.lua'))();
local ZM     = assert(loadfile('lib/zonemaps.lua'))();
local WARPS  = assert(loadfile('lib/warps.lua'))();
local POINTS = assert(loadfile('lib/points.lua'))();

local function near(a, b, eps)
    return math.abs(a - b) < (eps or 1e-9);
end

-- Parsing: with or without the brackets, and nothing off the 15x15 grid.
local c, r = G.parse('(K-9)');
assert(c == 11 and r == 9);
c, r = G.parse('A-1');
assert(c == 1 and r == 1);
c, r = G.parse('(O-15)');
assert(c == 15 and r == 15);
for _, bad in ipairs({ '(P-8)', '(A-0)', '(H-16)', 'H8', '(h-8)', '', '(K-9', 42 }) do
    assert(G.parse(bad) == nil, ('parsed %q'):format(tostring(bad)));
end

-- Cell centres: A-1 is half a cell in from the border, H-8 is dead centre,
-- O-15 mirrors A-1.
local u, v = G.cell_uv(1, 1);
assert(near(u, 1 / 32 + 1 / 32) and near(v, 1 / 16));
u, v = G.cell_uv(8, 8);
assert(near(u, 0.5) and near(v, 0.5));
u, v = G.cell_uv(15, 15);
assert(near(u, 1 - 1 / 16) and near(v, 1 - 1 / 16));

-- Measured on the Remapster art for West Ronfaure at 1024px: column A's label
-- is centred at 64px and row 15's at 960px.
u, v = G.cell_uv(1, 15);
assert(near(u * 1024, 64) and near(v * 1024, 960));

-- An exact xy wins over the grid reference; neither leaves the row undrawn.
u, v = G.row_uv({ pos = '(H-8)', xy = { 0.1, 0.2 } });
assert(near(u, 0.1) and near(v, 0.2));
assert(G.row_uv({ label = 'nowhere' }) == nil);

-- The fan: one marker sits on its spot, more ring round it evenly.
local x, y = G.fan(1, 1, 20);
assert(x == 0 and y == 0);
x, y = G.fan(1, 4, 20);
assert(near(x, 0, 1e-9) and near(y, -20, 1e-9));
local sx, sy = 0, 0;
for i = 1, 5 do
    local fx, fy = G.fan(i, 5, 20);
    assert(near(math.sqrt(fx * fx + fy * fy), 20, 1e-9));
    sx, sy = sx + fx, sy + fy;
end
assert(near(sx, 0, 1e-9) and near(sy, 0, 1e-9));

-- Sheets and rows, on a made-up zone of two maps plus another zone's map.
local entry  = { id = 79, sheets = { { map = 1, name = 'Map 1' }, { map = 2 },
                                     { zone = 15, map = 0 } } };
local sheets = G.sheets(entry);
assert(#sheets == 3);
assert(sheets[1].key == '79_1' and sheets[1].file == '79_1.png' and sheets[1].grid == G.DEFAULT);
assert(sheets[3].key == '15_0' and sheets[3].zone == 15);
assert(G.zone_sheets(sheets, 79) == 2 and G.zone_sheets(sheets, 15) == 1);

local rows = {
    { label = 'a', pos = '(E-9)', map = 1 },
    { label = 'b', pos = '(G-6)', map = 2 },
    { label = 'c', pos = '(G-6)', map = 2 },
    { label = 'd', pos = '(H-8)', zid = 15 },
    { label = 'e', pos = '(H-8)', zid = 99 },   -- a zone with no sheet here
    { label = 'f', map = 2 },                  -- on a sheet, but no position
    { label = 'g', pos = '(B-2)' },            -- no map: first sheet of 79
};
assert(G.row_sheet(entry, sheets, rows[1]) == 1);
assert(G.row_sheet(entry, sheets, rows[2]) == 2);
assert(G.row_sheet(entry, sheets, rows[4]) == 3);
assert(G.row_sheet(entry, sheets, rows[5]) == nil);
assert(G.row_sheet(entry, sheets, rows[7]) == 1);

local counts = G.counts(entry, sheets, rows);
assert(counts[1] == 2 and counts[2] == 3 and counts[3] == 1 and counts.off == 1);

local lay = G.layout(entry, sheets, rows, 2);
assert(#lay == 2, 'the row with no position should not be drawn');
assert(lay[1].index == 2 and lay[2].index == 3);
assert(lay[1].fan_n == 2 and lay[2].fan_n == 2 and lay[1].fan_i ~= lay[2].fan_i);
lay = G.layout(entry, sheets, rows, 1);
assert(#lay == 2 and lay[1].fan_n == 1 and lay[2].fan_n == 1);
assert(#G.layout(entry, sheets, rows, 9) == 0);

-- The opening sheet: where the player stands, else the last one looked at,
-- else the entry's start, else the first.
assert(G.open_sheet(entry, sheets, '79_2', '15_0') == 2);
assert(G.open_sheet(entry, sheets, '200_0', '15_0') == 3);
assert(G.open_sheet(entry, sheets, nil, nil) == 1);
assert(G.open_sheet({ start = 2 }, sheets, nil, nil) == 2);
assert(G.open_sheet({ start = 7 }, sheets, nil, nil) == 1);
assert(G.open_sheet(entry, { }, nil, nil) == nil);

-- Where the player stands: only a zone with exactly one sheet here can say.
assert(G.here_key(sheets, 15) == '15_0');
assert(G.here_key(sheets, 79) == nil, 'two sheets of 79: the map index is unknown');
assert(G.here_key(sheets, 0) == nil and G.here_key(sheets, 200) == nil);

-- The panel: grouped by sheet in tab order, data order kept inside a sheet,
-- the rows on no sheet last, a header above each group.
local list, on, heads = G.panel(entry, sheets, rows);
local order = { };
for i, row in ipairs(list) do
    order[i] = row.label;
end
assert(table.concat(order) == 'agbcfde', table.concat(order));
assert(on[1] == 1 and on[3] == 2 and on[6] == 3 and on[7] == nil);
assert(heads[1] == 1 and heads[3] == 2 and heads[6] == 3 and heads[7] == 4);
assert(heads[2] == nil and heads[4] == nil);
-- The layout indexes the panel's own list, so a marker finds its row.
for _, m in ipairs(G.layout(entry, sheets, list, 2)) do
    assert(on[m.index] == 2);
end
-- One sheet with everything on it: no headers, the tab names it.
local one = { id = 5, sheets = { { map = 0 } } };
local _, _, h1 = G.panel(one, G.sheets(one), { { label = 'x' }, { label = 'y' } });
assert(next(h1) == nil);
-- One sheet and a row on none: both groups headed, or the stray reads as on it.
_, _, h1 = G.panel(one, G.sheets(one), { { label = 'x' }, { label = 'y', zid = 9 } });
assert(h1[1] == 1 and h1[2] == 2);

-- The editor's readout: the cell under u, v, and nothing in the border.
assert(G.uv_ref(G.cell_uv(11, 9)) == '(K-9)');
assert(G.uv_ref(G.cell_uv(1, 15)) == '(A-15)');
assert(G.uv_ref(0.01, 0.5) == nil and G.uv_ref(0.5, 0.99) == nil);

-- Writing a placement back: the one row's line changes, nothing else does.
local src = table.concat({
    '-- a comment with { a brace',
    'local shared = {',
    "    { type = 'home', label = 'Home Point #1', pos = '(G-7)', map = 1 },",
    "    { type = 'home', label = 'Home Point #2', pos = '(K-11)' },  -- kept",
    '};',
    '',
    'return {',
    '    ["Zone A"] = {',
    "        { type = 'home',  label = 'Home Point #1', pos = '(E-9)' },",
    "        { type = 'guide', label = 'Survival Guide', pos = '(G-6)', xy = { 0.1, 0.2 } },",
    '    },',
    '    ["Zone B"] = shared,',
    '    ["Zone C"] = {',
    "        { type = 'guide', label = 'Survival Guide', pos = '(A-1)' },",
    '    },',
    '};',
}, '\n') .. '\n';
local out = G.patch_row(src, 'Zone A', { type = 'guide', label = 'Survival Guide' },
                        nil, { 0.25, 0.5 });
assert(out ~= nil);
assert(out:find("label = 'Survival Guide', pos = '(G-6)', xy = { 0.2500, 0.5000 } },", 1, true),
       'the old xy should be replaced, not added to');
assert(select(2, out:gsub('xy =', '')) == 1);
assert(#out == #src + 6, 'only the numbers should have grown');
-- Through a shared list, keeping the comment after the row.
out = G.patch_row(src, 'Zone B', { type = 'home', label = 'Home Point #2' }, 2, { 0.5, 0.75 });
assert(out:find("pos = '(K-11)', map = 2, xy = { 0.5000, 0.7500 } },  -- kept", 1, true));
-- A map already there is replaced, and dropped when the zone is one map.
out = G.patch_row(src, 'Zone B', { type = 'home', label = 'Home Point #1' }, nil, { 0.5, 0.5 });
assert(out:find("pos = '(G-7)', xy = { 0.5000, 0.5000 } },", 1, true));
-- The row is looked for inside its own key's block and nowhere else.
out = G.patch_row(src, 'Zone C', { type = 'guide', label = 'Survival Guide' }, nil, { 0.1, 0.1 });
assert(out:find("pos = '(A-1)', xy = { 0.1000, 0.1000 } },", 1, true));
assert(out:find("pos = '(G-6)', xy = { 0.1, 0.2 } },", 1, true), 'Zone A was touched');
assert(G.patch_row(src, 'Zone C', { type = 'home', label = 'Home Point #1' }) == nil);
assert(G.patch_row(src, 'Zone D', { type = 'home', label = 'Home Point #1' }) == nil);
-- A grid reference: the row's own replaced, or put in after a label that has
-- none, whichever quotes the label is in.
out = G.patch_row(src, 'Zone A', { type = 'guide', label = 'Survival Guide' }, nil, { 0.25, 0.5 }, '(H-7)');
assert(out:find("label = 'Survival Guide', pos = '(H-7)', xy = { 0.2500, 0.5000 } },", 1, true));
assert(out:find("label = 'Home Point #1', pos = '(E-9)' },", 1, true), 'only that row');
local nopos = "return {\n    [\"Pso'Xja\"] = {\n        { type = 'home', label = \"Home Point #1\" },\n    },\n};\n";
out = G.patch_row(nopos, "Pso'Xja", { type = 'home', label = 'Home Point #1' }, 3, { 0.5, 0.5 }, '(%-1)');
assert(out:find("label = \"Home Point #1\", pos = '(%-1)', map = 3, xy = { 0.5000, 0.5000 } },", 1, true),
       'a % in the reference is kept as it is');
-- CRLF in, CRLF out.
local crlf = src:gsub('\n', '\r\n');
out = G.patch_row(crlf, 'Zone A', { type = 'home', label = 'Home Point #1' }, nil, { 0.5, 0.5 });
assert(out ~= nil and not out:find('[^\r]\n'));
-- And the real file: every row in it can be found again by the key it is under.
local real = assert(io.open('lib/warps.lua', 'rb')):read('*a');
for zone, list2 in pairs(WARPS) do
    for _, row in ipairs(list2) do
        assert(G.patch_row(real, zone, row, nil, { 0.5, 0.5 }) ~= nil,
               ('%s: %q cannot be written back'):format(zone, row.label));
    end
end

-- The span: replaced where it is set, put in after the id where it is not.
local zsrc = table.concat({
    'return {',
    '    zones = {',
    '        ["Zone A"] = { id = 79, span = 120, sheets = {',
    '        ["Zone B"] = { id = 238, start = 1, sheets = {',
    '    },',
    '};',
}, '\n') .. '\n';
out = G.patch_span(zsrc, 'Zone A', 141.6);
assert(out:find('["Zone A"] = { id = 79, span = 142, sheets = {', 1, true));
out = G.patch_span(zsrc, 'Zone B', 90);
assert(out:find('["Zone B"] = { id = 238, span = 90, start = 1, sheets = {', 1, true));
assert(G.patch_span(zsrc, 'Zone C', 90) == nil);
local zreal = assert(io.open('lib/zonemaps.lua', 'rb')):read('*a');
for label in pairs(ZM.zones) do
    local patched = assert(G.patch_span(zreal, label, 133));
    local data = assert((loadstring or load)(patched))();
    assert(data.zones[label].span == 133, label);
end

-- Every grid reference in warps.lua parses and lands inside the map.
local refs = 0;
for zone, list in pairs(WARPS) do
    for i, row in ipairs(list) do
        if (row.pos ~= nil) then
            local ru, rv = G.row_uv(row, ZM.grid);
            assert(ru ~= nil, ('%s[%d]: %q is off the grid'):format(zone, i, row.pos));
            assert(ru > 0 and ru < 1 and rv > 0 and rv < 1);
            refs = refs + 1;
        end
        assert(row.map == nil or (type(row.map) == 'number' and row.map >= 0
                                  and row.map == math.floor(row.map)),
               ('%s[%d]: bad map %q'):format(zone, i, tostring(row.map)));
        -- The editor's exact spot, when it has set one: u, v across the art.
        assert(row.xy == nil or (type(row.xy) == 'table' and #row.xy == 2
                                 and row.xy[1] >= 0 and row.xy[1] <= 1
                                 and row.xy[2] >= 0 and row.xy[2] <= 1),
               ('%s[%d]: bad xy'):format(zone, i));
    end
end
assert(refs > 200);

-- The data file: every key is a point on the map with warps, every sheet has
-- something on it, and a zone drawn as more than one sheet has every row say
-- which -- one left to the default would silently land on the first map, which
-- is how Caedarva's Survival Guide ended up on the wrong island in the plan.
local labels = { };
for _, ic in ipairs(POINTS.points or { }) do
    labels[ic.label] = true;
end
for _, g in ipairs(POINTS.groups or { }) do
    for _, ic in ipairs(g.icons or { }) do
        labels[ic.label] = true;
    end
end

assert(type(ZM.zones) == 'table' and type(ZM.span) == 'number' and ZM.span > 0);
local entries = 0;
for label, e in pairs(ZM.zones) do
    assert(labels[label], ('zonemaps: %q is not a point label'):format(label));
    assert(WARPS[label], ('zonemaps: %q has no warps'):format(label));
    assert(type(e.id) == 'number' and e.id > 0, ('zonemaps: %q bad id'):format(label));
    assert(e.span == nil or (type(e.span) == 'number' and e.span > 0));
    local sh = G.sheets(e, ZM.grid);
    assert(#sh > 0, ('zonemaps: %q has no sheets'):format(label));
    local keys = { };
    for _, s in ipairs(sh) do
        assert(not keys[s.key], ('zonemaps: %q lists %s twice'):format(label, s.key));
        keys[s.key] = true;
    end
    assert(e.start == nil or sh[e.start] ~= nil, ('zonemaps: %q bad start'):format(label));

    local n = G.counts(e, sh, WARPS[label]);
    for i, s in ipairs(sh) do
        assert(n[i] > 0, ('zonemaps: %q sheet %s has no warps on it'):format(label, s.key));
    end
    for i, row in ipairs(WARPS[label]) do
        local zone = row.zid or e.id;
        if (G.zone_sheets(sh, zone) > 1) then
            assert(row.map ~= nil,
                   ('%s[%d] %q: zone %d is %d sheets, the row needs a map')
                   :format(label, i, row.label, zone, G.zone_sheets(sh, zone)));
        end
        if (row.map ~= nil) then
            assert(G.row_sheet(e, sh, row) ~= nil,
                   ('%s[%d] %q: map %d is not one of its sheets'):format(label, i, row.label, row.map));
        end
    end
    entries = entries + 1;
end

-- The pilot set, checked against the art: Caedarva's Home Point and Azouph
-- portal on map 1, its Survival Guide and Dvucca portal on map 2; Windurst
-- Waters' Home Point #3 alone on the south half.
local function sheet_of(label, row_label)
    local e  = ZM.zones[label];
    local sh = G.sheets(e, ZM.grid);
    for _, row in ipairs(WARPS[label]) do
        if (row.label == row_label) then
            return sh[G.row_sheet(e, sh, row)].key;
        end
    end
end
assert(sheet_of('Caedarva Mire', 'Home Point #1') == '79_1');
assert(sheet_of('Caedarva Mire', 'Survival Guide') == '79_2');
assert(sheet_of('Caedarva Mire', 'Azouph Isle Staging Point') == '79_1');
assert(sheet_of('Caedarva Mire', 'Dvucca Isle Staging Point') == '79_2');
assert(sheet_of('North Windurst Waters', 'Home Point #3') == '238_2');
assert(sheet_of('South Windurst Waters', 'Home Point #1 (E)') == '238_1');
assert(sheet_of('Konschtat Highlands', 'Conflux #4') == '15_0');
assert(sheet_of('Konschtat Highlands', 'Unity Concord') == '108_0');
-- And the multi-map zones past the pilot, each picked by the numbered crystal
-- or icon drawn at the row's grid reference.
assert(sheet_of('Tavnazian Safehold', 'Home Point #1') == '26_2');
assert(sheet_of('Tavnazian Safehold', 'Home Point #2') == '26_3');
assert(sheet_of('Tavnazian Safehold', 'Home Point #3') == '26_1');
assert(sheet_of('Tavnazian Safehold', 'Survival Guide') == '26_2');
assert(sheet_of('Arrapago Reef', 'Survival Guide') == '54_1');
assert(sheet_of('Arrapago Reef', 'Ilrusi Atoll Staging Point') == '54_10');
assert(sheet_of('Castle Zvahl Keep', 'Home Point #1') == '162_4');
-- The Unity Concords that land past the map the zone's other warps are on, each
-- picked by the map title Remapster draws and bg-wiki's Unity Warp column.
-- Unity Concords are not drawn, so the square was checked for the passage or
-- zone line the warp lands beside: Caedarva's at the way into Alzadaal.
assert(sheet_of('Caedarva Mire', 'Unity Concord') == '79_4');
assert(sheet_of('Gustav Tunnel', 'Survival Guide') == '212_1');
assert(sheet_of('Gustav Tunnel', 'Unity Concord') == '212_2');
assert(sheet_of('Kuftal Tunnel', 'Survival Guide') == '174_1');
assert(sheet_of('Kuftal Tunnel', 'Unity Concord') == '174_2');
assert(sheet_of('Sea Serpent Grotto', 'Survival Guide') == '176_1');
assert(sheet_of('Sea Serpent Grotto', 'Unity Concord') == '176_4');
assert(sheet_of('Temple of Uggalepih', 'Survival Guide') == '159_1');
assert(sheet_of('Temple of Uggalepih', 'Unity Concord') == '159_2');
-- Garlaige's Unity warp was taken in game: it lands on the game's map 16,
-- Remapster's 200_16, which the art titles Map #4.
assert(sheet_of('Garlaige Citadel', 'Survival Guide') == '200_1');
assert(sheet_of('Garlaige Citadel', 'Unity Concord') == '200_16');
-- And the ones that share their zone's only sheet: Bostaunieux's Map #2 is
-- Remapster's 167_16, the one its Survival Guide is already on.
assert(sheet_of('Bostaunieux Oubliette', 'Unity Concord') == '167_16');
assert(sheet_of('Alzadaal Undersea Ruins', 'Unity Concord') == '72_5');
assert(sheet_of('Aydeewa Subterrane', 'Unity Concord') == '68_2');
assert(sheet_of('The Boyahda Tree', 'Unity Concord') == '153_2');
-- The game's own maps, for the points Remapster has none of.  Fei'Yin's three
-- maps share one grid, so the data puts Home Point #2 in (I-5) on all of
-- them; map 15 is the one that draws the passage it stands in.
assert(sheet_of("Fei'Yin", 'Home Point #1') == '204_1');
assert(sheet_of("Fei'Yin", 'Home Point #2') == '204_15');
-- Carpenters' Landing's map 0 is an untitled copy of map 1, the one the game lists.
assert(sheet_of("Carpenters' Landing", 'Survival Guide') == '2_1');
-- Ordelle's Caves' maps 1, 14 and 15 share one grid; map 1 draws the passage
-- the Survival Guide stands in, by the way out to La Theine.
assert(sheet_of("Ordelle's Caves", 'Survival Guide') == '193_1');
assert(sheet_of("Ifrit's Cauldron", 'Home Point #1') == '205_18');
assert(sheet_of("Ifrit's Cauldron", 'Survival Guide') == '205_4');
assert(sheet_of("Ifrit's Cauldron", 'Unity Concord') == '205_3');
assert(sheet_of('Quicksand Caves', 'Home Point #1') == '208_4');
assert(sheet_of('Quicksand Caves', 'Home Point #2') == '208_1');
assert(sheet_of('Den of Rancor', 'Home Point #2') == '160_6');
assert(sheet_of('Den of Rancor', 'Unity Concord') == '160_2');

-- The art ships with the addon now, so a sheet listed with no file behind it
-- is a mistake, not a zone still waiting for art: it would drop its tab and
-- strand its rows under "Not on these maps".
local files = 0;
for label, e in pairs(ZM.zones) do
    for _, s in ipairs(G.sheets(e, ZM.grid)) do
        local path = ('assets/%s/%s'):format(ZM.dir, s.file);
        local f = io.open(path, 'rb');
        assert(f, ('zonemaps: %q sheet %s has no art at %s'):format(label, s.key, path));
        assert(f:read(8) == '\137PNG\r\n\26\n', ('%s is not a PNG'):format(path));
        f:close();
        files = files + 1;
    end
end
assert(G.open_sheet(ZM.zones['South Windurst Waters'],
                    G.sheets(ZM.zones['South Windurst Waters'])) == 2);

print(('test_zonegrid: ok (%d grid references, %d zone map entries, %d sheets of art)'):format(refs, entries, files));
