--[[
* UberMap - vendors: the coloured points on a zone map and their legend, the
* item search, the list of who sells what was searched for, and the panel a
* click on a point opens.
*
* Kept free of Ashita/ImGui dependencies so it can be exercised outside the game
* by test_vendor.lua.  The data (lib/vendors.lua) is generated from the server's
* shop scripts by tools/vendors.lua; this file only interprets it.
*
* A vendor in the data is { name, map, pos, xy, kind, shop, stock, hours,
* region, nation }, filed under the game's zone id: see tools/vendors.lua for
* what each field holds.  The map's points are filed under their labels
* instead, so the two are joined here through lib/zonemaps.lua, sheet by sheet:
* a vendor is on sheet '<zone>_<map>', the same key every zone map sheet already
* carries.
--]]

local M = { };

-- The kinds of shop, in the order the README lists them, and the colour each
-- point is drawn in.  A kind is what most of the vendor's stock is, by the
-- auction house's own categories (tools/vendors.lua).  Picked to stay apart
-- from one another and from the parchment the zone maps are drawn on.
M.KINDS = { 'weapons', 'armor', 'magic', 'items', 'food', 'materials', 'furnishings', 'other' };
M.COLOR = {
    weapons     = '#E8594F',
    armor       = '#5B9BEF',
    magic       = '#B57CFF',
    items       = '#55C46A',
    food        = '#F2A23A',
    materials   = '#C9A27A',
    furnishings = '#E77FC0',
    other       = '#BDC1D0',
};
M.KIND_NAME = {
    weapons = 'Weapons', armor = 'Armor', magic = 'Magic', items = 'Items',
    food = 'Food', materials = 'Materials', furnishings = 'Furnishings',
    other = 'Goods',
};
-- What a kind's name leaves out, for the legend's hover.  A kind whose name
-- says it all has none.
M.KIND_NOTE = {
    magic     = 'Spell scrolls, songs, ninjutsu and dice',
    items     = 'Medicine, ammunition, ninja tools, fishing gear, pet and automaton items',
    materials = 'Crafting materials and crystals',
    other     = 'Anything the other kinds do not cover',
};

-- A query shorter than this is still being typed: two letters are inside
-- hundreds of item names, and lighting every town for them is no answer.
M.MIN_QUERY = 3;

-- What the mark on a resale item's price stands for: an item the guild never
-- restocks on its own, which it has only after players sell it some.  Said
-- under the list of sellers and among a guild's notes, wherever one is shown.
M.RESALE_NOTE = '* Only after players have sold the guild some';

-- Vana'diel's days, as sendGuild numbers a guild's holiday (scripts/enum/day.lua).
M.DAYS = { [0] = 'Firesday', 'Earthsday', 'Watersday', 'Windsday',
           'Iceday', 'Lightningday', 'Lightsday', 'Darksday' };

local function trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''));
end

-- '<zone>_<map>', the key lib/zonegrid.lua gives a sheet.
local function key(zone, map)
    return ('%d_%d'):format(zone, map);
end
M.key = key;

--[[
* The searchable index: the data, each item's names as the player sees them
* and lower-cased to match on, and who sells each item.  'name_of', when given,
* is asked for an item's names as the game client spells them -- id -> short,
* log -- and the data's own are kept for any it cannot answer, which is all of
* them outside the game.
--]]
function M.index(data, name_of)
    local idx = { data = data, items = { }, sellers = { }, ids = { } };
    for id, it in pairs(data.items or { }) do
        local short, log = nil, nil;
        if (name_of ~= nil) then
            short, log = name_of(id);
        end
        short = (short ~= nil and short ~= '') and short or it[1] or tostring(id);
        log   = (log ~= nil and log ~= '') and log or it[2] or short;
        idx.items[id] = { name = short, log = log, low = short:lower(), low_log = log:lower() };
        table.insert(idx.ids, id);
    end
    table.sort(idx.ids, function (a, b)
        local x, y = idx.items[a].low, idx.items[b].low;
        if (x ~= y) then
            return x < y;
        end
        return a < b;
    end);
    for zid, z in pairs(data.zones or { }) do
        for _, v in ipairs(z.vendors or { }) do
            for _, s in ipairs(v.stock or { }) do
                local id = s[1];
                idx.sellers[id] = idx.sellers[id] or { };
                table.insert(idx.sellers[id], { zid = zid, v = v, price = M.stock_price(s, v),
                                                resale = s.resale == true });
            end
        end
    end
    return idx;
end

--[[
* The items a query names, as a list of ids in name order, or nil when it names
* none or is too short to be a search for one.
*
* An item whose name is the query, short or log name, is taken at its word and
* is the whole answer: 'poison' is the Poison scroll, not every poison potion,
* poison dust and Poisona that also hold the word.  Only when no name is the
* query does every name holding it answer, so 'potion' is Potion alone while
* 'poti' finds the lot.  Only items somebody sells are in the index at all.
--]]
function M.match(idx, q)
    q = trim((q or ''):lower());
    if (#q < M.MIN_QUERY) then
        return nil;
    end
    local exact, part = { }, { };
    for _, id in ipairs(idx.ids) do
        local it = idx.items[id];
        if (idx.sellers[id] ~= nil) then
            if (it.low == q or it.low_log == q) then
                table.insert(exact, id);
            elseif (it.low:find(q, 1, true) ~= nil or it.low_log:find(q, 1, true) ~= nil) then
                table.insert(part, id);
            end
        end
    end
    local out = (#exact > 0) and exact or part;
    return (#out > 0) and out or nil;
end

-- The ids as a set.
function M.set(ids)
    local s = { };
    for _, id in ipairs(ids or { }) do
        s[id] = true;
    end
    return s;
end

-- Whether vendor v sells any item of the set.
function M.sells(v, set)
    for _, s in ipairs(v.stock or { }) do
        if (set[s[1]]) then
            return true;
        end
    end
    return false;
end

--[[
* The zone map sheets, joined to the point labels that open them: by_key maps
* '<zone>_<map>' to the labels whose zone map has that sheet, the one that
* starts on it first (North Windurst Waters for map 1, South for map 2), and
* by_zone maps a zone id to every label with a sheet of it.  'zg' is
* lib/zonegrid.lua.
--]]
function M.sheets(zonemaps, zg)
    local by_key, by_zone = { }, { };
    local labels = { };
    for label in pairs((zonemaps or { }).zones or { }) do
        table.insert(labels, label);
    end
    table.sort(labels);
    for _, label in ipairs(labels) do
        local entry = zonemaps.zones[label];
        local seen = { };
        for _, s in ipairs(zg.sheets(entry, zonemaps.grid)) do
            local list = by_key[s.key] or { };
            by_key[s.key] = list;
            if (entry.start ~= nil and entry.start == s.map) then
                table.insert(list, 1, label);
            else
                table.insert(list, label);
            end
            by_zone[s.zone] = by_zone[s.zone] or { };
            if (not seen[s.zone]) then
                seen[s.zone] = true;
                table.insert(by_zone[s.zone], label);
            end
        end
    end
    return { by_key = by_key, by_zone = by_zone };
end

--[[
* The point labels a vendor lights on the world map, and the first of them is
* the one its row glides into: the zone maps with its sheet, else those with
* any sheet of its zone (a vendor on a floor the art leaves out still lights
* the zone it stands in), else the zone's own name, which is a point label for
* a town with no zone map of its own.
--]]
function M.labels(joined, zid, v, zone_name)
    if (v.map ~= nil) then
        local hit = joined.by_key[key(zid, v.map)];
        if (hit ~= nil and #hit > 0) then
            return hit;
        end
    end
    local hit = joined.by_zone[zid];
    if (hit ~= nil and #hit > 0) then
        return hit;
    end
    return { zone_name };
end

--[[
* The answer to a query: the item ids, the set of them, the point labels that
* hold a seller, and the rows of the results list -- one per vendor per item,
* item by item in name order, the first row of each item marked 'head'.
* Within an item, the sellers that keep it in stock come before the guilds
* that have it only once players sell them some, and the conquest guards come
* last: all 53 sell the same few items, and the list is cut to the room it
* has, so they would push every other seller of a warp scroll or a ring out of
* sight.  Each lot is by zone and then name.  'resale' says whether any row is
* a guild's resale, so the list knows to say what its mark means.
--]]
function M.search(idx, joined, q)
    local ids = M.match(idx, q);
    if (ids == nil) then
        return nil;
    end
    local zones = idx.data.zones or { };
    local out = { ids = ids, set = M.set(ids), lit = { }, rows = { }, resale = false };
    for _, id in ipairs(ids) do
        local list = { };
        for _, s in ipairs(idx.sellers[id] or { }) do
            local z = zones[s.zid] or { };
            local zname = z.name or tostring(s.zid);
            local labels = M.labels(joined, s.zid, s.v, zname);
            for _, l in ipairs(labels) do
                out.lit[l] = true;
            end
            table.insert(list, { id = id, item = idx.items[id].name, zid = s.zid, zone = zname,
                                 v = s.v, price = s.price, resale = s.resale, label = labels[1] });
            out.resale = out.resale or s.resale;
        end
        table.sort(list, function (a, b)
            local ga, gb = a.v.shop == 'conquest', b.v.shop == 'conquest';
            if (ga ~= gb) then
                return gb;
            end
            if (a.resale ~= b.resale) then
                return b.resale;
            end
            if (a.zone ~= b.zone) then
                return a.zone < b.zone;
            end
            if (a.v.name ~= b.v.name) then
                return a.v.name < b.v.name;
            end
            return (a.v.pos or '') < (b.v.pos or '');
        end);
        for i, r in ipairs(list) do
            r.head = (i == 1);
            table.insert(out.rows, r);
        end
    end
    return out;
end

-- The vendors drawn on one sheet: those of its zone on its map, with a spot.
function M.on_sheet(data, zone, map)
    local out = { };
    local z = (data.zones or { })[zone];
    for _, v in ipairs((z ~= nil) and z.vendors or { }) do
        if (v.map == map and type(v.xy) == 'table' and v.xy[1] ~= nil and v.xy[2] ~= nil) then
            table.insert(out, v);
        end
    end
    return out;
end

-- A row's line: 'Aroro - Port Windurst', the grid reference in a column of
-- its own as the warp panel does it.
function M.row_text(r)
    return ('%s - %s'):format(r.v.name, r.zone);
end

-- 1830 -> '1,830'.
local function gil(n)
    local s = tostring(math.floor(n));
    while (true) do
        local t, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2');
        s = t;
        if (k == 0) then
            break;
        end
    end
    return s;
end

-- What a shop takes instead of gil, by the vendor's shop: a Records of
-- Eminence NPC sells for sparks of eminence, and so does the Wizardoll; a
-- conquest guard sells for conquest points.
M.UNIT = { sparks = 'sparks', wizardoll = 'sparks', conquest = 'CP' };

-- A conquest guard's item that needs the buyer's nation placed in conquest,
-- by the place it must hold at worst.
M.PLACE = { [1] = '1st place', [2] = '1st-2nd place' };

--[[
* 1830 -> '1,830 gil'; a guild's lowest and highest, 1561 and 1747, ->
* '1,561-1,747 gil', or the one price where the two are the same.  'unit' is
* what the price is counted in, gil when not given.  nil with no price at all.
--]]
function M.price(lo, hi, unit)
    if (lo == nil) then
        return nil;
    end
    unit = unit or 'gil';
    if (hi == nil or math.floor(hi) == math.floor(lo)) then
        return ('%s %s'):format(gil(lo), unit);
    end
    return ('%s-%s %s'):format(gil(lo), gil(hi), unit);
end

--[[
* A stock entry's price as a row shows it: { id, price }, or a guild's
* { id, lowest, highest }, followed by what else buying it takes where the
* entry says, and marked '*' where the guild has the item only once players
* sell it some (M.RESALE_NOTE).  'v' is the vendor selling it, whose shop says
* what the price is counted in (M.UNIT).  A conquest guard's entry may say
* whose gear it is, where the guard sells more than one nation's, the rank a
* buyer needs and the place their nation must hold: '16,000 CP, Bastok, rank 5,
* 1st place'.  Any other entry may carry a 'need': '500 sparks, Rank 3'.  nil
* for an entry with no price.
--]]
function M.stock_price(s, v)
    local p = M.price(s[2], s[3], M.UNIT[(v or { }).shop]);
    if (p == nil) then
        return nil;
    end
    if (s.nation ~= nil) then
        p = ('%s, %s'):format(p, s.nation);
    end
    if (s.rank ~= nil) then
        p = ('%s, rank %d'):format(p, s.rank);
    end
    if (s.place ~= nil) then
        p = ('%s, %s'):format(p, M.PLACE[s.place] or ('place %d'):format(s.place));
    end
    if (s.need ~= nil) then
        p = p .. ', ' .. s.need;
    end
    if (s.resale) then
        p = p .. ' *';
    end
    return p;
end

-- A guild's opening hours, as sendGuild gives them: open, close, holiday.
function M.hours(h)
    if (type(h) ~= 'table' or h[1] == nil or h[2] == nil) then
        return nil;
    end
    local s = ('Open %d:00-%d:00'):format(h[1], h[2]);
    if (h[3] ~= nil and M.DAYS[h[3]] ~= nil) then
        s = s .. ', closed ' .. M.DAYS[h[3]];
    end
    return s;
end

--[[
* The legend's rows: each kind in the README's order, with its colour, the
* name it goes by and what that name leaves out.  Grey is 'Other' here rather
* than the 'Goods' a vendor's own panel calls it: in a key it is what is left.
--]]
function M.legend()
    local out = { };
    for _, k in ipairs(M.KINDS) do
        out[#out + 1] = { kind = k, color = M.COLOR[k], note = M.KIND_NOTE[k],
                          name = (k == 'other') and 'Other' or M.KIND_NAME[k] };
    end
    return out;
end

--[[
* What a vendor's panel shows: its kind, where it stands, what to know about
* when or whether it sells, and the whole of its stock with prices.  The items
* the search is after come first, marked 'wanted', then the rest in the order
* the shop lists them.  In each of the two, a guild's resale items -- ones it
* has only once players sell it some -- come after the goods it stocks
* itself, marked 'resale', and a note says what their price's mark means.
* 'set' is the searched items, or nil.
--]]
function M.detail(idx, v, zone_name, set)
    local kind = (M.COLOR[v.kind] ~= nil) and v.kind or 'other';
    local d = { name = v.name, kind = kind, kind_name = M.KIND_NAME[kind],
                where = zone_name .. (v.pos and (' ' .. v.pos) or ''),
                notes = { }, items = { } };
    local h = M.hours(v.hours);
    if (h ~= nil) then
        d.notes[#d.notes + 1] = 'Guild shop. ' .. h;
        d.notes[#d.notes + 1] = 'Prices rise as its stock runs low';
    end
    if (v.region ~= nil and v.shop ~= 'conquest') then
        d.notes[#d.notes + 1] = ('Sells while its nation holds %s'):format(v.region);
    end
    if (v.shop == 'conquest') then
        -- What the server's guards do (scripts/globals/conquest.lua): a
        -- buyer from another nation pays more for its ranked gear, and can't
        -- have what needs a place, nor buy at all unless their own nation
        -- stands higher in conquest.  A Jeuno guard sells each buyer their
        -- own nation's gear, at their own price.
        d.notes[#d.notes + 1] = 'Conquest points are earned while under Signet';
        if (v.region ~= nil) then
            -- A post out in a region: whichever nation holds it has its guard
            -- here (tools/vendors.lua joins the three), and none while the
            -- beastmen hold it.
            d.notes[#d.notes + 1] = ('Kept by the nation holding %s; shut under beastmen'):format(v.region);
            d.notes[#d.notes + 1] = 'Sells that nation\'s gear, at its citizens\' prices';
        elseif (v.nation ~= nil) then
            d.notes[#d.notes + 1] = ('Prices for %s\'s citizens'):format(v.nation);
        else
            d.notes[#d.notes + 1] = 'Sells each buyer their own nation\'s gear';
        end
        if (v.nation ~= nil or v.region ~= nil) then
            d.notes[#d.notes + 1] = 'Others pay more for ranked gear, if they may buy';
        end
        local needs = false;
        for _, s in ipairs(v.stock or { }) do
            needs = needs or s.rank ~= nil or s.place ~= nil;
        end
        if (needs) then
            d.notes[#d.notes + 1] = 'Rank is yours; place is your nation\'s in conquest';
        end
    elseif (v.shop == 'troupe') then
        d.notes[#d.notes + 1] = 'Travelling troupe: not always here';
    elseif (v.shop == 'curio') then
        d.notes[#d.notes + 1] = 'Some goods need a Rhapsody key item';
    elseif (v.shop == 'sparks') then
        d.notes[#d.notes + 1] = 'Sparks are earned from Records of Eminence';
        -- CatsEye's own rule for the sparks store (bg-wiki's CatsEyeXI NPCs page).
        d.notes[#d.notes + 1] = 'Needs Rank 5 and Limit Break 1';
    elseif (v.shop == 'wizardoll') then
        -- CatsEye's own NPC (bg-wiki's CatsEyeXI NPCs page).
        d.notes[#d.notes + 1] = 'Sparks are earned from Records of Eminence';
        d.notes[#d.notes + 1] = 'Teaches the spell itself: no scroll is given';
        d.notes[#d.notes + 1] = 'Each spell also needs the key item or rank shown';
        d.notes[#d.notes + 1] = 'Ninjutsu comes with 99 of its ninja tools';
        d.notes[#d.notes + 1] = 'Also makes Eminence armor from augmented gear';
    end
    -- Four lots, in order: wanted and stocked, wanted resale, the rest
    -- stocked, the rest resale.
    local lots, resale = { { }, { }, { }, { } }, false;
    for _, s in ipairs(v.stock or { }) do
        local it = idx.items[s[1]];
        local row = { id = s[1], name = (it ~= nil) and it.name or ('item ' .. tostring(s[1])),
                      price = M.stock_price(s, v), wanted = set ~= nil and set[s[1]] == true,
                      resale = s.resale == true };
        resale = resale or row.resale;
        table.insert(lots[(row.wanted and 1 or 3) + (row.resale and 1 or 0)], row);
    end
    for _, lot in ipairs(lots) do
        for _, row in ipairs(lot) do
            table.insert(d.items, row);
        end
    end
    if (resale) then
        d.notes[#d.notes + 1] = M.RESALE_NOTE;
    end
    return d;
end

return M;
