--[[
* Self-check for tools/vendors.lua, which writes lib/vendors.lua from the
* server's data: how it reads a script's stock table, the server's shop.lua and
* SQL files, names an item and a zone, picks a vendor's category and puts it on
* one of the game's maps.  The first half runs on small synthetic strings; the
* second checks the generated lib/vendors.lua against what the game shows, and
* is skipped when that file has not been generated.  Run with any Lua 5.1+:
*     lua test/test_vendortool.lua
--]]

local M = assert(loadfile('tools/vendors.lua'))();
local P = assert(loadfile('tools/place.lua'))();

local checks = 0;
local function eq(got, want, what)
    checks = checks + 1;
    assert(got == want, ('%s: want %s, got %s'):format(what, tostring(want), tostring(got)));
end

-- Stock out of a table -----------------------------------------------------------

local consts = M.parse_consts('xi.item =\n{\n    SCROLL_OF_POISON = 4828,\n    MAGICMART_FLYER = 4000,\n'
                              .. '    SCROLL_OF_CURE = 4600,\n    POTION = 4112,\n}\n');
eq(consts.SCROLL_OF_POISON, 4828, 'item constant');

local list, unknown = M.entries('{ xi.item.POTION, 300, xi.ki.RHAPSODY }, { 4828, 95, 3 }, { xi.item.NOPE, 1 }', consts);
eq(#list, 2, 'entries: two read, the unknown name left out');
eq(list[1][1] .. ',' .. list[1][2], '4112,300', 'entries: a constant and its price');
eq(list[2][1] .. ',' .. list[2][2], '4828,95', 'entries: a number and its price');
eq(unknown[1], 'NOPE', 'entries: the unknown name is reported');
list = M.entries('4828, 95, 4829, 100', consts);
eq(#list == 2 and list[2][1] == 4829 and list[2][2] == 100, true, 'entries: a flat list');

eq(M.strip('a -- b\nc --[[ d\ne ]] f'), 'a \nc  f', 'strip: line and block comments');
local body, after = M.balanced("x { a, { b }, 'c}' } y", 3);
eq(body, " a, { b }, 'c}' ", 'balanced: nested, a brace in quotes');
eq(after, 21, 'balanced: where it ends');
eq(M.balanced('{ a, { b }', 1), nil, 'balanced: never closed');

-- A script's shop: the trap is a quest's reward in npcUtil.giveItem.
local ctx = { consts = consts, shop = { guild = { }, curio = { }, region_of = { }, region_stock = { }, valeriano = { } },
              guild_shops = { } };
local regine = [[
entity.onTrade = function(player, npc, trade)
    if npcUtil.giveItem(player, { { xi.item.MAGICMART_FLYER, 1 }, { xi.item.MAGICMART_FLYER, 14 } }) then
    end
end
entity.onEventFinish = function(player, csid, option, npc)
    if option == 0 then
        local stockA =
        {
            { xi.item.SCROLL_OF_CURE, 70, 3, },
            -- { xi.item.POTION, 1, 3 },
        }
        xi.shop.nation(player, stockA, xi.nation.SANDORIA)
    elseif option == 1 then
        local stockB =
        {
            { xi.item.SCROLL_OF_POISON, 95, 2, },
            { xi.item.SCROLL_OF_CURE, 99, 2, },
        }
        xi.shop.nation(player, stockB, xi.nation.SANDORIA)
    end
end
]];
local r = assert(M.parse_script(regine, 'Regine', ctx));
eq(r.shop, 'nation', 'script: the shop is the first call');
eq(#r.stock, 2, 'script: both stocks joined, the flyer and the comment not in it, a repeat once');
eq(r.stock[1][1] .. ',' .. r.stock[1][2] .. ',' .. r.stock[2][1], '4600,70,4828', 'script: first one wins, in order');
r = assert(M.parse_script('xi.shop.general(player, { { 4828, 95 } })', 'X', ctx));
eq(r.stock[1][1], 4828, 'script: an inline table');
local none, why = M.parse_script('xi.shop.general(player, stock)', 'X', ctx);
eq(none, nil, 'script: a stock it can\'t find');
eq(why, 'no table named stock', 'script: and why');
eq(M.opens_shop('-- xi.shop.general(player, stock)'), false, 'a commented shop call is not a shop');
eq(M.opens_shop('xi.shop.celebratory(player)'), false, 'a celebratory chest is not read');

-- shop.lua: the stock a script leaves to it.
local sl = M.parse_shop_lua([[
xi.shop.generalGuildStock =
{
    [xi.skill.COOKING] =
    {
        { xi.item.POTION, 16, xi.craftRank.AMATEUR },
    },
    [xi.skill.ALCHEMY] =
    {
        { xi.item.SCROLL_OF_CURE, 12, xi.craftRank.AMATEUR },
    },
}
xi.shop.curioVendorMoogleStock =
{
    [xi.shop.curio.medicine] = { { xi.item.POTION, 300, xi.ki.A }, },
    [xi.shop.curio.keys]     = { { xi.item.POTION, 1, xi.ki.A }, { 4828, 5, xi.ki.B }, },
}
local regionalVendorTable =
{
    ['Maqu_Molpih'] = { xi.region.ARAGONEU, xi.nation.WINDURST, 0 },
    ['Fomina'     ] = { xi.region.ELSHIMO_LOWLANDS, xi.nation.WINDURST, 0 },
}
local regionalStockTable =
{
    [xi.region.ARAGONEU] =
    {
        { xi.item.POTION, 41 },
    },
}
xi.shop.handleValerianoShop = function(player, npc)
    local zoneTable = { [xi.zone.X] = { 1, 2 } }
    local stock =
    {
        { xi.item.SCROLL_OF_POISON, 12 },
    }
end
]], consts);
eq(sl.guild.ALCHEMY[1][1], 4600, 'shop.lua: guild stock by skill');
eq(#sl.curio, 2, 'shop.lua: every curio page, an item once');
eq(sl.region_of.Maqu_Molpih, 'ARAGONEU', 'shop.lua: a regional vendor\'s region');
eq(sl.region_stock.ARAGONEU[1][2], 41, 'shop.lua: a region\'s stock');
eq(sl.valeriano[1][1], 4828, 'shop.lua: the Valeriano stock, not the zone table');
eq(M.region_name('ELSHIMO_LOWLANDS'), 'Elshimo Lowlands', 'region name');
eq(M.region_name('TAVNAZIANARCH'), 'Tavnazian Archipelago', 'region name: Tavnazia');
eq(M.region_name('RONFAURE'), 'Ronfaure', 'region name: plain');

ctx.shop = sl;
ctx.guild_shops = M.parse_guild_shops("INSERT INTO `guild_shops` VALUES (5132,4828,10,20,5,0,3);\n"
                                      .. "INSERT INTO `guild_shops` VALUES (5132,4600,11,22,5,0,3); -- a comment\n"
                                      .. "INSERT INTO `guild_shops` VALUES (5132,4601,30,40,9,2,3);\n");
eq(#ctx.guild_shops[5132], 3, 'guild_shops: the rows of a guild');
eq(ctx.guild_shops[5132][1][1] .. '|' .. ctx.guild_shops[5132][1][2] .. '|' .. ctx.guild_shops[5132][1][3],
   '4828|10|20', 'guild_shops: the item, its lowest and highest price');
eq(ctx.guild_shops[5132][1].resale, true, 'guild_shops: no daily increase is resale');
eq(ctx.guild_shops[5132][2][3], 22, 'guild_shops: a row with a trailing comment');
eq(ctx.guild_shops[5132][3].resale, nil, 'guild_shops: a daily increase is not resale');
r = assert(M.parse_script('local guildSkillId = xi.skill.ALCHEMY\nxi.shop.generalGuild(player, xi.shop.generalGuildStock[guildSkillId], guildSkillId)',
                          'Odoba', ctx));
eq(r.shop == 'guildgeneral' and r.stock[1][1] == 4600, true, 'script: a general guild shop');
r = assert(M.parse_script('if player:sendGuild(5132, 8, 23, 5) then end', 'Gath', ctx));
eq(r.shop, 'guild', 'script: a guild shop');
eq(r.hours[1] .. r.hours[2] .. r.hours[3], '8235', 'script: its hours, verbatim');
eq(r.stock[2][2] .. '|' .. r.stock[2][3], '11|22', 'script: a guild price range');
r = assert(M.parse_script('xi.shop.handleRegionalShop(player, npc)', 'Maqu_Molpih', ctx));
eq(r.shop .. r.region, 'regionalAragoneu', 'script: a regional shop');
r = assert(M.parse_script('xi.shop.curioVendorMoogle(player, stock)', 'Curio_Vendor_Moogle', ctx));
eq(r.shop, 'curio', 'script: a curio shop');
r = assert(M.parse_script('xi.shop.handleValerianoShop(player, npc)', 'Valeriano', ctx));
eq(r.shop, 'troupe', 'script: the troupe');

-- Sparks: sparkshop.lua's pages, and the NPCs that open it.
local nm = M.numbered('[ 2] = { b }, [0] = { a }, [10] = { c { d } }');
eq(#nm, 3, 'numbered: every entry');
eq(nm[1].key .. nm[2].key .. nm[3].key, '0210', 'numbered: in numeric order, not text order');
eq(nm[1].body:match('%a'), 'a', 'numbered: the body of the first');
eq(nm[2].body:match('%a'), 'b', 'numbered: the body of the second');
eq(nm[3].body:find('{ d }', 1, true) ~= nil, true, 'numbered: a nested table stays in its body');

local sparkconsts = { SCROLL_OF_POISON = 4828, POTION = 4112 };
local sp = M.parse_sparkshop([[
local optionToItem =
{
    [ 2] =
    {
        [1] = { cost = 77, id = 4828 }, -- a repeat, dearer: dropped
        [2] = { cost = 15, id = xi.item.NOPE }, -- not a name we know
        [3] = { cost = 5, id = 4500 },
    },
    [ 1] =
    {
        [1] = { cost = 10, id = 4828 }, -- a number
        [2] = { cost = 20, id = xi.item.POTION }, -- a constant
    },
    [12] =
    {
        [1] = { cost = 99, id = 9999 }, -- ciphers: skipped
    },
    [20] =
    {
        [1] = { amount = 1000, name = 'x' },
        [2] = { amount = 2000, name = 'y' },
    },
}
]], sparkconsts);
local sparkstock = { };
for _, e in ipairs(sp.stock) do
    sparkstock[#sparkstock + 1] = e[1] .. ':' .. e[2];
end
eq(table.concat(sparkstock, ','), '4828:10,4112:20,4500:5', 'sparkshop: pages in key order, first cost of a repeat kept');
eq(#sp.unknown == 1 and sp.unknown[1] == 'NOPE', true, 'sparkshop: an unknown name is reported');
eq(M.SPARK_SKIP[12], true, 'sparkshop: page 12 is on the skip list');
eq(table.concat(sparkstock, ','):find('9999', 1, true), nil, 'sparkshop: a skipped page\'s item is not stock');
eq(#M.parse_sparkshop('local optionToItem = { [20] = { [1] = { amount = 1000, name = \'x\' } } }', sparkconsts).stock, 0,
   'sparkshop: currency entries are no stock');

eq(M.opens_shop('xi.sparkshop.onTrigger(player, npc, 26)'), true, 'sparks: onTrigger opens a shop');
eq(M.opens_shop('xi.sparkshop.onTrade(player, npc, trade, 27)'), false, 'sparks: onTrade alone is not a shop');
local eminence = [[
entity.onTrade = function(player, npc, trade)
    xi.sparkshop.onTrade(player, npc, trade, 27)
end
entity.onTrigger = function(player, npc)
    xi.sparkshop.onTrigger(player, npc, 26)
end
]];
local sctx = { consts = consts, shop = ctx.shop, guild_shops = { }, sparks = sp };
r = assert(M.parse_script(eminence, 'Rolandienne', sctx));
eq(r.shop, 'sparks', 'script: a sparks shop');
eq(#r.stock == 3 and r.stock[1][1] == 4828 and r.stock[1][2] == 10 and r.stock[3][1] == 4500, true, 'script: its stock is sparkshop.lua\'s');
sctx.sparks = { stock = { }, unknown = { } };
none, why = M.parse_script(eminence, 'Rolandienne', sctx);
eq(none, nil, 'script: a sparks shop with no stock is not read');
eq(why, 'sparkshop.lua has no stock', 'script: and why');
sctx.sparks = nil;
none, why = M.parse_script(eminence, 'Rolandienne', sctx);
eq(none == nil and why, 'sparkshop.lua has no stock', 'script: no sparkshop.lua read at all');

-- The SQL -------------------------------------------------------------------------

local npcs = M.parse_npc_list([[
INSERT INTO `npc_list` VALUES (17760312,'Aroro','Aroro',76,18.629,-3.326,76.404,7,40,21,0,0,0,0,27,0x00,32,NULL,1);
INSERT INTO `npc_list` VALUES (17739806,'Zaira','Zaira',189,-217.316,-2.824,49.235,7,40,40,0,1,0,2,27,0x00,32,NULL,1);
INSERT INTO `npc_list` VALUES (17760313,'Curio_Vendor_Moogle','Curio Vendor Moogle',0,0,0,0,7,40,40,0,1,0,0,27,0x00,32,NULL,1);
INSERT INTO `npc_list` VALUES (17760400,'Other','Other',0,1,2,3,7,40,40,0,1,0,0,27,0x00,32,NULL,1);
]], { Aroro = true, Zaira = true, Curio_Vendor_Moogle = true });
eq(#npcs, 3, 'npc_list: only the names asked for');
eq(npcs[1].zid, 240, 'npc_list: the zone is in the id');
eq(npcs[1].x .. ',' .. npcs[1].z .. ',' .. npcs[1].y, '18.629,76.404,-3.326', 'npc_list: x and z are the map plane');
eq(npcs[1].display, 'Aroro', 'npc_list: the display name');
eq(M.standing(npcs[1]), true, 'a live row stands');
eq(M.standing(npcs[2]), false, 'a hidden row doesn\'t');
eq(M.standing(npcs[3]), false, 'a row at 0, 0, 0 doesn\'t');

-- What CatsEye has: content tags, and the level cap.
local tagged = M.parse_npc_list([[
INSERT INTO `npc_list` VALUES (17760500,'Plain','Plain',0,1,2,3,7,40,40,0,1,0,0,27,0x00,32,NULL,1);
INSERT INTO `npc_list` VALUES (17760501,'Tagged','Tagged',0,1,2,3,7,40,40,0,1,0,0,27,0x00,32,'SOA',1);
]], { Plain = true, Tagged = true });
eq(tagged[1].tag, nil, 'npc_list: a NULL content tag is nil');
eq(tagged[2].tag, 'SOA', 'npc_list: a content tag');

eq(M.on_catseye(nil, 'Aroro'), true, 'on CatsEye: no content tag');
for _, t in ipairs({ 'COP', 'TOAU', 'WOTG' }) do
    eq(M.on_catseye(t, 'Aroro'), true, 'on CatsEye: ' .. t);
end
eq(M.on_catseye('SOA', 'Theraisie'), false, 'on CatsEye: SOA is not');
eq(M.on_catseye('SOA', 'Rolandienne'), true, 'on CatsEye: SOA, but a confirmed NPC');
eq(M.on_catseye('SOA', 'Curio_Vendor_Moogle'), true, 'on CatsEye: SOA, but the Curio Vendor Moogle');
eq(M.on_catseye('ABYSSEA', 'Kindlix'), false, 'on CatsEye: Abyssea is not');
eq(M.on_catseye('ROV', 'X'), false, 'on CatsEye: ROV is not');

local gear = M.parse_gear_levels([[
INSERT INTO `item_equipment` VALUES (28546,'capacity_ring',99,0,4194303,0,0,0,24576,0,0,0);
INSERT INTO `item_equipment` VALUES (12345,'bronze_cap',1,0,4194303,0,0,0,1,0,0,0);
]]);
eq(gear[28546], 99, 'item_equipment: a level');
eq(gear[12345], 1, 'item_equipment: another level');
eq(gear[999], nil, 'item_equipment: an id not in the text');

local function jobs(at, level)
    local h = { };
    for i = 1, 22 do
        h[i] = '00';
    end
    h[at + 1] = ('%02x'):format(level);
    return '0x' .. table.concat(h);
end
local spells = M.parse_spell_levels(([[
INSERT INTO `spell_list` VALUES (1,'cure',0x00000100030005000000000000000000000000050000,6,1,1,1,0);
INSERT INTO `spell_list` VALUES (2,'distract',0x00000000230000000000000000000000000000000000,6,1,1,1,0);
INSERT INTO `spell_list` VALUES (3,'late',%s,6,1,1,1,0);
INSERT INTO `spell_list` VALUES (4,'nobody',0x00000000000000000000000000000000000000000000,6,1,1,1,0);
]]):format(jobs(2, 0x50)));
eq(spells.cure, 1, 'spell_list: the lowest level of any job');
eq(spells.distract, 35, 'spell_list: a single job');
eq(spells.late, 80, 'spell_list: a level 80 spell');
eq(spells.nobody, false, 'spell_list: a spell no job learns');

local sgear = { [900] = 76, [901] = 75 };
local sspells = { poison = 75, late = 80, nobody = false };
local function scroll(name) return { name = name, sortname = name, ah = 29 }; end
eq(M.sold(5106, { name = 'inundation' }, sgear, sspells), false, 'sold: Inundation is not');
eq(M.sold(900, { name = 'hat' }, sgear, sspells), false, 'sold: gear above level 75 is not');
eq(M.sold(901, { name = 'cap' }, sgear, sspells), true, 'sold: gear at level 75 is');
eq(M.sold(1, scroll('scroll_of_late'), sgear, sspells), false, 'sold: a scroll of a level 80 spell is not');
eq(M.sold(2, scroll('scroll_of_poison'), sgear, sspells), true, 'sold: a scroll of a level 75 spell is');
eq(M.sold(3, scroll('scroll_of_nobody'), sgear, sspells), false, 'sold: a scroll of a spell no job learns is not');
eq(M.sold(4181, scroll('scroll_of_instant_warp'), sgear, sspells), true, 'sold: a scroll with no spell is');
eq(M.sold(4112, { name = 'potion' }, sgear, sspells), true, 'sold: a plain item is');

local items = M.parse_items([[
SET @BLACK_MAGIC  =  29; -- Scrolls->Black Magic
SET @NONE         =   0;
INSERT INTO `item_basic` VALUES (4828,220,'scroll_of_poison','poison',@USABLE_TYPE,1,1676,@BLACK_MAGIC,54);
INSERT INTO `item_basic` VALUES (4112,1,'potion','potion',@USABLE_TYPE,12,1676,33,18);
INSERT INTO `item_basic` VALUES (1,0,'dummy','dummy',@GENERAL_TYPE,1,0,@NONE,0);
]]);
eq(items[4828].ah, 29, 'item_basic: an aH constant');
eq(items[4112].ah, 33, 'item_basic: a plain aH');
eq(items[1].ah, 0, 'item_basic: a zero constant');
eq(items[4828].name .. '|' .. items[4828].sortname, 'scroll_of_poison|poison', 'item_basic: names');
eq(M.parse_items('INSERT INTO `item_basic` VALUES (4112,1,\'potion\',\'potion\',@T,12,1,33,18);', { [9] = true })[4112],
   nil, 'item_basic: only the ids asked for');

-- Names ---------------------------------------------------------------------------

eq(M.short_name('poison'), 'Poison', 'short name');
eq(M.short_name('hi-potion'), 'Hi-Potion', 'short name: after a hyphen');
eq(M.short_name('cure_ii'), 'Cure II', 'short name: Roman numeral');
eq(M.short_name('banishga_iv'), 'Banishga IV', 'short name: IV');
eq(M.short_name('ballad_iii'), 'Ballad III', 'short name: III');
eq(M.short_name('x-potion'), 'X-Potion', 'short name: a lone letter with a hyphen is not a numeral');
eq(M.short_name('mages_ballad'), 'Mages Ballad', 'short name: underscores');
eq(M.short_name('flask_of_echo_drops'), 'Flask of Echo Drops', 'short name: of');
eq(M.short_name('the_ring'), 'The Ring', 'short name: the first word keeps its capital');
eq(M.short_name('chunk_of_la_theine_ore'), 'Chunk of la Theine Ore', 'short name: la');
eq(M.log_name('scroll_of_poison'), 'scroll of poison', 'log name');
eq(M.folder_name('Port_San_dOria'), "Port San d'Oria", 'folder name: dOria');
eq(M.folder_name('RuLude_Gardens'), "Ru'Lude Gardens", 'folder name: RuLude');
eq(M.folder_name('Chateau_dOraguille'), "Chateau d'Oraguille", 'folder name: dOraguille');
eq(M.folder_name('Windurst_Waters_[S]'), 'Windurst Waters [S]', 'folder name: a [S] zone');
eq(M.folder_name('Ship_bound_for_Selbina'), 'Ship bound for Selbina', 'folder name: a ship');
eq(M.zone_name({ 'Konschtat Highlands' }, 'Konschtat_Highlands'), 'Konschtat Highlands', 'zone name: the one label');
eq(M.zone_name({ 'North Windurst Waters', 'South Windurst Waters' }, 'Windurst_Waters'), 'Windurst Waters',
   'zone name: two labels, the folder');
eq(M.zone_name({ }, 'Al_Zahbi'), 'Al Zahbi', 'zone name: no label');

-- Category ------------------------------------------------------------------------

local ah = { [1] = { ah = 29 }, [2] = { ah = 28 }, [3] = { ah = 33 }, [4] = { ah = 17 }, [5] = { ah = 99 },
             [6] = { ah = 62 }, [7] = { ah = 34 }, [8] = { ah = 52 }, [9] = { ah = 38 }, [10] = { ah = 0 } };
local function kind(...)
    local stock = { };
    for _, id in ipairs({ ... }) do
        table.insert(stock, { id });
    end
    return M.kind(stock, ah);
end
eq(kind(1, 2, 3), 'magic', 'kind: the majority');
eq(kind(3, 1), 'magic', 'kind: a tie goes to the first in the list (magic before items)');
eq(kind(4, 6), 'weapons', 'kind: weapons before armor, grips are weapons');
eq(kind(7, 8, 9), 'food', 'kind: food before... materials and furnishings tie, food listed first');
eq(kind(9, 7), 'materials', 'kind: materials before furnishings');
eq(kind(5, 10, 77), 'other', 'kind: other, and an item with no row');
eq(kind(77, 1), 'magic', 'kind: an unknown item is other, which loses to one in a category');
eq(kind(), 'other', 'kind: no stock');
eq(M.kind_of(15), 'items', 'kind: ammunition');
eq(M.kind_of(63), 'materials', 'kind: alchemy 2');
eq(M.kind_of(45), 'magic', 'kind: geomancy');

-- Which map a spot is on ---------------------------------------------------------

local function floor(n, ox, oy)
    return { floor = n, scale = 5, ox = ox, oy = oy };
end
local function zone(...)
    local z = { floors = { ... }, by_floor = { } };
    for _, f in ipairs(z.floors) do
        z.by_floor[f.floor] = f;
    end
    return z;
end
local A, B = floor(0, -256, -256), floor(1, -100, -256);
local two = zone(A, B);
local at = assert(M.locate(P.on_map, two, 0, 0, { }));
eq(at.map .. tostring(at.ambiguous), '0true', 'locate: of two maps the spot is furthest from the edge of');
eq(at.u .. ',' .. at.v, '0.5,0.5', 'locate: u, v as place.lua gives');
at = assert(M.locate(P.on_map, two, 0, 0, { 1 }));
eq(at.map .. tostring(at.ambiguous), '1false', 'locate: a map the zone map has a sheet for is preferred');
at = assert(M.locate(P.on_map, two, 0, 0, { 0, 1 }));
eq(at.map .. tostring(at.ambiguous), '0true', 'locate: two sheets, still ambiguous');
at = assert(M.locate(P.on_map, two, -200, 0, { }));
eq(at.map .. tostring(at.ambiguous), '0false', 'locate: only one map holds the spot');
at = assert(M.locate(P.on_map, two, 0, 0, { }, 1));
eq(at.map .. tostring(at.ambiguous), '1false', 'locate: a fix\'s map is the one taken');
local nope, nwhy = M.locate(P.on_map, two, 5000, 5000, { });
eq(nope, nil, 'locate: a spot on no map');
eq(nwhy, 'it is on none of the zone\'s maps', 'locate: and why');
nope = M.locate(P.on_map, two, -200, 0, { }, 1);
eq(nope, nil, 'locate: a fix\'s map the spot is not on');
at = assert(M.locate(P.on_map, zone(floor(1, -256, -256), floor(14, -100, -256)), 0, 0, { 0 }));
eq(at.map, 0, 'locate: one sheet by a number the game has no map by, the sheet\'s number is written');
at = assert(M.locate(P.on_map, zone(floor(1, -256, -256), floor(14, -100, -256)), 0, 0, { 1 }));
eq(at.map, 1, 'locate: one sheet by a number the game has is just that map');

-- The text ------------------------------------------------------------------------

local text = M.render({ [4828] = { 'Poison', 'scroll of poison', 29 } }, {
    [240] = { name = 'Port Windurst', vendors = {
        { name = 'Zed', x = 5, y = 0, kind = 'magic', shop = 'guild', hours = { 8, 23, 5 }, stock = { { 4828 } } },
        { name = 'Aroro', x = 9, y = 0, map = 0, pos = '(H-8)', xy = { 0.4512, 0.5 }, kind = 'magic', shop = 'regional',
          region = 'Ronfaure', stock = { { 4828, 95 } } },
        { name = 'Aroro', x = 1, y = 0, kind = 'magic', shop = 'general', stock = { { 4828, 95 } } },
    } },
});
local data = assert(loadstring or load)(text)();
eq(data.items[4828][1], 'Poison', 'render: loads, the item');
local vs = data.zones[240].vendors;
eq(vs[1].name .. vs[2].name .. vs[3].name, 'AroroAroroZed', 'render: sorted by name');
eq(vs[1].shop .. vs[2].shop, 'generalregional', 'render: then by x');
eq(vs[1].map, nil, 'render: an unplaced vendor has no map');
eq(vs[2].pos .. vs[2].xy[1] .. vs[2].region, '(H-8)0.4512Ronfaure', 'render: a placed vendor');
eq(vs[3].hours[3] .. #vs[3].stock[1], '51', 'render: hours, a stock entry with no price');
eq(M.render({ [4828] = { 'Poison', 'scroll of poison', 29 } }, { [240] = { name = 'P', vendors = { } } }),
   M.render({ [4828] = { 'Poison', 'scroll of poison', 29 } }, { [240] = { name = 'P', vendors = { } } }),
   'render: the same data gives the same text');

do
    local t = M.render({ [4828] = { 'Poison', 'scroll of poison', 29 } }, { [240] = { name = 'P', vendors = {
        { name = 'G', x = 1, y = 0, kind = 'magic', shop = 'guild', hours = { 8, 23, 5 },
          stock = { { 4828, 10, 20 }, { 4600, 15, 28, resale = true }, { 4601, 95 }, { 4602 } } },
    } } });
    eq(t:find('{ 4828, 10, 20 },', 1, true) ~= nil, true, 'render: a guild entry is { id, min, max }');
    eq(t:find('{ 4600, 15, 28, resale = true },', 1, true) ~= nil, true, 'render: a resale entry');
    eq(t:find('{ 4601, 95 },', 1, true) ~= nil, true, 'render: { id, price } unchanged');
    eq(t:find('{ 4602 },', 1, true) ~= nil, true, 'render: { id } unchanged');
    local st = (assert(loadstring or load)(t)()).zones[240].vendors[1].stock;
    eq(st[2].resale, true, 'render: resale loads back');
end

do
    local t = M.render({ [4609] = { 'Cure', 'scroll of cure', 29 } }, { [230] = { name = 'Z', vendors = {
        { name = 'W', x = 1, y = 0, kind = 'magic', shop = 'wizardoll',
          stock = { { 4609, 10, need = 'Memorandoll' }, { 4611, 500, need = 'Rank 3' },
                    { 4600, 15, 28, resale = true, need = 'Rank 4' } } },
    } } });
    eq(t:find('{ 4609, 10, need = "Memorandoll" },', 1, true) ~= nil, true, 'render: an entry with a need');
    eq(t:find('need = "Rank 3"', 1, true) ~= nil, true, 'render: the need is quoted');
    eq(t:find('{ 4600, 15, 28, resale = true, need = "Rank 4" },', 1, true) ~= nil, true, 'render: need after resale');
    local st = (assert(loadstring or load)(t)()).zones[230].vendors[1].stock;
    eq(st[2].need, 'Rank 3', 'render: need loads back');
    eq(st[3].need .. tostring(st[3].resale), 'Rank 4true', 'render: need and resale load back');
end

-- Wizardoll: item_ids, and the stock out of the scrolls the game has ----------------
do
    local ids = M.item_ids({ [20] = { name = 'b', sortname = 'b', ah = 0 }, [10] = { name = 'b', sortname = 'b', ah = 0 },
                                [30] = { name = 'c', sortname = 'c', ah = 0 } });
    eq(ids.b, 10, 'item_ids: the lowest id of a shared name');
    eq(ids.c, 30, 'item_ids: a name of one id');
    eq(ids.d, nil, 'item_ids: an unknown name');
    local stock, unknown = M.wizardoll_stock({ scroll_of_cure = 4609, scroll_of_hunters_prelude = 5009,
                                               scroll_of_flash = 4600 });
    eq(#stock, 3, 'wizardoll_stock: one entry per known scroll');
    eq(stock[1][1] .. ':' .. stock[1][2] .. ':' .. stock[1].need, '4609:10:Memorandoll', 'wizardoll_stock: Cure');
    eq(stock[2][1] .. ':' .. stock[2][2] .. ':' .. stock[2].need, '4600:4200:Rank 4', 'wizardoll_stock: Flash, in list order');
    eq(stock[3][1] .. ':' .. stock[3][2] .. ':' .. stock[3].need, '5009:400:Rank 3', 'wizardoll_stock: Hunters Prelude');
    eq(#unknown, #M.WIZARDOLL.stock - 3, 'wizardoll_stock: the rest are unknown');
    eq(#M.wizardoll_stock({ }), 0, 'wizardoll_stock: no scrolls, no stock');
    eq(#M.WIZARDOLL.stock, 100, 'the Wizardoll lists 100 spells');
    eq(#M.WIZARDOLL.spots, 3, 'the Wizardoll has three spots');
    for _, e in ipairs(M.WIZARDOLL.stock) do
        eq(M.WIZARDOLL.tiers[e[2]] ~= nil and e[2] >= 1 and e[2] <= 3, true, e[1] .. ' has a tier of 1-3');
        eq(e[3] > 0, true, e[1] .. ' has a price');
    end
end

-- The generated file -------------------------------------------------------------

local pure = checks;
local f = io.open('lib/vendors.lua', 'rb');
if (f == nil) then
    print(('ok: %d pure checks'):format(pure));
    print('skipped: no lib/vendors.lua (run: luajit tools/vendors.lua --server <the server\'s folder>)');
    return;
end
f:close();

local V = assert(loadfile('lib/vendors.lua'))();
eq(V.items[4828][1] .. '|' .. V.items[4828][2] .. '|' .. V.items[4828][3], 'Poison|scroll of poison|29',
   'the Poison scroll');
local function find(zid, name)
    for _, v in ipairs(V.zones[zid].vendors) do
        if (v.name == name) then
            return v;
        end
    end
end
local function sells(v, id)
    for _, e in ipairs(v.stock) do
        if (e[1] == id) then
            return true;
        end
    end
    return false;
end
for _, w in ipairs({ { 240, 'Aroro', '(H-8)' }, { 232, 'Regine', '(J-8)' }, { 235, 'Zaira', '(H-5)' } }) do
    local v = assert(find(w[1], w[2]), w[2] .. ' is in the data');
    eq(v.pos, w[3], w[2] .. '\'s grid square, as the game shows it');
    eq(v.kind, 'magic', w[2] .. ' is a magic vendor');
    eq(sells(v, 4828), true, w[2] .. ' sells Poison');
    eq(v.xy[1] > 0 and v.xy[1] < 1 and v.xy[2] > 0 and v.xy[2] < 1, true, w[2] .. ' is on the map');
end
local regine = find(232, 'Regine');
local flyer = false;
for id, it in pairs(V.items) do
    if (it[2]:find('flyer', 1, true) and sells(regine, id)) then
        flyer = true;
    end
end
eq(flyer, false, 'Regine does not sell the Magicmart Flyer');
eq(#regine.stock > 16, true,
   'Regine\'s white and black magic lists are both in her stock');
eq(V.zones[238].name, 'Windurst Waters', 'a zone with two labels takes the folder\'s name');
eq(V.zones[240].name, 'Port Windurst', 'a zone name');
-- CatsEye's three sparks NPCs, one in each nation; Adoulin's is not on CatsEye.
local sparkn, nsparks = nil, 0;
for _, z in pairs(V.zones) do
    for _, v in ipairs(z.vendors) do
        if (v.shop == 'sparks') then
            nsparks = nsparks + 1;
        end
    end
end
eq(nsparks, 3, 'the three nations\' sparks vendors and no more');
for zid in pairs(M.ABSENT) do
    eq(V.zones[zid], nil, 'zone ' .. zid .. ', which CatsEye does not have, has no vendors');
end
for _, w in ipairs({ { 230, 'Rolandienne' }, { 235, 'Isakoth' }, { 241, 'Fhelm Jobeizat' } }) do
    local v = assert(find(w[1], w[2]), w[2] .. ' is in the data');
    eq(v.shop, 'sparks', w[2] .. ' sells for sparks');
    eq(v.map ~= nil and v.xy ~= nil and v.pos ~= nil, true, w[2] .. ' is on a map');
    local at10 = false;
    for _, e in ipairs(v.stock) do
        if (e[1] == 4181 and e[2] == 10) then
            at10 = true;
        end
    end
    eq(at10, true, w[2] .. ' sells Scroll of Instant Warp for 10 sparks');
    sparkn = sparkn or #v.stock;
    eq(#v.stock, sparkn, w[2] .. ' has the same stock as the other sparks vendors');
end
-- The Wizardoll: three of them, each on a spot of its own, teaching the same hundred spells.
do
    local function stockof(v, name)
        for id, it in pairs(V.items) do
            if (it[1] == name) then
                for _, e in ipairs(v.stock) do
                    if (e[1] == id) then
                        return e;
                    end
                end
            end
        end
    end
    local wizn = 0;
    for _, z in pairs(V.zones) do
        for _, v in ipairs(z.vendors) do
            if (v.name == 'Wizardoll') then
                wizn = wizn + 1;
            end
        end
    end
    eq(wizn, 3, 'three Wizardolls and no more');
    for _, sp in ipairs(M.WIZARDOLL.spots) do
        local v = assert(find(sp.zid, 'Wizardoll'), 'a Wizardoll in zone ' .. sp.zid);
        eq(v.shop, 'wizardoll', 'zone ' .. sp.zid .. ': the Wizardoll\'s shop');
        eq(v.kind, 'magic', 'zone ' .. sp.zid .. ': a magic vendor');
        eq(v.map ~= nil and v.xy ~= nil, true, 'zone ' .. sp.zid .. ': the Wizardoll is on a map');
        eq(v.pos, sp.pos, 'zone ' .. sp.zid .. ': the Wizardoll\'s grid square');
        -- Where /pos puts each one in game.
        local seen = ({ [230] = { -84.30, -52.84 }, [235] = { -341.63, -172.87 }, [241] = { 87.35, -44.94 } })[sp.zid];
        eq(seen ~= nil and sp.x == seen[1] and sp.y == seen[2], true,
           'zone ' .. sp.zid .. ': the Wizardoll\'s spot is the one /pos gave in game');
        eq(#v.stock, 100, 'zone ' .. sp.zid .. ': a hundred spells');
        for _, c in ipairs({ { 'Cure', 10, 'Memorandoll' }, { 'Hunters Prelude', 400, 'Rank 3' },
                             { 'Dispel', 9700, 'Rank 3' }, { 'Protect III', 4800, 'Rank 4' },
                             { 'Monomi Ichi', 1400, 'Rank 3' } }) do
            local e = stockof(v, c[1]);
            eq(e ~= nil and e[2] .. ' ' .. e.need, c[2] .. ' ' .. c[3], 'zone ' .. sp.zid .. ': ' .. c[1]);
        end
        local nation = nil;
        for _, v2 in ipairs(V.zones[sp.zid].vendors) do
            if (v2.shop == 'sparks') then
                nation = v2;
            end
        end
        eq(nation ~= nil and (nation.xy[1] ~= v.xy[1] or nation.xy[2] ~= v.xy[2]), true,
           'zone ' .. sp.zid .. ': the Wizardoll is not on the sparks NPC\'s spot');
    end
end
-- Only what CatsEye has: no vendor for content it hasn't confirmed, nothing above the level cap.
for _, n in ipairs({ 'Theraisie', 'Falgima', 'Tya Padolih', 'Kindlix', 'Pyropox', 'Antonia', 'Ezura-Romazura' }) do
    local seen = false;
    for _, z in pairs(V.zones) do
        for _, v in ipairs(z.vendors) do
            if (v.name == n) then
                seen = true;
            end
        end
    end
    eq(seen, false, n .. ' is not in the data');
end
for _, zid in ipairs({ 232, 236, 240 }) do
    eq(find(zid, 'Curio Vendor Moogle') ~= nil, true, 'the Curio Vendor Moogle is in zone ' .. zid);
end
local function itemid(name)
    for id, it in pairs(V.items) do
        if (it[1] == name) then
            return id;
        end
    end
end
for _, z in pairs(V.zones) do
    for _, v in ipairs(z.vendors) do
        eq(sells(v, 5106), false, v.name .. ' does not sell Inundation');
        eq(sells(v, 28546), false, v.name .. ' does not sell the level 99 Capacity Ring');
    end
end
local solby = assert(find(252, 'Solby-Maholby'), 'Solby-Maholby is in the data');
eq(sells(solby, assert(itemid('Katon San'))), true, 'Solby-Maholby sells Katon San');
local aisha = itemid('Aisha Ichi');
eq(aisha == nil or not sells(solby, aisha), true, 'Solby-Maholby does not sell Aisha Ichi');
for zid, z in pairs(V.zones) do
    eq(#z.vendors > 0, true, 'zone ' .. zid .. ' has a vendor');
end
local nv, nitems = 0, 0;
for zid, z in pairs(V.zones) do
    eq(type(z.name), 'string', 'zone ' .. zid .. ' has a name');
    for _, v in ipairs(z.vendors) do
        nv = nv + 1;
        eq(#v.stock > 0, true, v.name .. ' sells something');
        eq((v.map == nil) == (v.xy == nil) and (v.xy == nil) == (v.pos == nil), true, v.name .. '\'s map, pos and xy go together');
        for _, e in ipairs(v.stock) do
            eq(V.items[e[1]] ~= nil, true, v.name .. ' sells item ' .. e[1] .. ', which has a name');
        end
    end
end
for _ in pairs(V.items) do
    nitems = nitems + 1;
end
eq(nv > 250 and nitems > 1000, true, 'the whole game\'s vendors and items are in it');

print(('ok: %d checks passed (%d pure; %d vendors, %d items in lib/vendors.lua)'):format(checks, pure, nv, nitems));
