#!/usr/bin/env python3
"""Build a native vector image catalog linking to the single canonical SVG collection."""
import json
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SEASONS = ("summer", "ochre", "snow", "aurora")
COLORS = ("yellow", "red", "green", "blue", "violet")
ROLES = ("hunter", "gatherer", "fisher", "hut")
WILDLIFE = ("tiger", "fish", "riverfish")
INFO = {"author": "xcode", "version": 1}


def expected(tiles):
    entries = [(season, tile) for season in SEASONS for tile in sorted(tiles)]
    entries.extend(("tokens", f"{season}-{role}-{color}")
                   for season in SEASONS for role in ROLES for color in COLORS)
    entries.extend(("wildlife", f"{season}-{animal}") for season in SEASONS for animal in WILDLIFE)
    return entries + [("overlays", "winter-camp")]


def metadata(path, value):
    path.mkdir(parents=True, exist_ok=True)
    file = path / "Contents.json"
    content = json.dumps({"info": INFO, **value}, indent=2) + "\n"
    if not file.exists() or file.read_text() != content:
        file.write_text(content)


def generate(root):
    tiles = {tile["id"] for tile in json.loads((root / "Specs/tile_db_new.json").read_bytes())["tiles"]}
    if len(tiles) != 97:
        raise ValueError("Expected the New Horizons tile IDs")
    source = root / "Portable/atelier"
    catalog = root / ".temp/apple/Atelier.xcassets"
    groups = catalog / "Atelier"
    entries = expected(tiles)
    for group, name in entries:
        if not (source / group / (name + ".svg")).is_file():
            raise ValueError(f"Missing original illustration: {group}/{name}")
    metadata(catalog, {})
    for path in [groups, *(groups / name for name in sorted({group for group, _ in entries}))]:
        metadata(path, {"properties": {"provides-namespace": True}})
    for group, name in entries:
        imageset = groups / group / (name + ".imageset")
        metadata(imageset, {"images": [{"filename": "image.svg", "idiom": "universal"}],
                            "properties": {"preserves-vector-representation": True,
                                           "template-rendering-intent": "original"}})
        link = imageset / "image.svg"
        relative = os.path.relpath(source / group / (name + ".svg"), imageset)
        if not link.is_symlink() or os.readlink(link) != relative:
            if link.exists() or link.is_symlink():
                link.unlink()
            link.symlink_to(relative)
    return catalog


if __name__ == "__main__":
    print(generate(ROOT))
