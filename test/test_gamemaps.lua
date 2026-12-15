--[[
* Self-check for tools/gamemaps.lua, which draws zone map art from the game's
* own map files: where a file id is, the picture in a map file, and the PNG it
* becomes.  With the game beside this checkout, it also reads Kazham's map
* (DXT3) and Fei'Yin's (8-bit) out of the real files.  Run with LuaJIT:
*     luajit test/test_gamemaps.lua
* Under any other Lua it says so and passes, since the tool can't run there.
--]]

if (not pcall(require, 'ffi')) then
    print('test_gamemaps: skipped (tools/gamemaps.lua needs LuaJIT, for ffi and bit)');
    return;
end

local M = assert(loadfile('tools/gamemaps.lua'))();
M.store = true;

local function le32(n)
    return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256);
end
local function be32(s, i)
    local a, b, c, d = s:byte(i, i + 3);
    return ((a * 256 + b) * 256 + c) * 256 + d;
end

-- Where a file id is: VTABLE says which ROM folder, FTABLE where in it.
assert(select(1, M.table_paths(1)) == 'VTABLE.DAT' and select(2, M.table_paths(1)) == 'FTABLE.DAT');
assert(select(1, M.table_paths(3)) == 'ROM3/VTABLE3.DAT' and select(2, M.table_paths(3)) == 'ROM3/FTABLE3.DAT');
local tables = {
    [1] = { v = '\0\0\0\1\2', f = '\0\0\0\0\0\0' .. string.char(152, 8) .. string.char(5, 0) },
    [2] = { v = '\0\0\0\0\2', f = '\0\0\0\0\0\0\0\0' .. string.char(130, 0) },
};
assert(M.rel(3, tables) == 'ROM/17/24.DAT', '17 * 128 + 24');
assert(M.rel(4, tables) == 'ROM2/1/2.DAT', 'the table whose own number the VTABLE byte is');
assert(M.rel(0, tables) == nil, 'in no folder');
assert(M.rel(9, tables) == nil, 'past the tables');

--[[
* A map file: a chunk that is not a picture, then the picture chunk.  Each
* chunk's head is a name and a word: the kind in the low 7 bits, the length in
* 16-byte units above it.
--]]
local function chunk(kind, body)
    local len = 16 + #body;
    len = len + (16 - len % 16) % 16;
    body = body .. string.rep('\0', len - 16 - #body);
    return 'name' .. le32(kind + (len / 16) * 128) .. string.rep('\0', 8) .. body;
end
local function bmp(w, h)
    return le32(40) .. le32(w) .. le32(h) .. string.rep('\0', 28);
end
local function dat(flag, w, h, body)
    return chunk(0x01, 'other') .. chunk(0x20, string.char(flag) .. string.rep('n', 16) .. bmp(w, h) .. body);
end

-- An 8-bit picture: colour 1 is red at the game's whole alpha (0x80), colour 2
-- blue at half; the rows are kept bottom first.
local pal = string.char(0, 0, 0, 0) .. string.char(0, 0, 255, 0x80) .. string.char(255, 0, 0, 0x40)
    .. string.rep(string.char(9, 9, 9, 0x80), 253);
local px = string.rep('\1', 4) .. string.rep('\0', 4) .. string.rep('\0', 4) .. '\2\0\0\0';
local data = dat(0x91, 4, 4, pal .. px);
local pic = assert(M.picture(data));
assert(pic.w == 4 and pic.h == 4 and pic.kind == 'indexed');
local rgb, alpha = M.palette(data, pic);
assert(#rgb == 768 and rgb:sub(4, 6) == string.char(255, 0, 0) and rgb:sub(7, 9) == string.char(0, 0, 255),
       'blue, green, red turned round');
assert(alpha:byte(1) == 0 and alpha:byte(2) == 255 and alpha:byte(3) == 128, 'the alpha doubled');
assert(M.indexed_rows(data, pic) == '\0\2\0\0\0' .. '\0\0\0\0\0' .. '\0\0\0\0\0' .. '\0\1\1\1\1',
       'top row first, each led by its filter byte');
-- Flag 0xB1, the kind every 8-bit map in the game is, has four bytes (10)
-- ahead of its colours; read as colours, each pixel would take its neighbour's.
local b1 = dat(0xB1, 4, 4, le32(10) .. pal .. px);
pic = assert(M.picture(b1));
assert(pic.kind == 'indexed' and pic.at == M.picture(data).at + 4);
assert(M.palette(b1, pic) == rgb and select(2, M.palette(b1, pic)) == alpha, '0xB1: the same colours');
assert(M.indexed_rows(b1, pic) == M.indexed_rows(data, M.picture(data)), '0xB1: the same pixels');
assert(M.picture('short') == nil);
assert(select(2, M.picture(dat(0x91, 4, 4, pal))) == 'a short picture');
assert(select(2, M.picture(dat(0x91, 1, 4, pal .. px))):find('odd picture size'));

-- A DXT3 picture: one block, colour 0 red, colour 1 blue, all picks 0 but the
-- second pixel of the top row; alpha 8 (the game's whole), one pixel 7 and
-- one 4.
local block = string.char(0x88, 0x47, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88)
    .. string.char(0x00, 0xF8, 0x1F, 0x00) .. string.char(0x04, 0, 0, 0);
local d3 = dat(0xA1, 4, 4, '3TXD' .. le32(16) .. le32(16) .. block);
pic = assert(M.picture(d3));
assert(pic.kind == 'dxt3' and pic.size == 16);
local rows = M.dxt3_rows(d3, pic);
assert(#rows == 4 * 17);
assert(rows:sub(1, 9) == '\0' .. string.char(255, 0, 0, 255) .. string.char(0, 0, 255, 255), 'red, then blue');
assert(rows:byte(1 + 2 * 4 + 4) == 255, 'alpha 7 is whole too: DXT3 has no 0x80');
assert(rows:byte(1 + 3 * 4 + 4) == 136, 'below that, doubled');
assert(select(2, M.picture(dat(0xA1, 4, 4, '1TXD' .. le32(16) .. le32(16) .. block))):find('not DXT3'));

-- Four blocks, each one colour, make an 8 x 8 picture: left to right, then
-- down.
local function solid(c)
    return string.rep('\136', 8) .. string.char(c % 256, math.floor(c / 256)) .. '\0\0' .. '\0\0\0\0';
end
local d4 = dat(0xA1, 8, 8, '3TXD' .. le32(64) .. le32(16)
    .. solid(0xF800) .. solid(0x07E0) .. solid(0x001F) .. solid(0xFFFF));
rows = M.dxt3_rows(d4, assert(M.picture(d4)));
assert(#rows == 8 * 33);
local function pixel(x, y)
    return rows:sub(y * 33 + 2 + x * 4, y * 33 + 5 + x * 4);
end
for _, t in ipairs({ { 0, 0, 255, 0, 0 }, { 3, 3, 255, 0, 0 }, { 4, 0, 0, 255, 0 }, { 7, 3, 0, 255, 0 },
                     { 0, 4, 0, 0, 255 }, { 3, 7, 0, 0, 255 }, { 4, 4, 255, 255, 255 }, { 7, 7, 255, 255, 255 } }) do
    assert(pixel(t[1], t[2]) == string.char(t[3], t[4], t[5], 255), ('block order at %d, %d'):format(t[1], t[2]));
end

-- The PNG's pieces.
assert(M.crc32('IEND') == 0xAE426082);
assert(M.adler32('Wikipedia') == 0x11E60398);
local raw = string.rep('abcdefghij', 7000);
local z = M.stored(raw);
local back, at = { }, 3;
while (true) do
    local last = z:byte(at);
    local len = z:byte(at + 1) + z:byte(at + 2) * 256;
    assert(z:byte(at + 3) + z:byte(at + 4) * 256 == 65535 - len);
    table.insert(back, z:sub(at + 5, at + 4 + len));
    at = at + 5 + len;
    if (last == 1) then
        break;
    end
end
assert(table.concat(back) == raw and #back == 2, 'stored blocks of 65535 at most');
assert(be32(z, at) == M.adler32(raw));

-- A whole PNG, chunk by chunk.
local function chunks(png)
    assert(png:sub(1, 8) == '\137PNG\r\n\26\n');
    local out, i = { }, 9;
    while (i <= #png) do
        local len, kind = be32(png, i), png:sub(i + 4, i + 7);
        local body = png:sub(i + 8, i + 7 + len);
        assert(be32(png, i + 8 + len) == M.crc32(kind .. body), kind .. '\'s CRC');
        table.insert(out, { kind = kind, body = body });
        i = i + 12 + len;
    end
    return out;
end
local c = chunks(assert(M.to_png(data)));
assert(c[1].kind == 'IHDR' and be32(c[1].body, 1) == 4 and be32(c[1].body, 5) == 4);
assert(c[1].body:byte(9) == 8 and c[1].body:byte(10) == 3, '8-bit, palette');
assert(c[2].kind == 'PLTE' and #c[2].body == 768);
assert(c[3].kind == 'tRNS' and #c[3].body == 3, 'the alphas, short of the run of whole ones at the end');
assert(c[4].kind == 'IDAT' and c[4].body == M.stored(M.indexed_rows(data, M.picture(data))));
assert(c[5].kind == 'IEND' and #c == 5);
c = chunks(assert(M.to_png(d3)));
assert(c[1].body:byte(10) == 6 and c[2].kind == 'IDAT', 'DXT3 is RGBA, with no palette');

-- With the game beside this checkout: Kazham's map, from its file id.
local function read(path)
    local f = io.open(path, 'rb');
    if (f == nil) then
        return nil;
    end
    local s = f:read('*a');
    f:close();
    return s;
end
local game = '../../../../Game/FINAL FANTASY XI';
local checked = '';
local v, f = read(game .. '/VTABLE.DAT'), read(game .. '/FTABLE.DAT');
if (v ~= nil and f ~= nil) then
    local rel = M.rel(5682, { [1] = { v = v, f = f } });
    assert(rel == 'ROM/283/69.DAT', tostring(rel));
    local kz = read(game .. '/' .. rel);
    pic = assert(M.picture(assert(kz)));
    assert(pic.w == 512 and pic.h == 512 and pic.kind == 'dxt3');
    -- Fei'Yin's map 1, an 8-bit one (0xB1): its colour 0 is the torn edge's
    -- opaque black, where reading the four bytes as colours makes it clear.
    rel = M.rel(5454, { [1] = { v = v, f = f } });
    assert(rel == 'ROM/18/37.DAT', tostring(rel));
    local fy = assert(read(game .. '/' .. rel));
    pic = assert(M.picture(fy));
    assert(pic.w == 512 and pic.h == 512 and pic.kind == 'indexed');
    local fy_rgb, fy_alpha = M.palette(fy, pic);
    assert(fy_rgb:sub(1, 3) == '\0\0\0' and fy_alpha:byte(1) == 255, 'Fei\'Yin\'s colour 0 is opaque black');
    checked = ', and Kazham\'s and Fei\'Yin\'s maps out of the game\'s files';
end

print(('test_gamemaps: ok (zlib %s%s)'):format(M.zlib() and 'found' or 'not found', checked));
