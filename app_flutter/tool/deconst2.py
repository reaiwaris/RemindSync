import pathlib
root = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib")
pairs = [
    ("      style: const TextStyle(\n        fontSize: 15,\n        fontWeight: FontWeight.w600,\n        color: AppColors.ink,\n      ),",
     "      style: TextStyle(\n        fontSize: 15,\n        fontWeight: FontWeight.w600,\n        color: AppColors.ink,\n      ),"),
    ("              decoration: const BoxDecoration(\n                border: Border(top: BorderSide(color: AppColors.surfaceBorder)),\n              ),",
     "              decoration: BoxDecoration(\n                border: Border(top: BorderSide(color: AppColors.surfaceBorder)),\n              ),"),
    ("        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink),",
     "        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink),"),
    ("const Divider(height: 1, thickness: 1, color: Color(0xFFEFEFEF)),",
     "Divider(height: 1, thickness: 1, color: AppColors.divider),"),
]
changed = 0
for path in root.rglob("*.dart"):
    text = path.read_text(encoding="utf-8")
    original = text
    for old, new in pairs:
        text = text.replace(old, new)
    if text != original:
        path.write_text(text, encoding="utf-8", newline="\n")
        changed += 1
print("rewrote", changed)
