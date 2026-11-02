"""Make the remaining hard-coded whites follow the theme.

`Colors.white` was doing three different jobs: the page background, the fill of a
raised surface (pill, field, sheet), and the foreground on top of a filled dark
control. In dark mode those must resolve to three different colours, so each role is
handled separately rather than replaced blindly.

The voice input button is skipped: its whites sit on a fixed red circle, which does
not change with the theme.
"""
import pathlib
import sys

ROOT = pathlib.Path(sys.argv[1])
SKIP = {"voice_input_button.dart"}

# Longer, more specific patterns first: they pin the role of the colour.
RULES = [
    ("backgroundColor: Colors.white", "backgroundColor: AppColors.page"),
    ("option == value ? Colors.white", "option == value ? AppColors.page"),
    ("filled ? AppColors.ink : Colors.white", "filled ? AppColors.ink : AppColors.page"),
    ("_allDay ? Colors.white", "_allDay ? AppColors.page"),
    ("active ? Colors.white", "active ? AppColors.surfaceRaised"),
    ("? Colors.white", "? AppColors.page"),
    ("color: Colors.white,", "color: AppColors.surfaceRaised,"),
]


def main() -> int:
    touched = 0
    for path in ROOT.rglob("lib/**/*.dart"):
        if path.name in SKIP:
            continue
        text = path.read_text(encoding="utf-8")
        if "Colors.white" not in text:
            continue
        original = text
        for old, new in RULES:
            text = text.replace(old, new)
        if text != original:
            # Anything left is a role that needs a human decision; report it rather
            # than guessing.
            path.write_text(text, encoding="utf-8", newline="\n")
            touched += 1
        leftover = [f"{path.name}:{i+1}: {line.strip()}"
                    for i, line in enumerate(text.split("\n")) if "Colors.white" in line]
        for item in leftover:
            print("left:", item)
    print(f"rewrote {touched} files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
