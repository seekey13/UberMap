--[[
* Self-check for tools/unity.lua, the in-game run that places the Unity Concord
* markers: what it reads of Uberwarp's unitywarp.xml, how it finds each
* destination's zone, which warps it plans, which NPC it takes for the Concord
* and how it reads a key item.  The warping and measuring need the game; this
* covers the decisions.  Run with any Lua 5.1+:
*     lua test/test_unity.lua
--]]

local M       = assert(loadfile('tools/unity.lua'))();
local WARPS   = assert(loadfile('lib/warps.lua'))();
local UNLOCKS = assert(loadfile('lib/unlocks.lua'))();

-- Uberwarp's file: an alias and the menu option it answers with.  A
-- destination listed twice is filed once, under its first option.
local aliases = M.parse_xml([[
<uberwarp>
    <!-- a comment with no alias -->
    <entry alias="East Ronfaure" param="0" />
    <entry alias="Lufaise Meadows" bitflag="257" param="12" />
    <entry alias="Ifrit's Cauldron" bitflag="259" param="31" />
    <entry alias="Lufaise Meadows" bitflag="257" param="38" />
</uberwarp>
]]);
assert(aliases['East Ronfaure'].param == 0 and aliases['East Ronfaure'].n == 1);
assert(aliases['East Ronfaure'].bitflag == nil, 'no bitflag: always offered');
assert(aliases['Lufaise Meadows'].param == 12 and aliases['Lufaise Meadows'].n == 2, 'the first of two');
assert(aliases['Lufaise Meadows'].bitflag == 257);
assert(aliases["Ifrit's Cauldron"].param == 31 and aliases["Ifrit's Cauldron"].bitflag == 259);

-- The server's warp table: each menu option's landing spot, turned to the
-- client's order (x, y the plane, z the height), the item block left out.
local spots = M.parse_server([[
local unityOptions =
{
    [1] =
    { -- Unity Warp
        [ 0] = {  176.000,  -20.002, -240.000,   7, xi.zone.EAST_RONFAURE           },
        [31] = {   80.000,    0.000,  259.000, 127, xi.zone.IFRITS_CAULDRON         },
    },

    [4] = -- Items (Item ID, askQuantity (0 = true), limitSize (99 = limit by accolades), cost)
    {
        [ 0] = { xi.item.REFRACTIVE_CRYSTAL,          0, 99, 15000 },
    },
}
]]);
assert(spots[0].x == 176 and spots[0].y == -240 and spots[0].z == -20.002, 'x, y the plane, z the height');
assert(spots[0].zone == 'EAST_RONFAURE' and spots[31].zone == 'IFRITS_CAULDRON');
assert(spots[1] == nil and spots[2] == nil, 'only the warp block');
assert(M.same_zone('IFRITS_CAULDRON', "Ifrit's Cauldron"));
assert(M.same_zone('THE_SANCTUARY_OF_ZITAH', "The Sanctuary of Zi'Tah"));
assert(not M.same_zone('EAST_RONFAURE', 'East Sarutabaruta'));

-- Zones by name, as the game spells them: no apostrophes.
local GAME = { ['east ronfaure'] = 101, ['ifrits cauldron'] = 205, ['lufaise meadows'] = 24 };
local function find(name)
    return GAME[name:lower()];
end
assert(M.zone_id(find, 'East Ronfaure') == 101);
assert(M.zone_id(find, "Ifrit's Cauldron") == 205, 'found with the apostrophe taken out');
assert(M.zone_id(find, 'Nowhere') == nil);

-- The plan: Unity rows only, one destination per alias, in name order.
local warps = {
    ["Ifrit's Cauldron"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(K-6)' },
    },
    ['East Ronfaure'] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-5)' },
        { type = 'unity', label = 'Unity Concord', pos = '(G-9)', xy = { 0.4, 0.5 } },
    },
    ['Lufaise Meadows'] = {
        { type = 'unity', label = 'Unity Concord', pos = '(K-8)' },
    },
    ['Lufaise West'] = {
        { type = 'unity', label = 'Unity Concord (West)', pos = '(K-8)', zone = 'Lufaise Meadows' },
    },
    ['Nowhere'] = {
        { type = 'unity', label = 'Unity Concord', pos = '(A-1)' },
    },
};
local keys = { ['Lufaise Meadows'] = { id = 781, name = 'boarding permit' } };
local plan = M.plan(warps, aliases, function (a) return M.zone_id(find, a); end, keys);
assert(#plan == 4, #plan);
assert(plan[1].alias == 'East Ronfaure' and plan[2].alias == "Ifrit's Cauldron", 'by name');
assert(plan[3].alias == 'Lufaise Meadows' and plan[4].alias == 'Nowhere');
for i, d in ipairs(plan) do
    assert(d.i == i);
end
assert(plan[1].zid == 101 and plan[1].param == 0 and plan[1].listed and plan[1].ki == nil);
assert(plan[1].bitflag == nil and plan[2].bitflag == 259);
assert(#plan[1].rows == 1 and plan[1].rows[1].xy[1] == 0.4, 'the guide row is not a Unity one');
assert(plan[2].zid == 205);
local luf = plan[3];
assert(luf.zid == 24 and luf.ki.id == 781, 'the key item it is gated on');
assert(#luf.rows == 2, 'two rows, one warp');
assert(luf.rows[1].key == 'Lufaise Meadows' and luf.rows[2].key == 'Lufaise West');
assert(luf.rows[2].label == 'Unity Concord (West)');
assert(plan[4].zid == nil and not plan[4].listed, 'a name neither the game nor Uberwarp has');

-- The Concord: by name, in the zone stood in (its server id says), with a
-- position, the nearest on the map plane.
local function id(zone, index)
    return 0x01000000 + zone * 4096 + index;
end
local me = { x = -88, y = -49 };
local c = M.concord({
    { name = 'Urbiolaine', id = id(230, 347), x = -88, y = -50.75, z = 1 },
    { name = 'Rolandienne', id = id(230, 348), x = -88, y = -49.5, z = 1 },
}, 230, me);
assert(c.name == 'Urbiolaine' and math.abs(c.d - 1.75) < 1e-9, 'the Concord, not the NPC nearer it');
assert(M.concord({ { name = 'Urbiolaine', id = id(231, 347), x = -88, y = -50, z = 1 } }, 230, me) == nil,
       'one left from the zone before');
assert(M.concord({ { name = 'Urbiolaine', id = id(230, 347), x = 0, y = 0, z = 0 } }, 230, me) == nil,
       'one with no position yet');
assert(M.concord({ { name = 'Igsli', id = id(230, 10), x = -88, y = -50, z = 1 } }, 230, me) == nil,
       'a Concord\'s name, in a zone it does not stand in');
c = M.concord({
    { name = 'Teldro-Kesdrodo', id = id(241, 1), x = 10, y = 0, z = 0 },
    { name = 'Yonolala', id = id(241, 2), x = 3, y = 4, z = 0 },
}, 241, { x = 0, y = 0 });
assert(c.name == 'Yonolala' and c.d == 5, 'the nearer of two');
assert(M.concord({ { name = 'Nunaarl Bthtrogg', id = id(256, 5), x = 1, y = 0, z = 0 } }, 256, { x = 0, y = 0 }),
       'a zone past 255');

-- Key items: bit n of the game's string.
local bits = string.rep('\0', 97) .. string.char(0x20) .. string.rep('\0', 15) .. string.char(0x20);
assert(M.has_bit(bits, 781), '781 is byte 97, bit 5');
assert(M.has_bit(bits, 909), '909 is byte 113, bit 5');
assert(not M.has_bit(bits, 780) and not M.has_bit(bits, 782));
assert(not M.has_bit('', 781) and not M.has_bit(nil, 781), 'no key items yet');

-- The real data: every Unity row is in exactly one destination, each alias is
-- one of Uberwarp's, and the key items are the map's own.
local rows = 0;
for _, list in pairs(WARPS) do
    for _, row in ipairs(list) do
        if (row.type == 'unity') then
            rows = rows + 1;
        end
    end
end
local f = io.open('../../../resources/ashitahelper/uberwarp/unitywarp.xml', 'rb');
local real = f and M.parse_xml(f:read('*a')) or nil;
if (f ~= nil) then
    f:close();
end
local planned, seen, gated = 0, { }, 0;
for _, d in ipairs(M.plan(WARPS, real or { }, function () return nil; end, UNLOCKS.UNITY_KEYS)) do
    assert(not seen[d.alias], d.alias);
    seen[d.alias] = true;
    planned = planned + #d.rows;
    if (real ~= nil) then
        assert(d.listed, d.alias .. ': not in unitywarp.xml');
    end
    if (d.ki ~= nil) then
        gated = gated + 1;
    end
end
assert(planned == rows, ('%d of %d Unity rows planned'):format(planned, rows));
assert(gated == 4, ('%d destinations gated on a key item'):format(gated));

-- With the server beside this checkout: every destination's menu option has a
-- landing spot there, in the zone its alias names, for --pos to stand on.
local sf = io.open('../../../../../catseyexi/scripts/globals/unity.lua', 'rb');
local server = sf and M.parse_server(sf:read('*a')) or nil;
if (sf ~= nil) then
    sf:close();
end
if (server ~= nil and real ~= nil) then
    for _, d in ipairs(M.plan(WARPS, real, function () return nil; end, UNLOCKS.UNITY_KEYS)) do
        local s = server[d.param];
        assert(s ~= nil, d.alias .. ': no landing spot under option ' .. tostring(d.param));
        assert(M.same_zone(s.zone, d.alias), d.alias .. ': the spot is in ' .. s.zone);
    end
end

print(('test_unity: ok (%d Unity rows%s%s)'):format(rows, real and ', checked against unitywarp.xml' or '',
                                                     server and ' and the server\'s landing spots' or ''));
