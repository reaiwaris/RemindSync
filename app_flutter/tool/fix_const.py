"""Remove the `const` that encloses each invalid-constant error.

The palette moved from compile-time constants to values that depend on the current
brightness, so every `const` widget that referenced a colour stopped compiling. The
fix is mechanical but the enclosing `const` is often many lines above the reported
position (`children: const [`), so this walks backwards from each error to the
nearest preceding `const` and drops it.

Usage: python fix_const.py <analyze-output.txt> <repo-root>
"""
import re
import sys
from collections import defaultdict

CODES = {"INVALID_CONSTANT", "CONST_WITH_NON_CONSTANT_ARGUMENT", "CONST_INITIALIZED_WITH_NON_CONSTANT_VALUE"}


def main() -> int:
    report, root = sys.argv[1], sys.argv[2]
    errors = defaultdict(list)
    with open(report, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("|")
            if len(parts) < 8:
                continue
            severity, _, code, path, line_no, col, _length = parts[:7]
            if severity != "ERROR" or code not in CODES:
                continue
            errors[path].append((int(line_no), int(col)))

    total = 0
    for path, spots in errors.items():
        # The machine format escapes Windows separators; undo that and use the path
        # as given (it is already absolute).
        full = path.replace("\\\\", "\\")
        if not full.startswith(root):
            full = f"{root}\\{full}"
        with open(full, encoding="utf-8") as handle:
            text = handle.read()
        lines = text.split("\n")
        offsets = []
        running = 0
        for chunk in lines:
            offsets.append(running)
            running += len(chunk) + 1

        # Highest offset first: an earlier edit would otherwise shift later positions.
        targets = sorted({offsets[l - 1] + c - 1 for l, c in spots}, reverse=True)
        for offset in targets:
            cut = text.rfind("const", 0, offset + 1)
            while cut != -1:
                before_ok = cut == 0 or not (text[cut - 1].isalnum() or text[cut - 1] == "_")
                after = cut + 5
                after_ok = after >= len(text) or not (text[after].isalnum() or text[after] == "_")
                if before_ok and after_ok:
                    end = after
                    if end < len(text) and text[end] == " ":
                        end += 1
                    text = text[:cut] + text[end:]
                    total += 1
                    break
                cut = text.rfind("const", 0, cut)
        with open(full, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)

    print(f"removed {total} const keywords across {len(errors)} files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
