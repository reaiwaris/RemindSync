"""Verify the generated icon set: sizes, alpha channels and corner pixels.

Run: python scripts/verify-icons.py
"""

import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CHECKS = [
    (r"ios\App\App\Assets.xcassets\AppIcon.appiconset\AppIcon-512@2x.png", "iOS app icon", (1024, 1024), False, 0.01),
    (r"ios\App\App\Assets.xcassets\Splash.imageset\splash-2732x2732.png", "iOS launch image", (2732, 2732), False, 0.002),
    (r"public\icons\icon-512.png", "PWA 512", (512, 512), True, 0.01),
    (r"public\icons\icon-192.png", "PWA 192", (192, 192), True, 0.01),
    (r"public\icons\icon-maskable-512.png", "PWA maskable", (512, 512), False, 0.01),
    (r"public\icons\badge.png", "notification badge", (96, 96), True, 0.01),
    (r"assets\icons\icon-256.png", "desktop 256", (256, 256), True, 0.01),
    (r"android\app\src\main\res\mipmap-mdpi\ic_launcher.png", "android mdpi", (48, 48), True, 0.01),
    (r"android\app\src\main\res\mipmap-xxxhdpi\ic_launcher.png", "android xxxhdpi", (192, 192), True, 0.01),
    (r"android\app\src\main\res\mipmap-xxxhdpi\ic_launcher_round.png", "android round", (192, 192), True, 0.01),
    (r"android\app\src\main\res\mipmap-xxxhdpi\ic_launcher_foreground.png", "android adaptive fg", (192, 192), True, 0.01),
    (r"android\app\src\main\res\drawable-port-xxhdpi\splash.png", "android splash", (960, 1600), False, 0.002),
]


def main() -> int:
    failures = 0
    for relative, label, expected_size, expect_alpha, min_white in CHECKS:
        path = os.path.join(ROOT, relative)
        if not os.path.exists(path):
            print(f"MISSING  {label:<20} {relative}")
            failures += 1
            continue
        image = Image.open(path)
        has_alpha = image.mode in ("RGBA", "LA") or "transparency" in image.info
        rgba = image.convert("RGBA")
        corner = rgba.getpixel((1, 1))
        # The mark is a check that does not pass through the exact centre, so the
        # meaningful test is "how much of the canvas is white", not one pixel.
        white = sum(
            1
            for pixel in rgba.getdata()
            if pixel[0] > 230 and pixel[1] > 230 and pixel[2] > 230 and pixel[3] > 230
        )
        white_ratio = white / (rgba.width * rgba.height)
        problems = []
        if image.size != expected_size:
            problems.append(f"size {image.size} != {expected_size}")
        if has_alpha != expect_alpha:
            problems.append(f"alpha {has_alpha} != {expect_alpha}")
        # Every variant contains the white check. Splash screens are mostly
        # background, so their floor is lower.
        if white_ratio < min_white:
            problems.append(f"no white mark (ratio {white_ratio:.3f} < {min_white})")
        # Rounded/masked variants must be transparent in the corner; full-bleed
        # ones must be opaque there.
        if expect_alpha and corner[3] > 16:
            problems.append(f"corner should be transparent, got {corner}")
        if not expect_alpha and corner[3] < 250:
            problems.append(f"corner should be opaque, got {corner}")
        status = "ok" if not problems else "FAIL"
        if problems:
            failures += 1
        print(
            f"{status:<8} {label:<20} {str(image.size):<12} alpha={str(has_alpha):<5} "
            f"corner={corner} white={white_ratio * 100:.1f}% {'; '.join(problems)}"
        )

    print()
    print(f"{len(CHECKS) - failures}/{len(CHECKS)} checks passed")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
