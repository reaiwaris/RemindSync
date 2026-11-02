"""
Generate the iOS app icon and launch images from the same monochrome mark used by
the web, desktop and Android builds.

App Store rules that shape this script:
  * the 1024x1024 marketing icon must have **no alpha channel** (an icon with
    transparency is rejected at upload), so the file is written as RGB;
  * iOS applies the rounded-rectangle mask itself, so the artwork must be a full
    square without pre-rounded corners.

Run: python scripts/make-ios-icons.py
"""

import json
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "ios", "App", "App", "Assets.xcassets")
ICON_SET = os.path.join(ASSETS, "AppIcon.appiconset")

INK = (10, 10, 10)
PAPER = (255, 255, 255)


def check_mark(size, inset_ratio=0.24, colour=PAPER):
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


def app_icon(size):
    """Full-bleed square, no transparency: iOS rounds the corners."""
    icon = Image.new("RGB", (size, size), INK)
    mark = check_mark(size, inset_ratio=0.26)
    icon.paste(mark, (0, 0), mark)
    return icon


def splash(width, height):
    canvas = Image.new("RGB", (width, height), PAPER)
    size = max(96, int(min(width, height) * 0.3))
    tile = Image.new("RGB", (size, size), INK)
    mark = check_mark(size, inset_ratio=0.26)
    tile.paste(mark, (0, 0), mark)
    canvas.paste(tile, ((width - size) // 2, (height - size) // 2))
    return canvas


def main():
    os.makedirs(ICON_SET, exist_ok=True)

    # The single "universal / 1024x1024" slot Xcode 14+ expects.
    icon_path = os.path.join(ICON_SET, "AppIcon-512@2x.png")
    app_icon(1024).save(icon_path)
    print(f"AppIcon-512@2x.png (1024x1024, no alpha)")

    contents = {
        "images": [
            {
                "filename": "AppIcon-512@2x.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    }
    with open(os.path.join(ICON_SET, "Contents.json"), "w", encoding="utf-8") as handle:
        json.dump(contents, handle, indent=2)
        handle.write("\n")
    print("AppIcon.appiconset/Contents.json")

    # Launch images live in Splash.imageset; refresh whatever is referenced there.
    splash_set = os.path.join(ASSETS, "Splash.imageset")
    contents_path = os.path.join(splash_set, "Contents.json")
    if os.path.exists(contents_path):
        with open(contents_path, "r", encoding="utf-8") as handle:
            splash_contents = json.load(handle)
        for image in splash_contents.get("images", []):
            filename = image.get("filename")
            if not filename:
                continue
            target = os.path.join(splash_set, filename)
            with Image.open(target) as existing:
                width, height = existing.size
            splash(width, height).save(target)
            print(f"Splash.imageset/{filename} ({width}x{height})")


if __name__ == "__main__":
    main()
