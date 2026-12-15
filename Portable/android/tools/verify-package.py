#!/usr/bin/env python3
"""Verify Android native asset coverage and alignment in an APK or an App Bundle."""

import argparse
import json
import math
import struct
import subprocess
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile

SUPPORTED = {"arm64-v8a", "armeabi-v7a", "x86_64"}
REQUIRED = {
    "libquickjs.so", "liblivekit_ffi.so", "liblkjingle_peerconnection_so.so",
    "libjnidispatch.so", "libandroidx.graphics.path.so",
}


def load_alignments(image):
    if image[:4] != b"\x7fELF" or image[5] != 1 or image[4] not in (1, 2):
        raise ValueError("Invalid native ELF")
    large = image[4] == 2
    offset = struct.unpack_from("<Q" if large else "<I", image, 32 if large else 28)[0]
    stride, count = struct.unpack_from("<HH", image, 54 if large else 42)
    programs = (offset + i * stride for i in range(count))
    return [
        struct.unpack_from("<Q" if large else "<I", image, p + (48 if large else 28))[0]
        for p in programs if struct.unpack_from("<I", image, p)[0] == 1
    ]


def verify_first_light(archive, prefix, repo):
    tiles = json.loads((repo / "Specs/tile_db.json").read_bytes())["tiles"]
    directory = "assets/classic/first-light/"
    expected = {prefix + directory + tile["id"] + ".png" for tile in tiles}
    actual = {name for name in archive.namelist() if name.startswith(prefix + directory) and not name.endswith("/")}
    if expected != actual:
        raise ValueError("First Light paintings differ from the 95-tile catalog")
    art = repo / "HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_DAWN"
    for path in sorted(expected):
        image = archive.read(path)
        if (image != (art / (Path(path).stem + ".imageset") / "tile.png").read_bytes()
                or not image.startswith(b"\x89PNG\r\n\x1a\n")
                or struct.unpack_from(">II", image, 16) != (384, 384)):
            raise ValueError("First Light painting differs from source: " + path)
    map_path = prefix + "assets/data/first-light-anchors.json"
    if map_path not in archive.namelist():
        raise ValueError("Missing First Light display anchors")
    coordinates = json.loads(archive.read(map_path))
    if coordinates != json.loads((repo / "Specs/first_light_anchors.json").read_bytes()):
        raise ValueError("First Light display anchors differ from source")
    if type(coordinates["version"]) is not int or coordinates["version"] != 1 or set(coordinates["tiles"]) != {t["id"] for t in tiles}:
        raise ValueError("Invalid First Light display anchor catalog")
    sites = 0
    for tile in tiles:
        positions = coordinates["tiles"][tile["id"]]
        if set(positions) != {str(feature["id"]) for feature in tile["connections"]}:
            raise ValueError("First Light connections differ on " + tile["id"])
        for point in positions.values():
            if not all(type(point.get(side)) in (int, float) and math.isfinite(point[side]) and 0 <= point[side] <= 1 for side in ("x", "y")):
                raise ValueError("Invalid First Light position on " + tile["id"])
        sites += len(positions)
    return len(expected), sites


def verify(path, expected_abis):
    repo = Path(__file__).resolve().parents[3]
    catalog = json.loads((repo / "Specs/tile_db_new.json").read_text())["tiles"]
    art = repo / "HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_TUNDRA"
    detail_art = art.with_name("TILES_TUNDRA_DETAIL")
    with ZipFile(path) as archive, path.open("rb") as stream:
        prefix = "base/" if path.suffix == ".aab" else ""
        names = archive.namelist()
        if len(set(names)) != len(names):
            raise ValueError("Duplicate archive entries")
        clue_asset = prefix + "assets/data/painted-clues.json"
        clue_source = repo / "HunterGatherers-iOS/App/Assets/painted-clues.json"
        if clue_asset not in names or archive.read(clue_asset) != clue_source.read_bytes():
            raise ValueError("Packaged painted clues differ from the authored resource")
        atelier = repo / "Portable/atelier"
        art_files = [*atelier.rglob("*.svg"), atelier / "anchors.json"]
        expected = {prefix + "assets/atelier/" + f.relative_to(atelier).as_posix(): f for f in art_files}
        actual = {name for name in names if name.startswith(prefix + "assets/atelier/") and not name.endswith("/")}
        if len(expected) != 547 or set(expected) != actual:
            raise ValueError("Incomplete illustrated New Horizons collection")
        for name, source in expected.items():
            if archive.read(name) != source.read_bytes():
                raise ValueError("Packaged illustration differs from the original: " + name)
        for season in ("summer", "ochre", "snow", "aurora"):
            preview = "atelier-previews/" + season + ".webp"
            member = prefix + "assets/" + preview
            if member not in names or archive.read(member) != (repo / "Portable" / preview).read_bytes():
                raise ValueError("Seasonal overview differs from source: " + preview)
        regions = prefix + "assets/data/atelier-clues.json"
        if regions not in names or archive.read(regions) != (repo / "Portable/atelier-clues.json").read_bytes():
            raise ValueError("Packaged illustration scoring regions differ from source")
        runtime = [
            ("data/tiles.json", repo / "Specs/tile_db_new.json"),
            ("data/tile_db.json", repo / "Specs/tile_db.json"),
            ("native/table.js", repo / "Portable/android/app/src/main/assets/native/table.js"),
        ]
        runtime += [
            (p.relative_to(repo / "Portable").as_posix(), p)
            for p in (repo / "Portable/engine").rglob("*.js")
            if "tests" not in p.relative_to(repo / "Portable/engine").parts
        ]
        for asset, source in runtime:
            target = prefix + "assets/" + asset
            expected = source.read_bytes()
            if asset.startswith("data/"):
                # The shared builder compacts both source catalogs using Node.
                # Keep its exact number/string serialization, array order and
                # booleans, rather than equating different JSON scalar types.
                expected = subprocess.run(
                    ["node", "-e", "process.stdout.write(JSON.stringify(JSON.parse(require('node:fs').readFileSync(0,'utf8'))))"],
                    input=expected, stdout=subprocess.PIPE, check=True
                ).stdout
            if target not in names or archive.read(target) != expected:
                raise ValueError("Packaged rules differ from source: " + asset)
        pictures = {n for n in names if n.startswith(prefix + "assets/native-tiles/") and not n.endswith("/")}
        expected = {prefix + "assets/native-tiles/" + t["id"] + ".png" for t in catalog}
        if pictures != expected or len(expected) != len(catalog):
            raise ValueError("Packaged tile IDs differ from the current deck")
        for name in pictures:
            if archive.read(name) != (art / (Path(name).stem + ".imageset") / "tile.png").read_bytes():
                raise ValueError("Painting differs from source: " + name)
        details = {n for n in names if n.startswith(prefix + "assets/northern/") and not n.endswith("/")}
        if details != {prefix + "assets/northern/" + tile["id"] + ".png" for tile in catalog}:
            raise ValueError("Northern detail paintings differ from the current deck")
        for name in sorted(details):
            image = archive.read(name)
            if (image != (detail_art / (Path(name).stem + ".imageset") / "tile.png").read_bytes()
                    or not image.startswith(b"\x89PNG\r\n\x1a\n")
                    or struct.unpack_from(">II", image, 16) != (432, 432)):
                raise ValueError("Northern detail painting differs from source: " + name)
        libs = {}
        for member in archive.infolist():
            if not member.filename.startswith(prefix + "lib/") or not member.filename.endswith(".so"):
                continue
            abi, library = member.filename.split("/")[-2:]
            libs.setdefault(abi, set()).add(library)
            alignments = load_alignments(archive.read(member))
            minimum = 16384 if abi in {"arm64-v8a", "x86_64"} else 4096
            if not alignments or min(alignments) < minimum:
                raise ValueError("ELF LOAD segment alignment: " + member.filename)
            if not prefix and member.compress_type == ZIP_STORED and minimum == 16384:
                stream.seek(member.header_offset + 26)
                name_size, extra_size = struct.unpack("<HH", stream.read(4))
                if (member.header_offset + 30 + name_size + extra_size) % 16384:
                    raise ValueError("APK native library ZIP alignment: " + member.filename)
        if set(libs) != expected_abis or any(not REQUIRED <= items for items in libs.values()):
            raise ValueError("Incomplete rules or voice ABI set")
        dawn, sites = verify_first_light(archive, prefix, repo)
    print(f"{path.name}: {len(runtime)} rules/catalog files, {len(pictures)} northern thumbnails, {len(details)} northern detail paintings, {dawn} First Light paintings, {sites} display anchors, {', '.join(sorted(libs))}, alignment verified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--abi", choices=sorted(SUPPORTED), help="Verify a single-ABI sideload")
    args = parser.parse_args()
    verify(args.archive, {args.abi} if args.abi else SUPPORTED)
