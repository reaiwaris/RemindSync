"""Move the icon section after the Apple section in 使用说明.md.

The icon chapter was inserted before the Apple chapter, so the numbering read
1.5, 1.4, 1.6. Section order should follow the numbers.

Run: python scripts/fix-doc-order.py
"""

import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATH = os.path.join(ROOT, "使用说明.md")


def main() -> int:
    with open(PATH, "r", encoding="utf-8") as handle:
        text = handle.read()

    # Pull out the icon section: it ends where the *next* 1.x heading starts
    # (which is the Apple section, since the icon chapter was inserted too early).
    pattern = re.compile(r"### 1\.5 应用图标\n.*?(?=### 1\.\d )", re.DOTALL)
    match = pattern.search(text)
    if not match:
        print("icon section not found in the expected position")
        return 1

    section = match.group(0).rstrip() + "\n\n"
    text = text[: match.start()] + text[match.end() :]

    # Re-insert it after the Apple section (which ends where 1.6 begins).
    anchor = "### 1.6 为什么要本地中继"
    if anchor not in text:
        print("anchor not found")
        return 1
    text = text.replace(anchor, section + anchor, 1)

    with open(PATH, "w", encoding="utf-8") as handle:
        handle.write(text)

    order = re.findall(r"^### (1\.\d) (.+)$", text, re.MULTILINE)
    for number, title in order:
        print(f"{number} {title}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
