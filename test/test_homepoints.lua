--[[
* Self-check for tools/homepoints.lua, the in-game run that places the Home
* Point markers on their crystals: what it reads of Uberwarp's homepoint.xml,
* which zones it visits with which stops, which NPCs it takes for crystals and
* which stops it skips.  The moving and measuring need the game; this covers
* the decisions.  Run with any Lua 5.1+:
*     lua test/test_homepoints.lua
--]]

local M     = assert(loadfile('tools/homepoints.lua'))();
local WARPS = assert(loadfile('lib/warps.lua'))();

-- Uberwarp's file: a spot per home point, posx, posy on the map plane and posz
-- the height.  Al Zahbi's, at 0, 0, 0, has no place and is left out.
local entries = M.parse_xml([[
<uberwarp>
    <!-- a comment with no alias -->
    <entry alias="Ru'Aun Gardens2" bitflag="1" param="60" zone="130" posx="-312.000000" posy="-422.000000" posz="-42.011894" landx="0" />
    <entry alias="Ru'Aun Gardens" bitflag="1" param="59" zone="130" posx="5.000000" posy="526.000000" posz="-42.017708" landx="0" />
    <entry alias="Riverne - Site #A01" bitflag="1" param="84" zone="30" posx="187.000000" posy="361.000000" posz="1.024996" />
    <entry alias="Al Zahbi" bitflag="1" param="67" zone="48" posx="0.000000" posy="0.000000" posz="0.000000" />
    <entry alias="Southern San d'Oria" bitflag="96" param="0" zone="230" posx="-85.468002" posy="-66.454002" posz="1.000000" />
</uberwarp>
]]);
assert(#entries == 4, #entries);
local ru = entries[1];
assert(ru.alias == "Ru'Aun Gardens2" and ru.zone == 130);
assert(ru.x == -312 and ru.y == -422 and math.abs(ru.z + 42.011894) < 1e-6, 'x, y the plane, z the height');

-- Names: a numbered alias is its zone's too, and '#' doesn't count.
local ids = M.zone_ids(entries);
assert(ids[M.norm("Ru'Aun Gardens")] == 130);
assert(ids[M.norm('Riverne - Site A01')] == 30, 'Riverne - Site #A01');
assert(ids[M.norm('riverne - site #a01')] == 30, 'any case');
assert(ids[M.norm('Riverne - Site #A0')] == nil, 'a number that is part of the name is kept');
assert(ids[M.norm('Al Zahbi')] == nil);

assert(M.number('Home Point #3 (M)') == 3);
assert(M.number('Home Point #12') == 12);
assert(M.number('Home Point #1 (Upper)') == 1);
assert(M.number('Survival Guide') == nil);

-- The plan: home rows only, a zone visited once, the zone stood in first.
local shared = {
    { type = 'home', label = 'Home Point #1', pos = '(H-4)', zone = "Ru'Aun Gardens" },
};
local warps = {
    ["Ru'Aun Gardens"] = {
        { type = 'home',  label = 'Home Point #2', pos = '(E-7)', xy = { 0.5, 0.5 } },
        { type = 'guide', label = 'Survival Guide', pos = '(H-11)' },
    },
    ['Ru North']                = shared,
    ['Ru South']                = shared,
    ['Riverne - Site A01']      = { { type = 'home', label = 'Home Point #1', zone = 'Riverne - Site A01' } },
    ["Southern San d'Oria"]     = { { type = 'home', label = 'Home Point #1 (E)', pos = '(G-10)' } },
    ['Nowhere']                 = { { type = 'home', label = 'Home Point #1' } },
    ['Odd']                     = { { type = 'home', label = 'Crystal', zone = 'Riverne - Site A01' } },
};
local plan, lost = M.plan(warps, entries, 230);
assert(#plan == 3, #plan);
assert(plan[1].name == "Southern San d'Oria" and plan[1].zid == 230, 'the zone stood in goes first');
assert(plan[2].name == 'Riverne - Site A01' and plan[3].zid == 130, 'then by name');
for i, z in ipairs(plan) do
    assert(z.i == i);
end
local ruz = plan[3];
assert(#ruz.rows == 2, 'a list two keys share is visited once');
assert(ruz.rows[1].key == 'Ru North' or ruz.rows[2].key == 'Ru North', 'under the first key');
assert(#ruz.stops == 2 and ruz.stops[1].alias == "Ru'Aun Gardens", 'stops by alias');
assert(#lost == 2, #lost);
for _, r in ipairs(lost) do
    assert((r.key == 'Nowhere' and r.note:find('no home point')) or (r.key == 'Odd' and r.note:find('number')));
end

-- Crystals: 'Home Point #N' NPCs of the zone, told apart by their server id.
local function id(zone, index)
    return 0x01000000 + zone * 4096 + index;
end
local seen = M.crystals({
    { name = 'Home Point #1', id = id(230, 135), x = -85.47, y = -66.45, z = 1 },
    { name = 'Home Point #3', id = id(230, 137), x = 140, y = 123, z = -2 },
    { name = 'Home Point #2', id = id(231, 140), x = 10, y = 95, z = 0 },    -- the zone before
    { name = 'Home Point #4', id = id(230, 138), x = 0, y = 0, z = 0 },      -- no position yet
    { name = 'Home Point #1 Clerk', id = id(230, 200), x = 1, y = 1, z = 1 },
    { name = 'Urbiolaine', id = id(230, 347), x = -88, y = -50.75, z = 1 },
    { id = id(230, 9), x = 1, y = 1, z = 1 },
}, 230);
assert(#seen == 2, #seen);
assert(seen[1].n == 1 and seen[1].x == -85.47 and seen[2].n == 3);
assert(#M.crystals({ { name = 'Home Point #1', id = id(257, 1), x = 1, y = 1, z = 1 } }, 257) == 1, 'zones past 255');

-- Stops: each once, and none whose crystal was already seen from elsewhere.
M.list = plan;
local z = ruz;
z.found[1] = { n = 1, x = 5.5, y = 525, z = -42 };     -- within NEAR of the 'Ru'Aun Gardens' stop
local s = M.next_stop(z.i);
assert(s.alias == "Ru'Aun Gardens2" and s.k == 2 and s.x == -312, 'the first stop is skipped');
assert(M.next_stop(z.i).done, 'and the second is not stood on twice');
z.found, z.visited = { }, { };
assert(M.next_stop(z.i).alias == "Ru'Aun Gardens");

-- Past the xml's stops: a crystal still missing is looked for where its row's
-- marker is, carried back off the map; a row with no marker can't be.  A stand
-- for the game's map table: 512 units to the map, 1 yalm to the unit, the
-- map's centre at 0, 0.
M.md = {
    SIZE     = 512,
    floor    = function (zone, map) return (zone == 130) and { map = map or 0 } or nil; end,
    to_world = function (f, mx, my) return mx - 256, 256 - my; end,
};
z.found = { [1] = { n = 1, x = 5, y = 526, z = -42 } };
s = M.row_stop(z.i, -40);
assert(s.alias == "Home Point #2's marker", s.alias);
assert(s.x == 0 and s.y == 0 and s.z == -40, 'xy 0.5, 0.5 is the middle; the height is the one given');
assert(M.row_stop(z.i, -40).done, 'each row once, and #1 was found');
plan[2].found, plan[2].tried = { }, nil;
assert(M.row_stop(plan[2].i, 0).done, 'a row with no marker has nowhere to look');

-- The real data: every home row is planned exactly once or reported, and every
-- one has a number.
local rows, distinct = 0, { };
for _, list in pairs(WARPS) do
    for _, row in ipairs(list) do
        if (row.type == 'home' and not distinct[row]) then
            distinct[row] = true;
            rows = rows + 1;
            assert(M.number(row.label), row.label);
        end
    end
end
local planned = 0;
for _, zone in ipairs((M.plan(WARPS, { }, nil))) do
    planned = planned + #zone.rows;
end
assert(planned == 0, 'with no xml, no zone has an id');

-- With the real xml, when this checkout sits in VanaCore's tree.
local xml = io.open('../../../resources/ashitahelper/uberwarp/homepoint.xml', 'rb');
if (xml ~= nil) then
    local real = M.parse_xml(xml:read('*a'));
    xml:close();
    local zones, gone = M.plan(WARPS, real, nil);
    planned = 0;
    for _, zone in ipairs(zones) do
        planned = planned + #zone.rows;
        assert(#zone.stops > 0, zone.name);
    end
    for _, r in ipairs(gone) do
        print(('  not planned: %s %s: %s'):format(r.key, r.label, r.note));
    end
    assert(planned + #gone == rows, ('%d + %d of %d home rows'):format(planned, #gone, rows));
    assert(#gone == 0, 'every home row has a zone in homepoint.xml');
    print(('test_homepoints: ok (%d home rows in %d zones, %d spots)'):format(rows, #zones, #real));
else
    print(('test_homepoints: ok (%d home rows; homepoint.xml not found, real plan not checked)'):format(rows));
end
