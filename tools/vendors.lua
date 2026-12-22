--[[
* UberMap - every shop NPC CatsEye has, where it stands on the game's own zone
* map, and what it sells there, from the server's data and with no game running.
*
* Run from the addon's folder, with any Lua 5.1+ (LuaJIT included):
*     luajit tools/vendors.lua [--dry] [--server dir] [--dll file]
*
* Writes lib/vendors.lua.  Do not edit that file by hand: put a correction in
* M.FIXES and run this again.
*
*   scripts/zones/<Zone>/npcs/<Npc>.lua  each script that opens a shop, and the
*                            stock table it opens it with (see M.parse_script).
*   scripts/globals/shop.lua the stock the scripts leave to it: the regional
*                            vendors', the guild vendors', the Curio Vendor
*                            Moogles' and the Valeriano Troupe's.
*   scripts/globals/sparkshop.lua  what the Records of Eminence NPCs sell for
*                            sparks: the item pages of its optionToItem.
*   scripts/globals/conquest.lua  what the conquest guards sell for conquest
*                            points: overseerInvCommon, which every guard has,
*                            and overseerInvNation, by the guard's nation.
*   sql/guild_shops.sql      the stock of the guilds' own shops, which the
*                            scripts open with player:sendGuild, and the lowest
*                            and highest price of each item.
*   sql/npc_list.sql         where each NPC stands.  A name can stand in several
*                            zones, so a script takes only the rows of its own
*                            zone's folder; a row hidden (status) or at 0, 0, 0
*                            is not a spot an NPC is at.  Its content tags,
*                            with M.CONTENT, say which NPCs CatsEye has.
*   scripts/enum/item.lua    the item names the stock tables use, as ids.
*   sql/item_basic.sql       the items' names and auction house categories.
*   sql/item_equipment.sql   the level gear is worn from, and
*   sql/spell_list.sql       the levels each job learns a spell at: what is
*                            above CatsEye's level cap is left out of a stock.
*   scripts/enum/zone.lua    the zone folder names and ids.
*
* A spot goes onto the game's own map with place.lua's code: the game's map
* table, which this reads out of FFXiMain.dll on disk, gives u, v and the grid
* reference <pos> names.  Where the game has several maps of a zone, the spot is
* on the one it falls inside, preferring the maps lib/zonemaps.lua has art for,
* and failing that the one it is furthest from the edge of.  The files can't
* say more (the game asks the zone's collision), so such a vendor is listed as
* ambiguous in the run's report.  Items are kept by id; the names the search
* box matches are the short names the game shows ('Poison' for a scroll).
*
* Everything above main() reads no files of its own and is checked by
* test/test_vendortool.lua.
--]]

local M = { };

--[[
* Vendors the data gets wrong, by '<zone id>|<npc name>' (the name as the
* server spells it, 'Curio_Vendor_Moogle'): { map = n, x = , y = }.  'map'
* forces the game's map the spot is on; 'x', 'y' replace the spot (on the map
* plane, the server's pos_x and pos_z).  Either may be given alone.  Kept
* here, with the reason, so a run doesn't undo them.  For example:
*     -- The server stands this NPC where the game has none, at 0, 0.  The
*     -- game has her at (G-8).
*     ['240|Some_Npc'] = { x = 12.5, y = -30 },
--]]
M.FIXES = {
};

--[[
* Only what CatsEye has released, as bg-wiki's CatsEyeXI pages confirm it, is
* listed: the server data is LandSandBoat's, which has the whole game.
*
* The content tags (sql/npc_list.sql's content_tag) an NPC may carry and be
* listed.  Untagged rows are the base game and Rise of the Zilart; CoP, ToAU
* and WotG CatsEye has whole.  Abyssea, Seekers of Adoulin and Rhapsodies are
* there only in part (Vision of Abyssea's three zones; the Geomancer and Rune
* Fencer jobs; RoV's story to 2-30) and a tag can't say which part, so an NPC
* tagged with one of those, or with ACP, MKE or ASA (still to come), is left
* out unless M.CONFIRMED names it.
--]]
M.CONTENT = { COP = true, TOAU = true, WOTG = true };

-- NPCs tagged with content CatsEye has only part of, which its wiki shows it
-- has, by the server's spelling of the name, and where the wiki says.
M.CONFIRMED = {
    Rolandienne         = "a sparks NPC, Southern San d'Oria (G-10)",
    Isakoth             = 'a sparks NPC, Bastok Markets (E-11)',
    Curio_Vendor_Moogle = "by the Mog House of each nation's port",
};

--[[
* Zones CatsEye doesn't have, by id: their vendors are left out.  The wiki
* lists neither among what CatsEye has, and the Mog Garden's rows are untagged,
* so M.CONTENT alone wouldn't keep its vendor out.
--]]
M.ABSENT = {
    [256] = 'Western Adoulin',
    [280] = 'Mog Garden',
};

-- CatsEye's level cap.  Gear worn from above it, and the scroll of a spell no
-- job learns at or below it, are left out of a stock: they are of the content
-- that raised the cap (the wiki: "All retail abilities up to 75").
M.LEVEL_CAP = 75;

-- Items left out of every stock that the rules above can't tell, by id, and why.
M.NOT_SOLD = {
    [5106] = 'Inundation: the wiki says it "is not currently learnable"',
};

--[[
* The Wizardoll: CatsEye's own NPC, which the server data doesn't have, from
* bg-wiki's CatsEyeXI NPCs page.  It teaches spells for sparks of eminence and
* stands about 2 yalms from each nation's sparks NPC.  The wiki gives only its
* grid square, so each spot here is the one /pos gives in game: its first two
* numbers, x and y (Z: is the height).  'pos' is the wiki's square, and the run
* reports a spot that falls outside it.
*
* Its stock is the page's, in the page's order: { spell, tier, sparks }, the
* spell named as its scroll is in item_basic, less 'scroll_of_'.  It teaches a
* spell outright rather than selling the scroll, but the scroll's item is what
* the search box and the panel know a spell by.  'tiers' is what each tier
* needs.  Its Eminence armor (ACE only: 15,000 sparks, a used Sky Orb and an
* augmented Solid Mail, Doublet +1 or Linen Robe +1) is CatsEye's own items,
* which item_basic doesn't have, so the panel only notes it.
--]]
M.WIZARDOLL = {
    name  = 'Wizardoll',
    tiers = { 'Memorandoll', 'Rank 3', 'Rank 4' },
    spots = {
        { zid = 230, x =  -84.30, y =  -52.84, pos = '(G-10)' },  -- by Rolandienne
        { zid = 235, x = -341.63, y = -172.87, pos = '(E-11)' },  -- by Isakoth
        { zid = 241, x =   87.35, y =  -44.94, pos = '(J-10)' },  -- by Fhelm Jobeizat
    },
    stock = {
        -- White magic.
        { 'cure', 1, 10 }, { 'cure_ii', 1, 90 }, { 'cure_iii', 2, 500 }, { 'cure_iv', 3, 3500 },
        { 'curaga', 1, 210 }, { 'curaga_ii', 2, 1500 }, { 'curaga_iii', 3, 3000 },
        { 'regen', 1, 600 }, { 'regen_ii', 3, 1100 }, { 'raise', 2, 800 },
        { 'poisona', 1, 30 }, { 'paralyna', 1, 50 }, { 'blindna', 1, 150 }, { 'silena', 1, 350 },
        { 'cursna', 2, 1300 }, { 'stona', 3, 2800 },
        { 'protect', 1, 30 }, { 'protect_ii', 2, 1000 }, { 'protect_iii', 3, 4800 }, { 'protectra_ii', 2, 1000 },
        { 'shell', 1, 240 }, { 'shell_ii', 2, 2500 }, { 'shellra_ii', 3, 2200 },
        { 'aquaveil', 1, 60 }, { 'blink', 1, 320 }, { 'stoneskin', 2, 1100 }, { 'haste', 3, 2800 },
        { 'sneak', 1, 400 }, { 'invisible', 2, 800 },
        { 'enthunder', 1, 210 }, { 'enstone', 1, 280 }, { 'enaero', 1, 350 },
        { 'enblizzard', 2, 500 }, { 'enfire', 2, 700 }, { 'enwater', 2, 1000 },
        { 'dia', 1, 10 }, { 'dia_ii', 2, 1500 }, { 'banish', 1, 20 }, { 'banish_ii', 2, 1300 },
        { 'slow', 1, 130 }, { 'flash', 3, 4200 }, { 'repose', 3, 4500 },
        -- Black magic.
        { 'stone', 1, 10 }, { 'stone_ii', 2, 900 }, { 'water', 1, 20 }, { 'water_ii', 2, 1300 },
        { 'aero', 1, 50 }, { 'aero_ii', 2, 1800 }, { 'fire', 1, 130 }, { 'fire_ii', 3, 2500 },
        { 'blizzard', 1, 240 }, { 'blizzard_ii', 3, 3400 }, { 'thunder', 1, 500 }, { 'thunder_ii', 3, 4300 },
        { 'poison', 1, 10 }, { 'poison_ii', 3, 3500 }, { 'blind', 1, 20 }, { 'bio', 1, 50 }, { 'bio_ii', 2, 1900 },
        { 'dispel', 2, 9700 }, { 'distract', 2, 3700 }, { 'stun', 3, 4000 },
        { 'sleep', 1, 350 }, { 'sleep_ii', 3, 2800 }, { 'sleepga', 2, 1500 },
        { 'shock', 1, 210 }, { 'rasp', 1, 280 }, { 'choke', 1, 350 },
        { 'frost', 2, 570 }, { 'burn', 2, 700 }, { 'drown', 2, 1000 },
        { 'absorb-tp', 3, 4000 }, { 'shock_spikes', 2, 1200 },
        -- Songs.
        { 'knights_minne', 1, 5 }, { 'knights_minne_ii', 2, 140 }, { 'knights_minne_iii', 3, 790 },
        { 'valor_minuet', 1, 5 }, { 'valor_minuet_ii', 2, 170 }, { 'valor_minuet_iii', 3, 850 },
        { 'armys_paeon', 1, 10 }, { 'armys_paeon_ii', 1, 50 }, { 'armys_paeon_iii', 2, 500 }, { 'armys_paeon_iv', 3, 910 },
        { 'foe_requiem', 1, 10 }, { 'foe_requiem_ii', 1, 70 }, { 'foe_requiem_iii', 3, 600 }, { 'foe_requiem_iv', 3, 1100 },
        { 'sword_madrigal', 1, 30 }, { 'sheepfoe_mambo', 1, 40 }, { 'advancing_march', 2, 320 },
        { 'hunters_prelude', 2, 400 }, { 'raptor_mazurka', 3, 660 }, { 'battlefield_elegy', 3, 670 },
        -- Ninjutsu, each with 99 of its tool.
        { 'katon_ichi', 1, 300 }, { 'suiton_ichi', 1, 300 }, { 'raiton_ichi', 1, 300 },
        { 'doton_ichi', 1, 300 }, { 'huton_ichi', 1, 300 }, { 'hyoton_ichi', 1, 300 },
        { 'monomi_ichi', 2, 1400 },
    },
};

-- The categories a vendor falls in, in the order a tie is broken, and the
-- auction house categories (item_basic's aH) each holds.  Anything else is
-- 'other': 0, 27, 36, 37, 46, 50, 64, 65, 99, 255 and ones the file doesn't have.
M.KINDS = { 'weapons', 'armor', 'magic', 'items', 'food', 'materials', 'furnishings', 'other' };
M.KIND_AH = {
    weapons     = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 62 },
    armor       = { 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26 },
    magic       = { 28, 29, 30, 31, 32, 45, 60 },
    items       = { 33, 15, 47, 48, 49, 61 },
    food        = { 51, 52, 53, 54, 55, 56, 57, 58, 59 },
    materials   = { 35, 38, 39, 40, 41, 42, 43, 44, 63 },
    furnishings = { 34 },
};

-- Words a name keeps lower case but for its first word.
M.SMALL = { of = true, the = true, de = true, du = true, la = true };
M.ROMAN = { ii = true, iii = true, iv = true, v = true, vi = true, vii = true, viii = true, ix = true, x = true };

--[[
* The pages of sparkshop.lua's optionToItem that are not stock, by number, and
* why.  Pages whose entries are not items for sparks (20 trades vouchers for
* other currencies) fall out by themselves, as they name no item.
--]]
M.SPARK_SKIP = {
    -- Alter Ego Extravaganza ciphers: the menu offers them only while that
    -- campaign runs.
    [12] = true,
};

--[[
* The entries of conquest.lua's overseer stock that are not on sale, by menu
* option, and why.  The four ciphers are on the menu only while the Alter Ego
* Extravaganza runs (getArg1's 'cipher', from xi.extravaganza.campaignActive).
--]]
M.CONQUEST_SKIP = {
    [32937] = true, -- Cipher: Tenzen
    [32938] = true, -- Cipher: Rahal
    [32939] = true, -- Cipher: Kukki-Chebukki
    [32942] = true, -- Cipher: Makki-Chebukki
};

-- The nations whose guards sell their own gear, in the order a Jeuno guard
-- (xi.nation.OTHER, who sells each buyer their own nation's) lists them.
M.NATIONS = { 'SANDORIA', 'BASTOK', 'WINDURST' };
M.NATION_NAME = { SANDORIA = "San d'Oria", BASTOK = 'Bastok', WINDURST = 'Windurst' };

-- What a conquest guard's post out in a region is called on the map, by its
-- guardType: the three nations' guards of a post are one point (M.join_posts).
M.POST_NAME = { OUTPOST = 'Outpost guard', BORDER = 'Border guard' };

-- Region names the constants don't make readable by themselves.
M.REGIONS = {
    ARAGONEU      = 'Aragoneu',
    QUFIMISLAND   = 'Qufim Island',
    TAVNAZIANARCH = 'Tavnazian Archipelago',
};

local function trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''));
end

--[[
* ---------------------------------------------------------------------------
* Reading Lua.
* ---------------------------------------------------------------------------
--]]

-- A script without its comments: '--' to the end of the line (a block comment
-- opens at '--[[' and is dropped whole).
function M.strip(text)
    text = text:gsub('%-%-%[(=*)%[.-%]%1%]', '');
    return (text:gsub('%-%-[^\r\n]*', ''));
end

--[[
* The text inside the braces that open at 'open' (the position of a '{'), and
* the position after the closing one, or nil if they never close.  Braces in
* quotes don't count.
--]]
function M.balanced(text, open)
    local depth, i, n, quote = 0, open, #text, nil;
    while (i <= n) do
        local c = text:sub(i, i);
        if (quote ~= nil) then
            if (c == '\\') then
                i = i + 1;
            elseif (c == quote) then
                quote = nil;
            end
        elseif (c == '"' or c == "'") then
            quote = c;
        elseif (c == '{') then
            depth = depth + 1;
        elseif (c == '}') then
            depth = depth - 1;
            if (depth == 0) then
                return text:sub(open + 1, i - 1), i + 1;
            end
        end
        i = i + 1;
    end
    return nil;
end

-- The body of the first table that follows a match of 'pat' in 'text' (from
-- 'init'), and where it ends; nil if none.
function M.table_after(text, pat, init)
    local _, e = text:find(pat, init or 1);
    if (e == nil) then
        return nil;
    end
    local open = text:find('{', e + 1, true);
    if (open == nil) then
        return nil;
    end
    return M.balanced(text, open);
end

-- The top-level groups of a table body, each as its inside text, in order.
function M.groups(body)
    local out, pos = { }, 1;
    while (true) do
        local open = body:find('{', pos, true);
        if (open == nil) then
            break;
        end
        local inside, after = M.balanced(body, open);
        if (inside == nil) then
            break;
        end
        table.insert(out, inside);
        pos = after;
    end
    return out;
end

-- The '[xi.kind.NAME] = { ... }' entries of a table body: { { key = 'NAME',
-- body = ... }, ... } in order.
function M.keyed(body)
    local out, pos = { }, 1;
    while (true) do
        local s, e, key = body:find('%[%s*xi%.[%w_.]+%.([%w_]+)%s*%]%s*=%s*{', pos);
        if (s == nil) then
            break;
        end
        local inside, after = M.balanced(body, e);
        if (inside == nil) then
            break;
        end
        table.insert(out, { key = key, body = inside });
        pos = after;
    end
    return out;
end

-- The item enum, as raw constant name -> id ('SCROLL_OF_POISON' -> 4828).
function M.parse_consts(text)
    local out = { };
    for name, id in text:gmatch('\n%s*([%u%d_]+)%s*=%s*(%d+)') do
        out[name] = tonumber(id);
    end
    return out;
end

--[[
* The stock a table body holds, as { { id, price }, ... } (price nil where it
* isn't a plain number), and the item names it uses that 'consts' doesn't have.
* Entries are '{ item, price [, more] }' groups; older files give a flat list,
* item, price, item, price.  An item is 'xi.item.NAME' or a number.
--]]
function M.entries(body, consts)
    local out, unknown = { }, { };
    local function item(tok)
        tok = trim(tok);
        local name = tok:match('^xi%.item%.([%w_]+)$');
        local id = name and consts[name] or tonumber(tok);
        if (id == nil) then
            table.insert(unknown, name or tok);
        end
        return id;
    end
    local function fields(s)
        local f = { };
        for part in (s .. ','):gmatch('([^,]*),') do
            part = trim(part);
            if (part ~= '') then
                table.insert(f, part);
            end
        end
        return f;
    end
    if (body:find('{', 1, true) ~= nil) then
        for _, g in ipairs(M.groups(body)) do
            local f = fields(g);
            local id = f[1] and item(f[1]);
            if (id ~= nil) then
                table.insert(out, { id, tonumber(f[2] or '') });
            end
        end
    else
        local f = fields(body);
        for i = 1, #f, 2 do
            local id = item(f[i]);
            if (id ~= nil) then
                table.insert(out, { id, tonumber(f[i + 1] or '') });
            end
        end
    end
    return out, unknown;
end

-- The lists of stock joined, an item once, as the first list that has it gives it.
function M.union(lists)
    local out, seen = { }, { };
    for _, list in ipairs(lists) do
        for _, e in ipairs(list) do
            if (not seen[e[1]]) then
                seen[e[1]] = true;
                table.insert(out, e);
            end
        end
    end
    return out;
end

--[[
* ---------------------------------------------------------------------------
* The server's shop.lua.
* ---------------------------------------------------------------------------
--]]

--[[
* What scripts/globals/shop.lua holds that the NPC scripts leave to it:
*   guild      skill constant ('COOKING') -> the stock of xi.shop.generalGuildStock
*   curio      every page of xi.shop.curioVendorMoogleStock, joined
*   region_of  an NPC's name -> its region constant ('ARAGONEU'), from regionalVendorTable
*   region_stock  region constant -> regionalStockTable's stock
*   valeriano  the stock inside handleValerianoShop
* and 'unknown', the item names it uses that 'consts' doesn't have.
--]]
function M.parse_shop_lua(text, consts)
    text = M.strip(text);
    local out = { guild = { }, curio = { }, region_of = { }, region_stock = { }, valeriano = { }, unknown = { } };
    local function stock(body)
        local list, unknown = M.entries(body, consts);
        for _, u in ipairs(unknown) do
            table.insert(out.unknown, u);
        end
        return list;
    end
    local body = M.table_after(text, 'xi%.shop%.generalGuildStock%s*=');
    for _, k in ipairs(body and M.keyed(body) or { }) do
        out.guild[k.key] = stock(k.body);
    end
    body = M.table_after(text, 'xi%.shop%.curioVendorMoogleStock%s*=');
    local pages = { };
    for _, k in ipairs(body and M.keyed(body) or { }) do
        table.insert(pages, stock(k.body));
    end
    out.curio = M.union(pages);
    body = M.table_after(text, 'local%s+regionalVendorTable%s*=');
    for name, region in (body or ''):gmatch("%['([^']+)'%s*%]%s*=%s*{%s*xi%.region%.([%w_]+)") do
        out.region_of[name] = region;
    end
    body = M.table_after(text, 'local%s+regionalStockTable%s*=');
    for _, k in ipairs(body and M.keyed(body) or { }) do
        out.region_stock[k.key] = stock(k.body);
    end
    local s = text:find('xi%.shop%.handleValerianoShop%s*=');
    body = s and M.table_after(text, 'local%s+stock%s*=', s);
    out.valeriano = body and stock(body) or { };
    return out;
end

-- The '[n] = { ... }' entries of a table body: { { key = n, body = ... }, ... }
-- in order of n.
function M.numbered(body)
    local out, pos = { }, 1;
    while (true) do
        local s, e, n = body:find('%[%s*(%d+)%s*%]%s*=%s*{', pos);
        if (s == nil) then
            break;
        end
        local inside, after = M.balanced(body, e);
        if (inside == nil) then
            break;
        end
        table.insert(out, { key = tonumber(n), body = inside });
        pos = after;
    end
    table.sort(out, function (a, b) return a.key < b.key; end);
    return out;
end

--[[
* What scripts/globals/sparkshop.lua sells for sparks: the pages of its
* optionToItem, page by page and each in the order its menu lists them, joined
* into one stock of { id, cost } -- the cost in sparks -- and the item names it
* uses that 'consts' doesn't have.  A page in M.SPARK_SKIP is left out, and so
* is an entry that names no item (a currency exchange's).
--]]
function M.parse_sparkshop(text, consts)
    text = M.strip(text);
    local pages, unknown = { }, { };
    local body = M.table_after(text, 'local%s+optionToItem%s*=');
    for _, page in ipairs(body and M.numbered(body) or { }) do
        if (not M.SPARK_SKIP[page.key]) then
            local list = { };
            for _, e in ipairs(M.numbered(page.body)) do
                local tok  = e.body:match('id%s*=%s*([%w_.]+)');
                local cost = tonumber(e.body:match('cost%s*=%s*(%d+)') or '');
                if (tok ~= nil and cost ~= nil) then
                    local name = tok:match('^xi%.item%.([%w_]+)$');
                    local id = name and consts[name] or tonumber(tok);
                    if (id == nil) then
                        table.insert(unknown, name or tok);
                    else
                        table.insert(list, { id, cost });
                    end
                end
            end
            table.insert(pages, list);
        end
    end
    return { stock = M.union(pages), unknown = unknown };
end

--[[
* What scripts/globals/conquest.lua's guards sell for conquest points: 'common',
* overseerInvCommon's stock, which every guard sells, and 'nation', the stock of
* overseerInvNation by nation constant ('SANDORIA'), each in the order of its
* menu options, as { id, cp, rank = n, place = n, nation = c } -- 'rank' the
* rank in the nation's army a buyer needs, 'place' the place in conquest the
* nation must hold (1: first; 2: first or second), 'nation' the constant of the
* nation whose gear it is, each left off where there is none.  And 'unknown',
* the item names it uses that 'consts' doesn't have.  An option in
* M.CONQUEST_SKIP is left out.
--]]
function M.parse_conquest(text, consts)
    text = M.strip(text);
    local out = { common = { }, nation = { }, unknown = { } };
    local function stock(body, nation)
        local list = { };
        for _, e in ipairs(M.numbered(body)) do
            local tok = e.body:match('item%s*=%s*([%w_.]+)');
            local cp  = tonumber(e.body:match('cp%s*=%s*(%d+)') or '');
            if (tok ~= nil and cp ~= nil and not M.CONQUEST_SKIP[e.key]) then
                local name = tok:match('^xi%.item%.([%w_]+)$');
                local id = name and consts[name] or tonumber(tok);
                if (id == nil) then
                    table.insert(out.unknown, name or tok);
                else
                    table.insert(list, { id, cp, rank = tonumber(e.body:match('rank%s*=%s*(%d+)') or ''),
                                         place = tonumber(e.body:match('place%s*=%s*(%d+)') or ''),
                                         nation = nation });
                end
            end
        end
        return list;
    end
    local body = M.table_after(text, 'local%s+overseerInvCommon%s*=');
    out.common = body and stock(body) or { };
    body = M.table_after(text, 'local%s+overseerInvNation%s*=');
    for _, k in ipairs(body and M.keyed(body) or { }) do
        out.nation[k.key] = stock(k.body, k.key);
    end
    return out;
end

-- A region constant as a name: 'ELSHIMO_LOWLANDS' is 'Elshimo Lowlands'.
function M.region_name(const)
    if (M.REGIONS[const] ~= nil) then
        return M.REGIONS[const];
    end
    local words = { };
    for w in const:gmatch('[^_]+') do
        table.insert(words, w:sub(1, 1) .. w:sub(2):lower());
    end
    return table.concat(words, ' ');
end

--[[
* ---------------------------------------------------------------------------
* The SQL.
* ---------------------------------------------------------------------------
--]]

local function unescape(s)
    return (s:gsub("\\(.)", '%1'));
end

--[[
* The items of sql/item_basic.sql: { [id] = { name, sortname, ah } }, and for ah
* the number the file's '@CONSTANT' gives (a 'SET @X = n;' near the top of the
* file).  'want' is a set of ids to keep, or nil for all.
--]]
function M.parse_items(text, want)
    local consts = { };
    for name, n in text:gmatch('SET @([%w_]+)%s*=%s*(%d+)') do
        consts[name] = tonumber(n);
    end
    local out = { };
    local pat = "VALUES %((%d+),%d+,'(.-)','(.-)',@?[%w_]+,%d+,%d+,(@?[%w_]+),%d+%);";
    for id, name, sort, ah in text:gmatch(pat) do
        id = tonumber(id);
        if (want == nil or want[id]) then
            local n = tonumber(ah) or consts[ah:sub(2)];
            out[id] = { name = unescape(name), sortname = unescape(sort), ah = n };
        end
    end
    return out;
end

--[[
* The rows of sql/npc_list.sql whose name is in the set 'names' (the server's
* spelling): { name, display, zid, x, y, z, status, tag } each, 'tag' the
* content tag ('SOA'), nil for none.  An NPC's id holds its zone (0x01000000 +
* zone * 4096 + its index); the file's order is x, the height, then the plane's
* other axis, so on the map plane it is (x, z).
--]]
function M.parse_npc_list(text, names)
    local out = { };
    local pat = "VALUES %((%d+),'(.-)','(.-)',%-?[%d.]+,(%-?[%d.e%-]+),(%-?[%d.e%-]+),(%-?[%d.e%-]+),"
              .. "%d+,%d+,%d+,%d+,%d+,%d+,(%d+),%d+,0x%x*,%d+,([^,]+),";
    for id, name, display, x, y, z, status, tag in text:gmatch(pat) do
        name = unescape(name);
        if (names[name]) then
            table.insert(out, { name = name, display = unescape(display),
                                zid = math.floor((tonumber(id) - 0x1000000) / 4096),
                                x = tonumber(x), y = tonumber(y), z = tonumber(z), status = tonumber(status),
                                tag = tag:match("^'(.*)'$") });
        end
    end
    return out;
end

-- Whether a row of the above is somewhere an NPC stands: not hidden, not at 0, 0, 0.
function M.standing(row)
    return row.status == 0 and not (row.x == 0 and row.y == 0 and row.z == 0);
end

-- Whether CatsEye has an NPC of content tag 'tag' (nil for none) and server name 'name'.
function M.on_catseye(tag, name)
    return tag == nil or M.CONTENT[tag] == true or M.CONFIRMED[name] ~= nil;
end

-- sql/item_equipment.sql as { [id] = the level the gear is worn from }.
function M.parse_gear_levels(text)
    local out = { };
    for id, lv in text:gmatch("INSERT INTO `item_equipment` VALUES %((%d+),'.-',(%d+),") do
        out[tonumber(id)] = tonumber(lv);
    end
    return out;
end

--[[
* sql/spell_list.sql as { [name] = the lowest level a job learns it at }, false
* for a spell no job learns.  'jobs' is a byte a job, WAR's first.
--]]
function M.parse_spell_levels(text)
    local out = { };
    for name, hex in text:gmatch("INSERT INTO `spell_list` VALUES %(%d+,'(.-)',0x(%x+),") do
        local lo = false;
        for b in hex:gmatch('%x%x') do
            local n = tonumber(b, 16);
            if (n > 0 and (lo == false or n < lo)) then
                lo = n;
            end
        end
        out[name] = lo;
    end
    return out;
end

--[[
* Whether CatsEye sells item 'id' (parse_items' entry 'it'): not one of
* M.NOT_SOLD, not gear worn from above M.LEVEL_CAP, not the scroll of a spell
* no job learns at or below it.  'gear' and 'spells' are parse_gear_levels' and
* parse_spell_levels' tables.  A scroll the spell list has no row for (Instant
* Warp, which is used as an item) is sold.
--]]
function M.sold(id, it, gear, spells)
    if (M.NOT_SOLD[id] ~= nil or (gear[id] or 0) > M.LEVEL_CAP) then
        return false;
    end
    local lv = spells[it.name:match('^scroll_of_(.+)$') or ''];
    return lv == nil or (lv ~= false and lv <= M.LEVEL_CAP);
end

-- parse_items' items by name: { [name] = id }, the lowest id where two share one.
function M.item_ids(items)
    local out = { };
    for id, it in pairs(items) do
        if (out[it.name] == nil or id < out[it.name]) then
            out[it.name] = id;
        end
    end
    return out;
end

--[[
* M.WIZARDOLL's stock as stock entries, { scroll's item id, sparks, need = what
* its tier needs }, in its order, and the spells 'ids' (item_ids') has no
* scroll for.
--]]
function M.wizardoll_stock(ids)
    local stock, unknown = { }, { };
    for _, e in ipairs(M.WIZARDOLL.stock) do
        local id = ids['scroll_of_' .. e[1]];
        if (id == nil) then
            table.insert(unknown, e[1]);
        else
            table.insert(stock, { id, e[3], need = M.WIZARDOLL.tiers[e[2]] });
        end
    end
    return stock, unknown;
end

-- sql/guild_shops.sql as { [guildid] = { { id, lowest price, highest price }, ... } },
-- in the file's order.  The server moves a guild's price between the two as its stock
-- falls and rises; an item with no daily increase is never restocked by the guild
-- itself, so it is marked resale = true.
function M.parse_guild_shops(text)
    local out = { };
    local pat = 'VALUES %((%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+)%)';
    for g, id, lo, hi, _, inc in text:gmatch(pat) do
        g = tonumber(g);
        out[g] = out[g] or { };
        local e = { tonumber(id), tonumber(lo), tonumber(hi) };
        if (tonumber(inc) == 0) then
            e.resale = true;
        end
        table.insert(out[g], e);
    end
    return out;
end

--[[
* ---------------------------------------------------------------------------
* A script's shop.
* ---------------------------------------------------------------------------
--]]

local CALLS = {
    { 'general',       'xi%.shop%.general%(' },
    { 'nation',        'xi%.shop%.nation%(' },
    { 'guildgeneral',  'xi%.shop%.generalGuild%(' },
    { 'regional',      'xi%.shop%.handleRegionalShop%(' },
    { 'curio',         'xi%.shop%.curioVendorMoogle%(' },
    { 'troupe',        'xi%.shop%.handleValerianoShop' },
    { 'guild',         ':sendGuild%(' },
    { 'sparks',        'xi%.sparkshop%.onTrigger%(' },
    { 'conquest',      'xi%.conquest%.overseerOnTrigger%(' },
};

-- Whether a script opens a shop of a kind this reads (a celebratory chest's is
-- event-only and doesn't count).
function M.opens_shop(text)
    text = M.strip(text);
    for _, c in ipairs(CALLS) do
        if (text:find(c[2]) ~= nil) then
            return true;
        end
    end
    return false;
end

--[[
* The shop a script opens: { shop, stock, hours, region, nation, guard, unknown }
* or nil and why.  'name' is the script's NPC (as the server spells it), 'ctx'
* holds ctx.consts (M.parse_consts of the items), ctx.shop (M.parse_shop_lua's),
* ctx.guild_shops (M.parse_guild_shops'), ctx.sparks (M.parse_sparkshop's) and
* ctx.conquest (M.parse_conquest's).  The shop is the first call in the script;
* the stock is every call's, joined.  A 'sparks' shop's prices are in sparks,
* not gil, and a 'conquest' shop's in conquest points.
*
* A conquest guard sells what every guard does and then its nation's gear: the
* nation is its script's guardNation, and 'nation' its name ("San d'Oria").  A
* Jeuno guard's is xi.nation.OTHER, who sells each buyer their own nation's
* gear, so its stock has all three nations' and its 'nation' is nil.  'guard'
* is { nation, type, region }, the script's constants ('SANDORIA', 'OUTPOST',
* 'FAUREGANDI'); a guard posted out in a region (type OUTPOST or BORDER) has
* that region's name in 'region' too.
*
* A general or nation shop's stock is the table its second argument names: the
* '{ ... }' it was given, or every 'local <name> = { ... }' of that name (two
* menu options each with a stock of their own, stockA and stockB, give both).
* Only that table counts: a script's other lists of items (a quest's reward
* in npcUtil.giveItem) are not stock.
--]]
function M.parse_script(text, name, ctx)
    text = M.strip(text);
    local calls = { };
    for _, c in ipairs(CALLS) do
        local init = 1;
        while (true) do
            local s, e = text:find(c[2], init);
            if (s == nil) then
                break;
            end
            table.insert(calls, { type = c[1], pos = s, after = e + 1 });
            init = e + 1;
        end
    end
    if (#calls == 0) then
        return nil, 'no shop call';
    end
    table.sort(calls, function (a, b) return a.pos < b.pos; end);

    local lists, unknown, why, hours, region, nation, guard = { }, { }, nil, nil, nil, nil, nil;
    local function add(list, unk)
        table.insert(lists, list);
        for _, u in ipairs(unk or { }) do
            table.insert(unknown, u);
        end
    end
    for _, c in ipairs(calls) do
        local t = c.type;
        if (t == 'general' or t == 'nation') then
            local rest = text:sub(c.after);
            local arg = rest:match('^%s*[%w_]+%s*,%s*([%w_{]+)');
            if (arg == nil) then
                why = why or 'a shop call whose stock it can\'t read';
            elseif (arg == '{') then
                local body = M.balanced(rest, rest:find('{', 1, true));
                add(M.entries(body or '', ctx.consts));
            else
                local found = false;
                local pat = 'local%s+' .. arg .. '%s*=%s*{';
                local init = 1;
                while (true) do
                    local s, e = text:find(pat, init);
                    if (s == nil) then
                        break;
                    end
                    local body, after = M.balanced(text, e);
                    if (body ~= nil) then
                        found = true;
                        add(M.entries(body, ctx.consts));
                    end
                    init = after or (e + 1);
                end
                if (not found) then
                    why = why or ('no table named ' .. arg);
                end
            end
        elseif (t == 'guildgeneral') then
            local skill = text:match('guildSkillId%s*=%s*xi%.skill%.([%w_]+)')
                       or text:match('generalGuildStock%[%s*xi%.skill%.([%w_]+)');
            if (skill == nil or ctx.shop.guild[skill] == nil) then
                why = why or ('no guild stock for skill ' .. tostring(skill));
            else
                add(ctx.shop.guild[skill]);
            end
        elseif (t == 'guild') then
            local id, open, close, holiday = text:sub(c.after):match('^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)');
            if (id == nil) then
                why = why or 'a sendGuild call with arguments that aren\'t numbers';
            elseif (ctx.guild_shops[tonumber(id)] == nil) then
                why = why or ('guild_shops.sql has no guild ' .. id);
            else
                add(ctx.guild_shops[tonumber(id)]);
                hours = hours or { tonumber(open), tonumber(close), tonumber(holiday) };
            end
        elseif (t == 'regional') then
            local r = ctx.shop.region_of[name];
            if (r == nil or ctx.shop.region_stock[r] == nil) then
                why = why or ('shop.lua\'s regionalVendorTable has no ' .. name);
            else
                add(ctx.shop.region_stock[r]);
                region = region or M.region_name(r);
            end
        elseif (t == 'curio') then
            add(ctx.shop.curio);
        elseif (t == 'troupe') then
            add(ctx.shop.valeriano);
        elseif (t == 'sparks') then
            if (ctx.sparks == nil or #ctx.sparks.stock == 0) then
                why = why or 'sparkshop.lua has no stock';
            else
                add(ctx.sparks.stock);
            end
        elseif (t == 'conquest') then
            -- overseerOnTrigger(player, npc, guardNation, guardType, guardEvent
            -- [, guardRegion]): each a constant, or the local naming one.
            local args = { };
            for a in (text:sub(c.after):match('^([^)]*)') or ''):gmatch('[^,]+') do
                table.insert(args, trim(a));
            end
            local function const(arg, enum)
                if (arg == nil or not arg:match('^[%w_.]+$')) then
                    return nil;
                end
                local pre = 'xi%.' .. enum .. '%.';
                return arg:match('^' .. pre .. '([%w_]+)$')
                    or text:match('local%s+' .. arg:gsub('%.', '%%.') .. '%s*=%s*' .. pre .. '([%w_]+)');
            end
            local n = const(args[3], 'nation');
            local cq = ctx.conquest;
            local gap = nil;
            for _, k in ipairs(M.NATIONS) do
                if (cq ~= nil and cq.nation[k] == nil) then
                    gap = gap or k;
                end
            end
            if (n == nil) then
                why = why or 'a conquest guard whose nation it can\'t read';
            elseif (cq == nil or (#cq.common == 0 and next(cq.nation) == nil)) then
                why = why or 'conquest.lua has no stock';
            elseif (n == 'OTHER') then
                -- A Jeuno guard sells every nation's gear, so it needs them all.
                if (gap ~= nil) then
                    why = why or ('conquest.lua has no stock for nation ' .. gap);
                else
                    add(cq.common);
                    for _, k in ipairs(M.NATIONS) do
                        add(cq.nation[k]);
                    end
                end
            elseif (M.NATION_NAME[n] == nil or cq.nation[n] == nil) then
                why = why or ('conquest.lua has no stock for nation ' .. n);
            else
                add(cq.common);
                add(cq.nation[n]);
                nation = nation or M.NATION_NAME[n];
            end
            if (n ~= nil and guard == nil) then
                guard = { nation = n, type = const(args[4], 'conquest%.guard'), region = const(args[6], 'region') };
                if (M.POST_NAME[guard.type or ''] ~= nil and guard.region ~= nil) then
                    region = region or M.region_name(guard.region);
                end
            end
        end
    end
    local stock = M.union(lists);
    if (#stock == 0) then
        return nil, why or 'an empty stock';
    end
    return { shop = calls[1].type, stock = stock, hours = hours, region = region, nation = nation,
             guard = guard, unknown = unknown };
end

--[[
* The conquest guards posted out in the regions, joined post by post.  Each
* nation has a guard at each post, the three on one spot, and only the guard of
* the nation that holds the region stands there (setRegionalConquestOverseers
* shows it and hides the others, and npc_list has all of them hidden until it
* does), so a post is one vendor: what every guard sells, then each nation's
* gear, San d'Oria's first.
*
* 'guards' is a list of { zid, zone, name, nation, post, region, stock, rows },
* 'nation' and 'post' the script's constants ('SANDORIA', 'OUTPOST'), 'rows' its
* npc_list rows.  Answers the posts, by zone id and then the outpost before the
* border, each { zid, zone, post, name, region, stock, row, members, missing,
* spread } -- 'row' the spot of its first member, 'members' the guards' server
* names in nation order, 'missing' the nations with no guard there, 'spread'
* how far apart (on the map plane) the two furthest of them stand -- and the
* guards that stand nowhere, every row at 0, 0, 0.  Guards of one zone and post
* type are one post only if they keep the same region.
--]]
function M.join_posts(guards)
    local order = { };
    for i, n in ipairs(M.NATIONS) do
        order[n] = i;
    end
    local by, posts, lost = { }, { }, { };
    for _, g in ipairs(guards) do
        local spot = nil;
        for _, r in ipairs(g.rows or { }) do
            if (spot == nil and not (r.x == 0 and r.y == 0 and r.z == 0)) then
                spot = r;
            end
        end
        if (spot == nil) then
            table.insert(lost, g);
        else
            local k = g.zid .. '|' .. g.post .. '|' .. tostring(g.region);
            local p = by[k];
            if (p == nil) then
                p = { zid = g.zid, zone = g.zone, post = g.post, name = M.POST_NAME[g.post] or g.post,
                      region = g.region, list = { } };
                by[k] = p;
                table.insert(posts, p);
            end
            table.insert(p.list, { name = g.name, nation = g.nation, stock = g.stock, row = spot });
        end
    end
    for _, p in ipairs(posts) do
        table.sort(p.list, function (a, b)
            local x, y = order[a.nation] or #M.NATIONS + 1, order[b.nation] or #M.NATIONS + 1;
            if (x ~= y) then
                return x < y;
            end
            return a.name < b.name;
        end);
        local lists, have = { }, { };
        p.members, p.missing, p.row, p.spread = { }, { }, p.list[1].row, 0;
        for _, m in ipairs(p.list) do
            table.insert(lists, m.stock);
            table.insert(p.members, m.name);
            have[m.nation] = true;
            for _, o in ipairs(p.list) do
                p.spread = math.max(p.spread, math.sqrt((m.row.x - o.row.x) ^ 2 + (m.row.z - o.row.z) ^ 2));
            end
        end
        for _, n in ipairs(M.NATIONS) do
            if (not have[n]) then
                table.insert(p.missing, n);
            end
        end
        p.stock = M.union(lists);
        p.list = nil;
    end
    table.sort(posts, function (a, b)
        if (a.zid ~= b.zid) then
            return a.zid < b.zid;
        end
        -- The outpost before the border.
        local x, y = (a.post == 'OUTPOST') and 1 or 2, (b.post == 'OUTPOST') and 1 or 2;
        if (x ~= y) then
            return x < y;
        end
        if (a.post ~= b.post) then
            return a.post < b.post;
        end
        return tostring(a.region) < tostring(b.region);
    end);
    return posts, lost;
end

--[[
* ---------------------------------------------------------------------------
* Names and categories.
* ---------------------------------------------------------------------------
--]]

--[[
* An item's short name as the game shows it: 'cure_ii' is 'Cure II', 'hi-potion'
* 'Hi-Potion', 'scroll_of_poison' stays out of it (the short name has no
* prefix), and 'of', 'the', 'de', 'du', 'la' stay lower case but as the first word.
--]]
function M.short_name(sortname)
    local words = { };
    for w in sortname:gsub('_', ' '):gmatch('%S+') do
        local out;
        if (#words > 0 and M.SMALL[w:lower()]) then
            out = w:lower();
        elseif (M.ROMAN[w:lower()]) then
            out = w:upper();
        else
            out = w:sub(1, 1):upper() .. w:sub(2):gsub('%-(%a)', function (c) return '-' .. c:upper(); end);
        end
        table.insert(words, out);
    end
    return table.concat(words, ' ');
end

-- An item's name as the log spells it: lower case, spaces for underscores.
function M.log_name(name)
    return (name:gsub('_', ' '));
end

-- The category (one of M.KINDS) of an auction house category number.
function M.kind_of(ah)
    for kind, list in pairs(M.KIND_AH) do
        for _, n in ipairs(list) do
            if (n == ah) then
                return kind;
            end
        end
    end
    return 'other';
end

-- The category most of a stock falls in, 'items' being { [id] = { ah } }; a tie
-- goes to the first of M.KINDS.
function M.kind(stock, items)
    local count = { };
    for _, e in ipairs(stock) do
        local it = items[e[1]];
        local k = M.kind_of(it and it.ah);
        count[k] = (count[k] or 0) + 1;
    end
    local best, n = 'other', 0;
    for _, k in ipairs(M.KINDS) do
        if ((count[k] or 0) > n) then
            best, n = k, count[k];
        end
    end
    return best;
end

-- A zone folder's name made readable: 'Port_San_dOria' is "Port San d'Oria".
function M.folder_name(folder)
    local s = folder:gsub('_', ' ');
    s = s:gsub('dOraguille', "d'Oraguille"):gsub('dOria', "d'Oria"):gsub('RuLude', "Ru'Lude");
    return s;
end

-- A zone's name: the zone map's label where exactly one maps to it, else the
-- folder's, made readable.  'labels' lists the labels of zone id.
function M.zone_name(labels, folder)
    if (#labels == 1) then
        return labels[1];
    end
    return M.folder_name(folder);
end

--[[
* ---------------------------------------------------------------------------
* Placing on the map.
* ---------------------------------------------------------------------------
--]]

--[[
* Where (x, y) of a zone is on the game's maps: { floor, map, u, v, grid, ambiguous }
* or nil and why.  'on_map' is place.lua's M.on_map, 'zone' is the map table's zone, 'sheets' the list of map
* numbers lib/zonemaps.lua has sheets for in this zone (maybe empty).
*
* The candidates are the maps the spot is on the grid and inside.  Where the
* zone map has sheets, the candidates among them are preferred.  One candidate
* is the answer; of several, the one the spot is furthest from the edge of, and
* the vendor is 'ambiguous'.  When the zone map has one sheet whose number is
* none of the game's (Dangruf Wadi's art is 191_0, its maps 1 and 14: see
* place.lua's M.decide), the placement is any map's, written as that sheet's
* number so the runtime can match vendor to sheet.  'force' is a M.FIXES map.
--]]
function M.locate(on_map, zone, x, y, sheets, force)
    local set, n = { }, 0;
    for _, m in ipairs(sheets or { }) do
        if (not set[m]) then
            set[m] = true;
            n = n + 1;
        end
    end
    local cands = { };
    for _, f in ipairs(zone.floors) do
        if (force == nil or f.floor == force) then
            local u, v, g = on_map(f, x, y);
            if (g ~= nil and u >= 0 and u <= 1 and v >= 0 and v <= 1) then
                table.insert(cands, { floor = f, map = f.floor, u = u, v = v, grid = g,
                                      edge = math.min(u, 1 - u, v, 1 - v) });
            end
        end
    end
    local want = { };
    for _, c in ipairs(cands) do
        if (set[c.map]) then
            table.insert(want, c);
        end
    end
    if (#want > 0) then
        cands = want;
    end
    if (#cands == 0) then
        return nil, force and ('it is not on map %d'):format(force) or 'it is on none of the zone\'s maps';
    end
    local best = cands[1];
    for _, c in ipairs(cands) do
        if (c.edge > best.edge) then
            best = c;
        end
    end
    local out = { floor = best.floor, map = best.map, u = best.u, v = best.v, grid = best.grid,
                  ambiguous = #cands > 1 };
    if (n == 1 and force == nil) then
        local only = next(set);
        if (zone.by_floor[only] == nil) then
            out.map = only;
        end
    end
    return out;
end

--[[
* ---------------------------------------------------------------------------
* The file.
* ---------------------------------------------------------------------------
--]]

local function num(v)
    return (('%.14g'):format(v));
end

--[[
* Stock entries as Lua, wrapped to lines of about 100 columns, 'indent' in (the
* first line too).  'tag' writes the nation whose gear a conquest entry is,
* for a vendor selling more than one nation's.
--]]
local function stock_lines(stock, indent, tag)
    local parts = { };
    for _, e in ipairs(stock) do
        local f = { tostring(e[1]) };
        if (e[2]) then
            table.insert(f, num(e[2]));
            if (e[3]) then
                table.insert(f, num(e[3]));
            end
        end
        if (e.resale) then
            table.insert(f, 'resale = true');
        end
        if (e.need) then
            table.insert(f, ('need = %q'):format(e.need));
        end
        if (e.rank) then
            table.insert(f, 'rank = ' .. num(e.rank));
        end
        if (e.place) then
            table.insert(f, 'place = ' .. num(e.place));
        end
        if (tag and e.nation) then
            table.insert(f, ('nation = %q'):format(M.NATION_NAME[e.nation] or e.nation));
        end
        table.insert(parts, '{ ' .. table.concat(f, ', ') .. ' }');
    end
    local lines, cur = { }, '';
    for _, p in ipairs(parts) do
        if (cur ~= '' and #indent + #cur + #p + 2 > 100) then
            table.insert(lines, cur);
            cur = '';
        end
        cur = cur .. (cur == '' and '' or ' ') .. p .. ',';
    end
    if (cur ~= '') then
        table.insert(lines, cur);
    end
    return indent .. table.concat(lines, '\n' .. indent);
end

--[[
* The text of lib/vendors.lua: 'items' is { [id] = { short, log, ah } } and
* 'zones' { [zid] = { name, vendors } }, each vendor { name, map, pos, xy, kind,
* shop, hours, region, nation, stock } plus x, y (its server spot, to order
* by).  The same data gives the same text: zones by id, vendors by name then x.
* A stock two or more vendors have is written once, in STOCKS, which they name
* (the conquest guards' are each a few nations' gear, over and over).
--]]
function M.render(items, zones)
    local zids = { };
    for zid in pairs(zones) do
        table.insert(zids, zid);
    end
    table.sort(zids);
    -- Each vendor's stock as text, and those two or more vendors share, in the
    -- order a vendor first has one.
    local body, uses, shared, order = { }, { }, { }, { };
    for _, zid in ipairs(zids) do
        table.sort(zones[zid].vendors, function (a, b)
            if (a.name ~= b.name) then
                return a.name < b.name;
            end
            if (a.x ~= b.x) then
                return a.x < b.x;
            end
            return a.y < b.y;
        end);
        for _, v in ipairs(zones[zid].vendors) do
            local b = stock_lines(v.stock, '        ', v.shop == 'conquest' and v.nation == nil);
            body[v] = b;
            uses[b] = (uses[b] or 0) + 1;
        end
    end
    for _, zid in ipairs(zids) do
        for _, v in ipairs(zones[zid].vendors) do
            if (uses[body[v]] > 1 and shared[body[v]] == nil) then
                table.insert(order, body[v]);
                shared[body[v]] = #order;
            end
        end
    end

    local o = { };
    table.insert(o, [==[
--[[
* UberMap - every shop NPC CatsEye has, where it stands on the zone map, and
* what it sells there.
*
* Generated by tools/vendors.lua from the server's data (the NPC scripts under
* scripts/zones, scripts/globals/shop.lua, sparkshop.lua and conquest.lua,
* sql/guild_shops.sql, sql/npc_list.sql, sql/item_basic.sql,
* sql/item_equipment.sql, sql/spell_list.sql) and the game's map table, keeping
* only what CatsEye has released (the tool's CONTENT, CONFIRMED, ABSENT,
* LEVEL_CAP and NOT_SOLD): do not edit by hand.  Put a correction in FIXES in
* the tool, and run, from the addon's folder:
*     luajit tools/vendors.lua --server <the server's folder>
*
* A vendor's 'map' is the game's map number of its zone (the sheet's, where the
* zone map has one by a number of its own); 'pos' and 'xy' are its grid square
* and its place on that map as fractions, left off a vendor the game's map has
* no place for.  A stock entry is { item id, price }; a guild's entry is { item
* id, lowest price, highest price }, the server moving the price between the two
* as the guild's stock falls and rises, and resale = true marks an item the guild
* never restocks on its own, which is on sale only after players have sold it
* some.  'hours' = { opens, closes, closed on this day }.  A vendor whose shop is
* 'sparks' or 'wizardoll' prices its stock in sparks of eminence, not gil, and
* 'need' on an entry is what else buying it takes.  The Wizardoll, which the
* server data doesn't have, is the tool's WIZARDOLL table, from bg-wiki.  One
* whose shop is 'conquest', a conquest guard, prices it in conquest points:
* 'rank' on an entry is the rank in the nation's army a buyer needs, 'place'
* the place in conquest the nation must hold (1: first; 2: first or second),
* and 'nation' the guard's, its prices being its citizens' (none on a Jeuno
* guard, who sells each buyer their own nation's gear).  A vendor selling more
* than one nation's gear, a post out in a region or a Jeuno guard, gives the
* nation on each entry of it.  A stock two or more vendors have is written
* once, in STOCKS, and named there by number.
--]]]==]);
    if (#order > 0) then
        table.insert(o, '\n-- The stocks two or more vendors have, each written once.\nlocal STOCKS = {');
        for i, b in ipairs(order) do
            table.insert(o, ('    [%d] = {\n%s\n    },'):format(i, b));
        end
        table.insert(o, '}');
    end
    table.insert(o, [==[
return {
    -- item id -> { short name, log name, auction house category }
    items = {]==]);
    local ids = { };
    for id in pairs(items) do
        table.insert(ids, id);
    end
    table.sort(ids);
    for _, id in ipairs(ids) do
        local it = items[id];
        table.insert(o, ('        [%d] = { %q, %q, %s },'):format(id, it[1], it[2], it[3] and num(it[3]) or 'nil'));
    end
    table.insert(o, '    },\n    -- zone id -> the zone\'s name and its vendors\n    zones = {');
    for _, zid in ipairs(zids) do
        local z = zones[zid];
        table.insert(o, ('        [%d] = { name = %q, vendors = {'):format(zid, z.name));
        for _, v in ipairs(z.vendors) do
            local f = { ('name = %q'):format(v.name) };
            if (v.map ~= nil) then
                table.insert(f, 'map = ' .. num(v.map));
                table.insert(f, ('pos = %q'):format(v.pos));
                table.insert(f, ('xy = { %s, %s }'):format(num(v.xy[1]), num(v.xy[2])));
            end
            table.insert(f, ('kind = %q'):format(v.kind));
            table.insert(f, ('shop = %q'):format(v.shop));
            if (v.hours ~= nil) then
                table.insert(f, ('hours = { %d, %d, %d }'):format(v.hours[1], v.hours[2], v.hours[3]));
            end
            if (v.region ~= nil) then
                table.insert(f, ('region = %q'):format(v.region));
            end
            if (v.nation ~= nil) then
                table.insert(f, ('nation = %q'):format(v.nation));
            end
            table.insert(o, '            { ' .. table.concat(f, ', ') .. ',');
            local n = shared[body[v]];
            if (n ~= nil) then
                table.insert(o, ('              stock = STOCKS[%d] },'):format(n));
            else
                table.insert(o, '              stock = {\n'
                                .. stock_lines(v.stock, '                ', v.shop == 'conquest' and v.nation == nil)
                                .. '\n            } },');
            end
        end
        table.insert(o, '        } },');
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

-- Every NPC script under the server's scripts/zones: { { path, zone, name } }.
local function list_scripts(srv)
    local windows = package.config:sub(1, 1) == '\\';
    local base = srv .. '/scripts/zones';
    local cmd = windows and ('dir /b /s "%s\\*.lua"'):format((base:gsub('/', '\\')))
                         or ('find "%s" -path "*/npcs/*.lua"'):format(base);
    local p = assert(io.popen(cmd));
    local out = { };
    for line in p:lines() do
        line = line:gsub('\r', '');
        local zone, name = line:match('[/\\]([^/\\]+)[/\\]npcs[/\\]([^/\\]+)%.lua$');
        if (zone ~= nil) then
            table.insert(out, { path = line, zone = zone, name = name });
        end
    end
    p:close();
    table.sort(out, function (a, b) return a.zone .. '|' .. a.name < b.zone .. '|' .. b.name; end);
    return out;
end

local function main(argv)
    local root = (argv[0]:match('^(.*)[/\\][^/\\]*$') or '.') .. '/..';
    local opt  = { };
    local i = 1;
    while (i <= #argv) do
        local a = argv[i];
        if (a == '--dry') then
            opt.dry = true;
        elseif (a == '--server' or a == '--dll') then
            opt[a:sub(3)] = assert(argv[i + 1], a .. ' needs a value');
            i = i + 1;
        else
            error('unknown option ' .. a .. '\nusage: luajit tools/vendors.lua [--dry] [--server dir] [--dll file]');
        end
        i = i + 1;
    end
    local dll = opt.dll or root .. '/../../../../Game/FINAL FANTASY XI/FFXiMain.dll';
    local srv = opt.server or root .. '/../../../../../catseyexi';
    local function server(path)
        return assert(read(srv .. '/' .. path), 'cannot read ' .. srv .. '/' .. path);
    end

    local P = dofile(root .. '/tools/place.lua');
    local maps     = assert(P.map_table(assert(read(dll), 'cannot read ' .. dll)));
    local zonemaps = dofile(root .. '/lib/zonemaps.lua');
    local zg       = dofile(root .. '/lib/zonegrid.lua');
    local zones    = P.parse_zones(server('scripts/enum/zone.lua'));
    local consts   = M.parse_consts(server('scripts/enum/item.lua'));
    local ctx = {
        consts      = consts,
        shop        = M.parse_shop_lua(server('scripts/globals/shop.lua'), consts),
        guild_shops = M.parse_guild_shops(server('sql/guild_shops.sql')),
        sparks      = M.parse_sparkshop(server('scripts/globals/sparkshop.lua'), consts),
        conquest    = M.parse_conquest(server('scripts/globals/conquest.lua'), consts),
    };

    -- The scripts that open a shop.
    local scripts, unparsed, unresolved, bad_items, absent = { }, { }, { }, { }, { };
    local unres_seen = { };
    for _, s in ipairs(list_scripts(srv)) do
        local text = read(s.path);
        if (text ~= nil and M.opens_shop(text)) then
            local shop, why = M.parse_script(text, s.name, ctx);
            if (shop == nil) then
                table.insert(unparsed, ('%s/%s: %s'):format(s.zone, s.name, why));
            else
                for _, u in ipairs(shop.unknown) do
                    table.insert(bad_items, ('%s/%s: %s'):format(s.zone, s.name, u));
                end
                local zid = zones[P.const(s.zone)];
                if (zid == nil) then
                    if (not unres_seen[s.zone]) then
                        unres_seen[s.zone] = true;
                        table.insert(unresolved, s.zone);
                    end
                    table.insert(unparsed, ('%s/%s: the zone folder has no id'):format(s.zone, s.name));
                elseif (M.ABSENT[zid] ~= nil) then
                    table.insert(absent, ('%s/%s'):format(s.zone, s.name));
                else
                    s.shop, s.zid = shop, zid;
                    table.insert(scripts, s);
                end
            end
        end
    end
    for _, u in ipairs(ctx.shop.unknown) do
        table.insert(bad_items, 'shop.lua: ' .. u);
    end
    for _, u in ipairs(ctx.sparks.unknown) do
        table.insert(bad_items, 'sparkshop.lua: ' .. u);
    end
    for _, u in ipairs(ctx.conquest.unknown) do
        table.insert(bad_items, 'conquest.lua: ' .. u);
    end
    -- A Jeuno guard's and a post's stock join conquest.lua's lists, an item
    -- once (M.union), so an item in two of them would keep only the first's
    -- price, rank and place.
    local cq_twice, cq_seen = { }, { };
    local cq_lists = { { 'common', ctx.conquest.common } };
    for _, n in ipairs(M.NATIONS) do
        table.insert(cq_lists, { n, ctx.conquest.nation[n] or { } });
    end
    for _, l in ipairs(cq_lists) do
        for _, e in ipairs(l[2]) do
            if (cq_seen[e[1]] ~= nil) then
                table.insert(cq_twice, ('%d: in %s and %s, the first kept'):format(e[1], cq_seen[e[1]], l[1]));
            else
                cq_seen[e[1]] = l[1];
            end
        end
    end

    local names = { };
    for _, s in ipairs(scripts) do
        names[s.name] = true;
    end
    local rows = M.parse_npc_list(server('sql/npc_list.sql'), names);
    local by_key = { };
    for _, r in ipairs(rows) do
        local k = r.zid .. '|' .. r.name;
        by_key[k] = by_key[k] or { };
        table.insert(by_key[k], r);
    end

    -- The conquest guards out in the regions: one vendor a post, standing
    -- where its guards do, under its post's name ('Outpost_guard' to M.FIXES).
    -- A guard's rows pass the content filter (M.on_catseye) as every other
    -- NPC's do; their status is the server's to set, so it is not asked.
    local field, rest, unconfirmed = { }, { }, { };
    for _, s in ipairs(scripts) do
        local g = s.shop.guard;
        if (g ~= nil and M.POST_NAME[g.type or ''] ~= nil) then
            local rows = { };
            for _, r in ipairs(by_key[s.zid .. '|' .. s.name] or { }) do
                if (M.on_catseye(r.tag, s.name)) then
                    table.insert(rows, r);
                else
                    table.insert(unconfirmed, ('%s/%s: %s'):format(s.zone, s.name, r.tag));
                end
            end
            table.insert(field, { zid = s.zid, zone = s.zone, name = s.name, nation = g.nation, post = g.type,
                                  region = s.shop.region, stock = s.shop.stock, rows = rows });
        else
            table.insert(rest, s);
        end
    end
    local posts, lost = M.join_posts(field);
    local post_report, post_odd, lost_report, post_names = { }, { }, { }, { };
    for _, p in ipairs(posts) do
        local name = (p.name:gsub(' ', '_'));
        -- The post's own row: by_key is by name, which two posts of one type
        -- in a zone would share.
        table.insert(rest, { zone = p.zone, name = name, zid = p.zid,
                             rows = { { name = name, display = p.name, zid = p.zid,
                                        x = p.row.x, y = p.row.y, z = p.row.z, status = 0 } },
                             shop = { shop = 'conquest', stock = p.stock, region = p.region, unknown = { } } });
        local k = p.zid .. '|' .. name;
        if (post_names[k]) then
            table.insert(post_odd, ('%s/%s: another post of its zone has its name, and any M.FIXES entry'):format(
                         p.zone, name));
        end
        post_names[k] = true;
        table.insert(post_report, ('%s/%s: %s'):format(p.zone, name, table.concat(p.members, ', ')));
        -- Written all the same, but worth a look: a post short of a nation's
        -- guard, or guards that don't stand together.
        if (#p.missing > 0) then
            table.insert(post_odd, ('%s/%s: no guard of %s'):format(p.zone, name, table.concat(p.missing, ', ')));
        end
        if (p.spread > 1) then
            table.insert(post_odd, ('%s/%s: its guards stand %.1f apart'):format(p.zone, name, p.spread));
        end
    end
    for _, g in ipairs(lost) do
        table.insert(lost_report, ('%s/%s'):format(g.zone, g.name));
    end
    local nread = #scripts;
    scripts = rest;

    -- Which labels, and which sheets, each zone has in lib/zonemaps.lua.
    local labels, sheet_maps = { }, { };
    for label, entry in pairs(zonemaps.zones) do
        if (entry.id ~= nil) then
            labels[entry.id] = labels[entry.id] or { };
            table.insert(labels[entry.id], label);
        end
        for _, sh in ipairs(zg.sheets(entry, zonemaps.grid)) do
            sheet_maps[sh.zone] = sheet_maps[sh.zone] or { };
            table.insert(sheet_maps[sh.zone], sh.map);
        end
    end

    local out_zones, used = { }, { };
    local nvend, nplaced, notfound, hidden, unplaced, ambiguous, fixed = 0, 0, { }, { }, { }, { }, 0;
    local unsold, emptied = { }, { };
    for _, s in ipairs(scripts) do
        local key  = s.zid .. '|' .. s.name;
        local mine = s.rows or by_key[key] or { };
        local live, standing = { }, 0;
        for _, r in ipairs(mine) do
            if (M.standing(r)) then
                standing = standing + 1;
                if (M.on_catseye(r.tag, s.name)) then
                    table.insert(live, r);
                else
                    table.insert(unconfirmed, ('%s/%s: %s'):format(s.zone, s.name, r.tag));
                end
            end
        end
        if (#mine == 0) then
            table.insert(notfound, ('%s/%s'):format(s.zone, s.name));
        elseif (standing == 0) then
            table.insert(hidden, ('%s/%s'):format(s.zone, s.name));
        end
        s.live = live;
        s.stock = s.shop.stock;
        if (#live > 0) then
            for _, e in ipairs(s.stock) do
                used[e[1]] = true;
            end
        end
    end

    -- The Wizardoll's stock, from the wiki, by the names of the scrolls.
    local item_text = server('sql/item_basic.sql');
    local wiz, wiz_unknown = M.wizardoll_stock(M.item_ids(M.parse_items(item_text)));
    for _, u in ipairs(wiz_unknown) do
        table.insert(bad_items, 'M.WIZARDOLL: no item scroll_of_' .. u);
    end
    for _, e in ipairs(wiz) do
        used[e[1]] = true;
    end

    -- The items, once the ids in use are known.
    local items  = M.parse_items(item_text, used);
    local gear   = M.parse_gear_levels(server('sql/item_equipment.sql'));
    local spells = M.parse_spell_levels(server('sql/spell_list.sql'));
    local missing = { };
    for id in pairs(used) do
        if (items[id] == nil) then
            table.insert(missing, id);
        end
    end
    table.sort(missing);
    local out_items = { };

    -- Puts vendor 'v' of zone 'zid' at x, y on the game's map ('force' a map
    -- number, from M.FIXES), and files it under its zone, named 'zone_name' if
    -- the zone is new.  'label' names it in the report.  The spot it got, or nil.
    local function place(v, zid, zone_name, x, y, label, force)
        local zone = maps.zones[zid];
        local at, why;
        if (zone == nil) then
            why = 'the game has no map of this zone';
        else
            at, why = M.locate(P.on_map, zone, x, y, sheet_maps[zid], force);
        end
        if (at == nil) then
            table.insert(unplaced, ('%s: %s'):format(label, why));
        else
            v.map, v.pos, v.xy = at.map, at.grid, { at.u, at.v };
            nplaced = nplaced + 1;
            if (at.ambiguous) then
                table.insert(ambiguous, ('%s: map %d %s'):format(label, at.map, at.grid));
            end
        end
        local z = out_zones[zid];
        if (z == nil) then
            z = { name = zone_name, vendors = { } };
            out_zones[zid] = z;
        end
        table.insert(z.vendors, v);
        nvend = nvend + 1;
        for _, e in ipairs(v.stock) do
            local it = items[e[1]];
            out_items[e[1]] = { M.short_name(it.sortname), M.log_name(it.name), it.ah };
        end
        return at;
    end

    for _, s in ipairs(scripts) do
        -- An item the item table has no row for has no name to search by, and
        -- what CatsEye doesn't sell is left out.
        local kept, gone = { }, { };
        for _, e in ipairs(s.stock) do
            local it = items[e[1]];
            if (it ~= nil and M.sold(e[1], it, gear, spells)) then
                table.insert(kept, e);
            elseif (it ~= nil) then
                table.insert(gone, M.short_name(it.sortname));
            end
        end
        if (#s.live > 0 and #gone > 0) then
            table.insert(unsold, ('%s/%s: %d of %d (%s%s)'):format(s.zone, s.name, #gone, #s.stock,
                         table.concat(gone, ', ', 1, math.min(#gone, 6)), #gone > 6 and ', ...' or ''));
        end
        if (#s.live > 0 and #kept == 0) then
            table.insert(emptied, ('%s/%s'):format(s.zone, s.name));
            s.live = { };
        end
        s.stock = kept;
        local kind = M.kind(s.stock, items);
        for _, r in ipairs(s.live) do
            local v = { name = r.display, kind = kind, shop = s.shop.shop, hours = s.shop.hours,
                        region = s.shop.region, nation = s.shop.nation, stock = s.stock, x = r.x, y = r.z };
            local fix = M.FIXES[s.zid .. '|' .. s.name];
            local x, y = r.x, r.z;
            if (fix ~= nil and fix.x ~= nil) then
                x, y = fix.x, fix.y;
                v.x, v.y = x, y;
                fixed = fixed + 1;
            end
            place(v, s.zid, M.zone_name(labels[s.zid] or { }, s.zone), x, y,
                  ('%s (%s)'):format(r.display, s.zone), fix and fix.map);
        end
    end

    -- The Wizardoll, which the server data doesn't have.
    local wiz_off = { };
    if (#wiz > 0) then
        local kind = M.kind(wiz, items);
        for _, sp in ipairs(M.WIZARDOLL.spots) do
            local v = { name = M.WIZARDOLL.name, kind = kind, shop = 'wizardoll', stock = wiz, x = sp.x, y = sp.y };
            local zname = (out_zones[sp.zid] ~= nil) and out_zones[sp.zid].name
                          or M.zone_name(labels[sp.zid] or { }, tostring(sp.zid));
            local label = ('%s (%s)'):format(v.name, zname);
            local at = place(v, sp.zid, zname, sp.x, sp.y, label, nil);
            if (at ~= nil and at.grid ~= sp.pos) then
                table.insert(wiz_off, ('%s: at %s, where the wiki has %s'):format(label, at.grid, sp.pos));
            end
        end
    end

    local nitems, nzones = 0, 0;
    for id in pairs(out_items) do
        nitems = nitems + 1;
    end
    for _ in pairs(out_zones) do
        nzones = nzones + 1;
    end

    print(('server: %s'):format(srv));
    print(('%d shop scripts read, %d unparsed; %d vendors in %d zones, %d items'):format(
          nread + #unparsed, #unparsed, nvend, nzones, nitems));
    print(('%d placed, %d unplaced, %d ambiguous%s'):format(nplaced, #unplaced, #ambiguous,
          fixed > 0 and (', ' .. fixed .. ' with a fixed spot (M.FIXES)') or ''));
    local function list(title, l)
        print('\n' .. title .. (#l == 0 and ' none' or ''));
        for _, line in ipairs(l) do
            print('  ' .. line);
        end
    end
    list('shop scripts in zones CatsEye does not have (M.ABSENT), left out:', absent);
    list('NPCs of content CatsEye has not confirmed (M.CONTENT, M.CONFIRMED), left out:', unconfirmed);
    list('vendors left with nothing CatsEye sells, left out:', emptied);
    list(('stock CatsEye does not sell (above level %d, M.NOT_SOLD), left out:'):format(M.LEVEL_CAP), unsold);
    list('shop scripts it could not parse:', unparsed);
    list(('conquest guards out in the regions, %d joined into %d posts:'):format(#field - #lost, #posts),
         post_report);
    list('conquest guards out in the regions with no spot in npc_list, left out:', lost_report);
    list('conquest posts short of a nation, or whose guards stand apart (written all the same):', post_odd);
    list('conquest.lua items in more than one of its lists:', cq_twice);
    list('zone folders with no id in zone.lua:', unresolved);
    list('NPCs not in npc_list for their zone:', notfound);
    list('NPCs only hidden or at 0, 0, 0 in npc_list:', hidden);
    list('Wizardoll spots outside the wiki\'s grid square (M.WIZARDOLL):', wiz_off);
    list('unplaced vendors (kept, with no map):', unplaced);
    list('ambiguous vendors (on several maps, the middlest taken):', ambiguous);
    list('stock items the item enum has no name for:', bad_items);
    if (#missing > 0) then
        print('\nstock item ids item_basic.sql has no row for (left out of the stock): ' .. table.concat(missing, ' '));
    end

    local text = M.render(out_items, out_zones);
    local path = root .. '/lib/vendors.lua';
    print('');
    if (opt.dry) then
        print('--dry: nothing written');
    elseif (read(path) == text) then
        print('lib/vendors.lua already matches the data');
    else
        local f = assert(io.open(path, 'wb'), 'cannot write ' .. path);
        f:write(text);
        f:close();
        print(('lib/vendors.lua written (%.1f KB)'):format(#text / 1024));
    end
end

-- Run as a script, not loaded by another (test/test_vendortool.lua is one).
if (arg ~= nil and arg[0] ~= nil and (arg[0]:match('^vendors%.lua$') or arg[0]:match('[/\\]vendors%.lua$'))) then
    main(arg);
end

return M;
