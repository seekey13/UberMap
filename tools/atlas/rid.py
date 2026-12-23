"""UberMap atlas - a zone's zone lines, read from the game's own files.

The server's zonelines.sql says only where a zone line sets the player down.
Where the line itself is, the box the player walks into, is the client's:
it sits in the zone's model DAT (the file tools/vector/mesh.py reads the
collision from) as a chunk of kind 0x36 whose body starts "RID".  After a
0x50-byte head the chunk is a list of 0x40-byte entries:

    +0x00  float x, y, z     the box's centre, in the server's coordinates
                             (y is height and grows downward, as in the SQL)
    +0x0C  float rx, ry, rz  its turn, radians (only ry is ever used)
    +0x18  float sx, sy, sz  its size, yalms: sx across, sy tall, sz deep
    +0x24  char[4] name      the line's id: zonelines.zoneline is these four
                             bytes read as a little-endian uint32
    +0x28  char[4] link      for a line, the name of the entry in the zone it
                             leads to where the player lands (blank if none)
    +0x2C  char[4] kind      'j' on every entry seen
    +0x30  uint32  flag      0 a line, 1 a landing spot

A landing spot's ry is the way the player faces on arrival.  Entries are
paired in the file, a line then the landing spot of the line that leads back
through it, but nothing here relies on that.
"""

import struct

ENTRY = 0x40
HEAD = 0x50


def fourcc(n):
    """zonelines.zoneline as the four characters the DAT names it by."""
    return struct.pack('<I', n).decode('latin1')


def zoneline_id(name):
    return struct.unpack('<I', name.encode('latin1'))[0]


def parse_chunk(b):
    """The entries of one RID chunk body (from its 16-byte chunk head on)."""
    if b[0x10:0x14] != b'RID\x00':
        return []
    out = []
    for p in range(HEAD, len(b) - ENTRY + 1, ENTRY):
        x, y, z, rx, ry, rz, sx, sy, sz = struct.unpack_from('<9f', b, p)
        name = b[p + 0x24:p + 0x28].decode('latin1')
        link = b[p + 0x28:p + 0x2C].rstrip(b'\x00').decode('latin1')
        kind = b[p + 0x2C:p + 0x30].rstrip(b'\x00').decode('latin1')
        flag = struct.unpack_from('<I', b, p + 0x30)[0]
        if not name.strip('\x00'):
            continue
        out.append(dict(name=name, link=link, kind=kind, flag=flag,
                        pos=(x, y, z), rot=(rx, ry, rz), size=(sx, sy, sz)))
    return out


def zone_rid(zone, files):
    """Every RID entry of a zone's model DAT, or [] when it has none."""
    import mesh
    rel = files.rel(mesh.zone_file(zone))
    if rel is None:
        return []
    data = files.read(rel)
    if data is None:
        return []
    out = []
    for off, kind, size in mesh.chunks(data):
        if kind == 0x36:
            out += parse_chunk(data[off:off + size])
    return out
