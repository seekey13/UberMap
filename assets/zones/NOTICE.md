# Zone map art

This folder holds two kinds of zone map: Remapster's, and the game's own maps
for the zones Remapster has none of.

## Remapster

Most of the zone maps in this folder are adapted from the **Remapster** project:
<https://github.com/AkadenTK/remapster_maps> (`minimaps/ffxidb/`, commit
`831bf3f` on `main`).

They are licensed under the
[Creative Commons Attribution-ShareAlike 4.0 International License](https://creativecommons.org/licenses/by-sa/4.0/)
(CC BY-SA 4.0). The adapted files here are shared under the same license. That
license covers these images only; UberMap's code stays under its own MIT license.

### Changes

Each file keeps Remapster's `<zone id>_<map>.png` name and its 2048×2048 size.
UberMap made two changes, to keep the addon a reasonable download:

- **Reduced to 256 colours.** Each image was converted to a 256-colour palette
  with transparency (Pillow's fast octree quantizer, with Floyd–Steinberg
  dithering). This is lossy: up close, smooth paper shading turns a little
  blotchy, and some subtle tints shift slightly.
- **Recompressed** losslessly with oxipng. Re-encoding dropped the files'
  metadata (Adobe XMP, timestamps, gamma and chromaticity).

UberMap's **Full Size Zone Maps** switch can also draw them at half size, but
that scaling happens in memory as each texture loads. The files on disk stay as
described above.

Only the maps that hold a warp UberMap lists are included: 106 of the pack's
287. Remapster's originals are at the link above.

UberMap is not affiliated with or endorsed by Remapster.

## The game's own maps

These 47 files are not Remapster's and are **not** under CC BY-SA. Each one is
the in-game map of FINAL FANTASY XI, read out of the game's own data files by
`tools/gamemaps.lua` and written as a 512×512 PNG. They are named
`<zone id>_<map>.png` with the game's own map numbers.

- **Alpha.** The game stores alpha at half scale, so it is doubled. The game's
  compressed (DXT3) maps alternate two alpha values that both mean opaque, so
  those come out fully opaque.
- **Six are the game's pixels exactly:** `166_0`, `169_1`, `190_1`, `193_1`,
  `204_1` and `204_15`. The game keeps these as 256-colour pictures already.
- **The other 41 were reduced to 256 colours** the same way as the Remapster
  art: Pillow's fast octree quantizer, with Floyd–Steinberg dithering. They
  were then saved with Pillow's own PNG optimizer, not oxipng. That took them
  from 10.3 MB to 3.4 MB. `tools/gamemaps.lua` writes them lossless, so drawing
  one again gives the larger file until it is reduced again.

`2_1`, `11_0`, `12_0`, `27_1`, `28_1`, `34_1`, `35_1`, `62_1`, `82_0`, `83_0`,
`88_0`, `89_0`, `90_0`, `94_1`, `95_0`, `96_1`, `97_0`, `98_0`, `113_0`,
`114_0`, `122_0`, `125_0`, `128_0`, `136_0`, `137_0`, `138_1`, `154_0`,
`155_4`, `160_2`, `160_6`, `164_1`, `166_0`, `169_1`, `171_1`, `178_15`,
`190_1`, `193_1`, `204_1`, `204_15`, `205_3`, `205_4`, `205_18`, `208_1`,
`208_4`, `213_0`, `247_0`, `250_0`

<!-- ai-upscales:start -->
## AI upscales

These 5 files are neither Remapster's nor the game's maps as the game ships
them. Each is an AI upscale of the game's own map, drawn with Grok (xAI) image
generation, enlarged to 2048×2048 with Lanczos where Grok drew it smaller, and
approved by eye against the original, then reduced to 256 colours and
recompressed with oxipng the same way as the Remapster art. They are **not**
under CC BY-SA. Where a file of the same name is listed above, the upscale has
replaced it: 0 replace Remapster's art, 0 replace the game's 512 px maps, and
5 are maps UberMap does not draw yet.

`46_0`, `220_0`, `221_0`, `227_0`, `228_0`
<!-- ai-upscales:end -->

These images are Square Enix's.

FINAL FANTASY XI is a registered trademark of Square Enix Co., Ltd. The map
layouts all of these images are drawn from belong to Square Enix.
