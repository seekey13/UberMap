"""
UberMap - tell a native 2048 upscale from a smaller picture enlarged to 2048.

    tools/upscale/.venv/Scripts/python -I tools/upscale/native.py FILE... [--json]

An image generated at 1024 and enlarged to 2048 has almost no detail above
0.25 cycles per pixel: that half of the spectrum is what the enlarging could
not invent.  high_band_db() is the luminance power in 0.30-0.45 cycles/px
against 0.15-0.22, in dB.  On 2026-12-18 it measured:

    native 2048 (redo.py, grok-imagine-image-2.0 at resolution 2k)   -8.8 to -11.6
    Grok Bot results (1024 JPEG, Lanczos to 2048)                    -21.2 to -25.8
    the first Grok upscales in G:/test/ai_2048                       -21.1 to -26.1

so NATIVE_DB = -16 sits in a gap of about 10 dB.  The test reads the pixels,
so it holds whatever a generator or its log claims.  A picture larger than
2048 shrunk to 2048 still measures native.

Needs Pillow and NumPy.
"""

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

NATIVE_DB = -16.0


def high_band_db(image):
    """Power in 0.30-0.45 cycles/px over power in 0.15-0.22, in dB.
    image: a path or a PIL image, any size."""
    im = image if isinstance(image, Image.Image) else Image.open(image)
    a = np.asarray(im.convert('L'), dtype=np.float32)
    a = a - a.mean()
    h, w = a.shape
    a *= np.hanning(h).astype(np.float32)[:, None] * np.hanning(w).astype(np.float32)[None, :]
    p = np.abs(np.fft.rfft2(a)) ** 2
    fy = np.fft.fftfreq(h).astype(np.float32)[:, None]
    fx = np.fft.rfftfreq(w).astype(np.float32)[None, :]
    r = np.sqrt(fx * fx + fy * fy)

    def band(lo, hi):
        return float(p[(r >= lo) & (r < hi)].mean())

    mid = band(0.15, 0.22)
    if mid <= 0:
        return float('-inf')                    # a flat image: nothing to judge
    return round(float(10 * np.log10(max(band(0.30, 0.45), 1e-30) / mid)), 2)


def is_native(db):
    return bool(db is not None and db >= NATIVE_DB)


def main():
    ap = argparse.ArgumentParser(description='Native 2048, or enlarged from smaller?')
    ap.add_argument('files', nargs='+')
    ap.add_argument('--json', action='store_true', help='one JSON line per file')
    a = ap.parse_args()
    bad = 0
    for f in a.files:
        db = high_band_db(f)
        with Image.open(f) as im:
            size = f'{im.size[0]}x{im.size[1]}'
        ok = is_native(db)
        bad += not ok
        if a.json:
            print(json.dumps({'file': f, 'size': size, 'high_band_db': db, 'native': ok}))
        else:
            print(f"{'native ' if ok else 'ENLARGED'} {db:7.2f} dB  {size}  {Path(f).name}")
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
