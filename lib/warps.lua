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
    { type = 'home', label = 'Home Point #1 (E)', pos = '(G-7)',  zone = 'Windurst Waters', map = 1, xy = { 0.4187, 0.4348 } },
    { type = 'home', label = 'Home Point #2 (M)', pos = '(K-11)', zone = 'Windurst Waters', map = 1, xy = { 0.6844, 0.6625 } },
    { type = 'home', label = 'Home Point #3',     pos = '(J-8)',  zone = 'Windurst Waters', map = 2, xy = { 0.6016, 0.5078 } },
    { type = 'home', label = 'Home Point #4',     pos = '(E-9)',  zone = 'Windurst Waters', map = 1, xy = { 0.3250, 0.5563 } },
};

return {
    ["Aht Urhgan Whitegate"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-9)', xy = { 0.4982, 0.5640 } },
        { type = 'home',  label = 'Home Point #2',     pos = '(L-9)', xy = { 0.7344, 0.5563 } },
        { type = 'home',  label = 'Home Point #3 (A)', pos = '(F-6)', xy = { 0.3625, 0.3625 } },
        { type = 'home',  label = 'Home Point #4 (M)', pos = '(F-10)', xy = { 0.3766, 0.6375 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(L-8)', xy = { 0.7406, 0.5047 } },
    },
    ["Al'Taieu"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-4)', xy = { 0.5027, 0.2543 } },
        { type = 'home', label = 'Home Point #2', pos = '(E-6)', xy = { 0.2922, 0.3566 } },
        { type = 'home', label = 'Home Point #3', pos = '(L-6)', xy = { 0.7223, 0.3711 } },
    },
    ["Alzadaal Undersea Ruins"] = {
        { type = 'unity', label = 'Unity Concord',            pos = '(G-9)', xy = { 0.4063, 0.5313 } },
        { type = 'runic', label = 'Nyzul Isle Staging Point', pos = '(K-9)', zone = 'Nyzul Isle', xy = { 0.6584, 0.5314 } },
    },
    ["Arrapago Reef"] = {
        { type = 'guide', label = 'Survival Guide',             pos = '(H-11)', map = 1, xy = { 0.5273, 0.7031 } },
        { type = 'runic', label = 'Ilrusi Atoll Staging Point', pos = '(G-4)', zone = 'Ilrusi Atoll', map = 10, xy = { 0.4512, 0.2594 } },
    },
    ["Attohwa Chasm"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(G-6)', xy = { 0.4375, 0.3977 } },
        { type = 'unity', label = 'Unity Concord', pos = '(F-7)', xy = { 0.3941, 0.4660 } },
    },
    ["Aydeewa Subterrane"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-10)', xy = { 0.5031, 0.6023 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-10)', xy = { 0.5074, 0.5996 } },
    },
    ["Bastok Markets"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(E-10)', xy = { 0.2906, 0.6484 } },
        { type = 'home', label = 'Home Point #2 (A)', pos = '(E-7)', xy = { 0.3156, 0.4578 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(I-6)', xy = { 0.5328, 0.3656 } },
        { type = 'home', label = 'Home Point #4',     pos = '(I-8)', xy = { 0.5297, 0.5141 } },
    },
    ["Bastok Markets [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-9)', xy = { 0.3702, 0.5665 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-4)', xy = { 0.4422, 0.2578 } },
    },
    ["Bastok Mines"] = {
        { type = 'home',  label = 'Home Point #1 (A)', pos = '(I-8)', xy = { 0.5925, 0.4728 } },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(K-8)', xy = { 0.7156, 0.4969 } },
        { type = 'home',  label = 'Home Point #3',     pos = '(K-6)', xy = { 0.6672, 0.4047 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(I-9)', xy = { 0.5625, 0.5859 } },
    },
    ["Batallia Downs"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-5)', xy = { 0.5051, 0.2934 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-8)', xy = { 0.7029, 0.5280 } },
    },
    ["Batallia Downs [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-9)', xy = { 0.3734, 0.5324 } },
    },
    ["Beadeaux"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3250, 0.4164 } },
    },
    ["Beaucedine Glacier"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.4891, 0.5488 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-9)', xy = { 0.5471, 0.5702 } },
    },
    ["Beaucedine Glacier [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4438, 0.4086 } },
    },
    ["Behemoth's Dominion"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-9)', xy = { 0.7625, 0.5578 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-7)', xy = { 0.3570, 0.4548 } },
    },
    ["Bhaflau Thickets"] = {
        { type = 'home',  label = 'Home Point #1',           pos = '(I-9)', xy = { 0.5398, 0.5363 } },
        { type = 'runic', label = 'Mamool Ja Staging Point', pos = '(H-11)', zone = 'Mamool Ja', xy = { 0.4960, 0.6633 } },
    },
    ["Bibiki Bay"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-7)', xy = { 0.5215, 0.4344 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-6)', xy = { 0.5787, 0.3744 } },
    },
    ["Bostaunieux Oubliette"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-6)', xy = { 0.5534, 0.3864 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(D-9)', xy = { 0.2672, 0.5781 } },
    },
    ["Buburimu Peninsula"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3103, 0.4507 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-6)', xy = { 0.3728, 0.3568 } },
    },
    ["Caedarva Mire"] = {
        -- The mire is three maps for the warps it holds: the Home Point and
        -- Azouph Isle's portal are on the first, the Survival Guide and Dvucca
        -- Isle's portal on the second, and the Unity Concord on the fourth, at
        -- the way down into Alzadaal Undersea Ruins.
        { type = 'home',  label = 'Home Point #1',             pos = '(E-9)', map = 1, xy = { 0.3090, 0.5691 } },
        { type = 'guide', label = 'Survival Guide',            pos = '(G-6)', map = 2, xy = { 0.4301, 0.3984 } },
        { type = 'unity', label = 'Unity Concord',             pos = '(H-9)', map = 4, xy = { 0.4922, 0.5314 } },
        { type = 'runic', label = 'Azouph Isle Staging Point', pos = '(K-9)', zone = 'Azouph Isle', map = 1, xy = { 0.6886, 0.5713 } },
        { type = 'runic', label = 'Dvucca Isle Staging Point', pos = '(I-9)', zone = 'Dvucca Isle', map = 2, xy = { 0.5837, 0.5428 } },
    },
    ["Cape Teriggan"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-5)', xy = { 0.3816, 0.2945 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-8)', xy = { 0.4266, 0.5262 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-7)', xy = { 0.5267, 0.4422 } },
    },
    ["Carpenters' Landing"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6191, 0.6281 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-11)', xy = { 0.5447, 0.7113 } },
    },
    ["Castle Oztroja"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)', xy = { 0.3898, 0.5102 } },
    },
    ["Castle Zvahl Baileys"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-8)', xy = { 0.6031, 0.5195 } },
    },
    ["Castle Zvahl Baileys [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-8)', xy = { 0.6031, 0.5195 } },
    },
    ["Castle Zvahl Keep"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-7)', xy = { 0.4422, 0.4484 } },
    },
    ["Castle Zvahl Keep [S]"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-7)', xy = { 0.4422, 0.4484 } },
    },
    ["Ceizak Battlegrounds"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-6)', xy = { 0.4758, 0.3848 } },
    },
    ["Crawlers' Nest"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-8)', xy = { 0.7844, 0.5023 } },
    },
    ["Crawlers' Nest [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-8)', xy = { 0.7844, 0.5023 } },
    },
    ["Dangruf Wadi"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.6688, 0.6242 } },
    },
    ["Davoi"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-7)', xy = { 0.6430, 0.4141 } },
    },
    ["Den of Rancor"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(E-4)', map = 2, xy = { 0.2813, 0.2469 } },
        { type = 'home',  label = 'Home Point #2', pos = '(I-8)', map = 6, xy = { 0.5359, 0.4703 } },
        { type = 'unity', label = 'Unity Concord', pos = '(G-12)', map = 2, xy = { 0.4434, 0.7496 } },
    },
    ["Dragon's Aery"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-9)', xy = { 0.3734, 0.5828 } },
    },
    ["East Ronfaure"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(G-9)', xy = { 0.4594, 0.5781 } },
    },
    ["East Ronfaure [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-11)', xy = { 0.6488, 0.7184 } },
    },
    ["East Sarutabaruta"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(J-8)', xy = { 0.6401, 0.4961 } },
    },
    ["Eastern Adoulin"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-6)', xy = { 0.4658, 0.3889 } },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(H-10)', xy = { 0.4664, 0.6332 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(H-11)', xy = { 0.4688, 0.6699 } },
    },
    ["Eastern Altepa Desert"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-10)', xy = { 0.3672, 0.6035 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-8)', xy = { 0.6464, 0.5101 } },
    },
    ["Fei'Yin"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(K-8)', map = 1, xy = { 0.6898, 0.4828 } },
        { type = 'home',  label = 'Home Point #2', pos = '(I-5)', map = 15, xy = { 0.5800, 0.3200 } },
        { type = 'unity', label = 'Unity Concord', pos = '(F-11)', map = 1, xy = { 0.3617, 0.6648 } },
    },
    ["Foret de Hennetiel"] = {
        { type = 'home', label = 'Home Point #1', pos = '(F-10)', xy = { 0.3758, 0.6160 } },
    },
    ["Fort Ghelsba"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)', xy = { 0.3570, 0.4945 } },
    },
    ["Fort Karugo-Narugo [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-5)', xy = { 0.5336, 0.3258 } },
    },
    ["Garlaige Citadel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', map = 1, xy = { 0.4195, 0.4348 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-6)', map = 16, xy = { 0.4531, 0.4043 } },
    },
    ["Garlaige Citadel [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4195, 0.4316 } },
    },
    ["Giddeus"] = {
        { type = 'home', label = 'Home Point #1', pos = '(G-12)', xy = { 0.4281, 0.7680 } },
    },
    ["Grand Palace of Hu'Xzoi"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)', xy = { 0.5063, 0.4750 } },
    },
    ["Grauberg [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-4)', xy = { 0.7477, 0.2609 } },
    },
    ["Gusgen Mines"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.5156, 0.5828 } },
    },
    ["Gustav Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-7)', map = 1, xy = { 0.7000, 0.4188 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-10)', map = 2, xy = { 0.5000, 0.6398 } },
    },
    ["Halvung"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(N-6)', xy = { 0.8781, 0.3430 } },
    },
    ["Ifrit's Cauldron"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-6)', map = 18, xy = { 0.4328, 0.4047 } },
        { type = 'guide', label = 'Survival Guide', pos = '(K-9)', map = 4, xy = { 0.6703, 0.5891 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-7)', map = 3, xy = { 0.6875, 0.4078 } },
    },
    ["Inner Horutoto Ruins"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-7)', xy = { 0.5727, 0.4201 } },
    },
    ["Jugner Forest"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-8)', xy = { 0.5402, 0.5055 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-8)', xy = { 0.5391, 0.5039 } },
    },
    ["Jugner Forest [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4391, 0.6945 } },
    },
    ["Kamihr Drifts"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-7)', xy = { 0.5820, 0.4063 } },
    },
    ["Kazham"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(I-9)', xy = { 0.5901, 0.5538 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-9)', xy = { 0.4063, 0.5516 } },
    },
    ["King Ranperre's Tomb"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-5)', xy = { 0.4383, 0.3371 } },
    },
    ["Konschtat Highlands"] = {
        { type = 'guide',   label = 'Survival Guide',      pos = '(G-3)', xy = { 0.4133, 0.1926 } },
        { type = 'unity',   label = 'Unity Concord',       pos = '(G-7)', xy = { 0.4562, 0.4097 } },
        { type = 'abyssea', label = 'Abyssea - Konschtat', pos = '(I-12)', xy = { 0.5372, 0.7422 } },
        -- Inside Abyssea - Konschtat, zone 15 -- not Konschtat Highlands, 108.
        { type = 'conflux', label = 'Conflux #1', pos = '(I-13)', zid = 15, xy = { 0.5492, 0.8414 } },
        { type = 'conflux', label = 'Conflux #2', pos = '(G-10)', zid = 15, xy = { 0.4359, 0.6234 } },
        { type = 'conflux', label = 'Conflux #3', pos = '(D-7)',  zid = 15, xy = { 0.2484, 0.4672 } },
        { type = 'conflux', label = 'Conflux #4', pos = '(H-8)',  zid = 15, xy = { 0.5078, 0.4980 } },
        { type = 'conflux', label = 'Conflux #5', pos = '(G-7)',  zid = 15, xy = { 0.4512, 0.4055 } },
        { type = 'conflux', label = 'Conflux #6', pos = '(F-5)',  zid = 15, xy = { 0.3766, 0.2953 } },
        { type = 'conflux', label = 'Conflux #7', pos = '(K-7)',  zid = 15, xy = { 0.6859, 0.4672 } },
        { type = 'conflux', label = 'Conflux #8', pos = '(J-4)',  zid = 15, xy = { 0.5953, 0.2672 } },
    },
    ["Korroloka Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-9)', xy = { 0.2141, 0.5672 } },
    },
    ["Kuftal Tunnel"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', map = 1, xy = { 0.5063, 0.5578 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-3)', map = 2, xy = { 0.4491, 0.1812 } },
    },
    ["La Theine Plateau"] = {
        { type = 'guide',   label = 'Survival Guide',      pos = '(M-8)', xy = { 0.8027, 0.4914 } },
        { type = 'unity',   label = 'Unity Concord',       pos = '(H-8)', xy = { 0.5009, 0.4842 } },
        { type = 'abyssea', label = 'Abyssea - La Theine', pos = '(E-4)', xy = { 0.2821, 0.2352 } },
        -- Inside Abyssea - La Theine, zone 132 -- not La Theine Plateau, 102.
        { type = 'conflux', label = 'Conflux #1', pos = '(E-3)',  zid = 132, xy = { 0.3125, 0.1859 } },
        { type = 'conflux', label = 'Conflux #2', pos = '(D-8)',  zid = 132, xy = { 0.2680, 0.4726 } },
        { type = 'conflux', label = 'Conflux #3', pos = '(G-8)',  zid = 132, xy = { 0.4520, 0.4996 } },
        { type = 'conflux', label = 'Conflux #4', pos = '(H-7)',  zid = 132, xy = { 0.4787, 0.4159 } },
        { type = 'conflux', label = 'Conflux #5', pos = '(I-10)', zid = 132, xy = { 0.5788, 0.6399 } },
        { type = 'conflux', label = 'Conflux #6', pos = '(L-11)', zid = 132, xy = { 0.7326, 0.6825 } },
        { type = 'conflux', label = 'Conflux #7', pos = '(K-6)',  zid = 132, xy = { 0.6931, 0.3543 } },
        { type = 'conflux', label = 'Conflux #8', pos = '(I-9)',  zid = 132, xy = { 0.5840, 0.5621 } },
    },
    ["Labyrinth of Onzozo"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4508, 0.6875 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-6)', xy = { 0.4531, 0.3828 } },
    },
    ["Leafallia"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)', xy = { 0.5031, 0.5070 } },
    },
    ["Lower Delkfutt's Tower"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-10)', xy = { 0.5063, 0.6109 } },
    },
    ["Lower Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(G-11)', xy = { 0.4085, 0.6928 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(I-5)', xy = { 0.5906, 0.3219 } },
    },
    ["Lufaise Meadows"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-8)', xy = { 0.3148, 0.5219 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-8)', xy = { 0.6906, 0.5287 } },
    },
    ["Mamook"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-7)', xy = { 0.6547, 0.4563 } },
    },
    ["Marjami Ravine"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-7)', xy = { 0.4820, 0.4129 } },
    },
    ["Maze of Shakhrami"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-9)', xy = { 0.2047, 0.5773 } },
    },
    ["Meriphataud Mountains"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-5)', xy = { 0.3215, 0.3348 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-11)', xy = { 0.3753, 0.7189 } },
    },
    ["Meriphataud Mountains [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(L-8)', xy = { 0.7242, 0.5039 } },
    },
    ["Metalworks"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)', xy = { 0.5703, 0.5297 } },
        { type = 'home', label = 'Home Point #2', pos = '(F-8)', xy = { 0.3781, 0.4953 } },
    },
    ["Mhaura"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-8)', xy = { 0.4801, 0.4886 } },
    },
    ["Misareaux Coast"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-5)', xy = { 0.4277, 0.3113 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-7)', xy = { 0.4293, 0.4293 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-7)', xy = { 0.3572, 0.4354 } },
    },
    ["Morimar Basalt Fields"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-5)', xy = { 0.3340, 0.3422 } },
    },
    ["Mount Zhayolm"] = {
        { type = 'home',  label = 'Home Point #1',         pos = '(D-8)', xy = { 0.2293, 0.4779 } },
        { type = 'unity', label = 'Unity Concord',         pos = '(C-7)', xy = { 0.1980, 0.4102 } },
        { type = 'runic', label = 'Halvung Staging Point', pos = '(K-6)', zone = 'Halvung', xy = { 0.7066, 0.3627 } },
    },
    ["Nashmau"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-8)', xy = { 0.4377, 0.5085 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-8)', xy = { 0.4375, 0.5203 } },
    },
    ["Newton Movalpolos"] = {
        { type = 'home', label = 'Home Point #1', pos = '(M-9)', xy = { 0.8281, 0.5453 } },
    },
    ["Norg"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-9)', xy = { 0.4892, 0.5737 } },
        { type = 'home',  label = 'Home Point #2 (A)', pos = '(G-7)', xy = { 0.4281, 0.4156 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(H-9)', xy = { 0.5109, 0.5531 } },
    },
    ["North Gustaberg"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(D-10)', xy = { 0.2568, 0.6202 } },
    },
    ["North Gustaberg [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-7)', xy = { 0.3715, 0.4324 } },
    },
    ["Northern San d'Oria"] = {
        { type = 'home',  label = 'Home Point #1 (E)', pos = '(E-8)', xy = { 0.3155, 0.4824 } },
        { type = 'home',  label = 'Home Point #2',     pos = '(J-7)', xy = { 0.6094, 0.4453 } },
        { type = 'home',  label = 'Home Point #3 (M)', pos = '(K-9)', xy = { 0.7031, 0.5781 } },
        { type = 'home',  label = 'Home Point #4',     pos = '(F-5)', xy = { 0.3859, 0.2891 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(E-8)', xy = { 0.3219, 0.4688 } },
    },
    ["Oldton Movalpolos"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-10)', xy = { 0.3578, 0.6359 } },
    },
    ["Ordelle's Caves"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-3)', xy = { 0.4500, 0.1617 } },
    },
    ["Palborough Mines"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-10)', xy = { 0.4914, 0.6461 } },
    },
    ["Pashhow Marshlands"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-6)', xy = { 0.6824, 0.3555 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(E-12)', xy = { 0.3051, 0.7490 } },
    },
    ["Pashhow Marshlands [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.7145, 0.6488 } },
    },
    ["Phomiuna Aqueducts"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6125, 0.6344 } },
    },
    ["Port Bastok"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(L-6)', xy = { 0.7281, 0.3938 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(J-12)', xy = { 0.5938, 0.7781 } },
        { type = 'home', label = 'Home Point #3',     pos = '(E-6)', xy = { 0.3328, 0.3906 } },
    },
    ["Port Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(J-8)', xy = { 0.6517, 0.4862 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(F-8)', xy = { 0.3516, 0.5063 } },
    },
    ["Port San d'Oria"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(H-8)', xy = { 0.4719, 0.5047 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(J-9)', xy = { 0.6063, 0.5703 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(H-10)', xy = { 0.5219, 0.6406 } },
    },
    ["Port Windurst"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(C-7)', xy = { 0.1750, 0.4359 } },
        { type = 'home',  label = 'Home Point #2 (E)', pos = '(B-4)', xy = { 0.1453, 0.2656 } },
        { type = 'home',  label = 'Home Point #3 (M)', pos = '(L-4)', xy = { 0.7500, 0.2406 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(B-5)', xy = { 0.1250, 0.3141 } },
    },
    ["Pso'Xja"] = {
        { type = 'home', label = 'Home Point #1' },
    },
    ["Qufim Island"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-7)', xy = { 0.4172, 0.4637 } },
        { type = 'guide', label = 'Survival Guide', pos = '(F-6)', xy = { 0.4016, 0.3840 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-8)', xy = { 0.5732, 0.5079 } },
    },
    ["Quicksand Caves"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(D-5)', map = 4, xy = { 0.2437, 0.2953 } },
        { type = 'home',  label = 'Home Point #2', pos = '(C-8)', map = 1, xy = { 0.1766, 0.4984 } },
        { type = 'unity', label = 'Unity Concord', pos = '(J-5)', map = 1, xy = { 0.6250, 0.3000 } },
    },
    ["Ra'Kaznar Inner Court"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)', xy = { 0.5738, 0.5215 } },
    },
    ["Rabao"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(F-10)', xy = { 0.3918, 0.6509 } },
        { type = 'home',  label = 'Home Point #2',  pos = '(G-6)', xy = { 0.4047, 0.3594 } },
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4320, 0.6797 } },
    },
    ["Ranguemont Pass"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-11)', xy = { 0.3859, 0.7016 } },
    },
    ["Riverne - Site A01"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-9)', zone = 'Riverne - Site A01', xy = { 0.5418, 0.5777 } },
    },
    ["Riverne - Site B01"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-8)', zone = 'Riverne - Site B01', xy = { 0.3281, 0.5059 } },
    },
    ["Ro'Maeve"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', xy = { 0.5234, 0.4016 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(H-11)', xy = { 0.5000, 0.7109 } },
    },
    ["Rolanberry Fields"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-6)', xy = { 0.4578, 0.3648 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(D-11)', xy = { 0.2457, 0.7078 } },
    },
    ["Rolanberry Fields [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-14)', xy = { 0.5324, 0.8539 } },
    },
    ["Ru'Aun Gardens"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(H-4)', xy = { 0.5020, 0.2789 } },
        { type = 'home',  label = 'Home Point #2',  pos = '(F-10)', xy = { 0.3781, 0.6492 } },
        { type = 'home',  label = 'Home Point #3',  pos = '(E-7)', xy = { 0.3051, 0.4191 } },
        { type = 'home',  label = 'Home Point #4',  pos = '(K-7)', xy = { 0.6953, 0.4227 } },
        { type = 'home',  label = 'Home Point #5',  pos = '(J-10)', xy = { 0.6191, 0.6512 } },
        { type = 'guide', label = 'Survival Guide', pos = '(H-11)', xy = { 0.5051, 0.7160 } },
    },
    ["Ru'Lude Gardens"] = {
        { type = 'home',  label = 'Home Point #1',     pos = '(H-8)', xy = { 0.4906, 0.5000 } },
        { type = 'home',  label = 'Home Point #2 (M)', pos = '(I-9)', xy = { 0.5828, 0.5891 } },
        { type = 'home',  label = 'Home Point #3 (A)', pos = '(F-9)', xy = { 0.3953, 0.5391 } },
        { type = 'guide', label = 'Survival Guide',    pos = '(I-10)', xy = { 0.5672, 0.6078 } },
    },
    ["Sacrarium"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3125, 0.4422 } },
    },
    ["Sauromugue Champaign"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-10)', xy = { 0.6500, 0.6000 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-6)', xy = { 0.6343, 0.3807 } },
    },
    ["Sauromugue Champaign [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-11)', xy = { 0.7016, 0.6707 } },
    },
    ["Sea Serpent Grotto"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(M-3)', map = 1, xy = { 0.8172, 0.2109 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(L-5)', map = 4, xy = { 0.7477, 0.3211 } },
    },
    ["Selbina"] = {
        { type = 'home', label = 'Home Point #1', pos = '(I-8)', xy = { 0.5564, 0.5084 } },
    },
    ["South Gustaberg"] = {
        { type = 'unity', label = 'Unity Concord', pos = '(E-7)', xy = { 0.3242, 0.4176 } },
    },
    ["Southern San d'Oria"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(G-10)', xy = { 0.4290, 0.6351 } },
        { type = 'home', label = 'Home Point #2 (A)', pos = '(J-9)', xy = { 0.6328, 0.5859 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(M-5)', xy = { 0.7813, 0.3391 } },
        { type = 'home', label = 'Home Point #4',     pos = '(E-8)', xy = { 0.3047, 0.5141 } },
    },
    ["Southern San d'Oria [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-10)', xy = { 0.4290, 0.6351 } },
        { type = 'guide', label = 'Survival Guide', pos = '(K-10)', xy = { 0.6906, 0.6375 } },
    },
    ["Tahrongi Canyon"] = {
        { type = 'guide',   label = 'Survival Guide',     pos = '(G-4)', xy = { 0.4375, 0.2313 } },
        { type = 'unity',   label = 'Unity Concord',      pos = '(J-8)', xy = { 0.6406, 0.5020 } },
        { type = 'abyssea', label = 'Abyssea - Tahrongi', pos = '(H-12)', xy = { 0.4891, 0.7520 } },
        -- Inside Abyssea - Tahrongi, zone 45 -- not Tahrongi Canyon, 117.
        { type = 'conflux', label = 'Conflux #1', pos = '(H-12)', zid = 45, xy = { 0.5031, 0.7331 } },
        { type = 'conflux', label = 'Conflux #2', pos = '(H-9)',  zid = 45, xy = { 0.5094, 0.5514 } },
        { type = 'conflux', label = 'Conflux #3', pos = '(F-9)',  zid = 45, xy = { 0.3864, 0.5514 } },
        { type = 'conflux', label = 'Conflux #4', pos = '(G-7)',  zid = 45, xy = { 0.4063, 0.4195 } },
        { type = 'conflux', label = 'Conflux #5', pos = '(H-4)',  zid = 45, xy = { 0.4781, 0.2705 } },
        { type = 'conflux', label = 'Conflux #6', pos = '(H-6)',  zid = 45, xy = { 0.4748, 0.3547 } },
        { type = 'conflux', label = 'Conflux #7', pos = '(I-7)',  zid = 45, xy = { 0.5469, 0.4238 } },
        { type = 'conflux', label = 'Conflux #8', pos = '(J-5)',  zid = 45, xy = { 0.6267, 0.3151 } },
    },
    ["Tavnazian Safehold"] = {
        -- Three maps: #3 is on the first, #1 and the Survival Guide on the
        -- second, #2 on the third.
        { type = 'home',  label = 'Home Point #1',  pos = '(I-6)', map = 2, xy = { 0.5293, 0.3946 } },
        { type = 'home',  label = 'Home Point #2',  pos = '(H-8)', map = 3, xy = { 0.5219, 0.5078 } },
        { type = 'home',  label = 'Home Point #3',  pos = '(J-7)', map = 1, xy = { 0.6150, 0.4393 } },
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', map = 2, xy = { 0.5234, 0.4031 } },
    },
    ["Temple of Uggalepih"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-6)', map = 1, xy = { 0.3750, 0.3797 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-5)', map = 2, xy = { 0.5625, 0.3406 } },
    },
    ["The Boyahda Tree"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(J-12)', xy = { 0.6063, 0.7453 } },
        { type = 'unity', label = 'Unity Concord', pos = '(F-6)', xy = { 0.3750, 0.3797 } },
    },
    ["The Eldieme Necropolis"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-9)', xy = { 0.6391, 0.5777 } },
    },
    ["The Eldieme Necropolis [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(J-9)', xy = { 0.6391, 0.5777 } },
    },
    ["The Garden of Ru'Hmet"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-9)', xy = { 0.4953, 0.5406 } },
    },
    ["The Sanctuary of Zi'Tah"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.4668, 0.5902 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(K-12)', xy = { 0.6830, 0.7569 } },
    },
    ["The Shrine of Ru'Avitau"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-7)', xy = { 0.4797, 0.4359 } },
    },
    ["Toraimarai Canal"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-7)', xy = { 0.4238, 0.4672 } },
        { type = 'guide', label = 'Survival Guide', pos = '(F-5)', xy = { 0.3842, 0.3266 } },
    },
    ["Uleguerand Range"] = {
        { type = 'home',  label = 'Home Point #1', pos = '(H-7)', xy = { 0.5254, 0.4449 } },
        { type = 'home',  label = 'Home Point #2', pos = '(J-9)', xy = { 0.6480, 0.5401 } },
        { type = 'home',  label = 'Home Point #3', pos = '(K-7)', xy = { 0.6656, 0.4297 } },
        { type = 'home',  label = 'Home Point #4', pos = '(H-5)', xy = { 0.5250, 0.3359 } },
        { type = 'home',  label = 'Home Point #5', pos = '(G-9)', xy = { 0.4145, 0.5398 } },
        { type = 'unity', label = 'Unity Concord', pos = '(E-9)', xy = { 0.3366, 0.5560 } },
    },
    ["Upper Delkfutt's Tower"] = {
        { type = 'home', label = 'Home Point #1', pos = '(F-9)', xy = { 0.3984, 0.5875 } },
    },
    ["Upper Jeuno"] = {
        { type = 'home', label = 'Home Point #1 (E)', pos = '(F-5)', xy = { 0.3766, 0.3319 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(I-11)', xy = { 0.5813, 0.6625 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(G-9)', xy = { 0.4500, 0.5688 } },
    },
    ["Valkurm Dunes"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-7)', xy = { 0.4754, 0.4617 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(G-8)', xy = { 0.4465, 0.5293 } },
    },
    ["Valley of Sorrows"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(F-8)', xy = { 0.3695, 0.4813 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-8)', xy = { 0.3895, 0.4845 } },
    },
    ["Vunkerl Inlet [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(E-7)', xy = { 0.3121, 0.4348 } },
    },
    ["Wajaom Woodlands"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(C-8)', xy = { 0.1879, 0.5086 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-10)', xy = { 0.5547, 0.6105 } },
    },
    ["West Ronfaure"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-9)', xy = { 0.4326, 0.5695 } },
    },
    ["West Sarutabaruta"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-6)', xy = { 0.4948, 0.3923 } },
    },
    ["West Sarutabaruta [S]"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-5)', xy = { 0.5324, 0.2941 } },
    },
    ["Western Adoulin"] = {
        { type = 'home', label = 'Home Point #1 (A)', pos = '(E-9)', xy = { 0.3349, 0.5505 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(H-12)', xy = { 0.5167, 0.7563 } },
    },
    ["Western Altepa Desert"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(K-7)', xy = { 0.7109, 0.4488 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(I-7)', xy = { 0.5826, 0.4623 } },
    },
    ["Windurst Walls"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(F-7)', xy = { 0.3874, 0.4300 } },
        { type = 'home', label = 'Home Point #2 (M)', pos = '(C-12)', xy = { 0.1687, 0.7797 } },
        { type = 'home', label = 'Home Point #3 (A)', pos = '(I-11)', xy = { 0.5484, 0.6875 } },
    },
    ["Windurst Waters"] = windurst_waters,
    ["Windurst Waters [S]"] = {
        { type = 'home',  label = 'Home Point #1',  pos = '(G-7)', xy = { 0.4187, 0.4348 } },
        { type = 'guide', label = 'Survival Guide', pos = '(F-5)', xy = { 0.3781, 0.3031 } },
    },
    ["Windurst Woods"] = {
        { type = 'home', label = 'Home Point #1',     pos = '(H-9)', xy = { 0.5142, 0.5631 } },
        { type = 'home', label = 'Home Point #2 (E)', pos = '(K-10)', xy = { 0.6672, 0.6500 } },
        { type = 'home', label = 'Home Point #3 (M)', pos = '(F-7)', xy = { 0.3562, 0.4656 } },
        { type = 'home', label = 'Home Point #4 (A)', pos = '(J-12)', xy = { 0.6156, 0.7797 } },
        { type = 'home', label = 'Home Point #5',     pos = '(G-13)', xy = { 0.4320, 0.7891 } },
    },
    ["Xarcabard"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(H-9)', xy = { 0.5016, 0.5480 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-9)', xy = { 0.6470, 0.5722 } },
    },
    ["Xarcabard [S]"] = {
        { type = 'home', label = 'Home Point #1', pos = '(H-9)', xy = { 0.5091, 0.5680 } },
    },
    ["Yhoator Jungle"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-8)', xy = { 0.5770, 0.5160 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(J-7)', xy = { 0.5992, 0.4440 } },
    },
    ["Yorcia Weald"] = {
        { type = 'home', label = 'Home Point #1', pos = '(E-9)', xy = { 0.3359, 0.5613 } },
    },
    ["Yughott Grotto"] = {
        { type = 'home', label = 'Home Point #1', pos = '(J-6)', xy = { 0.6156, 0.3891 } },
    },
    ["Yuhtunga Jungle"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(G-11)', xy = { 0.4377, 0.6891 } },
        { type = 'unity', label = 'Unity Concord',  pos = '(F-11)', xy = { 0.3443, 0.6796 } },
    },
    ["Zeruhn Mines"] = {
        { type = 'guide', label = 'Survival Guide', pos = '(I-7)', xy = { 0.5547, 0.4320 } },
    },

    -- Out of order on purpose: markers whose granularity does not match the
    -- wiki's zones.  points.lua splits Windurst Waters in two and draws
    -- Delkfutt's Tower as one marker where the wiki has a zone per floor, so
    -- each marker is pointed at the rows a player standing there can reach.
    ["North Windurst Waters"] = windurst_waters,
    ["South Windurst Waters"] = windurst_waters,
    ["Delkfutt Tower"] = {
        { type = 'home',  label = 'Home Point #1 (Upper)',  pos = '(F-9)',  zone = "Upper Delkfutt's Tower", xy = { 0.3984, 0.5875 } },
        { type = 'guide', label = 'Survival Guide (Lower)', pos = '(H-10)', zone = "Lower Delkfutt's Tower", xy = { 0.5063, 0.6109 } },
    },
};
