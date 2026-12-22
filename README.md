# UberMap

Ashita v4 addon by Seekey. A zoomable, pannable map of Vana'diel that warps you (using [Uberwarp](https://github.com/ThornyFFXI/Uberwarp)).   This is created for ACE players on the [CatsEye](https://catseyexi.com/) private server.
<img width="1748" height="977" alt="image" src="https://github.com/user-attachments/assets/bf20febe-6030-4eea-a17d-77ac633817c3" />


## Install

Drop the `UberMap` folder into `Ashita/addons/`, then `/addon load ubermap`.

| Command | Effect |
| --- | --- |
| `/ubermap`, `/um` | Toggle the map |
| `/ubermap edit` | Toggle the point editor |
| `/ubermap config` | Toggle the config panel (also the cog, top right of the map): map font, bold and size, the four scales, text, outline and background colours, and eleven switches |

## The map

Mouse wheel zooms, left-drag pans, **shift**-drag moves the window/widget.  
A controller works it too — see [Gamepad map navigation](#gamepad-map-navigation).  
Talking to a warp NPC (other than a Cavernous Maw) opens it; or use `/um`.  
It closes itself once you walk away or a warp is used.  
The UberMap widget will open when approaching a warp point.

The **Past**/**Present** switch at the head of the toolbar swaps between the two maps of Vana'diel. With the pad or the keys already driving the map, **Back** (**Select**) or **-** does the same.  

**Travel routes** are dashed lines between ports, drawn under the markers. There are eight: the four airships to Port Jeuno, from Port San d'Oria, Port Bastok, Port Windurst and Kazham; three ferries, Selbina-Mhaura, Mhaura-Whitegate and Whitegate-Nashmau; and the Manaclipper's tour of Bibiki Bay. An airship's curve is fitted to the dots on the game's own chart. A ship's line follows the sea lanes round the world map's coasts, the way its chart sends it round them. Each line is given relative to the straight line between its two ends, so it keeps its shape if a marker is moved. The Manaclipper has only one end: its three loops go out from Bibiki Bay's point, the Sunset Docks, and back, round Maliyakaleya Reef, towards Purgonorgo Isle and round Dhalmel Rock. They are drawn only zoomed in, where the zone points show. Zoomed out, the other routes join the nation or region icons of their ends instead. A route fades along with its markers once both of them are faded, and it isn't drawn on a zone map. The routes are listed in `lib/routes.lua`.  

Hover a route and it glows cyan, the way a hovered point's gem does, with its name over the middle of the line, such as **Bastok-Jeuno Airship** or **Selbina-Mhaura Ferry**. A marker under the cursor wins over a route running beneath it. Click the route, or press **A** with the pad's hover on it, and the view glides into the route's chart, the way a zone point glides into its [zone map](#zone-maps). The D-pad steps onto a route the same way it steps onto a marker, at the middle of its line. The chart is the game's own map of the zone a passenger rides in, as an AI upscale: `assets/zones/223_0.png`, `224_0.png`, `225_0.png` and `226_0.png` for the airships, `220_0.png`, `46_0.png` and `58_0.png` for the ferries, and `3_0.png` for the Manaclipper. A ferry is a different zone each way, each with its own crew, and its chart is the outbound ship's.  

The vendors aboard are listed down the left of the chart, under the tabs, where a zone map's warp list goes. A chart has no grid, so they get no points on it. Each row gives the vendor's colour, name and what it mostly sells. A ferry's list heads each crew with its zone's name, such as *Ship bound for Selbina* and *Ship bound for Mhaura*. Click a row and its panel opens on the right, the same panel a vendor point opens, with everything it sells and the prices. Click the row again, or the panel's **×**, to close it. With the pad, the first vendor is lit with its panel open when the chart lands. **Up** and **Down** walk the vendors across both crews and wrap, and the panel follows. **A** closes the panel or opens it again, and **Left** and **Right** scroll its stock a page at a time. **B**, **Esc**, the wheel or the **World map** tab glides back out to the route, with the whole of it framed, loops included. Nobody sells anything aboard the airships or the Manaclipper on CatsEye, so their lists say *No vendors aboard*. The pirates' crossings carry the same crews as the Selbina-Mhaura ferry, so they aren't listed separately.  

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

Most zone points open into a map of their own instead of a panel. Click one (or **A** on it) and the view glides down into the zone, and the zone's map fades in over the last of the glide. Every warp the zone holds becomes a marker at its spot on that map. That's 135 of the 137 points with warps. Pso'Xja and Delkfutt Tower keep their panel on the world map: Pso'Xja's Home Point has no grid reference, and the Delkfutt Tower point holds warps of two zones. Al Zahbi has no warps but does have [vendors](#vendors), so it opens into its map too, with no warp list. Phanauet Channel has neither: its point opens the game's chart of the barge's course between Carpenters' Landing's three landings, with nothing on it to go to, and no travel route is drawn for it.

- **Markers** are the warp's own icon, the same size at every zoom. Click one to send its warp, right-click it for the favorites menu. The ring says what the row's colour says in the panel: **red** never registered, barred by assault orders or waiting on a key item, **teal** on your favorites, faded for the wrong kind of NPC. Hover one for its name.
- **Tabs** run under the toolbar: **World map** to go back out, then one tab per map with a count of the warps on it. A zone drawn as several maps lists each one a warp is on: Caedarva Mire's and Ifrit's Cauldron's three, Windurst Waters' north and south, two each for Den of Rancor, Fei'Yin and Quicksand Caves, and the second map of Kuftal Tunnel, Gustav Tunnel and Temple of Uggalepih (the fourth of Sea Serpent Grotto and Garlaige Citadel) for their Unity Concord. The three Abyssea zones list their Abyssea area as a second map, which is where the eight confluxes are. **LB** / **RB** or **[** / **]** step the tabs.
- **The warp list** stays docked under the tabs and covers every map, with a header for each. Hover a row and its marker lights, switching tabs if the row is on another map. Hover a marker and its row lights. Clicking a row sends it, as on the world map.
- **Leaving:** wheel back out, press **B** or **Esc**, or click **World map**. Any of these glides back to the zone's region with the zone still hovered, so **A** goes straight back in.

A zone opens on the map you're standing in if the game can tell, otherwise on the one you last looked at. Searching takes you out to the world map, and so does the past/present switch.

The art is an AI upscale of each zone's in-game map, 2048 pixels across, reduced to 256 colours to keep the download small and kept in `assets/zones/` as `<zone id>_<map>.png`, the game's own zone id and map number. Where the game's map is black, round the parchment's torn edge, the art is see-through. A point whose art isn't there keeps its panel on the world map. **Full Size Zone Maps** on the config panel trades sharpness for memory; see [Config panel](#config-panel). How the art was made is in [assets/zones/NOTICE.md](assets/zones/NOTICE.md).

A sheet with no art can be given the map the game itself shows, 512 pixels across, so it doesn't zoom in as far as the rest. `luajit tools/gamemaps.lua`, run from the addon's folder in a git checkout (release archives leave `tools/` out), draws it: every sheet `lib/zonemaps.lua` lists with no file in `assets/zones/` is read out of the game's own map file and written as a PNG. Which file holds a map comes from the game's map table in `FFXiMain.dll`. The tool finds the file through the game's `VTABLE.DAT` and `FTABLE.DAT`, the way the game does, reading the server's `catseyexi` overlay first, then the game's folder. Map packs are left out. It writes lossless PNGs, compressed when LuaJIT can load `zlib1.dll` (Git for Windows has one). A sheet that already has art is left alone; `--force 204_1,205_3` draws those again. `--dry` lists without writing, and `--game`, `--overlay` and `--dll` name other folders.

### Placing markers

Markers start in the middle of the grid square their row's reference names, e.g. `(K-9)`. With `/um edit` on, **ctrl**+drag a marker on a zone map to put it exactly where the NPC stands. Letting go writes the spot back to that row in `lib/warps.lua`, touching only that one line. A readout in the bottom-left gives the grid reference under the cursor.

On the world map, **ctrl**+click a zone point that has a zone map and its art is laid over the world at half strength, with a **Span** slider under the point's fields. Drag it until the two line up. Letting go writes it to `lib/zonemaps.lua`.

The warp markers can also be placed from the data, with no game running: `luajit tools/place.lua` (any Lua 5.1+ will do), run from the addon's folder in a git checkout. Each row gets the spot its warp is about. Home Points and Survival Guides come from Uberwarp's `homepoint.xml` and `survivalguide.xml`, the crystal or the guide itself. Confluxes come from `abysseaconflux.xml`, where its warp lands. The Unity Concord and Runic Portal rows use where the server's `scripts/globals/unity.lua` and `teleports.lua` set you down, and the Abyssea rows use the zone's Cavernous Maw in `sql/npc_list.sql`. Each spot goes onto the game's own map table, which the script reads out of `FFXiMain.dll` on disk, so the square it lands in is the one `<pos>` gives. It writes `xy`, `pos`, and `map` where the zone map has several sheets, to each row in `lib/warps.lua`. The one thing the files can't say is which of a zone's maps a spot is on. The script takes the row's own `map`, the zone map's one sheet, or the map that puts the spot in the row's grid square, and lists any row it can't settle (Pso'Xja's Home Point). `--dry` lists the changes without writing, and `--only home,guide,unity,abyssea,conflux,runic` takes some of the types. It looks for the Uberwarp xmls in `G:/VanaCore/resources/ashitahelper/uberwarp`, then beside this checkout. It looks for the server's files in `catseyexi` beside `catseyexi-client`, and for the DLL in `catseyexi-client/Game`. `--uberwarp`, `--server` and `--dll` name others. A spot the data gets wrong is corrected in the script's `FIXES` table. The server lands Aydeewa Subterrane's Unity warp at Z +87.5, on roots with no map, where -87.5 is beside the Survival Guide. Older copies of `homepoint.xml`, the one beside this checkout included, put Lower Jeuno's Home Point #2 where no crystal stands. A fix is made only while the data still gives the wrong spot. If the data gives some third spot, the row is listed rather than written, so the fix gets checked again.

## Zone levels

To help pick where to level, each zone point on the world map shows the levels of the mobs you'd fight there on a line under its name, e.g. **Valkurm Dunes** `Lv 16-25`. Some old dungeons gained much stronger mobs in later updates, and those show two ranges, e.g. **Crawlers' Nest** `Lv 42-59, 92-96`. Towns, arenas, battlefields and instances have no line. **Zone Levels** on the [config panel](#config-panel) turns the line off.

Typing a level into the search box keeps the zones whose mobs are at that level and frames them: `30`, `lv 30`, `lvl 30` or `level 30`, or a range such as `20-25`. `lv` on its own means your main job's current level. A number above 99 is still read as part of a zone name, so `2716` finds Mine Shaft 2716, but a range's top end above 99 counts as 99, so `90-120` means 90 and up.

**Color By Your Level**, off by default, tints each range the way `/check` would tint its mob nearest your level. A range you're inside reads white, Even Match. A range above you reads by its weakest mob: yellow Tough, orange Very Tough, red Incredibly Tough. A range below you reads by its strongest: light blue Decent Challenge, blue Easy Prey, slate Incredibly Easy Prey, grey Too Weak. The tint uses your main job's level as it stands now, level sync or cap included. The ranks come from the server's own exp table and `/check` thresholds, so they match what `/check` says in game.

The ranges are approximate: they come from the server's own mob data, not from a leveling guide. `luajit tools/levels.lua` (any Lua 5.1+ will do), run from the addon's folder in a git checkout, writes `lib/levels.lua` from the server's `sql/mob_groups.sql`, `mob_spawn_points.sql`, `mob_pools.sql` and `exp_table.sql`. It counts only mobs that respawn on their own: notorious monsters, lottery, windowed and scripted spawns, fished, called, battlefield and event mobs, and anything above level 99 are left out. Each spawn point is weighted by the levels its mob can be. A zone's levels are split into ranges wherever 4 or more levels in a row have no mobs. A range with under a tenth of the zone's mobs is dropped, and at most the two biggest are kept, each trimmed to its middle 80%. The server's files are looked for in `catseyexi` beside `catseyexi-client`, and `--server` names another folder. `--dry` lists the ranges without writing. A range the data gets wrong is corrected in the script's `FIXES` table.

## Vendors

Every shop NPC CatsEye has is a small coloured point on its zone map, under the warp markers. The colour says what the vendor mostly sells:

| Colour | Sells |
| --- | --- |
| Red | Weapons |
| Blue | Armor |
| Violet | Magic: spell scrolls, songs, ninjutsu, dice |
| Green | Items: medicine, ammunition, ninja tools, fishing gear, pet and automaton items |
| Orange | Food |
| Tan | Crafting materials and crystals |
| Pink | Furnishings |
| Grey | Anything else |

A legend in the bottom-right corner, above Multisend, gives the same key whenever a zone map shows points, the world map lists who sells something, or a [travel route's](#the-map) chart lists who is aboard. Hover **Magic**, **Items**, **Materials** or **Other** in it to see what each covers. While the config panel reaches down over that corner, the legend is hidden.

Hover a point to ring it and see the vendor's name. Click it to open the vendor's panel on the right, under the toolbar, laid out like the config panel. Its title bar has the vendor's name and a **×**. Below that are the point's colour and kind, the zone and grid reference, and then everything the vendor sells, with prices. A guild shop also gives its hours and its day off. A guild's prices aren't fixed. The server raises them as the guild's stock runs low, so each guild item shows its lowest and highest price, such as `1,561-1,747 gil`. Some guild goods are never restocked by the guild itself and are only on sale after players have sold the guild some. They come after the rest, drawn dimmer, with a `*` after the price and a note saying what it means. A regional vendor gives the region its nation has to hold for the shop to open, and a Curio Vendor Moogle notes that some goods need a Rhapsody key item. While the search box holds an item, the items it found are listed first and highlighted. A long stock list scrolls with the mouse wheel or by dragging its bar. The panel's point stays ringed. Click another point to switch to that vendor. To close the panel, click its point again, click the **×**, leave the zone, or turn **Vendor Points** off. While the config panel is open, the vendor panel sits to its left.

The Records of Eminence NPCs sell for sparks of eminence instead of gil. They are Rolandienne in Southern San d'Oria, Isakoth in Bastok Markets and Fhelm Jobeizat in Windurst Woods. Their prices are given in sparks, such as `50 sparks`, in both the panel and the search list. The panel says where sparks come from and that CatsEye opens the sparks store only at Rank 5 with Limit Break 1 done. Each one lists what the spark exchange's menus offer: the items page, the skill-up tomes, and the equipment pages up to level 75, CatsEye's level cap. Most of that stock is weapons, so their points are red. The Alter Ego Extravaganza ciphers are left out, because the menu offers them only while that campaign is running.

Near each sparks NPC stands the Wizardoll, CatsEye's own NPC, which teaches spells for sparks: white and black magic, songs and ninjutsu, 100 in all. Its point is violet, beside the sparks NPC's. Each price also says what that spell's tier needs: the Memorandoll key item, Rank 3 or Rank 4, such as `500 sparks, Rank 3`. Its panel notes that it teaches the spell itself rather than giving a scroll, that each ninjutsu comes with 99 of its ninja tools, and that it also makes Eminence armor from augmented gear. The server data doesn't have the Wizardoll, so its stock is typed in from [bg-wiki's CatsEyeXI NPCs page](https://www.bg-wiki.com/ffxi/CatsEyeXI_NPCs). The wiki gives only its grid square, so its point is where it stands in game, read with `/pos`, about 2 yalms from the sparks NPC. A spell it teaches is listed by its scroll, so searching `Cure` finds the Wizardolls among the shops that sell the Cure scroll.

The conquest guards sell for conquest points instead of gil. They are the gate guards in the three nations' towns, including the guard each nation posts in the other two, the four guards in Jeuno, and the two posts in each of the 17 conquest regions, one at the outpost and one at the border. Their prices are given in conquest points, such as `10 CP`, in both the panel and the search list. Most of their gear also needs a rank in your nation's army, and some of it needs your nation in first place in conquest, or in first or second. Both come after the price, such as `16,000 CP, rank 5, 1st place`, and the panel says that the rank is yours and the place is your nation's. A nation's gate guard sells its own nation's gear at its citizens' prices. Citizens of other nations pay more for its ranked gear, and only some may buy there at all, as its panel says. A Jeuno guard sells each buyer their own nation's gear at their own prices, so its list has all three nations' gear, each item marked with its nation, such as `1,000 CP, Bastok, rank 1`. At a regional post, the three nations' guards stand on one spot, and only the guard of the nation that holds the region is there. Each post is a single point, called Outpost guard or Border guard, whose list has all three nations' gear, each item marked with its nation. Its panel says that whichever nation holds the region keeps the post, and that the post is shut while the beastmen hold it. The Alter Ego ciphers are left out, because the guards offer them only while the Alter Ego Extravaganza is running. Most of a guard's stock is armor, so their points are blue.

**Vendor Points** on the [config panel](#config-panel) turns the points off.

Type an item into the search box to find who sells it. `Poison` lists, down the left of the world map:

- Zaira - Bastok Markets (H-5), 96 gil
- Regine - Port San d'Oria (J-8), 95 gil
- Aroro - Port Windurst (H-8), 95 gil

and frames those three towns. If an item's name is exactly what you typed, only that item answers, so `poison` finds the Poison scroll and not Poison Potion or Poisona as well. Type part of a name, such as `poiso`, to get every item that contains it, each under its own heading. Items are only searched when no zone name contains what you typed, so `bastok` still finds the Bastok zones. A search needs at least three letters. Click a row to glide into that zone's map with the vendor ringed. Every seller of the item stays lit and named there, and the other points fade. A guild that only has the item once players sell it some is listed after the sellers that stock it, with a `*` after its price and a line at the bottom saying what that means. The conquest guards come last, after every other seller: all 53 sell the same warp scrolls, rings and bands, and would otherwise crowd the rest out of the list. If there are more rows than fit, a line says how many were left out.

Vendors on the ships have no point on the map to go to, so their rows are dimmed and don't respond to clicks. The game's maps of the ships and sea routes are sea charts with no grid, so their vendors have no spot to stand on either.

`luajit tools/vendors.lua` (any Lua 5.1+ will do), run from the addon's folder in a git checkout, writes `lib/vendors.lua`. It reads every NPC script under the server's `scripts/zones` that opens a shop, along with `scripts/globals/shop.lua` for the regional, guild-general, curio and troupe stock, `scripts/globals/sparkshop.lua` for what the Records of Eminence NPCs sell for sparks (the script's `SPARK_SKIP` table leaves out menu pages that aren't always on sale), `scripts/globals/conquest.lua` for what the conquest guards sell for conquest points (its `CONQUEST_SKIP` table leaves out menu entries that aren't always on sale), `sql/guild_shops.sql` for the guilds' stock and their lowest and highest prices (an item with no daily restock is one the guild only resells), `sql/npc_list.sql` for where each vendor stands and what content it belongs to, `sql/item_basic.sql` for the item names and auction house categories, and `sql/item_equipment.sql` and `sql/spell_list.sql` for the levels gear and spells start at. A vendor's colour is the category most of its stock falls in. Its spot goes onto the game's own map table, read from `FFXiMain.dll` the same way `tools/place.lua` does it, so the grid reference is the one `<pos>` gives. The files can't say which of a zone's maps a vendor stands on. Where several maps cover the spot, as in Windurst Waters and Tavnazian Safehold, the tool takes the map the spot sits most centrally on. The game shows item names in its own spelling, so the search uses the client's names, and the data's names are only a fallback. The server's files are looked for in `catseyexi` beside `catseyexi-client`. `--server` names another folder, `--dll` another DLL, and `--dry` prints the report without writing. A vendor the data places wrongly is corrected in the script's `FIXES` table. The three nations' guards at a regional post are written as one vendor, which `FIXES` names `Outpost_guard` or `Border_guard`, and the run's report lists any post missing a nation's guard or whose guards don't stand together. A stock that several vendors have, such as the posts' and the Jeuno guards', is written once.

Only what CatsEye has released is listed, as bg-wiki's CatsEyeXI pages confirm it. The server data is LandSandBoat's, which covers the whole game, so the script leaves out:

- vendors in zones CatsEye doesn't run, Western Adoulin and the Mog Garden (its `ABSENT` table).
- vendors that `npc_list.sql` tags as content CatsEye has only in part or not yet: Abyssea, Seekers of Adoulin, Rhapsodies of Vana'diel and the add-on scenarios. Its `CONTENT` table names the tags it keeps (CoP, ToAU and WotG, and untagged), and its `CONFIRMED` table keeps the tagged vendors the wiki shows CatsEye has, the sparks NPCs and the Curio Vendor Moogles.
- stock above CatsEye's level cap of 75 (`LEVEL_CAP`): gear worn from a higher level, and the scroll of a spell no job learns at 75 or below, such as Cure VI or the tier V nukes.
- items its `NOT_SOLD` table names, which the wiki says CatsEye doesn't have, such as Inundation.
- a vendor left with nothing to sell.

The run's report lists everything each rule left out.

The Wizardoll is the script's `WIZARDOLL` table: its stock from the wiki, each spell named as its scroll is in `item_basic.sql`, and its spot beside each nation's sparks NPC, the first two numbers `/pos` gives in game as `x` and `y`. The run reports a spot that falls outside the grid square the wiki gives.

## Toolbar

| Icon | Where | Does |
| --- | --- | --- |
| **Search** | After the past/present switch | Type to fade back every marker whose name does not match, and frame what is left: the view zooms to fit the matching zones on every keystroke. Spelling is forgiven once nothing on the map is spelled the way you typed it, so `juno` and `windhurst` still land where they were meant to -- but `norg` finds Norg rather than every Nor- zone near it.  Type a level instead -- `30`, `lv 30` or a range such as `20-25` -- and it keeps the zones whose mobs are at that level, or `lv` alone for your own; see [Zone levels](#zone-levels).  Type an item, such as `Poison`, and it keeps the zones where it is sold and lists who sells it; see [Vendors](#vendors).  Clearing search pulls the view back out to the whole map. |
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

The cog in the map's top-right corner, or `/um config`, opens **UberMap Settings** under it: a font pulldown, a **Bold** switch, a **Size** slider, four scale sliders, three colour swatches and eleven switches, one to a row, under a **Look** and an **Options** heading. The **×** on its title bar closes it too. Everything on it changes the map as you drag, and writes to your settings once you let go of the mouse or press Enter on a typed number — one write per edit rather than one per frame of it.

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
| Full Size Zone Maps | Load zone maps at the size their art ships at. Off loads each at no more than 1024 px a side, half the art's size and a quarter of its memory, for a machine that stutters on the full ones. A smaller map, such as the 512 px one `tools/gamemaps.lua` draws, loads at its own size either way. The files themselves are never changed. On by default |
| Zone Levels | A line under each zone's name on the world map giving the levels of its mobs, e.g. `Lv 16-24`; see [Zone levels](#zone-levels). On by default |
| Color By Your Level | Tints that line from your main job's level the way `/check` would: grey Too Weak, blues for the easy ranks, white Even Match, yellow Tough, orange Very Tough, red Incredibly Tough. Off by default |
| Vendor Points | A small coloured point on each zone map for every vendor; see [Vendors](#vendors). On by default. With it off, an item search still shows the points of the vendors selling that item |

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

A zone point with a [zone map](#zone-maps) has one more tier inside it. **A** glides into it, the D-pad walks its warp markers rather than the panel's rows (from the marker nearest the middle), **A** sends the lit one, **Y** opens the favorites menu on it, and **B** glides back out. A [travel route's](#the-map) chart is the same tier, with its vendors in place of the warps: the D-pad walks them up and down, the panel of the lit one open, **A** shuts and reopens the panel, and left and right scroll it.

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
- Tai — the idea for the widget's [Cancel button](#cancel-button) and
  [Group by zone](#group-by-zone)

## License

MIT. See [LICENSE](LICENSE).
