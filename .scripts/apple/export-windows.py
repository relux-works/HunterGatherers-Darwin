#!/usr/bin/env python3
"""Export only named game-window PNGs from this run's XCUI test bundle."""
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile

from mac_ui_diagnostics import collect

LOCAL = {"home", "local-setup", "first-turn", "settings", "chronicle", "atelier-aurora"}
GESTURE = {"local-draft", "local-follower", "ancient-first-light", "ancient-trail-map"}
SHARED = {"shared-setup", "shared-board", "shared-mismatch", "shared-draft", "shared-committed", "shared-follower", "shared-chat"}
IPAD = {"portrait-draft", "landscape-draft", "landscape-follower"}
EXPECTED = {"ipad-local": IPAD, "macos-local": LOCAL | {"ru-home", "ru-restored", "ru-settings"}, "ios-local": LOCAL,
            "macos-gesture": GESTURE, "ios-gesture": GESTURE, "macos-shared": SHARED, "ios-shared": SHARED}


def export(result, destination, group, complete):
    platform = group.split("-")[0]
    required = {f"{platform}-{stage}" for stage in EXPECTED[group]}
    optional = {f"{platform}-shared-diagnostics"} if group.endswith("-shared") else set()
    if group == "ios-gesture":
        optional.add("ios-local-matched")
    found = set()
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=result.parent) as tmp:
        tmp = Path(tmp)
        mac_failure = platform == "macos" and not complete
        # xcresulttool's normal progress lists raw attachment filenames and descriptions.
        output = subprocess.DEVNULL if mac_failure else None
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                        "--output-path", str(tmp)], check=True, stdout=output, stderr=output)
        if mac_failure:
            print("Mac UI crash evidence " + json.dumps(collect(tmp), sort_keys=True))
        for test in json.loads((tmp / "manifest.json").read_text()):
            for attachment in test.get("attachments", []):
                name = attachment["suggestedHumanReadableName"]
                # Xcode can append an ordinal and UUID to the suggested attachment name.
                match = re.fullmatch(r"tundra-window-([a-z-]+)(?:_[0-9]+_[a-fA-F0-9-]+)?(?:\.png)?", name)
                if not match or match[1] not in required | optional:
                    continue
                stage = match[1]
                source = (tmp / attachment["exportedFileName"]).resolve()
                if source.parent != tmp or stage in found:
                    raise ValueError(f"Unexpected attachment for {stage}")
                with source.open("rb") as stream:
                    header = stream.read(24)
                if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
                    raise ValueError(f"Expected a PNG window for {stage}")
                if min(struct.unpack(">II", header[16:24])) < 100:
                    raise ValueError(f"Empty or implausibly small game window for {stage}")
                shutil.copyfile(source, destination / (stage + ".png"))
                found.add(stage)
    if complete and not required.issubset(found):
        raise ValueError(f"Missing game windows: {', '.join(sorted(required - found))}")
    print(f"Exported {len(found)} game windows in {destination}")


if __name__ == "__main__":
    result, dest, group, outcome = sys.argv[1:]
    export(Path(result).resolve(), Path(dest).resolve(), group, outcome == "0")
