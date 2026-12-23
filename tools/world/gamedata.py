"""UberMap world patchwork - the game and server data it reads.

The map table out of FFXiMain.dll (the same rows tools/place.lua reads), the
server's zone_settings.sql (each zone's name and type) and zonelines.sql
(every zone line: the zone it leaves, the zone it enters and the spot it sets
the player down there).
"""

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
