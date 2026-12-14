--[[
* Self-check for tools/guides.lua, the in-game run that places the Survival
* Guide markers: which warps it takes, in what order, and what it writes to a
* row for a landing.  The warping and measuring need the game; this covers the
* decisions.  Run with any Lua 5.1+:
*     lua test/test_guides.lua
--]]

local M     = assert(loadfile('tools/guides.lua'))();
local G     = assert(loadfile('lib/zonegrid.lua'))();
local ZM    = assert(loadfile('lib/zonemaps.lua'))();
local WARPS = assert(loadfile('lib/warps.lua'))();

-- Uberwarp's file: one destination per line, the zone beside the alias.
local zones = M.parse_xml([[
<uberwarp>
    <!-- a comment with no alias -->
    <entry alias="Carpenters' Landing" bitflag="215" param="15" zone="2" posx="225.000000" />
    <entry alias="Bastok Mines" bitflag="190" param="1" zone="234" posx="20.000000" />
    <entry alias="Lower Delkfutt's Tower" bitflag="201" param="40" zone="184" />
</uberwarp>
]]);
assert(zones["Carpenters' Landing"] == 2 and zones['Bastok Mines'] == 234);
assert(zones["Lower Delkfutt's Tower"] == 184);

-- The plan: guide rows only, one destination per alias, the zone stood in last.
local warps = {
    ['Bastok Mines'] = {
        { type = 'home',  label = 'Home Point #1', pos = '(I-8)' },
        { type = 'guide', label = 'Survival Guide', pos = '(I-9)', xy = { 0.5, 0.5 } },
    },
    ["Carpenters' Landing"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)' },
    },
    ["Lower Delkfutt's Tower"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-10)' },
    },
    ['Delkfutt Tower'] = {
        { type = 'guide', label = 'Survival Guide (Lower)', pos = '(H-10)', zone = "Lower Delkfutt's Tower" },
    },
    ['Nowhere'] = {
        { type = 'guide', label = 'Survival Guide', pos = '(A-1)' },
    },
};
local plan = M.plan(warps, zones, 234);
assert(#plan == 4, #plan);
assert(plan[#plan].alias == 'Bastok Mines', 'the zone stood in goes last');
assert(plan[1].alias == "Carpenters' Landing");
for i, d in ipairs(plan) do
    assert(d.i == i);
end
local delk = plan[2];
assert(delk.alias == "Lower Delkfutt's Tower" and delk.zid == 184);
assert(#delk.rows == 2, 'two points, one warp');
assert(delk.rows[1].key == 'Delkfutt Tower' and delk.rows[1].label == 'Survival Guide (Lower)');
assert(delk.rows[2].key == "Lower Delkfutt's Tower");
assert(plan[3].alias == 'Nowhere' and plan[3].zid == nil, 'an alias Uberwarp lacks has no zone');
assert(#plan[4].rows == 1, 'the Home Point is not a guide');

-- What a landing writes, against the real zone maps.
local function decide(key, zid, floor, map)
    return M.decide({ key = key, label = 'Survival Guide', map = map }, zid, floor, ZM, G);
end

-- No zone map: written, and the row's map left as it was.
local w = decide('Cape Teriggan', 113, 0, nil);
assert(w.write and w.map == nil and w.note == 'no zone map');
w = decide('Cape Teriggan', 113, 0, 3);
assert(w.write and w.map == 3);

-- One sheet: written with no map, so long as that sheet is the floor stood on.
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
-- maps there are 1 and 14, so map 1 is taken to be that sheet.  Where the
-- sheet's number is one of the game's, a different floor is still refused.
local function decide_in(key, zid, floor, floors)
    return M.decide({ key = key, label = 'Survival Guide' }, zid, floor, ZM, G, floors);
end
w = decide_in('Dangruf Wadi', 191, 1, { [1] = true, [14] = true });
assert(w.write and w.map == nil and w.note:find('map 0'));
w = decide_in('Dangruf Wadi', 191, 1);
assert(not w.write, 'with no floors to go by, the numbers are compared');
w = decide_in('Beadeaux', 147, 2, { [1] = true, [2] = true, [3] = true });
assert(not w.write, 'the sheet is one of the game maps, and not this one');

-- The wrong zone is never written.
w = decide('Bastok Mines', 235, 0);
assert(not w.write and w.note:find('235'));

-- The real data: every guide row is in exactly one destination.
local rows = 0;
for _, list in pairs(WARPS) do
    for _, row in ipairs(list) do
        if (row.type == 'guide') then
            rows = rows + 1;
        end
    end
end
local planned, seen = 0, { };
for _, d in ipairs(M.plan(WARPS, { }, nil)) do
    assert(not seen[d.alias], d.alias);
    seen[d.alias] = true;
    planned = planned + #d.rows;
end
assert(planned == rows, ('%d of %d guide rows planned'):format(planned, rows));

print(('test_guides: ok (%d guide rows)'):format(rows));
