# Zone map art

The zone maps in this folder are adapted from the **Remapster** project:
<https://github.com/AkadenTK/remapster_maps> (`minimaps/ffxidb/`, commit
`831bf3f` on `main`).

They are licensed under the
[Creative Commons Attribution-ShareAlike 4.0 International License](https://creativecommons.org/licenses/by-sa/4.0/)
(CC BY-SA 4.0). The adapted files here are shared under the same license. That
license covers these images only; UberMap's code stays under its own MIT license.

## Changes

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

Only the maps that hold a warp UberMap lists are included: 100 of the pack's
287. Remapster's originals are at the link above.

UberMap is not affiliated with or endorsed by Remapster.

FINAL FANTASY XI is a registered trademark of Square Enix Co., Ltd. The map
layouts these images are drawn from belong to Square Enix.
