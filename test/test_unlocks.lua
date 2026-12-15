--[[
* Self-check for lib/unlocks.lua, the bit test behind a red warp row.
*
* Two things can go wrong quietly here.  The bit maths can land on the wrong
* byte, which reads back somebody else's destination; and an alias in
* lib/warps.lua can stop matching the name Uberwarp files that destination
* under, which loses the unlock test and the /uw with it.  Both are checked,
* the second against the real Uberwarp data when this is run from inside an
* Ashita install and skipped when it is not.  Run with any Lua 5.1+:
*     lua test/test_unlocks.lua
--]]

local unlocks = assert(loadfile('lib/unlocks.lua'))();

local fails = 0;
local function check(name, got, want)
    if (got ~= want) then
        print(('FAIL %s: got %s, wanted %s'):format(name, tostring(got), tostring(want)));
        fails = fails + 1;
    end
end

-- A 64 byte mask block with every bit down, so a test can raise just the one
-- it means.  Indexed from 1, the way Ashita hands the array back.
local function blank()
    local m = {};
    for i = 1, 64 do m[i] = 0; end
    return m;
end

--[[
* Rows copied from the shipped Uberwarp files, with the bases they are counted
* from: Home Points 96, Survival Guides 160.  Enough of each to catch a base or
* a byte that has slipped, including the ends of both blocks.
--]]
local HP_XML = [[
<uberwarp>
    <entry alias="Southern San d'Oria" bitflag="96" param="0" />
    <entry alias="Southern San d'Oria2" bitflag="97" param="1" />
    <entry alias="Bastok Mines" bitflag="105" param="9" />
    <entry alias="Tavnazian Safehold" bitflag="160" param="64" />
    <entry alias="Uleguerand Range" bitflag="172" param="76" />
    <entry alias="Misareaux Coast" bitflag="213" param="117" />
    <entry alias="Riverne - Site #B01" bitflag="169" param="73" />
    <entry alias="Nowhere In Particular" param="200" />
</uberwarp>
]];

local SG_XML = [[
<uberwarp>
    <entry alias="West Ronfaure" bitflag="160" param="6" />
    <entry alias="Valkurm Dunes" bitflag="161" param="11" />
    <entry alias="Lufaise Meadows" bitflag="176" param="66" />
    <entry alias="Carpenters' Landing" bitflag="215" param="15" />
    <entry alias="Misareaux Coast" bitflag="217" param="67" />
</uberwarp>
]];

-- The byte and bit each of those should land on, worked out by hand.  A Home
-- Point's bit number is its own index, so byte = index / 8 from the top of the
-- block; a Survival Guide's is (group - 1) * 32 + groupIndex - 1, and its block
-- starts sixteen bytes in.
local hp = unlocks.parse(HP_XML, 96, 0);
local sg = unlocks.parse(SG_XML, 160, 16);

check('hp first byte',   hp["Southern San d'Oria"].byte,  0);
check('hp first mask',   hp["Southern San d'Oria"].mask,  1);
check('hp second mask',  hp["Southern San d'Oria2"].mask, 2);
check('hp 9 byte',       hp['Bastok Mines'].byte,         1);
check('hp 9 mask',       hp['Bastok Mines'].mask,         2);
check('hp 64 byte',      hp['Tavnazian Safehold'].byte,   8);
check('hp 64 mask',      hp['Tavnazian Safehold'].mask,   1);
check('hp 76 byte',      hp['Uleguerand Range'].byte,     9);
check('hp 76 mask',      hp['Uleguerand Range'].mask,     16);
check('hp 117 byte',     hp['Misareaux Coast'].byte,      14);
check('hp 117 mask',     hp['Misareaux Coast'].mask,      32);
-- No bitflag at all, so nothing to gate on.
check('hp flagless',     hp['Nowhere In Particular'],     nil);
-- Filed under both spellings: Uberwarp writes the hash, the /uw that works
-- leaves it out, and the same bit has to answer either way.
check('hp hashed byte',  hp['Riverne - Site #B01'].byte,  9);
check('hp hashed mask',  hp['Riverne - Site #B01'].mask,  2);
check('hp unhashed',     hp['Riverne - Site B01'].mask,   2);
-- Home Points stop at byte 15; Survival Guides pick up at 16.
check('sg first byte',   sg['West Ronfaure'].byte,        16);
check('sg first mask',   sg['West Ronfaure'].mask,        1);
check('sg second mask',  sg['Valkurm Dunes'].mask,        2);
check('sg 16 byte',      sg['Lufaise Meadows'].byte,      18);
check('sg 16 mask',      sg['Lufaise Meadows'].mask,      1);
check('sg 55 byte',      sg["Carpenters' Landing"].byte,  22);
check('sg 55 mask',      sg["Carpenters' Landing"].mask,  128);
check('sg 57 byte',      sg['Misareaux Coast'].byte,      23);
check('sg 57 mask',      sg['Misareaux Coast'].mask,      2);

-- Every parsed row inside the block its type owns.  A byte past the end would
-- be reading somebody else's flags.
for alias, b in pairs(hp) do
    check('hp block ' .. alias, b.byte >= 0 and b.byte <= 15, true);
end
for alias, b in pairs(sg) do
    check('sg block ' .. alias, b.byte >= 16 and b.byte <= 31, true);
end

-- known() against a real block.  Loaded through the module's own reader so the
-- lookup runs the same way it does in game.
local dir = 'test/';
local function write(name, text)
    local fh = assert(io.open(dir .. name, 'w'));
    fh:write(text);
    fh:close();
end
write('homepoint.xml', HP_XML);
write('survivalguide.xml', SG_XML);
unlocks.load(dir);
os.remove(dir .. 'homepoint.xml');
os.remove(dir .. 'survivalguide.xml');

local masks = blank();
check('nothing registered',   unlocks.known('home', 'Uleguerand Range', masks), false);
masks[10] = 16;  -- byte 9, bit 4: Uleguerand Range #1
check('that one registered',  unlocks.known('home', 'Uleguerand Range', masks), true);
check('and not its neighbour',
      unlocks.known('home', "Southern San d'Oria", masks), false);
-- The same bit number in the Survival Guide block, to catch the two blocks
-- being read off one another.
masks = blank();
masks[19] = 1;   -- byte 18, bit 0: the Lufaise Meadows guide
check('guide registered',     unlocks.known('guide', 'Lufaise Meadows', masks), true);
check('home of that name is not',
      unlocks.known('home', 'Misareaux Coast', masks), false);

--[[
* unlocks.read_packet against a packet built to the server's own layout: a 4
* byte header, the type word, a size word, then the Home Point masks and the
* Survival Guide masks.  An offset out by one here would read every destination
* off its neighbour, which is the kind of wrong that still looks plausible on
* screen.
--]]
-- Uleguerand Range #1 is Home Point index 76: byte 9 of the block, bit 4.  Its
-- Survival Guide opposite number, Lufaise Meadows, is byte 18, bit 0.
local body = {};
for i = 1, 64 do body[i] = string.char(0); end
body[10] = string.char(16);
body[19] = string.char(1);
local packet = string.char(0x63, 0x00, 0x00, 0x00)   -- header
            .. string.char(6, 0)                     -- type 6
            .. string.char(68, 0)                    -- size of the data
            .. table.concat(body);

local got = unlocks.read_packet(packet);
check('packet read',        got ~= nil,                                 true);
check('packet home bit',    unlocks.known('home', 'Uleguerand Range', got),  true);
check('packet guide bit',   unlocks.known('guide', 'Lufaise Meadows', got),  true);
check('packet leaves rest', unlocks.known('home', 'Bastok Mines', got),      false);
-- Anything that is not type 6 is somebody else's data in the same packet id.
check('wrong type ignored',
      unlocks.read_packet(string.char(0x63, 0, 0, 0, 5, 0, 68, 0) .. packet:sub(9)), nil);

-- Everything doubtful stays travellable: a wrong 'no' takes a warp away from
-- somebody who owns it, and there is no way past it from the map.
check('no masks yet',   unlocks.known('home', 'Uleguerand Range', nil),      true);
check('short block',    unlocks.known('home', 'Uleguerand Range', { 0 }),    true);
check('unlisted alias', unlocks.known('home', 'Somewhere Else', blank()),    true);
check('flagless row',   unlocks.known('home', 'Nowhere In Particular', blank()), true);
check('unity never gated',
      unlocks.known('unity', 'Windurst Woods', blank()), true);

--[[
* The Unity key items: the four destinations the server names, and no others,
* each on a zone lib/warps.lua really has a Unity row for -- a misspelt key
* would leave its row open, and nothing else would notice.
--]]
local WANT_KEYS = { ['Wajaom Woodlands']        = 781,
                    ['Mount Zhayolm']           = 781,
                    ['Alzadaal Undersea Ruins'] = 909,
                    ['Caedarva Mire']           = 909 };
local all_warps = assert(loadfile('lib/warps.lua'))();
local keyed = 0;
for alias, key in pairs(unlocks.UNITY_KEYS) do
    keyed = keyed + 1;
    check(('%s key item'):format(alias), key.id, WANT_KEYS[alias]);
    check(('%s key item named'):format(alias), type(key.name) == 'string' and #key.name > 0, true);
    local row = false;
    for _, r in ipairs(all_warps[alias] or {}) do
        row = row or (r.type == 'unity' and r.zone == nil);
    end
    check(('%s has a Unity row'):format(alias), row, true);
end
check('four Unity key items', keyed, 4);

--[[
* Every warp row's alias against the Uberwarp data actually installed: the
* copy VanaCore runs, else the one beside this checkout, which is where
* tools/place.lua looks too.  This is the check that catches a zone
* whose name in lib/warps.lua is not one Uberwarp knows it by - the row draws,
* and its unlock test quietly stops answering.  Hashed and unhashed spellings
* both count, since Uberwarp itself takes either.  Skipped when the files are
* not there, so the suite still runs on a checkout on its own.
--]]
local UW_DIR = 'G:/VanaCore/resources/ashitahelper/uberwarp/';
local probe  = io.open(UW_DIR .. 'homepoint.xml', 'r');
if (probe == nil) then
    UW_DIR = '../../../resources/ashitahelper/uberwarp/';
    probe  = io.open(UW_DIR .. 'homepoint.xml', 'r');
end
if (probe == nil) then
    print('skip: no Uberwarp data at ' .. UW_DIR);
else
    probe:close();
    -- One read per file, then every row looked up in what came back.
    local listed = {};
    for kind, region in pairs(unlocks.REGION) do
        local fh = assert(io.open(UW_DIR .. region.file, 'r'));
        listed[kind] = unlocks.parse(fh:read('*a'), region.base, region.byte);
        fh:close();
    end

    -- Runic Portals carry no mask, but the alias is still the whole command:
    -- one runicportal.xml does not list is a row that sends nothing useful.
    local fh = assert(io.open(UW_DIR .. 'runicportal.xml', 'r'));
    local rp = fh:read('*a');
    fh:close();

    local warps   = assert(loadfile('lib/warps.lua'))();
    local checked = 0;
    for zone, list in pairs(warps) do
        for _, row in ipairs(list) do
            -- Unity Concords and Abyssea warps carry no region here, so they
            -- are never gated.
            if (listed[row.type] ~= nil) then
                -- warp_alias in ubermap.lua, spelled the same way.
                local n = (row.type == 'home')
                          and row.label:match('^Home Point #(%d+)') or nil;
                local alias = (row.zone or zone)
                              .. ((n ~= nil and n ~= '1') and n or '');
                check(('%s knows %q'):format(unlocks.REGION[row.type].file, alias),
                      listed[row.type][alias] ~= nil, true);
                checked = checked + 1;
            elseif (row.type == 'runic') then
                check(('runicportal.xml knows %q'):format(row.zone),
                      rp:find(('alias="%s"'):format(row.zone), 1, true) ~= nil, true);
                checked = checked + 1;
            end
        end
    end
    -- Unity Concords, both ways round: every row is a destination Uberwarp
    -- lists, and every destination it lists has a row, so no expansion's
    -- warps go missing from the map again.  The four gated on a key item are
    -- the ones Uberwarp flags for one (bitflags 261 and 262).
    fh = assert(io.open(UW_DIR .. 'unitywarp.xml', 'r'));
    local uc = fh:read('*a');
    fh:close();
    local uc_flag = {};
    for line in uc:gmatch('[^\r\n]+') do
        local alias = line:match('alias="([^"]*)"');
        if (alias ~= nil) then
            uc_flag[alias] = tonumber(line:match('bitflag="(%d+)"')) or 0;
        end
    end
    for alias in pairs(uc_flag) do
        local row = false;
        for _, r in ipairs(warps[alias] or {}) do
            row = row or r.type == 'unity';
        end
        check(('unitywarp.xml %q has a Unity row'):format(alias), row, true);
    end
    for zone, list in pairs(warps) do
        for _, row in ipairs(list) do
            if (row.type == 'unity') then
                local alias = row.zone or zone;
                check(('unitywarp.xml knows %q'):format(alias), uc_flag[alias] ~= nil, true);
                checked = checked + 1;
            end
        end
    end
    for alias in pairs(unlocks.UNITY_KEYS) do
        check(('%s flagged for a key item'):format(alias),
              uc_flag[alias] == 261 or uc_flag[alias] == 262, true);
    end
    print(('checked %d warp aliases against the installed Uberwarp data'):format(checked));
end

if (fails > 0) then
    print(('%d check(s) failed'):format(fails));
    os.exit(1);
end
print('unlocks ok');
