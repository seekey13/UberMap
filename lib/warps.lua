--[[
* UberMap warp destinations, indexed by zone name.
*
* The key matches a point's 'label' in points.lua.  Each row is one place the
* player can warp to, in the order the popup lists them: Home Points, then
* Survival Guides, then the Unity Concord, then the Abyssea warps, then the
* Abyssea confluxes, then the Runic Portals.  'type' picks the icon - 'home' is
* Crystal.png, 'guide' is Guide.png, 'unity' is Unity.png, 'abyssea' is
* Abyssea.png, 'conflux' is Conflux.png, 'runic' is Runic.png.  'pos' is the
* grid reference, kept out of
* the label so the popup draws it in a column of its own and every row's lines
* up; a row with none simply leaves it out.  'map' is the game's map index the
* grid reference is on, for a zone drawn as more than one map; a row of a
* one-map zone leaves it out.
*
* Clicking a row sends '/uw <hp|sg|uc|aw|ab|rp> <zone><number>', with the zone taken
* from the key.  A row whose key is not the game's own name for the zone - a
* marker covering two zones, or a name the map spells differently - carries a
* 'zone' of its own for the command to use.
*
* An Abyssea row hangs off the Vana'diel zone whose Cavernous Maw leads there,
* at that maw's grid reference.  Uberwarp names the destination after that same
* zone rather than after the Abyssea area, so the key is already the alias and
* the row needs no 'zone' of its own: '/uw aw Konschtat Highlands' opens
* Abyssea - Konschtat.  The command is taken at one of the five city
* teleporters, which is where WARP_NPC in ubermap.lua lights these rows.
*
* A conflux row hangs off that same Vana'diel zone, but its grid reference is a
* place inside the Abyssea area rather than on the map the marker sits on: the
* eight Veridical Conflux NPCs all carry the same name, and one only travels to
* the others in the zone it stands in.  So the row carries 'zid', the game's own
* id for that Abyssea zone, and goes live only while the player is inside it -
* being stood at a conflux is not enough on its own.  Uberwarp files these
* under the conflux number alone, which is what the command carries:
* '/uw ab 3' walks to Conflux #3 of wherever the player already is.
*
* A Runic Portal row hangs off the zone its assault staging point stands in,
* at that portal's grid reference.  Uberwarp files the six under the staging
* point's own name rather than the zone's, so every row carries a 'zone' of its
* own: '/uw rp Halvung' takes the Chamber of Passage in Aht Urhgan Whitegate to
* Mount Zhayolm.  Only that one portal sends; the staging points' own portals
* only lead back, which Uberwarp has no command for.
--]]

-- Windurst Waters is one zone in game, but points.lua draws its north and south
-- halves as separate markers.  Held aside so both can point at the same rows.
-- 'map' is the game's map index the row is on: 1 is the north half, 2 the
-- south, which is how zonemaps.lua tells the two sheets apart.
local windurst_waters = {
    { type = 'home', label = 'Home Point #1 (E)', pos = '(G-7)',  zone = 'Windurst Waters', map = 1, xy = { 0.4189, 0.4334 } },
    { type = 'home', label = 'Home Point #2 (M)', pos = '(K-11)', zone = 'Windurst Waters', map = 1, xy = { 0.6846, 0.6610 } },
    { type = 'home', label = 'Home Point #3',     pos = '(J-8)',  zone = 'Windurst Waters', map = 2, xy = { 0.6032, 0.4983 } },
    { type = 'home', label = 'Home Point #4',     pos = '(E-9)',  zone = 'Windurst Waters', map = 1, xy = { 0.3251, 0.5520 } },
};

return {
    ["Aht Urhgan Whitegate"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-9)', xy = { 0.4974, 0.5572 } },
        { type = 'home',  label = 'Home Point #2',     pos = '(L-9)', xy = { 0.7329, 0.5469 } },
        { type = 'home',  label = 'Home Point #3 (A)', pos = '(F-6)', xy = { 0.3626, 0.3601 } },
        { type = 'home',  label = 'Home Point #4 (M)', pos = '(F-10)', xy = { 0.3763, 0.6331 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(L-8)', xy = { 0.7393, 0.5060 } },
    },
    ["Al'Taieu"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-4)' },
        { type = 'home', label = 'Home Point #2', pos = '(E-6)' },
        { type = 'home', label = 'Home Point #3', pos = '(L-6)' },
    },
    ["Alzadaal Undersea Ruins"] = {
        { type = 'unity', label = 'Unity Concord',            pos = '(G-9)' },
        { type = 'runic', label = 'Nyzul Isle Staging Point', pos = '(J-8)', zone = 'Nyzul Isle' },
    },
    ["Arrapago Reef"] = {
        { type = 'guide', label = 'Survival Guide',             pos = '(H-11)', map = 1, xy = { 0.5281, 0.7031 } },
        { type = 'runic', label = 'Ilrusi Atoll Staging Point', pos = '(G-5)', zone = 'Ilrusi Atoll', map = 10 },
    },
    ["Attohwa Chasm"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(G-6)', xy = { 0.4403, 0.3942 } },
        { type = 'unity', label = 'Unity Concord', pos = '(F-7)' },
    },
    ["Aydeewa Subterrane"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-10)', xy = { 0.5039, 0.6015 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-10)' },
    },
    ["Bastok Markets"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(F-9)', xy = { 0.2892, 0.6433 } },
        { type = 'home', label = 'Home Point #2 (A)', pos = '(E-7)', xy = { 0.3191, 0.4522 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(I-6)', xy = { 0.5333, 0.3567 } },
        { type = 'home', label = 'Home Point #4',     pos = '(I-8)', xy = { 0.5299, 0.5068 } },
    },
    ["Bastok Markets [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-9)' },
        { type = 'guide', label = 'Survival Guide', pos = '(G-4)', xy = { 0.4435, 0.2592 } },
    },
    ["Bastok Mines"] = {
        { type = 'home',  label = 'Home Point #1 (A)', pos = '(I-8)', xy = { 0.5913, 0.4667 } },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(K-8)', xy = { 0.7142, 0.4898 } },
        { type = 'home',  label = 'Home Point #3',     pos = '(K-7)', xy = { 0.6664, 0.3959 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(I-9)', xy = { 0.5607, 0.5859 } },
    },
    ["Batallia Downs"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-5)', xy = { 0.5051, 0.2937 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-8)' },
    },
    ["Batallia Downs [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-9)', xy = { 0.3734, 0.5329 } },
    },
    ["Beadeaux"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3250, 0.4173 } },
    },
    ["Beaucedine Glacier"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.4887, 0.5485 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-9)', xy = { 0.5691, 0.5657 } },
    },
    ["Beaucedine Glacier [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4437, 0.4091 } },
    },
    ["Behemoth's Dominion"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-9)', xy = { 0.7611, 0.5546 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-7)', xy = { 0.3797, 0.4505 } },
    },
    ["Bhaflau Thickets"] = {
        { type = 'home',  label = 'Home Point #1',           pos = '(I-9)', xy = { 0.5401, 0.5299 } },
        { type = 'runic', label = 'Mamool Ja Staging Point', pos = '(H-11)', zone = 'Mamool Ja', xy = { 0.5043, 0.6638 } },
    },
    ["Bibiki Bay"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-7)', xy = { 0.5210, 0.4344 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-6)' },
    },
    ["Bostaunieux Oubliette"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-6)', xy = { 0.5524, 0.3864 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(D-9)' },
    },
    ["Buburimu Peninsula"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3103, 0.4503 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-6)', xy = { 0.3703, 0.3805 } },
    },
    ["Caedarva Mire"] = {
        -- The mire is three maps for the warps it holds: the Home Point and
        -- Azouph Isle's portal are on the first, the Survival Guide and Dvucca
        -- Isle's portal on the second, and the Unity Concord on the fourth, at
        -- the way down into Alzadaal Undersea Ruins.
        { type = 'home',  label = 'Home Point #1',             pos = '(E-9)', map = 1 },
        { type = 'guide', label = 'Survival Guide',            pos = '(G-6)', map = 2, xy = { 0.4297, 0.3974 } },
        { type = 'unity', label = 'Unity Concord',             pos = '(H-9)', map = 4 },
        { type = 'runic', label = 'Azouph Isle Staging Point', pos = '(K-9)', zone = 'Azouph Isle', map = 1, xy = { 0.6427, 0.5672 } },
        { type = 'runic', label = 'Dvucca Isle Staging Point', pos = '(I-9)', zone = 'Dvucca Isle', map = 2, xy = { 0.5435, 0.5384 } },
    },
    ["Cape Teriggan"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-5)' },
        { type = 'guide', label = 'Survival Guide', pos = '(G-8)', xy = { 0.4271, 0.5262 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-7)' },
    },
    ["Carpenters' Landing"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6191, 0.6286 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-11)' },
    },
    ["Castle Oztroja"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)', xy = { 0.3898, 0.5111 } },
    },
    ["Castle Zvahl Baileys"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-8)', xy = { 0.6031, 0.5186 } },
    },
    ["Castle Zvahl Baileys [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-8)', xy = { 0.6031, 0.5186 } },
    },
    ["Castle Zvahl Keep"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-7)', xy = { 0.4403, 0.4420 } },
    },
    ["Castle Zvahl Keep [S]"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-7)' },
    },
    ["Ceizak Battlegrounds"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-6)' },
    },
    ["Crawlers' Nest"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-8)', xy = { 0.7844, 0.5016 } },
    },
    ["Crawlers' Nest [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-8)', xy = { 0.7844, 0.5016 } },
    },
    ["Dangruf Wadi"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.6694, 0.6249 } },
    },
    ["Davoi"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-7)', xy = { 0.6420, 0.4141 } },
    },
    ["Den of Rancor"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(E-4)' },
        { type = 'home',  label = 'Home Point #2', pos = '(I-8)' },
        { type = 'unity', label = 'Unity Concord', pos = '(G-12)' },
    },
    ["Dragon's Aery"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-9)' },
    },
    ["East Ronfaure"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(G-9)' },
    },
    ["East Ronfaure [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-11)', xy = { 0.6492, 0.7172 } },
    },
    ["East Sarutabaruta"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(J-8)' },
    },
    ["Eastern Adoulin"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(G-6)' },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(H-10)' },
        { type = 'guide', label = 'Survival Guide',    pos = '(H-11)' },
    },
    ["Eastern Altepa Desert"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-10)', xy = { 0.3676, 0.6035 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-8)' },
    },
    ["Fei'Yin"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(K-8)' },
        { type = 'home',  label = 'Home Point #2', pos = '(I-5)' },
        { type = 'unity', label = 'Unity Concord', pos = '(F-11)' },
    },
    ["Foret de Hennetiel"] = {
        { type = 'home', label = 'Home Point #1', pos = '(F-10)' },
    },
    ["Fort Ghelsba"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)', xy = { 0.3576, 0.4939 } },
    },
    ["Fort Karugo-Narugo [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-5)', xy = { 0.5333, 0.3260 } },
    },
    ["Garlaige Citadel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4205, 0.4348 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-6)', xy = { 0.4249, 0.4036 } },
    },
    ["Garlaige Citadel [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4205, 0.4317 } },
    },
    ["Giddeus"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-12)', xy = { 0.4309, 0.7602 } },
    },
    ["Grand Palace of Hu'Xzoi"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)' },
    },
    ["Grauberg [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-4)', xy = { 0.7477, 0.2605 } },
    },
    ["Gusgen Mines"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.5156, 0.5837 } },
    },
    ["Gustav Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-7)', map = 1, xy = { 0.7005, 0.4182 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-10)', map = 2 },
    },
    ["Halvung"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(N-5)', xy = { 0.8775, 0.3424 } },
    },
    ["Ifrit's Cauldron"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-6)' },
        { type = 'guide', label = 'Survival Guide', pos = '(K-9)', xy = { 0.6703, 0.5908 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-6)' },
    },
    ["Inner Horutoto Ruins"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-7)', xy = { 0.5726, 0.4210 } },
    },
    ["Jugner Forest"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-8)', xy = { 0.5402, 0.5050 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-8)' },
    },
    ["Jugner Forest [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4399, 0.6929 } },
    },
    ["Kamihr Drifts"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-7)' },
    },
    ["Kazham"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(I-9)' },
        { type = 'guide', label = 'Survival Guide', pos = '(G-9)', xy = { 0.4044, 0.5516 } },
    },
    ["King Ranperre's Tomb"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-5)', xy = { 0.4373, 0.3371 } },
    },
    ["Konschtat Highlands"] = {
        { type = 'guide',   label = 'Survival Guide',      pos = '(G-3)', xy = { 0.4129, 0.1922 } },
        { type = 'unity',   label = 'Unity Concord',       pos = '(G-7)' },
        { type = 'abyssea', label = 'Abyssea - Konschtat', pos = '(I-12)', xy = { 0.5399, 0.7418 } },
        -- Inside Abyssea - Konschtat, zone 15 -- not Konschtat Highlands, 108.
        { type = 'conflux', label = 'Conflux #1', pos = '(I-13)', zid = 15, xy = { 0.5443, 0.8341 } },
        { type = 'conflux', label = 'Conflux #2', pos = '(G-10)', zid = 15, xy = { 0.4375, 0.6182 } },
        { type = 'conflux', label = 'Conflux #3', pos = '(D-7)',  zid = 15, xy = { 0.2490, 0.4602 } },
        { type = 'conflux', label = 'Conflux #4', pos = '(H-8)',  zid = 15, xy = { 0.5087, 0.4936 } },
        { type = 'conflux', label = 'Conflux #5', pos = '(G-7)',  zid = 15, xy = { 0.4531, 0.4001 } },
        { type = 'conflux', label = 'Conflux #6', pos = '(F-5)',  zid = 15, xy = { 0.3774, 0.2903 } },
        { type = 'conflux', label = 'Conflux #7', pos = '(K-8)',  zid = 15, xy = { 0.6868, 0.4617 } },
        { type = 'conflux', label = 'Conflux #8', pos = '(J-4)',  zid = 15, xy = { 0.5955, 0.2606 } },
    },
    ["Korroloka Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-9)', xy = { 0.2128, 0.5659 } },
    },
    ["Kuftal Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', map = 1, xy = { 0.5049, 0.5578 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-3)', map = 2 },
    },
    ["La Theine Plateau"] = {
        { type = 'guide',   label = 'Survival Guide',      pos = '(M-8)', xy = { 0.8025, 0.4916 } },
        { type = 'unity',   label = 'Unity Concord',       pos = '(H-8)' },
        { type = 'abyssea', label = 'Abyssea - La Theine', pos = '(E-4)', xy = { 0.2841, 0.2235 } },
        -- Inside Abyssea - La Theine, zone 132 -- not La Theine Plateau, 102.
        { type = 'conflux', label = 'Conflux #1', pos = '(E-3)',  zid = 132 },
        { type = 'conflux', label = 'Conflux #2', pos = '(D-7)',  zid = 132 },
        { type = 'conflux', label = 'Conflux #3', pos = '(G-8)',  zid = 132 },
        { type = 'conflux', label = 'Conflux #4', pos = '(H-7)',  zid = 132 },
        { type = 'conflux', label = 'Conflux #5', pos = '(I-10)', zid = 132 },
        { type = 'conflux', label = 'Conflux #6', pos = '(L-11)', zid = 132 },
        { type = 'conflux', label = 'Conflux #7', pos = '(K-6)',  zid = 132 },
        { type = 'conflux', label = 'Conflux #8', pos = '(I-9)',  zid = 132 },
    },
    ["Labyrinth of Onzozo"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4513, 0.6880 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-6)' },
    },
    ["Leafallia"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)' },
    },
    ["Lower Delkfutt's Tower"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-10)', xy = { 0.5043, 0.6109 } },
    },
    ["Lower Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(G-11)', xy = { 0.4078, 0.6860 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(I-7)', xy = { 0.5585, 0.4187 } },
    },
    ["Lufaise Meadows"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-8)', xy = { 0.3148, 0.5223 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-8)' },
    },
    ["Mamook"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-7)', xy = { 0.6540, 0.4556 } },
    },
    ["Marjami Ravine"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-7)' },
    },
    ["Maze of Shakhrami"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-9)', xy = { 0.2039, 0.5773 } },
    },
    ["Meriphataud Mountains"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-5)', xy = { 0.3212, 0.3351 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-11)', xy = { 0.3567, 0.6852 } },
    },
    ["Meriphataud Mountains [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-8)', xy = { 0.7238, 0.5039 } },
    },
    ["Metalworks"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)', xy = { 0.5717, 0.5256 } },
        { type = 'home', label = 'Home Point #2', pos = '(F-8)', xy = { 0.3788, 0.4889 } },
    },
    ["Mhaura"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)', xy = { 0.4795, 0.4821 } },
    },
    ["Misareaux Coast"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-5)', xy = { 0.4232, 0.3080 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4293, 0.4288 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-7)' },
    },
    ["Morimar Basalt Fields"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-5)' },
    },
    ["Mount Zhayolm"] = {
        { type = 'home',  label = 'Home Point #1',         pos = '(D-8)', xy = { 0.2295, 0.4718 } },
        { type = 'unity', label = 'Unity Concord',         pos = '(C-7)' },
        { type = 'runic', label = 'Halvung Staging Point', pos = '(K-6)', zone = 'Halvung', xy = { 0.7116, 0.3302 } },
    },
    ["Nashmau"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-8)' },
        { type = 'guide', label = 'Survival Guide', pos = '(G-8)', xy = { 0.4394, 0.5203 } },
    },
    ["Newton Movalpolos"] = {
        { type = 'home', label = 'Home Point #1', pos = '(M-9)' },
    },
    ["Norg"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-9)', xy = { 0.4923, 0.5768 } },
        { type = 'home',  label = 'Home Point #2 (A)', pos = '(G-7)', xy = { 0.4292, 0.4155 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(H-9)', xy = { 0.5096, 0.5518 } },
    },
    ["North Gustaberg"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(D-10)', xy = { 0.2571, 0.6199 } },
    },
    ["North Gustaberg [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-7)', xy = { 0.3715, 0.4328 } },
    },
    ["Northern San d'Oria"] = {
        { type = 'home',  label = 'Home Point #1 (E)', pos = '(E-8)', xy = { 0.3106, 0.4838 } },
        { type = 'home',  label = 'Home Point #2',     pos = '(J-7)', xy = { 0.6075, 0.4386 } },
        { type = 'home',  label = 'Home Point #3 (M)', pos = '(K-9)', xy = { 0.7039, 0.5725 } },
        { type = 'home',  label = 'Home Point #4',     pos = '(F-5)', xy = { 0.3831, 0.2833 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(E-8)', xy = { 0.3200, 0.4688 } },
    },
    ["Oldton Movalpolos"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-10)', xy = { 0.3588, 0.6359 } },
    },
    ["Ordelle's Caves"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-3)', xy = { 0.4509, 0.1618 } },
    },
    ["Palborough Mines"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-10)', xy = { 0.4906, 0.6408 } },
    },
    ["Pashhow Marshlands"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-6)', xy = { 0.6821, 0.3551 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(E-12)' },
    },
    ["Pashhow Marshlands [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.7140, 0.6488 } },
    },
    ["Phomiuna Aqueducts"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6143, 0.6344 } },
    },
    ["Port Bastok"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(J-7)', xy = { 0.7278, 0.3865 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(J-13)', xy = { 0.5947, 0.7730 } },
        { type = 'home', label = 'Home Point #3',     pos = '(E-6)', xy = { 0.3328, 0.3831 } },
    },
    ["Port Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(J-8)', xy = { 0.6519, 0.4821 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(F-8)', xy = { 0.3524, 0.5009 } },
    },
    ["Port San d'Oria"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(G-9)', xy = { 0.4710, 0.5000 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(J-9)', xy = { 0.6067, 0.5631 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(H-10)', xy = { 0.5222, 0.6365 } },
    },
    ["Port Windurst"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(C-7)', xy = { 0.1758, 0.4283 } },
        { type = 'home',  label = 'Home Point #2 (E)', pos = '(B-4)', xy = { 0.1468, 0.2594 } },
        { type = 'home',  label = 'Home Point #3 (M)', pos = '(L-4)', xy = { 0.7509, 0.2381 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(B-5)', xy = { 0.1250, 0.3123 } },
    },
    ["Pso'Xja"] = {
        { type = 'home', label = 'Home Point #1' },
    },
    ["Qufim Island"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-7)', xy = { 0.4181, 0.4599 } },
        { type = 'guide', label = 'Survival Guide', pos = '(F-6)', xy = { 0.4016, 0.3835 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-8)', xy = { 0.5606, 0.4949 } },
    },
    ["Quicksand Caves"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(D-5)' },
        { type = 'home',  label = 'Home Point #2', pos = '(C-8)' },
        { type = 'unity', label = 'Unity Concord', pos = '(J-5)' },
    },
    ["Ra'Kaznar Inner Court"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)' },
    },
    ["Rabao"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-10)' },
        { type = 'home',  label = 'Home Point #2',  pos = '(G-6)' },
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4322, 0.6775 } },
    },
    ["Ranguemont Pass"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-11)', xy = { 0.3865, 0.7022 } },
    },
    ["Riverne - Site A01"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-9)', zone = 'Riverne - Site A01', xy = { 0.5410, 0.5717 } },
    },
    ["Riverne - Site B01"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-8)', zone = 'Riverne - Site B01', xy = { 0.3268, 0.4991 } },
    },
    ["Ro'Maeve"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', xy = { 0.5215, 0.3999 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-11)' },
    },
    ["Rolanberry Fields"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-6)', xy = { 0.4578, 0.3645 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(D-11)' },
    },
    ["Rolanberry Fields [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-14)', xy = { 0.5320, 0.8543 } },
    },
    ["Ru'Aun Gardens"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(H-4)', xy = { 0.5009, 0.2765 } },
        { type = 'home',  label = 'Home Point #2',  pos = '(E-7)', xy = { 0.3046, 0.4147 } },
        { type = 'home',  label = 'Home Point #3',  pos = '(F-10)', xy = { 0.3805, 0.6451 } },
        { type = 'home',  label = 'Home Point #4',  pos = '(K-7)', xy = { 0.6937, 0.4164 } },
        { type = 'home',  label = 'Home Point #5',  pos = '(J-10)', xy = { 0.6212, 0.6485 } },
        { type = 'guide', label = 'Survival Guide', pos = '(H-11)', xy = { 0.5051, 0.7165 } },
    },
    ["Ru'Lude Gardens"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-8)', xy = { 0.4906, 0.4932 } },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(I-9)', xy = { 0.5802, 0.5794 } },
        { type = 'home',  label = 'Home Point #3 (A)', pos = '(F-9)', xy = { 0.3933, 0.5324 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(I-10)', xy = { 0.5691, 0.6078 } },
    },
    ["Sacrarium"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3125, 0.4402 } },
    },
    ["Sauromugue Champaign"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6503, 0.5997 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-6)', xy = { 0.6288, 0.3729 } },
    },
    ["Sauromugue Champaign [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-11)', xy = { 0.7016, 0.6712 } },
    },
    ["Sea Serpent Grotto"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-3)', map = 1, xy = { 0.8187, 0.2110 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(L-5)', map = 4 },
    },
    ["Selbina"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)', xy = { 0.5563, 0.5000 } },
    },
    ["South Gustaberg"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(E-7)' },
    },
    ["Southern San d'Oria"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(G-10)', xy = { 0.4326, 0.6280 } },
        { type = 'home', label = 'Home Point #2 (A)', pos = '(J-9)', xy = { 0.6340, 0.5794 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(M-5)', xy = { 0.7841, 0.3294 } },
        { type = 'home', label = 'Home Point #4',     pos = '(E-8)', xy = { 0.3055, 0.5094 } },
    },
    ["Southern San d'Oria [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-10)' },
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.6907, 0.6356 } },
    },
    ["Tahrongi Canyon"] = {
        { type = 'guide',   label = 'Survival Guide',     pos = '(G-4)', xy = { 0.4375, 0.2316 } },
        { type = 'unity',   label = 'Unity Concord',      pos = '(J-8)', xy = { 0.6203, 0.5119 } },
        { type = 'abyssea', label = 'Abyssea - Tahrongi', pos = '(H-12)', xy = { 0.4923, 0.7432 } },
        -- Inside Abyssea - Tahrongi, zone 45 -- not Tahrongi Canyon, 117.
        { type = 'conflux', label = 'Conflux #1', pos = '(H-12)', zid = 45, xy = { 0.5068, 0.7261 } },
        { type = 'conflux', label = 'Conflux #2', pos = '(H-9)',  zid = 45, xy = { 0.5119, 0.5461 } },
        { type = 'conflux', label = 'Conflux #3', pos = '(F-9)',  zid = 45, xy = { 0.3874, 0.5469 } },
        { type = 'conflux', label = 'Conflux #4', pos = '(G-7)',  zid = 45, xy = { 0.4078, 0.4130 } },
        { type = 'conflux', label = 'Conflux #5', pos = '(H-4)',  zid = 45, xy = { 0.4787, 0.2654 } },
        { type = 'conflux', label = 'Conflux #6', pos = '(H-6)',  zid = 45, xy = { 0.4753, 0.3490 } },
        { type = 'conflux', label = 'Conflux #7', pos = '(I-7)',  zid = 45, xy = { 0.5486, 0.4198 } },
        { type = 'conflux', label = 'Conflux #8', pos = '(J-5)',  zid = 45, xy = { 0.6280, 0.3097 } },
    },
    ["Tavnazian Safehold"] = {
        -- Three maps: #3 is on the first, #1 and the Survival Guide on the
        -- second, #2 on the third.
        { type = 'home',  label = 'Home Point #1',  pos = '(I-6)', map = 2, xy = { 0.5307, 0.3857 } },
        { type = 'home',  label = 'Home Point #2',  pos = '(H-8)', map = 3, xy = { 0.5205, 0.5009 } },
        { type = 'home',  label = 'Home Point #3',  pos = '(J-7)', map = 1, xy = { 0.6152, 0.4317 } },
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', map = 2, xy = { 0.5235, 0.4014 } },
    },
    ["Temple of Uggalepih"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-6)', map = 1, xy = { 0.3750, 0.3778 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-6)', map = 2 },
    },
    ["The Boyahda Tree"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(J-12)', xy = { 0.6084, 0.7389 } },
        { type = 'unity', label = 'Unity Concord', pos = '(F-6)' },
    },
    ["The Eldieme Necropolis"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-9)', xy = { 0.6400, 0.5777 } },
    },
    ["The Eldieme Necropolis [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-9)', xy = { 0.6401, 0.5777 } },
    },
    ["The Garden of Ru'Hmet"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-9)' },
    },
    ["The Sanctuary of Zi'Tah"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.4668, 0.5898 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-12)' },
    },
    ["The Shrine of Ru'Avitau"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-7)' },
    },
    ["Toraimarai Canal"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-8)' },
        { type = 'guide', label = 'Survival Guide', pos = '(F-5)', xy = { 0.3842, 0.3275 } },
    },
    ["Uleguerand Range"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(H-7)', xy = { 0.4991, 0.4377 } },
        { type = 'home',  label = 'Home Point #2', pos = '(J-9)', xy = { 0.6425, 0.5546 } },
        { type = 'home',  label = 'Home Point #3', pos = '(K-7)', xy = { 0.6945, 0.4428 } },
        { type = 'home',  label = 'Home Point #4', pos = '(H-5)', xy = { 0.5068, 0.3166 } },
        { type = 'home',  label = 'Home Point #5', pos = '(G-9)', xy = { 0.4215, 0.5606 } },
        { type = 'unity', label = 'Unity Concord', pos = '(E-9)' },
    },
    ["Upper Delkfutt's Tower"] = {
        { type = 'home', label = 'Home Point #1', pos = '(F-9)' },
    },
    ["Upper Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(F-5)', xy = { 0.3754, 0.3268 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(I-11)', xy = { 0.5811, 0.6553 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(G-9)', xy = { 0.4505, 0.5614 } },
    },
    ["Valkurm Dunes"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-7)', xy = { 0.4757, 0.4621 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-8)' },
    },
    ["Valley of Sorrows"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)' },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-8)' },
    },
    ["Vunkerl Inlet [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3121, 0.4352 } },
    },
    ["Wajaom Woodlands"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-8)', xy = { 0.1879, 0.5081 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-10)' },
    },
    ["West Ronfaure"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-9)', xy = { 0.4330, 0.5695 } },
    },
    ["West Sarutabaruta"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', xy = { 0.4942, 0.3923 } },
    },
    ["West Sarutabaruta [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-5)', xy = { 0.5324, 0.2945 } },
    },
    ["Western Adoulin"] = {
        { type = 'home', label = 'Home Point #1 (A)', pos = '(E-9)' },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(H-12)' },
    },
    ["Western Altepa Desert"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-7)', xy = { 0.7107, 0.4486 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-7)' },
    },
    ["Windurst Walls"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(F-7)', xy = { 0.3865, 0.4232 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(C-12)', xy = { 0.1698, 0.7705 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(I-11)', xy = { 0.5478, 0.6809 } },
    },
    ["Windurst Waters"] = windurst_waters,
    ["Windurst Waters [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-7)' },
        { type = 'guide', label = 'Survival Guide', pos = '(F-5)', xy = { 0.3796, 0.3031 } },
    },
    ["Windurst Woods"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(H-9)', xy = { 0.5179, 0.5546 } },
        { type = 'home', label = 'Home Point #2 (E)', pos = '(K-10)', xy = { 0.6664, 0.6451 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(F-7)', xy = { 0.3575, 0.4582 } },
        { type = 'home', label = 'Home Point #4 (A)', pos = '(J-12)', xy = { 0.6152, 0.7730 } },
        { type = 'home', label = 'Home Point #5',     pos = '(G-13)', xy = { 0.4343, 0.7850 } },
    },
    ["Xarcabard"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.5016, 0.5486 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-9)' },
    },
    ["Xarcabard [S]"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-9)' },
    },
    ["Yhoator Jungle"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-8)', xy = { 0.5773, 0.5163 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-7)' },
    },
    ["Yorcia Weald"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-9)' },
    },
    ["Yughott Grotto"] = {
        { type = 'home', label = 'Home Point #1', pos = '(J-6)', xy = { 0.6160, 0.3823 } },
    },
    ["Yuhtunga Jungle"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4377, 0.6886 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-11)' },
    },
    ["Zeruhn Mines"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-7)', xy = { 0.5546, 0.4330 } },
    },

    -- Out of order on purpose: markers whose granularity does not match the
    -- wiki's zones.  points.lua splits Windurst Waters in two and draws
    -- Delkfutt's Tower as one marker where the wiki has a zone per floor, so
    -- each marker is pointed at the rows a player standing there can reach.
    ["North Windurst Waters"] = windurst_waters,
    ["South Windurst Waters"] = windurst_waters,
    ["Delkfutt Tower"] = {
        { type = 'home',  label = 'Home Point #1 (Upper)',  pos = '(F-9)',  zone = "Upper Delkfutt's Tower" },
        { type = 'guide', label = 'Survival Guide (Lower)', pos = '(H-10)', zone = "Lower Delkfutt's Tower", xy = { 0.5043, 0.6109 } },
    },
};
