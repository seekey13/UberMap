--[[
* UberMap - every map in the game's map table, lossless, for tools/vector.
*
*     luajit tools/vector/dump.lua <out dir> [--game dir] [--overlay dir] [--dll file]
*
* Run from the addon's folder.  Writes <out dir>/<zone>_<map>.png for each map
* the game's table in FFXiMain.dll lists, and <out dir>/index.tsv with where
* each came from and its map transform (scale, ox, oy: see tools/place.lua's
* to_map).  Reading is tools/gamemaps.lua's: the same overlay-first lookup and
* the same decoding, but every map rather than only the sheets UberMap lacks,
* and into a folder of its own rather than assets/zones.
--]]

local function script_dir()
    return (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.');
end

local root = script_dir() .. '/../..';
local client = root .. '/../../../..';
local G = assert(loadfile(root .. '/tools/gamemaps.lua'))();
local P = assert(loadfile(root .. '/tools/place.lua'))();

local opt = { overlays = { } };
local i = 1;
while (i <= #arg) do
    local a = arg[i];
    if (a == '--game' or a == '--dll' or a == '--overlay') then
        local v = assert(arg[i + 1], a .. ' needs a value');
        if (a == '--overlay') then
            table.insert(opt.overlays, v);
        else
            opt[a:sub(3)] = v;
        end
        i = i + 1;
    elseif (opt.out == nil) then
        opt.out = a;
    else
        error('usage: luajit tools/vector/dump.lua <out dir> [--game dir] [--overlay dir] [--dll file]');
    end
    i = i + 1;
end
assert(opt.out, 'usage: luajit tools/vector/dump.lua <out dir> [--game dir] [--overlay dir] [--dll file]');

local function read(path)
    local f = io.open(path, 'rb');
    if (f == nil) then
        return nil;
    end
    local data = f:read('*a');
    f:close();
    return data;
end

local game = opt.game or client .. '/Game/FINAL FANTASY XI';
local dll  = opt.dll or game .. '/FFXiMain.dll';
if (#opt.overlays == 0) then
    local cexi = client .. '/Ashita/polplugins/DATs/catseyexi';
    if (read(cexi .. '/FTABLE.DAT') ~= nil) then
        opt.overlays = { cexi };
    end
end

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
    local v, f = G.table_paths(n);
    v, f = game_file(v), game_file(f);
    if (v ~= nil and f ~= nil) then
        tables[n] = { v = v, f = f };
    end
end
local maps = assert(P.map_table(assert(read(dll), 'cannot read ' .. dll .. ': name it with --dll')));

local idx = assert(io.open(opt.out .. '/index.tsv', 'w'), 'cannot write to ' .. opt.out);
idx:write('key\tzone\tfloor\tfile\trel\tsrc\tkind\tw\th\tscale\tox\toy\n');
local made, missed, seen = 0, 0, { };
local ids = { };
for zid in pairs(maps.zones) do
    table.insert(ids, zid);
end
table.sort(ids);
for _, zid in ipairs(ids) do
    for _, f in ipairs(maps.zones[zid].floors) do
        local key = ('%d_%d'):format(zid, f.floor);
        if (not seen[key]) then
            seen[key] = true;
            local rel = G.rel(f.file, tables);
            local data, from;
            if (rel ~= nil) then
                data, from = game_file(rel);
            end
            local png, pic;
            if (data ~= nil) then
                png, pic = G.to_png(data);
            end
            if (png == nil) then
                missed = missed + 1;
            else
                local out = assert(io.open(opt.out .. '/' .. key .. '.png', 'wb'));
                out:write(png);
                out:close();
                made = made + 1;
                idx:write(('%s\t%d\t%d\t%d\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\n'):format(key, zid, f.floor, f.file,
                    rel, from == game and 'game' or 'overlay', pic.kind, pic.w, pic.h, f.scale, f.ox, f.oy));
            end
        end
    end
end
idx:close();
print(('%d maps written to %s (%d in the table could not be read)'):format(made, opt.out, missed));
