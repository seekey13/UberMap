--[[
* UberMap - by Seekey
*
* A zoomable world map that opens itself when you talk to a Home Point,
* Survival Guide or Unity Concord NPC, and closes again when you walk away.
* Clicking a zone point sends the warp for you, backing out of the NPC's menu
* first.  Present and past Vana'diel are separate maps, toggled in the corner
* alongside a Warp Ring button and a Multisend toggle that warps every
* logged-in character at once.
*
* Mouse wheel zooms, left-drag pans, Escape closes.  A controller drives the
* whole thing too: the D-pad walks the markers, A opens what is under it and B
* backs out.  While that pad is already driving, Back (Select) or the minus
* key switches past and present.  /ubermap or /um toggles the map by hand;
* /um edit turns on the point editor (ctrl+click to place).
*
* The panels and controls are styled after VanaCore by Vekien (lib/vana.lua).
--]]

addon.name    = 'UberMap';
addon.author  = 'Seekey';
addon.version = '1.6';
addon.desc    = 'Displays the server map, automatically on Home Point interaction.';

require('common');

local chat     = require('chat');
local settings = require('settings');
local imgui = require('imgui');
local ffi   = require('ffi');
local d3d   = require('d3d8');
local mm    = require('lib.mapmath');
local gpn   = require('lib.gpnav');
local zg    = require('lib.zonegrid');
local fz    = require('lib.fuzzy');
local unlocks = require('lib.unlocks');
local guide   = require('lib.guide');

local C       = ffi.C;
local d3d8dev = d3d.get_device();

-- keybd_event presses Escape for the map: Ashita's IKeyboard binds keys but
-- cannot send them, so leaving an NPC's menu goes through user32, the same way
-- MapBind does.
ffi.cdef[[
    void __stdcall keybd_event(uint8_t vk, uint8_t scan, uint32_t flags, uintptr_t extra);
    int16_t __stdcall GetAsyncKeyState(int vk);
    int __stdcall GetSystemMetrics(int index);
]]

-- A library that will not load leaves its feature off rather than the addon.
local function try_load(name)
    local ok, lib = pcall(ffi.load, name);
    return ok and lib or nil;
end

local user32 = try_load('user32');

--[[
* Lets go of a mouse button ImGui still has held after the hand has let go.
*
* While ImGui has a button down that was pressed outside its windows, no window
* counts as under the mouse: the map draws on but lights nothing and takes no
* click, and every other addon's window is the same.  A press whose release the
* game kept for itself leaves ImGui that way until the same button is pressed
* again -- a right-click on the map was the only way out.  So the buttons
* themselves are asked, and a release ImGui missed is handed to it.  One it
* already has queued makes this a no-op: ImGui drops a button event that
* repeats the last one queued for that button.
*
* Only a press outside ImGui's windows is asked about.  One on a window --
* the map, a panel, anyone's -- VanaCore's mouse hook swallows before Windows
* records it and hands to ImGui itself, so GetAsyncKeyState reads that button
* as up for as long as it is held.  Letting go of it here ended every drag on
* its first frame.  io.WantCaptureMouse is ImGui's word for which it is: true
* while the button held was pressed on one of its windows, false while it is
* one pressed outside them.
*
* Asked only of the buttons ImGui has down, which outside a press is none.
--]]
local unstick_mouse;
do
    -- ImGui's buttons in order: left, right, middle, X1, X2.
    local VK = { [0] = 0x01, 0x02, 0x04, 0x05, 0x06 };
    local SM_SWAPBUTTON = 23;
    function unstick_mouse()
        if (user32 == nil) then
            return;
        end
        local io, swap = nil, nil;
        for b = 0, 4 do
            if (imgui.IsMouseDown(b)) then
                io = io or imgui.GetIO();
                if (io.WantCaptureMouse) then
                    return;
                end
                -- GetAsyncKeyState reads the physical buttons, so with them
                -- swapped in Windows the logical left is the physical right.
                if (swap == nil) then
                    swap = user32.GetSystemMetrics(SM_SWAPBUTTON) ~= 0;
                end
                local vk = VK[(swap and b < 2) and (1 - b) or b];
                if (bit.band(user32.GetAsyncKeyState(vk), 0x8000) == 0) then
                    io:AddMouseButtonEvent(b, false);
                end
            end
        end
    end
end

-- The two times of the world, each its own image with its own pixel size.  Map
-- coordinates - the numbers on every point row and the readout in the corner -
-- are in the source image's own pixels, so they mean different places on
-- different maps; a point belongs to whichever one its 'time' tag names.
local TIMES = {
    present = { file = 'Present_Map.jpg', w = 5504, h = 3072 },
    past    = { file = 'Past_Map.jpg',    w = 4096, h = 4096 },
};

-- D3D8 rounds non-power-of-two textures up, so loading Present_Map.jpg
-- natively lands on 8192x4096 (~134MB, doubled again by the managed pool's
-- system copy) which risks exhausting FFXI's 32-bit address space.  Both maps
-- are forced to 4096x2048 (~32MB) instead; drawing at each map's own size undoes
-- the squash, at the cost of some detail at full zoom.  Only one is resident at
-- once - switching between them drops the other.
local TEX_W, TEX_H = 4096, 2048;

-- The NPCs a warp starts from, as a name pattern and the warp type it begins.
-- Home Point entities are named 'Home Point #1', 'Home Point #2' and so on,
-- and Survival Guides carry their own name; the Unity Concord and the Abyssea
-- teleporters are people, so those are named one by one.  A server that renames
-- them is fixed here.  A third field is the set of zone ids the NPC only counts
-- in, for a name shared with NPCs elsewhere that do something else.
local WARP_NPC = T{
    { '^Home Point',        'home'    },
    { '^Survival Guide',    'guide'   },
    { '^Igsli$',            'unity'   },  -- Bastok Markets (E-11)
    { '^Urbiolaine$',       'unity'   },  -- Southern San d'Oria (G-10)
    { '^Teldro%-Kesdrodo$', 'unity'   },  -- Windurst Woods (J-10)
    { '^Yonolala$',         'unity'   },  -- Windurst Woods (J-10)
    { '^Ivan$',             'abyssea' },  -- Port San d'Oria
    { '^Ernst$',            'abyssea' },  -- Port Bastok
    { '^Willis$',           'abyssea' },  -- Port Windurst
    { '^Kierron$',          'abyssea' },  -- Heavens Tower
    { '^Vincent$',          'abyssea' },  -- Ru'Lude Gardens
    { '^Horst$',            'abyssea' },  -- Port Jeuno
    -- The eight confluxes of an Abyssea area are all named 'Veridical Conflux',
    -- numbered or not depending on the server, so one prefix covers the lot.
    -- Which of the eight is being stood at does not matter: a conflux travels
    -- to any other in its own zone, so the zone is the whole of the question,
    -- and the row's own 'zid' is what answers it.
    { '^Veridical Conflux', 'conflux' },
    -- A Cavernous Maw enters the Abyssea area behind it and nowhere else, so
    -- it has no rows on the map: it lists in the widget alone, as the one
    -- row '/uw ae' is.  Only in the zones whose maw leads into one of the
    -- map's Abyssea areas: La Theine Plateau, Konschtat Highlands and Tahrongi
    -- Canyon.  The Wings of the Goddess maws carry the same name and travel
    -- through time instead, where '/uw ae' has nothing to enter.
    { '^Cavernous Maw',     'maw',    T{ [102] = true, [108] = true, [117] = true } },
    -- Only the Chamber of Passage in Aht Urhgan Whitegate sends: each assault
    -- staging point has a Runic Portal of its own, but that one only leads
    -- back, and '/uw rp' does not drive it.
    { '^Runic Portal$',     'runic',  T{ [50] = true } },
};

-- The NPC interaction packets, and the offset each carries the NPC's target
-- index at.  0x034 puts 32 bytes of menu parameters ahead of its index, so it
-- does not share the offset the other two use.  Which one a talk arrives as is
-- the server's choice, so all three are watched.
local NPC_EVENT = T{ [0x032] = 0x08, [0x033] = 0x08, [0x034] = 0x28 };

-- The teleport masks, in the same terms: packet 0x63 type 6 says which
-- destinations are registered, and lib/unlocks.lua reads it.  The server sends
-- it on zoning in, so the map has one from the first zone after it loads and
-- none before that.
local MASK_PACKET = 0x063;

-- How close one of those has to be to count as being stood at, in yalms, and
-- how often the map re-checks while it is open, in seconds.
local WARP_NPC_NEAR = 7;
-- Both pollers run on the errand's cadence: one source for the one fact, which
-- is how often reading a thousand-odd entity slots is worth it.
local NEAR_POLL     = guide.NEAR_POLL;

-- How far the player has to travel from where the map went up before it closes
-- itself again, in yalms.  Far enough that a nudge from a passing mob or the
-- knock of a spell does not drop the map mid-read, short enough that a step
-- taken to walk off does.
local MOVE_CLOSE = 1.0;

-- How long the map ignores NPC interaction packets after it sends a command,
-- in seconds.  The command makes the NPC talk, and that talk would otherwise
-- open the map straight back up on top of what was asked for.
-- ponytail: a fixed window; a reply-aware gate if the server ever lags past it.
local SEND_QUIET = 3.0;

-- Leaving an NPC's menu, as the Escape key rather than as the packet the key
-- sends: the client builds that packet with the event's own fields, which this
-- would otherwise have to read back out of the interaction packet and guess the
-- layout of.  The scan code is Escape's; the flag is the release.
local VK_ESCAPE, ESCAPE_SCAN, KEYEVENTF_KEYUP = 0x1B, 0x01, 0x02;

-- How many frames the press is held for.  The client reads the keyboard once a
-- frame, so a press and release inside one frame is never seen at all.
local ESCAPE_HOLD = 3;

-- The player is in an event, i.e. talking to something, at this server status.
local STATUS_EVENT = 4;

-- How long to wait between presses while a command waits on the menu closing,
-- and how long to wait for it in total, both in seconds.  Presses repeat
-- because a menu can be more than one deep and each press backs out one level;
-- the total is a give-up, so a menu that will not close cannot strand the
-- command until the next one replaces it.
-- ESCAPE_RETRY comes from the errand for the same reason: one fact about how
-- fast the client will take a second Escape, read by both menu exits.
local ESCAPE_RETRY, ESCAPE_WAIT = guide.ESCAPE_RETRY, 2.0;

-- NPCs and mobs occupy the bottom of the entity array; players start at 0x400
-- and pets and trusts above them, so the walk stops before either.
local NPC_FIRST, NPC_LAST = 0x000, 0x3FF;

-- The EXP Guides hand an Instant Warp scroll to anyone who asks, so one is
-- asked whenever the bag has no scroll and a slot to put one in.  Two entities
-- carry the name - 'EXP Guide' and 'EXP Guide (S)' - so the pattern matches the
-- start of both.  They are spawned rather than placed, which puts them in the
-- dynamic block above the players instead of among the NPCs, so their scan runs
-- the whole array out rather than stopping at NPC_LAST.
local EXP_GUIDE_NAME = '^EXP Guide';

-- And the zones they stand in: Ru'Lude Gardens holds the (S), Lower Jeuno the
-- other.  Checked before the entity walk, which turns the errand's standing
-- cost outside these two into one integer compare instead of a scan of the
-- whole array -- and a character carrying a scroll is not the common case, so
-- the bag gate alone was leaving that scan running most of the time.  A server
-- that puts its guides elsewhere adds the zone here, the same way it fixes the
-- name above.
local EXP_GUIDE_ZONES = { [243] = true, [245] = true };
local ENT_LAST       = 0x8FF;

local MAX_ZOOM  = 2.0;  -- two screen pixels per source map pixel
local ZOOM_STEP = 1.15; -- per wheel notch

-- ImGui packs colours as ABGR, not ARGB.  The _DIM outline is the same black
-- at COL_ICON_OFF's alpha, so a dimmed icon's border fades with its art.
local COL_OUTLINE     = 0xFF000000;
local COL_OUTLINE_DIM = 0x40000000;

-- Map text, the stamp behind it, and the fill under a warp row the cursor is
-- on.  The _DIM pair is the same colours at DIM_ALPHA, which is what everything
-- outside the focused group draws at; the stamp fades with the glyph or it
-- outlives the text it was behind.
--
-- Packed here as the defaults the pickers start from, and repacked by
-- repack_cols below whenever one of them is moved.  Not constants, for that
-- reason, but everything downstream reads them as though they were: one pack
-- per drag rather than one per string per frame.
local COL_TEXT      = 0xFF000000;  -- black
local COL_TEXT_DIM  = 0x40000000;
local COL_STAMP     = 0x80FFFFFF;  -- white, half alpha
local COL_STAMP_DIM = 0x20FFFFFF;
-- The plate under a string, drawn behind the stamp.  Fully transparent by
-- default, so nothing about the map changes until the picker is moved: the
-- stamp is what makes the text readable, and a plate is the heavier answer for
-- someone who wants one anyway.
local COL_BG        = 0x00000000;  -- black, no alpha at all
local COL_BG_DIM    = 0x00000000;
local DIM_ALPHA     = 0.25;

-- Screen pixels the plate is grown by on each side, so the glyphs are not flush
-- against its edge.  The stamp reaches one pixel out, which the padding covers.
local BG_PAD        = 2;

local READOUT_SCALE = 2.0;

-- Icons are anchored by their centre, in source-image pixels, but drawn at a
-- fixed screen size: the position tracks the map as it zooms, the marker does
-- not grow with it.
local ICON_SIZE    = 50;    -- screen pixels; the source art is square, 214x214
local POINT_SIZE   = 30;    -- screen pixels for point markers (entries with size = POINT_SIZE)
local ICON_ROUND   = 0.0625;  -- corner radius, as a fraction of the drawn size
local ICON_BORDER  = 2.0;   -- screen pixels
local ICON_HOT     = 1.05;  -- hovered nation icons draw this larger
local HOT_GROUP    = 'Nations';  -- the only group that grows on hover

-- What the config panel's scale sliders take, as whole percents of the sizes
-- above, and the steps their arrows move in.  One table rather than a constant
-- apiece, for the reason FONT_PX below is one: the chunk is near Lua's 200-local
-- ceiling, where loose constants cost more than the indirection.
local SCALE = {
    min = 25, max = 400, step = 5,  -- a slider's drag lands on the steps
    -- cfg key and row name, in the order they stack.  The clamp on load, the
    -- boxes ImGui edits and the panel all walk this, so a box cannot drift from
    -- the setting it writes.
    rows = { { 'scale_point',   'Points'   },
             { 'scale_nation',  'Nations'  },
             { 'scale_tool',    'Tools'    },
             { 'scale_searchw', 'Search W' } },
};
local COL_ICON     = 0xFFFFFFFF;  -- white: tint that leaves the art untouched
local COL_SELECT   = 0xFF00FFFF;  -- yellow: ring around the point being edited

-- Labels sit above the icon at the size the Size slider names, so they stay
-- readable at every zoom instead of shrinking away with the art.
local LABEL_GAP   = 1;  -- screen pixels between the label and the icon

-- Two detail tiers, swapping at ZOOM_POINTS: below it the world overview (the
-- groups declared in lib/points.lua), at or above it the zone points that come
-- from the same file and the editor.  One tier replaces the other, so the
-- overview never sits underneath the points.
local ZOOM_POINTS = 1.0;

-- Toolbar and editor panel, pinned in from the viewport corner by UI_MARGIN
-- screen pixels.
local UI_MARGIN = 20;
local FIELD_W   = 600;  -- search and editor text field width, screen pixels
local FIELD_MAX = 256;  -- search and editor text field length, bytes
local EDIT_ROW  = 28;   -- editor panel row pitch, screen pixels

-- Toolbar rows are drawn this many times the default frame height.  The height
-- comes from frame padding rather than a font scale: ImGui has one baked font
-- atlas, so scaling the font up magnifies its bitmap and goes blurry.
local ROW_H_MULT = 2.0;

-- The search box is shorter than the icons it shares the row with, and centred
-- against them.  Its own multiplier rather than ROW_H_MULT: the icons want the
-- height, a one-line text field does not.
local SEARCH_H_MULT = 1.5;

-- Layer toggles, drawn on the toolbar row.  Clicking one dims its icon;
-- the state is kept per file name in cfg.toggle (nil = lit).
local TOGGLES      = T{ 'Crystal.png', 'Guide.png', 'Unity.png', 'Abyssea.png',
                        'Conflux.png', 'Runic.png' };
-- What each toggle is called on its tooltip, keyed the way cfg.toggle is.
local TOGGLE_NAME  = T{ ['Crystal.png'] = 'Home Points',
                        ['Guide.png']   = 'Survival Guides',
                        ['Unity.png']   = 'Unity Concords',
                        ['Abyssea.png'] = 'Abyssea Warps',
                        ['Conflux.png'] = 'Abyssea Confluxes',
                        ['Runic.png']   = 'Runic Portals' };
local TOGGLE_GAP   = 6;   -- screen pixels between toggles

-- What the Size slider will take, in screen pixels, and what it means by
-- "leave it alone", plus the faces the pulldown beside it lists.
--
-- A face costs more than a size does.  ImGui's font atlas is shared with every
-- other addon and outlives '/addon reload', and rebuilding it while draw lists
-- are still pending render is an access violation -- which is what the map's
-- first font picker did, and why the one here bakes every face it will ever
-- need on the load event and never touches the atlas again.  From then on
-- picking a face is a lookup, and a size is still only a scale on it.
--
-- Faces are named by their file name in dir, which is what the pulldown shows;
-- '' is ImGui's own font, left alone, and is what a map that has never been
-- near the pulldown draws with.
--
-- One table rather than a name apiece: this file is close enough to Lua's
-- 200-local ceiling for a chunk that loose constants cost more than the
-- indirection does.
local FONT_PX = {
    min = 8, max = 48, own = 0,
    bake  = 20.0,                  -- pixel size every face is baked at
    dir   = 'C:\\Windows\\Fonts\\',
    list  = T{ '', 'Arial', 'Calibri', 'Consola', 'Georgia',
               'Segoeui', 'Tahoma', 'Times', 'Verdana' },
    -- Bold cut of each face, drawn while the Bold switch is on.  Baked beside
    -- the regular one rather than instead of it, since the atlas cannot be
    -- added to once the game is running.  A face with no bold cut, or one
    -- whose file will not load, is drawn twice a pixel apart instead.
    bold_file = {
        Arial = 'arialbd.ttf', Calibri = 'calibrib.ttf', Consola = 'consolab.ttf',
        Georgia = 'georgiab.ttf', Segoeui = 'segoeuib.ttf', Tahoma = 'tahomabd.ttf',
        Times = 'timesbd.ttf', Verdana = 'verdanab.ttf',
    },
    bold = { },                    -- name -> baked bold font, or false if it failed
    -- ImGui's own font is compiled into it rather than loaded from a file, so
    -- it has no file name to be listed under and is '' in the list.  This is
    -- what the pulldown shows in its place, so the row reads as a font rather
    -- than as a gap.
    own_name = 'ProggyClean',
    atlas = { },                   -- name -> baked font, or false if it failed
};
local COL_ICON_OFF = 0x40FFFFFF;  -- 25% opacity, i.e. 75% transparent

-- Warp type -> the toggle that lists it, so dimming a toggle drops those rows
-- from the popup.  A type no toggle names never shows.
local WARP_ICON = T{ home = 'Crystal.png', guide = 'Guide.png', unity = 'Unity.png',
                     abyssea = 'Abyssea.png', conflux = 'Conflux.png',
                     runic = 'Runic.png' };

-- The Instant Warp scroll, drawn on the toggles' line after them.  Not a layer:
-- it warps out of the bag rather than from an NPC, so it filters nothing and is
-- lit only while a scroll is carried.
local WARP_ITEM_ICON = 'Warp.png';
local WARP_ITEM_ID   = 4181;
local WARP_ITEM_CMD  = '/item "Instant Warp" <me>';
-- Inventory container 0 - the bag, which is what /item reads from.  Its slot
-- count is read off the container rather than fixed here, since a bag can be
-- smaller than the eighty slots it tops out at.  Slot 0 is the gil slot rather
-- than an item, so the walk starts at 1.
local BAG = 0;

-- The Warp Ring, drawn after the scroll.  Unlike the scroll it has to be worn
-- before it can be used, so the icon walks the player through that: it looks
-- for a ring held anywhere the client will equip out of - the bag and the eight
-- Mog Wardrobes, which is the mog house storage a ring can actually be worn
-- from - then equips it to ring1 and only then uses it.
local RING_ITEM_ICON  = 'warp_ring.png';
local RING_ITEM_ID    = 28540;
local RING_ITEM_NAME  = 'Warp Ring';
local RING_ITEM_CMD   = '/item "Warp Ring" <me>';
local RING_SLOT       = 13;  -- equipment slot index of ring1
-- How long the icon stays dead after an equip is asked for, in seconds: the
-- ring lands on the finger a moment after the command goes out, and a second
-- press in that gap would only ask for the same equip again.
local RING_EQUIP_WAIT = 9;
-- Containers a ring can be equipped out of: the bag plus Mog Wardrobe 1-8.
local RING_BAGS = T{ 0, 8, 10, 11, 12, 13, 14, 15, 16 };
-- Ashita's container id -> the number the /equip command names it by.
local RING_BAG_NUM = { [0] = 0, [8] = 1, [10] = 2, [11] = 3, [12] = 4,
                       [13] = 5, [14] = 6, [15] = 7, [16] = 8 };

-- Warp popup: a header row and one row per destination, hung off the zone
-- point that opened it.  Its colours are lib/vana.lua's palette: a row reads
-- text when it travels now, dim when this NPC cannot send it, and rose when
-- the destination was never registered -- held apart from the dim, since
-- walking to the right NPC fixes the one and not the other.  Text only: the
-- icon still says which kind of NPC the row travels from.
local POPUP_PAD      = 8;   -- screen pixels of margin on either side of the panel
local POPUP_ROW      = 24;  -- row pitch, screen pixels
local POPUP_ICON     = 24;  -- the box a type icon is fitted into
local POPUP_GAP      = 6;   -- screen pixels between the marker and the panel
-- What a rose row says when the cursor stops on it.
local LOCK_TIP = T{
    home  = 'Not registered - interact with this Home Point once to unlock it',
    guide = 'Not registered - interact with this Survival Guide once to unlock it',
    runic = 'Assault orders held - the Runic Portal only offers their staging point; talk to it to go',
};

-- Multisend, in the viewport's bottom-right corner.  While it is lit every
-- command the map sends goes out through Thorny's Multisend instead of straight
-- to the client, so all the logged-in characters take the warp together.  Off
-- by default: it is the surprising thing to do, so it has to be asked for.
local MSS_ICON    = 'multicast.png';
local MSS_PREFIX  = '/mss ';
local COL_MSS_ON  = 0x80FFFFFF;  -- 50% opacity: it sits over the map
local COL_MSS_OFF = 0x40FFFFFF;  -- half that again, i.e. dimmed off

-- Favorites, in the viewport's bottom-left corner, mirroring Multisend.  The
-- heart opens a panel of warp rows saved out of the zone popups, in the order
-- they were put in and dragged to; clicking one sends its warp the same way
-- the popup row it came from does.
local FAV_ICON     = 'heart.png';
local FAV_EMPTY    = 'Right-click a warp to add it here';
-- What stands in its place while the list is narrowed to the NPC in reach and
-- nothing saved can be sent from it: the list is not empty, this warp's share
-- of it is, and the instructions would read as though nothing were saved.
local FAV_NONE     = 'No favorites for this warp';

-- The favorites widget: the same saved list, drawn as a small window of its own
-- and driven from the gamepad.  It comes up only where it can be used -- stood
-- at a Home Point, Survival Guide, Unity Concord, Abyssea teleporter,
-- Whitegate's Runic Portal or Cavernous Maw -- because it swallows the buttons it reads, and the D-pad belongs to the
-- game's own menus everywhere else.  On by default, and turned off from the
-- '/um config' panel: the buttons it takes are ones the client has nothing to
-- do with while a warp menu is up.  Which buttons those are, and which the map
-- itself reads, is gpn.GP in lib/gpnav.lua, next to the dispatch that answers
-- with them.

-- The map data lives in lib/points.lua under the addon: the overview groups, in
-- draw order so later groups land on top of earlier ones where they overlap,
-- and the zone points placed with /um edit.  Editing writes the file back out.
local POINTS_FILE = ('%s/lib/points.lua'):fmt(addon.path);

-- Warp destinations keyed by a point's label, in lib/warps.lua under the addon.
-- An overlay on the map rather than map data, so it is loaded softly.
local WARPS_FILE = ('%s/lib/warps.lua'):fmt(addon.path);
local WARPS      = T{};

-- One flat list for drawing, each entry tagged with its group name, plus the
-- set of overview group names, so a point knows which detail tier it belongs to
-- whether it came from a group block, the points list, or the editor.
local ICON_GROUPS = T{};
local ICONS       = T{};
local OVERVIEW    = T{};

-- What the map remembers between sessions.  Ashita keeps a settings file per
-- character, under config/addons/UberMap, so two characters can carry their own
-- layers.  Everything else the map needs is read from the world each time it
-- opens, and lives in ui below.
local default_settings = T{
    mss    = false,  -- send through Multisend
    toggle = T{ },   -- toggle file name -> true when dimmed off
    -- The three colour pickers, as the { r, g, b, a } floats ImGui edits in
    -- place.  Their defaults are the packed constants above, unpacked: a file
    -- that has never been near a picker draws exactly what it always did.
    col_text    = T{ 0.0, 0.0, 0.0, 1.0 },   -- map text
    col_outline = T{ 1.0, 1.0, 1.0, 0.5 },   -- the outline behind it
    col_bg      = T{ 0.0, 0.0, 0.0, 0.0 },   -- the plate behind the text, off
    -- Saved warp rows, in the order they are listed in.  Empty here and seeded
    -- in fill_defaults instead: settings.load merges these defaults into the
    -- saved file key by key and recurses into tables, array indices included,
    -- so rows sitting here would grow back into any list they had been deleted
    -- from -- and it saves the merged file straight back to disk, so they would
    -- stay.  See the seed in fill_defaults for the marker that tells a new file
    -- from an emptied one.
    favs   = T{ },
    -- Set the first time a character's file is filled in, and never read for
    -- anything else.  Only a flag written into the file can say whether an
    -- empty favorites list is one that has never been used or one the player
    -- emptied on purpose; both look the same on disk.
    seeded = false,
    -- The same, for the Runic Portal rows alone: they came after 'seeded', so
    -- a file that already has it gets them once under this marker instead.
    seeded_rp = false,
    widget = true,   -- the gamepad favorites widget is on
    -- A Cancel row at the top of the favorites, where the selection starts.
    -- The current zone's homepoints, when there are any, are listed above it.
    -- Off by default.  For the player who walks up to a warp NPC and presses A
    -- out of habit: with it on, that press shuts the widget instead of warping.
    fw_cancel = false,
    -- Two or more favorites in one zone listed on the widget as a single row
    -- named for the zone, which opens them out in a panel beside it.  Off by
    -- default, so the widget lists what it always did until asked not to.
    fw_group  = false,
    -- The EXP Guide errand.  On by default, the way the widget is: it acts only
    -- on the walk past a guide and can be watched happening.  A toggle all the
    -- same, because it sends a packet and a keystroke with no click behind it.
    guide  = true,
    -- What the map's text is drawn at, in screen pixels.  Zero means the size
    -- ImGui's own font already comes out at, which is what the box shows until
    -- it is touched: a settings file that has never been near it draws exactly
    -- what the map always did, on whatever font Ashita is configured with.
    font_px = FONT_PX.own,
    -- The face it is drawn in, named the way FONT_PX.list names them.  Empty is
    -- ImGui's own font, which is what the map always drew with.
    font    = '',
    -- That face's bold cut, or the face drawn twice a pixel apart where it has
    -- none.  Off by default: regular is what the map always drew with.
    bold    = false,
    -- What the map's art is drawn at, as whole percents of the sizes the addon
    -- has always used: 100 is what it drew before these boxes existed, and what
    -- a settings file that has never been near them carries.  Separate knobs
    -- because the things they size are read at different distances.
    scale_point   = 100,  -- zone point markers, i.e. every icon carrying a size
    scale_nation  = 100,  -- the nation art, which carries none
    scale_tool    = 100,  -- toolbar row height, search box included
    scale_searchw = 100,  -- search box width
    -- The search box takes the keyboard the moment the map opens.  Off by
    -- default: the box swallows every key while it holds focus, movement
    -- included, so it is only worth opening the map into if you came to look
    -- something up.
    focus  = false,
    -- Uberwarp narrates every step of a warp it runs into the log, errors
    -- included.  The map is what asked for the warp, so the running commentary
    -- is noise by the time it arrives; the config panel's Hide Uberwarp Chat
    -- box turns it back on when a warp is misbehaving and the reason matters.
    quiet  = true,
    -- Whether walking up to a warp NPC -- Home Point, Survival Guide, Unity
    -- Concord, Abyssea teleporter or Whitegate's Runic Portal -- puts the map
    -- on screen by itself.  On
    -- by default: that is what the map has always done, and the reason it
    -- exists.  Off leaves '/um' and Y at the favorites widget as the ways in.
    autoopen = true,
    -- Zone maps drawn at the size their art ships at.  Off loads each one at
    -- half that, which is a quarter of the memory and a lighter decode, for a
    -- machine that hitches on the full ones.  Nothing on disk changes either
    -- way: the scaling is done as the texture is created, so the player picks
    -- and the art is shipped as its makers published it.
    zone_full = true,
    -- Each zone's mob levels on a line under its name on the world map, e.g.
    -- 'Lv 16-24'.  On by default: picking where to level is half of what the
    -- map is for.  Off gives back a map that looks the way it always did.
    levels    = true,
    -- That line tinted from the player's own level the way /check tints a
    -- mob, Too Weak grey through Incredibly Tough red.  Off by default, so the
    -- line wears the map's own text colours until asked not to.
    level_con = false,
    -- A small point on a zone map for every vendor, coloured by what it
    -- sells.  On by default: where to buy things is the next thing a town map
    -- is for.  Off leaves the zone map to its warps; a search for an item
    -- still puts its sellers' points up, since that is what was asked for.
    vendors   = true,
};
-- Loaded from a copy of the defaults, because the library hands its own default
-- table back for a key the file has no entry for: without the copy the first
-- dimmed toggle would edit the table above.  cfg is then written through
-- directly, and settings.save() called as each change is made rather than at
-- unload, so nothing is lost if the game goes down first.
local cfg = settings.load(default_settings:copy(true));

--[[
* Packs a picker's { r, g, b, a } floats into the ABGR word the draw list takes,
* fading the alpha by 'fade' when given.
--]]
local function pack_col(c, fade)
    local function q(v)
        return math.floor(math.min(math.max(v, 0), 1) * 255 + 0.5);
    end
    return q(c[4] * (fade or 1)) * 0x1000000
         + q(c[3]) * 0x10000 + q(c[2]) * 0x100 + q(c[1]);
end

--[[
* Re-packs the six words the map draws text and plates with from the three
* pickers.  Called once at load and once on the frame a picker moves, rather
* than per string per frame: the colours only move when a picker does.
--]]
local function repack_cols()
    COL_TEXT      = pack_col(cfg.col_text);
    COL_TEXT_DIM  = pack_col(cfg.col_text, DIM_ALPHA);
    COL_STAMP     = pack_col(cfg.col_outline);
    COL_STAMP_DIM = pack_col(cfg.col_outline, DIM_ALPHA);
    COL_BG        = pack_col(cfg.col_bg);
    COL_BG_DIM    = pack_col(cfg.col_bg, DIM_ALPHA);
end

--[[
* Bakes every face the pulldown lists into ImGui's font atlas.
*
* Called once, from the load event, and never again: the atlas is shared with
* every other addon, and adding to it from d3d_present mutates it while draw
* lists are pending render, which is an access violation rather than a slow
* frame.  Baking the whole list up front is what lets the pulldown switch faces
* mid-frame without ever touching the atlas again.
*
* A face that will not load -- a Windows without that file -- is remembered as
* false and simply never applies, leaving the map on ImGui's own font.
--]]
function FONT_PX.bake_all()
    local function bake_file(file)
        local ok, font = pcall(imgui.AddFontFromFileTTF,
                               FONT_PX.dir .. file, FONT_PX.bake);
        if (ok and font) then
            return font;
        end
        return nil;
    end
    for _, name in ipairs(FONT_PX.list) do
        if (name ~= '') then
            FONT_PX.atlas[name] = bake_file(name:lower() .. '.ttf') or false;
            local bold = FONT_PX.bold_file[name];
            FONT_PX.bold[name] = bold and bake_file(bold) or false;
        end
    end
end

--[[
* The baked face the map draws with, or nil for ImGui's own -- which covers the
* default, a name whose file would not load, and a frame before bake_all has
* run.  The bold cut while the Bold switch is on and the face has one.
--]]
function FONT_PX.face()
    if (cfg.bold and FONT_PX.bold[cfg.font]) then
        return FONT_PX.bold[cfg.font];
    end
    return FONT_PX.atlas[cfg.font] or nil;
end

--[[
* Bold asked for on a face with no bold cut to draw it in: ImGui's own, or one
* whose bold file would not load.  The text then goes down twice, a pixel apart.
--]]
function FONT_PX.fake_bold()
    return cfg.bold and not FONT_PX.bold[cfg.font];
end

-- A settings file written before a key existed is handed back as it was saved,
-- without the new default filled in, so a character who used the map before
-- favorites would otherwise index a nil table.
local function fill_defaults()
    cfg.toggle = cfg.toggle or T{};
    cfg.favs   = cfg.favs   or T{};
    -- A row per kind of warp NPC to start with, then every conflux, so the
    -- widget has something to show at the first one a new character walks up
    -- to.  Seeded here rather than from default_settings, which merge would
    -- push back into a list they had been deleted from on every load; done once
    -- and remembered, so deleting them sticks.  Saved on the spot, because the
    -- merge's own save has already been and gone by the time this runs and
    -- nothing else here is guaranteed to write the file again.
    if (cfg.seeded ~= true) then
        cfg.seeded = true;
        if (#cfg.favs == 0) then
            -- Plain tables, the shape fav_toggle writes: a saved row is what
            -- these have to look like once they are on the list.
            local seeds = {
                { key = 'Rolanberry Fields',   type = 'unity',   label = 'Unity Concord' },
                { key = "Ru'Lude Gardens",     type = 'guide',   label = 'Survival Guide' },
                { key = 'Lower Jeuno',         type = 'home',    label = 'Home Point #2 (M)' },
                { key = 'Konschtat Highlands', type = 'abyssea', label = 'Abyssea - Konschtat' },
                { key = 'La Theine Plateau',   type = 'abyssea', label = 'Abyssea - La Theine' },
                { key = 'Tahrongi Canyon',     type = 'abyssea', label = 'Abyssea - Tahrongi' },
            };
            -- All eight confluxes of all three areas, in the order the popups
            -- list them.  Written out here rather than read off WARPS: this
            -- runs once at the top of the file, before load_warps has been near
            -- lib/warps.lua, so there would be nothing to read.
            --
            -- The two halves of a pair name different zones on purpose.  The
            -- string is the Vana'diel marker the rows hang off, which is where
            -- the Cavernous Maw stands; the number is the Abyssea area on the
            -- far side of it, which is where the confluxes stand and so what
            -- GetMemberZone reads while one is in reach.  Konschtat Highlands
            -- is zone 108 and Abyssea - Konschtat is 15: it is the second of
            -- those that belongs here.  test_favs.lua checks the pairs against
            -- the real rows.
            for _, z in ipairs({ { 'Konschtat Highlands', 15  },  -- Abyssea - Konschtat
                                 { 'La Theine Plateau',   132 },  -- Abyssea - La Theine
                                 { 'Tahrongi Canyon',     45  } }) do  -- Abyssea - Tahrongi
                for n = 1, 8 do
                    seeds[#seeds + 1] = { key = z[1], type = 'conflux',
                                          label = ('Conflux #%d'):fmt(n),
                                          zid = z[2] };
                end
            end
            for _, f in ipairs(seeds) do
                table.insert(cfg.favs, f);
            end
        end
        settings.save();
    end
    -- All six Runic Portal destinations, the Whitegate portal's whole menu.
    -- A marker of their own, so a character seeded before they existed gets
    -- them too -- once, like the rest, so deleting them sticks.  Whatever the
    -- list already holds is left alone and not doubled.
    if (cfg.seeded_rp ~= true) then
        cfg.seeded_rp = true;
        for _, f in ipairs({
            { key = 'Caedarva Mire',           type = 'runic', label = 'Azouph Isle Staging Point',  zone = 'Azouph Isle' },
            { key = 'Caedarva Mire',           type = 'runic', label = 'Dvucca Isle Staging Point',  zone = 'Dvucca Isle' },
            { key = 'Bhaflau Thickets',        type = 'runic', label = 'Mamool Ja Staging Point',    zone = 'Mamool Ja' },
            { key = 'Mount Zhayolm',           type = 'runic', label = 'Halvung Staging Point',      zone = 'Halvung' },
            { key = 'Arrapago Reef',           type = 'runic', label = 'Ilrusi Atoll Staging Point', zone = 'Ilrusi Atoll' },
            { key = 'Alzadaal Undersea Ruins', type = 'runic', label = 'Nyzul Isle Staging Point',   zone = 'Nyzul Isle' },
        }) do
            local have = false;
            for _, g in ipairs(cfg.favs) do
                have = have or (g.key == f.key and g.type == f.type and g.label == f.label);
            end
            if (not have) then
                table.insert(cfg.favs, f);
            end
        end
        settings.save();
    end
    -- A settings file written before the pickers existed carries no colours,
    -- and a picker handed a nil table would index it on the first frame.  The
    -- shape is checked rather than only the nil, for the same reason cfg.font is
    -- checked against the list below: the file is hand-editable, and a row of
    -- three floats would throw out of pack_col during login, from inside the
    -- settings callback.  Copied rather than shared, so editing one does not
    -- write the defaults above.
    local function fill_col(name)
        local c = cfg[name];
        if (type(c) == 'table' and type(c[1]) == 'number'
            and type(c[2]) == 'number' and type(c[3]) == 'number'
            and type(c[4]) == 'number') then
            return c;
        end
        return default_settings[name]:copy(true);
    end
    cfg.col_text    = fill_col('col_text');
    cfg.col_outline = fill_col('col_outline');
    cfg.col_bg      = fill_col('col_bg');
    -- Zero passes through the clamp untouched: it is the stand-in for ImGui's
    -- own size, which is not known until there is a frame to ask.
    cfg.font_px = (cfg.font_px == nil or cfg.font_px == FONT_PX.own)
        and FONT_PX.own
        or math.min(math.max(cfg.font_px, FONT_PX.min), FONT_PX.max);
    -- Checked against the list rather than taken as written: the name goes on
    -- the end of a Windows font path, and a hand-edited settings file is the
    -- one place a name the pulldown could never produce can come from.
    if (not FONT_PX.list:contains(cfg.font or '')) then
        cfg.font = '';
    end
    -- Clamped rather than trusted: the boxes take a typed number and the file
    -- is hand-editable.  A zero is a marker with no pixels in it; a missing key
    -- multiplies out to a nil size on the first frame.
    for _, row in ipairs(SCALE.rows) do
        cfg[row[1]] = math.min(math.max(math.floor(tonumber(cfg[row[1]]) or 100),
                                        SCALE.min), SCALE.max);
    end
    repack_cols();
    -- A settings file written before the errand existed has no entry for it,
    -- and a nil there is not the same as off: the default is on.  Written back
    -- as a real boolean so the next save records the answer either way.
    if (cfg.guide == nil) then
        cfg.guide = true;
    end
    if (cfg.quiet == nil) then
        cfg.quiet = false;
    end
    -- Same as the errand above: a file written before the toggle existed has no
    -- entry, and nil there is not off -- opening on the NPC is the default.
    if (cfg.autoopen == nil) then
        cfg.autoopen = true;
    end
    -- Bold is off by default, so a file from before the switch reads right as
    -- it is; written back as a real boolean all the same.
    cfg.bold = cfg.bold == true;
    -- The map used to write the Campaign zones '(S)' and rewrite them to '[S]'
    -- on the way out; it names them '[S]' throughout now.  A favorite saved
    -- under the old name still travels, but nothing else about it looks up any
    -- more, so it is renamed in place the first time it is read back.
    for _, f in ipairs(cfg.favs) do
        f.key  = f.key  and (f.key:gsub('%(S%)$', '[S]'))  or f.key;
        f.zone = f.zone and (f.zone:gsub('%(S%)$', '[S]')) or f.zone;
    end
end
fill_defaults();

local ui = T{
    is_open     = { false, },
    time        = 'present',  -- which map of TIMES is on screen
    texture     = nil,
    tex_time    = nil,       -- time ui.texture was loaded for
    next_time   = nil,       -- time the switch was clicked for, applied at frame end
    load_failed = nil,       -- time whose image failed to load
    zoom        = nil,  -- nil until the first frame gives us a viewport size
    pan_x       = 0,
    pan_y       = 0,
    search      = { '', },   -- search box text, boxed the way ImGui wants it
    search_at   = '',        -- search text the view was last framed for
    focus_next  = false,     -- hand the search box the keyboard on the next frame
    search_blur = false,     -- take it back off the search box on the next frame
    hot         = false,     -- cursor was over a widget, not the map
    config      = false,     -- the config panel is on screen
    cfg_rect    = nil,       -- and where, this frame: { x, y, w, h }
    cfg_dirty   = false,     -- a picker on the config strip has been moved
    cfg_typing  = false,     -- a slider's typed number held the keyboard on the last frame
    dragging    = false,
    drag_x      = 0,
    drag_y      = 0,
    press       = nil,       -- marker the left button went down on
    near_kind   = false,     -- warp type last seen in reach; false until checked
    -- The zone the player was last polled in, as the game's own id.  Read for
    -- the conflux rows, which all carry the same NPC name and travel only
    -- inside one Abyssea area, so being stood at one says nothing about which
    -- eight are in reach; 0 is no zone, which no row's 'zid' is.
    near_zid    = 0,
    orders      = false,     -- assault orders held as of last poll: no Runic Portal
    -- unlocks.UNITY_KEYS id -> carried, as of last poll.  An id not in it yet
    -- gates nothing, so the Unity rows stay open until the player is read.
    keys        = {},
    -- The EXP Guide errand's whole state, shaped and stepped by lib/guide.lua.
    -- Kept out here rather than inside that file so the map can read
    -- errand.has_warp for the Instant Warp icon it draws.
    errand      = guide.state(),
    masks       = nil,       -- teleport mask block off the last 0x63 type 6
    ring        = 'none',    -- Warp Ring step: none, equip or use, as of last poll
    ring_bag    = nil,       -- /equip container number the ring was found in
    -- os.clock() an equip was asked for, for the wait.  Starts a whole wait in
    -- the past rather than at 0, since os.clock() reads the process's own time
    -- and would otherwise sit inside the wait for the first seconds of a run.
    ring_at     = -RING_EQUIP_WAIT,
    near_at     = 0,         -- os.clock() of that check
    sent_at     = 0,         -- os.clock() the map last sent a command
    pending     = nil,       -- command held back until the NPC's menu closes
    pend_at     = 0,         -- os.clock() it started waiting, for the give-up
    esc_at      = 0,         -- os.clock() of the last Escape press
    esc_frames  = 0,         -- frames left before that press is released
    open_x      = nil,       -- where the player stood when the map went up;
    open_z      = nil,       -- nil until the first frame after opening reads it
    warp        = nil,       -- zone point whose warp popup is open
    warp_hot    = false,     -- cursor was inside that popup last frame
    -- The same for the right-click menu, which is drawn after everything it
    -- can land on: whatever is underneath reads this a frame late to know the
    -- cursor is really on the menu rather than on itself.
    ctx_hot     = false,
    -- The popup's top-left, stashed by the draw that worked it out, so a Y
    -- press can hang the favorites menu off the lit row without repeating the
    -- clamping that decided where the panel went.
    warp_px     = 0,
    warp_py     = 0,
    warp_pitch  = POPUP_ROW, -- row pitch the last draw used, so Y hangs the menu off the lit row
    favs_open   = false,     -- favorites panel is up
    -- The gamepad widget.  fw_on is what the xinput handler reads to decide
    -- whether a button is its to take, and is written by the draw each frame,
    -- so the buttons are taken exactly while the list they drive is on screen.
    fw_on       = false,
    fw_shown    = false,     -- it was up last frame, i.e. this is not its first
    fw_sel      = 1,         -- the row the D-pad has landed on, 1-based
    -- Where the favorites start, and how many homepoint rows sit above them.
    -- The highlight starts on that row, so Up walks the zone and Down walks
    -- the favorites.  fw_at_zone is the count last drawn: a zone line that
    -- changes it puts the highlight back on the seam, not onto a new row.
    fw_home     = 1,
    fw_zone_n   = 0,
    fw_at_zone  = nil,
    fw_hide     = false,     -- B put it away until the player walks off the NPC
    -- The two widget checkboxes as of the last frame the widget was drawn.
    -- A change reshapes the list under fw_sel, which is only a row number, so
    -- the highlight is reset rather than shifted onto a different zone.
    fw_opt_cancel = nil,
    fw_opt_group  = nil,
    -- The zone whose grouped favorites are opened out beside the widget, as
    -- the key the rows share, or nil while no group is open; and the row of
    -- that panel the D-pad has landed on.  While a group is open, up, down and
    -- A walk and send its rows, and B shuts it back onto the zone's row.
    fw_grp      = nil,
    fw_sub      = 1,
    -- The widget's right-click menu was up last frame.  Read the same way as
    -- ctx_hot: the popup is submitted after the list it hangs off, so the rows
    -- underneath learn it is there a frame late.
    fw_ctx      = false,
    -- The widget has the arrow keys.  Asked for with F while it is up and given
    -- back with Escape, because unlike the pad's D-pad the arrows are the
    -- player's own movement keys: swallowing them the moment a warp NPC came
    -- into reach would take walking away with them.
    fw_key      = false,
    pad_held    = {},        -- buttons whose press was taken, by index
    -- The same for the keyboard, by DirectInput scan code.  It is what keeps a
    -- key held down out of the game for as long as it is held: the buffered
    -- event says a key went down, but the camera and the movement are read off
    -- the immediate state buffer every frame after that.
    kb_held     = {},
    -- Gamepad map navigation.  The selection is the icon itself rather than a
    -- slot in a list, because the list it walks is built fresh out of whatever
    -- is on screen at each press; gp_from is the overview marker A zoomed in
    -- from, so B can put the view back with that one lit.  Both are nil until
    -- the map works out where the selection starts, which it only does while
    -- gp_active: the pad is what is working the map, rather than merely being
    -- plugged in behind a hand that is on the mouse.  A press the map or the
    -- widget takes sets it, cursor movement over either clears it, and it
    -- outlives the map closing -- a pad that was driving one still is when the
    -- next opens.  Off until then, so a player who never touches one is never
    -- shown a highlight arguing with their cursor.
    gp_icon     = nil,
    gp_from     = nil,
    gp_active   = false,
    -- Where the cursor was on the frame before, and whether it has moved since,
    -- worked out once a frame so the map and the widget read the same answer
    -- whichever of them draws first.
    ptr_x       = nil,
    ptr_y       = nil,
    ptr_moved   = false,
    -- The search box held the caret on the last frame.  The arrows, Enter and
    -- Escape are that box's own editing keys while it does, and ImGui is given
    -- them whether or not the client is blocked from them, so the key handler
    -- has to keep its hands off.  Written by the draw and cleared at the head
    -- of the frame, the same way cfg_typing is.
    kb_typing   = false,
    gp_row      = nil,       -- the warp list row lit, 1-based, nil for none
    gp_act      = nil,       -- the press waiting for a frame to act on it
    gp_ready    = false,     -- the map drew last frame, so a press is acted on
    -- The favorite being dragged, as { i, live, moved } of the row that was
    -- pressed: i follows the cursor as the list reorders under it, live is
    -- whether it can travel, and moved tells a reorder from a plain click.
    fav_drag    = nil,
    -- The right-click menu, as { x, y, key, row } of the warp row it was opened
    -- on, or nil while it is shut.  The row is carried rather than looked up
    -- again, since the panel it came from may be gone by the time it is picked.
    ctx         = nil,
    focus       = nil,       -- group name to keep lit; everything else dims
    edit        = false,     -- point editor on
    sel         = nil,       -- the user point being edited
    moving      = false,     -- ctrl-drag in progress
    dirty       = false,     -- an edit is waiting to be written to lib/points.lua
    edit_name   = { '', },
    edit_group  = { '', },
    font_px     = { 0, },    -- the Size slider, which edits cfg.font_px
    -- The scale sliders, keyed by the cfg key each edits, as one-element
    -- tables.
    -- Filled from SCALE.rows below rather than written out.
    scale       = T{ },
    -- What imgui.SetWindowFontScale is handed to draw the map's text at
    -- cfg.font_px, resolved once at the top of a frame rather than per label.
    font_scale  = 1.0,
    -- The zone map on screen, or nil while it is the world map.  Shaped and
    -- stepped by the ZONES functions above draw_map, which say what is in it.
    -- There is no level kept beside it, the same way there is none for the
    -- gamepad's tiers: being in a zone is this being set.
    zone        = nil,
};
ui.font_px[1] = cfg.font_px;
for _, row in ipairs(SCALE.rows) do
    ui.scale[row[1]] = { cfg[row[1]], };
end
-- The search box, the config panel and the favorites widget. Kept on ui rather
-- than as its own local: this chunk is at Lua's local ceiling.
ui.style = require('lib.vana');

--[[
* The screen pixels an icon is drawn at, through whichever marker scale owns it.
* Points and nations are told apart by ic.size, the way lib/points.lua has always
* split them: zone points carry 'size = POINT_SIZE', city icons carry none.
--]]
function SCALE.px(ic)
    return ic.size and (ic.size * cfg.scale_point / 100)
                    or (ICON_SIZE * cfg.scale_nation / 100);
end

-- Logging in, or switching characters, hands back that character's own file.
settings.register('settings', 'settings_update', function (s)
    cfg = s;
    fill_defaults();
    ui.font_px[1] = cfg.font_px;
    -- Mutated rather than replaced: ImGui edits the tables ui.scale already
    -- holds, so a fresh one here would leave the panel writing into an orphan.
    for _, row in ipairs(SCALE.rows) do
        ui.scale[row[1]][1] = cfg[row[1]];
    end
end);

local function map_size()
    local m = TIMES[ui.time];
    return m.w, m.h;
end

--[[
* Tooltip for the item just submitted.  Vetoed by a warp popup or the
* right-click menu lying over that item for the same reason its press is: the
* row is submitted before either, so ImGui hands it the hover of a cursor that
* is really over the thing on top.
--]]
local function item_tip(text)
    -- And vetoed by the pad or the keys driving, for the same reason the
    -- cursor's hover art is: a tooltip standing under a cursor nobody is
    -- holding is the mouse answering for a press it is not going to get.
    if (ui.gp_active) then
        return;
    end
    if (imgui.IsItemHovered() and not ui.warp_hot and not ui.ctx_hot) then
        ui.style.tooltip(text);
    end
end

--[[
* True while the player is in an event: talking to an NPC, or watching a scene.
* Uberwarp holds its own conversation with the NPC, so a warp asked for from
* inside one collides with the menu already up and does nothing.
--]]
local function in_event()
    local ent = AshitaCore:GetMemoryManager():GetEntity();
    if (ent == nil) then
        return false;
    end
    local index = AshitaCore:GetMemoryManager():GetParty():GetMemberTargetIndex(0);
    return ent:GetStatusServer(index) == STATUS_EVENT;
end

--[[
* True while FFXI is the window the OS is sending keys to.
*
* keybd_event is process-global and window-agnostic: it goes wherever the focus
* is, not to the game.  So an Escape sent while the player has alt-tabbed away
* lands in their browser instead - closing a dialog, cancelling a form, leaving
* a fullscreen video.  Every press the map itself sends follows a click on the
* map and so cannot happen alt-tabbed, but the guide errand presses with no
* click behind it at all, on a walk the player may well be watching from
* another window.
*
* Fails open: a build where these two cannot be read behaves as it always did
* rather than losing Escape entirely.
--]]
local function game_focused()
    local ok, same = pcall(function ()
        local fg   = ffi.cast('uintptr_t', AshitaCore:GetForegroundWindow());
        local game = ffi.cast('uintptr_t',
                              AshitaCore:GetProperties():GetFinalFantasyHwnd());
        return tonumber(fg) == tonumber(game);
    end);
    return (not ok) or same;
end

--[[
* Press Escape, to be released ESCAPE_HOLD frames later.  Refuses to start a
* second press while one is still held: a repeat would keep resetting the frame
* count, the release would never fire, and Escape would be left down for the
* whole system.  Refuses while the game is not the focused window for the same
* reason it refuses a double press: the key would land somewhere it was never
* meant for.
--]]
local function press_escape(now)
    if (user32 == nil or ui.esc_frames > 0 or not game_focused()) then
        return;
    end
    user32.keybd_event(VK_ESCAPE, ESCAPE_SCAN, 0, 0);
    ui.esc_frames = ESCAPE_HOLD;
    ui.esc_at     = now;
end

--[[
* Let Escape back up.  Safe to call when nothing is held, so a caller that is
* only making sure the key is not down does not have to check first.
--]]
local function release_escape()
    if (user32 == nil or ui.esc_frames == 0) then
        return;
    end
    user32.keybd_event(VK_ESCAPE, ESCAPE_SCAN, KEYEVENTF_KEYUP, 0);
    ui.esc_frames = 0;
end

--[[
* Hand a command to the game.  Multisend is one gate here rather than a prefix
* remembered at each call site.
--]]
local function queue_cmd(cmd)
    AshitaCore:GetChatManager():QueueCommand(-1, cfg.mss and (MSS_PREFIX .. cmd) or cmd);
    -- sent_at holds off the NPC event the command triggers, which would
    -- otherwise open the map straight back up on top of what was asked for.
    ui.sent_at = os.clock();
end

--[[
* Every command the map sends goes out here.  A command asked for from inside an
* NPC's menu is held until Escape has closed it, since Uberwarp starts its own
* conversation and cannot while one is already up.  Without user32 there is no
* way to press Escape, so the command goes out as it always did and the player
* closes the menu themselves.
--]]
local function send_cmd(cmd)
    if (user32 ~= nil and in_event()) then
        ui.pending = cmd;
        ui.pend_at = os.clock();
        ui.sent_at = ui.pend_at;
        press_escape(ui.pend_at);
    else
        queue_cmd(cmd);
    end
    -- Sending is what the map was opened for, so it goes away whole: window and
    -- warp popup together.
    ui.is_open[1] = false;
    ui.warp       = nil;
    ui.ctx        = nil;
end

--[[
* A warp row shows while the toggle its type names is still lit.  A type no
* toggle names never shows.
--]]
local function warp_lit(w)
    local file = WARP_ICON[w.type];
    return file ~= nil and not cfg.toggle[file];
end

-- True while a toggle that lists warp rows is dimmed, i.e. the map has been
-- narrowed to some of the kinds rather than showing all of them.
local function warps_filtered()
    for _, file in pairs(WARP_ICON) do
        if (cfg.toggle[file]) then
            return true;
        end
    end
    return false;
end

-- True when the zone still has a row left after the toggles, i.e. its marker
-- has something to open.  Deliberately allocation free: this runs per marker
-- per frame, unlike warp_rows below.
local function warps_lit(label)
    for _, w in ipairs(WARPS[label] or {}) do
        if (warp_lit(w)) then
            return true;
        end
    end
    return false;
end

--[[
* The warp type an NPC's name begins, or nil when it begins none -- or when
* WARP_NPC limits it to zones and zid, the player's own, is not one of them.
--]]
local function warp_npc_type(name, zid)
    for _, v in ipairs(WARP_NPC) do
        if (name:match(v[1])) then
            return (v[3] == nil or v[3][zid]) and v[2] or nil;
        end
    end
    return nil;
end

--[[
* The warp type of the nearest such NPC within WARP_NPC_NEAR, or nil when none
* is in reach.  Nearest rather than first found: a zone can hold two kinds
* within the radius, and the one being stood at is the one meant.  zid is the
* zone the player is in, which is what says a maw or a Runic Portal counts.
--]]
local function near_warp_type(zid)
    local ent = AshitaCore:GetMemoryManager():GetEntity();
    if (ent == nil) then
        return nil;
    end
    local kind, near = nil, WARP_NPC_NEAR * WARP_NPC_NEAR;
    for i = NPC_FIRST, NPC_LAST do
        -- GetDistance is squared yalms, so the radius is squared to match it
        -- rather than taking a root per entity.  0x200 is the rendered bit: a
        -- slot keeps the name of whatever last held it after that despawns.
        local d = ent:GetDistance(i);
        if (d < near and bit.band(ent:GetRenderFlags0(i), 0x200) == 0x200) then
            local t = warp_npc_type(ent:GetName(i) or '', zid);
            if (t ~= nil) then
                kind, near = t, d;
            end
        end
    end
    return kind;
end

--[[
* The server id and target index of the nearest EXP Guide within WARP_NPC_NEAR,
* or nil when none is in reach.  Nearest for the same reason the warp NPCs are:
* the two guides can both be inside the radius, and the one being stood at is
* the one meant.
*
* Walks the whole array rather than stopping at NPC_LAST, since a guide is a
* spawned entity and sits above the players.  Two gates stand in front of that
* walk: the zone, checked here, and the bag, checked by lib/guide.lua before it
* calls at all.  The zone is the one that matters -- carrying a scroll is the
* state most players are in least often, so the bag gate alone left the scan
* running nearly everywhere.
--]]
local function near_exp_guide()
    local party = AshitaCore:GetMemoryManager():GetParty();
    if (party == nil or not EXP_GUIDE_ZONES[party:GetMemberZone(0)]) then
        return nil;
    end
    local ent = AshitaCore:GetMemoryManager():GetEntity();
    if (ent == nil) then
        return nil;
    end
    local id, index, near = nil, nil, WARP_NPC_NEAR * WARP_NPC_NEAR;
    for i = NPC_FIRST, ENT_LAST do
        -- Squared yalms against a squared radius, and the rendered bit, for the
        -- same reasons near_warp_type reads them that way.
        local d = ent:GetDistance(i);
        if (d < near and bit.band(ent:GetRenderFlags0(i), 0x200) == 0x200
            and (ent:GetName(i) or ''):match(EXP_GUIDE_NAME)) then
            id, index, near = ent:GetServerId(i), i, d;
        end
    end
    return id, index;
end

--[[
* Ask an NPC for whatever it hands out, which is the packet the client sends
* when its target is pressed: the entity's server id, its index, and a category
* of zero for a plain talk.  Seven dwords, the rest of them zero - no menu
* parameter and no position.
--]]
local function poke_npc(id, index)
    local p = { 0x1A, 0x07, 0, 0 };
    for i = 0, 3 do
        p[#p + 1] = bit.band(bit.rshift(id, i * 8), 0xFF);
    end
    p[#p + 1] = bit.band(index, 0xFF);
    p[#p + 1] = bit.band(bit.rshift(index, 8), 0xFF);
    -- Category, parameter and the three position floats, all left at zero.
    for _ = 1, 18 do
        p[#p + 1] = 0;
    end
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x01A, p);
end

--[[
* Narrow the map to one kind of warp, or light every kind again when given nil
* or a kind no toggle names -- a maw has no rows to narrow to.
--]]
local function filter_to(kind)
    for t, file in pairs(WARP_ICON) do
        cfg.toggle[file] = (WARP_ICON[kind] ~= nil and t ~= kind) or nil;
    end
end

--[[
* Both answers the bag holds, in one walk of it: whether an Instant Warp scroll
* is carried, and whether every slot is taken.  Walked together because they
* read the same slots, and this runs whether the map is up or not.  The scroll
* is matched by item id rather than by name: the resource name a server gives an
* item need not be the string a name lookup wants.  The count comes from the
* container rather than fixed, since a bag can be smaller than the eighty slots
* it tops out at.
*
* pcall'd whole because the inventory is not readable while zoning.  A read that
* failed is reported as carried and full - the one pair of answers that asks a
* guide for nothing - and the third return says which it was, because that same
* pair read as an arrival would start the errand pressing Escape at a talk that
* was never opened.  Zoning is when the read fails and when a stray press is
* worst, so the two have to be told apart.
--]]
local function bag_state()
    local ok, has, full = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local carried, free = false, false;
        for i = 1, inv:GetContainerCountMax(BAG) do
            local it = inv:GetContainerItem(BAG, i);
            if (it == nil or it.Id == 0) then
                free = true;
            elseif (it.Id == WARP_ITEM_ID and it.Count > 0) then
                carried = true;
            end
        end
        return carried, not free;
    end);
    if (not ok) then
        return true, true, false;
    end
    return has, full, true;
end

--[[
* The /equip container number a Warp Ring is held in, or nil when none is held
* anywhere it could be worn from.  Matched by item id for the same reason the
* scroll is, and pcall'd whole because the inventory is not readable while
* zoning.  Slot 0 of a container is not an item, so the walk starts at 1.
--]]
local function ring_bag()
    local ok, num = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        for _, c in ipairs(RING_BAGS) do
            for i = 1, inv:GetContainerCountMax(c) do
                local it = inv:GetContainerItem(c, i);
                if (it ~= nil and it.Id == RING_ITEM_ID and it.Count > 0) then
                    return RING_BAG_NUM[c];
                end
            end
        end
        return nil;
    end);
    return ok and num or nil;
end

--[[
* True while a Warp Ring is worn in ring1.  The worn item is read back out of
* the container it came from: GetEquippedItem hands over an index packing the
* container in its high byte and the slot in its low one.
--]]
local function ring_worn()
    local ok, worn = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local eq  = inv:GetEquippedItem(RING_SLOT);
        if (eq == nil or eq.Index == nil or eq.Index == 0) then
            return false;
        end
        local it = inv:GetContainerItem(math.floor(eq.Index / 256), eq.Index % 256);
        return it ~= nil and it.Id == RING_ITEM_ID;
    end);
    return ok and worn;
end

--[[
* The step the ring icon is on, from what the poll found and whether an equip
* is still landing: 'none' when none is held, 'use' when one is worn, 'equip'
* otherwise.  Only 'use' and 'equip' take a press.
--]]
local function ring_step(held, worn, waiting)
    if (not held) then
        return 'none';
    elseif (waiting) then
        return 'wait';
    end
    return worn and 'use' or 'equip';
end

--[[
* Re-read what is in reach while the map is up and narrow to it.  Only when the
* answer has changed, so a toggle clicked by hand stands until the player walks
* off the NPC or up to a different kind.  Polled rather than done per frame:
* walking in and out of range happens on a human timescale, and the read is a
* thousand-odd entity slots.
--]]
local function poll_near(now)
    if (now - ui.near_at < NEAR_POLL) then
        return;
    end
    ui.near_at = now;
    -- Read whether or not an NPC is in reach: the zone answers a different
    -- question from near_kind -- which of the eight confluxes a row means --
    -- and a walk through a zone line changes it with nothing else moving.
    local party = AshitaCore:GetMemoryManager():GetParty();
    ui.near_zid = (party ~= nil) and party:GetMemberZone(0) or 0;
    ui.ring_bag = ring_bag();
    ui.ring     = ring_step(ui.ring_bag ~= nil, ring_worn(),
                            now - ui.ring_at < RING_EQUIP_WAIT);
    local player = AshitaCore:GetMemoryManager():GetPlayer();
    -- What Color By Your Level and a bare 'lv' in the search box go by: the
    -- level the main job stands at now, a level sync or a cap included, since
    -- that is the level the mobs will be fought at.  Zero while the game has
    -- none to give, which both read as no level at all.
    ui.my_lvl = (player ~= nil) and player:GetMainJobLevel() or 0;
    ui.orders = false;
    for _, id in ipairs(unlocks.ORDERS) do
        ui.orders = ui.orders or (player ~= nil and player:HasKeyItem(id));
    end
    if (player ~= nil) then
        for _, key in pairs(unlocks.UNITY_KEYS) do
            ui.keys[key.id] = player:HasKeyItem(key.id);
        end
    end
    local kind = near_warp_type(ui.near_zid);
    if (kind ~= ui.near_kind) then
        ui.near_kind = kind;
        filter_to(kind);
        -- The list a drag was picked up out of is not the list it would be
        -- dropped into, so the row is let go where it lies rather than landing
        -- somewhere the hand never carried it.
        ui.fav_drag = nil;
    end
end

--[[
* True once the player has walked MOVE_CLOSE from the spot the map was opened
* at.  Measured against that spot rather than the last frame, so a slow walk
* adds up instead of falling under a per-frame threshold.  Position rather than
* a keypress, because the client also moves on gamepad, autorun and follow.
*
* The first call after opening only records the spot, so a map opened while
* already running does not shut on the same frame.  Zoning jumps the position
* and so closes the map, which is what walking through a zone line should do
* anyway.
--]]
local function player_moved()
    local ent = AshitaCore:GetMemoryManager():GetEntity();
    if (ent == nil) then
        return false;
    end
    local index = AshitaCore:GetMemoryManager():GetParty():GetMemberTargetIndex(0);
    local x, z  = ent:GetLocalPositionX(index), ent:GetLocalPositionZ(index);
    if (ui.open_x == nil) then
        ui.open_x, ui.open_z = x, z;
        return false;
    end
    local dx, dz = x - ui.open_x, z - ui.open_z;
    return dx * dx + dz * dz > MOVE_CLOSE * MOVE_CLOSE;
end

--[[
* True when a group marker stands for at least one zone the toggles have left
* with a warp row.  A marker no point carries the group of -- the beastmen
* strongholds, the Aht Urhgan crest -- says nothing either way, so it counts as
* lit rather than fading out on a question it cannot answer.
*
* ponytail: walks every icon per group marker.  Cheap at the thirty-odd markers
* an overview frame draws; index group -> labels at load if the point list ever
* grows an order of magnitude.
--]]
local function group_warps_lit(name)
    local any = false;
    for _, ic in ipairs(ICONS) do
        if (ic.group == name and ic.time == ui.time) then
            if (warps_lit(ic.label)) then
                return true;
            end
            any = true;
        end
    end
    return not any;
end

--[[
* Zone levels: the level bands of each zone's mobs, out of lib/levels.lua, which
* tools/levels.lua writes from the server's own mob tables.  Drawn on a line
* under a zone point's name while Zone Levels is on, taken by the search box as
* '30', 'lv 30' or '20-25', and tinted from the player's level the way /check
* tints a mob while Color By Your Level is on.  lib/zonelevel.lua holds the
* rules; this holds the data, the colours and the drawing.
*
* One table rather than a local apiece, for the reason SCALE is one: the chunk
* is at Lua's 200-local ceiling.
--]]
local LEVELS = {
    lib   = require('lib.zonelevel'),
    -- The line's size against the zone names': a step down, so the name above
    -- it is still what reads first.
    SCALE = 0.85,
    -- /check rank -> the colour its band is drawn in, ABGR, in the order
    -- zonelevel.CON runs: Too Weak grey, the three easy ranks in blues from
    -- dull to bright, Even Match white, then Tough yellow, Very Tough orange
    -- and Incredibly Tough red.
    CON   = { 0xFFA0A0A0, 0xFFB58B6E, 0xFFFF8F4A, 0xFFFFD58A,
              0xFFFFFFFF, 0xFF4AE2FF, 0xFF3C9AFF, 0xFF4A4AFF },
    -- While tinting, the 'Lv' and the comma between bands are drawn in a quiet
    -- grey, and everything on the line is stamped dark rather than in the
    -- outline picker's colour: white and yellow vanish into the default light
    -- stamp, and a light stamp is what the parchment already is.
    PLAIN = 0xFFD8D8D8,
    STAMP = 0xC0000000,
    q     = false,  -- search text the parse below was made for
};
do
    local ok, data = pcall(require, 'lib.levels');
    if (not ok or type(data) ~= 'table' or type(data.zones) ~= 'table') then
        print(chat.header(addon.name):append(chat.error(
            ('Failed to load lib/levels.lua: zone levels are off (%s)'):fmt(tostring(data)))));
        data = { zones = { } };
    end
    LEVELS.data = data;
end

--[[
* Vendors: every shop NPC, out of lib/vendors.lua, which tools/vendors.lua
* writes from the server's own shop scripts.  Each is a small point on its zone
* map, coloured by what it mostly sells, and the search box finds who sells an
* item: lib/vendor.lua holds the rules; this holds the data, the drawing and
* the list.
*
* A query only searches the items once no point on the map is named by it, the
* way spelling is only forgiven then: 'bastok' is still the Bastok zones, and
* 'poison' -- which names no zone -- is who sells Poison.  While it does, the
* zones those vendors stand in are the search's hits, and the list down the
* left names each vendor with its grid reference.
*
* One table rather than a local apiece, for the reason LEVELS is one.
--]]
local VENDORS = {
    lib  = require('lib.vendor'),
    data = nil,
    idx  = nil,     -- the search index, built at the first search
    q    = false,   -- the query 'res' answers
    res  = nil,     -- lib.vendor.search's answer for q, or nil
    hot  = nil,     -- the point under the cursor this frame: { v, x, y, r }
    focus = nil,    -- the vendor a click on the list glided in to
    sel  = nil,     -- the vendor whose panel is open: { v, zid, zone }
    press = nil,    -- the vendor a press landed on, acted on at release
    scroll = 0,     -- how far the open panel's stock is scrolled, in pixels
    drawn = 0,      -- points drawn this frame, which is what puts the legend up
    go   = nil,     -- a list row waiting on the past/present switch
    gp_i = nil,     -- the pad's row in a route's list of vendors aboard
    page = 0,       -- how far the pad's left and right scroll the panel
    shown = 0,      -- rows the list showed, and how many it left off
    MAX_PANEL_W = 0.4,  -- the list's widest, as a share of the view
};
do
    local ok, data = pcall(require, 'lib.vendors');
    if (not ok or type(data) ~= 'table' or type(data.zones) ~= 'table') then
        print(chat.header(addon.name):append(chat.error(
            ('Failed to load lib/vendors.lua: vendor points are off (%s)'):fmt(tostring(data)))));
        data = { items = { }, zones = { } };
    end
    VENDORS.data = data;
end

--[[
* The levels the search box names, as lo, hi, or nil while it holds a name.
* Parsed once per change of the text or of the player's level -- a bare 'lv'
* means the latter -- rather than per marker per frame.
--]]
function LEVELS.query(q)
    if (LEVELS.q ~= q or LEVELS.mine ~= ui.my_lvl) then
        LEVELS.q, LEVELS.mine = q, ui.my_lvl;
        LEVELS.lo, LEVELS.hi = LEVELS.lib.parse(q, ui.my_lvl);
    end
    return LEVELS.lo, LEVELS.hi;
end

--[[
* True while a label answers the search box, exactly or near enough: see
* lib/fuzzy.lua for how far out a query of a given length is allowed to be, so
* a misspelling still lands on what was meant.
*
* Spelling is only forgiven once nothing on the map answers the query as typed,
* so a query that names something real is taken at its word rather than
* dragging in everything an edit away from it.
*
* Both answers are remembered until the text in the box changes, since the
* distance is a table walk rather than a find, and the group pass below asks
* about the same labels over and over, every frame.
--]]
local search_cache = { q = nil, fuzzy = false, hits = { } };

-- The box's text folded to lower case, held for as long as the text is
-- unchanged.  search_hit runs for every marker of every frame, and folding it
-- there allocated a string per marker per frame for an answer that only ever
-- changes on a keystroke.
local search_raw, search_low = nil, '';
local function search_query()
    if (search_raw ~= ui.search[1]) then
        search_raw = ui.search[1];
        search_low = search_raw:lower();
    end
    return search_low;
end

-- Points the cache at q and answers whether spelling is being forgiven for it.
local function search_prep(q)
    -- A level is matched against the data rather than spelled, so there is
    -- nothing to forgive and nothing to scan for.
    if (LEVELS.query(q) ~= nil) then
        return false;
    end
    if (search_cache.q ~= q) then
        local fuzzy = true;
        for _, ic in ipairs(ICONS) do
            if ((ic.label or ''):lower():find(q, 1, true) ~= nil) then
                fuzzy = false;
                break;
            end
        end
        -- Nothing on the map is named this, so it may be an item: a query a
        -- vendor answers is taken at its word, so nothing is forgiven either.
        local items = fuzzy and VENDORS.query(q) or nil;
        search_cache = { q = q, fuzzy = fuzzy and items == nil, items = items, hits = { } };
    end
    return search_cache.fuzzy;
end

-- The vendor search's answer while the box holds an item, else nil.
function VENDORS.active()
    local q = search_query();
    -- A level query leaves the cache on whatever came before it.
    if (q == '' or search_prep(q) or search_cache.q ~= q) then
        return nil;
    end
    return search_cache.items;
end

local function label_hit(label, q)
    -- A level query answers for the zones whose mobs span it, and a label with
    -- no levels -- a town, an arena, a region marker -- never does.  Everything
    -- that asks a label about the search comes through here, so the region
    -- markers, the fading and the framing all follow a level the way they
    -- follow a name.
    local lo, hi = LEVELS.query(q);
    if (lo ~= nil) then
        return LEVELS.lib.hit(LEVELS.data.zones[label], lo, hi);
    end
    local fuzzy = search_prep(q);
    -- An item answers for the zones its sellers stand in.
    if (search_cache.items ~= nil) then
        return search_cache.items.lit[label] == true;
    end
    local hit = search_cache.hits[label];
    if (hit == nil) then
        hit = fz.match(q, label:lower(), fuzzy);
        search_cache.hits[label] = hit;
    end
    return hit;
end

--[[
* True while a marker answers the search box.  An empty box matches everything,
* so the map is untouched until something is typed.
*
* A group marker answers for the zones it stands for as well as for its own
* name.  The overview is all that is drawn zoomed out, so a search for a zone
* has to leave the region holding it lit or there would be nothing left to
* click towards.
*
* ponytail: walks every icon per group marker, the same as group_warps_lit and
* on the same thirty-odd markers an overview frame draws.  Index group ->
* labels at load if the point list ever grows an order of magnitude.
--]]
local function search_hit(ic)
    local q = search_query();
    if (q == '') then
        return true;
    end
    if (label_hit(ic.label or '', q)) then
        return true;
    end
    if (OVERVIEW[ic.group]) then
        for _, p in ipairs(ICONS) do
            if (p.group == ic.label and p.time == ui.time
                and label_hit(p.label or '', q)) then
                return true;
            end
        end
    end
    return false;
end

--[[
* Everything outside the focused group fades back, and so does a zone the
* toggles have left with no warp row: the marker stays on the map to say the
* zone is there, dimmed to say it holds none of the kind being looked for.  An
* overview marker carries no warps of its own, so it answers for the zones it
* stands for: a nation or region whose every zone has been filtered out fades
* back with them.
--]]
local function icon_dim(ic)
    if (ui.focus ~= nil and ic.group ~= ui.focus) then
        return true;
    end
    if (not search_hit(ic)) then
        return true;
    end
    if (not warps_filtered()) then
        return false;
    end
    if (OVERVIEW[ic.group]) then
        return not group_warps_lit(ic.label);
    end
    return not warps_lit(ic.label);
end

-- ui.zoom is nil until the first frame sizes the viewport, so treat that as
-- hidden rather than comparing against nil.
local function icon_visible(ic)
    local z = ui.zoom;
    if (z == nil) then
        return false;
    end
    -- A zone map takes the world's markers off once its art has begun to fade
    -- in, and gives them back once it has faded out again: its own markers are
    -- what is on it, and the world's would sit on top of them at nonsense
    -- spots.  Through here rather than in the draw, so the pad's list and the
    -- editor's hit test lose them with it.
    if (ui.zone ~= nil and ui.zone.a > 0) then
        return false;
    end
    if (ic.time ~= ui.time) then
        return false;
    end
    if (OVERVIEW[ic.group]) then
        return z < ZOOM_POINTS;
    end
    return z >= ZOOM_POINTS;
end

local function notify(msg)
    print(chat.header(addon.name):append(chat.message(msg)));
end

--[[
* Release a held Escape, and send a command that was waiting on the menu it
* closed.  Runs every frame whether the map is up or not: sending closes the
* map, so by the time the menu is gone there is no map left to run it from.
--]]
local function pump_escape(now)
    if (ui.esc_frames > 0) then
        if (ui.esc_frames == 1) then
            release_escape();
        else
            ui.esc_frames = ui.esc_frames - 1;
        end
        return;
    end

    if (ui.pending == nil) then
        return;
    end

    -- The menu is gone, so the command can go.
    if (not in_event()) then
        queue_cmd(ui.pending);
        ui.pending = nil;
        return;
    end

    if (now - ui.pend_at > ESCAPE_WAIT) then
        ui.pending = nil;
        notify('could not leave the menu; close it and click again');
        return;
    end

    -- Still in it, so back out another level.
    if (now - ui.esc_at > ESCAPE_RETRY) then
        press_escape(now);
    end
end

--[[
* The world lib/guide.lua reads and acts on, wired to the game.  One table
* built once: the errand runs every frame, and rebuilding six closures a frame
* to hand it the same six calls is the sort of garbage a present handler should
* not be making.
--]]
local guide_world = {
    in_event   = in_event,
    bag        = bag_state,
    near_guide = near_exp_guide,
    poke       = poke_npc,
    -- Something else owns Escape: a warp command waiting on a menu to close, or
    -- a press still held down from either exit.
    blocked    = function ()
        return ui.pending ~= nil or ui.esc_frames > 0;
    end,
    -- press_escape refuses while one is still held, so whether a press actually
    -- went out is what it reports back -- the errand spaces its retries off the
    -- presses that landed rather than the ones it asked for.
    press      = function (now)
        local before = ui.esc_frames;
        press_escape(now);
        return ui.esc_frames > before;
    end,
};

--[[
* Fetch an Instant Warp scroll from an EXP Guide, and leave again, without the
* player stopping.  The errand itself is lib/guide.lua; this is the gate in
* front of it.
*
* Runs every frame whether the map is up or not: the errand has nothing to do
* with the map being open, and the walk that starts it is one the player takes
* on the way past.
--]]
local function pump_guide(now)
    -- Off, or no way to leave the talk the scroll arrives in.  Escape is what
    -- ends the errand, so without user32 all this could do is drop the player
    -- into a guide's talk on every walk past with nothing able to close it.
    -- send_cmd can fall back on the player closing a menu they asked for; this
    -- one is not asked for, so it does not run at all.
    if (not cfg.guide or user32 == nil) then
        -- The map's Instant Warp icon reads has_warp to decide whether it is
        -- live, so the bag poll outlives the errand it was written for: with
        -- the errand off the icon still has to know whether a scroll is
        -- carried.  Nothing else here runs, so this costs one bag walk twice a
        -- second and no entity scan at all.
        local st = ui.errand;
        if (now - st.bag_at >= NEAR_POLL) then
            st.bag_at, st.has_warp = now, bag_state();
        end
        return;
    end
    guide.pump(ui.errand, guide_world, now);
end
--[[
* Points placed in game go back to lib/points.lua, so the work survives a reload.
* Group blocks are re-emitted as they were loaded: only the points list and the
* labels and positions in it are editable in game.
--]]
local function fmt_icon(ic, indent)
    local s = ('%s{ file = %q, x = %4d, y = %4d, label = %q'):fmt(
        indent, ic.file, ic.x, ic.y, ic.label or '');
    if (ic.border ~= nil) then
        s = s .. (', border = %s'):fmt(tostring(ic.border));
    end
    if (ic.size ~= nil) then
        s = s .. (ic.size == POINT_SIZE and ', size = POINT_SIZE'
                                         or (', size = %d'):fmt(ic.size));
    end
    -- Group icons take their group from the block they sit in, so only the
    -- points list carries the name on the row itself.
    if (ic.user and ic.group ~= nil) then
        s = s .. (', group = %q'):fmt(ic.group);
    end
    if (ic.time ~= nil) then
        s = s .. (', time = %q'):fmt(ic.time);
    end
    return s .. ' },\n';
end

local function save_points()
    local f = io.open(POINTS_FILE, 'w');
    if (f == nil) then
        notify(('could not write %s'):fmt(POINTS_FILE));
        return;
    end
    f:write('-- UberMap map data, rewritten by /um edit.\n--\n');
    f:write("-- 'groups' holds the overview tiers, drawn in order so later groups land on top\n");
    f:write("-- of earlier ones; their names are what the point rows below refer to by 'group'.\n");
    f:write("-- 'points' holds the zone markers, drawn once the view is zoomed past the\n");
    f:write("-- overview.  'time' tags which map a marker belongs to.\n");
    f:write(('local POINT_SIZE = %d;\n\nreturn {\n    groups = {\n'):fmt(POINT_SIZE));
    for _, g in ipairs(ICON_GROUPS) do
        f:write(('        { name = %q, icons = {\n'):fmt(g.name));
        for _, ic in ipairs(g.icons) do
            f:write(fmt_icon(ic, '            '));
        end
        f:write('        } },\n');
    end
    f:write('    },\n    points = {\n');
    for _, ic in ipairs(ICONS) do
        if (ic.user) then
            f:write(fmt_icon(ic, '        '));
        end
    end
    f:write('    },\n};\n');
    f:close();
end

-- The file is the addon's data, not an optional overlay, so a missing or broken
-- one is reported rather than passed over.
local function load_points()
    local chunk, err = loadfile(POINTS_FILE);
    if (chunk == nil) then
        notify(('could not read %s: %s'):fmt(POINTS_FILE, tostring(err)));
        return;
    end
    local ok, data = pcall(chunk);
    if (not ok or type(data) ~= 'table') then
        notify(('%s failed to load: %s'):fmt(POINTS_FILE, tostring(data)));
        return;
    end
    for _, g in ipairs(data.groups or {}) do
        table.insert(ICON_GROUPS, g);
        OVERVIEW[g.name] = true;
        for _, ic in ipairs(g.icons or {}) do
            ic.group = g.name;
            table.insert(ICONS, ic);
        end
    end
    for _, ic in ipairs(data.points or {}) do
        ic.user = true;
        table.insert(ICONS, ic);
    end
end
load_points();

--[[
* Unlike lib/points.lua this file is an overlay: the map draws without it, so a
* missing or broken one costs the popups and nothing else.
--]]
local function load_warps()
    local chunk, err = loadfile(WARPS_FILE);
    if (chunk == nil) then
        notify(('could not read %s: %s'):fmt(WARPS_FILE, tostring(err)));
        return;
    end
    local ok, data = pcall(chunk);
    if (not ok or type(data) ~= 'table') then
        notify(('%s failed to load: %s'):fmt(WARPS_FILE, tostring(data)));
        return;
    end
    WARPS = T(data);
end
load_warps();

--[[
* Zone maps, from lib/zonemaps.lua: which points open into a map of their own,
* and on which sheets.  An overlay like the warps, so a missing or broken file
* only costs the zone maps, and every point falls back to its warp list on the
* world map.  One table rather than a handful of locals, for the reason SCALE
* is one: the chunk is near Lua's 200-local ceiling.
--]]
local ZONES = {
    data = nil, cache = { }, HALF = 1024,
    -- Zone textures by asset path, as { tex, w, h, used }: w and h are the
    -- file's own size, and used the frame it was last drawn on.  At most KEEP
    -- are held; see ZONES.texture.
    tex = { }, KEEP = 4, frame = 0,
    -- Set by the Full Size switch, and acted on at the head of the next frame.
    stale = false,
    GLIDE = 0.45,  -- seconds a glide into or out of a zone takes
    XFADE = 0.2,   -- seconds a tab switch crossfades over
    DWELL = 0.15,  -- seconds a point is hovered before its art starts loading
    -- The point hovered, since when, for DWELL, and which of its sheets have
    -- been asked for while it has been.
    hover = nil, hover_at = 0, hover_tried = { },
    -- Label -> key of the sheet last looked at, so a zone opens where it was
    -- left.  For the session only.
    last = { },
    -- The label whose span the editor's slider moved, until it is written.
    span_dirty = nil,
    -- Zone maps that are not lib/zonemaps.lua's, by label: the travel routes'
    -- charts, which ROUTES.load puts here under each route's name.
    extra = { },
};

--[[
* The size sheet s's texture is created at, for D3DX: the file's own when Full
* Size Zone Maps is on, else HALF on a side, or the file's own where that is
* smaller (tools/gamemaps.lua draws 512), so a small map is never blown up.  The
* art on disk is never touched; the switch only decides how much of it is kept
* in memory.
--]]
function ZONES.size(s)
    if (cfg.zone_full) then
        return C.D3DX_DEFAULT;
    end
    return math.min(ZONES.HALF, s.px or ZONES.HALF);
end

function ZONES.load()
    local file = ('%s/lib/zonemaps.lua'):fmt(addon.path);
    local chunk, err = loadfile(file);
    local ok, data = false, err;
    if (chunk ~= nil) then
        ok, data = pcall(chunk);
    end
    if (not ok or type(data) ~= 'table' or type(data.zones) ~= 'table') then
        notify(('%s failed to load: %s'):fmt(file, tostring(data)));
        return;
    end
    ZONES.data  = data;
    ZONES.cache = { };
end
ZONES.load();

--[[
* The vendor search's index, built the first time a search asks for it: each
* item named the way the game client names it, which is what the player types,
* and the vendors joined to the zone map sheets they stand on.  An item the
* client cannot name keeps the name the server's data gives it.
--]]
function VENDORS.index()
    if (VENDORS.idx == nil) then
        local res = AshitaCore:GetResourceManager();
        VENDORS.idx = VENDORS.lib.index(VENDORS.data, function (id)
            local ok, item = pcall(res.GetItemById, res, id);
            if (not ok or item == nil) then
                return nil, nil;
            end
            return item.Name and item.Name[1] or nil,
                   item.LogNameSingular and item.LogNameSingular[1] or nil;
        end);
        VENDORS.joined = VENDORS.lib.sheets(ZONES.data, zg);
    end
    return VENDORS.idx;
end

-- Who sells what q names, as lib.vendor.search answers it, or nil.  Asked
-- once per change of the text, through search_prep's cache.
function VENDORS.query(q)
    if (VENDORS.q ~= q) then
        VENDORS.q   = q;
        VENDORS.res = VENDORS.lib.search(VENDORS.index(), VENDORS.joined, q);
        -- Which rows have a point to go to, on either map: a vendor on a ship
        -- is listed, but a click on it has nowhere to go.
        local points = { };
        for _, ic in ipairs(ICONS) do
            if (not OVERVIEW[ic.group]) then
                points[ic.label] = true;
            end
        end
        for _, r in ipairs((VENDORS.res ~= nil) and VENDORS.res.rows or { }) do
            r.point = points[r.label] == true;
        end
    end
    return VENDORS.res;
end

--[[
* A point's zone map as { entry, sheets }, keeping only the sheets whose art is
* on disk, or nil when it has none: the point then opens its warp list on the
* world map, as it always has.  A travel route's chart is looked up the same
* way, by the route's name.  Asked once per label and remembered, since it
* touches the disk and the draw asks every frame.
--]]
function ZONES.get(label)
    local data  = ZONES.data;
    local entry = (data ~= nil) and (data.zones[label] or ZONES.extra[label]) or nil;
    if (entry == nil) then
        return nil;
    end
    local hit = ZONES.cache[label];
    if (hit == nil) then
        local sheets = T{};
        for _, s in ipairs(zg.sheets(entry, data.grid)) do
            -- The path under assets/, which is what load_asset takes, and the
            -- whole of it, which is what the check below opens.
            s.asset = ('%s/%s'):fmt(data.dir or 'zones', s.file);
            s.path  = ('%s/assets/%s'):fmt(addon.path, s.asset);
            local f = io.open(s.path, 'rb');
            if (f ~= nil) then
                -- The larger side, out of the PNG's IHDR, for ZONES.size.
                local head = f:read(24) or '';
                f:close();
                if (head:sub(13, 16) == 'IHDR') then
                    local a, b, c, d = head:byte(17, 20);
                    local e, g, h, i = head:byte(21, 24);
                    s.px = math.max(((a * 256 + b) * 256 + c) * 256 + d,
                                    ((e * 256 + g) * 256 + h) * 256 + i);
                end
                table.insert(sheets, s);
            end
        end
        hit = (#sheets > 0) and { entry = entry, sheets = sheets,
                                  span = entry.span or data.span or 120 } or false;
        ZONES.cache[label] = hit;
    end
    return hit or nil;
end

-- Uberwarp's own destination data, which is where the unlock bits come from.
-- Read out of the install rather than shipped alongside the map: it is the
-- same copy Uberwarp performs the warp out of, so the two cannot drift.
-- The install path comes back with a trailing separator on some builds and
-- without on others, so it is taken off and put back.
unlocks.load(('%s/resources/ashitahelper/uberwarp/'):fmt(
    (AshitaCore:GetInstallPath():gsub('[\\/]+$', ''))));

--[[
* The warp rows of a zone that the toggles leave lit, in the order the data
* lists them.  nil when the zone has none, which is what keeps the popup shut.
--]]
local function warp_rows(label)
    local rows = T{};
    for _, w in ipairs(WARPS[label] or {}) do
        if (warp_lit(w)) then
            table.insert(rows, w);
        end
    end
    return (#rows > 0) and rows or nil;
end

--[[
* The /uw line a row travels on.  The zone comes from the popup's key, which is
* the marker's label, except where a marker is not one zone: those rows carry a
* 'zone' of their own.  Home Points take their number straight off the label,
* the way the command wants it -- '/uw hp Aht Urhgan Whitegate3'.
*
* 'aw' and 'ab' are two different systems and read the wrong way round: 'aw' is
* the city teleporter that puts the player into an Abyssea area, which is what
* the map's 'abyssea' rows are, and 'ab' is the conflux-to-conflux hop inside
* one, which is what its 'conflux' rows are.  Uberwarp's own help is the
* authority on which is which.
--]]
local UW_TYPE = T{ home = 'hp', guide = 'sg', unity = 'uc', abyssea = 'aw',
                   conflux = 'ab', maw = 'ae', runic = 'rp' };

--[[
* The destination half of that line, which is also the name Uberwarp files its
* own data under, so lib/unlocks.lua can be asked about a row by the very
* string the command for it would carry.
--]]
local function warp_alias(label, row)
    -- A conflux is filed under its number alone, since the zone it travels
    -- inside is the one the player is already standing in: '/uw ab 3'.
    if (row.type == 'conflux') then
        return row.label:match('#(%d+)');
    end
    -- The Campaign zones are named '[S]' throughout, the way Uberwarp spells
    -- them; a favorite saved under the old '(S)' was renamed on the way in.
    local zone = row.zone or label;
    -- The first Home Point of a zone is the bare name: '#1' is the default the
    -- command falls back to, so sending it would be a zone the server rejects.
    local n = (row.type == 'home') and row.label:match('^Home Point #(%d+)') or nil;
    return ('%s%s'):fmt(zone, (n ~= nil and n ~= '1') and n or '');
end

local function warp_cmd(label, row)
    local kind = UW_TYPE[row.type];
    if (kind == nil) then
        return nil;
    end
    -- A maw names no destination: it only enters the area behind it.
    if (row.type == 'maw') then
        return '/uw ' .. kind;
    end
    -- Rows out of lib/warps.lua are checked by test_warps, but a favorite is
    -- read back off the settings file, which is hand-editable: a conflux label
    -- with no number left in it would build a bare '/uw ab ' that reads as a
    -- command and is not one.  No destination, no command.
    local dest = warp_alias(label, row);
    if (dest == nil) then
        return nil;
    end
    return ('/uw %s %s'):fmt(kind, dest);
end

--[[
* Whether the row's destination is one the player has stood at.  One that is
* not draws red and takes no press: the /uw for it would be turned down at
* the NPC, and a row that looks live but does nothing reads as a broken map.
* A Runic Portal is turned down the same way while assault orders are held,
* and a Unity Concord destination while its key item is not carried.
--]]
local function unity_key(label, row)
    return (row.type == 'unity') and unlocks.UNITY_KEYS[warp_alias(label, row)] or nil;
end

local function warp_known(label, row)
    if (row.type == 'runic' and ui.orders) then
        return false;
    end
    local key = unity_key(label, row);
    if (key ~= nil and ui.keys[key.id] == false) then
        return false;
    end
    return unlocks.known(row.type, warp_alias(label, row), ui.masks);
end

-- What a rose row says when the cursor stops on it: its type's line, or for a
-- Unity row the key item it is waiting on.
local function lock_tip(label, row)
    local key = unity_key(label, row);
    if (key ~= nil) then
        return ('No %s - the Unity Concord only sends its holders here'):fmt(key.name);
    end
    return LOCK_TIP[row.type];
end

--[[
* Favorites are saved flat rather than as a reference to a warp row: the row
* tables are rebuilt from lib/warps.lua on every load, so a saved reference
* would not survive that file being edited.  'key' is the marker label the row
* hung off, which is what warp_cmd wants alongside the row's own fields - and
* which makes the saved entry a warp row in its own right, so it can be passed
* straight back as one.
--]]
local function fav_index(key, row)
    for i, f in ipairs(cfg.favs) do
        if (f.key == key and f.type == row.type and f.label == row.label) then
            return i;
        end
    end
    return nil;
end

--[[
* Adds the row, or drops it again if it is already listed.  One entry point for
* both, since the menu is one item that reads whichever way the row is.
--]]
local function fav_toggle(key, row)
    local i = fav_index(key, row);
    if (i ~= nil) then
        table.remove(cfg.favs, i);
    else
        table.insert(cfg.favs, { key = key, type = row.type,
                                 label = row.label, zone = row.zone,
                                 -- Saved with the entry rather than looked back
                                 -- up: it is what says which zone's Conflux #3
                                 -- this is, and a row that lost it would send
                                 -- the player to whichever one they stood in.
                                 zid = row.zid });
    end
    settings.save();
end

--[[
* Takes the favorite at i out and puts it back in at j, which is what dragging
* a row past its neighbours means: everything between the two shifts along by
* one, rather than i and j trading places.  Neither end runs off the list,
* since the slot a drag reads is clamped to it, so j is trusted.  Saving is
* left to the caller: one drag lands on a run of these, one per row crossed.
--]]
local function fav_reorder(i, j)
    table.insert(cfg.favs, j, table.remove(cfg.favs, i));
end

--[[
* The favorites as the lists show them.  Stood at a warp NPC, only the rows
* that NPC can actually send: a Survival Guide cannot take a Home Point row,
* so listing one there is a row that looks like a choice and is not.  With no
* NPC in reach -- near_kind nil, or false before the first poll -- there is
* nothing to narrow against, so the whole list is shown.
*
* A conflux row is narrowed on its zone as well: every Abyssea area has its own
* Conflux #3, so one saved off another area is a row that would travel, to
* somewhere the player did not ask for.  Dropped rather than drawn dim, unlike
* the map's own panel, because the widget is a list of what a press does here
* and a row that names a place it cannot reach only takes up a line of it.
*
* Hands back the rows and, when narrowed, the slot each one sits in in
* cfg.favs, so a drag inside the narrowed list reorders the saved list: the
* row is pulled out of its own slot and put back in the one the row it was
* dragged onto holds, which lands it on that side of it in both lists.
*
* A maw lists MAW_FAV and nothing else.  It is made here rather than saved, so
* no misclick can take it off the list for good -- it has no map row to be put
* back from -- and it stays out of the whole list, where it could never be
* pressed.  One row with no slot in cfg.favs, so no drag can reorder it.
--]]
local MAW_FAV = T{ key = 'Cavernous Maw', type = 'maw', label = 'Enter Abyssea' };

local function fav_view()
    local kind = ui.near_kind;
    if (not kind) then
        return cfg.favs, nil;
    end
    if (kind == 'maw') then
        return T{ MAW_FAV }, nil;
    end
    local view, raw = T{ }, T{ };
    for i, f in ipairs(cfg.favs) do
        if (f.type == kind and (f.zid == nil or f.zid == ui.near_zid)) then
            view[#view + 1] = f;
            raw[#raw + 1]   = i;
        end
    end
    return view, raw;
end

--[[
* The widget's two rows that are not favorites.  Cancel does nothing but shut
* the widget; a zone group stands in for every favorite saved in one zone and
* carries them in 'members', with 'key' and 'type' copied off the first so the
* list draws it with that zone's name and that kind's icon.
*
* Hung off one table, fw, along with the widget's helpers below, rather than
* standing as locals of their own: the main chunk is close to LuaJIT's cap of
* 200 locals.
--]]
local fw = {
    CANCEL     = { cancel = true },
    CANCEL_TXT = 'Cancel',
    -- What a group row carries in the grid-reference column: its rows are in
    -- the panel it opens, so the column says that rather than naming one.
    GROUP_POS  = '>',
};

-- What a favorite reads as: the zone the row hung off, then the row itself,
-- e.g. 'Windurst Woods - Home Point #2'.  A zone group reads as the zone
-- alone, and Cancel as itself.  A homepoint of the zone the player is stood
-- in reads as the point alone: the section it sits in is that zone, and the
-- grid reference already says which one.
local function fav_text(f)
    if (f.cancel) then
        return fw.CANCEL_TXT;
    end
    if (f.members ~= nil) then
        return f.key;
    end
    if (f.here) then
        return f.label;
    end
    return ('%s - %s'):fmt(f.key, f.label);
end

--[[
* The Home Points of the zone named 'name', as rows the widget can send.
* Nil when that zone has none.  'warps' defaults to the loaded list; the test
* hands in its own.  The name is the game's, which is the key the rows are
* filed under -- all but the two Riverne sites, which the game spells
* 'Riverne - Site #A01' and the list files without the hash, the way the /uw
* for them is sent.  A row filed under that key but traveling to some other
* zone is left out, so one marker's list cannot answer for a floor it does
* not stand in.
--]]
function fw.zone_list(name, warps)
    if (name == nil or name == '') then
        return nil;
    end
    warps = warps or WARPS;
    if (warps[name] == nil) then
        name = (name:gsub('#', ''));
    end
    local list = warps[name];
    if (list == nil) then
        return nil;
    end
    local out;
    for _, w in ipairs(list) do
        if (w.type == 'home' and (w.zone or name) == name) then
            out = out or T{ };
            out[#out + 1] = { key = name, type = 'home', label = w.label,
                              zone = w.zone, here = true };
        end
    end
    return out;
end

--[[
* The game's name for the zone the player is stood in, or nil before the
* party list has been read.  Cached on the zone id: the resource lookup is
* the same string until a zone line, and the widget asks every frame.
--]]
function fw.zone_name()
    local zid = ui.near_zid;
    if (zid == nil or zid == 0) then
        return nil;
    end
    if (fw._zid ~= zid) then
        fw._zid = zid;
        local ok, name = pcall(function ()
            return AshitaCore:GetResourceManager():GetString('zones.names', zid);
        end);
        fw._zname = (ok and type(name) == 'string' and name ~= '') and name or nil;
    end
    return fw._zname;
end

--[[
* Home Points in the zone the player is stood in, while they are stood at a
* Home Point.  Nil everywhere else, and nil for a zone that has none: a
* Survival Guide cannot send one, so listing them there would be rows that
* look like choices and are not.  Not saved, and not a copy of a favorite --
* the zone's points are listed whether or not anyone saved them.
--]]
function fw.zone_rows()
    if (ui.near_kind ~= 'home') then
        return nil;
    end
    return fw.zone_list(fw.zone_name());
end

--[[
* The widget's own list: the Home Points of the zone the player is stood in,
* then fav_view, with a Cancel row on top of the favorites and favorites that
* share a zone folded into one row, each when its checkbox asks for it.
* Handed back the way fav_view hands its rows back, with the slot each sits in
* in cfg.favs, so a drag inside it still reorders the saved list.  A zone
* homepoint and Cancel have no slot and cannot be dragged or dropped on.  A
* group takes its first member's slot, since that is where it is listed: a
* row dropped on it from below lands above that member, and one dropped on it
* from above lands below the zone, by fw.drop_slot.  It carries every member's
* slot as well, in 'slots', for fw.reorder to drag them by.
*
* The homepoints sit above the favorites so the highlight, which starts on
* the first favorite -- Cancel, where that row is on -- steps into the zone
* on Up and into the favorites on Down.  ui.fw_home is that first favorite.
* A group is listed where its first member would have been, and only where two
* or more share a zone -- one favorite alone in its zone reads as it always has.
--]]
function fw.view()
    local favs, raw = fav_view();
    local view, slot, n = T{ }, T{ }, 0;
    -- Above the favorites, and only while stood at a Home Point.  The test's
    -- copy of this function has no zone_rows, which is the same as a zone
    -- with none: the list is the favorites alone, as it always was.
    local zone_n = 0;
    local ahead = fw.zone_rows and fw.zone_rows();
    if (ahead ~= nil) then
        for _, f in ipairs(ahead) do
            n = n + 1;
            zone_n = zone_n + 1;
            view[n] = f;
        end
    end
    -- The seam.  Past the end of a list that is only homepoints, so the
    -- highlight starts on the first of those rather than off the list.
    local home = n + 1;
    if (cfg.fw_cancel) then
        n = n + 1;
        view[n] = fw.CANCEL;
    end
    local count = { };
    if (cfg.fw_group) then
        for _, f in ipairs(favs) do
            count[f.key] = (count[f.key] or 0) + 1;
        end
    end
    local groups = { };
    for i, f in ipairs(favs) do
        local s = raw and raw[i] or i;
        if ((count[f.key] or 0) < 2) then
            n = n + 1;
            view[n], slot[n] = f, s;
        elseif (groups[f.key] == nil) then
            local g = { key = f.key, type = f.type,
                        members = T{ f }, slots = T{ s } };
            groups[f.key] = g;
            n = n + 1;
            view[n], slot[n] = g, s;
        else
            local g = groups[f.key];
            g.members[#g.members + 1] = f;
            g.slots[#g.slots + 1]     = s;
        end
    end
    if (ui ~= nil) then
        ui.fw_home   = (home <= n) and home or 1;
        ui.fw_zone_n = zone_n;
    end
    return view, slot;
end

--[[
* fav_reorder for a zone group dragged to the row whose slot is j: every member
* comes out and goes back in as one run, in the order they were in, beside the
* favorite at j -- below it when the group came down the list, above it when it
* went up.  Moving the first member alone would not do: the group is listed at
* whichever member comes first, so the one after it would take the row over.
* slots is the group's own, which fw.view builds in ascending order.  Saving
* is left to the caller, the same as fav_reorder.
--]]
function fw.reorder(slots, j)
    local down = slots[1] < j;
    local run  = T{ };
    -- From the back, so taking one out leaves the slots ahead of it alone;
    -- each one ahead of j shifts j up by one.
    for k = #slots, 1, -1 do
        if (slots[k] < j) then
            j = j - 1;
        end
        table.insert(run, 1, table.remove(cfg.favs, slots[k]));
    end
    if (down) then
        j = j + 1;
    end
    for k, f in ipairs(run) do
        table.insert(cfg.favs, j + k - 1, f);
    end
end

--[[
* Where a row dragged down onto zone group g lands: below its last member
* saved before stop, the slot of the row listed under the group, or nil when
* none is.  Below the first member alone would split the zone's favorites in
* cfg.favs, which the heart's list and a widget without grouping list one by
* one.  A member saved past stop is in the group all the same, but landing
* below it would carry the row past the one under the group as well.
--]]
function fw.drop_slot(g, stop)
    local to = g.slots[1];
    for _, s in ipairs(g.slots) do
        if (stop == nil or s < stop) then
            to = s;
        end
    end
    return to;
end

--[[
* The group opened out beside the widget, and the row of fw.view it hangs off,
* or nil while none is.  A group that has gone -- its members narrowed away by
* walking to another NPC, or removed down to one -- shuts itself here, so the
* D-pad is handed back to the list rather than left walking a panel that is no
* longer drawn.  fw_sel stays on that zone's row either way: on the group while
* it is open, and on the plain row left when it collapses.  B reads fw_sel
* once the panel is shut, so a stale index warps to whatever slid into it.
--]]
function fw.group_open()
    if (ui.fw_grp == nil) then
        return nil;
    end
    local key = ui.fw_grp;
    local plain;
    for i, f in ipairs(fw.view()) do
        if (f.members ~= nil and f.key == key) then
            ui.fw_sel = i;
            return f, i;
        end
        -- A homepoint of the zone the player is stood in shares the group's
        -- key and is not a favorite.  Landing on it when the group collapses
        -- would send that homepoint on the next A, which is not the row left.
        if (plain == nil and f.members == nil and not f.here and f.key == key) then
            plain = i;
        end
    end
    ui.fw_grp = nil;
    if (plain ~= nil) then
        ui.fw_sel = plain;
    end
    return nil;
end

--[[
* The grid reference the favorite's row carries, e.g. '(F-11)', or nil for a
* row with none.  Looked up rather than saved with the entry: lib/warps.lua is
* where it comes from, so an edit there corrects favorites already listed, and
* ones saved before this column existed get theirs without a migration.  WARPS
* is read straight rather than through warp_rows, since a favorite is listed
* whether or not its type's toggle is lit.
--]]
local function fav_pos(f)
    if (f.members ~= nil) then
        return fw.GROUP_POS;
    end
    for _, r in ipairs(WARPS[f.key] or {}) do
        if (r.type == f.type and r.label == f.label) then
            return r.pos;
        end
    end
    return nil;
end

local function point_at(mx, my)
    for _, ic in ipairs(ICONS) do
        -- The drawn size is in screen pixels, so it shrinks in map space as
        -- the view zooms in.
        local half = SCALE.px(ic) / 2 / ui.zoom;
        if (ic.user and icon_visible(ic)
            and mx >= ic.x - half and mx <= ic.x + half
            and my >= ic.y - half and my <= ic.y + half) then
            return ic;
        end
    end
    return nil;
end

local function add_point(mx, my)
    local n = 0;
    for _, ic in ipairs(ICONS) do
        if (ic.user) then
            n = n + 1;
        end
    end
    local ic = {
        file   = 'Point_0.png',
        x      = mx,
        y      = my,
        label  = ('Point %d'):fmt(n + 1),
        group  = ui.edit_group[1],
        border = false,
        size   = POINT_SIZE,
        time   = ui.time,
        user   = true,
    };
    table.insert(ICONS, ic);
    ui.dirty = true;
    return ic;
end

local function delete_point(ic)
    for i, v in ipairs(ICONS) do
        if (v == ic) then
            table.remove(ICONS, i);
            break;
        end
    end
    if (ui.warp == ic) then
        ui.warp = nil;  -- or the panel keeps drawing off a marker that is gone
    end
    ui.dirty = true;
end

--[[
* What a string will measure once outlined_text has drawn it: the map's face at
* the map's size, rather than at the size the window's own font comes out at.
*
* The scale is set around the measurement and put straight back: it is a window
* property, so leaving it on would take every widget on the toolbar with it.
* 'scale' measures at another size than the map's, for text drawn at one.
--]]
local function text_size(text, scale)
    local face = FONT_PX.face();
    if (face) then imgui.PushFont(face); end
    imgui.SetWindowFontScale(scale or ui.font_scale);
    local w, h = imgui.CalcTextSize(text);
    imgui.SetWindowFontScale(1.0);
    if (face) then imgui.PopFont(); end
    -- The second stroke a faked bold adds.
    if (FONT_PX.fake_bold()) then w = w + 1; end
    return w, h;
end

--[[
* ImGui has no outlined text, so stamp the string in the stamp colour around
* itself before drawing it.  Keeps it readable over both land and ocean.
*
* A plate goes down first when the background picker has any alpha at all.
* Skipped outright when it has none, which is the default: the size of it costs
* a CalcTextSize, and every label on the map comes through here every frame.
*
* 'col' and 'stamp', packed, stand in for the pickers' text and outline colours
* when given, for text that carries a colour of its own; the caller fades them
* for 'dim' itself.
--]]
local function outlined_text(dl, x, y, text, dim, scale, col, stamp)
    -- The face and the scale both reach the draw list as well as the widgets,
    -- so they wrap the stamps and the plate as much as the text itself, and are
    -- put back before anything else on the window is drawn.
    local face = FONT_PX.face();
    if (face) then imgui.PushFont(face); end
    imgui.SetWindowFontScale(scale or ui.font_scale);
    -- Bold on a face with no bold cut to draw it in: a second stroke one
    -- pixel over is the weight.  The plate widens to it, and each stroke is
    -- stamped round, or the second would cover the first's right-hand stamp
    -- and leave the text with no outline down that side.
    local bold = FONT_PX.fake_bold() and 1 or 0;
    local bg = dim and COL_BG_DIM or COL_BG;
    if (bg >= 0x1000000) then
        local tw, th = imgui.CalcTextSize(text);
        dl:AddRectFilled({ x - BG_PAD, y - BG_PAD },
                         { x + tw + bold + BG_PAD, y + th + BG_PAD },
                         bg, 0, ImDrawCornerFlags_All);
    end
    stamp = stamp or (dim and COL_STAMP_DIM or COL_STAMP);
    for _, o in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
        for b = 0, bold do
            dl:AddText({ x + b + o[1], y + o[2] }, stamp, text);
        end
    end
    col = col or (dim and COL_TEXT_DIM or COL_TEXT);
    for b = 0, bold do
        dl:AddText({ x + b, y }, col, text);
    end
    imgui.SetWindowFontScale(1.0);
    if (face) then imgui.PopFont(); end
end

-- A packed colour at DIM_ALPHA of its own alpha while 'dim', the way the
-- pickers' _DIM words are made.
function LEVELS.fade(c, dim)
    if (not dim) then
        return c;
    end
    local a = math.floor(c / 0x1000000);
    return math.floor(a * DIM_ALPHA + 0.5) * 0x1000000 + c % 0x1000000;
end

--[[
* The text of a zone's bands, or of one band, made once and kept: the data never
* changes, and the line is drawn for every marker every frame.  Keyed by the
* table itself, so a zone's line and each of its bands are kept apart.
--]]
LEVELS.texts = { };
function LEVELS.str(t, make)
    local s = LEVELS.texts[t];
    if (s == nil) then
        s = make(t);
        LEVELS.texts[t] = s;
    end
    return s;
end

--[[
* The level line under a zone point, its top at y and centred on cx; nothing
* for a label with no levels.  In the map's own text colours, or, with Color By
* Your Level on and a level to go by, each band in the colour /check would give
* its mob nearest that level -- so the two bands of a zone whose later mobs sit
* far above its first can read differently, which is what they are there for.
*
* The tinted line goes down a piece at a time, measured first so it is centred
* as a whole.  Walked twice over the bands rather than built into a list of
* pieces, which would be a handful of tables per marker per frame.
--]]
function LEVELS.draw(dl, cx, y, label, dim)
    local bands = LEVELS.data.zones[label];
    if (bands == nil) then
        return;
    end
    local lib, exp = LEVELS.lib, LEVELS.data.exp;
    local scale = ui.font_scale * LEVELS.SCALE;
    local my = (cfg.level_con and exp ~= nil) and ui.my_lvl or nil;
    if (my == nil or lib.band_con(exp, my, bands[1]) == nil) then
        local text = LEVELS.str(bands, lib.text);
        local tw = text_size(text, scale);
        outlined_text(dl, cx - tw / 2, y, text, dim, scale);
        return;
    end

    local stamp = LEVELS.fade(LEVELS.STAMP, dim);
    local plain = LEVELS.fade(LEVELS.PLAIN, dim);
    local lv_w  = text_size('Lv ', scale);
    local sep_w = text_size(', ', scale);
    local w = lv_w;
    for i, b in ipairs(bands) do
        w = w + text_size(LEVELS.str(b, lib.band_text), scale) + ((i > 1) and sep_w or 0);
    end
    local x = cx - w / 2;
    outlined_text(dl, x, y, 'Lv ', dim, scale, plain, stamp);
    x = x + lv_w;
    for i, b in ipairs(bands) do
        if (i > 1) then
            outlined_text(dl, x, y, ', ', dim, scale, plain, stamp);
            x = x + sep_w;
        end
        local text = LEVELS.str(b, lib.band_text);
        local rank = lib.band_con(exp, my, b);
        outlined_text(dl, x, y, text, dim, scale,
                      LEVELS.fade(LEVELS.CON[rank] or LEVELS.PLAIN, dim), stamp);
        x = x + text_size(text, scale);
    end
end

--[[
* Loads a texture from assets/ at the given size, or nil if it fails.  Failures
* are reported once; a nil result on a later call means the file already failed.
--]]
local function load_asset(file, w, h)
    local ptr  = ffi.new('IDirect3DTexture8*[1]');
    -- D3DX rounds the texture up to a power of two, so the surface size says
    -- nothing about the art's shape.  The info struct reports the file's own
    -- dimensions, which is what callers need to draw it undistorted.
    local info = ffi.new('D3DXIMAGE_INFO[1]');
    local res = C.D3DXCreateTextureFromFileExA(d3d8dev,
        ('%s/assets/%s'):fmt(addon.path, file),
        w, h, 1, 0, C.D3DFMT_A8R8G8B8, C.D3DPOOL_MANAGED,
        C.D3DX_DEFAULT, C.D3DX_DEFAULT, 0, info, nil, ptr);

    if (res ~= C.S_OK) then
        print(chat.header(addon.name):append(chat.error(
            ('Failed to load assets/%s: %08X (%s)'):fmt(file, res, d3d.get_error(res)))));
        return nil;
    end

    local tex = ffi.new('IDirect3DTexture8*', ptr[0]);
    d3d.gc_safe_release(tex);
    return tex, info[0].Width, info[0].Height;
end

--[[
* Loads the map texture on first use.  The 15MB decode costs a noticeable
* hitch, so it is deliberately kept off the addon load and zone-in paths.
--]]
local function load_texture()
    if (ui.tex_time == ui.time or ui.load_failed == ui.time) then
        return;
    end

    -- Drop the other map's texture before the new one is decoded, so the two
    -- never sit in memory together.  gc_safe_release frees it on collection,
    -- which is why the collect is explicit rather than left to run later.
    ui.texture = nil;
    ui.tex_time = nil;
    collectgarbage();

    ui.texture = load_asset(TIMES[ui.time].file, TEX_W, TEX_H);
    ui.tex_time = (ui.texture ~= nil) and ui.time or nil;
    ui.load_failed = (ui.texture == nil) and ui.time or nil;
end

--[[
* Switches which map is on screen.  The two images do not share a coordinate
* space, so the view is reset rather than carried across: zoom nil re-fits to
* the viewport on the next frame.
--]]
local function set_time(time)
    if (TIMES[time] == nil or time == ui.time) then
        return;
    end
    ui.time  = time;
    -- A zone map is a place on the map being left, so it goes with the view.
    -- Dropped outright rather than glided out of: the view is reset below and
    -- there is nothing left on screen to glide across.
    ui.zone  = nil;
    -- The query is kept, but the view it was framed for belongs to the map
    -- being left.  Forgetting what it was framed for reframes it on the map
    -- being arrived at, instead of landing at cover with the other map's
    -- matches still dimming this one and nothing to pull the view back.
    ui.search_at = nil;
    ui.zoom  = nil;
    ui.pan_x = 0;
    ui.pan_y = 0;
    ui.focus = nil;
    ui.sel   = nil;
    ui.press = nil;
    ui.warp  = nil;
    ui.ctx   = nil;
    -- The pad's landings belong to the map being left as surely as the view
    -- does: gp_from would otherwise point at an overview marker of the other
    -- era, with ui.focus no longer holding it.
    ui.gp_icon = nil;
    ui.gp_from = nil;
    ui.gp_row  = nil;
end

--[[
* One texture per asset file, shared by every icon that names it.  The entry is
* a box so a failed load caches its nil instead of retrying it every frame.
--]]
local icon_tex = T{};
local function icon_texture(file)
    if (icon_tex[file] == nil) then
        local tex, w, h = load_asset(file, C.D3DX_DEFAULT, C.D3DX_DEFAULT);
        -- tonumber: the info fields come back as cdata, which would poison
        -- the size arithmetic downstream.
        icon_tex[file] = { tex = tex, w = tonumber(w) or 1, h = tonumber(h) or 1 };
    end
    local e = icon_tex[file];
    return e.tex, e.w, e.h;
end

-- The width a piece of art takes when fitted to 'h' by its own aspect, or 0
-- when it is missing: none of it is square, and the buttons below sit in a row
-- that has to advance by what each one actually took.
local function icon_width(file, h)
    local tex, iw, ih = icon_texture(file);
    return (tex ~= nil) and (h * iw / ih) or 0;
end

--[[
* Art at (x, y) in window coordinates, fitted to 'h', with an InvisibleButton
* over it: the same widget ImageButton would be, without the version check its
* argument list has been through - the list moved between the ImGui versions
* Ashita has shipped.  Returns whether it was pressed, and the width it took.
*
* A warp popup or the right-click menu lying over one of these eats the press:
* this row is submitted before either, and ImGui hands hover to the first item
* that claims it, so a panel over a toggle would otherwise flip it from
* underneath.  Read a frame late, which is harmless - neither moves while it is
* open.  Missing art draws nothing and takes no press.
--]]
local function icon_button(id, file, x, y, h, tint, tip)
    local w = icon_width(file, h);
    if (w == 0) then
        return false, 0;
    end
    local tex = icon_texture(file);
    imgui.SetCursorPos({ x, y });
    local sx, sy = imgui.GetCursorScreenPos();
    imgui.GetWindowDrawList():AddImage(tonumber(ffi.cast('uint32_t', tex)),
                                       { sx, sy }, { sx + w, sy + h },
                                       { 0, 0 }, { 1, 1 }, tint);
    local hit = imgui.InvisibleButton('##ubermap_' .. id, { w, h })
                and not ui.warp_hot and not ui.ctx_hot;
    if (tip ~= nil) then
        item_tip(tip);
    end
    -- Feeding ui.hot keeps the map from panning or zooming underneath.
    ui.hot = ui.hot or imgui.IsItemHovered();
    return hit, w;
end

--[[
* Travel routes: the dashed lines between cities, from lib/routes.lua.  An
* overlay like the zone maps, so a missing or broken file costs the lines and
* nothing else.  One table rather than a handful of locals, for the reason
* ZONES is one: the chunk is near Lua's 200-local ceiling.
*
* A route with a chart is pointed at the way a marker is: under the cursor, or
* the pad's landing, it glows and shows its name, and a click or A glides into
* its chart.  Its 'handle' stands in for a marker there: a point at the middle
* of the line, with the route's name for its label, which the click, the pad's
* list and the zone map all take as the point gone into.
--]]
local ROUTES = {
    list    = { },
    INK     = 0xFF161E2C,  -- dark brown, the colour the world map is inked in
    INK_DIM = 0x40161E2C,  -- the same at a quarter, as COL_OUTLINE_DIM is
    GLOW    = 0x90F0E840,  -- cyan, as a lit point's gem glows
    WIDTH   = 4.0,  -- screen pixels across a dash
    DASH    = 10,   -- screen pixels along one
    GAP     = 8,    -- screen pixels between two, at the least
    CLEAR   = 5,    -- screen pixels left between a line's end and its marker
    STEP    = 4,    -- screen pixels between the points a curve is traced at
    HALO    = 3,    -- screen pixels of glow either side of a lit route's dashes
    REACH   = 6,    -- screen pixels past a dash's edge the cursor still takes it
    under   = nil,  -- the route under the cursor this frame, markers aside
    hot     = nil,  -- the route a click acts on: under the cursor, no marker over it
    shown   = { },  -- the handles of the routes that can be pointed at, as last drawn
};

function ROUTES.load()
    local file = ('%s/lib/routes.lua'):fmt(addon.path);
    local chunk, err = loadfile(file);
    local ok, data = false, err;
    if (chunk ~= nil) then
        ok, data = pcall(chunk);
    end
    if (not ok or type(data) ~= 'table') then
        notify(('%s failed to load: %s'):fmt(file, tostring(data)));
        return;
    end
    ROUTES.list = data;
    -- A route's chart joins the zone maps under the route's name, so going
    -- into it is going into a zone map.  Whether its art is on disk is
    -- ZONES.get's to say, the first time the route is drawn.  A ship that is
    -- a zone each way names both, and the chart is the first one's.
    for _, r in ipairs(data) do
        local zid = (type(r.zone) == 'table') and r.zone[1] or r.zone;
        if (type(r.name) == 'string' and type(zid) == 'number') then
            ZONES.extra[r.name] = { id = zid, span = r.span,
                                    sheets = { { map = r.map or 0 } } };
            r.handle = { route = r, label = r.name, time = r.time, x = 0, y = 0 };
        end
    end
end
ROUTES.load();

--[[
* The marker a route's end is drawn to: the zone point itself where the zone
* points are showing, or its group's overview icon where the overview is.  Nil
* when neither is on the map, as under a zone map.
--]]
function ROUTES.marker(label)
    local group = nil;
    for _, ic in ipairs(ICONS) do
        if (ic.label == label and ic.time == ui.time and not OVERVIEW[ic.group]) then
            if (icon_visible(ic)) then
                return ic;
            end
            group = ic.group;
        end
    end
    if (group ~= nil) then
        for _, ic in ipairs(ICONS) do
            if (ic.label == group and OVERVIEW[ic.group] and icon_visible(ic)) then
                return ic;
            end
        end
    end
    return nil;
end

--[[
* The curves a route is drawn as, each { segs, a, b }: the Bezier curves that
* make it, end to end, from marker a to marker b.  A route between two markers
* is one curve: bent towards its 'bend' points, or led through its 'via'
* points, both given against the line between the two.  A route with 'loops'
* is a curve per loop, out from its one marker through the loop's points and
* back to it.  Those are world pixels off the marker, since one marker gives
* no line to measure against.  A world pixel (x, y) is put at
* (x0 + x * k, y0 + y * k): on the screen, or with 0, 0, 1 in world pixels.
--]]
function ROUTES.curves(r, a, b, x0, y0, k)
    local ax, ay = x0 + a.x * k, y0 + a.y * k;
    if (r.loops ~= nil) then
        local out = { };
        for _, loop in ipairs(r.loops) do
            local pts = { { ax, ay } };
            for _, o in ipairs(loop) do
                table.insert(pts, { ax + o[1] * k, ay + o[2] * k });
            end
            table.insert(pts, { ax, ay });
            table.insert(out, { segs = mm.through(pts), a = a, b = a });
        end
        return out;
    end
    local pts = mm.route_points(ax, ay, x0 + b.x * k, y0 + b.y * k, r.via or r.bend);
    return { { segs = (r.via ~= nil) and mm.through(pts) or { pts }, a = a, b = b } };
end

--[[
* The world box a route's line keeps within, between its zone points rather
* than any overview icon: what going back out of its chart frames.  Nil when a
* point it names is not on the map being shown.
--]]
function ROUTES.box(r)
    local function point(label)
        for _, ic in ipairs(ICONS) do
            if (ic.label == label and ic.time == ui.time and not OVERVIEW[ic.group]) then
                return ic;
            end
        end
        return nil;
    end
    local a = point(r.from);
    local b = (r.loops ~= nil) and a or point(r.to);
    if (a == nil or b == nil) then
        return nil;
    end
    local x0, y0, x1, y1 = a.x, a.y, a.x, a.y;
    for _, c in ipairs(ROUTES.curves(r, a, b, 0, 0, 1)) do
        for _, p in ipairs(mm.trace_path(c.segs, 8)) do
            x0, x1 = math.min(x0, p[1]), math.max(x1, p[1]);
            y0, y1 = math.min(y0, p[2]), math.max(y1, p[2]);
        end
    end
    return x0, y0, x1, y1;
end

--[[
* Draws the routes on the map being looked at, under the markers.  Each stops
* CLEAR short of the marker at either end, so neither the round points' empty
* corners nor the nation art's border has a line running into it.  A route
* fades back with its markers, but only once both of them have: one still lit
* is where it goes.  A route of loops is drawn only where its marker is the
* zone point itself: zoomed out to the overview, its loops would hang off a
* nation's or region's icon, nowhere near the water they go round.
*
* A route with a chart notes whether the cursor is on it, for ROUTES.settle to
* weigh against the markers, and glows while it is the one pointed at: the
* cursor's, as settled last frame, or the pad's landing.  A faded route, like
* a faded marker, takes neither.  Its name goes over the middle of its first
* curve on the view, and so does its handle.
--]]
function ROUTES.draw(origin_x, origin_y, view_w, view_h, over_map)
    local dl = imgui.GetWindowDrawList();
    local mouse_x, mouse_y = imgui.GetMousePos();
    -- Nor while a drag pans the line under the cursor, or a panel or the
    -- favorites menu lies over it.
    local veto = not over_map or ui.dragging or ui.warp_hot or ui.ctx_hot;
    local under, under_d = nil, nil;
    ROUTES.shown = { };
    for _, r in ipairs(ROUTES.list) do
        local a = (r.time == ui.time) and ROUTES.marker(r.from) or nil;
        local b = nil;
        if (r.loops ~= nil) then
            b = (a ~= nil and not OVERVIEW[a.group]) and a or nil;
        elseif (a ~= nil) then
            b = ROUTES.marker(r.to);
            b = (b ~= a) and b or nil;
        end
        local dim = (b ~= nil) and icon_dim(a) and icon_dim(b);
        local h   = r.handle;
        local can = b ~= nil and h ~= nil and not dim and ZONES.get(r.name) ~= nil;
        -- One or the other, as a marker is lit: with the pad driving, a
        -- cursor left over some other route would leave two looking equally
        -- pressable.
        local lit = can and ((ui.gp_active and ui.gp_icon == h)
                             or (not ui.gp_active and ROUTES.hot == r));
        -- Every curve's dashes, so the glow goes under all of their ink where
        -- loops cross; and the first curve's middle, for the name.
        local dashes, named = { }, nil;
        for _, c in ipairs((b ~= nil) and ROUTES.curves(r, a, b, origin_x - ui.pan_x,
                                                         origin_y - ui.pan_y, ui.zoom) or { }) do
            -- A curve never strays outside its points' box, so one whose
            -- box is off the view is not traced.
            local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge;
            for _, seg in ipairs(c.segs) do
                for _, p in ipairs(seg) do
                    x0, x1 = math.min(x0, p[1]), math.max(x1, p[1]);
                    y0, y1 = math.min(y0, p[2]), math.max(y1, p[2]);
                end
            end
            local poly = (x1 >= origin_x and x0 <= origin_x + view_w
                          and y1 >= origin_y and y0 <= origin_y + view_h)
                         and mm.trace_path(c.segs, ROUTES.STEP) or nil;
            local s0 = (poly ~= nil) and mm.leave(poly, SCALE.px(c.a) / 2 + ROUTES.CLEAR,
                                                  c.a.border ~= false, false) or nil;
            local s1 = (poly ~= nil) and mm.leave(poly, SCALE.px(c.b) / 2 + ROUTES.CLEAR,
                                                  c.b.border ~= false, true) or nil;
            if (s0 ~= nil and s1 ~= nil and s1 > s0) then
                -- The middle of what is drawn, which is where its name goes
                -- and where the pad steps to it.
                local mx, my = mm.poly_at(poly, (s0 + s1) / 2);
                local first = named == nil;
                if (first) then
                    named = { mx, my, poly, s0, s1 };
                end
                if (can) then
                    -- In world pixels, and left alone while a zone map is up:
                    -- that zone's art is laid out round it.
                    if (first) then
                        if (ui.zone == nil) then
                            h.x = mm.to_map(mx, ui.pan_x, ui.zoom, origin_x);
                            h.y = mm.to_map(my, ui.pan_y, ui.zoom, origin_y);
                        end
                        table.insert(ROUTES.shown, h);
                    end
                    if (not veto) then
                        local d = mm.poly_dist(poly, mouse_x, mouse_y, s0, s1);
                        if (d <= ROUTES.WIDTH / 2 + ROUTES.REACH
                            and (under == nil or d < under_d)) then
                            under, under_d = r, d;
                        end
                    end
                end
                for _, d in ipairs(mm.dashes(poly, s0, s1, ROUTES.DASH, ROUTES.GAP)) do
                    dashes[#dashes + 1] = d;
                end
            end
        end
        if (lit) then
            -- Past the dash's ends as well as its sides, so it rings each
            -- dash rather than striping it.
            for _, d in ipairs(dashes) do
                local dx, dy = d[3] - d[1], d[4] - d[2];
                local k = ROUTES.HALO / math.max(1e-6, math.sqrt(dx * dx + dy * dy));
                dl:AddLine({ d[1] - dx * k, d[2] - dy * k },
                           { d[3] + dx * k, d[4] + dy * k }, ROUTES.GLOW,
                           ROUTES.WIDTH + ROUTES.HALO * 2);
            end
        end
        local col = dim and ROUTES.INK_DIM or ROUTES.INK;
        for _, d in ipairs(dashes) do
            dl:AddLine({ d[1], d[2] }, { d[3], d[4] }, col, ROUTES.WIDTH);
        end
        if (lit and named ~= nil) then
            -- Centred over the middle, and above the highest the line runs
            -- under it, so a slope does not cross it.
            local mx, my, poly, s0, s1 = named[1], named[2], named[3], named[4], named[5];
            local tw, th = text_size(r.name);
            local top = my;
            for _, p in ipairs(poly) do
                if (p[3] >= s0 and p[3] <= s1 and math.abs(p[1] - mx) <= tw / 2) then
                    top = math.min(top, p[2]);
                end
            end
            outlined_text(dl, mx - tw / 2,
                          top - ROUTES.WIDTH / 2 - ROUTES.HALO - th - LABEL_GAP,
                          r.name);
        end
    end
    ROUTES.under = under;
end

--[[
* What the cursor points at, once the markers have said whether one of them is
* under it.  They are drawn over the routes, so a marker takes the cursor
* first.  Answers the marker, else the handle of the route under the cursor,
* which a click goes into the way it goes into a point, else nil.
--]]
function ROUTES.settle(hot_ic)
    ROUTES.hot = (hot_ic == nil) and ROUTES.under or nil;
    return hot_ic or ((ROUTES.hot ~= nil) and ROUTES.hot.handle or nil);
end

--[[
* Draws every icon centred on its map coordinate, with a rounded black border
* unless the entry sets border = false.  A hovered icon swaps to its _1 art
* (Point_0.png -> Point_1.png); entries without one keep the art they have.
* The nation art has no such pair, so those icons instead draw ICON_HOT larger
* while hovered.
*
* Returns the icon under the cursor, or nil.  Later icons win where they
* overlap, matching the draw order.
--]]
local function draw_icons(origin_x, origin_y, view_w, view_h, over_map)
    local dl = imgui.GetWindowDrawList();
    local mouse_x, mouse_y = imgui.GetMousePos();
    local hot_ic = nil;

    for _, ic in ipairs(ICONS) do
      if (icon_visible(ic)) then
        local half = SCALE.px(ic) / 2;
        local cx = mm.to_screen(ic.x, ui.pan_x, ui.zoom, origin_x);
        local cy = mm.to_screen(ic.y, ui.pan_y, ui.zoom, origin_y);
        if (cx + half >= origin_x and cx - half <= origin_x + view_w
            and cy + half >= origin_y and cy - half <= origin_y + view_h) then
            -- A dimmed marker is out of the subject of the view, so it does
            -- not take the cursor either: nothing to frame, nothing to open.
            local dim = icon_dim(ic);
            local hot = over_map and not dim
                and mouse_x >= cx - half and mouse_x <= cx + half
                and mouse_y >= cy - half and mouse_y <= cy + half;
            if (hot) then
                hot_ic = ic;
            end
            -- The gamepad's landing wears the same hover the cursor gives, so
            -- one thing on screen says what a press would act on.  It is not
            -- fed back as hot_ic: that is what a click acts on, and a click
            -- has to mean wherever the cursor actually is.  A marker faded
            -- back is not lit whatever the selection says, the same way it
            -- takes no cursor -- a stale selection left behind by the wheel is
            -- put right at the next press, not here.
            -- And exactly one of the two is lit: with the pad or the keys
            -- driving, a cursor parked over some other marker would otherwise
            -- leave two markers looking equally pressable.  The cursor's own
            -- hover comes back the moment it moves over the map again, which
            -- is what hands the map back to the mouse.
            local lit = ui.gp_active
                        and (not dim and ic == ui.gp_icon)
                        or (not ui.gp_active and hot);
            local tex = nil;
            if (lit) then
                tex = icon_texture((ic.file:gsub('_0%.png$', '_1.png')));
            end
            tex = tex or icon_texture(ic.file);
            if (tex ~= nil) then
                -- Grown only for the draw: the hit test above keeps the plain
                -- size, so the icon cannot swell out from under the cursor and
                -- flicker between the two states.
                local grow  = (lit and ic.group == HOT_GROUP)
                              and half * ICON_HOT or half;
                local id    = tonumber(ffi.cast('uint32_t', tex));
                local p0    = { cx - grow, cy - grow };
                local p1    = { cx + grow, cy + grow };
                local round = grow * 2 * ICON_ROUND;
                dl:AddImageRounded(id, p0, p1, { 0, 0 }, { 1, 1 },
                                   dim and COL_ICON_OFF or COL_ICON,
                                   round, ImDrawCornerFlags_All);
                if (ic.border ~= false) then
                    dl:AddRect(p0, p1, dim and COL_OUTLINE_DIM or COL_OUTLINE,
                               round, ImDrawCornerFlags_All, ICON_BORDER);
                end
                if (ic == ui.sel) then
                    dl:AddRect({ p0[1] - 2, p0[2] - 2 }, { p1[1] + 2, p1[2] + 2 },
                               COL_SELECT, round, ImDrawCornerFlags_All, ICON_BORDER);
                end

                if (ic.label ~= nil) then
                    local tw, th = text_size(ic.label);
                    outlined_text(dl, cx - tw / 2, cy - grow - th - LABEL_GAP,
                                  ic.label, dim);
                    -- The name sits above the icon, so its levels go under
                    -- it, where nothing else is drawn.
                    if (cfg.levels) then
                        LEVELS.draw(dl, cx, cy + grow + LABEL_GAP, ic.label, dim);
                    end
                end
            end
        end
      end
    end
    return hot_ic;
end

local ZOOM_PAD = 100;  -- map pixels of margin around the framed points

--[[
* Pulls the view all the way back out to the whole map, centred.  Below
* ZOOM_POINTS, so the overview markers are what is drawn: this is where the map
* starts and where a search with nothing left to show goes.
--]]
local function zoom_to_map(view_w, view_h)
    local map_w, map_h = map_size();
    ui.zoom  = mm.cover_zoom(map_w, map_h, view_w, view_h);
    ui.pan_x = (map_w * ui.zoom - view_w) / 2;
    ui.pan_y = (map_h * ui.zoom - view_h) / 2;
end

--[[
* Puts a map-pixel box in the middle of the viewport at the zoom that fits it,
* ZOOM_PAD of margin included.  The floor is ZOOM_POINTS, below which the zone
* points are not drawn at all, or the zoom that covers the viewport where that
* is higher; the ceiling is MAX_ZOOM, so a box of one point does not run away.
--]]
local function zoom_to_box(x0, y0, x1, y1, view_w, view_h)
    local map_w, map_h = map_size();
    local floor_z = math.max(ZOOM_POINTS, mm.cover_zoom(map_w, map_h, view_w, view_h));
    local fit = mm.fit_zoom(x1 - x0 + ZOOM_PAD * 2, y1 - y0 + ZOOM_PAD * 2,
                            view_w, view_h);
    ui.zoom  = mm.clamp(fit, floor_z, MAX_ZOOM);
    ui.pan_x = (x0 + x1) / 2 * ui.zoom - view_w / 2;
    ui.pan_y = (y0 + y1) / 2 * ui.zoom - view_h / 2;
end

--[[
* Frames every point 'want' accepts, on the map being shown.  Returns false
* when nothing is accepted, which leaves the view alone.
--]]
local function zoom_to_points(want, view_w, view_h)
    local x0, y0, x1, y1;
    for _, ic in ipairs(ICONS) do
        if (ic.time == ui.time and want(ic)) then
            x0 = math.min(x0 or ic.x, ic.x);
            y0 = math.min(y0 or ic.y, ic.y);
            x1 = math.max(x1 or ic.x, ic.x);
            y1 = math.max(y1 or ic.y, ic.y);
        end
    end
    if (x0 == nil) then
        return false;
    end
    zoom_to_box(x0, y0, x1, y1, view_w, view_h);
    return true;
end

--[[
* Frames every point whose group matches 'name', so clicking an overview marker
* opens the zone points it stands for.
--]]
local function zoom_to_group(name, view_w, view_h)
    if (not zoom_to_points(function(ic) return ic.group == name; end,
                           view_w, view_h)) then
        return false;
    end
    ui.focus = name;
    return true;
end

--[[
* Frames every zone point the search box matches, so a search lands on what it
* found instead of leaving it dimmed somewhere off screen.  Overview markers
* are left out: they stop being drawn at ZOOM_POINTS, which framing a match
* always passes, and a region marker sits nowhere near the zone it stands for.
*
* Any group focus is dropped on the way, since the search is the subject of the
* view now and a stale focus would dim the very points just framed.
*
* A forgiven spelling picks up the odd unrelated zone -- "juno" is a letter off
* "jung" as surely as it is off "jeuno" -- and one match on the far side of the
* world would frame the whole map rather than what was meant.  So a forgiven
* search frames the group holding the most of its matches, and only a forgiven
* one: a query spelled the way the map spells it frames everything it names,
* however far apart those are.  Every match stays lit either way.
*
* Nineteen of the region and nation names the overview carries -- Vollbow,
* Derfland, Zulkheim and the rest -- name no zone at all, so a search for one
* leaves no zone point to frame.  Those fall back to framing the zones the
* matched marker stands for, since the marker itself stops being drawn the
* moment framing passes ZOOM_POINTS: without it the view would sit wherever a
* shorter prefix had left it with every marker on it faded back.
--]]
local function zoom_to_search(view_w, view_h)
    -- Dropped up here rather than on the way out: a stale focus dims the very
    -- points a search frames, and it has to go whether or not one is found.
    ui.focus = nil;
    local q = search_query();
    local best;
    if (search_prep(q)) then
        local n = { };
        for _, ic in ipairs(ICONS) do
            if (ic.time == ui.time and not OVERVIEW[ic.group] and search_hit(ic)) then
                local g = ic.group or '';
                n[g] = (n[g] or 0) + 1;
                if (best == nil or n[g] > n[best]) then
                    best = g;
                end
            end
        end
    end
    if (zoom_to_points(function(ic)
            return not OVERVIEW[ic.group] and search_hit(ic)
                   and (best == nil or ic.group == best);
        end, view_w, view_h)) then
        return true;
    end

    -- No zone answers, so try the regions: a marker matched by its own name
    -- frames the zones underneath it.
    local region, any = { }, false;
    for _, ic in ipairs(ICONS) do
        if (OVERVIEW[ic.group] and ic.time == ui.time
            and label_hit(ic.label or '', q)) then
            region[ic.label] = true;
            any = true;
        end
    end
    if (any and zoom_to_points(function(ic)
            return not OVERVIEW[ic.group] and region[ic.group];
        end, view_w, view_h)) then
        return true;
    end

    -- Nothing on the map answers at all.  Back out to the whole of it, where
    -- the overview is drawn, rather than stranding the view inside the last
    -- match with everything on screen faded back.
    zoom_to_map(view_w, view_h);
    return false;
end

-- The map's own gamepad functions, and the table of callbacks the dispatch
-- reaches them through, hung off one name rather than standing as five locals
-- of their own.  This chunk runs a handful of names short of Lua's limit of 200
-- locals to a function, and five more do not fit; it is the shape SCALE.px is
-- already written in, so it is no stranger here than there.
-- ponytail: one table because the limit is the whole reason for it.  Split the
-- chunk into modules and these can go back to being plain locals.
--
-- The dispatch that decides whose a press is -- gpn.press, gpn.pad, gpn.key,
-- gpn.state and the two button tables they read -- lives in lib/gpnav.lua
-- instead, where the input tests can drive the real thing.  What is left here
-- is the half that needs the map: the list, the viewport and the draw.
local nav = { };

--[[
* The list, and where in it the selection sits.  A selection that is not on the
* list any more -- zoomed past, filtered out by the toggles or the search box,
* or never made at all -- restarts at the marker nearest the middle of the
* viewport, which is what puts the first press of a session on the centre-most
* nation and what recovers every stale one after that.
--]]
function nav.focus(view_w, view_h)
    -- Every marker the pad can land on right now: what is drawn, minus what
    -- is faded back -- the same two tests draw_icons puts a marker on the
    -- screen and under the cursor by.  Which tier that is answers itself,
    -- since the overview markers are the ones drawn below ZOOM_POINTS and the
    -- zone points the ones above it: zooming with the wheel moves the
    -- selection between tiers as surely as an A press does, with no separate
    -- level to keep in step with it.
    local list = { };
    for _, ic in ipairs(ICONS) do
        if (icon_visible(ic) and not icon_dim(ic)) then
            table.insert(list, ic);
        end
    end
    -- And every route a click would go into -- drawn, not faded back, its
    -- chart on disk -- at the middle of its line as last drawn.
    for _, h in ipairs(ROUTES.shown) do
        table.insert(list, h);
    end
    for i, ic in ipairs(list) do
        if (ic == ui.gp_icon) then
            return list, i;
        end
    end
    local i = gpn.nearest(list,
                          mm.to_map(view_w / 2, ui.pan_x, ui.zoom, 0),
                          mm.to_map(view_h / 2, ui.pan_y, ui.zoom, 0));
    ui.gp_icon = (i ~= nil) and list[i] or nil;
    return list, i;
end

--[[
* The mouse taking the map back off the pad.  Movement over the map or over the
* widget says the hand is on the mouse, and the cursor's own hover is what says
* where a click would land there, so the pad's highlights are put out rather
* than left arguing with it.
*
* Only the highlights: gp_from is the way back out of a marker, not something
* drawn, and the widget's row is kept as a number so its arithmetic still has
* one -- gp_active is what decides whether either is lit.  Only a press of a
* button the map or the widget reads sets that again, and the next pump seats
* a marker under it.
--]]
function nav.mouse(hovered)
    if (not hovered or not ui.ptr_moved) then
        return;
    end
    ui.gp_active = false;
    ui.gp_icon = nil;
    ui.gp_row  = nil;
end

--[[
* Acts on one queued press, at the frame that knows how big the viewport is.
*
* Nested the way the game's own menus are: the overview, the zone points inside
* one marker of it, and the warp list inside one of those.  A takes the next
* one down and B comes back up.  There is no level held anywhere, because the
* view already says which one it is on -- ui.focus is set exactly while a
* marker has been zoomed into, by a click as much as by an A press, so the two
* ways in share the one way out.
--]]
function nav.act(act, view_w, view_h)
    -- Select, Back, or minus: the toolbar's past/present switch.  Ahead of
    -- the menus, because it is about which map is drawn.  Held for the end of
    -- the frame the way a click on the switch is: set_time clears the zoom
    -- this frame is still drawing.
    if (act == 'time') then
        ui.next_time = (ui.time == 'present') and 'past' or 'present';
        return;
    end

    -- Inside even the warp list: while the favorites menu is up it is what
    -- every press is for, the same way a mouse click anywhere belongs to it
    -- rather than to what it is lying over.  A picks its one item, B and a
    -- second Y dismiss it, and everything else is swallowed so the list and
    -- the markers do not walk about behind it.
    if (ui.ctx ~= nil) then
        if (act == 'a') then
            fav_toggle(ui.ctx.key, ui.ctx.row);
        end
        if (act == 'a' or act == 'b' or act == 'y') then
            ui.ctx = nil;
        end
        return;
    end

    -- A zone map is a tier of its own, under the zone point it was gone into:
    -- the D-pad walks its markers, A sends, B comes back out to the world and
    -- LB and RB step its tabs.  Its panel is always up while it is, so the
    -- warp list's own handling below never sees it.
    if (ui.zone ~= nil) then
        ZONES.act(act, view_w, view_h);
        return;
    end

    -- The innermost tier first: with a warp list open it is what every press
    -- is for, and the markers underneath are not to move about behind it.
    -- The rows the panel is showing, or nil while it is shut: the same call
    -- it makes for itself.
    local rows = (ui.warp ~= nil) and warp_rows(ui.warp.label) or nil;
    if (rows ~= nil) then
        if (act == 'b') then
            ui.warp = nil;
            return;
        end
        if (act == 'y') then
            -- The pad's right-click: the favorites menu on the lit row, live
            -- or not, exactly as the mouse's second button opens it.  Hung off
            -- the row itself, out of the panel's own top-left, so it reads as
            -- belonging to what was pressed rather than to the last place the
            -- cursor happened to be.  Under the row rather than over it, the
            -- same as the mouse's: the row stays readable and the menu is the
            -- only thing a press can land on.  A list opened with the mouse
            -- lights no row yet, and a press with nothing to point at opens
            -- nothing.
            local r = (ui.gp_row ~= nil) and rows[ui.gp_row] or nil;
            if (r ~= nil) then
                ui.ctx = { x = ui.warp_px + POPUP_PAD * 2,
                           ry = ui.warp_py + ui.warp_pitch * (ui.gp_row - 1),
                           row_h = ui.warp_pitch,
                           fresh = true, key = ui.warp.label, row = r };
            end
            return;
        end
        -- Where the press leaves the lit row, and whether it is a send: the
        -- wrapping and the pulling back inside a list the toggles have emptied
        -- are gpnav's, so test_gpwarp.lua drives the real thing.
        local send;
        ui.gp_row, send = gpn.row(ui.gp_row, #rows, act);
        if (send) then
            -- The same two tests the row is coloured on: it travels only from
            -- the kind of NPC in reach, and only somewhere registered.  A row
            -- that fails either takes no press, exactly as it takes no click:
            -- the /uw would be turned down at the NPC, and a row that looks
            -- live but does nothing reads as a broken list.
            local r = rows[ui.gp_row];
            if (r ~= nil and r.type == ui.near_kind
                and (r.zid == nil or r.zid == ui.near_zid)
                and warp_known(ui.warp.label, r)) then
                local cmd = warp_cmd(ui.warp.label, r);
                if (cmd ~= nil) then
                    -- Which closes the map and the panel with it, the way
                    -- sending always has.
                    send_cmd(cmd);
                end
            end
        end
        return;
    end

    local list, i = nav.focus(view_w, view_h);

    if (act == 'a') then
        local ic = ui.gp_icon;
        if (ic == nil) then
            return;
        end
        if (OVERVIEW[ic.group]) then
            -- Into the marker's zone points, framed the way a click frames
            -- them.  The selection is dropped rather than carried down: the
            -- view has moved, so the next nav.focus lands on the centre-most
            -- point of what was just framed.  A marker standing for no zone
            -- points at all frames nothing and stays where it is, exactly as
            -- a click on it does.
            if (zoom_to_group(ic.label, view_w, view_h)) then
                ui.gp_from = ic;
                ui.gp_icon = nil;
            end
        else
            -- A zone with a map of its own glides into it, the same as a
            -- click does.  The selection moves onto its markers once it lands.
            if (ZONES.enter(ic, view_w, view_h)) then
                return;
            end
            -- A zone nothing warps to leaves the panel shut rather than
            -- opening an empty one, the same test the click makes.  Opened
            -- from the pad, so the top row is lit and A would send it.
            if (warp_rows(ic.label) ~= nil) then
                ui.warp   = ic;
                ui.gp_row = 1;
            end
        end
        return;
    end

    if (act == 'b') then
        if (ui.focus ~= nil) then
            -- Back out to the whole map with the marker that was zoomed into
            -- lit, so the way back in is one A press.  gp_from is nil when the
            -- view was framed by a search rather than by a marker, and then
            -- the selection restarts in the middle like any other stale one.
            zoom_to_map(view_w, view_h);
            ui.focus   = nil;
            ui.warp    = nil;
            ui.gp_icon = ui.gp_from;
            ui.gp_from = nil;
        else
            -- Already at the top, so B is what it is everywhere else in the
            -- game: the way out.  Escape does this for a keyboard, and a
            -- controller has nothing else that would.
            ui.is_open[1] = false;
        end
        return;
    end

    local j = gpn.step(list, i, act);
    if (j ~= nil) then
        ui.gp_icon = list[j];
    end
end

--[[
* Acts on the press waiting since the last frame, if there is one.  One slot
* rather than a queue: two presses inside a single 16 ms frame is not a
* sequence anybody means as one.  Two buttons under two fingers do land there
* -- the pad reports a state change an edge at a time, so a direction held
* while a face button is tapped arrives as two -- and the later of the pair is
* dropped where it arrives rather than queued.  Whichever the pad reported
* first is the one kept, and keeping the first rather than the last is what
* makes the drop safe -- every press that changes what is on screen changes it
* for the press behind it.  Keeping the last would act on a screen the player
* never saw: a D-pad press behind the B that shut the map would seat a
* selection on a window that is gone, and a Y behind the A that opened the
* warp list would hang its menu off the last panel's corner, since
* ui.warp_px/py are written by draw_warp_popup and by nothing else.  Dropping
* the later of the pair puts both out of reach rather than guarding against
* them: the press that would have run second never runs at all.
*
* B is the one press that takes the slot off another.  It is the way out of a
* map covering most of the screen and is swallowed from the client either way,
* so a back-out landing behind a D-pad press inside one frame has to act
* rather than go quiet -- see gpn.press, which exempts it from the wake for
* the same reason.  It is safe where a general last-wins is not: the press it
* displaces never ran, so the B still acts on the screen that was there when
* it was pressed.
*
* Then, for a pad only, the selection is seated if no press seated one: what
* keeps the highlight off the map of somebody using the mouse is gp_active,
* not the absence of a press.
--]]
function nav.pump(view_w, view_h)
    -- Cleared up front, so a press the frame below drops cannot come back on
    -- the frame after the one it was aimed at.
    local act = ui.gp_act;
    ui.gp_act = nil;
    if (act ~= nil) then
        nav.act(act, view_w, view_h);
    end
    -- A pad that is driving has no cursor to say where a press would land, so
    -- its marker is lit before it is pressed: on opening, and again on the
    -- frame A frames a nation and drops the selection that framed it.  Only
    -- where nothing is lit already, so the wheel and the mouse move the view
    -- without the selection chasing them.  On a zone map it is a marker's row
    -- that is lit rather than a point, and ZONES.seat leaves a lit one alone.
    if (ui.gp_active) then
        if (ui.zone ~= nil) then
            ZONES.seat(view_w, view_h);
        elseif (ui.gp_icon == nil) then
            nav.focus(view_w, view_h);
        end
    end
end

--[[
* Asks the server for the map markers, which it answers with the teleport masks
* among other things.  The same request the client makes for itself every time
* the in-game map is opened, and header-only: nine bits of id, seven of size in
* dwords, then a sync the client fills in.
*
* Sent on opening rather than waited for, since the masks otherwise only arrive
* on zoning in - the map would sit ungated for a whole session that never
* zoned, and would still be showing the state from before a Home Point was
* registered in the one that did.
--]]
-- 0x114 with one dword of size in the top bits is 0x314, little end first.
local function ask_for_masks()
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x114, { 0x14, 0x03, 0, 0 });
end

--[[
* Opens the map.  If it is already open the current zoom and pan are left
* alone, so repeated Home Point visits do not yank the view back to the default.
--]]
local function show()
    ui.is_open[1] = true;
    -- Raised over other addons' windows once on the way up, and never again:
    -- opening behind fancychat left the map unclickable, but a map that rose
    -- on every click would bury the favorites widget (see the flags at Begin).
    ui.raise_next = true;
    -- Asked for here rather than in the draw, so the box is handed the
    -- keyboard once on the way in instead of stealing it back every frame.
    ui.focus_next  = cfg.focus;
    ui.search_blur = false;
    -- Opening reads the world afresh on the next frame, whatever the toggles
    -- were left at when it was last up.
    ui.near_kind = false;
    ui.near_at   = 0;
    -- and re-anchors where the player is standing now, so the map does not
    -- close on the distance walked since the last time it was up.
    ui.open_x    = nil;
    ui.open_z    = nil;
    -- A menu left open from the last time the map was up would come back with
    -- it, hung over a panel that is no longer there.  Its veto goes with it,
    -- or the first frame back would have the panels deaf under a menu that is
    -- not there.
    ui.ctx       = nil;
    ui.ctx_hot   = false;
    -- The gamepad starts where the view does, which the first frame works out,
    -- and a press left over from the last time the map was up is not this
    -- one's: nothing is taken between the map closing and it opening again.
    ui.gp_icon   = nil;
    ui.gp_from   = nil;
    ui.gp_row    = nil;
    ui.gp_act    = nil;
    ask_for_masks();
end

--[[
* Send a favorite, if it is one that can travel.  A row that cannot takes no
* press, the same way a red row in the panel takes no click: the /uw would be
* turned down at the NPC, and a row that looks live but does nothing reads as
* a broken list.  The two tests are the ones draw_fav_list colours a row on: a
* row travels only from the kind of NPC it was saved off, and only to
* somewhere the player has registered.
--]]
function fw.send(f)
    if (f == nil or f.type ~= ui.near_kind or not warp_known(f.key, f)) then
        return;
    end
    local cmd = warp_cmd(f.key, f);
    if (cmd ~= nil) then
        send_cmd(cmd);
        -- The widget has been told what it was up for, so it gets out of the
        -- way: near_kind does not change until the zone does, so leaving it up
        -- would swallow A and B for the seconds the warp takes to resolve --
        -- exactly when the NPC's own menu might want them.  Walking off and
        -- back arms it again, the same as a B press does.
        ui.fw_hide = true;
    end
end

--[[
* What a press on one of the widget's rows does, by A or by a click: row i of
* the group panel when 'sub' is set, of the widget's own list otherwise.
* Cancel shuts the widget the way B does, handing back the arrows with it.  A
* zone group opens its panel with the cursor on the panel's top row, or shuts
* it again if it was the one already open.  Anything else is a favorite, and
* travels if it can.
--]]
function fw.pick(sub, i)
    if (sub) then
        local g = fw.group_open();
        fw.send(g and g.members[i]);
        return;
    end
    local f = fw.view()[i];
    if (f == nil) then
        return;
    end
    if (f.cancel) then
        ui.fw_hide = true;
        ui.fw_key  = false;
    elseif (f.members ~= nil) then
        if (ui.fw_grp == f.key) then
            ui.fw_grp = nil;
        else
            ui.fw_grp, ui.fw_sub = f.key, 1;
        end
    else
        fw.send(f);
    end
end

-- A: on the open group's panel while there is one, else on the list.
function fw.confirm()
    if (fw.group_open() ~= nil) then
        fw.pick(true, ui.fw_sub);
    else
        fw.pick(false, ui.fw_sel);
    end
end

--[[
* The five ways the dispatch in lib/gpnav.lua reaches back into the addon.
* Everything else it needs is a field of ui, which it is handed alongside this.
*
* Hung off nav rather than standing as a local of its own for the reason the
* rest of nav is, and written down here rather than up beside it because show
* and fw.confirm are declared above this point and nowhere earlier.
*
* chat_open is the one that is not a call into the map: the game's own chat
* line or a bazaar comment has the keyboard before anything here does, and
* asking is an Ashita call, which lib/gpnav.lua is kept clear of so the input
* tests can run outside the game.
--]]
nav.h = {
    show       = show,
    fw_confirm = fw.confirm,
    -- How many rows the D-pad walks: the open group's panel while one is open,
    -- else the widget's own list.
    fw_count   = function ()
        local g = fw.group_open();
        return g and #g.members or #fw.view();
    end,
    -- Whether the favorites are headed by Cancel, which F lands the arrows on.
    fw_cancel  = function ()
        return cfg.fw_cancel == true;
    end,
    chat_open  = function ()
        return bit.band(AshitaCore:GetChatManager():IsInputOpen(), 0x01) ~= 0;
    end,
};

--[[
* The favorites list itself, drawn once and used twice: the panel behind the
* heart and the gamepad widget's window put up the same rows, take the same
* clicks and reorder on the same drags.  Hand-drawn into whichever window's
* draw list is current rather than built out of ImGui items, because the panel
* is a rectangle laid over the map and lines its columns up by hand.
*
* Measuring is a call of its own because both callers need the size before
* they have anywhere to put it: the panel grows upwards out of the heart, and
* the widget's window sizes itself to whatever it is handed.  A list with
* nothing in it measures the one row of FAV_EMPTY instructions the panel draws
* in its place; the widget never sees that case, since an empty list takes it
* off screen before it measures anything.
*
* Measures fav_view unless handed a list of its own: the widget's, or the
* members of the zone group it has opened out.  'header', when given, is a
* title band above the rows: it widens the plate to the title and adds its
* height in 'head', and it is not a row.  'posw' is the grid-reference
* column's width, 0 for a list with none, for a caller lining two lists up.
--]]
local function fav_metrics(favs, pitch, header)
    favs        = favs or fav_view();
    pitch       = pitch or POPUP_ROW;
    local n     = #favs;
    local _, th = imgui.CalcTextSize('A');
    -- Columns: the warp type's icon, then the text.  An empty list is one row
    -- of instructions with neither, since there is nothing to travel on yet.
    local lab_x = (n > 0) and (POPUP_PAD + POPUP_ICON + POPUP_PAD) or POPUP_PAD;
    -- The grid reference is a column of its own, the way the warp popup lays
    -- it out, so every row's '(F-11)' lines up whatever it is hung off.  A
    -- list where no row carries one has no column at all.
    local textw = (n == 0)
                  and (imgui.CalcTextSize(ui.near_kind and FAV_NONE or FAV_EMPTY))
                  or 0;
    local posw  = 0;
    for _, f in ipairs(favs) do
        -- Parenthesised: CalcTextSize hands back a width and a height, and
        -- both would otherwise go into math.max.
        textw = math.max(textw, (imgui.CalcTextSize(fav_text(f))));
        local p = fav_pos(f);
        if (p ~= nil) then
            posw = math.max(posw, (imgui.CalcTextSize(p)));
        end
    end
    local pos_x = lab_x + textw + POPUP_PAD;
    local w     = ((posw > 0) and (pos_x + posw) or (lab_x + textw)) + POPUP_PAD;
    -- The title has a band of its own, so it widens the plate and leaves the
    -- columns where the rows put them.  It sits in the icon's column, so its
    -- width is measured from the plate's edge.
    local head = 0;
    if (header ~= nil and header ~= '') then
        w    = math.max(w, POPUP_PAD + (imgui.CalcTextSize(header)) + POPUP_PAD);
        head = th + ui.style.S(8);
    end
    return { n     = n,
             th    = th,
             lab_x = lab_x,
             pos_x = pos_x,
             posw  = posw,
             head  = head,
             pitch = pitch,
             w     = w,
             h     = head + pitch * math.max(n, 1) };
end

--[[
* Draws the list fav_metrics measured at px, py and takes its presses: hover,
* drag to reorder, click to travel.  Hands back the row the cursor is on, for
* whichever right-click menu the caller hangs off it.  In opts:
*
*   sel  - a row to keep lit whatever the cursor is doing, i.e. the widget's
*          D-pad landing.  The panel has no selection of its own.
*   veto - something lying over the list is eating its presses, so no row of
*          it hovers, drags or right-clicks while that is up.
*   grab - false to draw the rows and take nothing, which is what hands a
*          press to the window underneath instead.
*   rows - the list to draw and the slot each row sits in in cfg.favs, as
*   slot   fav_view hands them back; fav_view itself when not given.  A row
*          with no slot (Cancel) is never dragged or dropped on, and a zone
*          group, which carries 'members', drags all of them along with it.
*   id   - the list's name, for its button and its drags: the widget draws a
*          zone group's panel beside its own list in the one window.
*   click- what a click that did not drag does, handed the row's number;
*          unset, the row travels if it can.
*   header - a title drawn in the band m.head reserves above the rows.  Not a
*          row: the D-pad does not land on it, and a click there sends nothing.
*   clipped - the window drawn into is the list's own size, so the plate's
*          shadow goes on the background list instead of being clipped off.
*
* One drag at a time, in ui.fav_drag, tagged with the id of the list it
* started in so that only that list moves it.
--]]
local function draw_fav_list(px, py, m, mouse_x, mouse_y, opts)
    local dl      = imgui.GetWindowDrawList();
    local n, w, h = m.n, m.w, m.h;
    local sel     = opts.sel;
    local veto    = opts.veto;
    local id      = opts.id or '##ubermap_favs';
    local pitch   = m.pitch or POPUP_ROW;
    local st      = ui.style;

    -- The plate.  The widget's window is the list's own size, so its shadow
    -- goes on the background list or the window would clip it away; the
    -- heart's lies on the map it is drawn in.
    st.shadow(px, py, w, h, (not opts.clipped) and dl or nil);
    st.fill(dl, px, py, w, h, st.P.bg, st.S(5), 1);
    st.outline(dl, px, py, w, h, st.P.border, st.S(5), 1);

    -- The title band.  The rows start under it, so every y below is 'top'
    -- rather than the plate's own top.  A click on the title falls between
    -- the rows and hits none of them.
    local head = m.head or 0;
    local top  = py + head;
    if (head > 0 and opts.header ~= nil) then
        dl:AddText({ px + POPUP_PAD, py + (head - m.th) / 2 - st.lift(m.th) },
                   st.u32(st.P.text), opts.header);
    end

    -- Which row the cursor is on, read while drawing and acted on after: a
    -- drag reorders the list the loop is walking.
    local hot_i, hot_live, hot_lock, hot_fixed = nil, false, nil, false;
    -- Only a drag that started in this list is this list's to draw and move.
    local drag = ui.fav_drag;
    if (drag ~= nil and drag.id ~= id) then
        drag = nil;
    end
    -- Narrowed to the NPC in reach, so every row drawn here is one that can be
    -- sent from where the player is stood; raw is nil when it is not narrowed,
    -- and then a row's slot in the list is its slot in cfg.favs.
    local favs, raw = opts.rows, opts.slot;
    if (favs == nil) then
        favs, raw = fav_view();
    end
    local function slot(k)
        if (raw == nil) then
            return k;
        end
        return raw[k];
    end
    for i, f in ipairs(favs) do
        local ry = top + pitch * (i - 1);
        -- The same two tests the popup rows use: a favorite travels only from
        -- the kind of NPC it was saved off, and only to somewhere the player
        -- has registered.  A favorite can outlive neither, so both are asked
        -- again every frame rather than saved with the entry.  Cancel always
        -- reads live, and a zone group as registered while any row in it is.
        local live, known = f.type == ui.near_kind, true;
        if (f.cancel) then
            live = true;
        elseif (f.members ~= nil) then
            known = false;
            for _, g in ipairs(f.members) do
                known = known or warp_known(g.key, g);
            end
        else
            known = warp_known(f.key, f);
        end
        local over  = not veto
                      and mouse_x >= px and mouse_x <= px + w
                      and mouse_y >= ry and mouse_y < ry + pitch;
        if (over) then
            hot_i, hot_live = i, live and known;
            hot_lock = (not known) and lock_tip(f.key, f) or nil;
            hot_fixed = slot(i) == nil;
        end
        -- The selection, and the row under the cursor -- or while one is
        -- being dragged, the slot the cursor has carried it to rather than the
        -- one it was picked up from.  The selection eases in the accent's
        -- ground and bar, and takes no hover on top.
        local pointed = (drag ~= nil and drag.i == i) or (drag == nil and over);
        st.row(dl, id .. '.' .. i, px, ry, w, pitch, i == sel, pointed);
        local ty = ry + (pitch - m.th) / 2 - st.lift(m.th);

        -- Unlike a popup row, a favorite comes back off disk, so its type is
        -- only as good as the settings file: one no toggle names draws no icon
        -- rather than looking one up under a nil.  Cancel has no type at all.
        -- A maw names no toggle, having no map rows, but reads as Abyssea.
        local art = (f.type == 'maw') and WARP_ICON.abyssea
                    or (f.type ~= nil) and WARP_ICON[f.type] or nil;
        local tex, iw, ih;
        if (art ~= nil) then tex, iw, ih = icon_texture(art); end
        if (tex ~= nil) then
            local sc = math.min(POPUP_ICON / iw, pitch / ih);
            local ix = px + POPUP_PAD + (POPUP_ICON - iw * sc) / 2;
            local iy = ry + (pitch - ih * sc) / 2;
            dl:AddImage(tonumber(ffi.cast('uint32_t', tex)),
                        { ix, iy }, { ix + iw * sc, iy + ih * sc },
                        { 0, 0 }, { 1, 1 },
                        live and COL_ICON or COL_ICON_OFF);
        end
        -- Rose for a destination never registered, dim for one this NPC
        -- cannot send, text otherwise (white on the selection), the grid
        -- reference a step quieter.
        local col = (not known) and st.u32(st.P.rose)
                    or live and st.u32((i == sel) and st.P.white or st.P.text)
                    or st.u32(st.P.dim);
        dl:AddText({ px + m.lab_x, ty }, col, fav_text(f));
        local pos = fav_pos(f);
        if (pos ~= nil) then
            dl:AddText({ px + m.pos_x, ty },
                       (known and live) and st.u32(st.P.text2) or col, pos);
        end
    end
    -- Under the title, after the rows, so a lit first row does not paint
    -- over the line.
    if (head > 0 and opts.header ~= nil) then
        dl:AddLine({ px, top }, { px + w, top }, st.u32(st.P.line), 1);
    end
    if (n == 0) then
        dl:AddText({ px + m.lab_x, top + (pitch - m.th) / 2 - st.lift(m.th) },
                   st.u32(st.P.faint), ui.near_kind and FAV_NONE or FAV_EMPTY);
    end

    -- Same as the warp panel: one InvisibleButton over the whole thing so the
    -- press neither falls through to the map nor moves the window, with the
    -- hover tested as a rect rather than off the item.  It is also the last
    -- item either caller leaves behind, which is what a context popup hangs
    -- off.
    --
    -- A caller that wants the press can ask for a Dummy instead: it holds the
    -- same space open, so a window sized to its contents still comes out the
    -- size of the list, but takes no id and so leaves the press to the window
    -- it is drawn in.
    imgui.SetCursorScreenPos({ px, py });
    if (opts.grab == false) then
        imgui.Dummy({ w, h });
        return nil;
    end
    imgui.InvisibleButton(id, { w, h });
    local fav_hot = mouse_x >= px and mouse_x <= px + w
                    and mouse_y >= py and mouse_y <= py + h;
    -- Held on to through a drag as well as a hover: a row dragged past the
    -- ends of the list puts the cursor outside the list, which would otherwise
    -- hand the same press to the map and pan it.
    ui.hot = ui.hot or fav_hot or ui.fav_drag ~= nil;
    -- A drag left behind by a list that is no longer drawn -- a zone group
    -- shut mid-drag, say -- is dropped once the button is up, or ui.hot would
    -- hold the map deaf for good.  Kept through the release frame itself, for
    -- the list it belongs to if that is drawn later in it.
    if (ui.fav_drag ~= nil and drag == nil
        and not imgui.IsMouseDown(0) and not imgui.IsMouseReleased(0)) then
        ui.fav_drag = nil;
    end
    -- Why a red favorite does not travel.  Not while the pad or the keys are
    -- driving: the cursor is not what a press would land on then.
    if (hot_lock ~= nil and not veto and not ui.gp_active) then
        ui.style.tooltip(hot_lock);
    end

    if (drag ~= nil) then
        if (imgui.IsMouseDown(0)) then
            -- Held: the row rides to whichever slot the cursor is over, so the
            -- list reorders under the hand holding it.  Clamped to the list,
            -- since the cursor is free to leave it.  A row that cannot move,
            -- or a slot it cannot land on, leaves the list as it is.
            local j = mm.clamp(
                math.floor((mouse_y - top) / pitch) + 1, 1, n);
            if (j ~= drag.i and not drag.fixed and slot(j) ~= nil) then
                -- Down onto a zone group lands below the whole zone; up onto
                -- one lands above its first member, which is above all of it.
                local to = slot(j);
                if (j > drag.i and favs[j].members ~= nil) then
                    to = fw.drop_slot(favs[j], slot(j + 1));
                end
                -- A zone group moves every favorite folded into it.
                local f = favs[drag.i];
                if (f.members ~= nil) then
                    fw.reorder(f.slots, to);
                else
                    fav_reorder(slot(drag.i), to);
                end
                drag.i, drag.moved = j, true;
            end
        elseif (imgui.IsMouseReleased(0)) then
            -- Let go: one that moved is a reorder to write out, one that never
            -- left its row is a plain click, so it travels -- or does what
            -- the caller says a click does.  A row that cannot move -- Cancel,
            -- a maw, a homepoint of the zone the player is stood in -- has no
            -- drag to make, so one pulled off its row and let go elsewhere is
            -- a change of mind, the way a button let go of off itself is, and
            -- nothing is sent.
            local off = drag.fixed and hot_i ~= drag.i;
            if (drag.moved) then
                settings.save();
            elseif (opts.click ~= nil and not off) then
                opts.click(drag.i);
            elseif (drag.live and not off) then
                -- The saved entry carries every field warp_cmd reads, so it
                -- travels as the row it was taken from.
                local f   = favs[drag.i];
                local cmd = warp_cmd(f.key, f);
                if (cmd ~= nil) then
                    send_cmd(cmd);
                end
            end
            ui.fav_drag = nil;
        else
            -- The button came up while this list was not drawn, i.e. the map
            -- shut mid-drag.  The row keeps where it was dragged to; it just
            -- does not also travel.
            ui.fav_drag = nil;
        end
    elseif (ui.fav_drag == nil and imgui.IsMouseClicked(0) and hot_i ~= nil
            and ui.ctx == nil and not veto) then
        ui.fav_drag = { i = hot_i, live = hot_live, moved = false,
                        id = id, fixed = hot_fixed,
                        anchor_x = px, anchor_y = py };
    end
    return hot_i;
end

--[[
* The gamepad favorites widget.  It rides with the NPC, not the map: up the
* moment a Home Point, Survival Guide, Unity Concord, Abyssea teleporter,
* Whitegate's Runic Portal or Cavernous Maw is in reach, gone the moment it is not, whether or not the map
* is open.
*
* That is also the only time the xinput handler takes a button -- one
* condition, written here and read there, so the two cannot come apart and
* leave the D-pad swallowed with nothing on screen to drive.
--]]
local function draw_fav_widget()
    -- Narrowed to the NPC in reach, so a list with nothing this NPC can send
    -- takes the widget off screen the same way an empty one does.  The zone's
    -- own homepoints are not enough to hold it up: a player who never saved a
    -- Home Point never asked for the widget there, and it would take the A
    -- they press to open the crystal's own menu and warp them with it.
    local n = #fav_view();
    -- Only where it can be used -- stood at a warp NPC -- since the buttons it
    -- swallows are the game's everywhere else.  The map has nothing to do with
    -- it: walking up to a crystal is what puts it on screen, and the present
    -- handler polls the world on the frames the map is shut for exactly that.
    -- near_kind is a warp type, nil for no NPC in reach, or false before the
    -- first poll: both of the last two are falsy, so one test covers them.
    local on = cfg.widget and n > 0 and not ui.fw_hide and ui.near_kind;
    if (not on) then
        ui.fw_on, ui.fw_shown = false, false;
        -- A menu left open by a widget going off screen is gone with it, so
        -- the veto goes too: a stale one leaves the rows deaf on the way back.
        ui.fw_ctx = false;
        -- And a zone group opened out goes with the list it hung off.
        ui.fw_grp = nil;
        -- The arrows go back to the player with the list they were walking:
        -- a widget off screen holding the movement keys is a character that
        -- will not walk, with nothing on screen to say why.
        ui.fw_key = false;
        -- Walking off the NPC is what clears a dismissal: B puts the widget
        -- away for this visit, not for good.
        if (not ui.near_kind) then
            ui.fw_hide = false;
        end
        return;
    end
    ui.fw_on  = true;
    -- The list as the widget lists it: the zone's homepoints, then Cancel
    -- where the config panel asks for it, then zones folded into a row apiece.
    -- fw.view records where the favorites start, which the reset below lands on.
    local rows, slots = fw.view();
    local home = ui.fw_home or 1;
    -- Ticking either checkbox, or a zone line that changes how many homepoints
    -- sit above the favorites, reshapes the list under a highlight that is
    -- only a row number.  Reset the way the widget's first frame does, or the
    -- next A lands on a different zone.  Remembered here rather than shifted,
    -- since grouping does not move every row by one.
    if (ui.fw_shown
        and (ui.fw_opt_cancel ~= cfg.fw_cancel
             or ui.fw_opt_group ~= cfg.fw_group
             or ui.fw_at_zone ~= ui.fw_zone_n)) then
        ui.fw_sel = home;
        ui.fw_grp = nil;
    end
    ui.fw_opt_cancel = cfg.fw_cancel;
    ui.fw_opt_group  = cfg.fw_group;
    ui.fw_at_zone    = ui.fw_zone_n;

    -- Asked for once, on the frame it comes up, and never again.  Ashita gives
    -- every addon the one ImGui context, and focusing a window closes every
    -- popup standing over it -- so a window that asks each frame spends the
    -- whole visit shutting other addons' combos and menus the moment they open,
    -- and its own along with them.
    --
    -- What used to make that per-frame ask look necessary was the map burying
    -- this on a click; the map carries NoBringToFrontOnFocus now, so a click
    -- down there leaves the stack alone and one ask on the way up holds.
    --
    -- The selection starts where the favorites do, which is Cancel where there
    -- is one, and with no group opened out.  The zone's homepoints are the
    -- rows above that, so the first Up walks them and the first Down walks the
    -- favorites.  A press made out of habit on the way up to the NPC then
    -- shuts the widget, where Cancel is on, rather than warping anywhere.
    if (not ui.fw_shown) then
        ui.fw_shown = true;
        ui.fw_sel   = home;
        ui.fw_grp   = nil;
        imgui.SetNextWindowFocus();
    end
    -- Before the list draws the highlight.  Lands fw_sel on the open zone, or
    -- on the plain row left when that group has collapsed, so the row the
    -- list paints is the one B will return to.
    fw.group_open();
    ui.fw_sel = mm.clamp(ui.fw_sel, 1, #rows);

    local display = imgui.GetIO().DisplaySize;
    imgui.SetNextWindowPos({ UI_MARGIN, display.y * 0.5 }, ImGuiCond_FirstUseEver);
    -- No title bar, no ground and no border: the list draws its own panel,
    -- background and outline, and a window drawing its own around that is the
    -- second border and the margin of dead space outside it.  Sized to
    -- whatever the list needs, which with no padding is the list exactly.
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar,
                          ImGuiWindowFlags_NoBackground,
                          ImGuiWindowFlags_AlwaysAutoResize,
                          ImGuiWindowFlags_NoScrollbar,
                          ImGuiWindowFlags_NoScrollWithMouse);
    -- And moved the way the map is moved: a drag on a row belongs to the list
    -- and reorders it, so the window stays put unless shift is held.  With no
    -- padding there is no empty part of it left to drag by either, so shift
    -- also hands the list's own space back to the window below.
    local shift = imgui.GetIO().KeyShift;
    if (not shift) then
        flags = bit.bor(flags, ImGuiWindowFlags_NoMove);
    end

    --[[
    * Right-click a row for the same one-item menu the map's panel offers.  An
    * ImGui popup rather than the hand-drawn menu draw_ctx_menu puts up: that
    * one is drawn into the map window, which this window stands in front of.
    * It hangs off the InvisibleButton the list just drawn left behind, so it
    * is asked for straight after each list, and acts on f -- the row the
    * right-click just moved that list's selection to.  Neither Cancel, a
    * zone group, a maw, nor a homepoint of the zone the player is stood in
    * offers it: the first two are not favorites, a maw's row is MAW_FAV,
    * made for the visit rather than saved, and a zone homepoint is listed
    * whether or not it was saved, so the menu would put it onto the list.
    *
    * Placed under that row rather than at the cursor, the same as the map's
    * menu and for the same reason: a menu lying over the row it came from
    * puts its item and that row under the one click.  The rows stand down
    * while it is up as well -- an ImGui popup blocks its own items from the
    * ones below, but these rows are hand-tested rects and know nothing of it.
    *
    * Behind the same shift test as the popup, or the position is set for a
    * popup that is never begun: Ashita shares one ImGui context across every
    * addon, and a pending NextWindowPos nothing consumes lands on whatever
    * window Begins next in the frame.
    --]]
    local function menu(pid, f, x, y)
        -- A zone homepoint is not a favorite.  The menu only removes, so
        -- offering it here would either take a saved copy off the list below
        -- or, where none is saved, add one under a label that says remove.
        if (shift or f == nil or f.cancel or f.members ~= nil
            or f.type == 'maw' or f.here) then
            return;
        end
        imgui.SetNextWindowPos({ x, y });
        if (imgui.BeginPopupContextItem(pid)) then
            ui.fw_ctx = true;
            -- A popup list's size, a step under the rows it hangs off.
            local face_on = ui.style.push('text', ui.style.S(ui.style.BODY - 1));
            if (imgui.MenuItem('Remove point from favorites list')) then
                -- One shorter from here: the selection is clamped back onto
                -- the list at the top of the next draw, and an emptied list
                -- takes the widget down with it.
                fav_toggle(f.key, f);
            end
            if (face_on) then
                ui.style.pop();
            end
            imgui.EndPopup();
        end
    end

    -- Segoe, at the body size, for as long as this window draws.  The row
    -- grows with it so a tall screen does not clip the line.  Popped below,
    -- after End, so the map drawn later in the frame is not left on it.
    local font_px = ui.style.S(ui.style.BODY);
    local pitch = math.max(POPUP_ROW, font_px + ui.style.S(8));
    local face_on = ui.style.push('text', font_px);
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 0, 0 });
    -- 'true' rather than nil for the open flag: Ashita's binding reads a nil
    -- there as the two-argument Begin and throws the flags away, which puts
    -- back the title bar and the resize grip this is meant to be without.
    if (imgui.Begin('UberMap Favorites##ubermap_fw', true, flags)) then
        -- The same rows as the heart's list.  No empty text, since a list
        -- with nothing in it took the widget down above.  At a Home Point the
        -- zone's homepoints are a plate of their own, headed by the zone's
        -- name, with a gap under it before the favorites.
        local zone_n = ui.fw_zone_n or 0;
        local title = (zone_n > 0 and rows[1] ~= nil and rows[1].here)
                      and rows[1].key or nil;
        local function slice(a, b)
            local r, s = T{ }, T{ };
            for i = a, b do
                local k = i - a + 1;
                r[k], s[k] = rows[i], slots[i];
            end
            return r, s;
        end
        -- slice hands back the rows and their slots.  An and/or keeps only
        -- the first, so each pair is taken on its own line.  A nil slot is a
        -- row that does not move: the zone's homepoints, and Cancel.  There
        -- is always a favorite under the zone rows, since none would have
        -- taken the widget down above.
        local zrows, zslots;
        local frows, fslots = rows, slots;
        if (title) then
            zrows, zslots = slice(1, zone_n);
            frows, fslots = slice(zone_n + 1, #rows);
        end
        local mouse_x, mouse_y = imgui.GetMousePos();
        local px, py = imgui.GetCursorScreenPos();
        -- A cursor moving over the widget hands it to the mouse, whose own
        -- hover then says which row a click would send; the pad's row is drawn
        -- again from the next press of one.
        nav.mouse(imgui.IsWindowHovered(
            bit.bor(ImGuiHoveredFlags_ChildWindows, ImGuiHoveredFlags_RectOnly)));
        -- The veto is last frame's: the popups are submitted after the lists
        -- they hang off, so the rows underneath learn one is up a frame late.
        local veto = ui.fw_ctx;
        ui.fw_ctx = false;
        local zm = title and fav_metrics(zrows, pitch, title) or nil;
        local fm = fav_metrics(frows, pitch);
        -- One column: the grid references line up across both plates, and
        -- the narrower plate takes the wider one's width, so the gap between
        -- them reads as a break in a single list.  A plate with no grid
        -- reference has no column to line up.
        if (zm ~= nil) then
            if (zm.posw > 0 and fm.posw > 0) then
                local pos_x = math.max(zm.pos_x, fm.pos_x);
                zm.w = math.max(zm.w, pos_x + zm.posw + POPUP_PAD);
                fm.w = math.max(fm.w, pos_x + fm.posw + POPUP_PAD);
                zm.pos_x, fm.pos_x = pos_x, pos_x;
            end
            local wide = math.max(zm.w, fm.w);
            zm.w, fm.w = wide, wide;
        end
        local function note(id, hot, base)
            local drag = ui.fav_drag;
            if (drag ~= nil and drag.id == id) then
                ui.fw_sel = drag.i + base;
            elseif (hot ~= nil
                    and (imgui.IsMouseClicked(0) or imgui.IsMouseClicked(1))) then
                ui.fw_sel = hot + base;
            end
        end
        -- A click does what A does, so Cancel shuts the widget and a zone
        -- group opens its panel whichever hand chose it.
        if (zm ~= nil) then
            local zsel = (ui.gp_active and ui.fw_sel <= zone_n) and ui.fw_sel or nil;
            local zhot = draw_fav_list(px, py, zm, mouse_x, mouse_y,
                                       { sel    = zsel,
                                         grab   = not shift,
                                         veto   = veto,
                                         rows   = zrows,
                                         slot   = zslots,
                                         header = title,
                                         clipped = true,
                                         id     = '##ubermap_fw_zone',
                                         click  = function (i) fw.pick(false, i); end });
            note('##ubermap_fw_zone', zhot, 0);
        end
        -- The break.  Two plates, and the window's own ground is clear, so
        -- the gap between them is the separation.
        local section_gap = POPUP_GAP * 2;
        local fav_y = (zm ~= nil) and (py + zm.h + section_gap) or py;
        local fbase = (zm ~= nil) and zone_n or 0;
        local fsel = ui.gp_active and (ui.fw_sel - fbase) or nil;
        if (fsel ~= nil and (fsel < 1 or fsel > #frows)) then
            fsel = nil;
        end
        local hot_i = draw_fav_list(px, fav_y, fm, mouse_x, mouse_y,
                                    { sel   = fsel,
                                      grab  = not shift,
                                      veto  = veto,
                                      rows  = frows,
                                      slot  = fslots,
                                      clipped = true,
                                      id    = '##ubermap_fw_list',
                                      click = function (i) fw.pick(false, i + fbase); end });
        -- Mouse and D-pad share the one selection: a press of either button
        -- on a row moves it there, and a row dragged up or down the list
        -- carries the selection along with it.  A click puts the pad's
        -- highlight out, so the A after one lights the row it left and the A
        -- after that is what sends it.
        note('##ubermap_fw_list', hot_i, fbase);
        -- The right-click menu in the same palette.  Header* is what MenuItem
        -- lights with.  Hung under the row in whichever plate it sits in.
        local pop_c, pop_v = ui.style.push_popup();
        local menu_y = fav_y + fm.pitch * (ui.fw_sel - fbase) + POPUP_GAP;
        if (zm ~= nil and ui.fw_sel <= zone_n) then
            menu_y = py + (zm.head or 0) + zm.pitch * ui.fw_sel + POPUP_GAP;
        end
        menu('##ubermap_fw_ctx', rows[ui.fw_sel], px, menu_y);

        -- The zone group opened out, as a second list to the right of the
        -- favorites with its top row level with the zone's own.  Asked for
        -- after the click above, so a group opened by it is drawn the same frame.
        local grp, gi = fw.group_open();
        if (grp ~= nil) then
            ui.fw_sub = mm.clamp(ui.fw_sub, 1, #grp.members);
            local gm = fav_metrics(grp.members, pitch);
            local gx = px + fm.w + POPUP_GAP;
            local gy = fav_y + fm.pitch * (gi - fbase - 1);
            -- The panel is anchored on the group's first member, so a drag
            -- that moves that member past another zone moves gi, and the panel
            -- with it, under a cursor that has not.  The next frame then
            -- reorders whichever member that lands on.  Hold the panel where
            -- the drag started until the button comes up.  The slot list stays
            -- live: fav_reorder shifts saved indexes, so the slots from the
            -- first frame would point at a different favorite.
            local held = ui.fav_drag;
            if (held ~= nil and held.id == '##ubermap_fw_grp'
                and held.anchor_y ~= nil) then
                gx, gy = held.anchor_x, held.anchor_y;
            end
            local sub_i = draw_fav_list(gx, gy, gm, mouse_x, mouse_y,
                                        { sel   = ui.gp_active and ui.fw_sub or nil,
                                          grab  = not shift,
                                          veto  = veto,
                                          rows  = grp.members,
                                          slot  = grp.slots,
                                          clipped = true,
                                          id    = '##ubermap_fw_grp',
                                          click = function (i) fw.pick(true, i); end });
            local drag = ui.fav_drag;
            if (drag ~= nil and drag.id == '##ubermap_fw_grp') then
                ui.fw_sub = drag.i;
            elseif (sub_i ~= nil
                    and (imgui.IsMouseClicked(0) or imgui.IsMouseClicked(1))) then
                ui.fw_sub = sub_i;
            end
            menu('##ubermap_fw_grp_ctx', grp.members[ui.fw_sub],
                 gx, gy + gm.pitch * ui.fw_sub + POPUP_GAP);
        end
        ui.style.pop_popup(pop_c, pop_v);
    end
    imgui.End();
    imgui.PopStyleVar();
    if (face_on) then
        ui.style.pop();
    end
end

--[[
* draw_map's panels live out here rather than inside it, and take the viewport
* they draw into as arguments.  Not for tidiness: Lua caps a function at 60
* upvalues, and one function holding every constant and helper the whole map
* view touches runs into that ceiling.  A panel of its own reaches for only
* what it draws.
--]]

local function draw_favs(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h)
    -- The widget lists the same favorites in a window of its own, so the heart
    -- and the panel behind it stand down while it is on rather than putting
    -- one list on screen twice.  The panel is shut as well as hidden, so
    -- turning the widget back off does not bring a stale one back up.
    if (cfg.widget) then
        ui.favs_open = false;
        return;
    end

    -- Favorites, pinned to the bottom-left corner opposite Multisend.  The
    -- heart opens and shuts the list; the list itself grows upwards from it,
    -- so the heart stays where it was put however long the list gets.
    local fav_y = view_h - UI_MARGIN - row_h;
    if (icon_button('favs', FAV_ICON, UI_MARGIN, fav_y, row_h,
                    ui.favs_open and COL_MSS_ON or COL_MSS_OFF,
                    ui.favs_open and 'Hide favorites' or 'Show favorites')) then
        ui.favs_open = not ui.favs_open;
    end

    if (ui.favs_open) then
        -- The list the widget also puts up, drawn over the map: rows, hover,
        -- drag to reorder and click to travel are all draw_fav_list's.  The
        -- face is popped before the menu below, which sets its own.
        local st      = ui.style;
        local font_px = st.S(st.BODY);
        local pitch   = math.max(POPUP_ROW, font_px + st.S(8));
        local face_on = st.push('text', font_px);
        local m  = fav_metrics(nil, pitch);
        local px = origin_x + UI_MARGIN;
        -- Clamped so a list longer than the viewport tucks against the top
        -- edge rather than running off it.
        local py = mm.clamp_box(origin_y + fav_y - POPUP_GAP - m.h,
                                m.h, origin_y, view_h);
        -- A warp popup lying over this panel eats its presses, the same way
        -- one over a toggle does: the popup is anchored on a marker, which can
        -- put it in this corner.  Read a frame late, which is harmless since
        -- neither panel moves while it is open.
        local hot_i = draw_fav_list(px, py, m, mouse_x, mouse_y,
                                    { veto = ui.warp_hot or ui.ctx_hot });
        if (face_on) then
            st.pop();
        end

        -- Right-click a listed favorite to take it back off the list, the
        -- same menu that put it on.  Hung under the row rather than at the
        -- cursor: a menu lying over the row it was opened on puts its item and
        -- that row under the one click, which reads as picking both.  Rows are
        -- pitch apart from the panel's top, so the hot row's bottom edge is
        -- its own index times the pitch.  None at a maw, whose one row is not
        -- on the list: its menu would offer to add a second.
        if (imgui.IsMouseClicked(1) and hot_i ~= nil and not ui.warp_hot
            and ui.near_kind ~= 'maw') then
            local f = fav_view()[hot_i];
            ui.ctx = { x = mouse_x, ry = py + pitch * (hot_i - 1), row_h = pitch,
                       fresh = true, key = f.key, row = f };
        end
    end
end

--[[
* The warp list for the zone point that was clicked.  See draw_favs above for
* why it is out here.
--]]
local function draw_warp_popup(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y)
    -- Warp list for the zone point that was clicked, drawn after everything
    -- else so it lands on top of it.  Rows are read out in the order the
    -- data gives them, and clicking one sends its /uw.  No title row: the
    -- marker it hangs off already names the zone.
    --
    -- On a zone map it is that zone's own panel instead: docked under the tabs
    -- rather than hung off a marker, grouped under a header per sheet, and tied
    -- to the markers on the art -- a row under the cursor lights its marker,
    -- and the marker under the cursor lights its row.
    if (ui.warp ~= nil) then
        local zone = (ui.zone ~= nil and ui.zone.ic == ui.warp) and ui.zone or nil;
        local rows, on, heads;
        if (zone ~= nil) then
            rows, on, heads = ZONES.rows(zone);
            zone.row_hot = nil;
            zone.row_y   = { };
        else
            rows = warp_rows(ui.warp.label);
        end
        heads = heads or { };
        if (rows == nil) then
            -- the toggles emptied it while it was open
            ui.warp   = nil;
            ui.gp_row = nil;
        else
            local st      = ui.style;
            local pdl     = imgui.GetWindowDrawList();
            -- Segoe at the body size, same as the favorites widget. Popped
            -- before the button below, so the menu drawn after this panel
            -- is not left on it. The row grows with the face.
            local font_px = st.S(st.BODY);
            local pitch   = math.max(POPUP_ROW, font_px + st.S(8));
            local face_on = st.push('text', font_px);
            local _, th   = imgui.CalcTextSize(ui.warp.label);
            -- The grid reference is a column of its own, so every row's
            -- label starts at one x and every '(F-11)' at another.
            local labw, posw = 0, 0;
            for _, r in ipairs(rows) do
                -- Parenthesised: CalcTextSize hands back a height as well, and
                -- last in an argument list both of them would expand into the
                -- max.
                labw = math.max(labw, (imgui.CalcTextSize(r.label)));
                if (r.pos ~= nil) then
                    posw = math.max(posw, (imgui.CalcTextSize(r.pos)));
                end
            end
            local lab_x = POPUP_PAD * 2 + POPUP_ICON;
            local pos_x = lab_x + labw + POPUP_PAD;
            local w     = ((posw > 0) and (pos_x + posw) or (lab_x + labw))
                          + POPUP_PAD;
            -- Where each row starts below the panel's top.  A sheet's header
            -- takes a row's height of its own, above the first row on it.
            local ys, y = { }, 0;
            for i = 1, #rows do
                if (heads[i] ~= nil) then
                    y = y + pitch;
                    w = math.max(w, ZONES.head_w(zone, heads[i]) + POPUP_PAD * 4);
                end
                ys[i] = y;
                y = y + pitch;
            end
            local h = y;

            local px, py;
            if (zone ~= nil) then
                -- Docked down the left under the tabs, where it stays: the
                -- view moves under it and the markers are what move.
                px = origin_x + UI_MARGIN;
                py = mm.clamp_box(origin_y + (zone.dock_y or 0), h, origin_y, view_h);
            else
                -- Hung under the marker and clamped both ways, so a point
                -- near an edge does not push the panel off the viewport.
                local half = SCALE.px(ui.warp) / 2;
                px = mm.clamp_box(
                    mm.to_screen(ui.warp.x, ui.pan_x, ui.zoom, origin_x) - w / 2,
                    w, origin_x, view_w);
                py = mm.clamp_box(
                    mm.to_screen(ui.warp.y, ui.pan_y, ui.zoom, origin_y) + half + POPUP_GAP,
                    h, origin_y, view_h);
            end
            -- Kept for the pad: Y hangs the favorites menu off the lit row,
            -- and the row's place on screen is this corner plus its pitch.
            ui.warp_px, ui.warp_py, ui.warp_pitch = px, py, pitch;

            st.plate(pdl, px, py, w, h);
            -- hot_row is the row a left-click would send, so it is only
            -- ever a live one; hot_any is the row under the cursor whether
            -- it is live or not, which is what the right-click menu goes
            -- on - a destination can be favorited from anywhere, not only
            -- from in front of the NPC that travels to it.
            -- hot_lock is the tooltip a red row under the cursor should show,
            -- saying why that row will not travel.
            -- hot_ry is where hot_any's row starts, so the right-click menu
            -- can be hung under it rather than over it.
            local hot_row, hot_any, hot_lock, hot_ry = nil, nil, nil, nil;
            for i, r in ipairs(rows) do
                local ry = py + ys[i];
                if (heads[i] ~= nil) then
                    st.heading(pdl, px + POPUP_PAD * 2, ry - pitch / 2,
                               ZONES.name(zone, heads[i]), w - POPUP_PAD * 4);
                end
                if (zone ~= nil) then
                    zone.row_y[i] = ry;
                end
                -- A row only travels from the kind of NPC the player is
                -- stood at, so one of another kind is drawn dim and takes
                -- no hover or press.  Listed rather than dropped: the row
                -- says the destination exists and what to walk up to.
                -- ui.near_kind is false before the first poll and nil while
                -- nothing is in reach; neither is a type, so both read as
                -- out of reach.
                -- A row carrying a 'zid' -- a conflux -- also wants the player
                -- inside that zone, since the eight of them share one NPC name
                -- and every Abyssea area has its own set.  Still listed from
                -- Vana'diel, dim, so the panel says where they are before the
                -- trip in; the widget drops them instead.
                local live = r.type == ui.near_kind
                             and (r.zid == nil or r.zid == ui.near_zid);
                -- A destination the player has never stood at is refused at
                -- the NPC whether or not they are in front of one, so it is
                -- drawn red and takes no press either.
                local known = warp_known(ui.warp.label, r);
                -- The hover is drawn straight into the list rather than
                -- coming off an ImGui item, for the same reason the click
                -- below is tested by hand: the panel is one InvisibleButton.
                -- The right-click menu is drawn over this panel and hangs off
                -- one of its own rows, so a row under it takes neither the
                -- hover nor either button: the menu is what the cursor is on.
                local over = not ui.ctx_hot
                             and mouse_x >= px and mouse_x <= px + w
                             and mouse_y >= ry and mouse_y < ry + pitch;
                if (over) then
                    hot_any  = r;
                    hot_ry   = ry;
                    hot_lock = (not known) and lock_tip(ui.warp.label, r) or nil;
                    -- The marker this row stands for lights next frame.  A
                    -- row on another sheet brings that tab forward first, so
                    -- the marker it lights is one on screen.
                    if (zone ~= nil) then
                        zone.row_hot = i;
                        if (on[i] ~= nil and on[i] ~= zone.si) then
                            ZONES.sheet(on[i]);
                        end
                    end
                end
                -- The gamepad's landing, lit while the pad is what is
                -- driving the map, the way the favorites widget lights its own
                -- selection.  Out while the mouse has it, which lights the row
                -- under the cursor and nothing else.  The pad's row eases in
                -- the accent's ground and bar and takes no hover on top.
                local pointed = live and known and over;
                local chosen  = ui.gp_active and i == ui.gp_row;
                -- The marker under the cursor wears its row the hover band,
                -- live or not: it says which row it is, not that it will go.
                local linked  = zone ~= nil and zone.hot_i == i;
                st.row(pdl, '##ubermap_warps.' .. i, px, ry, w, pitch, chosen,
                       pointed or linked);
                if (pointed) then
                    hot_row = r;
                end
                local tex, iw, ih = icon_texture(WARP_ICON[r.type]);
                if (tex ~= nil) then
                    -- The art is not square, so fit it into the icon column
                    -- by its own aspect and centre the slack.
                    local sc = math.min(POPUP_ICON / iw, pitch / ih);
                    local ix = px + POPUP_PAD + (POPUP_ICON - iw * sc) / 2;
                    local iy = ry + (pitch - ih * sc) / 2;
                    pdl:AddImage(tonumber(ffi.cast('uint32_t', tex)),
                                 { ix, iy }, { ix + iw * sc, iy + ih * sc },
                                 { 0, 0 }, { 1, 1 },
                                 live and COL_ICON or COL_ICON_OFF);
                end
                local ty  = ry + (pitch - th) / 2 - st.lift(th);
                -- Rose first: a destination nobody has registered will not
                -- travel whether or not it was saved, and that is the thing
                -- worth knowing.  Then teal for a row already on the list, so
                -- the panel says what is saved without opening the heart.
                -- Asked per row per frame like the two tests above it, since a
                -- Y press on the row underneath can save one while this panel
                -- is on screen.
                local col = (not known) and st.u32(st.P.rose)
                            or (fav_index(ui.warp.label, r) ~= nil)
                               and st.u32(st.P.teal)
                            or live and st.u32(chosen and st.P.white or st.P.text)
                            or st.u32(st.P.dim);
                pdl:AddText({ px + lab_x, ty }, col, r.label);
                if (r.pos ~= nil) then
                    pdl:AddText({ px + pos_x, ty }, col, r.pos);
                end
            end
            if (face_on) then
                st.pop();
            end

            -- An InvisibleButton over the panel takes the press, so it
            -- neither falls through to the map nor starts a window move.
            -- The hover test is the rect and not IsItemHovered: ImGui gives
            -- hover to the first item that claims it, and the toolbar row is
            -- submitted before this one.  Feeding ui.hot keeps the map
            -- from panning or zooming underneath; a click anywhere else
            -- closes the panel.
            imgui.SetCursorPos({ px - origin_x, py - origin_y });
            imgui.InvisibleButton('##ubermap_warps', { w, h });
            local warp_hot = mouse_x >= px and mouse_x <= px + w
                             and mouse_y >= py and mouse_y <= py + h;
            ui.hot = ui.hot or warp_hot;
            ui.warp_hot = warp_hot;
            -- Straight from the panel's own button rather than through
            -- item_tip, which vetoes on this very panel lying over things.
            if (hot_lock ~= nil and not ui.gp_active) then
                st.tooltip(hot_lock);
            end
            -- A click while the right-click menu is up belongs to the menu,
            -- which is drawn after this and reads the same press.  Without
            -- the guard, picking an item would close the panel out from
            -- under it as a click landing outside the panel's rect.
            if (imgui.IsMouseClicked(0) and ui.ctx == nil) then
                if (not warp_hot) then
                    -- A docked panel stays put: a click off it is for the
                    -- zone's markers, or the start of a pan.
                    if (zone == nil) then
                        ui.warp = nil;
                    end
                elseif (hot_row ~= nil) then
                    local cmd = warp_cmd(ui.warp.label, hot_row);
                    if (cmd ~= nil) then
                        send_cmd(cmd);
                    end
                end
            end
            -- Right-click opens the favorites menu on the row under the
            -- cursor, live or not.  Under that row rather than at the cursor,
            -- so the menu's item and the row it came from are never both under
            -- the same click.
            if (imgui.IsMouseClicked(1) and hot_any ~= nil) then
                ui.ctx = { x = mouse_x, ry = hot_ry, row_h = pitch, fresh = true,
                           key = ui.warp.label, row = hot_any };
            end
        end
    end
    if (ui.warp == nil) then
        ui.warp_hot = false;
    end
end

--[[
* The favorites right-click menu.  See draw_favs above for why it is out here.
--]]
local function draw_ctx_menu(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y)
    -- Out unless the block below puts it back: a menu that is not up is not
    -- over anything, and a stale one would leave the panels underneath deaf.
    ui.ctx_hot = false;
    -- The right-click menu, drawn after both panels so it lands on top of
    -- whichever one it was opened from.  Hand-drawn like they are rather
    -- than an ImGui popup: the panels are one InvisibleButton each and have
    -- no per-row item for a popup to hang off.
    if (ui.ctx ~= nil) then
        local st    = ui.style;
        local cdl   = imgui.GetWindowDrawList();
        local text  = (fav_index(ui.ctx.key, ui.ctx.row) ~= nil)
            and 'Remove point from favorites list'
            or 'Add point to favorites list';
        -- An ImGui popup's look, drawn by hand: the popup ground and edge,
        -- its padding, Segoe a step under the rows it hangs off, and the
        -- item lit in the hover band.
        local face_on = st.push('text', st.S(st.BODY - 1));
        local tw, th = imgui.CalcTextSize(text);
        if (face_on) then
            st.pop();
        end
        local pad_x, pad_y = st.S(10), st.S(8);
        local w = tw + pad_x * 2;
        local h = th + pad_y * 2;
        -- Hung under the row it was opened on, at the cursor's own column,
        -- and flipped above that row when there is no room below.  Never over
        -- it: a menu lying across the row would put its item and that row
        -- under the one click, which reads as picking both.  ui.ctx.ry is the
        -- row's top, so the two placements are its own pitch either side --
        -- plus POPUP_GAP, the same gap a panel keeps off its marker, so the
        -- two edges are apart rather than merely not overlapping.  row_h is
        -- the pitch of the list that opened it, which grows with the face
        -- those lists draw in; POPUP_ROW for a caller that does not say.
        local row_h = ui.ctx.row_h or POPUP_ROW;
        local px = mm.clamp_box(ui.ctx.x, w, origin_x, view_w);
        local py = ui.ctx.ry + row_h + POPUP_GAP;
        if (py + h > origin_y + view_h) then
            py = ui.ctx.ry - h - POPUP_GAP;
        end
        -- Clamped last, so a row against either edge still puts the whole item
        -- on screen.
        py = mm.clamp_box(py, h, origin_y, view_h);

        st.fill(cdl, px, py, w, h, st.P.popup, st.S(5), 1);
        st.outline(cdl, px, py, w, h, st.P.border, st.S(5), 1);
        local ctx_hot = mouse_x >= px and mouse_x <= px + w
                        and mouse_y >= py and mouse_y <= py + h;
        -- What everything drawn before this reads next frame to know the
        -- cursor is on the menu and not on itself.
        ui.ctx_hot = ctx_hot;
        -- Lit under the cursor, and lit outright while the pad is driving: the
        -- menu is one item, so a pad opening it is already on the only thing
        -- there is to pick, and an unlit item would read as nothing to press.
        if (ctx_hot or ui.gp_active) then
            st.fill(cdl, px + st.S(4), py + st.S(4), w - st.S(8), h - st.S(8),
                    st.P.hover, st.S(3), 1);
        end
        st.text_mid(cdl, px + pad_x, py + h / 2, text, st.P.text, 'text', st.S(st.BODY - 1));

        imgui.SetCursorPos({ px - origin_x, py - origin_y });
        imgui.InvisibleButton('##ubermap_ctx', { w, h });
        ui.hot = ui.hot or ctx_hot;

        -- Any press closes the menu; one on the item runs it first.  Both
        -- buttons, so a second right-click dismisses it rather than leaving
        -- two menus' worth of state behind.  The press that opened it is
        -- the same one this test reads, since the panels are drawn before
        -- this block, so the opening frame is skipped over.
        if (ui.ctx.fresh) then
            ui.ctx.fresh = false;
        elseif (imgui.IsMouseClicked(0) or imgui.IsMouseClicked(1)) then
            if (ctx_hot and imgui.IsMouseClicked(0)) then
                fav_toggle(ui.ctx.key, ui.ctx.row);
            end
            ui.ctx = nil;
        end
    end
end

--[[
* ---------------------------------------------------------------------------
* Zone maps on screen.
* ---------------------------------------------------------------------------
*
* A zone map is drawn inside the world map rather than in place of it: its art
* is a quad centred on the zone's own point, its span of world pixels wide, and
* the view stays in world-map pixels the whole time.  Going in is one glide on
* that one canvas -- mm.glide's eased log zoom -- with the art fading in over
* the last of it, and coming out is the same glide played back to the zone's
* group.  The plan and its decisions are docs/superpowers/plans/
* 2026-11-20-zone-map-zoom.md.
*
* ui.zone is the whole of the state, and nil while the world map is on screen:
*   ic, label - the point gone into, and its label
*   z         - ZONES.get's { entry, sheets, span } for it
*   si        - the sheet shown, by index into z.sheets
*   prev, xf  - the sheet a tab switch is fading out of, and when it began
*   t         - how far in, 0 (world) to 1 (zone)
*   dir       - 1 gliding in, -1 gliding out, 0 settled
*   at        - os.clock() the glide began
*   from, to  - the glide's two ends, each { cx, cy, zoom }
*   a         - the art's alpha this frame, which follows t
* and what one frame leaves for the next: the markers drawn (marks), the panel
* row the marker under the cursor stands for (hot_i), the marker a panel row
* under the cursor stands for (row_hot), where each panel row sat (row_y),
* where the panel docks (dock_y), the marker pressed (press) and the row the
* editor is dragging (moving).
*
* Down here rather than beside the table, so the warp rows, the loaders and
* the zooms these call are in scope.
--]]

--[[
* A sheet's art as a texture, and the file's own width and height, loading it
* the first time it is asked for.  At most KEEP are held: past that the one
* drawn least recently goes first, and never one drawn this frame, whose draw
* is still waiting to be rendered with it.  A file that will not load is kept
* as a failure, so it is not decoded again every frame.
--]]
function ZONES.texture(s)
    local e = ZONES.tex[s.asset];
    if (e == nil) then
        local n, old = 0, nil;
        for k, v in pairs(ZONES.tex) do
            if (v.tex ~= nil) then
                n = n + 1;
                if (v.used < ZONES.frame
                    and (old == nil or v.used < ZONES.tex[old].used)) then
                    old = k;
                end
            end
        end
        if (n >= ZONES.KEEP and old ~= nil) then
            -- gc_safe_release frees it on collection, which is why the
            -- collect is asked for rather than left to whenever.
            ZONES.tex[old] = nil;
            collectgarbage();
        end
        local size = ZONES.size(s);
        local tex, w, h = load_asset(s.asset, size, size);
        e = { tex = tex, w = tonumber(w) or 1, h = tonumber(h) or 1, used = 0 };
        ZONES.tex[s.asset] = e;
    end
    e.used = ZONES.frame;
    return e.tex, e.w, e.h;
end

--[[
* Loads one sheet of z that is not loaded and not in 'tried', 'first' ahead of
* the rest, and no more than one a call: each is a decode the frame waits on.
* 'tried' is kept by the caller for as long as it keeps asking, so a zone of
* more sheets than KEEP loads each once rather than evicting one to load
* another every frame.
--]]
function ZONES.load_one(z, first, tried)
    local order = { z.sheets[first or 1] };
    for _, s in ipairs(z.sheets) do
        table.insert(order, s);
    end
    for _, s in ipairs(order) do
        if (ZONES.tex[s.asset] == nil and not tried[s.asset]) then
            tried[s.asset] = true;
            ZONES.texture(s);
            return;
        end
    end
end

-- ImGui's white at alpha a, as the tint that leaves the art's colours alone.
function ZONES.tint(a)
    return math.floor(mm.clamp(a, 0, 1) * 255 + 0.5) * 0x1000000 + 0xFFFFFF;
end

-- The key of the sheet the player stands on, as far as the zone id says.
function ZONES.here(z)
    return zg.here_key(z.sheets, ui.near_zid);
end

--[[
* The zone's quad, in world pixels: centred on its point, span wide, and as
* tall as the sheet's art is for that width.  Sheets of one zone share it.
--]]
function ZONES.rect(zone)
    local e = ZONES.tex[zone.z.sheets[zone.si].asset];
    local aspect = (e ~= nil and e.tex ~= nil) and (e.w / e.h) or 1;
    return mm.zone_rect(zone.ic.x, zone.ic.y, zone.z.span, aspect);
end

-- The view as { cx, cy, zoom }, which is what a glide runs between, and back.
function ZONES.view(view_w, view_h)
    return { cx = mm.centre_of(ui.pan_x, ui.zoom, view_w),
             cy = mm.centre_of(ui.pan_y, ui.zoom, view_h), zoom = ui.zoom };
end

function ZONES.put(v, view_w, view_h)
    ui.zoom  = v.zoom;
    ui.pan_x = mm.pan_for(v.cx, v.zoom, view_w);
    ui.pan_y = mm.pan_for(v.cy, v.zoom, view_h);
end

--[[
* How far in the zone tier lets the view go: two screen pixels to a pixel of
* the zone's art, the way MAX_ZOOM is two to a pixel of the world's, and never
* short of the zoom that fits the whole of it.  Taken from the file's own size,
* so the Full Size switch changes how sharp the art is and not how far it goes.
--]]
function ZONES.cap(zone, view_w, view_h)
    local r = ZONES.rect(zone);
    local e = ZONES.tex[zone.z.sheets[zone.si].asset];
    local w = (e ~= nil and e.tex ~= nil) and e.w or 2048;
    return math.max(MAX_ZOOM * w / (r.x1 - r.x0), mm.rect_fit(r, view_w, view_h));
end

-- A sheet's name on its tab and its header.  si past the last sheet is the
-- group of rows that are on none of them.
function ZONES.name(zone, si)
    local s = zone.z.sheets[si];
    if (s == nil) then
        return 'Not on these maps';
    end
    return s.name or ((s.zone == zone.z.entry.id) and zone.label) or s.key;
end

-- The width a sheet's header takes in the panel: spaced capitals, then room
-- for some of the rule that runs on after them.
function ZONES.head_w(zone, si)
    local st   = ui.style;
    local name = ZONES.name(zone, si):upper();
    return st.measure(name, 'semi_italic', st.S(st.SMALL))
           + #name * math.max(1, st.S(1.2)) + st.S(24);
end

--[[
* The zone's warp rows as its panel lists them, which is the order everything
* on the zone map indexes them by: see zonegrid.panel.  nil when the toggles
* have left none.
--]]
function ZONES.rows(zone)
    local rows = warp_rows(zone.label);
    if (rows == nil) then
        return nil;
    end
    return zg.panel(zone.z.entry, zone.z.sheets, rows);
end

--[[
* Starts a zone's art loading when its point has been hovered, or lit by the
* pad, for DWELL: by the time it is clicked the decode is done, and passing
* over a point on the way somewhere else costs nothing.
--]]
function ZONES.preload(ic)
    if (ui.zone ~= nil) then
        return;
    end
    local label = (ic ~= nil) and ic.label or nil;
    if (label ~= ZONES.hover) then
        ZONES.hover, ZONES.hover_at, ZONES.hover_tried = label, os.clock(), { };
        return;
    end
    if (label == nil or os.clock() - ZONES.hover_at < ZONES.DWELL) then
        return;
    end
    local z = ZONES.get(label);
    if (z ~= nil) then
        ZONES.load_one(z, zg.open_sheet(z.entry, z.sheets, ZONES.here(z), ZONES.last[label]),
                       ZONES.hover_tried);
    end
end

--[[
* Glides into a point's zone map.  Answers false, and changes nothing, when the
* point has no art or its art will not load: the caller opens the warp list on
* the world map instead, as it always has.  'want', a sheet key, opens on that
* sheet rather than the one the zone would pick: a vendor in the list is on
* the sheet it is on, wherever the player stands.
--]]
function ZONES.enter(ic, view_w, view_h, want)
    local z = (ic ~= nil) and ZONES.get(ic.label) or nil;
    if (z == nil) then
        return false;
    end
    local si = zg.open_sheet(z.entry, z.sheets, ZONES.here(z), ZONES.last[ic.label]) or 1;
    for i, s in ipairs(z.sheets) do
        if (s.key == want) then
            si = i;
        end
    end
    -- The art is what the glide lands on, so it is loaded now if hovering did
    -- not get to it.
    if (ZONES.texture(z.sheets[si]) == nil) then
        return false;
    end
    local zone = { ic = ic, label = ic.label, z = z, si = si,
                   t = 0, dir = 1, at = os.clock(), a = 0 };
    zone.from = ZONES.view(view_w, view_h);
    local r = ZONES.rect(zone);
    zone.to = { cx = (r.x0 + r.x1) / 2, cy = (r.y0 + r.y1) / 2,
                zoom = mm.rect_fit(r, view_w, view_h) };
    ui.zone   = zone;
    -- The panel docks once the glide lands; nothing is lit or pressed on the
    -- way there.
    ui.warp   = nil;
    ui.gp_row = nil;
    ui.press  = nil;
    ui.ctx    = nil;
    ZONES.last[ic.label] = z.sheets[si].key;
    return true;
end

--[[
* Glides back out, to the zone's group framed the way a click on its region
* marker frames it -- which is also where B goes on out from.  Only from a zone
* that has landed: half a glide in has nowhere sensible to reverse from.
--]]
function ZONES.leave(view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0) then
        return;
    end
    local here = ZONES.view(view_w, view_h);
    -- A route's chart goes back out to the route, the whole of its line
    -- framed and neither end faded back by a group's focus.
    local r = zone.ic.route;
    local framed;
    if (r ~= nil) then
        ui.focus = nil;
        local x0, y0, x1, y1 = ROUTES.box(r);
        framed = x0 ~= nil;
        if (framed) then
            zoom_to_box(x0, y0, x1, y1, view_w, view_h);
        end
    else
        framed = zoom_to_group(zone.ic.group, view_w, view_h);
    end
    if (not framed) then
        zoom_to_map(view_w, view_h);
    end
    zone.from = ZONES.view(view_w, view_h);
    zone.to   = here;
    ZONES.put(here, view_w, view_h);
    zone.dir, zone.at = -1, os.clock();
    zone.moving = nil;
    ui.moving   = false;
    ui.warp, ui.ctx, ui.gp_row = nil, nil, nil;
end

-- Off the zone map at once, with no glide: for a search, which reframes the
-- world under it.
function ZONES.quit()
    if (ui.zone ~= nil) then
        ui.zone, ui.warp, ui.gp_row, ui.moving = nil, nil, nil, false;
    end
end

-- Brings sheet si forward, crossfading from the one it replaces.
function ZONES.sheet(si)
    local zone = ui.zone;
    if (zone == nil or si == zone.si or zone.z.sheets[si] == nil) then
        return;
    end
    zone.prev, zone.xf, zone.si = zone.si, os.clock(), si;
    zone.marks = nil;
    ZONES.last[zone.label] = zone.z.sheets[si].key;
    -- A lit row left behind on the other sheet would light nothing here.
    local _, on = ZONES.rows(zone);
    if (ui.gp_row ~= nil and (on == nil or on[ui.gp_row] ~= si)) then
        ui.gp_row = nil;
    end
end

--[[
* One frame of the zone tier, ahead of everything that reads the view: steps a
* glide, lands it, and keeps the docked panel up.  Answers the zoom ceiling the
* tier allows, or nil on the world map, where MAX_ZOOM is it.
--]]
function ZONES.step(view_w, view_h)
    ZONES.frame = ZONES.frame + 1;
    -- The Full Size switch's drop, held to here: at the head of a frame
    -- nothing drawn since the last render can still be using what it frees.
    if (ZONES.stale) then
        ZONES.stale = false;
        ZONES.tex   = { };
        collectgarbage();
    end
    local zone = ui.zone;
    if (zone == nil) then
        return nil;
    end
    if (zone.dir ~= 0) then
        local k = (os.clock() - zone.at) / ZONES.GLIDE;
        zone.t = (zone.dir > 0) and math.min(1, k) or math.max(0, 1 - k);
        local cx, cy, zoom = mm.glide(zone.from, zone.to, zone.t);
        ZONES.put({ cx = cx, cy = cy, zoom = zoom }, view_w, view_h);
        if (zone.dir > 0 and zone.t >= 1) then
            zone.dir = 0;
        elseif (zone.dir < 0 and zone.t <= 0) then
            -- Out.  The pad lands on the point it came out of, one A from
            -- going back in, and B goes on out to the whole map from there
            -- with the region marker lit.
            ui.zone    = nil;
            ui.gp_icon = zone.ic;
            if (ui.gp_from == nil) then
                for _, o in ipairs(ICONS) do
                    if (OVERVIEW[o.group] and o.label == zone.ic.group
                        and o.time == ui.time) then
                        ui.gp_from = o;
                        break;
                    end
                end
            end
            return nil;
        end
    end
    zone.a = mm.fade(zone.t);
    if (zone.dir == 0) then
        -- Re-asserted every frame rather than set once: sending a warp closes
        -- the panel with the map, and the map reopens on the zone it was on.
        ui.warp = zone.ic;
        -- The other sheets, one a frame, so a tab is ready before it is
        -- pressed rather than decoded on the press.
        zone.tried = zone.tried or { };
        ZONES.load_one(zone.z, zone.si, zone.tried);
    end
    return ZONES.cap(zone, view_w, view_h);
end

-- The wheel's half of leaving: zoomed out past ZONE_LEAVE of the zoom that
-- fits the art, the zone lets go and the glide plays out.
function ZONES.hold(view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0) then
        return;
    end
    local fit = mm.rect_fit(ZONES.rect(zone), view_w, view_h);
    if (not mm.zone_hold(true, ui.zoom, fit)) then
        ZONES.leave(view_w, view_h);
    end
end

-- Keeps the middle of the view on the art, so a drag cannot lose the zone
-- out in the blur of the world map at a zoom it was never drawn for.
function ZONES.clamp(view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0) then
        return;
    end
    local r = ZONES.rect(zone);
    ZONES.put({ cx = mm.clamp(mm.centre_of(ui.pan_x, ui.zoom, view_w), r.x0, r.x1),
                cy = mm.clamp(mm.centre_of(ui.pan_y, ui.zoom, view_h), r.y0, r.y1),
                zoom = ui.zoom }, view_w, view_h);
end

--[[
* The art, over the world map and under everything else.  The world around it
* steps back behind a shade, so the zone reads as what is being looked at.  On
* a tab switch the old sheet stays under the new one until it has faded in.
--]]
function ZONES.draw(origin_x, origin_y, view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.a <= 0) then
        return;
    end
    local dl = imgui.GetWindowDrawList();
    local r  = ZONES.rect(zone);
    local x0 = mm.to_screen(r.x0, ui.pan_x, ui.zoom, origin_x);
    local y0 = mm.to_screen(r.y0, ui.pan_y, ui.zoom, origin_y);
    local x1 = mm.to_screen(r.x1, ui.pan_x, ui.zoom, origin_x);
    local y1 = mm.to_screen(r.y1, ui.pan_y, ui.zoom, origin_y);

    -- The shade, over the whole view and under the art: the sheet's torn edge
    -- is see-through, and the world showing through it steps back with the
    -- rest.
    dl:AddRectFilled({ origin_x, origin_y }, { origin_x + view_w, origin_y + view_h },
                     ui.style.u32('#000000', 0.45 * zone.a));

    local k = 1;
    if (zone.prev ~= nil) then
        k = mm.clamp((os.clock() - zone.xf) / ZONES.XFADE, 0, 1);
    end
    for _, layer in ipairs({ { zone.prev, zone.a }, { zone.si, zone.a * k } }) do
        local s = (layer[1] ~= nil) and zone.z.sheets[layer[1]] or nil;
        local tex = (s ~= nil) and ZONES.texture(s) or nil;
        if (tex ~= nil and layer[2] > 0) then
            dl:AddImage(tonumber(ffi.cast('uint32_t', tex)), { x0, y0 }, { x1, y1 },
                        { 0, 0 }, { 1, 1 }, ZONES.tint(layer[2]));
        end
    end
    if (k >= 1) then
        zone.prev = nil;
    end
end

-- Sends a row's warp, if it is one that can travel: the same two tests the
-- panel colours the row on and nav.act gates the pad's A on.
function ZONES.send(zone, row)
    if (row ~= nil and row.type == ui.near_kind
        and (row.zid == nil or row.zid == ui.near_zid)
        and warp_known(zone.label, row)) then
        local cmd = warp_cmd(zone.label, row);
        if (cmd ~= nil) then
            send_cmd(cmd);
        end
    end
end

--[[
* The warp markers on the sheet shown, and the mouse's way with them: let go on
* the marker pressed to send its warp, the way a world point opens on release
* so a drag that starts on one still pans, and right-click for the favorites
* menu.  Each is its type's icon at the Points scale, the same size at every
* zoom, on a dark disc so it reads over any colour of map, and ringed the way
* its row is coloured: rose for a destination never registered, teal for one
* on the favorites.  One not in reach of the NPC stood at is drawn faded.
*
* Lit -- grown, ringed in the accent and labelled -- is the marker under the
* cursor or the one whose row is, or with the pad driving the pad's row only.
--]]
function ZONES.markers(origin_x, origin_y, view_w, view_h, over_map)
    local zone = ui.zone;
    if (zone == nil) then
        return;
    end
    zone.marks, zone.hot_i = nil, nil;
    local rows = (zone.dir == 0) and ZONES.rows(zone) or nil;
    if (rows == nil) then
        return;
    end
    local st = ui.style;
    local dl = imgui.GetWindowDrawList();
    local mouse_x, mouse_y = imgui.GetMousePos();
    local r    = ZONES.rect(zone);
    local half = SCALE.px(zone.ic) / 2;
    local marks = zg.layout(zone.z.entry, zone.z.sheets, rows, zone.si);
    local hot, lit = nil, nil;
    local veto = ui.warp_hot or ui.ctx_hot;
    for _, m in ipairs(marks) do
        local wx, wy = mm.uv_to_world(r, m.u, m.v);
        -- Rows sharing a spot ring round it in screen pixels, so each can be
        -- pointed at whatever the zoom.
        local fx, fy = zg.fan(m.fan_i, m.fan_n, half * 1.25);
        m.cx = mm.to_screen(wx, ui.pan_x, ui.zoom, origin_x) + fx;
        m.cy = mm.to_screen(wy, ui.pan_y, ui.zoom, origin_y) + fy;
        -- Where the pad steps between them: where they are drawn, in world
        -- pixels, so a fanned pair are two places rather than one.
        m.x, m.y = wx + fx / ui.zoom, wy + fy / ui.zoom;
        if (over_map and not veto
            and math.abs(mouse_x - m.cx) <= half and math.abs(mouse_y - m.cy) <= half) then
            hot = m;
        end
    end
    zone.marks = marks;
    zone.hot_i = (hot ~= nil) and hot.index or nil;

    for _, m in ipairs(marks) do
        if ((ui.gp_active and m.index == ui.gp_row)
            or (not ui.gp_active and (m == hot or m.index == zone.row_hot))) then
            lit = m;
        end
    end
    -- The lit one last, so it is drawn over any it has grown into.
    local order = { };
    for _, m in ipairs(marks) do
        if (m ~= lit) then
            table.insert(order, m);
        end
    end
    if (lit ~= nil) then
        table.insert(order, lit);
    end
    for _, m in ipairs(order) do
        local row   = m.row;
        local live  = row.type == ui.near_kind
                      and (row.zid == nil or row.zid == ui.near_zid);
        local known = warp_known(zone.label, row);
        local rr    = (m == lit) and half * 1.3 or half;
        dl:AddCircleFilled({ m.cx, m.cy }, rr, st.u32(st.P.bg, live and 0.9 or 0.65), 24);
        local tex, iw, ih = icon_texture(WARP_ICON[row.type]);
        if (tex ~= nil) then
            local sc = math.min(rr * 1.45 / iw, rr * 1.45 / ih);
            dl:AddImage(tonumber(ffi.cast('uint32_t', tex)),
                        { m.cx - iw * sc / 2, m.cy - ih * sc / 2 },
                        { m.cx + iw * sc / 2, m.cy + ih * sc / 2 },
                        { 0, 0 }, { 1, 1 }, live and COL_ICON or COL_ICON_OFF);
        end
        local ring = (not known) and st.P.rose
                     or (fav_index(zone.label, row) ~= nil) and st.P.teal
                     or (m == lit) and st.P.accent2
                     or st.P.border;
        dl:AddCircle({ m.cx, m.cy }, rr, st.u32(ring), 24,
                     (ring ~= st.P.border) and 2 or 1);
        if (m == lit) then
            local tw, th = text_size(row.label);
            outlined_text(dl, m.cx - tw / 2, m.cy - rr - th - LABEL_GAP, row.label);
        end
    end

    -- Why a rose marker will not go, the way its row's tooltip says.
    local tip = (hot ~= nil) and lock_tip(zone.label, hot.row) or nil;
    if (tip ~= nil and not ui.gp_active and not warp_known(zone.label, hot.row)) then
        st.tooltip(tip);
    end

    -- Ctrl is the editor's chord, so a ctrl press is not a send.
    if (imgui.IsMouseClicked(0)) then
        zone.press = (hot ~= nil and not imgui.GetIO().KeyCtrl) and hot.index or nil;
    end
    if (ui.dragging) then
        zone.press = nil;
    end
    if (zone.press ~= nil and imgui.IsMouseReleased(0)) then
        if (hot ~= nil and hot.index == zone.press) then
            ZONES.send(zone, rows[hot.index]);
        end
        zone.press = nil;
    end
    -- Hung under the marker, the way the panels hang it under a row.
    if (imgui.IsMouseClicked(1) and hot ~= nil) then
        ui.ctx = { x = mouse_x, ry = hot.cy - half, row_h = half * 2, fresh = true,
                   key = zone.label, row = hot.row };
    end

    if (ui.edit) then
        ZONES.edit(zone, hot, r, origin_x, origin_y, view_h, over_map);
    end
end

--[[
* The editor, on a zone map: ctrl+drag a marker to put it exactly where its
* NPC stands on the art.  The spot is u, v across the sheet -- so it holds
* whatever size the art is drawn or shipped at -- and goes back to its row in
* lib/warps.lua on letting go, with the sheet it was dropped on as its 'map'.
* A readout at the bottom-left gives the grid reference and u, v under the
* cursor, to check a placement against the game's own map.
--]]
function ZONES.edit(zone, hot, r, origin_x, origin_y, view_h, over_map)
    local dl = imgui.GetWindowDrawList();
    local mouse_x, mouse_y = imgui.GetMousePos();
    local u, v = mm.world_to_uv(r, mm.to_map(mouse_x, ui.pan_x, ui.zoom, origin_x),
                                   mm.to_map(mouse_y, ui.pan_y, ui.zoom, origin_y));
    local s = zone.z.sheets[zone.si];
    -- Whether the row has to say which map, counted off the data rather than
    -- off the sheets with art: a sheet whose art is missing is still a map.
    local maps = zg.zone_sheets(zg.sheets(zone.z.entry, ZONES.data.grid), s.zone);
    if (over_map and hot ~= nil and imgui.GetIO().KeyCtrl and imgui.IsMouseClicked(0)) then
        zone.moving = hot.row;
        ui.moving   = true;
    end
    if (zone.moving ~= nil) then
        local row = zone.moving;
        if (not imgui.IsMouseDown(0)) then
            zone.moving = nil;
            ui.moving   = false;
            ZONES.save_row(zone, row, (maps > 1) and s.map or nil);
        else
            row.xy = { mm.clamp(u, 0, 1), mm.clamp(v, 0, 1) };
            if (maps > 1) then
                row.map = s.map;
            end
        end
    end
    if (over_map or zone.moving ~= nil) then
        local y = origin_y + view_h - 30;
        outlined_text(dl, origin_x + 6, y, ('%s  %.4f, %.4f'):fmt(
                          zg.uv_ref(u, v, s.grid) or '', u, v),
                      false, ui.font_scale * READOUT_SCALE);
        local _, th = text_size('ctrl');
        outlined_text(dl, origin_x + 6, y - th - LABEL_GAP * 4,
                      'ctrl+drag a marker to place it exactly');
    end
end

-- Writes one row's placement back to lib/warps.lua.  See zonegrid.patch_row.
function ZONES.save_row(zone, row, map)
    local f = io.open(WARPS_FILE, 'rb');
    if (f == nil) then
        notify(('could not read %s'):fmt(WARPS_FILE));
        return;
    end
    local src = f:read('*a');
    f:close();
    local out, err = zg.patch_row(src, zone.label, row, map, row.xy);
    if (out == nil) then
        notify(('%s was not written back: %s'):fmt(row.label, tostring(err)));
        return;
    end
    f = io.open(WARPS_FILE, 'wb');
    if (f == nil) then
        notify(('could not write %s'):fmt(WARPS_FILE));
        return;
    end
    f:write(out);
    f:close();
end

--[[
* The editor, on the world map with a point that has a zone map selected: the
* art laid over the world at half strength, and a Span slider under the point
* fields to size it until the two line up.  Written back to lib/zonemaps.lua
* once the slider is let go.
--]]
function ZONES.edit_world(origin_x, origin_y, y)
    local ic = ui.sel;
    local z  = (ic ~= nil) and ZONES.get(ic.label) or nil;
    if (z == nil) then
        return;
    end
    local st = ui.style;
    local dl = imgui.GetWindowDrawList();
    local tex, w, h = ZONES.texture(z.sheets[1]);
    local r  = mm.zone_rect(ic.x, ic.y, z.span, (tex ~= nil) and (w / h) or 1);
    local p0 = { mm.to_screen(r.x0, ui.pan_x, ui.zoom, origin_x),
                 mm.to_screen(r.y0, ui.pan_y, ui.zoom, origin_y) };
    local p1 = { mm.to_screen(r.x1, ui.pan_x, ui.zoom, origin_x),
                 mm.to_screen(r.y1, ui.pan_y, ui.zoom, origin_y) };
    if (tex ~= nil) then
        dl:AddImage(tonumber(ffi.cast('uint32_t', tex)), p0, p1, { 0, 0 }, { 1, 1 },
                    ZONES.tint(0.5));
    end
    dl:AddRect(p0, p1, st.u32(st.P.accent), 0, ImDrawCornerFlags_All, 2);

    local lx = origin_x + UI_MARGIN;
    local cy = origin_y + y + st.S(10);
    st.label(dl, lx, cy, 'Span');
    local span, changed, typing, hot = st.slider('##ubermap_zone_span', lx + st.S(60), cy,
                                                 st.S(300), z.span, 20, 600, 2, ' px',
                                                 ui.warp_hot or ui.ctx_hot);
    ui.hot        = ui.hot or hot;
    ui.cfg_typing = ui.cfg_typing or typing;
    if (changed) then
        z.span, z.entry.span = span, span;
        ZONES.span_dirty = ic.label;
    end
    if (ZONES.span_dirty == ic.label and not imgui.IsMouseDown(0) and not typing) then
        ZONES.span_dirty = nil;
        ZONES.save_span(ic.label, z.span);
    end
end

-- Writes a zone map's span back to lib/zonemaps.lua.  See zonegrid.patch_span.
function ZONES.save_span(label, span)
    local file = ('%s/lib/zonemaps.lua'):fmt(addon.path);
    local f = io.open(file, 'rb');
    if (f == nil) then
        notify(('could not read %s'):fmt(file));
        return;
    end
    local src = f:read('*a');
    f:close();
    local out, err = zg.patch_span(src, label, span);
    if (out == nil) then
        notify(('%s span was not written back: %s'):fmt(label, tostring(err)));
        return;
    end
    f = io.open(file, 'wb');
    if (f == nil) then
        notify(('could not write %s'):fmt(file));
        return;
    end
    f:write(out);
    f:close();
end

--[[
* The tab strip, under the toolbar on the left: the way back out to the world
* map, then a tab per sheet with a badge counting the warps on it.  The panel
* docks under it.  LB and RB step the same tabs from the pad.
--]]
function ZONES.tabs(origin_x, origin_y, top, view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0) then
        return;
    end
    local st, S = ui.style, ui.style.S;
    local dl     = imgui.GetWindowDrawList();
    local px     = S(st.BODY);
    local small  = S(st.SMALL);
    local h      = math.max(POPUP_ROW, px + S(12));
    local x, y   = origin_x + UI_MARGIN, origin_y + top;
    local sheets = zone.z.sheets;
    local counts = zg.counts(zone.z.entry, sheets, warp_rows(zone.label) or { });
    local veto   = ui.warp_hot or ui.ctx_hot;
    local leave, pick = false, nil;
    for si = 0, #sheets do
        local text  = (si == 0) and 'World map' or ZONES.name(zone, si);
        local badge = (si > 0 and #sheets > 1) and tostring(counts[si]) or nil;
        local tw    = st.measure(text, 'text', px);
        local bw    = (badge ~= nil) and (st.measure(badge, 'text', small) + S(12)) or 0;
        local lead  = (si == 0) and S(14) or 0;
        local w     = S(10) + lead + tw + ((badge ~= nil) and (S(8) + bw) or 0) + S(10);
        imgui.SetCursorScreenPos({ x, y });
        local hit = imgui.InvisibleButton('##ubermap_zone_tab' .. si, { w, h }) and not veto;
        local hov = imgui.IsItemHovered() and not veto;
        ui.hot = ui.hot or hov;
        local on = (si == zone.si);
        st.shadow(x, y, w, h, dl);
        st.fill(dl, x, y, w, h, on and st.P.accent_bg or st.P.bg, S(4), 1);
        st.outline(dl, x, y, w, h, on and st.P.accent or st.P.border, S(4), 1);
        if (hov and not on) then
            st.fill(dl, x + 1, y + 1, w - 2, h - 2, st.P.hover, S(4), 1);
        end
        local cy = y + h / 2;
        local tx = x + S(10);
        if (si == 0) then
            -- A chevron pointing back out.
            local c, k = st.u32(hov and st.P.white or st.P.text2), S(4);
            dl:AddLine({ tx + k, cy - k * 1.5 }, { tx, cy }, c, 2);
            dl:AddLine({ tx, cy }, { tx + k, cy + k * 1.5 }, c, 2);
            tx = tx + lead;
        end
        st.text_mid(dl, tx, cy, text, on and st.P.white or st.P.text, 'text', px);
        if (badge ~= nil) then
            local bx = tx + tw + S(8);
            st.fill(dl, bx, cy - S(9), bw, S(18), on and st.P.accent_lo or st.P.off, S(9), 1);
            st.text_mid(dl, bx + S(6), cy, badge, st.P.text2, 'text', small);
        end
        if (hit) then
            if (si == 0) then
                leave = true;
            else
                pick = si;
            end
        end
        x = x + w + S(4);
    end
    zone.dock_y = top + h + TOGGLE_GAP;
    if (pick ~= nil) then
        ZONES.sheet(pick);
    end
    if (leave) then
        ZONES.leave(view_w, view_h);
    end
end

--[[
* Lights the marker nearest the middle of the view, for a pad that is driving
* and has nothing lit on this sheet -- on landing, and after a tab switch.
--]]
function ZONES.seat(view_w, view_h)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0) then
        return;
    end
    -- A route's chart has no markers: its first vendor is lit, with its
    -- panel open, and a row once lit is left alone, shut panel and all.
    if (zone.ic.route ~= nil) then
        if (VENDORS.gp_i == nil) then
            VENDORS.aboard_act(zone, 'down');
        end
        return;
    end
    if (zone.marks == nil) then
        return;
    end
    for _, m in ipairs(zone.marks) do
        if (m.index == ui.gp_row) then
            return;
        end
    end
    ui.gp_row = gpn.pick(zone.marks, nil, nil,
                         mm.centre_of(ui.pan_x, ui.zoom, view_w),
                         mm.centre_of(ui.pan_y, ui.zoom, view_h));
end

--[[
* A pad or key press on a zone map.  Nothing acts mid-glide: the view is on its
* way somewhere, and what a press would land on is not on screen yet.
--]]
function ZONES.act(act, view_w, view_h)
    local zone = ui.zone;
    if (zone.dir ~= 0) then
        return;
    end
    if (act == 'b') then
        ZONES.leave(view_w, view_h);
        return;
    end
    if (act == 'lb' or act == 'rb') then
        local n = #zone.z.sheets;
        ZONES.sheet((zone.si - 1 + ((act == 'rb') and 1 or -1)) % n + 1);
        return;
    end
    if (zone.ic.route ~= nil) then
        VENDORS.aboard_act(zone, act);
        return;
    end
    local rows = ZONES.rows(zone);
    local r = (rows ~= nil and ui.gp_row ~= nil) and rows[ui.gp_row] or nil;
    if (act == 'a') then
        ZONES.send(zone, r);
        return;
    end
    if (act == 'y') then
        -- The favorites menu, hung off the lit row in the panel the way the
        -- world map's pad Y hangs it.
        local ry = (zone.row_y ~= nil and ui.gp_row ~= nil) and zone.row_y[ui.gp_row] or nil;
        if (r ~= nil and ry ~= nil) then
            ui.ctx = { x = ui.warp_px + POPUP_PAD * 2, ry = ry, row_h = ui.warp_pitch,
                       fresh = true, key = zone.label, row = r };
        end
        return;
    end
    ui.gp_row = gpn.pick(zone.marks or { }, ui.gp_row, act,
                         mm.centre_of(ui.pan_x, ui.zoom, view_w),
                         mm.centre_of(ui.pan_y, ui.zoom, view_h));
end

--[[
* The vendors on the sheet shown, as small points coloured by what each mostly
* sells, under the warp markers: a point is a place to walk to, a marker a
* place to go from, and the marker is the one a click acts on.  The same size
* at every zoom, a step under the markers, on a dark ring so each reads over
* any colour of parchment.
*
* While the search box holds an item, its sellers grow and every other point
* steps back; with Vendor Points off, the sellers are the only points drawn.
* The point under the cursor is only noted here: its label and its click wait
* for VENDORS.after, once the markers have said whether one of them is over it.
--]]
function VENDORS.dots(origin_x, origin_y, view_w, view_h, over_map)
    VENDORS.hot, VENDORS.lit, VENDORS.drawn = nil, nil, 0;
    local zone = ui.zone;
    if (zone == nil) then
        VENDORS.focus, VENDORS.sel, VENDORS.press, VENDORS.gp_i = nil, nil, nil, nil;
        return;
    end
    -- A panel left open in another zone has nothing to do with this one.
    if (VENDORS.sel ~= nil and VENDORS.sel.zone ~= zone) then
        VENDORS.sel = nil;
    end
    local sel = (VENDORS.sel ~= nil) and VENDORS.sel.v or nil;
    local res = VENDORS.active();
    if (zone.a <= 0 or (not cfg.vendors and res == nil)) then
        return;
    end
    local s    = zone.z.sheets[zone.si];
    local list = VENDORS.lib.on_sheet(VENDORS.data, s.zone, s.map);
    if (#list == 0) then
        return;
    end
    local st = ui.style;
    local dl = imgui.GetWindowDrawList();
    local mouse_x, mouse_y = imgui.GetMousePos();
    local r    = ZONES.rect(zone);
    local base = math.max(3, SCALE.px(zone.ic) * 0.16);
    -- Nor while a drag pans the art under the cursor, which would flick the
    -- ring and name on and off as points slid past it.
    local veto = ui.warp_hot or ui.ctx_hot or zone.dir ~= 0 or ui.gp_active or ui.dragging;
    local hot, hot_d, lit = nil, nil, { };
    for _, v in ipairs(list) do
        local on = (res ~= nil) and VENDORS.lib.sells(v, res.set);
        if (cfg.vendors or on) then
            local wx, wy = mm.uv_to_world(r, v.xy[1], v.xy[2]);
            local p = { v = v, x = mm.to_screen(wx, ui.pan_x, ui.zoom, origin_x),
                        y = mm.to_screen(wy, ui.pan_y, ui.zoom, origin_y),
                        r = on and base * 1.5 or base };
            local a = zone.a * ((res ~= nil and not on) and 0.35 or 1);
            dl:AddCircleFilled({ p.x, p.y }, p.r + 1.5, st.u32(st.P.well, 0.9 * a), 16);
            dl:AddCircleFilled({ p.x, p.y }, p.r,
                               st.u32(VENDORS.lib.COLOR[v.kind] or VENDORS.lib.COLOR.other, a), 16);
            VENDORS.drawn = VENDORS.drawn + 1;
            if (on or v == VENDORS.focus or v == sel) then
                table.insert(lit, p);
            end
            if (over_map and not veto) then
                local d = (mouse_x - p.x) ^ 2 + (mouse_y - p.y) ^ 2;
                if (d <= (p.r + 4) ^ 2 and (hot == nil or d < hot_d)) then
                    hot, hot_d = p, d;
                end
            end
        end
    end
    VENDORS.hot, VENDORS.lit = hot, lit;
end

--[[
* Over the markers: the searched-for sellers ringed and named, the one the
* list glided in to and the one whose panel is open ringed white, and the
* point under the cursor -- unless a warp marker is over it, which takes the
* hover -- ringed white and named.
*
* A click on a point opens its panel, and a second click on it shuts it.
* Taken at release on the point pressed, the way a warp marker sends, so a
* drag that starts on a point still pans.  Ctrl is the editor's chord.
--]]
function VENDORS.after()
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0 or VENDORS.lit == nil) then
        VENDORS.press = nil;
        return;
    end
    local sel = (VENDORS.sel ~= nil) and VENDORS.sel.v or nil;
    local st  = ui.style;
    local dl  = imgui.GetWindowDrawList();
    local hot = (zone.hot_i == nil) and VENDORS.hot or nil;
    local function ring(p, col)
        dl:AddCircle({ p.x, p.y }, p.r + 2.5, st.u32(col), 16, 2);
    end
    local function name(p)
        local tw, th = text_size(p.v.name);
        outlined_text(dl, p.x - tw / 2, p.y - p.r - 3 - th - LABEL_GAP, p.v.name);
    end
    for _, p in ipairs(VENDORS.lit) do
        ring(p, (p.v == VENDORS.focus or p.v == sel) and st.P.white or st.P.accent2);
        if (hot == nil or hot.v ~= p.v) then
            name(p);
        end
    end
    if (hot ~= nil) then
        ring(hot, st.P.white);
        name(hot);
    end

    if (imgui.IsMouseClicked(0)) then
        VENDORS.press = (hot ~= nil and not imgui.GetIO().KeyCtrl) and hot.v or nil;
    end
    if (ui.dragging) then
        VENDORS.press = nil;
    end
    if (VENDORS.press ~= nil and imgui.IsMouseReleased(0)) then
        if (hot ~= nil and hot.v == VENDORS.press) then
            if (hot.v == sel) then
                VENDORS.sel = nil;
            else
                VENDORS.sel    = { v = hot.v, zid = zone.z.sheets[zone.si].zone, zone = zone };
                VENDORS.scroll = 0;
            end
        end
        VENDORS.press = nil;
    end
end

--[[
* Takes the view to a row of the list: glides into the zone map of the point
* it names, on the sheet the vendor stands on, with that vendor ringed.  A zone
* on the other of the two maps switches to it first, and goes on next frame
* once it has; a point with no zone map is framed on the world map instead.
--]]
function VENDORS.send(row, view_w, view_h)
    local ic, other = nil, nil;
    for _, p in ipairs(ICONS) do
        if (p.label == row.label and not OVERVIEW[p.group]) then
            if (p.time == ui.time) then
                ic = p;
                break;
            end
            other = other or p;
        end
    end
    if (ic == nil) then
        if (other ~= nil) then
            ui.next_time = other.time;
            VENDORS.go   = row;
        end
        return;
    end
    local want = (row.v.map ~= nil) and VENDORS.lib.key(row.zid, row.v.map) or nil;
    if (ZONES.enter(ic, view_w, view_h, want)) then
        VENDORS.focus = row.v;
    else
        zoom_to_points(function (p) return p == ic; end, view_w, view_h);
    end
end

--[[
* The list of who sells what the search box names, docked down the left under
* the toolbar on the world map: a heading per item, then a row per vendor --
* its point's colour, 'Aroro - Port Windurst', its grid reference and its price.
* Clicking a row goes to it.  Cut to the height there is room for, with a line
* saying how many it left off, and under that what a resale price's '*' means
* while a row shown has one.  Drawn as the warp list is: one InvisibleButton
* over the plate takes the press, and rows are hit by hand.
--]]
function VENDORS.panel(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, top, row_h)
    VENDORS.panel_hot, VENDORS.listed = false, false;
    -- A row that waited on the past/present switch goes the frame after it,
    -- or not at all: kept any longer, it would go off long after the click.
    local go = VENDORS.go;
    VENDORS.go = nil;
    if (ui.zone ~= nil) then
        return;
    end
    if (go ~= nil) then
        VENDORS.send(go, view_w, view_h);
        return;
    end
    local res = VENDORS.active();
    if (ui.edit or res == nil or #res.rows == 0) then
        return;
    end
    local st      = ui.style;
    local pdl     = imgui.GetWindowDrawList();
    local font_px = st.S(st.BODY);
    local pitch   = math.max(POPUP_ROW, font_px + st.S(8));
    local face_on = st.push('text', font_px);
    local _, th   = imgui.CalcTextSize('Ag');

    -- What fits between the toolbar and the favorites heart in the corner, or
    -- the favorites list over it while that is open, which draw_favs grows
    -- up from the heart at this same face and pitch.
    local room  = view_h - top - UI_MARGIN * 2 - row_h - POPUP_GAP;
    if (ui.favs_open and not cfg.widget) then
        room = room - fav_metrics(nil, pitch).h - POPUP_GAP;
    end
    -- A line kept back for the resale note while any row could need it.
    local lines = math.max(2, math.floor(room / pitch) - (res.resale and 1 or 0));
    local shown = { };
    local used  = 0;
    local foot  = nil;
    for i, r in ipairs(res.rows) do
        local need = r.head and 2 or 1;
        -- A line kept back for the count, unless this is the last row.  The
        -- first item and its seller always show, however short the room: a
        -- plate holding only the count would list no one.
        if (#shown > 0 and used + need > lines - ((i < #res.rows) and 1 or 0)) then
            break;
        end
        used = used + need;
        table.insert(shown, r);
        if (r.resale) then
            foot = VENDORS.lib.RESALE_NOTE;
        end
    end
    local more = #res.rows - #shown;

    local dot_w = st.S(16);
    local labw, posw, pricew = 0, 0, 0;
    for _, r in ipairs(shown) do
        labw = math.max(labw, (imgui.CalcTextSize(VENDORS.lib.row_text(r))));
        if (r.v.pos ~= nil) then
            posw = math.max(posw, (imgui.CalcTextSize(r.v.pos)));
        end
        if (r.price ~= nil) then
            pricew = math.max(pricew, (imgui.CalcTextSize(r.price)));
        end
    end
    local more_text = (more > 0) and ('+ %d more: type more of the name'):fmt(more) or nil;
    local lab_x   = POPUP_PAD * 2 + dot_w;
    local pos_x   = lab_x + labw + POPUP_PAD * 2;
    local price_x = pos_x + posw + POPUP_PAD * 2;
    local w = price_x + pricew + POPUP_PAD * 2;
    for _, t in ipairs({ more_text or '', foot or '' }) do
        w = math.max(w, lab_x + (imgui.CalcTextSize(t)) + POPUP_PAD * 2);
    end
    for _, r in ipairs(shown) do
        if (r.head) then
            w = math.max(w, st.measure(r.item:upper(), 'semi_italic', st.S(st.SMALL))
                            + #r.item * math.max(1, st.S(1.2)) + POPUP_PAD * 4 + st.S(24));
        end
    end
    local h  = (used + ((more > 0) and 1 or 0) + (foot and 1 or 0)) * pitch;
    local px = origin_x + UI_MARGIN;
    local py = origin_y + top;
    st.plate(pdl, px, py, w, h);
    -- The rows wear the points' colours, so the legend comes up with them.
    VENDORS.listed = true;

    local veto = ui.warp_hot or ui.ctx_hot;
    local hot  = nil;
    local y    = py;
    for i, r in ipairs(shown) do
        if (r.head) then
            st.heading(pdl, px + POPUP_PAD * 2, y + pitch / 2, r.item, w - POPUP_PAD * 4);
            y = y + pitch;
        end
        -- A row with no point to go to is listed dim and takes no click.
        local over = not veto and r.point and mouse_x >= px and mouse_x <= px + w
                     and mouse_y >= y and mouse_y < y + pitch;
        if (over) then
            hot = r;
        end
        st.row(pdl, '##ubermap_vendors.' .. i, px, y, w, pitch, false, over);
        pdl:AddCircleFilled({ px + POPUP_PAD + dot_w / 2, y + pitch / 2 }, st.S(4.5),
                            st.u32(VENDORS.lib.COLOR[r.v.kind] or VENDORS.lib.COLOR.other,
                                   r.point and 1 or 0.45), 16);
        local ty  = y + (pitch - th) / 2 - st.lift(th);
        local col = st.u32(over and st.P.white or r.point and st.P.text or st.P.dim);
        pdl:AddText({ px + lab_x, ty }, col, VENDORS.lib.row_text(r));
        if (r.v.pos ~= nil) then
            pdl:AddText({ px + pos_x, ty }, col, r.v.pos);
        end
        if (r.price ~= nil) then
            pdl:AddText({ px + price_x, ty }, st.u32(st.P.dim), r.price);
        end
        y = y + pitch;
    end
    for _, t in ipairs({ more_text or false, foot or false }) do
        if (t) then
            pdl:AddText({ px + lab_x, y + (pitch - th) / 2 - st.lift(th) }, st.u32(st.P.dim), t);
            y = y + pitch;
        end
    end
    if (face_on) then
        st.pop();
    end

    imgui.SetCursorPos({ px - origin_x, py - origin_y });
    imgui.InvisibleButton('##ubermap_vendors', { w, h });
    VENDORS.panel_hot = not veto and mouse_x >= px and mouse_x <= px + w
                        and mouse_y >= py and mouse_y <= py + h;
    ui.hot = ui.hot or VENDORS.panel_hot;
    if (hot ~= nil and imgui.IsMouseClicked(0) and ui.ctx == nil) then
        VENDORS.send(hot, view_w, view_h);
    end
end

--[[
* The vendors aboard a route whose chart is up, as lib/vendors.lua lists the
* zone a passenger rides in: a row { v, zid } each, the vendor and its zone's
* id.  A ship that is a zone each way has a crew each way, and the route names
* both zones; their vendors come in that order, and the second answer is true
* to say each zone's want its name over them.
--]]
function VENDORS.aboard_of(zone)
    local r    = zone.ic.route;
    local zids = (type(r.zone) == 'table') and r.zone or { r.zone };
    local rows = { };
    for _, zid in ipairs(zids) do
        local z = VENDORS.data.zones[zid];
        for _, v in ipairs((z ~= nil) and z.vendors or { }) do
            rows[#rows + 1] = { v = v, zid = zid };
        end
    end
    return rows, #zids > 1;
end

--[[
* Opens vendor i of a route's list in the panel on the right, or shuts the
* panel for nil, and makes it the pad's row.
--]]
function VENDORS.aboard_pick(zone, i)
    local rows = VENDORS.aboard_of(zone);
    local row  = (i ~= nil) and rows[i] or nil;
    VENDORS.sel    = (row ~= nil) and { v = row.v, zid = row.zid, zone = zone } or nil;
    VENDORS.scroll = 0;
    if (row ~= nil) then
        VENDORS.gp_i = i;
    end
end

--[[
* A route's vendors, docked down the left of its chart under the tabs, where
* a zone map's warp list docks.  A chart has no grid, so they have no spot on
* it to be a point at.  A row per vendor: its colour, its name and what it
* mostly sells.  Clicking a row opens its panel on the right, the same one a
* point opens, and clicking it again shuts it; the open one's row is lit.
* With nobody aboard, a line says so.  A ship with a crew each way heads each
* crew with its zone's name, as the warp list heads its kinds, in place of
* the one heading over the lot.  Drawn as the warp list is: one
* InvisibleButton over the plate takes the press, and rows are hit by hand.
--]]
function VENDORS.aboard(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y)
    local zone = ui.zone;
    if (zone == nil or zone.dir ~= 0 or zone.ic.route == nil) then
        return;
    end
    local rows, many = VENDORS.aboard_of(zone);
    local st      = ui.style;
    local pdl     = imgui.GetWindowDrawList();
    local font_px = st.S(st.BODY);
    local pitch   = math.max(POPUP_ROW, font_px + st.S(8));
    local face_on = st.push('text', font_px);
    local _, th   = imgui.CalcTextSize('Ag');
    local none    = 'No vendors aboard';
    local dot_w   = st.S(16);
    local lab_x   = POPUP_PAD * 2 + dot_w;
    -- heads[i] is the heading over row i, if it has one; 'head' is the one
    -- over the lot.
    local heads, nheads = { }, 0;
    local head = (not many or #rows == 0) and 'Vendors aboard' or nil;
    for i, row in ipairs(rows) do
        if (many and (i == 1 or rows[i - 1].zid ~= row.zid)) then
            local z = VENDORS.data.zones[row.zid];
            heads[i] = (z ~= nil and z.name) or ('Zone %d'):fmt(row.zid);
            nheads = nheads + 1;
        end
    end
    local namew, kindw = (#rows == 0) and (imgui.CalcTextSize(none)) or 0, 0;
    for _, row in ipairs(rows) do
        namew = math.max(namew, (imgui.CalcTextSize(row.v.name)));
        kindw = math.max(kindw, (imgui.CalcTextSize(VENDORS.lib.KIND_NAME[row.v.kind]
                                                    or VENDORS.lib.KIND_NAME.other)));
    end
    local kind_x = lab_x + namew + POPUP_PAD * 2;
    local w = kind_x + kindw + POPUP_PAD * 2;
    for _, t in pairs(heads) do
        w = math.max(w, VENDORS.heading_w(st, t) + POPUP_PAD * 4 + st.S(24));
    end
    if (head ~= nil) then
        w = math.max(w, VENDORS.heading_w(st, head) + POPUP_PAD * 4 + st.S(24));
    end
    local h  = (math.max(1, #rows) + nheads + ((head ~= nil) and 1 or 0)) * pitch;
    local px = origin_x + UI_MARGIN;
    local py = mm.clamp_box(origin_y + (zone.dock_y or 0), h, origin_y, view_h);
    st.plate(pdl, px, py, w, h);
    -- The rows wear the points' colours, so the legend comes up with them.
    VENDORS.listed = VENDORS.listed or #rows > 0;

    local veto = ui.warp_hot or ui.ctx_hot;
    local sel  = VENDORS.sel;
    local hot  = nil;
    local y    = py;
    if (head ~= nil) then
        st.heading(pdl, px + POPUP_PAD * 2, y + pitch / 2, head, w - POPUP_PAD * 4);
        y = y + pitch;
    end
    if (#rows == 0) then
        pdl:AddText({ px + lab_x, y + (pitch - th) / 2 - st.lift(th) }, st.u32(st.P.dim), none);
    end
    for i, row in ipairs(rows) do
        if (heads[i] ~= nil) then
            st.heading(pdl, px + POPUP_PAD * 2, y + pitch / 2, heads[i], w - POPUP_PAD * 4);
            y = y + pitch;
        end
        local v = row.v;
        local over = not veto and mouse_x >= px and mouse_x <= px + w
                     and mouse_y >= y and mouse_y < y + pitch;
        if (over) then
            hot = i;
        end
        -- The open vendor's row, and the pad's even with its panel shut, so
        -- there is always a row saying where A will land.  With the pad
        -- driving, a cursor left over another row does not light it as well.
        local chosen = (sel ~= nil and sel.v == v and sel.zid == row.zid)
                       or (ui.gp_active and i == VENDORS.gp_i);
        over = over and not ui.gp_active;
        st.row(pdl, '##ubermap_aboard.' .. i, px, y, w, pitch, chosen, over);
        pdl:AddCircleFilled({ px + POPUP_PAD + dot_w / 2, y + pitch / 2 }, st.S(4.5),
                            st.u32(VENDORS.lib.COLOR[v.kind] or VENDORS.lib.COLOR.other), 16);
        local ty = y + (pitch - th) / 2 - st.lift(th);
        pdl:AddText({ px + lab_x, ty }, st.u32((over or chosen) and st.P.white or st.P.text), v.name);
        pdl:AddText({ px + kind_x, ty }, st.u32(st.P.dim),
                    VENDORS.lib.KIND_NAME[v.kind] or VENDORS.lib.KIND_NAME.other);
        y = y + pitch;
    end
    if (face_on) then
        st.pop();
    end

    imgui.SetCursorPos({ px - origin_x, py - origin_y });
    imgui.InvisibleButton('##ubermap_aboard', { w, h });
    ui.hot = ui.hot or (not veto and mouse_x >= px and mouse_x <= px + w
                        and mouse_y >= py and mouse_y <= py + h);
    if (hot ~= nil and imgui.IsMouseClicked(0) and ui.ctx == nil) then
        local open = sel ~= nil and sel.v == rows[hot].v and sel.zid == rows[hot].zid;
        VENDORS.aboard_pick(zone, (not open) and hot or nil);
    end
end

--[[
* A pad or key press on a route's chart, after B and the tabs have had theirs.
* Up and down walk the vendors, wrapping, and the panel follows the row: on a
* list there is no cursor to say which one is meant, so the lit one is the one
* shown.  A shuts the panel and opens it again, and left and right scroll what
* it sells a page at a time.
--]]
function VENDORS.aboard_act(zone, act)
    local rows = VENDORS.aboard_of(zone);
    -- Nobody aboard: nothing to walk, open or scroll.
    if (#rows == 0) then
        return;
    end
    if (act == 'up' or act == 'down') then
        VENDORS.aboard_pick(zone, (gpn.row(VENDORS.gp_i, #rows, act)));
    elseif (act == 'a') then
        local i = gpn.row(VENDORS.gp_i, #rows, 'a');
        local sel = VENDORS.sel;
        local open = sel ~= nil and i ~= nil and sel.v == rows[i].v and sel.zid == rows[i].zid;
        VENDORS.aboard_pick(zone, (not open) and i or nil);
    elseif ((act == 'left' or act == 'right') and VENDORS.sel ~= nil) then
        -- The panel holds it under what it has to scroll on its next draw.
        VENDORS.scroll = math.max(0, VENDORS.scroll
                                     + ((act == 'right') and 1 or -1) * VENDORS.page);
    end
end

-- How wide st.heading draws a heading's spaced capitals, less its rule.
function VENDORS.heading_w(st, name)
    return st.measure(name:upper(), 'semi_italic', st.S(st.SMALL))
           + #name * math.max(1, st.S(1.2));
end

--[[
* The legend: what each colour of point stands for, on a small plate in the
* bottom-right corner over Multisend.  Up while a zone map shows any points,
* the world map lists who sells something, or a route's chart lists who is
* aboard; stood down while the config
* panel reaches down over the corner.  A kind whose name leaves something out
* -- Magic, Items, Materials, Other -- says what under the pointer.  Answers
* the plate as { x, y, w, h }, for the vendor panel to stop short of, or nil.
--]]
function VENDORS.legend(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h)
    local zone = ui.zone;
    local up   = (zone ~= nil and zone.dir == 0 and VENDORS.drawn > 0)
                 or VENDORS.listed;
    if (not up) then
        return nil;
    end
    local st, S = ui.style, ui.style.S;
    local rows  = VENDORS.lib.legend();
    local px_t  = S(st.SMALL + 0.5);
    local pitch = S(22);
    local pad   = S(14);
    local dot_w = S(14);
    local head  = 'Vendors';
    local w = VENDORS.heading_w(st, head) + S(24);
    for _, r in ipairs(rows) do
        w = math.max(w, dot_w + S(6) + st.measure(r.name, 'text', px_t));
    end
    w = w + pad * 2;
    -- The heading as the config panel spaces it: 8 above, 26 for itself.
    local h = S(8) + S(26) + #rows * pitch + S(8);
    local x = origin_x + view_w - UI_MARGIN - w;
    local y = origin_y + view_h - UI_MARGIN - row_h - S(6) - h;
    local c = ui.cfg_rect;
    if (c ~= nil and x < c.x + c.w and x + w > c.x and y < c.y + c.h) then
        return nil;
    end
    local dl = imgui.GetWindowDrawList();
    st.plate(dl, x, y, w, h);
    local veto = ui.warp_hot or ui.ctx_hot;
    local over = mouse_x >= x and mouse_x <= x + w and mouse_y >= y and mouse_y <= y + h;
    ui.hot = ui.hot or over;
    local lx = x + pad;
    st.heading(dl, lx, y + S(8) + S(12), head, w - pad * 2);
    local ry  = y + S(8) + S(26);
    local tip = nil;
    for _, r in ipairs(rows) do
        local cy = ry + pitch / 2;
        if (over and not veto and r.note ~= nil and mouse_y >= ry and mouse_y < ry + pitch) then
            st.fill(dl, x + S(4), ry, w - S(8), pitch, st.P.hover, S(3), 0.8);
            tip = r.note;
        end
        dl:AddCircleFilled({ lx + dot_w / 2, cy }, S(4.5), st.u32(r.color), 16);
        st.text_mid(dl, lx + dot_w + S(6), cy, r.name, st.P.text, 'text', px_t);
        ry = ry + pitch;
    end
    if (tip ~= nil and not ui.gp_active) then
        st.tooltip(tip);
    end
    return { x = x, y = y, w = w, h = h };
end

--[[
* The vendor panel: what the point last clicked sells, on a plate down the
* right under the toolbar, laid out the way the config panel is.  A title bar
* with the vendor's name and a close mark; its colour and kind, and where it
* stands; what to know about when or whether it sells; then, under a heading
* that counts them, its whole stock with prices.  The items the search box is
* after come first, on the accent's ground.  A guild's resale goods, which it
* has only once players sell it some, come after what it stocks and are drawn
* dimmer, their price marked '*'.  A stock taller than the room scrolls, under
* the wheel anywhere on the panel or by dragging its bar.
*
* Left of the config panel while that is open, and stopped short of the
* legend where the two share the corner.  Shut by its close mark, by a second
* click on its point, by leaving the zone, and by turning Vendor Points off,
* which hides the point it was opened from.
--]]
function VENDORS.pane(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h, legend)
    if (VENDORS.shown_on ~= cfg.vendors) then
        VENDORS.shown_on = cfg.vendors;
        if (not cfg.vendors) then
            VENDORS.sel = nil;
        end
    end
    local sel  = VENDORS.sel;
    local zone = ui.zone;
    if (sel == nil or zone ~= sel.zone or zone.dir ~= 0) then
        VENDORS.sel, VENDORS.grab = nil, nil;
        return;
    end
    local st, S = ui.style, ui.style.S;
    local title_px  = S(st.BODY);
    local body_px   = S(st.BODY);
    local small_px  = S(st.SMALL + 0.5);
    local margin_l  = S(24);
    local margin_r  = S(18);
    local title_h   = S(44);
    local close_box = S(21);
    local line_h    = S(30);
    local note_h    = S(24);
    local item_h    = S(28);
    local dot_w     = S(16);
    local bar_w     = S(4);

    -- Built again only for another vendor or another search: the order and
    -- the 'wanted' marks follow what the box holds.  The widths follow the
    -- face size too, which a resize changes.
    local res = VENDORS.active();
    local set = (res ~= nil) and res.set or nil;
    local d   = VENDORS.det;
    if (d == nil or d.v ~= sel.v or d.set ~= set) then
        local z = VENDORS.data.zones[sel.zid] or { };
        d = VENDORS.lib.detail(VENDORS.index(), sel.v, z.name or zone.label, set);
        d.v, d.set = sel.v, set;
        VENDORS.det = d;
    end
    if (d.px ~= body_px) then
        d.px, d.name_w, d.price_w = body_px, 0, 0;
        for _, it in ipairs(d.items) do
            d.name_w = math.max(d.name_w, st.measure(it.name, 'text', body_px));
            if (it.price ~= nil) then
                d.price_w = math.max(d.price_w, st.measure(it.price, 'text', small_px));
            end
        end
    end
    local count = (#d.items == 1) and '1 item' or ('%d items'):fmt(#d.items);
    local where_w = st.measure(d.where, 'text', small_px);
    local count_w = st.measure(count, 'text', small_px);

    -- Wide enough for its widest line, within reason: past nearly half the
    -- view, a long line is cut off by the edge rather than the panel growing.
    local panel_w = math.max(
        S(260),
        margin_l + st.measure(d.name, 'semi', title_px) + S(10) + close_box + margin_r,
        margin_l + dot_w + st.measure(d.kind_name, 'text', body_px) + S(24) + where_w + margin_r,
        margin_l + VENDORS.heading_w(st, 'Sells') + S(24) + count_w + margin_r,
        margin_l + d.name_w + S(24) + d.price_w + S(10) + margin_r);
    for _, note in ipairs(d.notes) do
        panel_w = math.max(panel_w, margin_l + st.measure(note, 'text', small_px) + margin_r);
    end
    panel_w = math.min(panel_w, math.max(S(260), view_w * 0.45));

    -- The title bar and its rule, 10 to the kind's row, a row per note, the
    -- heading, the list, and 10 under it.  The list takes what room there is
    -- down to Multisend's row, or the legend where that stands below, and
    -- scrolls the rest; at least three rows of it, whatever the room.
    local head_h  = S(8) + S(26);
    local fixed_h = title_h + 1 + S(10) + line_h + #d.notes * note_h + head_h;
    local full_h  = #d.items * item_h;
    local c       = ui.cfg_rect;
    local right   = (c ~= nil) and (c.x - S(8)) or (origin_x + view_w - UI_MARGIN);
    local px      = right - panel_w;
    local py      = origin_y + UI_MARGIN + row_h + S(4);
    local floor_y = origin_y + view_h - UI_MARGIN - row_h - S(6);
    if (legend ~= nil and px < legend.x + legend.w and px + panel_w > legend.x) then
        floor_y = legend.y;
    end
    local list_h = math.max(math.min(full_h, floor_y - S(8) - py - fixed_h - S(10)),
                            math.min(full_h, item_h * 3));
    local panel_h    = fixed_h + list_h + S(10);
    local max_scroll = math.max(0, full_h - list_h);
    -- A page for the pad, a row short of the list so one row carries over.
    VENDORS.page     = math.max(item_h, list_h - item_h);
    VENDORS.scroll   = mm.clamp(VENDORS.scroll, 0, max_scroll);

    local dl = imgui.GetWindowDrawList();
    st.plate(dl, px, py, panel_w, panel_h);
    -- A solid block over the map, as the config panel is: the gaps between
    -- its rows swallow a drag and a wheel as much as its controls do.
    local over = mouse_x >= px and mouse_x <= px + panel_w
                 and mouse_y >= py and mouse_y <= py + panel_h;
    ui.hot = ui.hot or over;
    local veto = ui.warp_hot or ui.ctx_hot;
    local lx, rx = px + margin_l, px + panel_w - margin_r;

    local title_cy = py + title_h / 2;
    st.title(dl, lx, title_cy, d.name, title_px);
    local closed, close_hot = st.close('##ubermap_vendor_x', rx - close_box / 2,
                                       title_cy, close_box, veto);
    ui.hot = ui.hot or imgui.IsItemHovered();
    if (close_hot and not ui.gp_active) then
        st.tooltip('Close');
    end
    dl:AddLine({ px, py + title_h }, { px + panel_w, py + title_h }, st.u32(st.P.border), 1);
    local y = py + title_h + 1 + S(10);

    -- Its point's colour and kind, and where it stands.
    local cy = y + line_h / 2;
    dl:AddCircleFilled({ lx + S(5), cy }, S(5),
                       st.u32(VENDORS.lib.COLOR[d.kind] or VENDORS.lib.COLOR.other), 16);
    st.label(dl, lx + dot_w, cy, d.kind_name, body_px);
    st.text_mid(dl, rx - where_w, cy, d.where, st.P.text2, 'text', small_px);
    y = y + line_h;
    for _, note in ipairs(d.notes) do
        st.text_mid(dl, lx, y + note_h / 2, note, st.P.text2, 'text', small_px);
        y = y + note_h;
    end

    -- The heading, its rule ending where the count starts.
    y = y + S(8);
    st.heading(dl, lx, y + S(12), 'Sells', rx - lx - count_w - S(10));
    st.text_mid(dl, rx - count_w, y + S(12), count, st.P.dim, 'text', small_px);
    y = y + S(26);

    local top = y;
    local bar = max_scroll > 0;
    local bx  = px + panel_w - S(10);
    -- The wheel, anywhere on the panel: the map under it is held still by
    -- ui.hot, so the wheel has nothing else to do there.
    local wheel = imgui.GetIO().MouseWheel;
    if (bar and over and not veto and wheel ~= 0) then
        VENDORS.scroll = mm.clamp(VENDORS.scroll - wheel * item_h * 3, 0, max_scroll);
    end
    -- The bar: a press on the thumb holds it where it was taken, and one on
    -- the track takes the thumb by its middle to there.  Held in ui.hot for
    -- as long as it is dragged, so leaving the panel mid-drag does not pan.
    local thumb_h = bar and math.max(S(24), list_h * list_h / full_h) or 0;
    local bar_hot, bar_on = false, false;
    if (bar) then
        imgui.SetCursorScreenPos({ bx - S(4), top });
        imgui.InvisibleButton('##ubermap_vendor_bar', { bar_w + S(8), list_h });
        bar_hot = imgui.IsItemHovered() and not veto;
        bar_on  = imgui.IsItemActive() and not veto;
        if (bar_on) then
            local ty = top + (list_h - thumb_h) * VENDORS.scroll / max_scroll;
            if (VENDORS.grab == nil) then
                VENDORS.grab = (mouse_y >= ty and mouse_y < ty + thumb_h)
                               and (mouse_y - ty) or thumb_h / 2;
            end
            local t = (mouse_y - VENDORS.grab - top) / math.max(1, list_h - thumb_h);
            VENDORS.scroll = mm.clamp(t, 0, 1) * max_scroll;
        end
        ui.hot = ui.hot or bar_hot or bar_on;
    end
    if (not bar_on) then
        VENDORS.grab = nil;
    end

    -- The rows on screen, clipped to the list.  The prices stand clear of
    -- the bar when there is one.
    local row_w = bar and (panel_w - S(12)) or panel_w;
    local row_r = bar and (bx - S(10)) or rx;
    local in_list = over and not veto and not bar_on and imgui.IsWindowHovered()
                    and mouse_x < px + row_w and mouse_y >= top and mouse_y < top + list_h;
    dl:PushClipRect({ px, top }, { px + panel_w, top + list_h }, true);
    for i = math.floor(VENDORS.scroll / item_h) + 1, #d.items do
        local ry = top + (i - 1) * item_h - VENDORS.scroll;
        if (ry >= top + list_h) then
            break;
        end
        local it  = d.items[i];
        local hov = in_list and mouse_y >= ry and mouse_y < ry + item_h;
        st.row(dl, '##ubermap_vendor_item.' .. i, px, ry, row_w, item_h, it.wanted, hov);
        local icy = ry + item_h / 2;
        -- A resale item, one the guild has only once players sell it some,
        -- a step dimmer than the goods it keeps, the searched ones included.
        local name_col = (hov or (it.wanted and not it.resale)) and st.P.white
                         or (it.resale and not it.wanted) and st.P.text2 or st.P.text;
        -- The price whole at the right, and the name cut off short of it
        -- where the panel, held to under half the view, has no room for both
        -- (a conquest guard's '16,000 CP, San d'Oria, rank 5, 1st-2nd place').
        local price_x = (it.price ~= nil) and (row_r - st.measure(it.price, 'text', small_px)) or row_r;
        local cut = it.price ~= nil and lx + st.measure(it.name, 'text', body_px) > price_x - S(10);
        if (cut) then
            dl:PushClipRect({ lx, ry }, { price_x - S(10), ry + item_h }, true);
        end
        st.text_mid(dl, lx, icy, it.name, name_col, 'text', body_px);
        if (cut) then
            dl:PopClipRect();
        end
        if (it.price ~= nil) then
            st.text_mid(dl, price_x, icy, it.price,
                        it.wanted and st.P.accent2 or it.resale and st.P.dim or st.P.text2,
                        'text', small_px);
        end
    end
    dl:PopClipRect();
    if (bar) then
        local ty = top + (list_h - thumb_h) * VENDORS.scroll / max_scroll;
        st.fill(dl, bx, top, bar_w, list_h, st.P.well, S(2), 1);
        st.fill(dl, bx, ty, bar_w, thumb_h,
                (bar_hot or bar_on) and st.P.accent or st.P.accent_lo, S(2), 1);
    end

    if (closed) then
        VENDORS.sel, VENDORS.grab = nil, nil;
    end
end

--[[
* The whole of the map window's contents, drawn back to front: the map image
* and its markers, then the toolbar and search box over them, then the config
* strip, the point editor and the warp panels stacked on top.
*
* Everything here is inside the ubermap_view child, so the search box, the
* config numbers and the editor's two fields are all tab stops in one ImGui
* focus list -- ImGui's own Tab walks between them from WNDPROC, which is a
* separate path from the Tab gpn.press reads off DirectInput.
--]]
local function draw_map(view_w, view_h)
    -- The minimum zoom covers the viewport, so the map never letterboxes.
    -- Re-applied every frame because growing the window raises the floor.
    local map_w, map_h = map_size();
    local cover = mm.cover_zoom(map_w, map_h, view_w, view_h);
    -- A zone map steps its glide ahead of the clamp, and lets the view in
    -- further than the world does: its ceiling is two screen pixels to a pixel
    -- of the zone's own art.
    local max_zoom = ZONES.step(view_w, view_h) or MAX_ZOOM;
    ui.zoom = mm.clamp(ui.zoom or cover, cover, max_zoom);

    -- The gamepad's presses, acted on here rather than where they arrive: the
    -- zooms they ask for need the viewport size, and only a frame knows that.
    -- Ahead of the mouse below, so a press and a click on the same frame land
    -- in the order they were made.
    nav.pump(view_w, view_h);

    -- The viewport's top-left, captured before the child is opened.
    local origin_x, origin_y = imgui.GetCursorScreenPos();
    local mouse_x, mouse_y   = imgui.GetMousePos();

    -- The map child covers the whole content region, so it is the window ImGui
    -- reports as hovered.  Without ChildWindows this test is false exactly when
    -- the cursor is over the map, which kills both zoom and pan.  RectOnly
    -- keeps it true mid-drag, when an active item would otherwise block it.
    local hovered = imgui.IsWindowHovered(
        bit.bor(ImGuiHoveredFlags_ChildWindows, ImGuiHoveredFlags_RectOnly));

    -- A cursor moving over any of that -- map, toolbar or panel -- is the hand
    -- leaving the pad, and takes the pad's highlight with it.  After the pump
    -- rather than before, so a press and a nudge of the mouse on the same
    -- frame end the way they would on two: with the mouse in charge.
    nav.mouse(hovered);

    -- Ignore the mouse outside the map, and while shift is held, so a
    -- shift-drag moves the window instead of panning underneath it.  Widgets are
    -- skipped too, so a press in one works it instead of panning the map.
    -- IsAnyItemActive cannot stand in for that flag: ImGui sets ActiveId to the
    -- window's MoveId on any press in blank space, NoMove included, so it is
    -- true for exactly the drag that should pan.
    -- A glide into or out of a zone map has the view for its length, so
    -- nothing under the cursor takes a wheel, a drag or a click until it lands.
    local shift    = imgui.GetIO().KeyShift;
    local over_map = hovered and not shift and not ui.hot
        and (ui.zone == nil or ui.zone.dir == 0)
        and mouse_x >= origin_x and mouse_x < origin_x + view_w
        and mouse_y >= origin_y and mouse_y < origin_y + view_h;

    -- Wheel zooms about the cursor.
    local wheel = imgui.GetIO().MouseWheel;
    if (over_map and wheel ~= 0) then
        local old = ui.zoom;
        local new = mm.clamp(old * (ZOOM_STEP ^ wheel), cover, max_zoom);
        if (new ~= old) then
            ui.pan_x = mm.zoom_anchor(ui.pan_x, mouse_x - origin_x, old, new);
            ui.pan_y = mm.zoom_anchor(ui.pan_y, mouse_y - origin_y, old, new);
            ui.zoom  = new;
            if (ui.zone ~= nil) then
                -- On a zone map the panel is docked rather than hung off a
                -- marker, so it stays; zooming out far enough lets go of the
                -- zone instead.
                ZONES.hold(view_w, view_h);
            else
                -- Zooming by hand ends the group focus: the user is looking
                -- around again, so everything comes back up to full.  The
                -- popup goes with it, being anchored on a marker that just
                -- moved.
                ui.focus = nil;
                ui.warp  = nil;
            end
        end
    end

    -- Point editor: ctrl+click drops a new point, or grabs the one already under
    -- the cursor, and holding the button drags it.  Plain drag still pans.  On
    -- a zone map ctrl drags that map's warp markers instead; see ZONES.edit.
    if (ui.edit and ui.zone == nil) then
        local mx = math.floor(mm.to_map(mouse_x, ui.pan_x, ui.zoom, origin_x));
        local my = math.floor(mm.to_map(mouse_y, ui.pan_y, ui.zoom, origin_y));
        if (over_map and imgui.GetIO().KeyCtrl and imgui.IsMouseClicked(0)) then
            ui.sel           = point_at(mx, my) or add_point(mx, my);
            ui.edit_name[1]  = ui.sel.label;
            ui.edit_group[1] = ui.sel.group;
            ui.moving        = true;
        end
        if (ui.moving) then
            if (not imgui.IsMouseDown(0)) then
                ui.moving = false;
            elseif (ui.sel.x ~= mx or ui.sel.y ~= my) then
                ui.sel.x, ui.sel.y = mx, my;
                ui.dirty = true;
            end
        end
    end

    -- Left-drag pans.  Once a drag starts it keeps going even if the cursor
    -- leaves the map, which is what every other map viewer does.
    if (not ui.moving and imgui.IsMouseDragging(0) and (over_map or ui.dragging)) then
        if (ui.dragging) then
            ui.pan_x = ui.pan_x - (mouse_x - ui.drag_x);
            ui.pan_y = ui.pan_y - (mouse_y - ui.drag_y);
        end
        ui.dragging = true;
        ui.drag_x, ui.drag_y = mouse_x, mouse_y;
    else
        ui.dragging = false;
    end

    ZONES.clamp(view_w, view_h);
    local content_w = map_w * ui.zoom;
    local content_h = map_h * ui.zoom;
    ui.pan_x = mm.clamp_pan(ui.pan_x, content_w, view_w);
    ui.pan_y = mm.clamp_pan(ui.pan_y, content_h, view_h);

    -- The child clips and a negative cursor position does the panning, which
    -- avoids depending on ImGui's scroll API.
    if (imgui.BeginChild('ubermap_view', { view_w, view_h }, false,
            bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse))) then
        imgui.SetCursorPos({ -ui.pan_x, -ui.pan_y });
        imgui.Image(tonumber(ffi.cast('uint32_t', ui.texture)), { content_w, content_h });
        -- A zone map's art over the world, the world's markers (which it takes
        -- off once it shows), then the zone's own markers over both.
        -- The zone's vendor points go between the art and its markers, and
        -- the travel routes under the world's markers they join.
        ZONES.draw(origin_x, origin_y, view_w, view_h);
        VENDORS.dots(origin_x, origin_y, view_w, view_h, over_map);
        -- A route with a chart is pointed at and clicked like a marker, by
        -- its handle, wherever no marker is under the cursor.
        ROUTES.draw(origin_x, origin_y, view_w, view_h, over_map);
        local hot_ic = ROUTES.settle(draw_icons(origin_x, origin_y, view_w, view_h, over_map));
        ZONES.preload(hot_ic or (ui.gp_active and ui.gp_icon) or nil);
        ZONES.markers(origin_x, origin_y, view_w, view_h, over_map);
        VENDORS.after();

        -- Clicking an overview marker frames the group its label names; a zone
        -- point opens its warp list instead.  The press is remembered and acted
        -- on at release, so a drag that starts on a marker pans as usual instead
        -- of jumping the view.  Ctrl is the editor's chord, so it is left alone.
        if (imgui.IsMouseClicked(0)) then
            ui.press = (hot_ic ~= nil and not imgui.GetIO().KeyCtrl) and hot_ic or nil;
        end
        if (ui.dragging) then
            ui.press = nil;
        end
        if (ui.press ~= nil and imgui.IsMouseReleased(0)) then
            if (OVERVIEW[ui.press.group]) then
                -- A click is the mouse's own way down the same nesting the
                -- gamepad walks, so B backs out of one as readily as the
                -- other: whichever marker was gone into is the one the way
                -- back out lands on.
                if (zoom_to_group(ui.press.label, view_w, view_h)) then
                    ui.gp_from = ui.press;
                end
            elseif (not ZONES.enter(ui.press, view_w, view_h)) then
                -- A zone with a map of its own glides into it, above.  One
                -- without keeps its warp list on the world map.  A zone
                -- nothing warps to leaves the panel shut rather than opening
                -- an empty one.
                ui.warp = (warp_rows(ui.press.label) ~= nil) and ui.press or nil;
                -- Opened with the cursor, so no row is lit: the hover is what
                -- says which one a click would send, and a second highlight
                -- sitting on the top row would only argue with it.
                ui.gp_row = nil;
            end
            ui.press = nil;
        end

        -- The toolbar's height, and so the height every icon on it is fitted
        -- to: widths follow from each art's own aspect, so Tools sizes the
        -- whole line by this one number.
        local row_h = imgui.GetFrameHeight() * ROW_H_MULT * cfg.scale_tool / 100;

        -- Every widget on the row below ORs into ui.hot, which is what
        -- keeps the map from panning or zooming underneath one.  Cleared here
        -- rather than assigned by whichever widget happens to be first.  Read a
        -- frame late by over_map above, which is fine: a click focuses a widget
        -- before the drag threshold is ever crossed.
        ui.hot = false;

        -- Past/present switch, first on the toolbar row.  The art names the map
        -- you are on, not the one the press takes you to.  The switch is
        -- recorded and applied after the frame, because set_time clears the
        -- zoom that the rest of this frame still reads.
        local other = (ui.time == 'present') and 'past' or 'present';
        local time_hit, time_w = icon_button('time', ui.time .. '.png',
                                             UI_MARGIN, UI_MARGIN, row_h, COL_ICON,
                                             'Switch to a map of the ' .. other);
        if (time_hit) then
            ui.next_time = other;
        end
        -- Search box, next on the toolbar row.  Typing in it fades back every
        -- marker whose label does not match, which is icon_dim's doing; nothing
        -- is hidden, so the map keeps its shape while a search narrows it.
        local search_x = UI_MARGIN + time_w + TOGGLE_GAP;
        -- Sized off the row it sits on. Tools scales the whole line, Search W
        -- the width. The face is Segoe, drawn by the field itself, so the
        -- window font is left alone for the icons on this row.
        local search_h = imgui.GetFrameHeight() * SEARCH_H_MULT
                         * cfg.scale_tool / 100;
        -- The glyphs fill the box. The pixel size is taken from the bar's
        -- height, so Tools growing the bar grows the text with it.
        local search_px = math.max(13, math.floor(search_h * 0.62 + 0.5));
        -- Nudged down by half of what it gives up, so the shorter box sits on
        -- the middle of the row rather than riding its top edge.
        local search_y = UI_MARGIN + (row_h - search_h) / 2;
        -- The room the icons after the box need, at the size Tools draws them.
        local tools_w = TOGGLE_GAP * 3
                        + icon_width(WARP_ITEM_ICON, row_h)
                        + icon_width(RING_ITEM_ICON, row_h);
        for _, file in ipairs(TOGGLES) do
            tools_w = tools_w + icon_width(file, row_h) + TOGGLE_GAP;
        end
        -- The row is placed by absolute cursor position and does not wrap, so a
        -- full-width box would carry the toggles and the warp icons off the edge
        -- with no way to press them back.  A share of the width instead, which
        -- leaves FIELD_W alone at 1080p and above; Search W widens that share,
        -- but never into the room the icons beside it need.  Never below the
        -- share it always had, so a large Tools eats its own room, not the box's.
        local base     = math.min(FIELD_W, view_w * 0.35);
        -- The cog sits in the top-right corner, past the warp icons.  Same
        -- height as the past/present switch and Multisend: Tools sizes all
        -- three, and the art's own aspect sets the width.
        local cog_w = icon_width('cog.png', row_h);
        local search_w = math.min(base * cfg.scale_searchw / 100,
                                  math.max(base, view_w - search_x
                                                 - tools_w - cog_w - TOGGLE_GAP
                                                 - UI_MARGIN));
        imgui.SetCursorPos({ search_x, search_y });
        local search_sx, search_sy = imgui.GetCursorScreenPos();
        -- Handed the keyboard on the frame after an open, when the setting asks
        -- for it.  ImGui takes the focus request for the next item drawn.
        --
        -- Tab out of the box.  ImGui hands the caret back on its own from any
        -- item it stops being shown, so the box is drawn under a second id for
        -- the one frame that asks for it: same text, same hint, same width, so
        -- nothing on screen moves, and the frame after goes back to the first
        -- id with the caret gone.  There is no call that drops it outright --
        -- Ashita's ImGui exposes no ClearActiveID -- and handing the focus to a
        -- neighbour instead would leave it sat on the toggle beside the box.
        local search_focus = ui.focus_next;
        ui.focus_next = false;
        local _, search_hot, search_on = ui.style.field(
            ui.search_blur and '##ubermap_search_tab' or '##ubermap_search',
            search_sx, search_sy, search_w, search_h,
            ui.search, FIELD_MAX, 'Search',
            search_px,
            search_focus);
        ui.search_blur = false;
        -- Only while the mouse is working the field, the way the editor's rows
        -- below feed it: the caret sitting in the box is not enough on its own,
        -- or the map could not be clicked for as long as a search was being
        -- typed -- including, with Search Focus On Open ticked, the frame the
        -- map opens in.  Held mouse included, so dragging a selection across
        -- the text does not pan.
        ui.hot = ui.hot or search_hot
                 or (search_on and imgui.IsMouseDown(0));
        -- The caret being in the box, which is the whole of it rather than the
        -- mouse's share above: the arrows walk the text, Enter and Escape leave
        -- the field, and none of the three are the map's while it is being
        -- typed into -- including, with Search Focus On Open ticked, the frame
        -- the map opens in.
        ui.kb_typing = ui.kb_typing or search_on;

        -- Reframed on every change to the text, so narrowing a search closes in
        -- on what is left.  Only on a change: refitting every frame would fight
        -- the wheel and the drag for the rest of the search.  Emptying the box
        -- goes the other way and pulls all the way back out to the whole map:
        -- clearing a search is how the next one starts, so the view starts over
        -- with it rather than being left inside the last match.
        if (ui.search[1] ~= ui.search_at) then
            ui.search_at = ui.search[1];
            -- A search frames the world, so it takes the view off a zone map
            -- first, at once rather than by glide: the frame it lands on is
            -- the search's, not the zone's group.
            ZONES.quit();
            if (ui.search_at ~= '') then
                zoom_to_search(view_w, view_h);
            else
                zoom_to_map(view_w, view_h);
                ui.focus = nil;
            end
        end

        -- Toggle icons, sharing the search box's line.
        local tx_at = search_x + search_w + TOGGLE_GAP;
        for _, file in ipairs(TOGGLES) do
            local hit, tw = icon_button('toggle_' .. file, file,
                                        tx_at, UI_MARGIN, row_h,
                                        cfg.toggle[file] and COL_ICON_OFF or COL_ICON,
                                        (cfg.toggle[file] and 'Show ' or 'Hide ')
                                        .. (TOGGLE_NAME[file] or file));
            if (hit) then
                cfg.toggle[file] = not cfg.toggle[file];
                settings.save();
            end
            if (tw > 0) then
                tx_at = tx_at + tw + TOGGLE_GAP;
            end
        end

        -- Instant Warp, last on that line.  It uses the scroll instead of
        -- filtering the map, so it is drawn dim and takes no press while none
        -- is carried.
        local warp_hit, warp_w =
            icon_button('warpitem', WARP_ITEM_ICON, tx_at, UI_MARGIN, row_h,
                        ui.errand.has_warp and COL_ICON or COL_ICON_OFF,
                        ui.errand.has_warp and 'Use Instant Warp scroll'
                            or 'No Instant Warp scroll in inventory');
        if (warp_hit and ui.errand.has_warp) then
            send_cmd(WARP_ITEM_CMD);
        end
        if (warp_w > 0) then
            tx_at = tx_at + warp_w + TOGGLE_GAP;
        end

        -- Warp Ring, after the scroll.  It takes two presses from cold - one to
        -- put the ring on, one to use it - so the icon is lit only on the step
        -- that warps, and the tooltip says which step it is on.  Equipping is
        -- queued rather than sent, so the map stays up for the second press.
        local left = RING_EQUIP_WAIT - (os.clock() - ui.ring_at);
        local ring_tip = ui.ring == 'use'   and 'Use Warp Ring'
                      or ui.ring == 'equip' and 'Equip Warp Ring to ring1'
                      or ui.ring == 'wait'  and ('Equipping Warp Ring (%ds)'):fmt(math.max(math.ceil(left), 0))
                      or 'No Warp Ring in inventory or Mog Wardrobe';
        if (icon_button('warpring', RING_ITEM_ICON, tx_at, UI_MARGIN, row_h,
                        ui.ring == 'use' and COL_ICON or COL_ICON_OFF, ring_tip)) then
            if (ui.ring == 'use') then
                send_cmd(RING_ITEM_CMD);
            elseif (ui.ring == 'equip') then
                queue_cmd(('/equip ring1 "%s" %d'):fmt(RING_ITEM_NAME, ui.ring_bag or 0));
                ui.ring_at = os.clock();
                ui.ring    = 'wait';  -- held here until the next poll reads it back
            end
        end

        -- Settings cog, top-right of the map. The same panel '/um config'
        -- opens. assets/cog.png, fitted to the toolbar row the way the
        -- past/present switch and Multisend are, at Multisend's lit opacity
        -- whether the panel is open or shut.  Missing art draws nothing and
        -- leaves '/um config' as the way in.
        if (icon_button('cog', 'cog.png', view_w - UI_MARGIN - cog_w, UI_MARGIN,
                        row_h, COL_MSS_ON, 'UberMap Settings')) then
            ui.config = not ui.config;
        end

        -- Config panel, pinned to the viewport's top-right corner, under the
        -- cog, laid out the way VanaCore lays out its settings.  The map's
        -- own labels stay on the face this panel picks.  ImGui writes
        -- into the tables cfg keeps and repack_cols turns those back into the
        -- words the draw lists take, so the map retints as a picker moves; the
        -- scales are read straight off cfg, so it resizes as a knob is
        -- dragged.  Behind '/um config' rather than the point editor: recolouring
        -- is something a player does to their own map, while the editor moves
        -- the markers everybody gets.
        -- Where it stands, while it does, for the vendor panel and legend to
        -- stay out of its way.
        ui.cfg_rect = nil;
        if (ui.config) then
            local st = ui.style;
            -- The picker's square and hue bar, its alpha bar, and the RGB and
            -- hex rows under them.  AlphaPreview is ImGui 1.81's; 1.92 shows
            -- the alpha by default and dropped the name.
            local pick_flags = bit.bor(ImGuiColorEditFlags_AlphaBar,
                                       ImGuiColorEditFlags_PickerHueBar,
                                       ImGuiColorEditFlags_DisplayRGB,
                                       ImGuiColorEditFlags_DisplayHex,
                                       rawget(_G, 'ImGuiColorEditFlags_AlphaPreview') or 0);
            -- The map's own label colours.
            local picks = { { 'Text',       cfg.col_text },
                            { 'Outline',    cfg.col_outline },
                            { 'Background', cfg.col_bg } };
            -- The rows that are not about how the map looks, on the end of
            -- the panel: the name, the box the switch edits, and the cfg key
            -- it writes.  The box is built from cfg on the frame it is drawn
            -- rather than kept, so a toggle made from '/um' shows here without
            -- anything having to be told about it.
            local checks = { { 'Warp NPC Opens Map',
                               { cfg.autoopen }, 'autoopen' },
                             { 'Favorites Widget',
                               { cfg.widget }, 'widget' },
                             { 'Widget Cancel Button',
                               { cfg.fw_cancel }, 'fw_cancel' },
                             { 'Widget Group By Zone',
                               { cfg.fw_group }, 'fw_group' },
                             { 'EXP Guide Pickup',
                               { cfg.guide }, 'guide' },
                             { 'Search Focus On Open',
                               { cfg.focus }, 'focus' },
                             { 'Hide Uberwarp Chat',
                               { cfg.quiet }, 'quiet' },
                             { 'Full Size Zone Maps',
                               { cfg.zone_full }, 'zone_full' },
                             { 'Zone Levels',
                               { cfg.levels }, 'levels' },
                             { 'Color By Your Level',
                               { cfg.level_con }, 'level_con' },
                             { 'Vendor Points',
                               { cfg.vendors }, 'vendors' } };
            -- Every slider: the name it is drawn under, the box it edits, the
            -- cfg key it writes, its bounds, the step a drag lands on, and the
            -- unit after its value.  Size is one of them rather than a case of
            -- its own.
            local nums = { { 'Size', ui.font_px, 'font_px',
                             FONT_PX.min, FONT_PX.max, 1, 'px' } };
            for _, row in ipairs(SCALE.rows) do
                table.insert(nums, { row[2], ui.scale[row[1]], row[1],
                                     SCALE.min, SCALE.max, SCALE.step, '%' });
            end

            -- In unscaled pixels: a 44 title bar with a 21 close box, labels
            -- 24 in from the left, controls 18 in from the right, rows of 30,
            -- and each group's heading 8 under the row before it and 26 tall.
            local title     = 'UberMap Settings';
            local label_px  = st.S(st.BODY);
            local title_px  = st.S(st.BODY);
            local margin_l  = st.S(24);
            local margin_r  = st.S(18);
            local line_h    = st.S(30);
            local title_h   = st.S(44);
            local close_box = st.S(21);
            -- The face drop-down fits its longest name, a slider is 180, and a
            -- swatch takes the room its widest label could need.
            local font_w = 0;
            for _, name in ipairs(FONT_PX.list) do
                font_w = math.max(font_w, st.measure((name ~= '') and name or FONT_PX.own_name,
                                                     'text', st.S(st.SMALL + 0.5)));
            end
            local pick_w   = math.min(st.S(200), math.max(st.S(110), font_w + st.S(40)));
            local slider_w = st.S(180);
            local ctrl_w   = math.max(pick_w, slider_w, st.swatch_width());
            local label_w = math.max(st.measure('Font', 'text', label_px),
                                     st.measure('Bold', 'text', label_px));
            for _, num in ipairs(nums) do
                label_w = math.max(label_w, st.measure(num[1], 'text', label_px));
            end
            for _, pick in ipairs(picks) do
                label_w = math.max(label_w, st.measure(pick[1], 'text', label_px));
            end
            for _, chk in ipairs(checks) do
                label_w = math.max(label_w, st.measure(chk[1], 'text', label_px));
            end
            local panel_w = math.max(margin_l + label_w + st.S(18) + ctrl_w + margin_r,
                                     margin_l + st.measure(title, 'semi', title_px) + st.S(10)
                                     + close_box + margin_r);
            -- The title bar and its rule, 10 down to the first heading, the two
            -- headings, a row each for the face, Bold, and every slider, swatch
            -- and switch, and 14 under the last.
            local head_h  = st.S(8) + st.S(26);
            local panel_h = title_h + 1 + st.S(10) + head_h * 2
                            + line_h * (2 + #nums + #picks + #checks) + st.S(14);
            local px = origin_x + view_w - UI_MARGIN - panel_w;
            -- Under the cog, so that corner control stays the one that toggles
            -- the panel. The X on the title bar is the other way to close it.
            local py = origin_y + UI_MARGIN + row_h + st.S(4);
            ui.cfg_rect = { x = px, y = py, w = panel_w, h = panel_h };
            local dl = imgui.GetWindowDrawList();
            st.plate(dl, px, py, panel_w, panel_h);
            -- The panel is a solid block over the map, so the gaps between its
            -- rows have to swallow a drag as much as the widgets do.
            ui.hot = ui.hot
                     or (mouse_x >= px and mouse_x <= px + panel_w
                         and mouse_y >= py and mouse_y <= py + panel_h);

            -- A warp list or the right-click menu lying over the panel owns
            -- the cursor, as it does over a toolbar icon: no close, no band.
            local veto = ui.warp_hot or ui.ctx_hot;
            local lx = px + margin_l;
            local rx = px + panel_w - margin_r;
            local title_cy = py + title_h / 2;
            st.title(dl, lx, title_cy, title, title_px);
            local closed, close_hot = st.close('##ubermap_cfg_x', rx - close_box / 2,
                                               title_cy, close_box, veto);
            ui.hot = ui.hot or imgui.IsItemHovered();
            if (close_hot and not ui.gp_active) then
                st.tooltip('Close');
            end
            if (closed) then
                ui.config = false;
            end
            dl:AddLine({ px, py + title_h }, { px + panel_w, py + title_h },
                       st.u32(st.P.border), 1);
            local y = py + title_h + 1 + st.S(10);

            -- A group's heading: teal small capitals and a rule to the right.
            local function heading(name)
                y = y + st.S(8);
                st.heading(dl, lx, y + st.S(12), name, rx - lx);
                y = y + st.S(26);
            end
            -- A row: the hover band while the pointer is on it, and its middle.
            local function line_at()
                local top = y;
                y = y + line_h;
                if (not veto and imgui.IsWindowHovered()
                    and mouse_x >= px + st.S(4) and mouse_x < px + panel_w - st.S(4)
                    and mouse_y >= top and mouse_y < top + line_h) then
                    st.fill(dl, px + st.S(4), top, panel_w - st.S(8), line_h,
                            st.P.hover, st.S(3), 0.8);
                end
                return top + line_h / 2;
            end

            -- Face drop-down.  The row is labelled; the closed face names the
            -- file, with ProggyClean standing in for ImGui's own.
            heading('Look');
            local cy = line_at();
            st.label(dl, lx, cy, 'Font', label_px);
            local shown = (cfg.font ~= '') and cfg.font or FONT_PX.own_name;
            local open, combo_hot = st.combo('##ubermap_font', rx - pick_w, cy, pick_w,
                                              shown, function ()
                for _, name in ipairs(FONT_PX.list) do
                    if (imgui.Selectable(((name ~= '') and name or FONT_PX.own_name)
                                         .. '##ubermap_font_' .. name,
                                         name == cfg.font)) then
                        cfg.font = name;
                        settings.save();
                    end
                end
            end);
            -- The list stands outside the panel's rect, so a drag over it
            -- would pan the map underneath without this.
            ui.hot = ui.hot or open or combo_hot;

            -- Bold, under the face it weights.  Saved on the spot like the
            -- switches under Options.
            cy = line_at();
            st.label(dl, lx, cy, 'Bold', label_px);
            local bold_on, bold_flip, bold_hot = st.switch(
                '##ubermap_bold', rx - st.S(32), cy, cfg.bold, veto);
            ui.hot = ui.hot or bold_hot;
            if (bold_flip) then
                cfg.bold = bold_on;
                settings.save();
            end

            -- The Size slider and the scale sliders.  The map reads cfg every
            -- frame, so a scale takes effect as its knob is dragged.
            for _, num in ipairs(nums) do
                cy = line_at();
                st.label(dl, lx, cy, num[1], label_px);
                local v, changed, typing, hot = st.slider(
                    '##ubermap_' .. num[3], rx - slider_w, cy, slider_w,
                    num[2][1], num[4], num[5], num[6], num[7], veto);
                if (changed) then
                    -- Clamped rather than trusted: a value clicked open takes
                    -- a typed number as well as a drag, and a zero or a
                    -- four-digit one is a map with no labels or no markers on
                    -- it.  Written back so the slider shows what was taken.
                    num[2][1] = v;
                    cfg[num[3]] = math.min(math.max(num[2][1], num[4]), num[5]);
                    num[2][1]   = cfg[num[3]];
                    ui.cfg_dirty = true;
                end
                -- Held while a typed number's box has the keyboard, so the
                -- arrows, Enter and Escape are that box's and not the map's.
                -- The number lands on Enter, a save as the drag's does.
                ui.cfg_typing = ui.cfg_typing or typing;
                ui.hot = ui.hot or hot or typing;
            end

            -- A swatch per colour, its hex beside it.  A click opens its
            -- picker left of the panel, over the map it is recolouring, the
            -- top level with the row.
            for _, pick in ipairs(picks) do
                cy = line_at();
                st.label(dl, lx, cy, pick[1], label_px);
                local pid = '##ubermap_pick_' .. pick[1];
                local picking = imgui.IsPopupOpen(pid) == true;
                local tapped, swatch_hot = st.swatch(pid .. '_swatch', rx, cy, pick[2], picking);
                ui.hot = ui.hot or swatch_hot;
                if (tapped and not veto) then
                    imgui.OpenPopup(pid);
                    picking = true;
                end
                if (picking) then
                    -- Held inside the view: ImGui leaves a popup placed by
                    -- hand where it is put, off the bottom or not.  380 is
                    -- about the picker's height at 230 wide.
                    local top = math.max(origin_y, math.min(cy - st.S(20),
                                         origin_y + view_h - st.S(380)));
                    imgui.SetNextWindowPos({ px - st.S(8), top }, ImGuiCond_Always, { 1, 0 });
                end
                local pop_c, pop_v = st.push_popup();
                if (imgui.BeginPopup(pid)) then
                    local face_on = st.push('text', st.S(st.SMALL + 1));
                    imgui.SetNextItemWidth(st.S(230));
                    if (imgui.ColorPicker4('##ubermap_picker_' .. pick[1],
                                           pick[2], pick_flags)) then
                        -- Repacked on the frame it moved, so the map retints
                        -- under the picker rather than at the end of the drag.
                        repack_cols();
                        ui.cfg_dirty = true;
                    end
                    if (face_on) then
                        st.pop();
                    end
                    imgui.EndPopup();
                end
                st.pop_popup(pop_c, pop_v);
                -- The picker stands outside the panel's rect, and ImGui counts
                -- a popup as part of the map window it was opened from, so a
                -- drag across it would pan the map underneath without this.
                ui.hot = ui.hot or picking;
            end

            -- The switches, last rows of the panel.  Saved on the spot rather
            -- than deferred through cfg_dirty like the pickers and the boxes:
            -- a switch reports its change once, not once a frame for as long
            -- as the mouse is held.
            heading('Options');
            for _, chk in ipairs(checks) do
                cy = line_at();
                st.label(dl, lx, cy, chk[1], label_px);
                local on, changed, hot = st.switch(
                    '##ubermap_' .. chk[3], rx - st.S(32), cy, chk[2][1], veto);
                ui.hot = ui.hot or hot;
                if (changed) then
                    chk[2][1] = on;
                    cfg[chk[3]] = chk[2][1];
                    -- Ticking it back on is asking to see it, and a B press
                    -- earlier in this visit is otherwise only cleared by
                    -- walking off the NPC.
                    if (chk[3] == 'widget') then
                        ui.fw_hide = false;
                    end
                    -- Zone textures were created at the other size; dropped
                    -- so the next look at a zone loads it at this one.  At
                    -- the head of the next frame rather than here: a zone
                    -- map drawn earlier in this one still has its art waiting
                    -- to be rendered.
                    if (chk[3] == 'zone_full') then
                        ZONES.stale = true;
                    end
                    settings.save();
                end
            end
            -- The write itself is flushed from d3d_present rather than here, so
            -- a change still reaches the file on the frame the panel or the map
            -- is closed out from under it.
        end

        -- Everything below the toolbar row stacks from here.
        local edit_y = UI_MARGIN + row_h + TOGGLE_GAP;

        -- Editor panel, stacked under the toolbar row.  Its widgets feed
        -- ui.hot too, so dragging in them edits text instead of panning.  A
        -- zone map puts its tabs and panel here instead, and edits its markers
        -- by hand on the art; see ZONES.edit.
        if (ui.edit and ui.zone == nil) then
            if (ui.sel == nil) then
                outlined_text(imgui.GetWindowDrawList(),
                              origin_x + UI_MARGIN, origin_y + edit_y,
                              'ctrl+click the map to add or grab a point');
            else
                -- Rows are placed by hand rather than by flow, so the panel does
                -- not depend on the child's cursor advancing a particular amount.
                imgui.SetCursorPos({ UI_MARGIN, edit_y });
                imgui.SetNextItemWidth(FIELD_W);
                imgui.InputTextWithHint('##ubermap_pt_name', 'Name', ui.edit_name, FIELD_MAX);
                local hot = imgui.IsItemActive() or imgui.IsItemHovered();
                -- A hyphen in a point's name is a character.  The minus key
                -- that switches era stays with the field while it has the caret,
                -- the same way the search box keeps it.
                ui.kb_typing = ui.kb_typing or imgui.IsItemActive();

                imgui.SetCursorPos({ UI_MARGIN, edit_y + EDIT_ROW });
                imgui.SetNextItemWidth(FIELD_W);
                imgui.InputTextWithHint('##ubermap_pt_group', 'Group', ui.edit_group, FIELD_MAX);
                hot = hot or imgui.IsItemActive() or imgui.IsItemHovered();
                ui.kb_typing = ui.kb_typing or imgui.IsItemActive();

                if (ui.edit_name[1] ~= ui.sel.label or ui.edit_group[1] ~= ui.sel.group) then
                    ui.sel.label, ui.sel.group = ui.edit_name[1], ui.edit_group[1];
                    ui.dirty = true;
                end

                imgui.SetCursorPos({ UI_MARGIN, edit_y + EDIT_ROW * 2 });
                imgui.Text(('%d, %d'):fmt(ui.sel.x, ui.sel.y));
                imgui.SetCursorPos({ UI_MARGIN, edit_y + EDIT_ROW * 3 });
                if (imgui.Button('Delete')) then
                    delete_point(ui.sel);
                    ui.sel = nil;
                end
                ui.hot = ui.hot or hot or imgui.IsItemHovered();
                -- A point with a zone map gets its art laid over the world
                -- and a Span slider under these, to line the two up.
                ZONES.edit_world(origin_x, origin_y, edit_y + EDIT_ROW * 4);
            end
        end

        -- Source-image pixel under the cursor, for typing into a point's
        -- coordinates.  Independent of zoom and pan, so the same spot on the map
        -- always reads the same numbers.  A zone map reads out its own.
        if (ui.edit and over_map and ui.zone == nil) then
            local mx = math.floor(mm.to_map(mouse_x, ui.pan_x, ui.zoom, origin_x));
            local my = math.floor(mm.to_map(mouse_y, ui.pan_y, ui.zoom, origin_y));
            -- Twice the size the rest of the map's text is at, rather than twice
            -- ImGui's own: the readout is a number being read off a map that has
            -- already been sized, so it follows the Size slider up and down.
            outlined_text(imgui.GetWindowDrawList(), origin_x + 6, origin_y + view_h - 30,
                          ('%d, %d'):fmt(mx, my), false,
                          ui.font_scale * READOUT_SCALE);
        end

        -- Multisend, pinned to the viewport's bottom-right corner.  Art only:
        -- with no icon there is nothing to press and the map keeps sending the
        -- way it always did.
        local mss_w = icon_width(MSS_ICON, row_h);
        if (icon_button('mss', MSS_ICON, view_w - UI_MARGIN - mss_w,
                        view_h - UI_MARGIN - row_h, row_h,
                        cfg.mss and COL_MSS_ON or COL_MSS_OFF,
                        cfg.mss and 'Multisend on: warps go to every character'
                                 or 'Multisend off: warps go to this character only')) then
            cfg.mss = not cfg.mss;
            settings.save();
        end

        -- A zone map's tabs, where the editor's fields go on the world map.
        -- Ahead of the panel, which docks under them.
        ZONES.tabs(origin_x, origin_y, edit_y, view_w, view_h);
        VENDORS.panel(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, edit_y, row_h);
        -- A route's chart has its vendors docked there instead of warps.
        VENDORS.aboard(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y);
        -- The legend of the points' colours in the bottom-right corner, then
        -- the panel of the point last clicked down the right, which stops
        -- short of it.
        VENDORS.pane(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h,
                     VENDORS.legend(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h));

        -- The three panels, in the order they stack: favorites over the map,
        -- a zone's warp list over that, and the right-click menu over both.
        draw_favs(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y, row_h);
        draw_warp_popup(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y);
        draw_ctx_menu(origin_x, origin_y, view_w, view_h, mouse_x, mouse_y);
    end
    imgui.EndChild();

    if (ui.next_time ~= nil) then
        set_time(ui.next_time);
        ui.next_time = nil;
    end

    -- One write per finished edit, rather than one per frame of a drag.
    if (ui.dirty and not ui.moving) then
        save_points();
        ui.dirty = false;
    end
end

-- The one place the font atlas may be written to: outside any frame, once per
-- load.  Everything after this only ever pushes what was baked here.
ashita.events.register('load', 'ubermap_load', function ()
    FONT_PX.bake_all();
    ui.style.bake();
end);

ashita.events.register('d3d_present', 'ubermap_present', function ()
    -- Scale and the switch animation, before the widget or the map draws.
    ui.style.frame();
    -- Every frame rather than only while the map is up: the favorites widget
    -- takes clicks too, and is up without it.  The release lands next frame.
    unstick_mouse();
    local now = os.clock();
    pump_escape(now);
    pump_guide(now);

    -- Has the cursor moved since the last frame?  Answered here, ahead of
    -- everything that draws, so the map and the widget both read the one
    -- answer however they are ordered.  The first frame has nothing to compare
    -- against and counts as still, or loading the addon with the cursor
    -- anywhere near the map would read as the mouse taking over.
    local px, py = imgui.GetMousePos();
    ui.ptr_moved = (ui.ptr_x ~= nil) and (px ~= ui.ptr_x or py ~= ui.ptr_y);
    ui.ptr_x, ui.ptr_y = px, py;

    -- One write per drag rather than one per frame of it: a colour picker
    -- reports a change on every frame the mouse moves inside it, and a slider
    -- does the same for as long as its knob is dragged.  Checked here rather
    -- than on the panel, and against the frame before it, so a change still
    -- lands on the frame the panel or the map is closed out from under it.
    if (ui.cfg_dirty and not imgui.IsMouseDown(0) and not ui.cfg_typing) then
        ui.cfg_dirty = false;
        settings.save();
    end
    ui.cfg_typing = false;
    -- Cleared here and written by the draw, so a map put away with the caret in
    -- the search box does not leave the keys deaf behind it.
    ui.kb_typing  = false;

    -- What the map's text is scaled by, resolved once here rather than per
    -- label.  Ahead of the map, and of the readout and labels it draws through
    -- outlined_text.
    --
    -- A settings file that has never been near the Size slider carries zero,
    -- which stands for the size ImGui's own font already comes out at: there is
    -- no frame to ask that of until now, so it is answered here and written
    -- back the first time, and the slider opens showing the number rather than
    -- a nought.
    -- Clamped on the way in like every other write to it, or an Ashita
    -- configured with a font outside the bounds would put a number in the box
    -- that the next login silently shrinks.
    local base = imgui.GetFontSize();
    if (cfg.font_px == FONT_PX.own) then
        cfg.font_px   = math.min(math.max(math.floor(base + 0.5), FONT_PX.min),
                                 FONT_PX.max);
        ui.font_px[1] = cfg.font_px;
    end
    -- A picked face is baked at FONT_PX.bake rather than at whatever ImGui's own
    -- font measures, and pushing it is what the scale then multiplies, so the
    -- divisor has to follow the face or the Size slider would mean two
    -- different things depending on which one is up.
    if (FONT_PX.face()) then base = FONT_PX.bake; end
    ui.font_scale = (base > 0) and (cfg.font_px / base) or 1.0;

    -- Ahead of everything else, and unconditionally: the widget is up on the
    -- NPC alone, so it has to be drawn on the frames the map returns out of
    -- below as well as the ones it does not.
    --
    -- Which means the world has to be read on those frames too, since that is
    -- what puts the widget up.  Kept behind the toggle: with the widget off
    -- nothing outside the map reads this, and the poll walks a thousand-odd
    -- entity slots.  The map's own call below stands for when it is off, and
    -- costs nothing extra here -- poll_near rate-limits itself.
    if (cfg.widget) then
        poll_near(now);
    end
    draw_fav_widget();

    -- The map's presses are only worth swallowing on the frames it is drawn:
    -- nav.pump is what acts on them, and every early return below -- put away
    -- by the step just taken, no texture, and further down a window ImGui
    -- collapsed or sized to nothing -- leaves nothing to do the acting.
    -- Blocked presses nothing acts on is a D-pad dead in the game's own menus
    -- as well as on the map, with nothing on screen to say why.  Put out here
    -- and set again where the press is actually acted on.
    ui.gp_ready = false;

    if (not ui.is_open[1]) then
        return;
    end

    -- Walking away puts the map away: it covers most of the screen, so leaving
    -- it up while moving is never what was wanted.
    if (player_moved()) then
        ui.is_open[1] = false;
        return;
    end

    poll_near(now);

    load_texture();
    if (ui.texture == nil) then
        ui.is_open[1] = false;
        return;
    end

    local display = imgui.GetIO().DisplaySize;
    imgui.SetNextWindowSize({ display.x * 0.9, display.y * 0.9 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowPos({ display.x * 0.05, display.y * 0.05 }, ImGuiCond_FirstUseEver);

    -- ImGui moves a window when you drag any empty part of it, child windows
    -- included, which fights the map's own panning.  Hold shift to move the
    -- window; otherwise it stays put and a drag pans the map instead.
    --
    -- And it never raises itself over anything, because it takes its clicks by
    -- hover rather than focus and has no use for being in front: at 90% of the
    -- screen it would otherwise bury the favorites widget, and every other
    -- addon's window with it, on the first click anywhere in it.
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoScrollbar,
                          ImGuiWindowFlags_NoScrollWithMouse);
    -- The one frame it opens, the map takes the front of the stack, or it
    -- comes up buried under whatever addon window was focused last (fancychat
    -- covers most of the screen and made it unclickable).  NoBringToFrontOnFocus
    -- would veto the raise even with SetNextWindowFocus, so it is left off for
    -- this frame only; every later frame it goes back on and clicks in the map
    -- leave the stack alone, keeping the favorites widget on top.
    if (ui.raise_next) then
        ui.raise_next = false;
        imgui.SetNextWindowFocus();
    else
        flags = bit.bor(flags, ImGuiWindowFlags_NoBringToFrontOnFocus);
    end
    if (not imgui.GetIO().KeyShift) then
        flags = bit.bor(flags, ImGuiWindowFlags_NoMove);
    end

    -- No title bar and a 2px border, so the map runs nearly to the edges.
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 4, 4 });
    if (imgui.Begin('UberMap', ui.is_open, flags)) then
        local view_w, view_h = imgui.GetContentRegionAvail();
        if (view_w > 0 and view_h > 0) then
            ui.gp_ready = true;
            draw_map(view_w, view_h);
        end
    end
    imgui.End();
    imgui.PopStyleVar();
end);

ashita.events.register('packet_in', 'ubermap_packet_in', function (e)
    -- The teleport masks, which say which destinations are registered.  Taken
    -- off the wire rather than out of the client's own copy: the layout here is
    -- the server's own header file, while the copy's is an offset in a struct
    -- that has to be guessed right.
    if (e.id == MASK_PACKET) then
        -- Every 0x63 that is not the one wanted reads back nil, which would
        -- throw away a block already in hand, so only a good one is taken.
        ui.masks = unlocks.read_packet(e.data) or ui.masks;
        return false;
    end

    local at = NPC_EVENT[e.id];
    if (at == nil) then
        return false;
    end

    -- Read as two bytes rather than through struct: Ashita ships that library
    -- but nothing here requires it, and a little-endian short is two bytes.
    -- e.data carries the 4 byte header, so a packet offset is a 1-based string
    -- index already; a short packet leaves the bytes nil instead of throwing.
    local lo, hi = e.data:byte(at + 1), e.data:byte(at + 2);
    if (lo == nil or hi == nil) then
        return false;
    end

    local index = lo + hi * 256;
    local name  = AshitaCore:GetMemoryManager():GetEntity():GetName(index);
    if (name == nil or name == '') then
        return false;
    end

    -- A talk the map's own command started is not a reason to reopen it: the
    -- send closed it on purpose.
    -- cfg.autoopen is the '/um config' checkbox: with it off the NPC is walked
    -- up to in peace, and Y at the favorites widget or '/um' puts the map up.
    -- Only NPCs with rows on the map open it: a maw has none.
    local zid = AshitaCore:GetMemoryManager():GetParty():GetMemberZone(0);
    if (WARP_ICON[warp_npc_type(name, zid)] ~= nil and cfg.autoopen
        and os.clock() - ui.sent_at > SEND_QUIET) then
        show();
    end

    return false;
end);

ashita.events.register('command', 'ubermap_command', function (e)
    local args = e.command:args();
    if (#args == 0) then
        return;
    end

    local cmd = args[1]:lower();
    if (cmd ~= '/ubermap' and cmd ~= '/um') then
        return;
    end

    e.blocked = true;

    local sub = args[2] ~= nil and args[2]:lower() or nil;

    if (sub == 'config') then
        ui.config = not ui.config;
        -- Opens the map with it: the panel is drawn on the map, so turning it
        -- on with the map shut would put it nowhere.  Through show(), which is
        -- what clears a right-click menu and its veto left over from the last
        -- time the map was up; a map already open is left exactly as it is.
        if (ui.config and not ui.is_open[1]) then
            show();
        end
        notify(('config panel: %s'):fmt(ui.config
            and 'on, top-right of the map'
            or 'off'));
        return;
    end

    if (sub == 'edit') then
        ui.edit = not ui.edit;
        if (ui.edit) then
            if (not ui.is_open[1]) then
                show();
            end
        else
            ui.sel = nil;
        end
        notify(('point editor: %s'):fmt(ui.edit and 'on, ctrl+click the map' or 'off'));
        return;
    end

    -- Opening filters to whatever is in reach; closing leaves the toggles be.
    if (ui.is_open[1]) then
        ui.is_open[1] = false;
    else
        show();
    end
end);

--[[
* event: xinput_button
* desc : Whose the button is, and so whether the client sees it, is
*        gpn.pad -- which the pad's own self-check drives directly.  All that
*        is left here is turning its answer into the event's blocked flag.
--]]
ashita.events.register('xinput_button', 'ubermap_xinput', function (e)
    if (gpn.pad(ui, e.button, e.state, nav.h)) then
        e.blocked = true;
    end
end);

ashita.events.register('unload', 'ubermap_unload', function ()
    -- Unloading mid-press would leave Escape held down for the whole system,
    -- since nothing is left to run the frame that releases it.
    release_escape();
    ui.texture = nil;
    icon_tex = T{};
    ZONES.tex = { };
end);

--[[
* event: key_data
* desc : The keyboard's half of the gamepad, read the same way and in the same
*        order.  Whose a key is, and what it does, is gpn.key and the gpn.press
*        under it; here again all that is left is the blocked flag.
*
*        This is DirectInput's buffered stream -- the edges, as the game reads
*        them -- and not the WNDPROC key event.  Blocking that one only keeps a
*        key out of the client's text fields; movement, the camera and the
*        menus are all read from here and from the state buffer below, which is
*        why an arrow taken there still turned the camera.
--]]
ashita.events.register('key_data', 'ubermap_key_data', function (e)
    if (not gpn.key(ui, e.key, e.down, nav.h)) then
        return false;
    end
    e.blocked = true;
    return true;
end);

--[[
* event: key_state
* desc : DirectInput's immediate state buffer, read once a frame: what the game
*        polls a held key from, so blocking the edge above is not enough on its
*        own -- the camera turns for as long as an arrow is down, and it never
*        looks at the buffered stream to learn that.  gpn.state does the wiping;
*        the cast is all that has to happen here, since the buffer is raw bytes
*        and lib/gpnav.lua is kept clear of ffi.
--]]
ashita.events.register('key_state', 'ubermap_key_state', function (e)
    gpn.state(ui, ffi.cast('uint8_t*', e.data_raw), nav.h);
end);

--[[
* event: text_in
* desc : Drops Uberwarp's own chat lines while Hide Uberwarp Chat is ticked.
*        Every line it writes is stamped '[Uberwarp:<module>]', so a line is
*        its own only when both names are on it: matching the plugin name alone
*        would swallow anything else that so much as says the word, this addon
*        included.  The two are looked for apart rather than as one string
*        because the plugin writes a colour byte between them.  Blocked rather than emptied, which
*        keeps the line out of the log file as well.
--]]
-- The task modules Uberwarp names itself after, straight out of the plugin.
local UW_MODULE = T{
    'TaskHelper', 'HomePoint', 'SurvivalGuide', 'UnityWarp', 'CrystalWarp',
    'AbysseaConflux', 'AbysseaWarp', 'CastoffPoint', 'CavernousMaw', 'Elvorseal',
    'EschaEnter', 'EschanPortal', 'ProtoWaypoint', 'RunicPortal', 'ScalableArea',
    'Waypoint', 'WaitForZone', 'Wait',
};

ashita.events.register('text_in', 'ubermap_text_in', function (e)
    if (not cfg.quiet) then
        return;
    end

    local msg = e.message_modified;
    if (not msg:contains('Uberwarp')) then
        return;
    end

    for _, m in ipairs(UW_MODULE) do
        if (msg:contains(m)) then
            e.blocked = true;
            return;
        end
    end
end);
