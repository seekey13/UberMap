--[[
* Self-check that ubermap.lua compiles.  Run with LuaJIT from the addon folder:
*     luajit test/test_load.lua
*
* The other checks read ubermap.lua's source or slice functions out of it, so
* none of them would notice the whole file failing to compile.  The likeliest
* way for that to happen is Lua's limit of 200 locals in one function, which
* the main chunk counts against: one top-level local too many is a load-time
* error that stops the addon in game.  So the file is compiled, not run, and
* the room left under the limit is reported.  New helpers belong on a table
* (VENDORS, ZONES) rather than in a new top-level local.
--]]

local src = assert(io.open('ubermap.lua')):read('*a');
local _, err = loadstring(src, '=ubermap.lua');
assert(err == nil, 'ubermap.lua does not compile: ' .. tostring(err));

-- Find the room by adding locals at the end of the main chunk until it fails.
local spare = nil;
for n = 1, 50 do
    local extra = { };
    for k = 1, n do
        extra[k] = ('local __spare_%d = nil;'):format(k);
    end
    local _, e = loadstring(src .. '\n' .. table.concat(extra, '\n'), '=ubermap.lua');
    if (e ~= nil) then
        assert(e:find('local variables', 1, true), 'unexpected error: ' .. e);
        spare = n - 1;
        break;
    end
end

if (spare == nil) then
    print('ok: ubermap.lua compiles, with 50 or more locals to spare in its main chunk');
else
    print(('ok: ubermap.lua compiles, with %d of 200 locals to spare in its main chunk'):format(spare));
end
