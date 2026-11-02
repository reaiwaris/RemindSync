import pathlib, sys
root = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib")
pairs = [
    ("const Color(0xFFEDEDED)", "AppColors.sheet"),
    ("Color(0xFFEDEDED)", "AppColors.sheet"),
    ("const Color(0xFFEFEFEF)", "AppColors.divider"),
    ("const Color(0xFFBFBFBF)", "AppColors.inkTertiary"),
    ("const Color(0xFFDDDDDD)", "AppColors.surfaceBorder"),
    ("const Color(0xFF4A4A4A)", "AppColors.ink"),
    ("const Color(0xFF2E2E2E)", "AppColors.ink"),
    ("const Color(0xFF3A3A3A)", "AppColors.ink"),
    ("const Color(0xFFF5F5F5)", "AppColors.page"),
    ("Color(0xFFDDDDDD)", "AppColors.surfaceBorder"),
    ("Color(0xFF4A4A4A)", "AppColors.ink"),
    ("const Color _sheetColor = AppColors.sheet;", "Color get _sheetColor => AppColors.sheet;"),
    ("const Color _dangerRed = Color(0xFFE5484D);", "Color get _dangerRed => AppColors.priorityHigh;"),
]
changed = 0
for path in root.rglob("*.dart"):
    if path.name == "theme.dart":
        continue
    text = path.read_text(encoding="utf-8")
    original = text
    for old, new in pairs:
        text = text.replace(old, new)
    if text != original:
        path.write_text(text, encoding="utf-8", newline="\n")
        changed += 1
print("rewrote", changed)
for path in root.rglob("*.dart"):
    if path.name == "theme.dart":
        continue
    for i, line in enumerate(path.read_text(encoding="utf-8").split("\n")):
        if "0xFF" in line and "0x01000193" not in line:
            print(f"left {path.name}:{i+1}: {line.strip()}")
