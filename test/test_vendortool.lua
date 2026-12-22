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

-- Conquest: conquest.lua's stock, and the guards that open it.
local cqconsts = { INSTANT_WARP = 4181, INSTANT_RERAISE = 4182, CIPHER = 10114, POTION = 4112,
                   SCROLL_OF_POISON = 4828, SCROLL_OF_CURE = 4600, MAGICMART_FLYER = 4000 };
local cq = M.parse_conquest([[
local overseerInvCommon =
{
    [32929] = { cp =     7, lvl = 1, item = xi.item.INSTANT_RERAISE },
    [32928] = { cp =    10, lvl = 1, item = xi.item.INSTANT_WARP },
    [32937] = { cp =  1000, lvl = 1, item = xi.item.CIPHER }, -- skipped
    [32941] = { cp = 20000, lvl = 1, item = xi.item.MAGICMART_FLYER, rank = 10 },
    [32950] = { cp =     5, lvl = 1, item = xi.item.NOPE },
}
local overseerInvNation =
{
    [xi.nation.SANDORIA] =
    {
        [32770] = { rank = 2, cp = 2000, lvl = 10, item = xi.item.SCROLL_OF_CURE },
        [32768] = { rank = 1, cp = 1000, lvl = 10, item = xi.item.POTION, place = 2 },
    },
    [xi.nation.BASTOK] =
    {
        [32768] = { rank = 1, cp = 1500, lvl = 10, item = xi.item.SCROLL_OF_POISON, place = 1 },
    },
    [xi.nation.WINDURST] =
    {
        [32768] = { rank = 1, cp = 900, lvl = 10, item = 4500 }, -- a number
    },
}
]], cqconsts);
local function ids(stock)
    local o = { };
    for _, e in ipairs(stock) do
        o[#o + 1] = e[1];
    end
    return table.concat(o, ',');
end
eq(ids(cq.common), '4181,4182,4000', 'conquest: the common stock in menu-option order, the cipher left out');
eq(cq.common[1][2] .. '|' .. cq.common[2][2], '10|7', 'conquest: its prices in conquest points');
eq(cq.common[1].rank == nil and cq.common[1].place == nil, true, 'conquest: no rank or place where there is none');
eq(cq.common[3].rank .. '|' .. tostring(cq.common[3].place), '10|nil', 'conquest: a rank');
eq(#cq.unknown == 1 and cq.unknown[1] == 'NOPE', true, 'conquest: an unknown item name is reported');
eq(ids(cq.nation.SANDORIA), '4112,4600', 'conquest: a nation\'s stock in numeric option order');
eq(cq.nation.SANDORIA[1][2] .. '|' .. cq.nation.SANDORIA[1].rank .. '|' .. cq.nation.SANDORIA[1].place, '1000|1|2',
   'conquest: a price, a rank and a place');
eq(cq.nation.SANDORIA[2].rank .. '|' .. tostring(cq.nation.SANDORIA[2].place), '2|nil', 'conquest: a rank and no place');
eq(cq.nation.BASTOK[1].place, 1, 'conquest: the first place');
eq(ids(cq.nation.WINDURST), '4500', 'conquest: an item given as a number');
eq(cq.nation.BASTOK[1].nation .. '|' .. cq.nation.WINDURST[1].nation, 'BASTOK|WINDURST', 'conquest: a nation\'s gear says whose');
eq(cq.common[1].nation, nil, 'conquest: what every guard sells is no nation\'s');
eq(M.CONQUEST_SKIP[32937] and M.CONQUEST_SKIP[32938] and M.CONQUEST_SKIP[32939] and M.CONQUEST_SKIP[32942], true,
   'conquest: the four ciphers are on the skip list');
eq(M.CONQUEST_SKIP[32928], nil, 'conquest: the warp scroll is not');
local empty = M.parse_conquest('local x = 1', cqconsts);
eq(#empty.common == 0 and next(empty.nation) == nil and #empty.unknown == 0, true, 'conquest: a file with no stock');
eq(table.concat(M.NATIONS, ','), 'SANDORIA,BASTOK,WINDURST', 'conquest: the nations, San d\'Oria first');
eq(M.NATION_NAME.SANDORIA, "San d'Oria", 'conquest: a nation\'s name');
eq(M.POST_NAME.OUTPOST .. '|' .. M.POST_NAME.BORDER, 'Outpost guard|Border guard', 'conquest: what a post is called');

eq(M.opens_shop('xi.conquest.overseerOnTrigger(player, npc, guardNation, 0, 0)'), true, 'conquest: overseerOnTrigger opens a shop');
eq(M.opens_shop('xi.conquest.overseerOnTrade(player, npc, trade, guardNation)'), false, 'conquest: overseerOnTrade alone is not a shop');
local cqctx = { consts = cqconsts, shop = ctx.shop, guild_shops = { }, conquest = cq };
local city = [[
local guardNation = xi.nation.BASTOK
entity.onTrigger = function(player, npc)
    xi.conquest.overseerOnTrigger(player, npc, guardNation, 0, 0)
end
]];
r = assert(M.parse_script(city, 'Sachetan', cqctx));
eq(r.shop, 'conquest', 'conquest script: a conquest shop');
eq(ids(r.stock), '4181,4182,4000,4828', 'conquest script: what every guard sells, then its nation\'s gear');
eq(r.nation, 'Bastok', 'conquest script: its nation, by name');
eq(r.guard.nation, 'BASTOK', 'conquest script: the nation constant');
eq(r.region, nil, 'conquest script: a city guard has no region');
eq(r.guard.type == nil and r.guard.region == nil, true, 'conquest script: and no post');
eq(#r.unknown, 0, 'conquest script: nothing unknown');
r = assert(M.parse_script('xi.conquest.overseerOnTrigger(player, npc, xi.nation.WINDURST, 0, 0)', 'Harara', cqctx));
eq(r.nation .. ids(r.stock), 'Windurst4181,4182,4000,4500', 'conquest script: the nation named in the call');
local jeuno = [[
local guardNation = xi.nation.OTHER
xi.conquest.overseerOnTrigger(player, npc, guardNation, 0, 0)
]];
r = assert(M.parse_script(jeuno, 'Morlepiche', cqctx));
eq(r.shop, 'conquest', 'conquest script: a Jeuno guard');
eq(ids(r.stock), '4181,4182,4000,4112,4600,4828,4500', 'conquest script: Jeuno sells every nation\'s gear, San d\'Oria\'s first');
eq(r.nation, nil, 'conquest script: and has no nation');
eq(r.guard.nation, 'OTHER', 'conquest script: its constant is OTHER');
local outpost = [[
local guardNation = xi.nation.SANDORIA
local guardType   = xi.conquest.guard.OUTPOST
local guardRegion = xi.region.FAUREGANDI
local guardEvent  = 32763
entity.onTrade = function(player, npc, trade)
    xi.conquest.overseerOnTrade(player, npc, trade, guardNation, xi.conquest.guard.CITY, xi.region.RONFAURE)
end
entity.onTrigger = function(player, npc)
    xi.conquest.overseerOnTrigger(player, npc, guardNation, guardType, guardEvent, guardRegion)
end
]];
r = assert(M.parse_script(outpost, 'Outpost_Sandy', cqctx));
eq(r.region, 'Fauregandi', 'conquest script: a post\'s region, by name');
eq(r.guard.type .. '|' .. r.guard.region .. '|' .. r.guard.nation, 'OUTPOST|FAUREGANDI|SANDORIA',
   'conquest script: its post, region and nation constants');
eq(r.nation, "San d'Oria", 'conquest script: a post\'s guard has a nation too');
r = assert(M.parse_script('xi.conquest.overseerOnTrigger(player, npc, xi.nation.BASTOK, xi.conquest.guard.BORDER, 1, xi.region.ZULKHEIM)',
                          'Inline', cqctx));
eq(r.guard.type .. '|' .. r.region, 'BORDER|Zulkheim', 'conquest script: a type and region given in the call itself');
none, why = M.parse_script(jeuno, 'X', { conquest = { common = cq.common, nation = { SANDORIA = cq.nation.SANDORIA,
                                                                                   BASTOK = cq.nation.BASTOK } } });
eq(none, nil, 'conquest script: a Jeuno guard with a nation\'s gear missing is not read');
eq(why, 'conquest.lua has no stock for nation WINDURST', 'conquest script: and why');
r = assert(M.parse_script((outpost:gsub('OUTPOST', 'BORDER'):gsub('FAUREGANDI', 'QUFIMISLAND')), 'Border_Sandy', cqctx));
eq(r.guard.type .. '|' .. r.region, 'BORDER|Qufim Island', 'conquest script: a border guard, a region with its own name');
r = assert(M.parse_script((outpost:gsub('OUTPOST', 'CITY')), 'Odd', cqctx));
eq(r.region, nil, 'conquest script: a guard that is neither outpost nor border has no region');
eq(r.guard.type, 'CITY', 'conquest script: but its type is kept');
none, why = M.parse_script('xi.conquest.overseerOnTrigger(player, npc, nation, 0, 0)', 'X', cqctx);
eq(none, nil, 'conquest script: a nation it can\'t read');
eq(why, 'a conquest guard whose nation it can\'t read', 'conquest script: and why');
none, why = M.parse_script(city, 'X', { conquest = { common = { }, nation = { }, unknown = { } } });
eq(none, nil, 'conquest script: no stock in conquest.lua');
eq(why, 'conquest.lua has no stock', 'conquest script: and why');
none, why = M.parse_script(city, 'X', { });
eq(none == nil and why, 'conquest.lua has no stock', 'conquest script: no conquest.lua read at all');
none, why = M.parse_script(city, 'X', { conquest = { common = cq.common, nation = { SANDORIA = cq.nation.SANDORIA }, unknown = { } } });
eq(none, nil, 'conquest script: a nation conquest.lua has no stock for');
eq(why, 'conquest.lua has no stock for nation BASTOK', 'conquest script: and why');
none, why = M.parse_script('xi.conquest.overseerOnTrigger(player, npc, xi.nation.NOWHERE, 0, 0)', 'X', cqctx);
eq(why, 'conquest.lua has no stock for nation NOWHERE', 'conquest script: a nation it has never heard of');

-- The posts out in the regions: three nations' guards on one spot are one vendor.
local common = { { 4181, 10 }, { 4182, 7 } };
local function guard(zid, post, nation, name, rows, gear)
    return { zid = zid, zone = 'Zone ' .. zid, name = name, nation = nation, post = post, region = 'Region ' .. zid,
             stock = M.union({ common, gear }), rows = rows };
end
local function at(x, z)
    return { { x = x, y = 0, z = z } };
end
local posts, lost = M.join_posts({
    guard(111, 'OUTPOST', 'WINDURST', 'Win', at(10, 20), { { 4500, 900 } }),
    guard(111, 'BORDER', 'BASTOK', 'BasB', at(103, 104), { { 4828, 1500 } }),
    guard(111, 'OUTPOST', 'SANDORIA', 'San', { { x = 0, y = 0, z = 0 }, { x = 10, y = 0, z = 20 } }, { { 4112, 1000 } }),
    guard(104, 'OUTPOST', 'BASTOK', 'Lost', { { x = 0, y = 0, z = 0 } }, { { 4828, 1500 } }),
    guard(111, 'OUTPOST', 'BASTOK', 'Bas', at(10, 20), { { 4828, 1500 } }),
    guard(100, 'OUTPOST', 'WINDURST', 'WinR', at(7, 8), { { 4500, 900 } }),
    guard(111, 'BORDER', 'SANDORIA', 'SanB', at(100, 100), { { 4112, 1000 } }),
    guard(104, 'BORDER', 'WINDURST', 'Nowhere', nil, { { 4500, 900 } }),
});
eq(#posts, 3, 'posts: one per zone and post');
eq(posts[1].zid .. posts[1].post, '100OUTPOST', 'posts: by zone id first');
eq(posts[2].zid .. posts[2].post, '111OUTPOST', 'posts: the outpost before the border');
eq(posts[3].zid .. posts[3].post, '111BORDER', 'posts: and then the border');
local op = posts[2];
eq(op.name, 'Outpost guard', 'posts: named for the post');
eq(posts[3].name, 'Border guard', 'posts: a border guard');
eq(op.zone .. '|' .. op.region, 'Zone 111|Region 111', 'posts: the zone and the region');
eq(ids(op.stock), '4181,4182,4112,4828,4500', 'posts: what every guard sells, then San d\'Oria\'s, Bastok\'s and Windurst\'s gear');
eq(table.concat(op.members, ','), 'San,Bas,Win', 'posts: its guards in nation order, whatever order they came in');
eq(op.spread, 0, 'posts: three guards on one spot are spread 0');
eq(op.row.x .. ',' .. op.row.z, '10,20', 'posts: the spot is the first guard\'s first row away from 0, 0, 0');
eq(op.list, nil, 'posts: no working list left on it');
eq(posts[3].spread, 5, 'posts: the spread is the furthest guard\'s distance on x and z');
eq(table.concat(posts[3].members, ','), 'SanB,BasB', 'posts: two guards hold the border post');
eq(posts[3].row.x, 100, 'posts: the first member\'s spot');
eq(ids(posts[1].stock), '4181,4182,4500', 'posts: a post of one nation\'s guard');
eq(#lost, 2, 'posts: guards that stand nowhere are lost');
local lostnames = { };
for _, g in ipairs(lost) do
    lostnames[g.name] = true;
end
eq(lostnames.Lost and lostnames.Nowhere, true, 'posts: the one at 0, 0, 0 and the one with no row');
eq(#op.missing, 0, 'posts: all three nations hold the outpost');
eq(table.concat(posts[3].missing, ','), 'WINDURST', 'posts: the border lacks a Windurst guard');
eq(table.concat(posts[1].missing, ','), 'SANDORIA,BASTOK', 'posts: a post of one guard lacks the other two');
do
    -- Two outposts in a zone keep apart when their regions differ, and the
    -- spread is between the two guards furthest apart, not from the first.
    local g1 = guard(120, 'OUTPOST', 'SANDORIA', 'A', at(0, 1), { });
    local g2 = guard(120, 'OUTPOST', 'BASTOK', 'B', at(0, 1), { });
    g2.region = 'Elsewhere';
    local two = M.join_posts({ g1, g2 });
    eq(#two, 2, 'posts: two regions in one zone are two posts');
    eq(two[1].region .. '|' .. two[2].region, 'Elsewhere|Region 120', 'posts: ordered by region after the post');
    local w = M.join_posts({ guard(121, 'BORDER', 'SANDORIA', 'S', at(0, 0), { }),
                             guard(121, 'BORDER', 'BASTOK', 'B', at(-3, 0), { }),
                             guard(121, 'BORDER', 'WINDURST', 'W', at(3, 0), { }) });
    eq(w[1].spread, 6, 'posts: the spread is between the two furthest apart');
end

do
    local t = M.render({ [17167] = { 'Ryl.arc. Longbow', 'ryl.arc. longbow', 33 } }, { [230] = { name = "Southern San d'Oria", vendors = {
        { name = 'Aravoge', x = 1, y = 0, kind = 'other', shop = 'conquest', nation = "San d'Oria",
          stock = { { 4181, 10 }, { 17167, 1000, rank = 1, place = 2 }, { 6380, 20000, rank = 10 }, { 13497, 4000, place = 1 } } },
        { name = 'Post', x = 2, y = 0, kind = 'other', shop = 'conquest', region = 'Fauregandi', stock = { { 4181, 10 } } },
        { name = 'Plain', x = 3, y = 0, kind = 'other', shop = 'nation', stock = { { 4181, 10 } } },
    } } });
    eq(t:find('{ 17167, 1000, rank = 1, place = 2 },', 1, true) ~= nil, true, 'render: a rank and a place follow the price');
    eq(t:find('{ 6380, 20000, rank = 10 },', 1, true) ~= nil, true, 'render: a rank alone');
    eq(t:find('{ 13497, 4000, place = 1 },', 1, true) ~= nil, true, 'render: a place alone');
    eq(t:find('{ 4181, 10 },', 1, true) ~= nil, true, 'render: a plain price unchanged');
    eq(t:find('nation = "San d\'Oria"', 1, true) ~= nil, true, 'render: a vendor\'s nation');
    local vs2 = (assert(loadstring or load)(t)()).zones[230].vendors;
    eq(vs2[1].nation, "San d'Oria", 'render: the nation loads back');
    eq(vs2[1].stock[2].rank .. '|' .. vs2[1].stock[2].place, '1|2', 'render: rank and place load back');
    eq(vs2[1].stock[3].rank .. '|' .. tostring(vs2[1].stock[3].place), '10|nil', 'render: a rank alone loads back');
    eq(vs2[1].stock[4].place, 1, 'render: a place alone loads back');
    eq(vs2[1].stock[1].rank, nil, 'render: a plain entry has none');
    eq(vs2[3].region .. '|' .. tostring(vs2[3].nation), 'Fauregandi|nil', 'render: a post has a region and no nation');
    eq(vs2[2].nation, nil, 'render: a vendor with no nation writes none');
end

do
    -- A stock two vendors have is written once, in STOCKS; a vendor of more
    -- than one nation's gear tags each entry with its nation, one of a
    -- single nation doesn't.
    local gear = { { 4181, 10 }, { 17167, 1000, rank = 1, nation = 'SANDORIA' }, { 16433, 1000, rank = 1, nation = 'BASTOK' } };
    local t = M.render({ }, { [111] = { name = 'Z', vendors = {
        { name = 'Outpost guard', x = 1, y = 0, kind = 'armor', shop = 'conquest', region = 'R', stock = gear },
        { name = 'Border guard', x = 2, y = 0, kind = 'armor', shop = 'conquest', region = 'R', stock = gear },
        { name = 'Gate', x = 3, y = 0, kind = 'armor', shop = 'conquest', nation = 'Bastok', stock = gear },
        { name = 'Alone', x = 4, y = 0, kind = 'items', shop = 'general', stock = { { 4112, 7 } } },
    } } });
    eq(select(2, t:gsub('stock = STOCKS%[1%]', '')), 2, 'render: the two posts name one shared stock');
    eq(t:find('local STOCKS = {', 1, true) ~= nil, true, 'render: the shared stocks come first');
    eq(t:find('{ 17167, 1000, rank = 1, nation = "San d\'Oria" },', 1, true) ~= nil, true, 'render: a post\'s gear says whose');
    eq(t:find('{ 17167, 1000, rank = 1 },', 1, true) ~= nil, true, 'render: a single nation\'s guard\'s does not');
    eq(select(2, t:gsub('STOCKS%[', '')), 2, 'render: an unshared stock is written in place');
    local d = (assert(loadstring or load)(t)()).zones[111].vendors;
    eq(d[1].name .. '|' .. d[2].name, 'Alone|Border guard', 'render: the vendors still in name order');
    eq(d[2].stock, d[4].stock, 'render: the two posts load as the one table');
    eq(d[2].stock[2].nation .. '|' .. d[2].stock[3].nation, "San d'Oria|Bastok", 'render: the nations load back');
    eq(d[3].stock[2].nation, nil, 'render: and the gate guard\'s entries have none');
    eq(d[1].stock[1][2], 7, 'render: the unshared stock loads');
    eq(M.render({ }, { [1] = { name = 'Z', vendors = { d[1] } } }):find('local STOCKS', 1, true), nil,
       'render: no STOCKS where no stock is shared');
end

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
-- The conquest guards: nineteen in the cities and Jeuno, a post out in each of the
-- seventeen regions with an outpost guard and a border guard, all for conquest points.
local CIPHERS = { 10114, 10139, 10146, 10180 }; -- Tenzen, Rahal, Kukki-Chebukki, Makki-Chebukki
local gates, cposts, withnation, jeunos, regions = 0, 0, 0, { }, { };
local outposts, borders = 0, 0;
for zid, z in pairs(V.zones) do
    for _, v in ipairs(z.vendors) do
        if (v.shop == 'conquest') then
            local who = v.name .. ' in zone ' .. zid;
            eq(v.map ~= nil and v.xy ~= nil and v.pos ~= nil, true, who .. ' is on a map');
            local warp, rr = nil, nil;
            for _, e in ipairs(v.stock) do
                if (e[1] == 4181) then
                    warp = e;
                elseif (e[1] == 4182) then
                    rr = e;
                end
                eq(type(e[2]), 'number', who .. ' prices item ' .. e[1]);
            end
            eq(warp ~= nil and warp[2], 10, who .. ' sells Scroll of Instant Warp for 10 CP');
            eq(rr ~= nil and rr[2], 7, who .. ' sells Scroll of Instant Reraise for 7 CP');
            for _, id in ipairs(CIPHERS) do
                eq(sells(v, id), false, who .. ' does not sell the cipher ' .. id);
            end
            if (v.region ~= nil) then
                cposts = cposts + 1;
                regions[v.region] = true;
                if (v.name == 'Outpost guard') then
                    outposts = outposts + 1;
                elseif (v.name == 'Border guard') then
                    borders = borders + 1;
                end
                eq(v.nation, nil, who .. ' is a post of three nations and has none');
                eq(sells(v, 17167) and sells(v, 16433) and sells(v, 17159), true,
                   who .. ' sells a San d\'Oria, a Bastok and a Windurst item');
                eq(#v.stock, 179, who .. ' sells every nation\'s gear');
            else
                gates = gates + 1;
                if (v.nation ~= nil) then
                    withnation = withnation + 1;
                else
                    jeunos[zid] = v;
                end
            end
        end
    end
end
eq(gates, 19, 'nineteen conquest guards in the cities and Jeuno');
eq(cposts, 34, 'thirty-four posts out in the regions');
eq(outposts .. '|' .. borders, '17|17', 'an outpost guard and a border guard in each');
local nregions = 0;
for _ in pairs(regions) do
    nregions = nregions + 1;
end
eq(nregions, 17, 'seventeen regions');
eq(withnation, 15, 'fifteen city guards have a nation');
eq(find(111, 'Outpost guard').region, 'Fauregandi', 'the outpost in Beaucedine Glacier keeps Fauregandi');
eq(find(111, 'Border guard').region, 'Fauregandi', 'and so does its border guard');
local nj = 0;
for zid, name in pairs({ [243] = 'Morlepiche', [244] = 'Emitt', [245] = 'Alrauverat', [246] = 'Kochahy-Muwachahy' }) do
    local v = assert(find(zid, name), name .. ' is in the data');
    nj = nj + 1;
    eq(jeunos[zid], v, name .. ' is a Jeuno guard with no nation');
    eq(#v.stock, 179, name .. ' sells every nation\'s gear');
end
eq(nj, 4, 'four Jeuno guards');
for _, w in ipairs({ { 230, 'Aravoge, T.K.', "San d'Oria", 67, 17167 }, { 235, 'Rabid Wolf, I.M.', 'Bastok', 63, 16433 },
                     { 241, 'Harara, W.W.', 'Windurst', 67, 17159 } }) do
    local v = assert(find(w[1], w[2]), w[2] .. ' is in the data');
    eq(v.shop, 'conquest', w[2] .. ' sells for conquest points');
    eq(v.nation, w[3], w[2] .. ' is a ' .. w[3] .. ' guard');
    eq(#v.stock, w[4], w[2] .. ' sells its nation\'s gear and what every guard sells');
    eq(sells(v, w[5]), true, w[2] .. ' sells its own nation\'s gear');
    eq(sells(v, 4181) and sells(v, 4182), true, w[2] .. ' sells the scrolls every guard does');
end
eq(sells(find(230, 'Aravoge, T.K.'), 16433) or sells(find(230, 'Aravoge, T.K.'), 17159), false,
   'a San d\'Oria guard sells no Bastok or Windurst gear');
eq(sells(find(235, 'Rabid Wolf, I.M.'), 17167), false, 'a Bastok guard sells no San d\'Oria gear');
local longbow = nil;
for _, e in ipairs(find(230, 'Aravoge, T.K.').stock) do
    if (e[1] == 17167) then
        longbow = e;
    end
end
eq(longbow[2] .. '|' .. longbow.rank .. '|' .. tostring(longbow.place), '1000|1|nil', 'a rank 1 item for 1000 CP');
eq(longbow.nation, nil, 'a gate guard\'s gear does not say whose: the guard does');
local tagged = { };
for _, e in ipairs(find(111, 'Outpost guard').stock) do
    if (e.nation ~= nil) then
        tagged[e.nation] = (tagged[e.nation] or 0) + 1;
    end
    if (e[1] == 4181) then
        eq(e.nation, nil, 'what every guard sells is no nation\'s');
    end
end
eq(tagged["San d'Oria"] ~= nil and tagged.Bastok ~= nil and tagged.Windurst ~= nil, true,
   'a post\'s gear says which nation\'s it is');
eq(find(111, 'Outpost guard').stock, find(243, 'Morlepiche').stock, 'the posts and Jeuno guards share one stock table');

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
