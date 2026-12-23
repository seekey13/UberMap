"""UberMap atlas - the game and server data it reads.

The map table out of FFXiMain.dll (the same rows tools/place.lua reads), the
server's zone_settings.sql (each zone's name and type), zonelines.sql (every
zone line: the zone it leaves, the zone it enters and the spot it sets the
player down there), the server's own list of which region each zone is in
(src/map/utils/zoneutils.cpp GetCurrentRegion, named through
scripts/enum/zone.lua), where its ships dock (sql/transport.sql) and where
its Cavernous Maws lead (scripts/globals/maws.lua).
"""

import os
import re
import struct

# zone_settings.zonetype bits (src/map/zone.h ZONE_TYPE).
CITY, OUTDOORS, DUNGEON = 0x1, 0x2, 0x4


def map_table(data):
    """{ zone: { floor: row } } from FFXiMain.dll's bytes.  A row is a dict
    with zone, floor, place, scale, ox, oy; a spot x, z of the zone lands on
    the map's 512 units at mx = x*k - ox, my = -z*k - oy, k = scale/5."""
    at = None
    start = 0
    while True:
        i = data.find(b'\x64\x00\x00', start)
        if i < 0:
            break
        if (struct.unpack_from('<h', data, i + 14)[0] == 101 and data[i + 16] == 0
                and struct.unpack_from('<h', data, i + 28)[0] == 102 and data[i + 30] == 0
                and struct.unpack_from('<b', data, i + 5)[0] != 0):
            at = i
            break
        start = i + 1
    if at is None:
        raise ValueError('no map table in FFXiMain.dll')
    zones = {}
    for n in range(4000):
        p = at + n * 14
        if p + 14 > len(data):
            break
        zone, floor, place, flags, scale = struct.unpack_from('<hbBBb', data, p)
        if scale == 0:
            break
        ox, oy = struct.unpack_from('<hh', data, p + 10)
        z = zones.setdefault(zone, {})
        if floor not in z:
            z[floor] = dict(zone=zone, floor=floor, place=place, scale=abs(scale), ox=ox, oy=oy)
    return zones


def to_map(row, x, z):
    """A spot of the zone on its map, in the map's 512 units."""
    k = row['scale'] / 5.0
    return x * k - row['ox'], -z * k - row['oy']


def zone_settings(text):
    """{ zone: (type, name) }."""
    out = {}
    for m in re.finditer(r"INSERT INTO `zone_settings` VALUES \((\d+),(\d+),'[^']*',\d+,'([^']*)'", text):
        out[int(m[1])] = (int(m[2]), m[3])
    return out


def zonelines(text):
    """[ (id, from, to, x, z) ]: x, z the spot on the map plane of 'to' where
    the line sets the player down (the file's order is x, height, z)."""
    out = []
    pat = r"INSERT INTO `zonelines` VALUES \((\d+),(\d+),(\d+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+),\d+\)"
    for m in re.finditer(pat, text):
        out.append((int(m[1]), int(m[2]), int(m[3]), float(m[4]), float(m[6])))
    return out


def kind(zonetype):
    """'city', 'field', 'dungeon' or 'arena' (a battlefield, type 0)."""
    if zonetype & CITY:
        return 'city'
    if zonetype & OUTDOORS:
        return 'field'
    if zonetype & DUNGEON:
        return 'dungeon'
    return 'arena'


def zone_ids(server):
    """{ the server's name for a zone in its scripts: its id }."""
    with open(os.path.join(server, 'scripts', 'enum', 'zone.lua'), encoding='utf8') as fh:
        return {m[1]: int(m[2]) for m in re.finditer(r'^\s*([A-Z0-9_]+)\s*=\s*(\d+)\s*,', fh.read(), re.M)}


def docks(server):
    """{ route: (zone, x, height, z) } where each of transport.sql's ships
    and airships docks; its zone is that of the door it opens (an entity's
    id holds its zone above the low 12 bits)."""
    with open(os.path.join(server, 'sql', 'transport.sql'), encoding='utf8') as fh:
        pat = r"VALUES \(\d+,'([^']+)',\d+,(\d+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+),"
        return {m[1]: ((int(m[2]) >> 12) & 0xFFF, float(m[3]), float(m[4]), float(m[5]))
                for m in re.finditer(pat, fh.read()) if int(m[2])}


def maws(server):
    """{ zone: (x, height, z, to) } where the Cavernous Maw of each zone sets
    the player down in 'to'."""
    ids = zone_ids(server)
    with open(os.path.join(server, 'scripts', 'globals', 'maws.lua'), encoding='utf8') as fh:
        pat = (r'\[xi\.zone\.(\w+)\]\s*=\s*\{[^\n]*?dest = \{\s*(-?[\d.]+),\s*(-?[\d.]+),\s*(-?[\d.]+),'
               r'\s*\d+,\s*(\d+)\s*\}')
        return {ids[m[1]]: (float(m[2]), float(m[3]), float(m[4]), int(m[5]))
                for m in re.finditer(pat, fh.read()) if m[1] in ids}


def region_order(server):
    """The server's regions in the order its REGION_TYPE lists them."""
    out = []
    for path in ('zone.h', os.path.join('enums', 'region_type.h'), 'region.h'):
        full = os.path.join(server, 'src', 'map', path)
        if os.path.exists(full):
            with open(full, encoding='utf8') as fh:
                m = re.search(r'enum(?: class)? REGION_TYPE[^{]*\{(.*?)\}', fh.read(), re.S)
            if m:
                out = re.findall(r'^\s*([A-Z0-9_]+)\s*(?:=|,)', m[1], re.M)
                break
    return out


def regions(server):
    """{ zone: region } with the region as the server's REGION_TYPE name
    (GUSTABERG, MOVALPOLOS ...).  A zone the server lists twice keeps the
    first, as its switch does."""
    ids = zone_ids(server)
    with open(os.path.join(server, 'src', 'map', 'utils', 'zoneutils.cpp'), encoding='utf8') as fh:
        src = fh.read()
    at = src.index('GetCurrentRegion(const uint16')
    body = src[at:src.index('\n}\n', at)]
    out, pending = {}, []
    for m in re.finditer(r'case ZONE_([A-Z0-9_]+):|return REGION_TYPE::([A-Z0-9_]+);', body):
        if m[1]:
            pending.append(m[1])
            continue
        for n in pending:
            if n in ids:
                out.setdefault(ids[n], m[2])
        pending = []
    return out
