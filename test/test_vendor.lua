--[[
* Self-check for the vendor search.  Zone maps draw a coloured point for each
* vendor, and the search box finds who sells an item: lib/vendor.lua is the
* part of that with no game in it.  The first half runs it on synthetic data
* whose answers are known here; the second checks it against the generated
* lib/vendors.lua and the real zone maps, and is skipped when that file has not
* been generated.  Run from the addon's folder with any Lua 5.1+:
*     lua test/test_vendor.lua
--]]

local V  = assert(loadfile('lib/vendor.lua'))();
local zg = assert(loadfile('lib/zonegrid.lua'))();

local checks = 0;
local function eq(got, want, what)
    checks = checks + 1;
    assert(got == want, ('%s: want %s, got %s'):format(what, tostring(want), tostring(got)));
end

-- Synthetic data ---------------------------------------------------------------

local DATA = {
    items = {
        [4828] = { 'Poison', 'scroll of poison', 29 },
        [4612] = { 'Poisona', 'scroll of poisona', 28 },
        [4112] = { 'Potion', 'potion', 33 },
        [4116] = { 'Hi-Potion', 'hi-potion', 33 },
        [4157] = { 'Poison Potion', 'poison potion', 33 },
        [9999] = { 'Unsold Thing', 'unsold thing', 46 },
    },
    zones = {
        [240] = { name = 'Port Windurst', vendors = {
            { name = 'Aroro', map = 0, pos = '(H-8)', xy = { 0.45, 0.51 }, kind = 'magic', shop = 'nation',
              stock = { { 4828, 95 } } },
            { name = 'Hakkuru-Rinkuru', map = 0, pos = '(F-6)', xy = { 0.3, 0.3 }, kind = 'items', shop = 'nation',
              stock = { { 4112, 910 }, { 4157, 1830 } } },
        } },
        [232] = { name = "Port San d'Oria", vendors = {
            { name = 'Regine', map = 0, pos = '(J-8)', xy = { 0.6, 0.5 }, kind = 'magic', shop = 'nation',
              stock = { { 4612, 208 }, { 4828, 95 } } },
        } },
        [238] = { name = 'Windurst Waters', vendors = {
            { name = 'North Seller', map = 1, pos = '(G-7)', xy = { 0.4, 0.4 }, kind = 'items', shop = 'general',
              stock = { { 4116, 100 } } },
            { name = 'South Seller', map = 2, pos = '(J-8)', xy = { 0.6, 0.5 }, kind = 'items', shop = 'general',
              stock = { { 4116, 120 } } },
        } },
        [253] = { name = 'Nowhere Town', vendors = {
            { name = 'Ghost', kind = 'items', shop = 'guild', hours = { 8, 23, 6 },
              stock = { { 4116, 50, 50, resale = true }, { 4112, 900, 1100 } } },
        } },
    },
};

local ZONEMAPS = {
    zones = {
        ['Port Windurst']         = { id = 240, sheets = { { map = 0 } } },
        ["Port San d'Oria"]       = { id = 232, sheets = { { map = 0 } } },
        ['North Windurst Waters'] = { id = 238, start = 1, sheets = { { map = 1 }, { map = 2 } } },
        ['South Windurst Waters'] = { id = 238, start = 2, sheets = { { map = 1 }, { map = 2 } } },
    },
};

local idx    = V.index(DATA);
local joined = V.sheets(ZONEMAPS, zg);

local function ids(q)
    local m = V.match(idx, q);
    if (m == nil) then
        return 'nil';
    end
    local out = { };
    for _, id in ipairs(m) do
        out[#out + 1] = idx.items[id].name;
    end
    return table.concat(out, ',');
end

-- match ------------------------------------------------------------------------

eq(ids('poison'), 'Poison', 'a name that is the query is the whole answer');
eq(ids('Poison'), 'Poison', 'any case');
eq(ids('  poison '), 'Poison', 'spaces round it');
eq(ids('scroll of poison'), 'Poison', 'the log name counts as a name');
eq(ids('poiso'), 'Poison,Poison Potion,Poisona', 'part of a name: every one holding it, in name order');
eq(ids('potion'), 'Potion', 'Potion alone, not Hi-Potion');
eq(ids('poti'), 'Hi-Potion,Poison Potion,Potion', 'part of Potion finds them all');
eq(ids('po'), 'nil', 'too short to search');
eq(ids('unsold'), 'nil', 'an item nobody sells is not in the answer');
eq(ids('zzz'), 'nil', 'nothing');

-- names from the client win over the data's --------------------------------------

local idx2 = V.index(DATA, function (id)
    if (id == 4828) then
        return 'Poison', 'scroll of Poison';
    end
    return nil, nil;
end);
eq(idx2.items[4828].log, 'scroll of Poison', 'the client\'s log name');
eq(idx2.items[4112].name, 'Potion', 'the data\'s where the client has none');

-- sheets -------------------------------------------------------------------------

eq(joined.by_key['238_1'][1], 'North Windurst Waters', 'the point that starts on a sheet comes first');
eq(joined.by_key['238_2'][1], 'South Windurst Waters', 'and for the other half');
eq(#joined.by_key['238_1'], 2, 'both points open the sheet');
eq(#joined.by_zone[238], 2, 'two points hold the zone');
eq(joined.by_key['240_0'][1], 'Port Windurst', 'a one-sheet zone');

-- search -------------------------------------------------------------------------

local s = V.search(idx, joined, 'poison');
eq(#s.rows, 2, 'Poison: two sellers');
eq(V.row_text(s.rows[1]), "Regine - Port San d'Oria", 'by zone name: San d\'Oria before Windurst');
eq(V.row_text(s.rows[2]), 'Aroro - Port Windurst', 'then Port Windurst');
eq(s.rows[1].head and not s.rows[2].head, true, 'the first row of an item heads it');
eq(s.lit['Port Windurst'], true, 'Port Windurst lit');
eq(s.lit["Port San d'Oria"], true, "Port San d'Oria lit");
eq(s.lit['North Windurst Waters'], nil, 'Windurst Waters not');
eq(s.set[4828], true, 'the set');
eq(s.rows[1].price, '95 gil', 'a row\'s price, ready to show');
eq(s.resale, false, 'no resale seller: nothing to explain');

s = V.search(idx, joined, 'hi-potion');
eq(s.rows[1].v.name, 'North Seller', 'same zone: by vendor name');
eq(s.rows[1].label, 'North Windurst Waters', 'a map 1 seller glides into the north point');
eq(s.rows[2].label, 'South Windurst Waters', 'a map 2 seller into the south one');
eq(s.lit['North Windurst Waters'] and s.lit['South Windurst Waters'], true, 'both halves lit');
eq(#s.rows, 3, 'and the guild that resells it');
eq(s.rows[3].v.name, 'Ghost', 'a resale seller after those that stock it, whatever its zone');
eq(s.rows[3].resale and not s.rows[1].resale, true, 'marked resale');
eq(s.rows[3].price, '50 gil *', 'its price marked');
eq(s.resale, true, 'so the list explains the mark');

s = V.search(idx, joined, 'potion');
local nowhere = nil;
for _, r in ipairs(s.rows) do
    if (r.v.name == 'Ghost') then
        nowhere = r;
    end
end
eq(nowhere.label, 'Nowhere Town', 'a zone with no zone map falls back on its own name');
eq(s.lit['Nowhere Town'], true, 'which is lit, for a point of that name');
eq(nowhere.price, '900-1,100 gil', 'a guild item: its lowest and highest price');
eq(nowhere.resale, false, 'one it stocks itself');
eq(V.search(idx, joined, 'po'), nil, 'too short: no search');

-- on_sheet -----------------------------------------------------------------------

eq(#V.on_sheet(DATA, 240, 0), 2, 'both Port Windurst vendors');
eq(#V.on_sheet(DATA, 238, 1), 1, 'one per Windurst Waters half');
eq(V.on_sheet(DATA, 238, 2)[1].name, 'South Seller', 'the south one on map 2');
eq(#V.on_sheet(DATA, 240, 1), 0, 'another map of the zone: none');
eq(#V.on_sheet(DATA, 253, 0), 0, 'a vendor with no spot is not drawn');
eq(#V.on_sheet(DATA, 1, 0), 0, 'a zone with no vendors');

-- text ---------------------------------------------------------------------------

eq(V.price(95), '95 gil', 'price');
eq(V.price(1830), '1,830 gil', 'thousands');
eq(V.price(1234567), '1,234,567 gil', 'millions');
eq(V.price(nil), nil, 'no price');
eq(V.price(1561, 1747), '1,561-1,747 gil', 'a guild\'s range');
eq(V.price(295500, 295500), '295,500 gil', 'a range of one price');
eq(V.stock_price({ 4112, 95 }), '95 gil', 'a fixed price');
eq(V.stock_price({ 4112, 15, 28 }), '15-28 gil', 'a guild price');
eq(V.stock_price({ 4112, 15, 28, resale = true }), '15-28 gil *', 'a resale price, marked');
eq(V.stock_price({ 4112 }), nil, 'an entry with no price');
eq(V.price(7500), '7,500 gil', 'price: gil is the default unit');
eq(V.price(7500, nil, 'gil'), '7,500 gil', 'price: gil by name');
eq(V.price(50, nil, 'sparks'), '50 sparks', 'price: in sparks');
eq(V.price(1561, 1747, 'sparks'), '1,561-1,747 sparks', 'price: a range in sparks');
eq(V.price(1561, 1561, 'sparks'), '1,561 sparks', 'price: a range of one in sparks');
eq(V.price(nil, nil, 'sparks'), nil, 'price: no price in sparks either');
eq(V.stock_price({ 4112, 95 }, { shop = 'sparks' }), '95 sparks', 'stock_price: a sparks vendor');
eq(V.stock_price({ 4112, 95 }, { shop = 'nation' }), '95 gil', 'stock_price: a gil vendor');
eq(V.stock_price({ 4112, 95 }, nil), '95 gil', 'stock_price: no vendor is gil');
eq(V.stock_price({ 4112, 15, 28, resale = true }, { shop = 'guild' }), '15-28 gil *', 'stock_price: a guild\'s resale entry');
eq(V.stock_price({ 4112 }, { shop = 'sparks' }), nil, 'stock_price: no price in sparks');
eq(V.stock_price({ 4611, 500, need = 'Rank 3' }, { shop = 'wizardoll' }), '500 sparks, Rank 3', 'stock_price: a need after the price');
eq(V.stock_price({ 4611, 15, 28, resale = true, need = 'Rank 3' }, { shop = 'guild' }), '15-28 gil, Rank 3 *', 'stock_price: need, then the resale mark');
eq(V.stock_price({ 4611, 500 }, { shop = 'wizardoll' }), '500 sparks', 'stock_price: no need, unchanged');
eq(V.stock_price({ 4611, 500, need = 'Rank 3' }, { shop = 'sparks' }), '500 sparks, Rank 3', 'stock_price: a need on any vendor');
eq(V.UNIT.wizardoll, 'sparks', 'the Wizardoll prices in sparks');
eq(V.RESALE_NOTE:sub(1, 2), '* ', 'the note starts with the mark it explains');
eq(V.hours({ 8, 23, 6 }), 'Open 8:00-23:00, closed Lightsday', 'guild hours');
eq(V.hours({ 1, 18 }), 'Open 1:00-18:00', 'no holiday');
eq(V.hours(nil), nil, 'not a guild');

-- detail ---------------------------------------------------------------------------

local d = V.detail(idx, DATA.zones[232].vendors[1], "Port San d'Oria", V.set({ 4828 }));
eq(d.name, 'Regine', 'the vendor\'s name');
eq(d.kind .. ' ' .. d.kind_name, 'magic Magic', 'its kind');
eq(d.where, "Port San d'Oria (J-8)", 'where');
eq(#d.notes, 0, 'a nation shop: nothing to say about it');
eq(#d.items, 2, 'the whole stock');
eq(d.items[1].name .. ' ' .. d.items[1].price, 'Poison 95 gil', 'the searched item first');
eq(d.items[1].wanted and not d.items[2].wanted, true, 'and only it is wanted');
eq(d.items[2].name .. ' ' .. d.items[2].price, 'Poisona 208 gil', 'then the rest');
d = V.detail(idx, DATA.zones[232].vendors[1], "Port San d'Oria", nil);
eq(d.items[1].name, 'Poisona', 'no search: the shop\'s own order');
eq(d.items[1].wanted, false, 'and nothing is wanted');

d = V.detail(idx, DATA.zones[253].vendors[1], 'Nowhere Town', nil);
eq(d.where, 'Nowhere Town', 'no grid reference');
eq(d.notes[1], 'Guild shop. Open 8:00-23:00, closed Lightsday', 'guild hours');
eq(d.notes[2], 'Prices rise as its stock runs low', 'and why its prices are ranges');
eq(d.notes[3], V.RESALE_NOTE, 'and what the resale mark means');
eq(d.items[1].name .. ' ' .. d.items[1].price, 'Potion 900-1,100 gil', 'what it stocks first');
eq(d.items[2].name .. ' ' .. d.items[2].price, 'Hi-Potion 50 gil *', 'then what it resells');
eq(d.items[2].resale and not d.items[1].resale, true, 'marked resale');
d = V.detail(idx, DATA.zones[253].vendors[1], 'Nowhere Town', V.set({ 4116 }));
eq(d.items[1].name, 'Hi-Potion', 'a wanted resale item still comes first');
eq(d.items[1].wanted and d.items[1].resale, true, 'wanted and resale both');

-- The four lots: wanted and stocked, wanted resale, stocked, resale, each in
-- the shop's own order.
d = V.detail(idx, { name = 'Lots', kind = 'items', shop = 'guild', hours = { 1, 2, 3 },
                    stock = { { 4828, 1, 2, resale = true }, { 4612, 1, 2 },
                              { 4112, 1, 2, resale = true }, { 4116, 1, 2 } } },
             'Z', V.set({ 4112, 4116 }));
local order = { };
for _, it in ipairs(d.items) do
    order[#order + 1] = it.name;
end
eq(table.concat(order, ','), 'Hi-Potion,Potion,Poisona,Poison', 'the four lots in order');

d = V.detail(idx, { name = 'Odd', kind = 'unheard of', region = 'Kolshushu', shop = 'curio',
                    stock = { { 4112, 5 }, { 1, 7 } } }, 'Z', nil);
eq(d.kind .. ' ' .. d.kind_name, 'other Goods', 'an unknown kind is grey');
eq(d.notes[1], 'Sells while its nation holds Kolshushu', 'a regional vendor');
eq(d.notes[2], 'Some goods need a Rhapsody key item', 'a curio moogle');
eq(d.items[2].name, 'item 1', 'an item the index cannot name');

local many = { name = 'Many', kind = 'items', stock = { } };
for i = 1, 40 do
    many.stock[i] = { 4112, i };
end
eq(#V.detail(idx, many, 'Z', nil).items, 40, 'a long stock is all there: the panel scrolls');

-- sparks: a vendor whose prices are sparks of eminence ------------------------------

local SPARKS = {
    items = DATA.items,
    zones = {
        [240] = { name = 'Port Windurst', vendors = {
            { name = 'Aroro', map = 0, pos = '(H-8)', xy = { 0.45, 0.51 }, kind = 'magic', shop = 'nation',
              stock = { { 4828, 95 } } },
            { name = 'Eminent', map = 0, pos = '(F-6)', xy = { 0.3, 0.3 }, kind = 'other', shop = 'sparks',
              stock = { { 4828, 10 }, { 4112, 1561 } } },
        } },
    },
};
local sidx = V.index(SPARKS);
d = V.detail(sidx, SPARKS.zones[240].vendors[2], 'Port Windurst', nil);
eq(d.notes[1], 'Sparks are earned from Records of Eminence', 'a sparks vendor says what it takes');
eq(d.notes[2], 'Needs Rank 5 and Limit Break 1', 'and what CatsEye asks before it will trade');
eq(d.items[1].name .. ' ' .. d.items[1].price, 'Poison 10 sparks', 'its items are priced in sparks');
eq(d.items[2].price, '1,561 sparks', 'thousands in sparks');
d = V.detail(sidx, SPARKS.zones[240].vendors[1], 'Port Windurst', nil);
eq(#d.notes, 0, 'a gil vendor has no sparks note');
eq(d.items[1].price, '95 gil', 'and prices in gil');

s = V.search(sidx, joined, 'poison');
eq(#s.rows, 2, 'sparks search: a gil seller and a sparks seller');
local unit = { };
for _, r in ipairs(s.rows) do
    unit[r.v.name] = r.price;
end
eq(unit.Aroro, '95 gil', 'sparks search: the gil vendor\'s row in gil');
eq(unit.Eminent, '10 sparks', 'sparks search: the sparks vendor\'s row in sparks');

-- wizardoll: sparks, and the rank each spell needs ---------------------------------

local WIZ = {
    items = DATA.items,
    zones = {
        [240] = { name = 'Port Windurst', vendors = {
            { name = 'Wizardoll', map = 0, pos = '(F-6)', xy = { 0.3, 0.3 }, kind = 'magic', shop = 'wizardoll',
              stock = { { 4828, 10, need = 'Memorandoll' }, { 4612, 500, need = 'Rank 3' } } },
        } },
    },
};
local widx = V.index(WIZ);
d = V.detail(widx, WIZ.zones[240].vendors[1], 'Port Windurst', nil);
local wnotes = { 'Sparks are earned from Records of Eminence', 'Teaches the spell itself: no scroll is given',
                 'Each spell also needs the key item or rank shown', 'Ninjutsu comes with 99 of its ninja tools',
                 'Also makes Eminence armor from augmented gear', 'Stands near here: the wiki gives no exact spot' };
eq(#d.notes, #wnotes, 'wizardoll: six notes');
for i, n in ipairs(wnotes) do
    eq(d.notes[i], n, 'wizardoll: note ' .. i);
    eq(d.notes[i] ~= 'Needs Rank 5 and Limit Break 1', true, 'wizardoll: note ' .. i .. ' is not the sparks NPCs\' rank');
end
eq(d.items[1].name .. ' ' .. d.items[1].price, 'Poison 10 sparks, Memorandoll', 'wizardoll: an item carries its need');
eq(d.items[2].price, '500 sparks, Rank 3', 'wizardoll: and the next');

-- legend ---------------------------------------------------------------------------

local leg = V.legend();
eq(#leg, #V.KINDS, 'a row per kind');
for i, k in ipairs(V.KINDS) do
    eq(leg[i].kind, k, 'in the README\'s order: ' .. k);
    eq(leg[i].color, V.COLOR[k], 'in its colour: ' .. k);
end
eq(leg[1].name, 'Weapons', 'named as the panel names it');
eq(leg[#leg].name, 'Other', 'grey is what is left');
eq(leg[1].note, nil, 'Weapons says it all');
eq(type(leg[4].note), 'string', 'Items says what it holds');

for _, k in ipairs(V.KINDS) do
    eq(V.COLOR[k]:match('^#%x%x%x%x%x%x$') ~= nil, true, 'a colour for ' .. k);
    eq(type(V.KIND_NAME[k]), 'string', 'a name for ' .. k);
end

-- The generated data ---------------------------------------------------------------

local f = io.open('lib/vendors.lua', 'rb');
if (f == nil) then
    print(('test_vendor: %d checks passed (lib/vendors.lua not generated: real-data checks skipped)'):format(checks));
    return;
end
f:close();

local data = dofile('lib/vendors.lua');
local zonemaps = dofile('lib/zonemaps.lua');
local real = V.index(data);
local rj = V.sheets(zonemaps, zg);

-- Every vendor's kind has a colour, and every item it sells has a name.
local vendors = 0;
for zid, z in pairs(data.zones) do
    eq(type(z.name), 'string', 'zone ' .. zid .. ' has a name');
    for _, v in ipairs(z.vendors) do
        vendors = vendors + 1;
        eq(V.COLOR[v.kind] ~= nil, true, v.name .. "'s kind " .. tostring(v.kind));
        for _, st in ipairs(v.stock) do
            eq(data.items[st[1]] ~= nil, true, v.name .. ' sells item ' .. st[1] .. ', which has a name');
        end
    end
end
assert(vendors > 100, 'a few hundred vendors, not ' .. vendors);

-- Every item every vendor sells shows a price, guilds' included: the panel
-- once left Chiyo's goods in Norg blank.
local chiyo = nil;
for zid, z in pairs(data.zones) do
    for _, v in ipairs(z.vendors) do
        if (v.name == 'Chiyo' and zid == 252) then
            chiyo = v;
        end
        local det = V.detail(real, v, z.name, nil);
        for _, it in ipairs(det.items) do
            eq(it.price ~= nil, true, ('%s in %s prices %s'):format(v.name, z.name, it.name));
        end
    end
end
assert(chiyo ~= nil, 'Chiyo stands in Norg');
local cd = V.detail(real, chiyo, 'Norg', nil);
eq(cd.items[1].price, '39,270-41,370 gil', 'Chiyo: a guild range, from guild_shops.sql');

-- The user's own example: 'Poison' finds the three magic shops of the three
-- nations, at the grid references the game gives them.
local p = V.search(real, rj, 'Poison');
assert(p ~= nil, 'Poison is sold');
local want = {
    ['Aroro - Port Windurst']    = '(H-8)',
    ["Regine - Port San d'Oria"] = '(J-8)',
    ['Zaira - Bastok Markets']   = '(H-5)',
};
local found = { };
for _, r in ipairs(p.rows) do
    eq(r.item, 'Poison', 'only the Poison scroll answers "Poison"');
    found[V.row_text(r)] = r.v.pos;
end
for text, pos in pairs(want) do
    eq(found[text], pos, text);
end
eq(p.lit['Port Windurst'] and p.lit["Port San d'Oria"] and p.lit['Bastok Markets'], true,
   'the three towns are lit');

-- The sparks vendors sell Scroll of Instant Warp for 10 sparks.
local iw = V.search(real, rj, 'instant warp');
assert(iw ~= nil, 'Instant Warp is sold');
local sparkrows = { };
for _, r in ipairs(iw.rows) do
    if (r.v.shop == 'sparks') then
        sparkrows[#sparkrows + 1] = r;
        eq(r.price, '10 sparks', r.v.name .. ' sells Instant Warp for 10 sparks');
    end
end
eq(#sparkrows, 3, 'the three sparks vendors are found by the search');

-- The Wizardoll teaches Cure for 10 sparks, to Memorandoll rank, in three towns.
local cu = V.search(real, rj, 'cure');
assert(cu ~= nil, 'Cure is sold');
local wizrows, gilrows = 0, 0;
for _, r in ipairs(cu.rows) do
    if (r.v.name == 'Wizardoll' and r.item == 'Cure') then
        wizrows = wizrows + 1;
        eq(r.price, '10 sparks, Memorandoll', 'the Wizardoll sells Cure for 10 sparks, Memorandoll');
    elseif (r.v.shop ~= 'wizardoll' and r.price:find(' gil', 1, true)) then
        gilrows = gilrows + 1;
    end
end
eq(wizrows, 3, 'the three Wizardolls are found by the search');
eq(gilrows > 0, true, 'and the gil sellers of Cure among them');

-- The box only searches the items once no point is named by the query, the
-- way search_prep in ubermap.lua decides it: 'poison' names no point, so it
-- is an item, while 'bastok' stays the Bastok zones.
local POINTS = assert(loadfile('lib/points.lua'))();
local labels = { };
for _, g in ipairs(POINTS.groups) do
    for _, ic in ipairs(g.icons) do
        labels[ic.label] = true;
    end
end
for _, ic in ipairs(POINTS.points) do
    labels[ic.label] = true;
end
local function names_a_point(q)
    for l in pairs(labels) do
        if (l:lower():find(q, 1, true) ~= nil) then
            return true;
        end
    end
    return false;
end
eq(names_a_point('poison'), false, '"poison" names no point, so it searches the items');
eq(names_a_point('bastok'), true, '"bastok" names points, so it stays a zone search');

-- Every point a search lights is one the map has, so the search frames it.
for _, q in ipairs({ 'poison', 'potion', 'bronze sword', 'scroll of', 'arrow' }) do
    local s = V.search(real, rj, q);
    assert(s ~= nil, q .. ' is sold somewhere');
    for l in pairs(s.lit) do
        if (not labels[l]) then
            print(('  note: a seller of "%s" stands in %s, which has no point on the map'):format(q, l));
        end
    end
end

-- Every vendor on a zone map sheet is on a sheet some point opens, and every
-- row's label is a point the map has (or the zone's own name).
for zid, z in pairs(data.zones) do
    for _, v in ipairs(z.vendors) do
        if (v.map ~= nil and rj.by_key[V.key(zid, v.map)] == nil and rj.by_zone[zid] ~= nil) then
            print(('  note: %s in %s is on map %d, which its zone map has no sheet for'):format(v.name, z.name, v.map));
        end
    end
end

print(('test_vendor: %d checks passed'):format(checks));
