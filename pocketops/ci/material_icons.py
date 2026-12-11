"""Translate PocketOps' pinned Material SVG sources into Dart Canvas paths."""
import argparse
from decimal import Decimal
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

from apk_evidence import sha256

ICON_REF = "material-icons-svg"
ICON_REVISION = "10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7"
ICON_ROOT = Path("pocketops/third_party/material_icons")
ICON_INDEX = ICON_ROOT / "sources.json"
ICON_INDEX_SHA256 = "34a4853ca4f7558f257103e612e415417ca178075609a7c212f83fd99188be24"
ICON_LICENSE = Path("pocketops/assets/legal/material-icons-svg.APACHE-2.0.txt")
ICON_LICENSE_SHA256 = "58d1e17ffe5109a7ae296caafcadfdbe6a7d176f0bc4ab01e12a689b0499d8bd"
ICON_DART = Path("pocketops/lib/ui/workspace_icon_paths.dart")
ICON_SOURCE = f"https://github.com/google/material-design-icons/tree/{ICON_REVISION}"
NUMBER = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"
TOKEN = re.compile(rf"[A-Za-z]|{NUMBER}")
COMMAND_SIZE = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4}


def dart_number(value):
    return format(value.normalize(), "f") if value else "0"


def path_commands(data):
    tokens = TOKEN.findall(data)
    if "".join(tokens) != re.sub(r"[\s,]", "", data):
        raise ValueError(f"Unsupported SVG path: {data}")
    point = start = (Decimal(0), Decimal(0))
    control = None
    index = 0
    command = None
    while index < len(tokens):
        if tokens[index].isalpha():
            command = tokens[index]
            index += 1
        kind = command.upper()
        if kind == "Z":
            yield "close()"
            point = start
            control = command = None
            continue
        count = COMMAND_SIZE[kind]
        coords = [Decimal(value) for value in tokens[index:index + count]]
        if len(coords) != count:
            raise ValueError(f"Incomplete SVG path command: {data}")
        index += count
        if kind == "H":
            coords = [coords[0] + point[0] if command.islower() else coords[0], point[1]]
        elif kind == "V":
            coords = [point[0], coords[0] + point[1] if command.islower() else coords[0]]
        elif command.islower():
            coords = [value + point[i % 2] for i, value in enumerate(coords)]
        if kind == "S":
            reflected = [2 * value - before for value, before in zip(point, control)] if control else point
            coords = [*reflected, *coords]
        method = "cubicTo" if kind in {"C", "S"} else "moveTo" if kind == "M" else "lineTo"
        yield f"{method}({', '.join(map(dart_number, coords))})"
        point = tuple(coords[-2:])
        control = tuple(coords[-4:-2]) if kind in {"C", "S"} else None
        if kind == "M":
            start = point
            command = "l" if command.islower() else "L"


def svg_shapes(data):
    root = ET.fromstring(data)
    if root.get("viewBox") != "0 0 24 24":
        raise ValueError("Expected a 24 × 24 Material icon")
    allowed = {"svg": {"viewBox", "height", "width", "enable-background"}, "g": set(),
               "path": {"d", "fill", "fill-rule"}, "polygon": {"points", "fill-rule"},
               "rect": {"x", "y", "width", "height", "fill", "fill-rule"}}
    for node in root.iter():
        tag = node.tag.removeprefix("{http://www.w3.org/2000/svg}")
        if tag not in allowed or not node.attrib.keys() <= allowed[tag]:
            raise ValueError(f"Unsupported Material SVG element: {tag}")
        if node.get("fill") == "none" or tag in {"svg", "g"}:
            continue
        if tag == "path":
            commands = list(path_commands(node.attrib["d"]))
        elif tag == "polygon":
            pairs = node.attrib["points"].split()
            commands = list(path_commands(f"M {' '.join(pairs)} Z"))
        else:
            args = ", ".join(node.get(name, "0") for name in ("x", "y", "width", "height"))
            commands = [f"addRect(Rect.fromLTWH({args}))"]
        if node.get("fill-rule") == "evenodd":
            commands.insert(0, "fillType = PathFillType.evenOdd")
        yield commands


def generate(read):
    index = read(ICON_INDEX)
    license_text = read(ICON_LICENSE)
    if sha256(index) != ICON_INDEX_SHA256 or sha256(license_text) != ICON_LICENSE_SHA256:
        raise SystemExit("Material SVG source index or Apache-2.0 text differs from the pin")
    icons = json.loads(index)["icons"]
    declarations, cases = [], []
    for item in icons:
        name = item["icon"]
        original = read(ICON_ROOT / f"{name}.svg")
        if sha256(original) != item["sha256"]:
            raise SystemExit(f"Material SVG source differs from the pin: {name}")
        label, *rest = name.split("_")
        label += "".join(word.capitalize() for word in rest)
        declarations.append(f"  {label},")
        cases.append(f"  WorkspaceGlyph.{label}: <Path>[")
        for commands in svg_shapes(original):
            cases.append("    Path()")
            cases.extend(f"      ..{cmd}" for cmd in commands)
            cases[-1] += ","
        cases.append("  ],")
    return ("// Derived from Google Material Icons SVGs under Apache-2.0.\n"
            "// Generated by pocketops/ci/material_icons.py.\n"
            "import 'dart:ui';\n\n"
            "enum WorkspaceGlyph {\n" + "\n".join(declarations) + "\n}\n\n"
            "// Preserve the layout emitted from the pinned SVG data.\n"
            "// dart format off\n"
            "final workspaceIconPaths = <WorkspaceGlyph, List<Path>>{\n"
            + "\n".join(cases) + "\n};\n").encode()


def icon_source_receipt(read=Path.read_bytes):
    if read(ICON_DART) != generate(read):
        raise SystemExit("Dart icon paths differ from the pinned Material SVGs")
    return {"id": ICON_REF, "revision": ICON_REVISION, "source": ICON_SOURCE,
            "sha256": ICON_INDEX_SHA256, "dartSha256": sha256(read(ICON_DART)),
            "noticeSha256": {ICON_LICENSE.name: ICON_LICENSE_SHA256}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="Regenerate the checked-in Dart source")
    if parser.parse_args().write:
        ICON_DART.write_bytes(generate(Path.read_bytes))
    else:
        print(json.dumps(icon_source_receipt(), sort_keys=True))
