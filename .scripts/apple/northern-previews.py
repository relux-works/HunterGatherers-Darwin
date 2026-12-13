#!/usr/bin/env python3
"""Prepare downsampled Northern paintings for small tiles in the built app."""

import hashlib
import json
import subprocess
import sys
from pathlib import Path


def resample(source, destination):
    subprocess.run(
        ["/usr/bin/sips", "--resampleHeightWidth", "144", "144", str(source), "--out", str(destination)],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def prepare(source_dir, output_dir, cache_dir, resize=resample):
    output_dir.mkdir(parents=True, exist_ok=True)
    cache_dir.mkdir(parents=True, exist_ok=True)
    manifest = cache_dir / "sources.json"
    try:
        previous = json.loads(manifest.read_text())
    except (OSError, ValueError):
        previous = {}
    if not isinstance(previous, dict):
        previous = {}
    recipe = hashlib.sha256(Path(__file__).read_bytes()).digest()
    current = {}
    for source in sorted(source_dir.glob("*.imageset/tile.png")):
        tile = source.parent.stem
        signature = hashlib.sha256(recipe + source.read_bytes()).hexdigest()
        current[tile] = signature
        output = output_dir / (tile + ".png")
        if output.is_file() and previous.get(tile) == signature:
            continue
        temporary = output.with_name(tile + ".new.png")
        try:
            resize(source, temporary)
            temporary.replace(output)
        finally:
            temporary.unlink(missing_ok=True)
    for old in output_dir.glob("*.png"):
        if old.stem not in current:
            old.unlink()
    if current != previous or not manifest.is_file():
        temporary = manifest.with_suffix(".new")
        temporary.write_text(json.dumps(current, sort_keys=True))
        temporary.replace(manifest)


if __name__ == "__main__":
    prepare(*(Path(argument) for argument in sys.argv[1:]))
