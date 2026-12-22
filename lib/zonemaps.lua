--[[
* UberMap zone maps, indexed by a point's label in points.lua.
*
* A zone with an entry here, and whose art is on disk, opens into its own map
* when its point is chosen; one without either keeps the warp list on the
* world map, so zones can gain art one at a time.
*
*   id     - the game's zone id
*   span   - how many world-map pixels wide the zone map lands, centred on the
*            point: what lines the zoom in up with the world map beneath it
*   start  - which sheet a zone opens on when nothing else says, by index
*   sheets - the zone's maps, in tab order.  Each is the game's own map index
*            and, for a sheet of another zone, that zone's id: the confluxes
*            are inside an Abyssea area, so its map is a sheet of the zone the
*            maw stands in.  Only sheets a warp lands on, or a vendor stands
*            on (lib/vendors.lua), are listed.
*   ride   - the point is a ride, not a place: its chart is shown for the
*            course alone, with no warp or vendor on it
*
* Files are assets/zones/<zone>_<map>.png unless a sheet names its own 'file'.
* The art is an AI upscale of the game's own map, 2048 px and 256 colours --
* see assets/zones/NOTICE.md.  'grid' is where the 15x15 grid
* sits on the art, as fractions of the image, and only needs setting for art
* that does not keep the in-game map's layout.
--]]

return {
    dir  = 'zones',
    span = 120,
    grid = { ox = 1 / 32, oy = 1 / 32, cell_w = 1 / 16, cell_h = 1 / 16, n = 15 },

    zones = {
        ["Konschtat Highlands"] = { id = 108, sheets = {
            { map = 0 },
            { zone = 15, map = 0, name = 'Abyssea - Konschtat' },
        } },
        ["La Theine Plateau"] = { id = 102, sheets = {
            { map = 0 },
            { zone = 132, map = 0, name = 'Abyssea - La Theine' },
        } },
        ["Tahrongi Canyon"] = { id = 117, sheets = {
            { map = 0 },
            { zone = 45, map = 0, name = 'Abyssea - Tahrongi' },
        } },
        ["Caedarva Mire"] = { id = 79, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 2, name = 'Map 2' },
            { map = 4, name = 'Map 4' },
        } },
        -- One zone in game, two points on the world map.  Both open the same
        -- two sheets; each starts on its own half.
        ["North Windurst Waters"] = { id = 238, start = 1, sheets = {
            { map = 1, name = 'North' },
            { map = 2, name = 'South' },
        } },
        ["South Windurst Waters"] = { id = 238, start = 2, sheets = {
            { map = 1, name = 'North' },
            { map = 2, name = 'South' },
        } },

        -- Every other point Remapster drew a map for.  A zone the game splits
        -- into several maps lists only the ones its warps are on, picked by the
        -- Home Point crystal, Survival Guide or portal drawn at each row's grid
        -- reference.  The art draws no Unity Concord, so those are on the map
        -- the warp lands on: the one that puts the server's landing spot in
        -- the row's grid square (tools/place.lua).  Pso'Xja's Home Point has
        -- no grid reference and the
        -- Delkfutt Tower point spans two zones, so both keep their warp list.
        -- Adoulin's areas, Ra'Kaznar and the two Delkfutt towers have no point
        -- of their own on the world map, so they have no entry.
        ["Aht Urhgan Whitegate"] = { id = 50, sheets = { { map = 0 } } },
        ["Al'Taieu"] = { id = 33, sheets = { { map = 0 } } },
        ["Alzadaal Undersea Ruins"] = { id = 72, sheets = { { map = 5 } } },
        -- The Survival Guide is on the first map, Ilrusi Atoll's portal on the
        -- game's map 10, which the art titles Map #2.
        ["Arrapago Reef"] = { id = 54, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 10, name = 'Map 2' },
        } },
        ["Attohwa Chasm"] = { id = 7, sheets = { { map = 0 } } },
        ["Aydeewa Subterrane"] = { id = 68, sheets = { { map = 2 } } },
        ["Bastok Markets"] = { id = 235, sheets = { { map = 0 } } },
        ["Bastok Markets [S]"] = { id = 87, sheets = { { map = 0 } } },
        ["Bastok Mines"] = { id = 234, sheets = { { map = 0 } } },
        ["Batallia Downs"] = { id = 105, sheets = { { map = 0 } } },
        ["Batallia Downs [S]"] = { id = 84, sheets = { { map = 0 } } },
        ["Beadeaux"] = { id = 147, sheets = { { map = 1 } } },
        ["Beaucedine Glacier"] = { id = 111, sheets = { { map = 0 } } },
        ["Behemoth's Dominion"] = { id = 127, sheets = { { map = 0 } } },
        ["Bhaflau Thickets"] = { id = 52, sheets = { { map = 2 } } },
        ["Bibiki Bay"] = { id = 4, sheets = { { map = 1 } } },
        ["Bostaunieux Oubliette"] = { id = 167, sheets = { { map = 16 } } },
        ["Buburimu Peninsula"] = { id = 118, sheets = { { map = 0 } } },
        ["Castle Oztroja"] = { id = 151, sheets = { { map = 1 } } },
        ["Castle Zvahl Baileys"] = { id = 161, sheets = { { map = 1 } } },
        ["Castle Zvahl Keep"] = { id = 162, sheets = { { map = 4 } } },
        ["Crawlers' Nest"] = { id = 197, sheets = { { map = 15 } } },
        ["Dangruf Wadi"] = { id = 191, sheets = { { map = 0 } } },
        ["Davoi"] = { id = 149, sheets = { { map = 0 } } },
        ["East Ronfaure"] = { id = 101, sheets = { { map = 0 } } },
        ["East Ronfaure [S]"] = { id = 81, sheets = { { map = 0 } } },
        ["East Sarutabaruta"] = { id = 116, sheets = { { map = 0 } } },
        ["Fort Ghelsba"] = { id = 141, sheets = { { map = 0 } } },
        -- The Survival Guide is on the first map. The Unity Concord lands on
        -- the game's map 16, which the art titles Map #4.
        ["Garlaige Citadel"] = { id = 200, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 16, name = 'Map 4' },
        } },
        ["Giddeus"] = { id = 145, sheets = { { map = 1 } } },
        ["Gusgen Mines"] = { id = 196, sheets = { { map = 1 } } },
        ["Gustav Tunnel"] = { id = 212, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 2, name = 'Map 2' },
        } },
        ["Inner Horutoto Ruins"] = { id = 192, sheets = { { map = 1 } } },
        ["Jugner Forest"] = { id = 104, sheets = { { map = 0 } } },
        ["Korroloka Tunnel"] = { id = 173, sheets = { { map = 2 } } },
        ["Kuftal Tunnel"] = { id = 174, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 2, name = 'Map 2' },
        } },
        ["Lower Jeuno"] = { id = 245, sheets = { { map = 0 } } },
        ["Lufaise Meadows"] = { id = 24, sheets = { { map = 0 } } },
        ["Mamook"] = { id = 65, sheets = { { map = 1 } } },
        ["Maze of Shakhrami"] = { id = 198, sheets = { { map = 15 } } },
        ["Meriphataud Mountains"] = { id = 119, sheets = { { map = 0 } } },
        ["Metalworks"] = { id = 237, sheets = { { map = 0 } } },
        ["Mhaura"] = { id = 249, sheets = { { map = 0 } } },
        ["Misareaux Coast"] = { id = 25, sheets = { { map = 0 } } },
        ["Mount Zhayolm"] = { id = 61, sheets = { { map = 0 } } },
        ["Nashmau"] = { id = 53, sheets = { { map = 0 } } },
        ["Norg"] = { id = 252, sheets = { { map = 0 } } },
        ["North Gustaberg"] = { id = 106, sheets = { { map = 0 } } },
        ["Northern San d'Oria"] = { id = 231, sheets = { { map = 0 } } },
        ["Palborough Mines"] = { id = 143, sheets = { { map = 3 } } },
        ["Pashhow Marshlands"] = { id = 109, sheets = { { map = 0 } } },
        ["Port Bastok"] = { id = 236, sheets = { { map = 0 } } },
        ["Port Jeuno"] = { id = 246, sheets = { { map = 0 } } },
        ["Port San d'Oria"] = { id = 232, sheets = { { map = 0 } } },
        ["Port Windurst"] = { id = 240, sheets = { { map = 0 } } },
        ["Qufim Island"] = { id = 126, sheets = { { map = 0 } } },
        ["Riverne - Site A01"] = { id = 30, sheets = { { map = 0 } } },
        ["Riverne - Site B01"] = { id = 29, sheets = { { map = 0 } } },
        ["Rolanberry Fields"] = { id = 110, sheets = { { map = 0 } } },
        ["Rolanberry Fields [S]"] = { id = 91, sheets = { { map = 0 } } },
        ["Ru'Aun Gardens"] = { id = 130, sheets = { { map = 0 } } },
        ["Ru'Lude Gardens"] = { id = 243, sheets = { { map = 0 } } },
        ["Sauromugue Champaign"] = { id = 120, sheets = { { map = 0 } } },
        ["Sea Serpent Grotto"] = { id = 176, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 4, name = 'Map 4' },
        } },
        ["Selbina"] = { id = 248, sheets = { { map = 0 } } },
        ["South Gustaberg"] = { id = 107, sheets = { { map = 0 } } },
        ["Southern San d'Oria"] = { id = 230, sheets = { { map = 0 } } },
        ["Southern San d'Oria [S]"] = { id = 80, sheets = { { map = 0 } } },
        -- Home Point #3 is on the first map, #1 and the Survival Guide on the
        -- second, #2 on the third.
        ["Tavnazian Safehold"] = { id = 26, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 2, name = 'Map 2' },
            { map = 3, name = 'Map 3' },
        } },
        ["Temple of Uggalepih"] = { id = 159, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 2, name = 'Map 2' },
        } },
        ["The Boyahda Tree"] = { id = 153, sheets = { { map = 2 } } },
        ["The Eldieme Necropolis"] = { id = 195, sheets = { { map = 15 } } },
        ["The Eldieme Necropolis [S]"] = { id = 175, sheets = { { map = 1 } } },
        ["The Sanctuary of Zi'Tah"] = { id = 121, sheets = { { map = 0 } } },
        ["Uleguerand Range"] = { id = 5, sheets = { { map = 0 } } },
        ["Upper Jeuno"] = { id = 244, sheets = { { map = 0 } } },
        ["Valkurm Dunes"] = { id = 103, sheets = { { map = 0 } } },
        ["Wajaom Woodlands"] = { id = 51, sheets = { { map = 0 } } },
        ["West Ronfaure"] = { id = 100, sheets = { { map = 0 } } },
        ["West Sarutabaruta"] = { id = 115, sheets = { { map = 0 } } },
        ["Windurst Walls"] = { id = 239, sheets = { { map = 0 } } },
        ["Windurst Woods"] = { id = 241, sheets = { { map = 0 } } },
        ["Xarcabard"] = { id = 112, sheets = { { map = 0 } } },
        ["Yhoator Jungle"] = { id = 124, sheets = { { map = 0 } } },
        ["Yughott Grotto"] = { id = 142, sheets = { { map = 2 } } },
        ["Yuhtunga Jungle"] = { id = 123, sheets = { { map = 0 } } },
        ["Zeruhn Mines"] = { id = 172, sheets = { { map = 0 } } },

        -- The points Remapster had no map for.  Their art was first the game's
        -- own map, drawn by tools/gamemaps.lua, so the sheet numbers are the
        -- game's, and a tab's name is the map's place in the game's list.
        -- Each row's map is the one the game's map table puts its spot in
        -- the row's grid square on (tools/place.lua), but for three zones:
        -- Carpenters' Landing's map 0 is an untitled copy of map 1, and
        -- Fei'Yin's three maps share one grid, so Home Point #2 names map 15,
        -- the one that draws the passage it stands in.  Ordelle's Caves' maps
        -- 1, 14 and 15 share one grid too; map 1 is the one that draws the
        -- passage by the way out to La Theine, where its Survival Guide is.
        ["Beaucedine Glacier [S]"] = { id = 136, sheets = { { map = 0 } } },
        ["Cape Teriggan"] = { id = 113, sheets = { { map = 0 } } },
        ["Carpenters' Landing"] = { id = 2, sheets = { { map = 1 } } },
        ["Castle Zvahl Baileys [S]"] = { id = 138, sheets = { { map = 1 } } },
        ["Castle Zvahl Keep [S]"] = { id = 155, sheets = { { map = 4 } } },
        ["Crawlers' Nest [S]"] = { id = 171, sheets = { { map = 1 } } },
        ["Den of Rancor"] = { id = 160, sheets = {
            { map = 2, name = 'Map 2' },
            { map = 6, name = 'Map 6' },
        } },
        ["Dragon's Aery"] = { id = 154, sheets = { { map = 0 } } },
        ["Eastern Altepa Desert"] = { id = 114, sheets = { { map = 0 } } },
        ["Fei'Yin"] = { id = 204, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 15, name = 'Map 3' },
        } },
        ["Fort Karugo-Narugo [S]"] = { id = 96, sheets = { { map = 1 } } },
        ["Garlaige Citadel [S]"] = { id = 164, sheets = { { map = 1 } } },
        ["Grand Palace of Hu'Xzoi"] = { id = 34, sheets = { { map = 1 } } },
        ["Grauberg [S]"] = { id = 89, sheets = { { map = 0 } } },
        ["Halvung"] = { id = 62, sheets = { { map = 1 } } },
        ["Ifrit's Cauldron"] = { id = 205, sheets = {
            { map = 3, name = 'Map 3' },
            { map = 4, name = 'Map 4' },
            { map = 18, name = 'Map 9' },
        } },
        ["Jugner Forest [S]"] = { id = 82, sheets = { { map = 0 } } },
        ["Kazham"] = { id = 250, sheets = { { map = 0 } } },
        ["King Ranperre's Tomb"] = { id = 190, sheets = { { map = 1 } } },
        ["Labyrinth of Onzozo"] = { id = 213, sheets = { { map = 0 } } },
        ["Meriphataud Mountains [S]"] = { id = 97, sheets = { { map = 0 } } },
        ["Newton Movalpolos"] = { id = 12, sheets = { { map = 0 } } },
        ["North Gustaberg [S]"] = { id = 88, sheets = { { map = 0 } } },
        ["Oldton Movalpolos"] = { id = 11, sheets = { { map = 0 } } },
        ["Ordelle's Caves"] = { id = 193, sheets = { { map = 1 } } },
        ["Pashhow Marshlands [S]"] = { id = 90, sheets = { { map = 0 } } },
        ["Phomiuna Aqueducts"] = { id = 27, sheets = { { map = 1 } } },
        ["Quicksand Caves"] = { id = 208, sheets = {
            { map = 1, name = 'Map 1' },
            { map = 4, name = 'Map 4' },
        } },
        ["Rabao"] = { id = 247, sheets = { { map = 0 } } },
        ["Ranguemont Pass"] = { id = 166, sheets = { { map = 0 } } },
        ["Ro'Maeve"] = { id = 122, sheets = { { map = 0 } } },
        ["Sacrarium"] = { id = 28, sheets = { { map = 1 } } },
        ["Sauromugue Champaign [S]"] = { id = 98, sheets = { { map = 0 } } },
        ["The Garden of Ru'Hmet"] = { id = 35, sheets = { { map = 1 } } },
        ["The Shrine of Ru'Avitau"] = { id = 178, sheets = { { map = 15 } } },
        ["Toraimarai Canal"] = { id = 169, sheets = { { map = 1 } } },
        ["Valley of Sorrows"] = { id = 128, sheets = { { map = 0 } } },
        ["Vunkerl Inlet [S]"] = { id = 83, sheets = { { map = 0 } } },
        ["West Sarutabaruta [S]"] = { id = 95, sheets = { { map = 0 } } },
        ["Western Altepa Desert"] = { id = 125, sheets = { { map = 0 } } },
        ["Windurst Waters [S]"] = { id = 94, sheets = { { map = 1 } } },
        ["Xarcabard [S]"] = { id = 137, sheets = { { map = 0 } } },

        -- The points nothing warps to that have vendors: each opens on the
        -- map its vendors stand on (tools/vendors.lua places them), so a row
        -- in the item search lands on its vendor rather than on the world map.
        -- The ships and sea routes have vendors too, but no point on the world
        -- map, and the game's map of them is a sea chart with no grid to put a
        -- vendor on.
        ["Al Zahbi"] = { id = 48, sheets = { { map = 0 } } },

        -- And the one point that is itself a ride: Phanauet Channel is the
        -- barge between Carpenters' Landing's three landings.  Nothing warps
        -- there and nobody sells aboard, so it opens on the game's chart of
        -- the channel for the barge's course alone.  Its point stands for the
        -- ride, so no travel route is drawn for it.
        ["Phanauet Channel"] = { id = 1, ride = true, sheets = { { map = 0 } } },
    },
};
