"""
Build assets/icons/app.ico from the rendered PNGs.

A Windows executable carries its icon inside its PE resources, and an .ico holds
several sizes so Explorer, the taskbar and Alt-Tab each pick the right one:

    16  taskbar / small list views
    24  some DPI scalings
    32  desktop shortcuts
    48  medium icons
    64  large icons in dialogs
    128 / 256  extra-large and the Start menu

Pillow writes multi-size ICO files directly; `sizes` on save() would resample a
single image, so the frames are supplied explicitly to keep each size crisp.

Run: python scripts/make-ico.py
"""

import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "icons", "app.ico")
SIZES = [16, 24, 32, 48, 64, 128, 256]


def main() -> int:
    # The 256px rounded icon is the master: it is already rendered by
    # scripts/make-icons.mjs, so the ICO stays in step with every other platform.
    master = Image.open(os.path.join(ROOT, "assets", "icons", "icon-256.png")).convert("RGBA")

    # Pillow derives every frame from this one image via `sizes`; `append_images`
    # is only honoured for formats like GIF, and silently yields a single frame.
    master.save(OUT, format="ICO", sizes=[(size, size) for size in SIZES])

    print(f"wrote {OUT}")
    print(f"sizes: {', '.join(str(size) for size in SIZES)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
