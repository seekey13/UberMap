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

These 153 files are neither Remapster's nor the game's maps as the game ships
them. Each is an AI upscale of the game's own map, drawn with Grok (xAI) image
generation, enlarged to 2048×2048 with Lanczos where Grok drew it smaller, and
approved by eye against the original, then given a see-through torn edge where
the game's map is black, reduced to 256 colours and recompressed with oxipng
the same way as the Remapster art. They are **not** under CC BY-SA. Where a
file of the same name is listed above, the upscale has replaced it: 106
replace Remapster's art, 47 replace the game's 512 px maps, and 0 are maps
UberMap does not draw yet.

`2_1`, `4_1`, `5_0`, `7_0`, `11_0`, `12_0`, `15_0`, `24_0`, `25_0`, `26_1`,
`26_2`, `26_3`, `27_1`, `28_1`, `29_0`, `30_0`, `33_0`, `34_1`, `35_1`,
`45_0`, `50_0`, `51_0`, `52_2`, `53_0`, `54_1`, `54_10`, `61_0`, `62_1`,
`65_1`, `68_2`, `72_5`, `79_1`, `79_2`, `79_4`, `80_0`, `81_0`, `82_0`,
`83_0`, `84_0`, `87_0`, `88_0`, `89_0`, `90_0`, `91_0`, `94_1`, `95_0`,
`96_1`, `97_0`, `98_0`, `100_0`, `101_0`, `102_0`, `103_0`, `104_0`, `105_0`,
`106_0`, `107_0`, `108_0`, `109_0`, `110_0`, `111_0`, `112_0`, `113_0`,
`114_0`, `115_0`, `116_0`, `117_0`, `118_0`, `119_0`, `120_0`, `121_0`,
`122_0`, `123_0`, `124_0`, `125_0`, `126_0`, `127_0`, `128_0`, `130_0`,
`132_0`, `136_0`, `137_0`, `138_1`, `141_0`, `142_2`, `143_3`, `145_1`,
`147_1`, `149_0`, `151_1`, `153_2`, `154_0`, `155_4`, `159_1`, `159_2`,
`160_2`, `160_6`, `161_1`, `162_4`, `164_1`, `166_0`, `167_16`, `169_1`,
`171_1`, `172_0`, `173_2`, `174_1`, `174_2`, `175_1`, `176_1`, `176_4`,
`178_15`, `190_1`, `191_0`, `192_1`, `193_1`, `195_15`, `196_1`, `197_15`,
`198_15`, `200_1`, `200_16`, `204_1`, `204_15`, `205_3`, `205_4`, `205_18`,
`208_1`, `208_4`, `212_1`, `212_2`, `213_0`, `230_0`, `231_0`, `232_0`,
`234_0`, `235_0`, `236_0`, `237_0`, `238_1`, `238_2`, `239_0`, `240_0`,
`241_0`, `243_0`, `244_0`, `245_0`, `246_0`, `247_0`, `248_0`, `249_0`,
`250_0`, `252_0`
<!-- ai-upscales:end -->

These images are Square Enix's.

FINAL FANTASY XI is a registered trademark of Square Enix Co., Ltd. The map
layouts all of these images are drawn from belong to Square Enix.
