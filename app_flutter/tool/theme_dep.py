import pathlib
root = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib\ui")
marker = "\n  Widget build(BuildContext context) {\n"
insert = (
    "\n  Widget build(BuildContext context) {\n"
    "    // Colours are read from AppColors, which is not an InheritedWidget, so nothing\n"
    "    // would otherwise mark this screen dirty when the mode changes. Reading the\n"
    "    // theme here creates that dependency: a light/dark switch rebuilds the screen\n"
    "    // and every card on it picks up the new palette.\n"
    "    Theme.of(context);\n"
)
for name in ("home_shell.dart", "settings_screen.dart", "data_screen.dart"):
    path = root / name
    text = path.read_text(encoding="utf-8")
    if "Theme.of(context);\n    " + "return" in text:
        print("already", name)
        continue
    index = text.find(marker)
    if index == -1:
        print("no build in", name)
        continue
    text = text[:index] + insert + text[index + len(marker):]
    path.write_text(text, encoding="utf-8", newline="\n")
    print("patched", name)
