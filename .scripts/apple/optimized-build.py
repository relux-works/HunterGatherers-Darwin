#!/usr/bin/env python3
"""Build a local Release Mac ZIP or verify a generic unsigned iPhoneOS Release product."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import runpy
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
ATELIER = runpy.run_path(str(ROOT / ".scripts/apple/atelier-assets.py"))
PACK = runpy.run_path(str(ROOT / ".scripts/apple/package-app.py"))
LOCAL = Path("HunterGatherers-iOS/App/Configs/HunterGatherers-macOS-Local.entitlements")
TARGETS = {"macos": ("app-macos", "macosx", "macOS", {"arm64", "x86_64"}),
           "iphoneos": ("app-ios", "iphoneos", "iOS", {"arm64"})}
MAGICS = {bytes.fromhex(value) for value in ("feedface", "cefaedfe", "feedfacf", "cffaedfe",
                                            "cafebabe", "bebafeca", "cafebabf", "bfbafeca")}
FRAMEWORKS = {"LiveKitWebRTC.framework", "RustLiveKitFFI.framework"}


def read_settings(rows, target):
    scheme, sdk, _, archs = TARGETS[target]
    matches = [row["buildSettings"] for row in rows if row.get("target") == scheme]
    if len(matches) != 1:
        raise ValueError(f"Expected settings for the {scheme} application")
    s = matches[0]
    if (s.get("CONFIGURATION") != "Release" or s.get("PLATFORM_NAME") != sdk
            or s.get("SWIFT_OPTIMIZATION_LEVEL") not in {"-O", "-Osize"}
            or set(s.get("ARCHS", "").split()) != archs or s.get("ENABLE_DEBUG_DYLIB") == "YES"
            or s.get("ENABLE_TESTABILITY") == "YES" or "DEBUG" in s.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "").upper().split()):
        raise ValueError("Expected optimized Release settings with the requested platform and architectures")
    if s.get("DEVELOPMENT_TEAM") or s.get("PROVISIONING_PROFILE_SPECIFIER"):
        raise ValueError("A local qualification build cannot use a team or provisioning profile")
    if target == "macos":
        entitlement = Path(s.get("CODE_SIGN_ENTITLEMENTS", ""))
        if s.get("CODE_SIGN_IDENTITY") != "-" or entitlement.resolve() != (ROOT / LOCAL).resolve():
            raise ValueError("Expected ad-hoc signing with the local Mac sandbox entitlements")
    elif s.get("CODE_SIGNING_ALLOWED") != "NO" or s.get("CODE_SIGN_IDENTITY"):
        raise ValueError("The generic device SDK check must have code signing disabled")
    return s


def is_adhoc(text):
    return bool(re.search(r"^Signature=adhoc$", text, re.M)) and not re.search(r"^Authority=", text, re.M)


def verify_entitlements(actual, expected):
    clean = dict(actual)
    if clean.pop("com.apple.security.get-task-allow", False) or clean != expected:
        raise ValueError("Signed Mac sandbox entitlements differ from the local Release qualification")


def verify_binaries(app, target, inspector=PACK["binary_architectures"]):
    expected = TARGETS[target][3]
    results = {}
    frameworks = set()
    for entry in app.rglob("*"):
        if entry.is_symlink() or not entry.is_file():
            continue
        name = entry.name.lower()
        if name.endswith(".debug.dylib") or name == "__preview.dylib" or name.startswith("libxctest"):
            raise ValueError("Debug or XCTest dynamic library in the Release product")
        with entry.open("rb") as stream:
            magic = stream.read(4)
        if magic not in MAGICS:
            continue
        arches = inspector(entry, target)
        if set(arches) != expected:
            raise ValueError(f"Wrong executable slices in {entry.relative_to(app)}: {arches}")
        results[str(entry.relative_to(app))] = sorted(arches)
        frameworks.update(parent.name for parent in entry.parents if parent.name == entry.name + ".framework")
    if not results or not FRAMEWORKS <= frameworks:
        raise ValueError("Expected the app and both embedded LiveKit native frameworks")
    return results


def validate_assets(rows, early, current):
    names = {row.get("Name") for row in rows if isinstance(row, dict)}
    required = {f"TILES_DAWN/{t}" for t in early}
    for namespace in ("TILES_TUNDRA", "TILES_TUNDRA_DETAIL", "TILES_ILLUSTRATED", "TILES_DEBUG_SVG1"):
        required.update(f"{namespace}/{t}" for t in current)
    required.update(f"TILES_RASTER/{t}_384" for t in current)
    missing = required - names
    if missing:
        raise ValueError(f"Missing compiled game painting in Assets.car: {min(missing)}")
    return len(required)


def validate_atelier(rows, current):
    names = {row.get("Name") for row in rows if isinstance(row, dict)}
    expected = {"Atelier/" + group + "/" + name for group, name in ATELIER["expected"](current)}
    missing = expected - names
    if missing:
        raise ValueError(f"Missing compiled Atelier illustration: {min(missing)}")
    return len(expected)


def sealed_resources(app, target, root):
    directory = app / "Contents/Resources" if target == "macos" else app
    for original in ("Specs/tile_db.json", "Specs/tile_db_new.json", "Specs/first_light_anchors.json",
                     "Portable/visuals/valley.webp", "HunterGatherers-iOS/App/Assets/painted-clues.json",
                     "Portable/atelier/anchors.json", "Portable/atelier-clues.json"):
        packaged = directory / Path(original).name
        if not packaged.is_file():
            raise ValueError(f"Missing packaged game resource: {original}")
        if packaged.read_bytes() != (root / original).read_bytes():
            raise ValueError(f"Packaged game resource differs: {original}")
    return directory


def resources(app, target, root):
    directory = sealed_resources(app, target, root)
    clues = (directory / "painted-clues.json").read_bytes()
    def ids(name):
        return {t["id"] for t in json.loads((directory / name).read_bytes())["tiles"]}
    early, current = ids("tile_db.json"), ids("tile_db_new.json")
    if len(early) != 95 or len(current) != 97:
        raise ValueError("Expected the two original 95- and 97-tile catalogs")
    previews = directory / "NorthernPreviews"
    if {p.stem for p in previews.glob("*.png")} != current:
        raise ValueError("Incomplete Northern overview paintings")
    for item in previews.glob("*.png"):
        with item.open("rb") as f:
            header = f.read(24)
        if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR" or struct.unpack(">II", header[16:24]) != (144, 144):
            raise ValueError("Invalid Northern overview PNG")
    rows = json.loads(subprocess.check_output(["xcrun", "assetutil", "--info", str(directory / "Assets.car")]))
    anchors = json.loads((directory / "anchors.json").read_bytes())
    if set(anchors) != current or sum(len(entry["features"]) for entry in anchors.values()) != 386:
        raise ValueError("Incomplete Atelier figure anchors")
    return {"earlyTiles": len(early), "currentTiles": len(current), "smallPaintings": len(current),
            "compiledPaintings": validate_assets(rows, early, current),
            "atelierArtworks": validate_atelier(rows, current), "atelierSites": 386,
            "atelierAnchorsSHA256": hashlib.sha256((directory / "anchors.json").read_bytes()).hexdigest(),
            "atelierCluesSHA256": hashlib.sha256((directory / "atelier-clues.json").read_bytes()).hexdigest(),
            "paintedClueBytes": len(clues), "paintedClueSHA256": hashlib.sha256(clues).hexdigest()}


def verify(app, target, settings):
    binary = PACK["bundle_executable"](app, target)
    PACK["inspect_files"](app)
    binaries = verify_binaries(app, target)
    if str(binary.relative_to(app)) not in binaries:
        raise ValueError("Expected the ordinary Mach-O application executable")
    contents = app / "Contents" if target == "macos" else app
    plist = plistlib.loads((contents / "Info.plist").read_bytes())
    if (plist.get("CFBundleVersion") != settings["CURRENT_PROJECT_VERSION"]
            or plist.get("CFBundleShortVersionString") != settings["MARKETING_VERSION"]):
        raise ValueError("Built product version differs from the selected project")
    floor = "14.0" if target == "macos" else "17.0"
    minimum = plist.get("LSMinimumSystemVersion" if target == "macos" else "MinimumOSVersion")
    if minimum not in (floor, floor[:-2]):
        raise ValueError(f"Expected minimum OS {floor}, found {minimum}")
    if target == "macos":
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", str(app)], check=True)
        expected = plistlib.loads((ROOT / LOCAL).read_bytes())
        for arch in sorted(TARGETS[target][3]):
            display = ["codesign", "--display", "--architecture", arch]
            identity = subprocess.check_output([*display, "--verbose=4", str(app)], stderr=subprocess.STDOUT, text=True)
            if not is_adhoc(identity):
                raise ValueError(f"Expected an ad-hoc signature on the Mac {arch} slice")
            actual = subprocess.check_output([*display, "--entitlements", "-", "--xml", str(app)])
            verify_entitlements(plistlib.loads(actual), expected)
        signing = "ad-hoc local sandbox"
    else:
        identity = subprocess.run(["codesign", "--display", "--verbose=4", str(app)],
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if identity.returncode == 0:
            if not is_adhoc(identity.stdout):
                raise ValueError("Unexpected device signing identity")
        elif "not signed at all" not in identity.stdout.lower():
            raise ValueError("Could not establish the device application's signing state")
        signing = "Xcode signing disabled, no distribution identity"
    return {"configuration": "Release", "platform": TARGETS[target][1], "bundle": plist["CFBundleIdentifier"],
            "version": plist["CFBundleShortVersionString"], "build": plist["CFBundleVersion"],
            "optimization": settings["SWIFT_OPTIMIZATION_LEVEL"], "minimumOS": minimum,
            "signing": signing, "binaries": binaries,
            "resources": resources(app, target, ROOT)}


def build(target):
    if sys.platform != "darwin":
        raise RuntimeError("The optimized qualification requires macOS and Xcode")
    scratch = ROOT / ".temp/apple"
    scratch.mkdir(parents=True, exist_ok=True)
    results = scratch / "optimized-results"
    results.mkdir(exist_ok=True)
    scheme, sdk, destination, archs = TARGETS[target]
    env = {**os.environ, "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "url.https://github.com/.insteadOf",
           "GIT_CONFIG_VALUE_0": "git@github.com:"}
    # Each SDK has its own disposable build products; the fetched package sources are shared.
    with tempfile.TemporaryDirectory(dir=scratch, prefix=f"optimized-{target}-") as tmp:
        derived = Path(tmp) / "DerivedData"
        args = ["xcodebuild", "-project", str(ROOT / "TundraClans.xcodeproj"), "-scheme", scheme,
                "-configuration", "Release", "-sdk", sdk, "-destination", f"generic/platform={destination}",
                "-scmProvider", "system", "-clonedSourcePackagesDirPath", str(scratch / "SourcePackages"),
                "-derivedDataPath", str(derived), "ONLY_ACTIVE_ARCH=NO", "ARCHS=" + " ".join(sorted(archs)),
                "ENABLE_DEBUG_DYLIB=NO", "CODE_SIGN_STYLE=Manual", "DEVELOPMENT_TEAM=", "PROVISIONING_PROFILE_SPECIFIER="]
        if target == "macos":
            args += ["CODE_SIGN_IDENTITY=-", "CODE_SIGN_ENTITLEMENTS=" + str(ROOT / LOCAL),
                     "CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO"]
        else:
            args += ["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY="]
        settings = read_settings(json.loads(subprocess.check_output([*args, "-quiet", "-showBuildSettings", "-json"],
                                                                     cwd=ROOT, env=env)), target)
        subprocess.run([*args, "build"], cwd=ROOT, env=env, stdout=sys.stderr, check=True)
        product = (Path(settings["TARGET_BUILD_DIR"]) / settings["FULL_PRODUCT_NAME"])
        app = product.resolve(strict=True)
        if product.is_symlink() or not app.is_relative_to(derived.resolve()):
            raise ValueError("Expected the ordinary app from this isolated Release build")
        facts = verify(app, target, settings)
        if target == "macos":
            archive = PACK["package_product"](app, target, scratch / "app-zips", "Optimized")
            facts["archive"] = archive.name
            with archive.open("rb") as stream:
                digest = hashlib.sha256()
                for block in iter(lambda: stream.read(1 << 20), b""):
                    digest.update(block)
            facts["archiveSHA256"] = digest.hexdigest()
            print(archive)
        (results / (target + ".json")).write_text(json.dumps(facts, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=TARGETS)
    build(parser.parse_args().target)
