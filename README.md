# UberMap

Ashita v4 addon by Seekey. A zoomable, pannable map of Vana'diel that warps you (using [Uberwarp](https://github.com/ThornyFFXI/Uberwarp)).   This is created for ACE players on the [CatsEye](https://catseyexi.com/) private server.
<img width="1748" height="977" alt="image" src="https://github.com/user-attachments/assets/bf20febe-6030-4eea-a17d-77ac633817c3" />


## Install

Drop the `UberMap` folder into `Ashita/addons/`, then `/addon load ubermap`.

| Command | Effect |
| --- | --- |
| `/ubermap`, `/um` | Toggle the map |
| `/ubermap edit` | Toggle the point editor |
| `/ubermap config` | Toggle the config panel (also the cog, top right of the map): map font, bold and size, the four scales, text, outline and background colours, and eight switches |

## The map

Mouse wheel zooms, left-drag pans, **shift**-drag moves the window/widget.  
A controller works it too — see [Gamepad map navigation](#gamepad-map-navigation).  
Talking to a warp NPC (other than a Cavernous Maw) opens it; or use `/um`.  
It closes itself once you walk away or a warp is used.  
The UberMap widget will open when approaching a warp point.

The **Past**/**Present** switch at the head of the toolbar swaps between the two maps of Vana'diel. With the pad or the keys already driving the map, **Back** (**Select**) or **-** does the same.  

## Warp list

Left-click a zone point — for a panel of that zone's destinations, or for a few zones, [a map of its own](#zone-maps). Clicking a row sends a Uberwarp command and closes the panel:

**Unity Concord** rows sit on all 49 zones a Unity Concord sends to, from every expansion, and send `/uw uc <zone>`, e.g. `/uw uc Yuhtunga Jungle`. They go live at any Unity Concord. Four of them need a key item, and read red without it:

| Zone | Key item |
| --- | --- |
| Wajaom Woodlands, Mount Zhayolm | Boarding permit |
| Alzadaal Undersea Ruins, Caedarva Mire | Captain Wildcat badge |

The rest, the Elshimo zones included, are open to everyone.

**Abyssea** rows sit on the zone whose Cavernous Maw leads there, at the maw itself — **Konschtat Highlands** (I-12), **La Theine Plateau** (E-4) and **Tahrongi Canyon** (H-12). Each sends `/uw aw <zone>`, naming the Vana'diel zone Uberwarp files the destination under rather than the Abyssea area, e.g. `/uw aw Konschtat Highlands`. The command is taken at a teleporter, so a row goes live when you stand at Ivan in Port San d'Oria, Ernst in Port Bastok, Willis in Port Windurst, Kierron in Heavens Tower, Vincent in Ru'Lude Gardens or Horst in Port Jeuno.

**Conflux** rows sit on those same three zones, eight to a set, and send `/uw ab <number>` — the number alone, because a Veridical Conflux only ever travels to the other seven standing in the same Abyssea area. Their grid references are places inside that area rather than on the map you clicked, so they read as a directory of where the eight are:

| | Abyssea - Konschtat | Abyssea - La Theine | Abyssea - Tahrongi |
| --- | --- | --- | --- |
| Conflux #1 | I-13 | E-3 | H-12 |
| Conflux #2 | G-10 | D-7 | H-9 |
| Conflux #3 | D-7 | G-8 | F-9 |
| Conflux #4 | H-8 | H-7 | G-7 |
| Conflux #5 | G-7 | I-10 | H-4 |
| Conflux #6 | F-5 | L-11 | H-6 |
| Conflux #7 | K-8 | K-6 | I-7 |
| Conflux #8 | J-4 | I-9 | J-5 |

A conflux row goes live only when you are stood at a **Veridical Conflux** *and* inside that row's own Abyssea area — being at a conflux is not enough, since all eight of every area carry the same name. From anywhere else they stay listed and grey.

A **Cavernous Maw** in La Theine Plateau, Konschtat Highlands or Tahrongi Canyon has no rows on the map — it only enters the Abyssea area behind it. Stand within 7 yalms of one and the favorites widget lists **Cavernous Maw - Enter Abyssea**, which sends `/uw ae`. That row is not a saved favorite: it is always there at a maw and nowhere else, so there is nothing to remove or reorder. The Wings of the Goddess maws elsewhere share the name but travel through time, so they are left alone.

**Runic Portal** rows sit on the zone each assault staging point stands in, at its portal, and send `/uw rp <staging point>`, e.g. `/uw rp Halvung`:

| Row | Zone | Position |
| --- | --- | --- |
| Azouph Isle Staging Point | Caedarva Mire | K-9 (map 1) |
| Dvucca Isle Staging Point | Caedarva Mire | I-9 (map 2) |
| Mamool Ja Staging Point | Bhaflau Thickets | H-11 |
| Halvung Staging Point | Mount Zhayolm | K-6 |
| Ilrusi Atoll Staging Point | Arrapago Reef | G-5 |
| Nyzul Isle Staging Point | Alzadaal Undersea Ruins | J-8 |

They go live at the **Runic Portal** in the Chamber of Passage, Aht Urhgan Whitegate (L-7), and nowhere else: the staging points' own portals share the name but only lead back, which Uberwarp has no command for. While you carry assault orders — Leujaoam, Mamool Ja, Lebros, Periqia, Ilrusi or Nyzul Isle — the portal offers only that assault's staging point, through a prompt of its own rather than the menu `/uw rp` drives, so every Runic Portal row reads red until the assault is done; talk to the portal yourself to go. Which staging points you have reached is not read, so one you have not still reads normal and the portal turns its `/uw` down.

### Row states

| Look | Meaning |
| --- | --- |
| Normal | Travels now |
| **Teal** | Already on your favorites list. Map's warp panel only — the favorites list is nothing but favorites |
| Grey | Wrong kind of NPC for where you stand, or a conflux in another Abyssea area; the icon says what to walk up to |
| **Red** | Never registered, a Runic Portal while you hold assault orders, or a Unity Concord destination whose key item you do not carry; takes no click from anywhere, hover says why. Outranks the teal, so a saved row you cannot reach still reads red |

## Zone maps

Most zone points open into a map of their own instead of a panel. Click one (or **A** on it) and the view glides down into the zone, and the zone's map fades in over the last of the glide. Every warp the zone holds becomes a marker at its spot on that map. That's 93 of the points with warps. The rest keep their panel on the world map, mostly because Remapster has no map for them yet (Kazham, Rabao, Fei'Yin and others).

- **Markers** are the warp's own icon, the same size at every zoom. Click one to send its warp, right-click it for the favorites menu. The ring says what the row's colour says in the panel: **red** never registered, **teal** on your favorites, faded for the wrong kind of NPC. Hover one for its name.
- **Tabs** run under the toolbar: **World map** to go back out, then one tab per map with a count of the warps on it. A zone drawn as several maps lists each one a warp is on: Caedarva Mire's three, Windurst Waters' north and south, and the second map of Kuftal Tunnel, Gustav Tunnel and Temple of Uggalepih (the fourth of Sea Serpent Grotto and Garlaige Citadel) for their Unity Concord. The three Abyssea zones list their Abyssea area as a second map, which is where the eight confluxes are. **LB** / **RB** or **[** / **]** step the tabs.
- **The warp list** stays docked under the tabs and covers every map, with a header for each. Hover a row and its marker lights, switching tabs if the row is on another map. Hover a marker and its row lights. Clicking a row sends it, as on the world map.
- **Leaving:** wheel back out, press **B** or **Esc**, or click **World map**. Any of these glides back to the zone's region with the zone still hovered, so **A** goes straight back in.

A zone opens on the map you're standing in if the game can tell, otherwise on the one you last looked at. Searching takes you out to the world map, and so does the past/present switch.

The art is the [Remapster](https://github.com/AkadenTK/remapster_maps) pack (`minimaps/ffxidb/`), reduced to 256 colours to keep the download small and kept in `assets/zones/` under Remapster's own `<zone id>_<map>.png` names. A point whose art isn't there keeps its panel on the world map. **Full Size Zone Maps** on the config panel trades sharpness for memory; see [Config panel](#config-panel). The art is licensed CC BY-SA 4.0; see [assets/zones/NOTICE.md](assets/zones/NOTICE.md).

### Placing markers

Markers start in the middle of the grid square their row's reference names, e.g. `(K-9)`. With `/um edit` on, **ctrl**+drag a marker on a zone map to put it exactly where the NPC stands. Letting go writes the spot back to that row in `lib/warps.lua`, touching only that one line. A readout in the bottom-left gives the grid reference under the cursor.

On the world map, **ctrl**+click a zone point that has a zone map and its art is laid over the world at half strength, with a **Span** slider under the point's fields. Drag it until the two line up. Letting go writes it to `lib/zonemaps.lua`.

The Survival Guide markers are placed by warping instead: `node tools/guides.mjs` takes every guide's warp in a live game and puts each guide's marker where that warp sets you down. It reads the spot from the game's own map table (through VanaMaps), so the square it lands in is the one `<pos>` gives. It needs VanaCore's MCP on and Uberwarp loaded. Stand at a Survival Guide on a GM character with 1,000 gil a warp. A guide the character hasn't registered is skipped, since the server sends nobody there. The run hops from guide to guide (about 10 seconds a warp) and ends in the zone it began in. A warp the server doesn't allow sends you to Lower Jeuno instead: the run reports it as refused and uses `!pos` to put you back beside the last guide. If the game gets stuck between zones, the run stops. It writes `xy`, and `map` where the zone map has several sheets, to each guide row in `lib/warps.lua`. It reports any grid reference the game disagrees with. `--dry` measures without writing, and `--only`, `--from` and `--skip` take part of the list. The results also go to `tools/guides.report.json`, where a resumed run adds to the last one.

The Home Point markers go on the crystals themselves: `node tools/homepoints.mjs` uses `!pos` to stand a GM character on every home point in a live game, and puts each row's marker where its `Home Point #N` crystal stands. It needs VanaCore's MCP on and Uberwarp's `homepoint.xml`, which gives every crystal's spot (Uberwarp itself needn't be loaded). It needs no gil and no home points registered. Log in anywhere: the run starts in the zone you're in, goes zone by zone, and puts you back where you began. As with the guides, the spot is carried onto the game's own map table, and the run writes `xy`, and `map` where the zone map has several sheets, to each home row in `lib/warps.lua`. It reports any grid reference the game disagrees with and any crystal that no row is for. Where `homepoint.xml`'s spot shows no crystal (Lower Jeuno's second), the run looks where the row's marker is now. If the map server goes down partway through (on a slow database a zone change's save can trip its 4-second watchdog), the run stops and names the zone to go on `--from` once you've logged back in. `--dry`, `--only`, `--from` and `--skip` work as they do for the guides, taking zone names; `--stay` leaves you at the last crystal. The results go to `tools/homepoints.report.json`, where a resumed run adds to the last one.

The Unity Concord markers are placed by taking every Unity warp: `node tools/unity.mjs` sends each destination's `/uw uc` from a Unity Concord in a live game and puts the zone's marker where the server sets you down. It needs VanaCore's MCP on and Uberwarp loaded. Stand at a Unity Concord on a GM character that has joined a Unity and has 100 accolades a warp (49 warps take 4,900). Before sending anything, the run checks that the character has joined a Unity. Until it has, the Concord shows its join menu, and Uberwarp's answer to that menu could sign the character up. A destination whose key item the character doesn't carry is skipped, the same as the map refuses its row. If Uberwarp reads a destination as locked (one with a `bitflag` in its `unitywarp.xml` that the Concord's menu doesn't set), it closes the menu without warping and says nothing. The run spots this in the packets and reports the destination as refused within a few seconds. Nothing stands where a Unity warp lands, so after each landing the run uses `!pos` to put you back beside the Concord, about 25 seconds a warp in all. It finds each zone by name in the game's own zone table and carries the landing onto the game's map table, as the guides run does. It writes `xy`, and `map` where the zone map has several sheets, to each Unity row in `lib/warps.lua`. It reports any grid reference the game disagrees with and what each warp cost. If a warp never lands, it shows what the chat log said. `--dry` measures without writing, though the warps are still taken and paid for, and `--only`, `--from` and `--skip` take part of the list by `/uw` alias. If the map server goes down, the run stops and names the destination to go on `--from`. The results go to `tools/unity.report.json`, where a resumed run adds to the last one. `--refused` takes only the destinations the last report has as refused.

With `--pos` the warp isn't taken at all. The run reads the spot each warp lands on from the server's `scripts/globals/unity.lua` (`--server` names the server's folder) and stands on it with `!pos`, then measures and writes it the same way. Every warp taken in game has landed on its spot to well under a hundredth of a yalm. This places the markers whose warp Uberwarp refuses (`--pos --refused`). It needs only a GM character, from anywhere, and ends by putting you back where you began.

## Toolbar

| Icon | Where | Does |
| --- | --- | --- |
| **Search** | After the past/present switch | Type to fade back every marker whose name does not match, and frame what is left: the view zooms to fit the matching zones on every keystroke. Spelling is forgiven once nothing on the map is spelled the way you typed it, so `juno` and `windhurst` still land where they were meant to -- but `norg` finds Norg rather than every Nor- zone near it.  Clearing search pulls the view back out to the whole map. |
| **Crystal**, **Guide**, **Unity**, **Abyssea**, **Conflux**, **Runic** | Right of search | Dim one to drop that kind of row. A zone with nothing left opens no panel |
| **Warp** | After them | `/item "Instant Warp" <me>` and closes the map. Lit only while the scroll (4181) is carried |
| **Warp Ring** | After that | Two steps, see below |
| **Settings** | Top right | The cog. Opens and closes the [config panel](#config-panel) under it, the same as `/um config` |
| **Multisend** | Bottom right | Prefixes every command the map sends with `/mss ` |
| **Heart** | Bottom left | Opens favorites. Hidden while the gamepad widget is on, since that lists the same rows.  Filters will completely hide results on this list |

**Warp Ring** works in two steps, since a ring must be worn before use. It looks for item 28540 in your bag and the eight Mog Wardrobes the client will equip out of, re-read twice a second like the scroll. Carrying none: dimmed and dead. Carrying one unworn: dimmed, and clicking sends `/equip ring1 "Warp Ring" <container>`, keeps the map open and goes dead for nine seconds while the ring lands. Wearing one: lit, and clicking sends `/item "Warp Ring" <me>` and closes the map. Hovering says which step it is on.  If you use LuAshitacast keep in mind they will battle each other.

While **Multisend** is lit every command — warp rows, scroll and ring alike — goes out through [Multisend](https://github.com/ThornyFFXI/Multisend) and repeats on every logged-in character. Off and dimmed until clicked.

**Favorites** are warp rows you saved, in your order. Right-click any row for *Add point to favorites list* — a row you cannot travel on right now works too, so a destination can be saved from anywhere. Each is named by its zone and row, e.g. `Windurst Woods - Home Point #2`. Clicking one warps exactly as its original row would. Stood at a Home Point, Survival Guide, Unity Concord, Abyssea teleporter, Veridical Conflux or Whitegate's Runic Portal the list narrows to the rows that NPC can send — the rest cannot be taken from there, so they are not listed — and stepping away brings the whole list back. A saved conflux is narrowed on its Abyssea area as well, so standing in Abyssea - Tahrongi lists that area's Conflux #3 and not Konschtat's. A destination you have not registered still reads red. Drag a row up or down to reorder the list, including inside a narrowed one; right-click offers *Remove point from favorites list*.

A character who has never saved one starts with 36, so the widget has something to show on the first NPC you walk up to. Six are one per kind of warp NPC — **Rolanberry Fields - Unity Concord**, **Ru'Lude Gardens - Survival Guide**, **Lower Jeuno - Home Point #2 (M)**, **Konschtat Highlands - Abyssea - Konschtat**, **La Theine Plateau - Abyssea - La Theine** and **Tahrongi Canyon - Abyssea - Tahrongi** — 24 are every conflux of all three areas, eight to a set, and the last six are every Runic Portal staging point. A character who already had a list before Runic Portals existed gets those six added to the end of it once, skipping any already saved. The list looks long from the heart panel, but a conflux is only ever listed at a conflux in its own area, so standing at one shows eight rows and never 24. They come off the list the same way any other favorite does, and stay off — they are written once, on the first load, not filled back in on every one.

## Config panel

The cog in the map's top-right corner, or `/um config`, opens **UberMap Settings** under it: a font pulldown, a **Bold** switch, a **Size** slider, four scale sliders, three colour swatches and eight switches, one to a row, under a **Look** and an **Options** heading. The **×** on its title bar closes it too. Everything on it changes the map as you drag, and writes to your settings once you let go of the mouse or press Enter on a typed number — one write per edit rather than one per frame of it.

| Row | Edits |
| --- | --- |
| Font | The face the map's own text is drawn in: the zone marker labels, and the editor's hint and coordinate readout. `ProggyClean` is ImGui's own built-in font and the default; the rest are read out of `C:\Windows\Fonts` -- Arial, Calibri, Consola, Georgia, Segoeui, Tahoma, Times, Verdana. A face that will not load falls back to ProggyClean |
| Bold | Draws that text in the face's bold cut. ProggyClean has none, and nor does a face whose bold file will not load, so those are drawn twice a pixel apart instead. Off by default |
| Size | Height of that same text in screen pixels, 8 to 48. It opens showing whatever size ImGui is already drawing at, so a map that has never been near the slider looks exactly as it always did |
| Points | Size of the zone point markers, as a percent |
| Nations | Size of the nation art on the world overview, as a percent |
| Tools | Height of everything on the search box's line — the past/present switch, the layer toggles, Instant Warp, Warp Ring and the search box itself, text included — and of the Favorites and Multisend icons in the bottom corners. The widths follow from each piece of art's own shape |
| Search W | Width of the search box. It will not grow into the room the toolbar icons beside it need. A large **Tools** still can: the row does not wrap, so icons sized past the viewport run off its edge |
| Text | The map's text itself. Black by default |
| Outline | The stamp behind that text that keeps it readable over the art. White, half alpha |
| Background | A plate drawn under it. Fully transparent by default, i.e. off -- raise its alpha for a solid label instead of an outlined one |
| Warp NPC Opens Map | Walking up to a Home Point, Survival Guide, Unity Concord, Abyssea teleporter or Whitegate's Runic Portal puts the map on screen by itself. A Cavernous Maw never does, since it has no rows on the map. On by default; off leaves `/um` and **Y** at the favorites widget as the ways in |
| Favorites Widget | The controller window below. On by default; ticking it back on also undoes a **B** press that put it away for this visit |
| Widget Cancel Button | Puts a **Cancel** row at the top of the favorites, where the selection starts, see below. Off by default |
| Widget Group By Zone | Folds two or more favorites in one zone into a single row on the widget, see below. Off by default |
| EXP Guide Pickup | Take an Instant Warp scroll off a guide you walk past, see below. On by default |
| Search Focus On Open | The search box takes the keyboard the frame the map opens, so you can type straight away. Off by default: while it holds the caret the map takes no clicks to pan or zoom |
| Hide Uberwarp Chat | Drop Uberwarp's `[Uberwarp:<module>]` lines from the log, errors included. On by default; untick it when a warp misbehaves and you want the reason |
| Full Size Zone Maps | Load zone maps at the size their art ships at. Off loads each at half that (1024 px for the Remapster maps), a quarter of the memory, for a machine that stutters on the full ones. The files themselves are never changed. On by default |

The switches save the moment they are clicked, rather than on the mouse coming up like the sliders and pickers.

Drag a slider's knob, or click the number beside it to type one and press Enter. The four scale rows are whole percents, 25 to 400; a drag moves them in steps of 5, and any whole percent can be typed. 100 is what the map has always drawn at, which is what a settings file that has never been near them carries.

The search box, the config panel, both favorites lists, the warp list, the right-click menu and the tooltips are styled after VanaCore by Vekien. **Font**, **Bold** and **Size** move the text drawn onto the map itself.

Each swatch shows its colour's hex, and how opaque it is when it is not solid. Click one to open its picker beside the panel, over the map: it has an alpha bar, so a colour can be faded rather than only changed, and dragging inside it recolours the map as you go. Dragging anywhere on the panel or a picker does not pan the map underneath.

Everything on the panel is yours alone and is saved with the rest of the per-character settings, so recolouring or resizing your map changes nothing anyone else sees.

## Scroll pickup

Walk within 7 yalms of an **EXP Guide** or **EXP Guide (S)** carrying no Instant Warp scroll and with a free inventory slot, and one is asked for and taken without you stopping: the guide is poked with the same packet pressing its target sends, and Escape backs out of the talk the scroll arrives in.

**EXP Guide Pickup** on the `/um config` panel turns the pickup off, and it is on by default. All three have to be true — no scroll (4181) in the bag, a slot free for one, a guide in reach — and they get **one** poke between them. Any of the three going false arms the next one, so spending a scroll or walking off and back asks again, while standing at a guide that answered with nothing does not: it is given up on after five seconds and then left alone. So the packet count is one per scroll you actually collect, on no timer of its own.

The guides stand in **Ru'Lude Gardens** and **Lower Jeuno**, and the zone is checked before anything else.

## Gamepad favorites widget
<img width="414" height="118" alt="image" src="https://github.com/user-attachments/assets/eeb0dc76-6626-4547-a3e2-79f9441dd8ef" />

A small window listing the same favorites, built for a controller. It comes up on its own the moment you walk up to a Home Point, Survival Guide, Unity Concord, Abyssea teleporter, Whitegate's Runic Portal or Cavernous Maw — map open or not — and goes away the moment you walk off. Never wider than that, because it swallows the buttons it reads and the D-pad belongs to the game's menus everywhere else.

| Button | Effect |
| --- | --- |
| D-pad up / down | Move the selection, wrapping at both ends. At a Home Point the zone's homepoints are the rows above the favorites, and the selection starts on the first favorite, so **Up** from there walks those and **Down** walks the favorites |
| A | Warp to the selected row |
| B | Put the widget away until you walk off the NPC. With a zone's panel open (see [Group by zone](#group-by-zone)), shut that panel instead |
| Y | Swap the widget for the full map |

**Left** and **right** are left to the game while the widget is up: the list is a single column, so taking them would leave no way to work the NPC's own menu behind it.

The widget and the map's panel list the same favorites, so the mouse works the same on those rows in either: click a row to warp, drag it up or down to reorder, right-click for *Remove point from favorites list*. Turning the widget on hides the heart and its panel, so the list is on screen in one place, not two.

The list is narrowed the same way the panel's is, so every favorite on it is one the NPC holding it up can send; a destination you have not registered still reads red, and A refuses it. With nothing saved for that kind of NPC the widget stays down, at a Home Point too: the zone's own homepoints (see [This zone](#this-zone)) are not enough to bring it up, or it would take the **A** you press to open the crystal's menu. The window has no title bar and sizes itself to the list; like the map, hold shift to drag it somewhere else. On by default -- untick **Favorites Widget** on the `/um config` panel to turn it off -- and saved per character with the rest of the settings. A character who already turned it off keeps it off: the setting is written to their file, and the **Favorites Widget** switch is the only way back on.

### This zone

Stand at a Home Point with the widget up and that zone's homepoints are listed above the favorites, every one of them, saved or not. The zone's name heads that list, and a gap separates it from the favorites below. The selection starts on the first favorite, so **Up** moves into the zone's homepoints and **Down** moves through the favorites; either way it still wraps at the ends of the whole list. A zone homepoint reads as its own name — **Home Point #2**, not the zone again — with its grid reference beside it. One you have not registered still reads red, and **A** refuses it. These rows are not favorites: a click warps, and they cannot be dragged or removed. Press one and pull off it before letting go, and nothing is sent. One you also saved is listed again below, in the favorites, where it still drags and removes. Anywhere else — a Survival Guide, a Unity Concord, a conflux, a Runic Portal, a maw — the widget is the favorites alone, the way it was.

### Cancel button

Tick **Widget Cancel Button** on the `/um config` panel and the widget grows a **Cancel** row at the top of the favorites, under the zone's homepoints where those are listed. The selection starts on it every time the widget comes up, and **F** on the keyboard lands on it too, so an **A** or **Enter** pressed out of habit as you run up to a warp just closes the widget instead of warping you somewhere. **Up** from it still walks the zone's homepoints, and **Down** still walks the favorites. Selecting it does exactly what **B** does. Off by default.

### Group by zone

Tick **Widget Group By Zone** and any zone with two or more favorites on the widget is listed as a single row named for the zone — **Lower Jeuno**, rather than one row per Home Point. The row sits where the first of them was, with a `>` in the grid-reference column. Select it (**A**, **Enter** or a click) and a second panel opens to its right listing that zone's favorites, with the selection on its top row; the D-pad and the arrows walk that panel until you press **B** (or **Esc** after **F**), which shuts it and puts you back on the zone's row. Clicking the zone's row again shuts it too. A zone with just one favorite is listed as it always was. Favorites still drag to reorder, in either panel; dragging a zone's row moves all of its favorites with it. Right-click still removes one from the list. Off by default.

XInput only: an Xbox pad, or anything Windows presents as one. A DirectInput controller (DualShock, DualSense) still works by mouse.

## Gamepad map navigation

The map itself reads the pad whenever it is open — no toggle, because unlike the widget it is somewhere you deliberately went. Press any of its buttons and the marker nearest the middle of the view is hovered; from then on it is hovered the moment the map opens, and again each time **A** frames a nation, so there is always something on screen saying what the next press would act on.

| Button | Effect |
| --- | --- |
| D-pad | Move the hover to the marker that way. Nothing that way, nothing moves — it does not wrap round the world |
| A | Zoom into the nation or region under the hover, then open a zone point's warp list, then send the row |
| B | Back out one step: the warp list, then the whole map with the nation you came out of still hovered, then the map closes |
| Back / Select | Switch between the past and present maps. Only once the pad or the keys are already driving — it does not relight the hover, and with the mouse in charge it stays the game's. Still switches if the map is open behind the favorites widget |
| Y | The pad's right-click: on a warp row it opens the same *Add / Remove point from favorites list* menu the mouse's second button does. **A** picks the item, **B** or a second **Y** dismisses it |
| LB / RB | On a [zone map](#zone-maps), step its tabs. Left to the game everywhere else |

Three tiers, nested the way the game's own menus are, and the mouse walks the same ones: click a nation and **B** still backs out of it, click a zone point and the D-pad still walks the rows that come up. A list opened with the mouse lights no row until you press something, so the cursor's own hover is never argued with.

A zone point with a [zone map](#zone-maps) has one more tier inside it. **A** glides into it, the D-pad walks its warp markers rather than the panel's rows (from the marker nearest the middle), **A** sends the lit one, **Y** opens the favorites menu on it, and **B** glides back out.

Only one of the two is ever in charge, and it is whichever you last used — the pad being plugged in counts for nothing. Move the mouse over the map or the widget and the pad's hover goes out, since the cursor's own hover now says what a click would open. Press the D-pad, **A**, **B** or **Y** and it comes back on the marker nearest the middle again — that first press only relights, it does not walk or open. Esc is the exception, since it is the way out of a map covering most of the screen: it acts on the first press however the map was being driven. **Back** is the other: it switches past and present only once the pad or the keys are already driving, and with the mouse in charge it stays the game's.

While the pad or the keys are in charge the cursor's own hover and its tooltips stay out, so only one marker on screen ever looks pressable. Move the mouse over the map and they come straight back.

The favorites widget wins while it is up. Walk to a Home Point with the map open and the widget takes the pad; dismiss it with **B** and the map answers again. The rows behave the same either way — a destination you have not registered reads red, a row saved off a different kind of NPC reads grey, and **A** refuses both.

## Keyboard navigation

The same three tiers off the keyboard, with the arrows standing in for the D-pad, **Enter** for **A** and **Esc** for **B**. Unlike the pad, the keys are handed back when they are not wanted: the arrows are how you walk, so nothing takes them until you are somewhere they mean something.

| Key | Effect |
| --- | --- |
| Arrows | With the map open, move the hover the same way the D-pad does |
| Enter | **A**: zoom into a nation, open a zone point's warp list, send the row |
| Esc | **B**: back out one step, and at the top close the map |
| Tab | With the map open, put the caret in the search box; Enter, or Esc -- hands the keyboard back to the map |
| U | At the widget, swap it for the full map — the **Y** press, on a key |
| F | At the widget, hand it the arrows. Up and down walk the list, Enter warps, Esc hands them back. With the map open it is **Y** instead: on a warp row it opens the *Add / Remove point from favorites list* menu on the highlighted row, where Enter picks the item and Esc or a second **F** dismisses it. On the map's other screens it is still taken, and does nothing |
| - | Switch between the past and present maps, the same as **Back**. Numpad minus counts. Only while the pad or the keys are already driving; while you are typing it stays a hyphen |
| [ / ] | On a [zone map](#zone-maps), step its tabs, the same as **LB** / **RB**. The game's everywhere else |

Esc at the widget without an **F** first puts the widget away, the way **B** does; press it again for the NPC's own menu behind it. The map takes the arrows only while it is on screen, and the widget only after an **F**, so walking is never swallowed.

**U** and **F** are taken for the whole time the widget is on screen, whether or not you are using it — so a `/bind u` or `/bind f` of your own will not fire while you stand at a Home Point, Survival Guide, Unity Concord, Abyssea teleporter, Whitegate's Runic Portal or Cavernous Maw. Untick **Favorites Widget** on the `/um config` panel if you need those keys there. **F** is taken by the open map as well, for the same reason the arrows are.

Typing wins over nearly all of it. The game's own chat line, the map's search box, the config panel's number boxes and the point editor's name fields each take the arrows, Enter, Esc and **-** while a caret is in them — with **Search Focus On Open** ticked, that includes the frame the map opens in, so start typing straight away and press Tab, Enter, Esc or click the map when you want the keys back. **Tab** is the exception, since a key that could only ever get the keyboard *into* the box would be a door with no handle on the inside: it moves the caret in and back out again, and is taken from the game for as long as the map is up. The chat line and the config panel's number boxes still beat it.

A key the map takes is kept from the game outright, for as long as it is held, so an arrow walking the markers is not also turning the camera. Numpad Enter counts as Enter, and numpad minus counts as minus; the numpad arrows are left alone, since they are how a lot of people move.

## Filters set themselves

Stand at a warp NPC and the map narrows to it: only that kind of row stays lit, since it is the only one you can travel on from there. Walk away and they all light again. A Cavernous Maw has no rows, so standing at one lights them all. Your own clicks are not overridden — a toggle you set by hand stands until you move to a different kind of NPC.

A dimmed filter reaches the map itself: a zone marker with no row left fades back the way an unfocused group does and stops taking the cursor. Dim **Guide**, **Unity**, **Abyssea**, **Conflux** and **Runic** and only Home Point zones stay lit.

The Multisend gate, your favorites, the six toggles and everything on the config panel are saved per character in `config/addons/UberMap/<name>_<server id>/settings.lua` the moment you change one.

## Credits

- Thorny — [Uberwarp](https://github.com/ThornyFFXI/Uberwarp) and
  [Multisend](https://github.com/ThornyFFXI/Multisend)
- The [FFXI Remapster Project](https://remapster.com/) — the zone map art,
  adapted from [remapster_maps](https://github.com/AkadenTK/remapster_maps)
  (reduced to 256 colours), under
  [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). UberMap is
  not affiliated with or endorsed by Remapster; see
  [assets/zones/NOTICE.md](assets/zones/NOTICE.md)
- Tai — the idea for the widget's [Cancel button](#cancel-button) and
  [Group by zone](#group-by-zone)

## License

MIT. See [LICENSE](LICENSE).
