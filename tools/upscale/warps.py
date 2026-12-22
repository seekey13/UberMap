"""
UberMap - which maps the upscale tools cover: the sheets UberMap draws.

lib/zonemaps.lua lists the zone maps' sheets (those a warp lands on or a
vendor stands on), and lib/routes.lua gives each travel route's chart, the
map of the zone its passengers ride in (zone = 223: sheet 223_0).  The upscale
tools work on these alone unless given --every-map.  This reads both files in
Python (no luajit needed) and answers:

  sheet_keys()    the <zone>_<map> keys of every sheet, in zone order
  game_keys()     the game maps those sheets are drawn from (G:/test/<key>.png)
  pictures(kept)  the distinct pictures among them (dupes.py's kept keys)
  sheet_for(k)    the sheet file a game map's upscale installs to (for a
                  sheet drawn from several, only the one PICKED for it)
  shared_sheet(k) the sheet a game map is only one of the maps of
"""

import functools
import re
from pathlib import Path

ZONEMAPS = Path(__file__).resolve().parents[2] / 'lib' / 'zonemaps.lua'

# Three sheets carry Remapster's name, not the game's, so there is no G:/test
# original of that name.  Dangruf Wadi's sheet (191_0) is the game's 191_1.
# Each Riverne site's one sheet (29_0, 30_0) is drawn from two game maps on one
# grid.  PICKED names the one that replaces it, the user's call (2026-12-19).
GAME_MAPS = {'191_0': ['191_1'], '29_0': ['29_1', '29_2'], '30_0': ['30_1', '30_2']}
PICKED = {'29_0': '29_1', '30_0': '30_1'}

_ENTRY = re.compile(r'\["[^"]*"\]\s*=\s*\{\s*id\s*=\s*(\d+)')
_ZONE = re.compile(r'\bzone\s*=\s*(\d+)')
_MAP = re.compile(r'\bmap\s*=\s*(\d+)')
# A route's zone, or the first of its zones: a ship that is a zone each way
# names both, { going, coming }, and its chart is the first one's map.
_ROUTE_ZONE = re.compile(r'\bzone\s*=\s*\{?\s*(\d+)')


def key_order(k):
    return tuple(int(v) for v in k.split('_'))


def strip_comments(text):
    text = re.sub(r'--\[\[.*?\]\]', '', text, flags=re.S)
    return re.sub(r'--[^\n]*', '', text)


def _block(text, start):
    """text from the brace at start to its match, inclusive."""
    depth = 0
    for i in range(start, len(text)):
        if text[i] == '{':
            depth += 1
        elif text[i] == '}':
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    raise ValueError('unbalanced braces in zonemaps')


@functools.lru_cache(maxsize=None)
def _sheet_keys(path):
    text = strip_comments(Path(path).read_text(encoding='utf-8'))
    keys = set()
    ents = list(_ENTRY.finditer(text))
    for i, m in enumerate(ents):
        end = ents[i + 1].start() if i + 1 < len(ents) else len(text)
        body = text[m.end():end]
        s = re.search(r'\bsheets\s*=\s*\{', body)
        if not s:
            continue
        sheets = _block(body, s.end() - 1)
        pos = 1
        while True:
            j = sheets.find('{', pos)
            if j < 0:
                break
            sh = _block(sheets, j)
            pos = j + len(sh)
            mp = _MAP.search(sh)
            if mp:
                zn = _ZONE.search(sh)
                keys.add(f'{zn.group(1) if zn else m.group(1)}_{mp.group(1)}')
    return tuple(sorted(keys, key=key_order))


@functools.lru_cache(maxsize=None)
def _route_keys(path):
    """The charts of routes.lua's routes that name a zone: map 0 of it, or
    the route's own 'map'; for a route naming two zones, the first one's.
    Nothing for a missing file."""
    p = Path(path)
    if not p.exists():
        return ()
    text = strip_comments(p.read_text(encoding='utf-8'))
    ret = re.search(r'\breturn\s*\{', text)
    if not ret:
        return ()
    body = _block(text, ret.end() - 1)
    keys = set()
    pos = 1
    while True:
        j = body.find('{', pos)
        if j < 0:
            break
        route = _block(body, j)
        pos = j + len(route)
        zn = _ROUTE_ZONE.search(route)
        if zn:
            mp = _MAP.search(route)
            keys.add(f'{zn.group(1)}_{mp.group(1) if mp else 0}')
    return tuple(sorted(keys, key=key_order))


def sheet_keys(path=ZONEMAPS):
    """Sorted <zone>_<map> keys of every sheet in zonemaps.lua, and of every
    route chart in the routes.lua beside it."""
    keys = set(_sheet_keys(str(path)))
    keys.update(_route_keys(str(Path(path).parent / 'routes.lua')))
    return sorted(keys, key=key_order)


def game_keys(path=ZONEMAPS):
    """The game map keys behind the sheets (a Remapster-named sheet swapped
    for the game maps it is drawn from)."""
    out = set()
    for k in sheet_keys(path):
        out.update(GAME_MAPS.get(k, [k]))
    return out


def pictures(to_keep, path=ZONEMAPS):
    """The distinct pictures: each game key folded to its kept key."""
    return {to_keep.get(k, k) for k in game_keys(path)}


def sheet_for(game_key, path=ZONEMAPS, picked=None):
    """The sheet file key an upscale of this game map installs to, or None.
    A sheet drawn from several game maps takes the one picked for it (PICKED)."""
    picked = PICKED if picked is None else picked
    sheets = set(sheet_keys(path))
    if game_key in sheets:
        return game_key
    for sheet, maps in GAME_MAPS.items():
        if sheet in sheets and (maps == [game_key] or picked.get(sheet) == game_key):
            return sheet
    return None


def shared_sheet(game_key, path=ZONEMAPS):
    """The sheet drawn from this game map and others, or None."""
    sheets = set(sheet_keys(path))
    for sheet, maps in GAME_MAPS.items():
        if sheet in sheets and game_key in maps and len(maps) > 1:
            return sheet
    return None
