--[[
* Self-check for unstick_mouse, the repair for a mouse button ImGui still holds
* after the hand has let go.  Run with LuaJIT from the addon folder:
*     luajit test/test_unstick.lua
*
* ubermap.lua cannot be loaded outside Ashita, so the function's own block is
* sliced out of the file and run against stub ImGui and user32: the check reads
* the real code rather than a copy of it.
*
* The case that matters most is the one that broke drag-to-pan: VanaCore's
* mouse hook swallows a press on an ImGui window, so GetAsyncKeyState reads the
* button as up the whole time it is held there.  With io.WantCaptureMouse true
* the press must be left alone.
--]]

local src = assert(io.open('ubermap.lua')):read('*a');

local i = src:find('\nlocal unstick_mouse;\ndo\n', 1, true);
assert(i, 'unstick_mouse block not found in ubermap.lua');
-- Blocks in this file are written flush to the left margin, so the first 'end'
-- at column zero after the 'do' closes it.
local _, stop = src:find('\nend\n', i + 1, true);
assert(stop, 'unstick_mouse block has no closing end');
local chunk = assert(loadstring(src:sub(i + 1, stop) .. '\nreturn unstick_mouse;'));

-- The stubs' state, set per case.
local held    = { };   -- ImGui's buttons down, by ImGui index 0..4.
local phys    = { };   -- Windows' buttons down, by virtual key.
local capture = false; -- io.WantCaptureMouse.
local swapped = false; -- Windows' swapped-buttons setting.
local events  = { };   -- What was handed to io:AddMouseButtonEvent.
local io_asks = 0;

local io = { };
setmetatable(io, { __index = function (_, k)
    if (k == 'WantCaptureMouse') then
        return capture;
    end
end });
function io:AddMouseButtonEvent(b, down)
    table.insert(events, { b, down });
end

local imgui = {
    IsMouseDown = function (b) return held[b] == true; end,
    GetIO       = function () io_asks = io_asks + 1; return io; end,
};
local user32 = {
    -- int16_t: the high bit set reads as a negative number through the FFI.
    GetAsyncKeyState = function (vk) return phys[vk] and -32768 or 0; end,
    GetSystemMetrics = function (n)
        assert(n == 23, 'only SM_SWAPBUTTON is asked');
        return swapped and 1 or 0;
    end,
};

local env = { imgui = imgui, user32 = user32, bit = require('bit') };
setfenv(chunk, env);
local unstick_mouse = chunk();
assert(type(unstick_mouse) == 'function', 'the block did not define unstick_mouse');

local checks = 0;
local function case(name, setup, want)
    held, phys, capture, swapped, events, io_asks = { }, { }, false, false, { }, 0;
    setup();
    unstick_mouse();
    local got = { };
    for _, e in ipairs(events) do
        table.insert(got, ('%d:%s'):format(e[1], tostring(e[2])));
    end
    local g, w = table.concat(got, ' '), table.concat(want, ' ');
    assert(g == w, ('%s: handed ImGui [%s], wanted [%s]'):format(name, g, w));
    checks = checks + 1;
end

local VK_L, VK_R, VK_M, VK_X1, VK_X2 = 0x01, 0x02, 0x04, 0x05, 0x06;

-- Nothing held: nothing asked, nothing handed.
case('idle', function () end, { });
assert(io_asks == 0, 'idle: GetIO was asked with no button down');

-- The drag-to-pan case: a press on an ImGui window reads as up but is held.
case('held on a window', function ()
    held[0], capture = true, true;
end, { });

-- A press outside ImGui's windows whose release the game kept.
case('release the game kept', function ()
    held[0] = true;
end, { '0:false' });

-- A press outside them that is still held stays held.
case('still held outside', function ()
    held[0], phys[VK_L] = true, true;
end, { });

-- Each button is asked by its own key.
case('right released', function ()
    held[1], phys[VK_L] = true, true;
end, { '1:false' });
case('middle released', function ()
    held[2], phys[VK_L], phys[VK_R] = true, true, true;
end, { '2:false' });
case('X1 and X2 released', function ()
    held[3], held[4], phys[VK_L], phys[VK_R], phys[VK_M] = true, true, true, true, true;
end, { '3:false', '4:false' });
case('X1 held, X2 released', function ()
    held[3], held[4], phys[VK_X1] = true, true, true;
end, { '4:false' });

-- With the buttons swapped in Windows the logical left is the physical right.
case('swapped, left still held', function ()
    held[0], phys[VK_R], swapped = true, true, true;
end, { });
case('swapped, left released', function ()
    held[0], phys[VK_L], swapped = true, true, true;
end, { '0:false' });
case('swapped, right released', function ()
    held[1], phys[VK_R], swapped = true, true, true;
end, { '1:false' });

-- Without user32 there is nothing to ask, and ImGui is left alone.
env.user32 = nil;
case('no user32', function ()
    held[0] = true;
end, { });
assert(io_asks == 0, 'no user32: GetIO was asked');

print(('ok: %d cases, a press on a window is left held and a lost release is handed back'):format(checks));
