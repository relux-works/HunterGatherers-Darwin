#!/usr/bin/env python3
"""Package an ordinary ad-hoc-signed Apple Debug build and verify the extracted app."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import tempfile

TARGETS = {
    "macos": ("do.waio.hg.app-macos", "MacOSX", "macosx", "MACOS", "macOS", "DerivedData/Build/Products/Debug"),
    "iphoneos": ("do.waio.hg.app-ios", "iPhoneOS", "iphoneos", "IOS", "iOS-Device", None),
    "simulator": ("do.waio.hg.app-ios", "iPhoneSimulator", "iphonesimulator", "IOSSIMULATOR", "iOS-Simulator", "SimulatorBuild/Build/Products/Debug-iphonesimulator"),
}
PRIVATE_NAMES = {".git", ".temp", ".env", ".ssh", ".netrc", ".npmrc", "credentials.json", "seat.json", "room.json", "server-url", "xcuserdata",
                 "id_rsa", "id_ed25519", "native-rooms-v1.xml", "native-table-v1.xml", "embedded.provisionprofile",
                 "xctest.framework", "xctestcore.framework", "xctautomationsupport.framework",
                 "xcuiautomation.framework", "libxctestbundleinject.dylib"}
PRIVATE_SUFFIXES = (".xctest", ".xctestrun", ".xctestplan", ".xcresult", ".dsym", ".xcarchive", ".sqlite", ".sqlite-wal",
                    ".sqlite-shm", ".keychain", ".keychain-db", ".p8", ".p12", ".pfx", ".pem", ".key", ".mobileprovision")


def verify_mac_icon(resources, info):
    name = info.get("CFBundleIconName")
    fallback = info.get("CFBundleIconFile")
    if name != "AppIcon" and fallback not in ("AppIcon", "AppIcon.icns"):
        raise ValueError("macOS application has no AppIcon Dock icon declaration")
    if name and name != "AppIcon":
        raise ValueError("macOS asset-catalog icon has an unexpected name")
    if fallback and fallback not in ("AppIcon", "AppIcon.icns"):
        raise ValueError("macOS Dock icon fallback has an unexpected name")
    path = resources / "AppIcon.icns"
    if not path.is_file() or path.is_symlink():
        raise ValueError("Missing compiled macOS Dock icon fallback")
    data = path.read_bytes()
    if data[:4] != b"icns" or len(data) < 16 or int.from_bytes(data[4:8], "big") != len(data):
        raise ValueError("Invalid compiled macOS ICNS container")
    offset = 8
    has_image = False
    while offset < len(data):
        kind = data[offset:offset + 4]
        size = int.from_bytes(data[offset + 4:offset + 8], "big")
        if size < 8 or offset + size > len(data):
            raise ValueError("Invalid macOS ICNS image entry")
        if kind in (b"ic07", b"ic08", b"ic09", b"ic10", b"ic11", b"ic12", b"ic13", b"ic14"):
            header = data[offset + 8:min(offset + size, offset + 20)]
            if header.startswith((b"\x89PNG\r\n\x1a\n", b"\x00\x00\x00\x0cjP  ", b"\xffO\xffQ", b"ARGB")):
                has_image = True
        offset += size
    if not has_image:
        raise ValueError("macOS ICNS contains no full-color Dock image")


def bundle_executable(app, target):
    bundle_id, platform_name, sdk_name, *_ = TARGETS[target]
    contents = app / "Contents" if target == "macos" else app
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if (app.name != "TundraClans.app" or info.get("CFBundlePackageType") != "APPL"
            or info.get("CFBundleIdentifier") != bundle_id or info.get("CFBundleExecutable") != "TundraClans"):
        raise ValueError("Expected the ordinary Tundra Clans application")
    if info.get("DTPlatformName") != sdk_name or info.get("CFBundleSupportedPlatforms") != [platform_name]:
        raise ValueError("Application plist targets a different platform")
    if target == "macos":
        verify_mac_icon(contents / "Resources", info)
    if target == "simulator" and 1 not in info.get("UIDeviceFamily", []):
        raise ValueError("Simulator application does not support iPhone")
    if target == "iphoneos" and set(info.get("UIDeviceFamily", [])) != {1, 2}:
        raise ValueError("Device application must declare both iPhone and iPad")
    exe = contents / "MacOS/TundraClans" if target == "macos" else contents / "TundraClans"
    if not exe.is_file() or exe.is_symlink() or not os.access(exe, os.X_OK):
        raise ValueError("Missing or nonexecutable game binary")
    return exe


def inspect_files(app):
    entries = {}
    for entry in app.rglob("*"):
        name = entry.name.lower()
        if name in PRIVATE_NAMES or name.startswith(".env.") or name.endswith(PRIVATE_SUFFIXES):
            raise ValueError("Test, signing or private-state artifact found in application")
        mode = entry.lstat().st_mode
        if entry.is_symlink():
            link = os.readlink(entry)
            if Path(link).is_absolute() or not entry.resolve(strict=True).is_relative_to(app):
                raise ValueError("Bundle symlink points outside application")
            content = link
        elif stat.S_ISDIR(mode):
            content = None
        elif stat.S_ISREG(mode):
            with entry.open("rb") as stream:
                digest = hashlib.sha256()
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            content = digest.digest()
        else:
            raise ValueError("Unexpected special file in application")
        entries[entry.relative_to(app)] = (mode, content)
    return entries


def binary_architectures(binary, target):
    archs = subprocess.check_output(["xcrun", "lipo", "-archs", str(binary)], text=True).split()
    if not archs or len(archs) != len(set(archs)) or not set(archs) <= {"x86_64", "arm64", "arm64e"}:
        raise ValueError("Unexpected application architecture")
    for arch in archs:
        commands = subprocess.check_output(["xcrun", "vtool", "-arch", arch, "-show-build", str(binary)], text=True)
        if re.findall(r"^\s*platform\s+(\S+)\s*$", commands, re.M) != [TARGETS[target][3]]:
            raise ValueError("Executable does not target the expected Apple platform")
    return sorted(archs)


def inspect_signed_app(app, target):
    archs = binary_architectures(bundle_executable(app, target), target)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    identity = subprocess.check_output(["codesign", "--display", "--verbose=4", str(app)], stderr=subprocess.STDOUT, text=True)
    if not re.search(r"^Signature=adhoc$", identity, re.M):
        raise ValueError("QA application must have an ad-hoc signature")
    return archs, inspect_files(app)


def package(target, scratch):
    if target not in ("macos", "simulator"):
        raise ValueError("Only signed Mac and Simulator applications may be exported")
    product = scratch / TARGETS[target][5] / "TundraClans.app"
    app = product.resolve(strict=True)
    if product.is_symlink() or not app.is_relative_to(scratch.resolve(strict=True)):
        raise ValueError("Selected app must come directly from this build tree")
    return package_product(app, target, scratch / "app-zips", "QA")


def package_product(app, target, output, edition):
    if target not in ("macos", "simulator"):
        raise ValueError("Only signed Mac and Simulator applications may be exported")
    archs, original = inspect_signed_app(app, target)
    output.mkdir(exist_ok=True)
    name = "Tundra-Clans-" + TARGETS[target][4] + "-" + edition + "-" + "-".join(archs) + ".zip"
    with tempfile.TemporaryDirectory(dir=output) as temp:
        temp = Path(temp)
        archive = temp / name
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(archive)], check=True)
        extracted = temp / "readback"
        extracted.mkdir()
        subprocess.run(["ditto", "-x", "-k", str(archive), str(extracted)], check=True)
        restored = extracted / app.name
        if inspect_signed_app(restored, target) != (archs, original):
            raise ValueError("ZIP changed game contents, executable modes or links")
        archive.replace(output / name)
    return output / name


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=("macos", "simulator"))
    args = parser.parse_args()
    print(package(args.target, Path(__file__).resolve().parents[2] / ".temp/apple"))
