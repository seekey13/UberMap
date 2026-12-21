--[[
* UberMap - zone level ranges: the text under a zone name, the level search and
* the /check colouring.
*
* Kept free of Ashita/ImGui dependencies so it can be exercised outside the game
* by test_levels.lua.  The data (lib/levels.lua) is generated from the server's
* mob tables by tools/levels.lua; this file only interprets it.
--]]

local M = { };

-- The highest level a query may name.  Anything above is not a level at all, so
-- a number like "2716" falls through to the name search ("Mine Shaft 2716").
M.MAX = 99;

--[[
* The /check ranks, indexed by rank: 1 Too Weak up to 8 Incredibly Tough.  The
* short names are what the colour table in ubermap.lua is keyed by.
--]]
M.CON = { 'tw', 'iep', 'ep', 'dc', 'em', 't', 'vt', 'it' };
M.EM  = 5;

--[[
* A level number from the search box: digits only, a whole number 1..MAX.  nil
* for anything else so the caller can treat the query as a name.
--]]
local function level_of(s)
    if (s == nil or not s:find('^%d+$') or #s > 3) then
        return nil;
    end
    local n = tonumber(s);
    if (n < 1 or n > M.MAX) then
        return nil;
    end
    return n;
end

--[[
* Reads a level query out of the search box text, already lower-cased.  Returns
* lo, hi, or nil when the text is not a level query and should be matched
* against zone names as before.
*
* A bare number is a level, so "30" finds the zones you can level in at 30; the
* optional "lv"/"lvl"/"level" prefix is for people who expect to have to say so.
* A trailing dash is just a range being typed ("20-" is 20 until the upper end
* arrives) and a reversed range is swapped rather than rejected, so neither
* makes the map flicker back to "no match" mid-keystroke.  For the same reason a
* range's top end past MAX is read as MAX, so "20-100" is 20 and up; its bottom
* end still has to be a level, so "100-120" stays a name.  A bare prefix means
* your own level, which is only known when mine is a whole number in range.
--]]
function M.parse(q, mine)
    local s = q:gsub('^%s+', ''):gsub('%s+$', '');
    local had = false;
    for _, p in ipairs({ 'level', 'lvl', 'lv' }) do
        if (s:sub(1, #p) == p) then
            s = s:sub(#p + 1):gsub('^%s+', '');
            had = true;
            break;
        end
    end

    if (s == '') then
        if (had and type(mine) == 'number' and mine == math.floor(mine)
            and mine >= 1 and mine <= M.MAX) then
            return mine, mine;
        end
        return nil;
    end

    local a, b = s:match('^(%d+)%s*%-%s*(%d+)$');
    if (a == nil) then
        a = s:match('^(%d+)%s*%-?$');
    end
    local lo = level_of(a);
    if (lo == nil) then
        return nil;
    end
    local hi = lo;
    if (b ~= nil) then
        hi = level_of(b);
        if (hi == nil and tonumber(b) > M.MAX) then
            hi = M.MAX;
        end
        if (hi == nil) then
            return nil;
        end
    end
    if (lo > hi) then
        lo, hi = hi, lo;
    end
    return lo, hi;
end

--[[
* True when any of a zone's bands overlaps the levels asked for, ends included:
* a zone that tops out at 24 is still a place to be at 24.  A zone with no data
* never matches.
--]]
function M.hit(bands, lo, hi)
    if (bands == nil) then
        return false;
    end
    for _, b in ipairs(bands) do
        if (b[1] <= hi and b[2] >= lo) then
            return true;
        end
    end
    return false;
end

--[[
* One band as text.  A plain hyphen, not an en dash: the map's default font has
* no glyph for it.
--]]
function M.band_text(band)
    if (band[1] == band[2]) then
        return ('%d'):format(band[1]);
    end
    return ('%d-%d'):format(band[1], band[2]);
end

--[[
* The line under a zone name, "Lv 16-24" or "Lv 42-55, 91-96" for a zone whose
* later mobs are far above its early ones.  nil when there is nothing to say.
--]]
function M.text(bands)
    if (bands == nil or #bands == 0) then
        return nil;
    end
    local parts = { };
    for _, b in ipairs(bands) do
        parts[#parts + 1] = M.band_text(b);
    end
    return 'Lv ' .. table.concat(parts, ', ');
end

--[[
* The server's own /check (charutils.cpp), so the tint agrees with the game:
* look up the base exp of a mob d levels from you (the table has rows for
* d = -44..15, so the index is clamped at both ends) in the column for your
* five-level bracket, then read the rank off fixed thresholds.  Mobs above 55
* that give any exp at all still read Incredibly Easy Prey rather than Too Weak.
* nil when the level is not a whole number 1..MAX or there is no table.
--]]
function M.con(exp, charlvl, moblvl)
    if (exp == nil or type(charlvl) ~= 'number' or type(moblvl) ~= 'number'
        or charlvl ~= math.floor(charlvl) or charlvl < 1 or charlvl > M.MAX) then
        return nil;
    end
    local row = moblvl - charlvl + 44;
    if (row < 0) then row = 0; end
    if (row > 59) then row = 59; end
    local base = exp[row + 1][math.floor((charlvl - 1) / 5) + 1];
    if (base >= 400) then return 8; end
    if (base >= 350) then return 7; end
    if (base >= 220) then return 6; end
    if (base >= 200) then return 5; end
    if (base >= 160) then return 4; end
    if (base >= 60) then return 3; end
    if (base >= 1 and moblvl > 55) then return 2; end
    return 1;
end

--[[
* The colour of a whole band: the con of the band's mob nearest your level.  A
* band you sit inside has a mob at exactly your level, so it reads Even Match;
* one wholly below you reads by its toughest mob (its top) and one wholly above
* by its weakest (its bottom), which is the best that zone offers you either way.
--]]
function M.band_con(exp, charlvl, band)
    if (type(charlvl) ~= 'number') then
        return nil;
    end
    local m = charlvl;
    if (m < band[1]) then m = band[1]; end
    if (m > band[2]) then m = band[2]; end
    return M.con(exp, charlvl, m);
end

return M;
