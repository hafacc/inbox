"""Write InboxCore's Generated*.swift files from the data files in shared/.

Usage: generate-shared-data.py <shared directory> <InboxCore sources directory>
(`make generate-shared-data` in apple/ runs it with the repo's paths).
"""

import json
import sys
from pathlib import Path
from typing import Any

HEADER = (
    "// Generated from shared/{path}; edit that file and regenerate this one.\n"
    "// Tests/InboxCoreTests/{test} checks the two are equal.\n\n"
)
GENERATED_DATA_TEST = "Foundation/GeneratedDataTests.swift"


def swift_string(text: str) -> str:
    """Return `text` as a Swift string literal."""
    return json.dumps(text, ensure_ascii=False)


def string_list(items: list[str], indent: int) -> str:
    """Return a Swift array literal of strings, wrapped at 100 columns."""
    pad = " " * indent
    lines: list[str] = []
    current = pad
    for item in items:
        piece = swift_string(item) + ","
        if len(current) + len(piece) + 1 > 100 and current.strip():
            lines.append(current.rstrip())
            current = pad
        current += piece + " "
    if current.strip():
        lines.append(current.rstrip())
    return "[\n" + "\n".join(lines) + "\n" + " " * (indent - 2) + "]"


def string_dict(mapping: dict[str, str], indent: int) -> str:
    """Return a Swift dictionary literal of strings, one entry per line."""
    pad = " " * indent
    if not mapping:
        return "[:]"
    body = "\n".join(
        f"{pad}{swift_string(key)}: {swift_string(value)}," for key, value in mapping.items()
    )
    return "[\n" + body + "\n" + " " * (indent - 2) + "]"


def palette_version(text: str) -> str:
    """Return shared/src's `PALETTE_VERSION` hash of the themes JSON text."""
    minified = json.dumps(json.loads(text), ensure_ascii=False, separators=(",", ":"))
    data = minified.encode("utf-16-le")
    value = 0
    for index in range(0, len(data), 2):
        code = data[index] | (data[index + 1] << 8)
        value = (value * 31 + code) & 0xFFFFFFFF
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    result = ""
    while True:
        value, rest = divmod(value, 36)
        result = digits[rest] + result
        if value == 0:
            break
    return result


def read_json(path: Path) -> dict[str, Any]:
    """Return the parsed JSON object in `path`."""
    with path.open() as file:
        return json.load(file)


def write_reserved_names(shared: Path, sources: Path) -> None:
    """Write Foundation/GeneratedReservedNames.swift."""
    reserved = read_json(shared / "address/reserved-names.json")
    with (sources / "Foundation/GeneratedReservedNames.swift").open("w") as file:
        file.write(HEADER.format(path="address/reserved-names.json", test=GENERATED_DATA_TEST))
        file.write(
            "/// The names nobody can claim on hafa.cc, from `shared/address/reserved-names.json`.\n"
        )
        file.write("enum GeneratedReservedNames {\n")
        file.write("  static let names = ReservedNamesData(\n")
        file.write(f"    roles: {string_list(reserved['roles'], 6)},\n")
        file.write(f"    subdomains: {string_list(reserved['subdomains'], 6)},\n")
        file.write(f"    apps: {string_list(reserved['apps'], 6)}\n")
        file.write("  )\n}\n")


def write_themes(shared: Path, sources: Path) -> None:
    """Write Foundation/GeneratedThemes.swift."""
    themes_text = (shared / "themes/themes.json").read_text()
    themes = json.loads(themes_text)
    with (sources / "Foundation/GeneratedThemes.swift").open("w") as file:
        file.write(HEADER.format(path="themes/themes.json", test=GENERATED_DATA_TEST))
        file.write("/// The color themes, as `shared/themes/themes.json` defines them.\n")
        file.write("enum GeneratedThemes {\n")
        file.write("  /// `PALETTE_VERSION` of that file: a hash of its JSON text.\n")
        file.write(
            f"  static let paletteVersion = {swift_string(palette_version(themes_text))}\n\n"
        )
        file.write("  static let palette = ThemesData(\n")
        file.write(f"    defaultTheme: {swift_string(themes['default'])},\n")
        file.write("    neutral: [\n")
        for mode in ["light", "dark"]:
            file.write(f"      {swift_string(mode)}: {string_dict(themes['neutral'][mode], 8)},\n")
        file.write("    ],\n    themes: [\n")
        for theme in themes["themes"]:
            file.write("      ThemeData(\n")
            file.write(
                f"        id: {swift_string(theme['id'])}, name: {swift_string(theme['name'])},\n"
            )
            file.write(f"        emailLink: {string_dict(theme['emailLink'], 10)},\n")
            file.write(f"        light: {string_dict(theme['light'], 10)},\n")
            file.write(f"        dark: {string_dict(theme['dark'], 10)}\n")
            file.write("      ),\n")
        file.write("    ],\n    avatars: [\n")
        for mode in ["light", "dark"]:
            file.write(f"      {swift_string(mode)}: [\n")
            for pair in themes["avatars"][mode]:
                file.write(f"        [{', '.join(swift_string(color) for color in pair)}],\n")
            file.write("      ],\n")
        file.write("    ],\n")
        email = themes["email"]
        file.write("    email: EmailColorsData(\n")
        file.write(f"      dim: {swift_string(email['dim'])},\n")
        file.write(f"      light: {string_dict(email['light'], 8)},\n")
        file.write(f"      dark: {string_dict(email['dark'], 8)}\n")
        file.write("    ),\n")
        tones = themes["labelTones"]
        file.write("    labelTones: LabelTonesData(\n")
        file.write(f"      order: {string_list(tones['order'], 8)},\n")
        file.write(f"      light: {string_dict(tones['light'], 8)},\n")
        file.write(f"      dark: {string_dict(tones['dark'], 8)}\n")
        file.write("    )\n  )\n}\n")


def write_label_icons(shared: Path, sources: Path) -> None:
    """Write Foundation/GeneratedLabelIcons.swift."""
    icons = read_json(shared / "themes/label-icons.json")
    with (sources / "Foundation/GeneratedLabelIcons.swift").open("w") as file:
        file.write(HEADER.format(path="themes/label-icons.json", test=GENERATED_DATA_TEST))
        file.write(
            "/// The label icons and Gmail's categories, from `shared/themes/label-icons.json`.\n"
        )
        file.write("enum GeneratedLabelIcons {\n")
        file.write("  static let data = LabelIconsData(\n    icons: [\n")
        for icon in icons["icons"]:
            file.write(
                f"      LabelIcon(\n        id: {swift_string(icon['id'])},"
                f" name: {swift_string(icon['name'])}, lucide: {swift_string(icon['lucide'])},\n"
                f"        material: {swift_string(icon['material'])}),\n"
            )
        file.write("    ],\n")
        file.write(f"    categories: {string_dict(icons['categories'], 6)},\n")
        file.write(f"    categoryTones: {string_dict(icons['categoryTones'], 6)},\n")
        primary = icons["primary"]
        file.write(
            f"    primary: PrimaryCategoryData(\n      id: {swift_string(primary['id'])},"
            f" icon: {swift_string(primary['icon'])}, tone: {swift_string(primary['tone'])})\n"
        )
        file.write("  )\n}\n")


def write_css_colors(shared: Path, sources: Path) -> None:
    """Write Reading/GeneratedCssColors.swift."""
    colors = read_json(shared / "themes/css-colors.json")
    with (sources / "Reading/GeneratedCssColors.swift").open("w") as file:
        file.write(
            HEADER.format(path="themes/css-colors.json", test="Reading/DarkMailFixtureTests.swift")
        )
        file.write(
            "/// CSS named colors (CSS Color 4) as red, green and blue,"
            " from `shared/themes/css-colors.json`.\n"
        )
        file.write("enum GeneratedCssColors {\n")
        file.write("  /// Each named color's channels, by lower-case name.\n")
        file.write("  static let channels: [String: [Int]] = [\n")
        for name, channels in colors.items():
            if name.startswith("_"):
                continue
            file.write(
                f"    {swift_string(name)}: [{', '.join(str(value) for value in channels)}],\n"
            )
        file.write("  ]\n}\n")


def write_eff_wordlist(shared: Path, sources: Path) -> None:
    """Write Pgp/GeneratedEffWordlist.swift."""
    words: list[str] = []
    with (shared / "wordlists/eff_large_wordlist.txt").open() as file:
        for line in file:
            if line.strip():
                words.append(line.split("\t", 1)[1].strip())
    with (sources / "Pgp/GeneratedEffWordlist.swift").open("w") as file:
        file.write(
            HEADER.format(path="wordlists/eff_large_wordlist.txt", test="Pgp/PgpFixtureTests.swift")
        )
        file.write(
            "/// The EFF large wordlist (CC BY 3.0 US, see `shared/wordlists/README.md`), in order.\n"
        )
        file.write("enum GeneratedEffWordlist {\n")
        file.write(f"  static let words: [String] = {string_list(words, 4)}\n")
        file.write("}\n")


def main() -> None:
    """Write every generated file from the paths given on the command line."""
    shared_argument, sources_argument = sys.argv[1:]
    shared = Path(shared_argument)
    sources = Path(sources_argument)
    write_reserved_names(shared, sources)
    write_themes(shared, sources)
    write_label_icons(shared, sources)
    write_css_colors(shared, sources)
    write_eff_wordlist(shared, sources)


if __name__ == "__main__":
    main()
