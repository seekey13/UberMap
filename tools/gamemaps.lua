--[[
* UberMap - zone map art from the game's own maps, for the sheets nothing else
* draws.
*
*     luajit tools/gamemaps.lua [--dry] [--force key,...] [--game dir] [--overlay dir] [--dll file]
*
* Run from the addon's folder (LuaJIT: it uses ffi and bit).  Every sheet that
* lib/zonemaps.lua lists and assets/zones/ has no file for is drawn from the
* map the game itself shows there, and written as assets/zones/<zone>_<map>.png.
* A sheet that already has art is left alone, so the Remapster files stay as
* they are; --force names sheets (204_1,205_3) to draw again anyway.
*
* Which file holds a map comes from the game's map table, which tools/place.lua
* reads out of FFXiMain.dll on disk.  The file id goes to a path the way the
* game finds it, through VTABLE.DAT and FTABLE.DAT (and ROM2/VTABLE2.DAT and on).
* Those tables and the map file are each read from the first overlay that has
* them, else the game's folder, which is what the game itself would read: the
* server's own overlay, catseyexi, is always laid over the game.  Map packs
* such as ffxi-maps are left out on purpose, since they are not what everyone
* sees.  --overlay names an overlay folder (give it again for more, first
* looked in first); the first one given replaces the default.
*
* A map file is a chain of chunks, one of them a picture: a flag byte, a
* 16-byte name, a BITMAPINFOHEADER, then
*   flag 0xA1:  'DXT3' backwards, the data's size, a block size, DXT3 blocks,
*               top row first
*   flag 0xB1:  four bytes more (always 10), then as below.  Every 8-bit map
*               in the game's table is this kind; read without the four bytes,
*               each pixel takes the colour beside its own
*   otherwise:  256 colours of 4 bytes (blue, green, red, alpha), then a byte
*               a pixel, bottom row first
* Either way the alpha is the game's half scale, whole at 0x80, so it is
* doubled here.  DXT3's four bits can't hold 0x80 (7 is 0x77, 8 is 0x88), so
* the game's DXT3 maps alternate 7 and 8, pixel by pixel, over the whole
* picture; 7 and up is taken as whole.
* (see vanacore/vanamaps/maptex.lua, which draws the same files in game).
* An 8-bit map becomes a 256-colour PNG with its alpha kept; a DXT3 one
* becomes 32-bit.  The PNG is compressed with zlib when LuaJIT can load
* zlib1.dll (Git for Windows has one), else stored, which is valid but larger.
*
* Everything above main() reads no files of its own and is checked by
* test/test_gamemaps.lua.
--]]

local ffi = require('ffi');
local bit = require('bit');

local M = { };

local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3);
    return (a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216;
end

local function be32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256,
                       math.floor(n / 256) % 256, n % 256);
end

--[[
* ---------------------------------------------------------------------------
* Where a file id is.
* ---------------------------------------------------------------------------
--]]

-- The table files of ROM folder n: VTABLE.DAT and FTABLE.DAT for the first,
-- ROM<n>/VTABLE<n>.DAT and ROM<n>/FTABLE<n>.DAT after.
function M.table_paths(n)
    if (n == 1) then
        return 'VTABLE.DAT', 'FTABLE.DAT';
    end
    return ('ROM%d/VTABLE%d.DAT'):format(n, n), ('ROM%d/FTABLE%d.DAT'):format(n, n);
end

--[[
* The path of file 'id' under the game's folder, e.g. 'ROM/17/24.DAT', or nil:
* the first of 'tables' ({ [n] = { v = VTABLE bytes, f = FTABLE bytes } })
* whose VTABLE byte for the id is its own number says the id is in ROM folder
* n, and its FTABLE's two bytes say where in it, as folder * 128 + file.
--]]
function M.rel(id, tables, most)
    for n = 1, most or 12 do
        local t = tables[n];
        if (t ~= nil and id >= 0 and id < #t.v and t.v:byte(id + 1) == n and id * 2 + 2 <= #t.f) then
            local lo, hi = t.f:byte(id * 2 + 1, id * 2 + 2);
            local w = lo + hi * 256;
            return ('ROM%s/%d/%d.DAT'):format(n == 1 and '' or tostring(n), math.floor(w / 128), w % 128);
        end
    end
    return nil;
end

--[[
* ---------------------------------------------------------------------------
* The picture in a map file.
* ---------------------------------------------------------------------------
--]]

--[[
* { w, h, kind = 'indexed' | 'dxt3', at, size } for the picture in 'data', at
* being where its colours (indexed) or blocks (dxt3) start, 1-based; or nil
* and why.  Each chunk has a 16-byte head: a name, then a word whose low seven
* bits are the kind (0x20 a picture) and the next nineteen its length in
* 16-byte units, head included.
--]]
function M.picture(data)
    local n, off = #data, 0;
    while (true) do
        if (off + 16 + 17 + 40 + 12 > n) then
            return nil, 'no picture in the file';
        end
        local word = u32(data, off + 5);
        local kind, size = word % 128, (math.floor(word / 128) % 0x80000) * 16;
        if (kind == 0x20) then
            break;
        end
        if (size == 0) then
            return nil, 'no picture in the file';
        end
        off = off + size;
    end
    local head = off + 16;
    local flag = data:byte(head + 1);
    local info = head + 17;
    local w, h = u32(data, info + 5), u32(data, info + 9);
    local body = info + 40;
    if (w < 4 or h < 4 or w > 4096 or h > 4096) then
        return nil, ('an odd picture size, %d x %d'):format(w, h);
    end
    if (flag == 0xA1) then
        local tag = data:sub(body + 1, body + 4);
        if (tag ~= '3TXD') then
            return nil, ('a compressed picture that is not DXT3 (%s)'):format(tag);
        end
        local size = u32(data, body + 5);
        if (size ~= w * h or body + 12 + size > n) then
            return nil, 'a short DXT3 picture';
        end
        return { w = w, h = h, kind = 'dxt3', at = body + 13, size = size };
    end
    if (flag == 0xB1) then
        body = body + 4;
    end
    if (body + 1024 + w * h > n) then
        return nil, 'a short picture';
    end
    return { w = w, h = h, kind = 'indexed', at = body + 1, size = w * h };
end

-- An 8-bit picture's colours as PNG wants them: PLTE's RGB bytes and tRNS's
-- alphas, the game's half-scale alpha (0x80 whole) doubled.
function M.palette(data, pic)
    local rgb, alpha = { }, { };
    for i = 0, 255 do
        local b, g, r, a = data:byte(pic.at + i * 4, pic.at + i * 4 + 3);
        rgb[i + 1]   = string.char(r, g, b);
        alpha[i + 1] = string.char(math.min(255, a * 2));
    end
    return table.concat(rgb), table.concat(alpha);
end

-- An 8-bit picture's rows top first, each with PNG's filter byte (none).
function M.indexed_rows(data, pic)
    local px, rows = pic.at + 1024, { };
    for y = 0, pic.h - 1 do
        local from = px + (pic.h - 1 - y) * pic.w;
        rows[y + 1] = '\0' .. data:sub(from, from + pic.w - 1);
    end
    return table.concat(rows);
end

-- A DXT colour's 5-6-5 bits spread to 8 bits a channel.
local function rgb565(c)
    local r, g, b = bit.rshift(c, 11), bit.band(bit.rshift(c, 5), 63), bit.band(c, 31);
    return r * 8 + bit.rshift(r, 2), g * 4 + bit.rshift(g, 4), b * 8 + bit.rshift(b, 2);
end

-- Two thirds of the way from b to a.
local function third(a, b)
    return math.floor((2 * a + b) / 3);
end

-- A DXT3 picture's rows top first as RGBA, each with PNG's filter byte.
function M.dxt3_rows(data, pic)
    local w, h = pic.w, pic.h;
    local stride = w * 4 + 1;
    local out = ffi.new('uint8_t[?]', stride * h);
    local src = ffi.cast('const uint8_t*', data) + (pic.at - 1);
    local band, rshift = bit.band, bit.rshift;
    local cr, cg, cb = { }, { }, { };
    local bw = math.floor(w / 4);
    for by = 0, math.floor(h / 4) - 1 do
        for bx = 0, bw - 1 do
            local b = src + (by * bw + bx) * 16;
            cr[0], cg[0], cb[0] = rgb565(b[8] + b[9] * 256);
            cr[1], cg[1], cb[1] = rgb565(b[10] + b[11] * 256);
            cr[2], cg[2], cb[2] = third(cr[0], cr[1]), third(cg[0], cg[1]), third(cb[0], cb[1]);
            cr[3], cg[3], cb[3] = third(cr[1], cr[0]), third(cg[1], cg[0]), third(cb[1], cb[0]);
            for py = 0, 3 do
                local picks = b[12 + py];
                local alphas = b[py * 2] + b[py * 2 + 1] * 256;
                local o = (by * 4 + py) * stride + 1 + bx * 16;
                for px = 0, 3 do
                    local k = band(rshift(picks, px * 2), 3);
                    out[o + px * 4]     = cr[k];
                    out[o + px * 4 + 1] = cg[k];
                    out[o + px * 4 + 2] = cb[k];
                    local a = band(rshift(alphas, px * 4), 15);
                    out[o + px * 4 + 3] = (a >= 7) and 255 or a * 34;
                end
            end
        end
    end
    return ffi.string(out, stride * h);
end

--[[
* ---------------------------------------------------------------------------
* PNG.
* ---------------------------------------------------------------------------
--]]

local CRC = nil;
function M.crc32(s)
    if (CRC == nil) then
        CRC = { };
        for i = 0, 255 do
            local c = i;
            for _ = 1, 8 do
                c = (bit.band(c, 1) == 1) and bit.bxor(0xEDB88320, bit.rshift(c, 1)) or bit.rshift(c, 1);
            end
            CRC[i] = c;
        end
    end
    local c = 0xFFFFFFFF;
    for i = 1, #s do
        c = bit.bxor(CRC[bit.band(bit.bxor(c, s:byte(i)), 0xFF)], bit.rshift(c, 8));
    end
    c = bit.bxor(c, 0xFFFFFFFF);
    return c < 0 and c + 4294967296 or c;
end

function M.adler32(s)
    local a, b = 1, 0;
    for i = 1, #s do
        a = (a + s:byte(i)) % 65521;
        b = (b + a) % 65521;
    end
    return b * 65536 + a;
end

-- 'raw' as a zlib stream of stored blocks: no compression, but any reader takes it.
function M.stored(raw)
    local out, at = { '\120\1' }, 1;
    repeat
        local len = math.min(65535, #raw - at + 1);
        local last = (at + len > #raw) and 1 or 0;
        local nlen = 65535 - len;
        table.insert(out, string.char(last, len % 256, math.floor(len / 256), nlen % 256, math.floor(nlen / 256)));
        table.insert(out, raw:sub(at, at + len - 1));
        at = at + len;
    until (at > #raw);
    table.insert(out, be32(M.adler32(raw)));
    return table.concat(out);
end

local ZLIB = nil;
-- zlib1.dll if LuaJIT can load it, else false.
function M.zlib()
    if (ZLIB == nil) then
        ZLIB = false;
        pcall(ffi.cdef, [[
            unsigned long compressBound(unsigned long sourceLen);
            int compress2(uint8_t *dest, unsigned long *destLen,
                          const void *source, unsigned long sourceLen, int level);
        ]]);
        for _, name in ipairs({ 'zlib1', 'C:/Program Files/Git/mingw64/bin/zlib1.dll', 'z' }) do
            local ok, lib = pcall(ffi.load, name);
            if (ok and pcall(function () return lib.compress2; end)) then
                ZLIB = lib;
                break;
            end
        end
    end
    return ZLIB;
end

-- 'raw' as a zlib stream, compressed if zlib is to hand and M.store is not set
-- (the self-check sets it, so its PNGs don't hang on which zlib is found).
function M.deflate(raw)
    local z = not M.store and M.zlib();
    if (z) then
        local cap = z.compressBound(#raw);
        local buf = ffi.new('uint8_t[?]', cap);
        local len = ffi.new('unsigned long[1]', cap);
        if (z.compress2(buf, len, raw, #raw, 9) == 0) then
            return ffi.string(buf, len[0]);
        end
    end
    return M.stored(raw);
end

local function chunk(kind, body)
    return be32(#body) .. kind .. body .. be32(M.crc32(kind .. body));
end

--[[
* A PNG of a picture: 'indexed' with its 'plte' and 'trns', or else RGBA.
* 'rows' are the picture's rows top first, each led by its filter byte.
--]]
function M.png(w, h, rows, plte, trns)
    local ctype = plte and 3 or 6;
    local out = { '\137PNG\r\n\26\n',
                  chunk('IHDR', be32(w) .. be32(h) .. string.char(8, ctype, 0, 0, 0)) };
    if (plte ~= nil) then
        table.insert(out, chunk('PLTE', plte));
        local last = #trns;
        while (last > 0 and trns:byte(last) == 255) do
            last = last - 1;
        end
        if (last > 0) then
            table.insert(out, chunk('tRNS', trns:sub(1, last)));
        end
    end
    table.insert(out, chunk('IDAT', M.deflate(rows)));
    table.insert(out, chunk('IEND', ''));
    return table.concat(out);
end

-- A map file's picture as a PNG, or nil and why.
function M.to_png(data)
    local pic, why = M.picture(data);
    if (pic == nil) then
        return nil, why;
    end
    if (pic.kind == 'dxt3') then
        return M.png(pic.w, pic.h, M.dxt3_rows(data, pic)), pic;
    end
    local plte, trns = M.palette(data, pic);
    return M.png(pic.w, pic.h, M.indexed_rows(data, pic), plte, trns), pic;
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
    local data = f:read('*a');
    f:close();
    return data;
end

local function exists(path)
    local f = io.open(path, 'rb');
    if (f ~= nil) then
        f:close();
    end
    return f ~= nil;
end

local function main(argv)
    local root = (argv[0]:match('^(.*)[/\\][^/\\]*$') or '.') .. '/..';
    local client = root .. '/../../../..';
    local opt = { overlays = { }, force = { } };
    local i = 1;
    while (i <= #argv) do
        local a = argv[i];
        if (a == '--dry') then
            opt.dry = true;
        elseif (a == '--game' or a == '--dll' or a == '--overlay' or a == '--force') then
            local v = assert(argv[i + 1], a .. ' needs a value');
            if (a == '--overlay') then
                table.insert(opt.overlays, v);
            elseif (a == '--force') then
                for k in v:gmatch('[^,%s]+') do
                    opt.force[k] = true;
                end
            else
                opt[a:sub(3)] = v;
            end
            i = i + 1;
        else
            error('unknown option ' .. a .. '\nusage: luajit tools/gamemaps.lua [--dry] [--force key,...] '
                  .. '[--game dir] [--overlay dir] [--dll file]');
        end
        i = i + 1;
    end
    local game = opt.game or client .. '/Game/FINAL FANTASY XI';
    local dll  = opt.dll or game .. '/FFXiMain.dll';
    if (#opt.overlays == 0) then
        local cexi = client .. '/Ashita/polplugins/DATs/catseyexi';
        if (exists(cexi .. '/FTABLE.DAT')) then
            opt.overlays = { cexi };
        end
    end
    local place = assert(loadfile(root .. '/tools/place.lua'))();
    local maps  = assert(place.map_table(assert(read(dll), 'cannot read ' .. dll .. ': name it with --dll')));
    local zm    = dofile(root .. '/lib/zonemaps.lua');
    local zg    = dofile(root .. '/lib/zonegrid.lua');
    local keys  = { };
    for _, entry in pairs(zm.zones) do
        for _, s in ipairs(zg.sheets(entry, zm.grid)) do
            keys[s.key] = true;
        end
    end
    for k in pairs(opt.force) do
        if (not keys[k]) then
            error(('--force: no sheet %q in lib/zonemaps.lua (a key is zone_map, such as 204_1)'):format(k));
        end
    end

    -- a file of the game's folder as the game reads it, and where it came from
    local function game_file(rel)
        for _, o in ipairs(opt.overlays) do
            local data = read(o .. '/' .. rel);
            if (data ~= nil) then
                return data, o;
            end
        end
        return read(game .. '/' .. rel), game;
    end
    local tables = { };
    for n = 1, 12 do
        local v, f = M.table_paths(n);
        v, f = game_file(v), game_file(f);
        if (v ~= nil and f ~= nil) then
            tables[n] = { v = v, f = f };
        end
    end
    print(('map table: %d maps, from %s'):format(maps.rows, dll));
    print(('game:      %s'):format(game));
    for _, o in ipairs(opt.overlays) do
        print(('overlay:   %s'):format(o));
    end
    print(('zlib:      %s'):format(M.zlib() and 'zlib1.dll' or 'not found: the PNGs are stored, not compressed'));
    print('');

    local labels = { };
    for label in pairs(zm.zones) do
        table.insert(labels, label);
    end
    table.sort(labels);
    local done, made, left, total = { }, 0, 0, 0;
    for _, label in ipairs(labels) do
        for _, s in ipairs(zg.sheets(zm.zones[label], zm.grid)) do
            local path = ('%s/assets/%s/%s'):format(root, zm.dir or 'zones', s.file);
            if (not done[s.file] and (opt.force[s.key] or not exists(path))) then
                done[s.file] = true;
                local z = maps.zones[s.zone];
                local f = z and z.by_floor[s.map];
                local rel = f and M.rel(f.file, tables);
                local data, from;
                if (rel ~= nil) then
                    data, from = game_file(rel);
                end
                local png, pic;
                if (data ~= nil) then
                    png, pic = M.to_png(data);
                end
                if (png == nil) then
                    left = left + 1;
                    print(('%-34s %-7s %s'):format(label, s.key,
                        (z == nil and 'the game has no map of this zone')
                        or (f == nil and 'the game has no map by this number')
                        or (rel == nil and ('no path for file %d'):format(f.file))
                        or (data == nil and ('cannot read %s'):format(rel))
                        or ('%s: %s'):format(rel, tostring(pic))));
                else
                    made, total = made + 1, total + #png;
                    print(('%-34s %-7s %-18s %s, %dx%d %s, %d KB'):format(label, s.key, rel,
                        from == game and 'game' or 'overlay', pic.w, pic.h, pic.kind, math.floor(#png / 1024 + 0.5)));
                    if (not opt.dry) then
                        local out = assert(io.open(path, 'wb'), 'cannot write ' .. path);
                        out:write(png);
                        out:close();
                    end
                end
            end
        end
    end
    print('');
    if (made == 0 and left == 0) then
        print('every sheet already has its art');
    else
        print(('%d sheets drawn from the game\'s maps (%d KB)%s%s'):format(made, math.floor(total / 1024 + 0.5),
              opt.dry and ' (--dry: nothing written)' or '', left > 0 and (', %d left without'):format(left) or ''));
    end
end

-- Run as a script, not loaded by another (test/test_gamemaps.lua is one).
if (arg ~= nil and arg[0] ~= nil and (arg[0]:match('^gamemaps%.lua$') or arg[0]:match('[/\\]gamemaps%.lua$'))) then
    main(arg);
end

return M;
