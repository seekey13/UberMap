--[[
* Self-check for the zone level ranges.  The map prints each zone's mob level
* range under its name, the search box takes level queries ("lv 30", "20-25")
* and an optional mode tints each range by the player's level the way the
* game's /check does.  The first half exercises lib/zonelevel.lua against a
* synthetic exp table whose numbers are controlled here; the second checks the
* generated lib/levels.lua against the real zone list, and is skipped when that
* file has not been generated.  Run with any Lua 5.1+:
*     lua test/test_levels.lua
--]]

local zl = assert(loadfile('lib/zonelevel.lua'))();

local checks = 0;
local function eq(got, want, what)
    checks = checks + 1;
    assert(got == want, ('%s: want %s, got %s'):format(what, tostring(want), tostring(got)));
end

-- parse -----------------------------------------------------------------------

local function parsed(q, mine)
    local lo, hi = zl.parse(q, mine);
    return tostring(lo) .. ',' .. tostring(hi);
end

local P = {
    { '30', nil, '30,30' },        { 'lv30', nil, '30,30' },
    { 'lv 30', nil, '30,30' },     { 'lvl 30', nil, '30,30' },
    { 'level 30', nil, '30,30' },  { 'level30', nil, '30,30' },
    { '20-25', nil, '20,25' },     { '20 - 25', nil, '20,25' },
    { 'lv 20-25', nil, '20,25' },  { 'lvl 20 - 25', nil, '20,25' },
    { '20-', nil, '20,20' },       { 'lv 20 -', nil, '20,20' },
    { 'lv 20-', nil, '20,20' },    { '25-20', nil, '20,25' },
    { '  lv 30 ', nil, '30,30' }, { '  30  ', nil, '30,30' },
    { '1', nil, '1,1' },           { '99', nil, '99,99' },
    { '1-99', nil, '1,99' },       { 'lv', 37, '37,37' },
    { 'lv ', 37, '37,37' },        { 'lvl', 37, '37,37' },
    { 'level', 37, '37,37' },      { 'level ', 37, '37,37' },
    { 'lv', 1, '1,1' },            { 'lv', 99, '99,99' },
    -- a top end past 99 is capped there rather than read as a name
    { '20-100', nil, '20,99' },    { '90-120', nil, '90,99' },
    { 'lv 20 - 100', nil, '20,99' }, { '99-2716', nil, '99,99' },
    -- not level queries: left to the name search
    { 'lv', nil, 'nil,nil' },      { 'lv', 0, 'nil,nil' },
    { 'lv', 100, 'nil,nil' },      { 'lv', 37.5, 'nil,nil' },
    { 'lv', '37', 'nil,nil' },     { '', 37, 'nil,nil' },
    { '   ', 37, 'nil,nil' },      { 'valkurm', 37, 'nil,nil' },
    { '2716', nil, 'nil,nil' },    { '0', nil, 'nil,nil' },
    { '100', nil, 'nil,nil' },     { '0-20', nil, 'nil,nil' },
    { 'lv 0', nil, 'nil,nil' },    { '20-0', nil, 'nil,nil' },
    { '100-120', nil, 'nil,nil' }, { '120-90', nil, 'nil,nil' },
    { 'lv 100', nil, 'nil,nil' },  { 'lvx', 37, 'nil,nil' },
    { 'lv abc', 37, 'nil,nil' },   { 'lv 3x', 37, 'nil,nil' },
    { '20-25-30', nil, 'nil,nil' }, { '-20', nil, 'nil,nil' },
    { 'mine shaft 2716', nil, 'nil,nil' }, { 'levels', 37, 'nil,nil' },
    { '30 lv', nil, 'nil,nil' },   { '0001', nil, 'nil,nil' },
};
for _, c in ipairs(P) do
    eq(parsed(c[1], c[2]), c[3], ('parse(%q, %s)'):format(c[1], tostring(c[2])));
end

-- hit, band_text, text ----------------------------------------------------------

local B = { { 16, 24 } };
eq(zl.hit(B, 20, 20), true, 'hit inside');
eq(zl.hit(B, 24, 30), true, 'hit touching the top');
eq(zl.hit(B, 5, 16), true, 'hit touching the bottom');
eq(zl.hit(B, 25, 30), false, 'hit just above');
eq(zl.hit(B, 1, 15), false, 'hit just below');
eq(zl.hit(B, 1, 99), true, 'hit covering');
eq(zl.hit({ { 42, 55 }, { 91, 96 } }, 60, 90), false, 'hit in the gap');
eq(zl.hit({ { 42, 55 }, { 91, 96 } }, 95, 95), true, 'hit second band');
eq(zl.hit(nil, 1, 99), false, 'hit nil bands');
eq(zl.hit({ }, 1, 99), false, 'hit empty bands');

eq(zl.band_text({ 16, 24 }), '16-24', 'band_text range');
eq(zl.band_text({ 7, 7 }), '7', 'band_text single');
eq(zl.text({ { 16, 24 } }), 'Lv 16-24', 'text one band');
eq(zl.text({ { 42, 55 }, { 91, 96 } }), 'Lv 42-55, 91-96', 'text two bands');
eq(zl.text({ { 3, 3 } }), 'Lv 3', 'text single level');
eq(zl.text(nil), nil, 'text nil');
eq(zl.text({ }), nil, 'text empty');

-- con -------------------------------------------------------------------------

eq(zl.MAX, 99, 'MAX');
eq(zl.EM, 5, 'EM');
eq(#zl.CON, 8, 'CON length');
eq(zl.CON[zl.EM], 'em', 'CON[EM]');

-- 60 rows x 20 columns of zeros, with single cells set per check.  Row r holds
-- the mobs d = r - 45 levels above you; column c holds levels 5c-4..5c.
local function blank()
    local t = { };
    for r = 1, 60 do
        t[r] = { };
        for c = 1, 20 do
            t[r][c] = 0;
        end
    end
    return t;
end

-- Every threshold, both sides.  Level 10 vs a level 10 mob is row 45, column 2.
local exp = blank();
local T = {
    { 400, 8 }, { 399, 7 }, { 350, 7 }, { 349, 6 }, { 220, 6 }, { 219, 5 },
    { 200, 5 }, { 199, 4 }, { 160, 4 }, { 159, 3 }, { 60, 3 }, { 59, 1 },
    { 1, 1 }, { 0, 1 },
};
for _, t in ipairs(T) do
    exp[45][2] = t[1];
    eq(zl.con(exp, 10, 10), t[2], ('con base %d'):format(t[1]));
end

-- A mob over 55 that gives any exp at all is IEP, not TW; at 55 or below it is not.
local function at(charlvl, moblvl, base)
    local e = blank();
    local row = math.min(math.max(moblvl - charlvl + 44, 0), 59) + 1;
    e[row][math.floor((charlvl - 1) / 5) + 1] = base;
    return zl.con(e, charlvl, moblvl);
end
eq(at(60, 56, 1), 2, 'IEP: 56 with exp 1');
eq(at(60, 56, 59), 2, 'IEP: 56 with exp 59');
eq(at(60, 56, 60), 3, 'EP wins over IEP at 60');
eq(at(60, 56, 0), 1, 'TW: 56 with no exp');
eq(at(60, 55, 1), 1, 'TW: 55 with exp 1');
eq(at(60, 55, 59), 1, 'TW: 55 with exp 59');
eq(at(70, 55, 1), 1, 'TW: 55 vs level 70');
eq(at(50, 60, 30), 2, 'IEP: 60 vs level 50');

-- Row index: d = mob - you, row = d + 45, clamped to 1..60 (d = -44..15).
eq(at(50, 6, 400), 8, 'row 1 at d=-44');
eq(at(50, 7, 400), 8, 'row 2 at d=-43');
eq(at(50, 1, 400), 8, 'clamped below, d=-49 reads row 1');
eq(at(99, 1, 400), 8, 'clamped below, d=-98 reads row 1');
eq(at(50, 64, 400), 8, 'row 59 at d=14');
eq(at(50, 65, 400), 8, 'row 60 at d=15');
eq(at(50, 90, 400), 8, 'clamped above, d=40 reads row 60');
eq(at(10, 10, 400), 8, 'row 45 at d=0');
-- and a neighbouring row is a different cell
do
    local e = blank();
    e[1][10] = 400;
    eq(zl.con(e, 50, 7), 1, 'row 2 is not row 1');
    eq(zl.con(e, 50, 6), 8, 'row 1 is row 1');
    local f = blank();
    f[60][10] = 400;
    eq(zl.con(f, 50, 64), 1, 'row 59 is not row 60');
    eq(zl.con(f, 50, 65), 8, 'row 60 is row 60');
    eq(zl.con(f, 50, 99), 8, 'row 60 serves everything above');
end

-- Column bracket: levels 5b+1..5b+5 share column b+1.
local function col_of(charlvl)
    for c = 1, 20 do
        local e = blank();
        e[45][c] = 400;
        if (zl.con(e, charlvl, charlvl) == 8) then
            return c;
        end
    end
    return nil;
end
local COL = { { 1, 1 }, { 5, 1 }, { 6, 2 }, { 10, 2 }, { 11, 3 }, { 50, 10 },
              { 51, 11 }, { 94, 19 }, { 95, 19 }, { 96, 20 }, { 99, 20 } };
for _, c in ipairs(COL) do
    eq(col_of(c[1]), c[2], ('column of level %d'):format(c[1]));
end

-- nil cases
eq(zl.con(nil, 10, 10), nil, 'con without a table');
eq(zl.con(exp, nil, 10), nil, 'con without a level');
eq(zl.con(exp, 0, 10), nil, 'con level 0');
eq(zl.con(exp, 100, 10), nil, 'con level 100');
eq(zl.con(exp, 10.5, 10), nil, 'con fractional level');
eq(zl.con(exp, '10', 10), nil, 'con string level');
eq(zl.con(exp, 10, nil), nil, 'con without a mob level');

-- band_con: the mob of the band nearest you.
do
    local e = blank();
    e[45][10] = 200;     -- level 50 vs 50: EM
    e[39][10] = 160;     -- 50 vs 44: DC
    e[53][10] = 350;     -- 50 vs 58: VT
    eq(zl.band_con(e, 50, { 40, 60 }), 5, 'band around you reads EM');
    eq(zl.band_con(e, 50, { 50, 50 }), 5, 'band of just your level reads EM');
    eq(zl.band_con(e, 50, { 30, 44 }), 4, 'band below reads by its top');
    eq(zl.band_con(e, 50, { 58, 70 }), 7, 'band above reads by its bottom');
    eq(zl.band_con(e, nil, { 58, 70 }), nil, 'band_con without a level');
    eq(zl.band_con(e, 0, { 58, 70 }), nil, 'band_con level 0');
    eq(zl.band_con(nil, 50, { 58, 70 }), nil, 'band_con without a table');
end

-- tools/levels.lua: a group reaching past the level a job can reach keeps only
-- its share at or below it, so no band can end above what a search can name.
do
    local T = assert(loadfile('tools/levels.lua'))();
    local function row(n, set)
        local r = { };
        for i = 1, n do r[i] = '0'; end
        for i, v in pairs(set) do r[i] = tostring(v); end
        return r;
    end
    -- group 1, pool 1, zone 5, respawning, levels 98-101; one spawn point in
    -- zone 5 (mob id 0x01005xxx); a pool that is no NM.
    local g = row(11, { [1] = 1, [2] = 1, [3] = 5, [5] = 300, [6] = 0, [10] = 98, [11] = 101 });
    local s = row(5, { [1] = 0x01005000, [5] = 1 });
    local p = row(15, { [1] = 1, [15] = 0 });
    local h = T.histograms({ g }, { s }, { p })[5];
    eq(h[98], 0.25, 'histogram: 98 keeps its share');
    eq(h[99], 0.25, 'histogram: 99 keeps its share');
    eq(h[100], nil, 'histogram: 100 is dropped');
    eq(h[101], nil, 'histogram: 101 is dropped');
end

local pure = checks;

-- real data -------------------------------------------------------------------

local ok, L = pcall(function() return assert(loadfile('lib/levels.lua'))(); end);
if (not ok or type(L) ~= 'table') then
    print(('ok: %d pure checks'):format(pure));
    print('skipped: no lib/levels.lua');
    return;
end

local POINTS = assert(loadfile('lib/points.lua'))();
local labels = { };
for _, ic in ipairs(POINTS.points) do
    labels[ic.label] = true;
end

local nz = 0;
for name, bands in pairs(L.zones) do
    nz = nz + 1;
    assert(labels[name], ('levels.lua zone "%s" is not a points.lua label'):format(name));
    assert(#bands >= 1 and #bands <= 2, ('"%s": %d bands'):format(name, #bands));
    local prev = 0;
    for i, b in ipairs(bands) do
        assert(math.floor(b[1]) == b[1] and math.floor(b[2]) == b[2],
            ('"%s": band %d not integers'):format(name, i));
        assert(b[1] >= 1 and b[1] <= b[2] and b[2] <= zl.MAX,
            ('"%s": band %d out of range %s-%s'):format(name, i, tostring(b[1]), tostring(b[2])));
        assert(b[1] > prev, ('"%s": bands overlap or are unsorted'):format(name));
        prev = b[2];
    end
end

assert(#L.exp == 60, ('exp has %d rows'):format(#L.exp));
for r = 1, 60 do
    assert(#L.exp[r] == 20, ('exp row %d has %d columns'):format(r, #L.exp[r]));
    for c = 1, 20 do
        local v = L.exp[r][c];
        assert(type(v) == 'number' and math.floor(v) == v, ('exp[%d][%d] is not an integer'):format(r, c));
    end
end

local function first(name)
    local z = L.zones[name];
    assert(z, ('no entry for "%s"'):format(name));
    return z[1];
end
assert(first('West Ronfaure')[1] <= 5, 'West Ronfaure starts above 5');
local v = first('Valkurm Dunes');
assert(v[1] >= 10 and v[2] <= 30, 'Valkurm Dunes outside 10..30');
local x = first('Xarcabard');
assert(x[1] >= 35 and x[2] <= 60, 'Xarcabard outside 35..60');
assert(L.zones["Ru'Lude Gardens"] == nil, "Ru'Lude Gardens has an entry");

for lv = 1, zl.MAX do
    assert(zl.con(L.exp, lv, lv) == zl.EM, ('level %d vs itself is not Even Match'):format(lv));
end

print(('ok: %d pure checks, %d zones, exp 60x20, Even Match at every level'):format(pure, nz));

-- The /check ladder, for eyeballing: the mob levels that earn each rank.
for _, lv in ipairs({ 10, 30, 50, 75, 99 }) do
    local spans = { };
    for m = 1, 255 do
        local r = zl.con(L.exp, lv, m);
        local s = spans[r];
        if (s == nil) then
            spans[r] = { m, m };
        else
            s[2] = m;
        end
    end
    local out = { };
    for r = 1, 8 do
        if (spans[r]) then
            out[#out + 1] = ('%s %d-%d'):format(zl.CON[r], spans[r][1], spans[r][2]);
        end
    end
    print(('  level %2d: %s'):format(lv, table.concat(out, '  ')));
end
