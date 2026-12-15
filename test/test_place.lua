--[[
* Self-check for tools/place.lua, which places every warp marker from the data
* files: how it reads the game's map table out of FFXiMain.dll, the Uberwarp
* xmls and the server's files, which spot each row takes, which map that spot
* is on and what it writes.  With the game, Uberwarp's xmls and the server
* beside this checkout, it also checks every row against the real files.  Run
* with any Lua 5.1+:
*     lua test/test_place.lua
--]]

local M     = assert(loadfile('tools/place.lua'))();
local G     = assert(loadfile('lib/zonegrid.lua'))();
local ZM    = assert(loadfile('lib/zonemaps.lua'))();
local WARPS = assert(loadfile('lib/warps.lua'))();

local function near(a, b) return math.abs(a - b) < 1e-9; end

-- The map table: 14-byte rows found by West Ronfaure, East Ronfaure and La
-- Theine Plateau in a row, read up to the row whose scale is 0.
local function i16(v)
    v = (v < 0) and v + 65536 or v;
    return string.char(v % 256, math.floor(v / 256));
end
local function row(zone, floor, place, scale, ox, oy, flags, file)
    return i16(zone) .. string.char(floor % 256, place, flags or 0, scale % 256, 0, 0) .. i16(file or 0)
        .. i16(ox) .. i16(oy);
end
local bytes = 'MZ junk \100\0\0 more junk'
    .. row(100, 0, 1, 1, -312, -248) .. row(101, 0, 1, 1, -200, -248) .. row(102, 0, 1, 1, -256, -248)
    .. row(68, 2, 2, 2, -256, -272, 0x21, 3) .. row(68, 1, 1, 2, -112, -416, 0, 7) .. row(68, 1, 3, 2, 0, 0)
    .. row(5, 0, 1, -3, -10, 20) .. row(0, 0, 0, 0, 0, 0) .. row(7, 0, 1, 1, 0, 0);
local T = assert(M.map_table(bytes));
assert(T.rows == 7, 'up to the row whose scale is 0');
assert(T.zones[7] == nil, 'nothing past the end');
assert(#T.zones[68].floors == 2, 'a map listed twice is kept once, the first');
assert(T.zones[68].floors[1].floor == 1 and T.zones[68].floors[2].floor == 2, 'in the game\'s order');
assert(T.zones[68].by_floor[1].ox == -112 and T.zones[68].by_floor[1].oy == -416);
assert(T.zones[5].floors[1].scale == 3, 'a negative scale is its size');
assert(T.zones[68].by_floor[1].file == 0x14C0 + 7, 'the file id, from the base flags 0 pick');
assert(T.zones[68].by_floor[2].file == 0xD02F + 3, 'only the low four bits of the flags pick the base');
assert(T.zones[100].by_floor[0].file == 0x14C0);
assert(M.map_table('no table here') == nil);

-- A spot on a map: u, v as fractions and the grid square <pos> gives.  The
-- Aydeewa Subterrane Survival Guide's landing, as the game measured it.
local u, v, g = M.on_map(T.zones[68].by_floor[2], 5.0, -89.98);
assert(u == 0.5039 and v == 0.6015 and g == '(H-10)', table.concat({ u, v, tostring(g) }, ' '));
assert(M.grid(T.zones[68].by_floor[2], 5000, 0) == nil, 'off the grid');

-- Floats from their bits, as abysseaconflux.xml keeps a landing.
assert(M.float(0x42800000) == 64 and M.float(0xC3F00000) == -480 and M.float(0) == 0);
assert(near(M.float(1144979457), 764.0000610351562));

-- Uberwarp's xmls: the spot, the landing and the menu option, when given.
local xml = M.parse_xml([[
<uberwarp>
    <!-- a comment with an alias="nothing" in it -->
    <!-- <entry alias="Commented Out" param="99" /> -->
    <!--
    <entry alias="Commented Over Lines" param="98" />
    -->
    <entry alias="Lufaise Meadows" bitflag="257" param="12" />
    <entry alias="Lufaise Meadows" bitflag="257" param="38" />
    <entry alias="Bastok Mines" bitflag="190" param="1" zone="234" posx="20.000000" posy="-1.5" posz="0.5" />
    <entry alias="1" bitflag="192" param="1" zone="132" posx="-480.0" posy="772.0" posz="0.4" landx="3287285761" landy="1144979457" landz="3201092813" landh="16129" />
</uberwarp>
]]);
assert(#xml == 4, 'only entries, and none commented out');
assert(xml[1].param == 12 and xml[1].x == nil and xml[1].zone == nil);
assert(xml[3].zone == 234 and xml[3].x == 20 and xml[3].y == -1.5 and xml[3].h == 0.5 and xml[3].lx == nil);
assert(near(xml[4].ly, 764.0000610351562) and xml[4].lx < -479 and xml[4].lx > -481);

-- The server's files.
local zones = M.parse_zones('xi.zone =\n{\n    UNKNOWN = 0,\n    IFRITS_CAULDRON = 205,\n    LA_THEINE_PLATEAU = 102,\n}\n');
assert(zones.IFRITSCAULDRON == 205 and zones[M.const("Ifrit's Cauldron")] == 205 and zones.UNKNOWN == 0);
local unity = M.parse_unity([[
local unityOptions =
{
    [1] =
    { -- Unity Warp
        [ 0] = {  176.000,  -20.002, -240.000,   7, xi.zone.EAST_RONFAURE           },
        [55] = {    9.500,   21.123,   87.500,   0, xi.zone.AYDEEWA_SUBTERRANE      },
    },

    [4] = -- Items
    {
        [ 2] = { 1, 1, 1, 10 },
    },
}
]]);
assert(unity[0].x == 176 and unity[0].y == -240 and unity[0].zone == 'EAST_RONFAURE', 'x, then the plane\'s other axis');
assert(unity[55].y == 87.5 and unity[2] == nil, 'the warp block only');
local tele = M.parse_teleports([[
    [ids.NYZUL_SP]              = {  222.798,   -0.500,   19.872,   0,  72 }, -- (R)
    [ids.MAAT]                  = {   11.000,    3.000,  117.000,   0, 243 },
]]);
assert(tele.NYZUL_SP.x == 222.798 and tele.NYZUL_SP.y == 19.872 and tele.NYZUL_SP.zid == 72);
assert(tele.MAAT.zid == 243);
local maws = M.parse_npcs([[
INSERT INTO `npc_list` VALUES (17195667,'Cavernous_Maw','Cavernous Maw',0,-557.900,0.001,637.846,32769,50);
INSERT INTO `npc_list` VALUES (17195668,'Cavernous_Mawx','Cavernous Maw',0,1,2,3,0);
INSERT INTO `npc_list` VALUES (17220154,'Cavernous_Maw','Cavernous Maw',96,95.344,-69.080,-580.008,32769);
]], 'Cavernous_Maw');
assert(#maws == 2, 'that name only');
assert(maws[1].zid == 102 and maws[1].x == -557.9 and maws[1].y == 637.846, 'the zone from the id');
assert(maws[2].zid == 108);

-- Each type's spot.
local d = {
    xml = {
        home  = M.parse_xml([[
            <entry alias="Bastok Mines" param="1" zone="234" posx="1" posy="2" posz="0" />
            <entry alias="Bastok Mines2" param="2" zone="234" posx="3" posy="4" posz="0" />
            <entry alias="Al Zahbi" param="67" zone="48" posx="0" posy="0" posz="0" />]]),
        guide = M.parse_xml('<entry alias="Bastok Mines" param="1" zone="234" posx="5" posy="6" posz="0" />'
                            .. '\n<entry alias="Al Zahbi" param="9" zone="48" posx="0" posy="0" posz="0" />'),
        unity = M.parse_xml('<entry alias="East Ronfaure" param="0" />\n<entry alias="Aydeewa Subterrane" param="55" />'
                            .. '\n<entry alias="Wrong Zone" param="0" />\n<entry alias="No Option" />'),
        conflux = xml,
    },
    zones = { EASTRONFAURE = 101, AYDEEWASUBTERRANE = 68, LATHEINEPLATEAU = 102, KONSCHTATHIGHLANDS = 108 },
    unity = unity, teleports = tele, maws = maws,
};
local function spot(type, label, key, extra)
    local r = { type = type, label = label };
    for k, val in pairs(extra or { }) do
        r[k] = val;
    end
    return M.spot(r, key, d);
end
local s = spot('home', 'Home Point #1', 'Bastok Mines');
assert(s.zid == 234 and s.x == 1 and s.y == 2, '#1 is the alias alone');
s = spot('home', 'Home Point #2 (M)', 'Bastok Mines');
assert(s.x == 3 and s.y == 4, '#2 is the alias with 2 on the end');
assert(s.name == 'Bastok Mines2', 'named as homepoint.xml names it, for M.FIXES');
assert(spot('home', 'Home Point #3', 'Bastok Mines') == nil);
assert(spot('home', 'Home Point #1', 'Al Zahbi') == nil, 'no place for it');
assert(spot('home', 'Home Point', 'Bastok Mines') == nil, 'no number');
s = spot('guide', 'Survival Guide', 'Other key', { zone = 'Bastok Mines' });
assert(s.zid == 234 and s.x == 5, 'the row\'s own zone is the alias');
assert(spot('guide', 'Survival Guide', 'Al Zahbi') == nil, 'a guide with no place');
s = spot('unity', 'Unity Concord', 'East Ronfaure');
assert(s.zid == 101 and s.x == 176 and s.y == -240);
assert(spot('unity', 'Unity Concord', 'Wrong Zone') == nil, 'a warp landing in another zone');
assert(select(2, spot('unity', 'Unity Concord', 'No Option')):find('no menu option'), 'an entry with no param');
assert(spot('unity', 'Unity Concord', 'Nowhere') == nil);
s = spot('abyssea', 'Abyssea - La Theine', 'La Theine Plateau');
assert(s.zid == 102 and s.x == -557.9);
assert(spot('abyssea', 'Abyssea - Tahrongi', 'Tahrongi Canyon') == nil, 'no maw');
s = spot('conflux', 'Conflux #1', 'La Theine Plateau', { zid = 132 });
assert(s.zid == 132 and near(s.y, 764.0000610351562), 'the landing, not the spot');
assert(spot('conflux', 'Conflux #2', 'La Theine Plateau', { zid = 132 }) == nil);
s = spot('runic', 'Nyzul Isle Staging Point', 'Alzadaal Undersea Ruins', { zone = 'Nyzul Isle' });
assert(s.zid == 72 and s.x == 222.798, 'NYZUL_SP');
assert(spot('runic', 'Mamool Ja Staging Point', 'Bhaflau Thickets', { zone = 'Mamool Ja' }) == nil);

-- Which map a spot is on.
local zone1 = { floors = { { floor = 0, scale = 1, ox = -256, oy = -256 } } };
zone1.by_floor = { [0] = zone1.floors[1] };
local f = M.floor_for({ }, { zid = 1, x = 0, y = 0 }, zone1, nil, G);
assert(f.floor == 0, 'the only map');
-- Two maps over the same ground, the second a square to the right.
local a, b = { floor = 1, scale = 5, ox = -256, oy = -256 }, { floor = 2, scale = 5, ox = -288, oy = -256 };
local zone2 = { floors = { a, b }, by_floor = { [1] = a, [2] = b } };
local here = { zid = 9, x = 0, y = 0 };
assert(M.grid(a, 0, 0) == '(H-8)' and M.grid(b, 0, 0) == '(I-8)');
assert(M.floor_for({ map = 2 }, here, zone2, nil, G).floor == 2, 'the row\'s own map');
assert(M.floor_for({ }, here, zone2, { id = 9, sheets = { { map = 1 } } }, G).floor == 1, 'the one sheet');
assert(M.floor_for({ pos = '(I-8)' }, here, zone2, nil, G).floor == 2, 'the map giving the row\'s square');
assert(M.floor_for({ pos = '(I-8)' }, here, zone2, { id = 9, sheets = { { map = 7 } } }, G).floor == 2,
       'a sheet that is none of the game\'s maps says nothing');
assert(M.floor_for({ }, here, zone2, nil, G) == nil, 'no way to tell');
assert(M.floor_for({ pos = '(A-1)' }, here, zone2, nil, G) == nil, 'no map gives that square');
assert(M.floor_for({ pos = '(A-1)', xy = { 0.5600, 0.5000 } }, here, zone2, nil, G).floor == 2,
       'no map gives the square: the marker it lands nearest, within M.NEAR');
assert(M.floor_for({ pos = '(A-1)', xy = { 0.9, 0.9 } }, here, zone2, nil, G) == nil, 'but not further');

-- What a spot writes, against the real zone maps.
local function decide(key, zid, floor, map)
    return M.decide({ key = key, map = map }, zid, floor, ZM, G);
end
-- No zone map: written, and the row's map left as it was.
local w = decide('Pso\'Xja', 9, 1, nil);
assert(w.write and w.map == nil and w.note == 'no zone map');
w = decide('Pso\'Xja', 9, 1, 3);
assert(w.write and w.map == 3);
-- One sheet: written with no map, so long as that sheet is the floor.
w = decide('Bastok Mines', 234, 0);
assert(w.write and w.map == nil);
w = decide('Beadeaux', 147, 1);
assert(w.write and w.map == nil);
w = decide('Beadeaux', 147, 2);
assert(not w.write and w.note:find('map 2'), 'a floor with no sheet is not written');
-- Several sheets of the zone: the map is the floor.
w = decide('Arrapago Reef', 54, 1);
assert(w.write and w.map == 1);
w = decide('Caedarva Mire', 79, 2, 1);
assert(w.write and w.map == 2, 'the floor wins over the map the row had');
w = decide('Caedarva Mire', 79, 3);
assert(not w.write);
-- Art numbered its own way: Dangruf Wadi's one sheet is 191_0, and the game's
-- maps there are 1 and 14, so map 1 is taken to be that sheet.
w = M.decide({ key = 'Dangruf Wadi' }, 191, 1, ZM, G, { [1] = true, [14] = true });
assert(w.write and w.map == nil and w.note:find('map 0'));
w = M.decide({ key = 'Dangruf Wadi' }, 191, 1, ZM, G);
assert(not w.write, 'with no floors to go by, the numbers are compared');
w = M.decide({ key = 'Beadeaux' }, 147, 2, ZM, G, { [1] = true, [2] = true, [3] = true });
assert(not w.write, 'the sheet is one of the game maps, and not this one');
-- The wrong zone is never written.
w = decide('Bastok Mines', 235, 0);
assert(not w.write and w.note:find('235'));

-- Placing rows: each row once, however many keys share it, and a spot the
-- data gets wrong fixed by M.FIXES.
local shared = { { type = 'guide', label = 'Survival Guide', zone = 'Bastok Mines', pos = '(H-8)' } };
local warps = {
    ['Bastok Mines']       = { { type = 'home', label = 'Home Point #2', pos = '(H-8)', xy = { 0.5012, 0.4984 } } },
    ['Half A']             = shared,
    ['Half B']             = shared,
    ['Aydeewa Subterrane'] = { { type = 'unity', label = 'Unity Concord', pos = '(H-10)' } },
};
d.maps = T;
d.maps.zones[234] = zone1;
d.zonemaps = { zones = { ['Aydeewa Subterrane'] = { id = 68, sheets = { { map = 2 } } } } };
d.zg = G;
d.zones.AYDEEWASUBTERRANE = 68;
local placed = M.place(warps, { home = true, guide = true, unity = true }, d);
assert(#placed == 3, 'the shared row once');
local by = { };
for _, r in ipairs(placed) do
    by[r.type] = r;
end
assert(by.home.write and by.home.u == 0.5012 and by.home.v == 0.4984 and by.home.moved == 0);
assert(not M.changes(by.home), 'already where the data puts it');
assert(by.guide.write and by.guide.key == 'Half A' and M.changes(by.guide), 'a row with no xy changes');
assert(by.unity.fixed and by.unity.grid == '(H-10)', 'M.FIXES: Aydeewa\'s Unity spot at -87.5');
assert(by.unity.u == 0.5074 and by.unity.v == 0.5996 and by.unity.map == nil, 'on the one sheet, no map written');
-- A fix is made only while the data gives its 'from': data already at 'to'
-- needs none, and data anywhere else leaves the row for the fix to be checked.
unity[55].y = -87.5;
placed = M.place(warps, { unity = true }, d);
assert(placed[1].write and not placed[1].fixed and placed[1].u == 0.5074, 'the data already right');
unity[55].y = 50;
placed = M.place(warps, { unity = true }, d);
assert(not placed[1].write and placed[1].note:find('M.FIXES'), 'the data moved: the fix is looked at again');
unity[55].y = 87.5;
-- A Home Point's fix goes by homepoint.xml's alias, 'Zone2' for #2.
local fixes = M.FIXES;
M.FIXES = { ['home|Bastok Mines2'] = { from = { x = 3, y = 4 }, to = { x = 1, y = 2 } } };
placed = M.place(warps, { home = true }, d);
assert(placed[1].fixed and placed[1].write and placed[1].u ~= 0.5012, 'fixed by the xml\'s alias');
M.FIXES = fixes;
placed = M.place(warps, { runic = true }, d);
assert(#placed == 0, 'only the types asked for');

-- With the real files beside this checkout: the map table out of the game's
-- DLL, and every row placed from the real data but Pso'Xja's crystal, which
-- isn't on any of the zone's maps the files can tell apart.  Each placed row
-- must be where lib/warps.lua already has it: tools/place.lua would change
-- nothing.
local function read(path)
    local fh = io.open(path, 'rb');
    if (fh == nil) then
        return nil;
    end
    local text = fh:read('*a');
    fh:close();
    return text;
end
local dll = read('../../../../Game/FINAL FANTASY XI/FFXiMain.dll');
local uw  = 'G:/VanaCore/resources/ashitahelper/uberwarp';
if (read(uw .. '/homepoint.xml') == nil) then
    uw = '../../../resources/ashitahelper/uberwarp';
end
local srv = '../../../../../catseyexi';
local checked = '';
if (dll ~= nil) then
    local real = assert(M.map_table(dll));
    local ay = real.zones[68];
    assert(#ay.floors == 7 and ay.by_floor[2].scale == 2 and ay.by_floor[2].ox == -256 and ay.by_floor[2].oy == -272,
           'Aydeewa Subterrane\'s map 2, as the running game gives it');
    assert(real.zones[102].by_floor[0].ox == -256 and real.zones[102].by_floor[0].oy == -248);
    -- The files tools/gamemaps.lua drew Kazham's and Fei'Yin's maps from.
    assert(real.zones[250].by_floor[0].file == 5682 and real.zones[204].by_floor[15].file == 5455);
    checked = (', and the game\'s map table (%d maps)'):format(real.rows);
    if (read(uw .. '/homepoint.xml') ~= nil and read(srv .. '/scripts/enum/zone.lua') ~= nil) then
        local function x(name) return M.parse_xml(read(uw .. '/' .. name)); end
        local all = { };
        for _, t in ipairs(M.TYPES) do
            all[t] = true;
        end
        local rows = M.place(WARPS, all, {
            xml       = { home = x('homepoint.xml'), guide = x('survivalguide.xml'),
                          unity = x('unitywarp.xml'), conflux = x('abysseaconflux.xml') },
            zones     = M.parse_zones(read(srv .. '/scripts/enum/zone.lua')),
            unity     = M.parse_unity(read(srv .. '/scripts/globals/unity.lua')),
            teleports = M.parse_teleports(read(srv .. '/scripts/globals/teleports.lua')),
            maws      = M.parse_npcs(read(srv .. '/sql/npc_list.sql'), 'Cavernous_Maw'),
            maps = real, zonemaps = ZM, zg = G,
        });
        local left, off = { }, { };
        for _, r in ipairs(rows) do
            if (not r.write) then
                table.insert(left, r.key .. ' ' .. r.label .. ': ' .. tostring(r.note));
            elseif (M.changes(r)) then
                table.insert(off, ('%s %s: the data puts it at %.4f, %.4f %s%s'):format(r.key, r.label, r.u, r.v,
                             r.grid, r.map and (' map ' .. r.map) or ''));
            end
        end
        assert(#left == 1 and left[1]:find('^Pso\'Xja Home Point #1'), table.concat(left, '\n'));
        assert(#off == 0, 'lib/warps.lua is not where the data puts these (run tools/place.lua):\n'
                          .. table.concat(off, '\n'));
        checked = checked .. (', the Uberwarp xmls and the server: %d rows placed, all where lib/warps.lua has them')
                             :format(#rows - 1);
    end
end

print('test_place: ok' .. (checked ~= '' and (' (with the DLL' .. checked .. ')') or ''));
