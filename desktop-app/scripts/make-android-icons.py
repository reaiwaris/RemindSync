"""
Generate the Android launcher icon set and splash from the app's own monochrome
mark, so the installed app does not ship with Capacitor's default logo.

Run: python scripts/make-android-icons.py
"""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")

INK = (10, 10, 10, 255)
PAPER = (255, 255, 255, 255)

# density -> launcher icon size (px)
DENSITIES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}


def check_mark(size, inset_ratio=0.24, colour=PAPER):
    """The app mark: a bold check, drawn on a transparent layer."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    inset = size * inset_ratio
    span = size - inset * 2
    points = [
        (inset + span * 0.04, inset + span * 0.52),
        (inset + span * 0.36, inset + span * 0.84),
        (inset + span * 0.98, inset + span * 0.14),
    ]
    width = max(2, int(size * 0.13))
    draw.line(points, fill=colour, width=width, joint="curve")
    radius = width / 2
    for x, y in points:
        draw.ellipse([x - radius, y - radius, x + radius, y + radius], fill=colour)
    return layer


def rounded_square(size, corner_ratio=0.22):
    tile = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(tile)
    draw.rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * corner_ratio), fill=INK)
    tile.alpha_composite(check_mark(size))
    return tile


def circle(size):
    tile = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(tile)
    draw.ellipse([0, 0, size - 1, size - 1], fill=INK)
    tile.alpha_composite(check_mark(size, inset_ratio=0.28))
    return tile


def foreground(size):
    """Adaptive icon foreground: mark within the safe zone, transparent around."""
    return check_mark(size, inset_ratio=0.34)


def main():
    for density, size in DENSITIES.items():
        out = os.path.join(RES, f"mipmap-{density}")
        os.makedirs(out, exist_ok=True)
        rounded_square(size).save(os.path.join(out, "ic_launcher.png"))
        circle(size).save(os.path.join(out, "ic_launcher_round.png"))
        foreground(size).save(os.path.join(out, "ic_launcher_foreground.png"))
        print(f"mipmap-{density}: {size}px")

    # Adaptive icon background stays flat ink.
    values = os.path.join(RES, "values")
    os.makedirs(values, exist_ok=True)
    with open(os.path.join(values, "ic_launcher_background.xml"), "w", encoding="utf-8") as handle:
        handle.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<resources>\n"
            '    <color name="ic_launcher_background">#0A0A0A</color>\n'
            "</resources>\n"
        )
    print("values/ic_launcher_background.xml")

    # Splash screens: flat paper background with the mark, matching the app theme.
    for folder in sorted(os.listdir(RES)):
        if not folder.startswith("drawable"):
            continue
        target = os.path.join(RES, folder, "splash.png")
        if not os.path.exists(target):
            continue
        with Image.open(target) as existing:
            width, height = existing.size
        canvas = Image.new("RGBA", (width, height), PAPER)
        mark_size = max(96, int(min(width, height) * 0.28))
        mark = rounded_square(mark_size, corner_ratio=0.26)
        canvas.alpha_composite(mark, ((width - mark_size) // 2, (height - mark_size) // 2))
        canvas.save(target)
        print(f"{folder}/splash.png replaced ({width}x{height})")


if __name__ == "__main__":
    main()
