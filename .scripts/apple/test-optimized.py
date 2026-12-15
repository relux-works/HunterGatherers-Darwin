#!/usr/bin/env python3
"""Contract controls for Release qualification. The native job also checks actual Xcode outputs."""

import plistlib
from pathlib import Path
import runpy
import shutil
import tempfile
import unittest
from unittest.mock import patch

verify = runpy.run_path(str(Path(__file__).with_name("optimized-build.py")))


class QualificationTests(unittest.TestCase):
    # Real asset bytes are required at the native Mac and device bundle paths, including the clue resource.
    def test_painted_clues_are_sealed_on_both_platforms(self):
        source = verify["ROOT"]
        originals = ["Specs/tile_db.json", "Specs/tile_db_new.json", "Specs/first_light_anchors.json",
                     "Portable/visuals/valley.webp", "HunterGatherers-iOS/App/Assets/painted-clues.json",
                     "Portable/atelier/anchors.json", "Portable/atelier-clues.json"]
        for target in ("macos", "iphoneos"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as temp:
                app = Path(temp, "table.app")
                directory = app / "Contents/Resources" if target == "macos" else app
                directory.mkdir(parents=True)
                for original in originals:
                    shutil.copyfile(source / original, directory / Path(original).name)
                self.assertEqual(verify["sealed_resources"](app, target, source), directory)
                for name in ("painted-clues.json", "atelier-clues.json", "anchors.json"):
                    clues = directory / name
                    original = clues.read_bytes()
                    clues.write_bytes(original + b"\n")
                    with self.assertRaisesRegex(ValueError, "resource differs: .*" + name):
                        verify["sealed_resources"](app, target, source)
                    clues.unlink()
                    with self.assertRaisesRegex(ValueError, "Missing packaged game resource: .*" + name):
                        verify["sealed_resources"](app, target, source)
                    clues.write_bytes(original)

    # A missing seasonal tile, clan figure, camp frame or preview animal fails release qualification.
    def test_atelier_names(self):
        names = verify["ATELIER"]["expected"]({"START_01"})
        rows = [{"Name": f"Atelier/{group}/{name}"} for group, name in names]
        self.assertEqual(verify["validate_atelier"](rows, {"START_01"}), 97)
        for missing in ("Atelier/snow/START_01", "Atelier/tokens/aurora-hut-violet",
                        "Atelier/wildlife/ochre-fish", "Atelier/overlays/winter-camp"):
            with self.assertRaisesRegex(ValueError, missing):
                verify["validate_atelier"]([r for r in rows if r["Name"] != missing], {"START_01"})

    # Reject Debug, wrong native destinations and any request for a developer team/signature.
    def test_build_settings(self):
        for target, (scheme, sdk, _, required) in verify["TARGETS"].items():
            settings = {"CONFIGURATION": "Release", "PLATFORM_NAME": sdk, "SWIFT_OPTIMIZATION_LEVEL": "-Osize",
                        "ARCHS": " ".join(sorted(required)), "CODE_SIGN_IDENTITY": "-" if target == "macos" else "",
                        "CODE_SIGN_ENTITLEMENTS": str(verify["ROOT"] / verify["LOCAL"]), "CODE_SIGNING_ALLOWED": "NO"}
            def check(**updates):
                return verify["read_settings"]([{"target": scheme, "buildSettings": settings | updates}], target)
            self.assertEqual(check(), settings)
            for updates in ({"CONFIGURATION": "Debug"}, {"PLATFORM_NAME": "iphonesimulator"},
                            {"SWIFT_OPTIMIZATION_LEVEL": "-Onone"}, {"ENABLE_DEBUG_DYLIB": "YES"},
                            {"ARCHS": "i386"}, {"ENABLE_TESTABILITY": "YES"}, {"SWIFT_ACTIVE_COMPILATION_CONDITIONS": "Debug"},
                            {"DEVELOPMENT_TEAM": "synthetic"}):
                with self.subTest(target=target, updates=updates), self.assertRaises(ValueError):
                    check(**updates)
            with self.assertRaises(ValueError):
                check(**({"CODE_SIGN_ENTITLEMENTS": "/invalid.entitlements"} if target == "macos" else {"CODE_SIGNING_ALLOWED": "YES"}))

    # A universal main binary cannot hide a missing architecture in a nested framework.
    def test_nested_binaries_and_debug_artifacts(self):
        with tempfile.TemporaryDirectory() as temp:
            bundle = Path(temp, "TundraClans.app")
            for name in ("Contents/MacOS/TundraClans", "Contents/Frameworks/LiveKitWebRTC.framework/LiveKitWebRTC",
                         "Contents/Frameworks/RustLiveKitFFI.framework/RustLiveKitFFI"):
                p = bundle / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(bytes.fromhex("cffaedfe"))
            def inspect(path, target):
                return ["arm64", "x86_64"]
            result = verify["verify_binaries"](bundle, "macos", inspect)
            self.assertEqual(len(result), 3)
            def thin_nested(path, target):
                return ["arm64"] if path.name == "LiveKitWebRTC" else inspect(path, target)
            with self.assertRaisesRegex(ValueError, "Wrong executable slices in .*LiveKitWebRTC"):
                verify["verify_binaries"](bundle, "macos", thin_nested)
            (bundle / "__preview.dylib").touch()
            with self.assertRaisesRegex(ValueError, "Debug or XCTest"):
                verify["verify_binaries"](bundle, "macos", inspect)

    # The physical SDK and simulator share an arm64 CPU type. The actual Mach-O load
    # command must agree independently of what an app plist or lipo architecture claims.
    def test_device_load_command(self):
        inspect = verify["PACK"]["binary_architectures"]
        def commands(platform):
            return ["arm64\n", f"Load command 9\n cmd LC_BUILD_VERSION\n platform {platform}\n minos 17.0\n"]
        with patch("subprocess.check_output", side_effect=commands("IOS")):
            self.assertEqual(inspect(Path("TundraClans"), "iphoneos"), ["arm64"])
        with patch("subprocess.check_output", side_effect=commands("IOSSIMULATOR")):
            with self.assertRaisesRegex(ValueError, "expected Apple platform"):
                inspect(Path("TundraClans"), "iphoneos")

    # Qualification permits only the local sandbox's reviewed capabilities on either signed slice.
    def test_entitlements(self):
        expected = {"com.apple.security.app-sandbox": True}
        self.assertTrue(verify["is_adhoc"]("Executable=TundraClans\nSignature=adhoc\nTeamIdentifier=not set\n"))
        self.assertFalse(verify["is_adhoc"]("Executable=TundraClans\nAuthority=Developer ID Application\n"))
        self.assertFalse(verify["is_adhoc"]("Signature=adhoc\nAuthority=unexpected\n"))
        verify["verify_entitlements"](expected, expected)
        for actual in ({}, expected | {"com.apple.security.get-task-allow": True},
                       expected | {"com.apple.security.application-groups": ["synthetic"]}):
            with self.assertRaisesRegex(ValueError, "sandbox entitlements"):
                verify["verify_entitlements"](actual, expected)

    # A name collision between old and new decks cannot cover a stripped asset namespace.
    def test_compiled_paintings(self):
        names = ["TILES_DAWN/START_01", "TILES_TUNDRA/START_01", "TILES_TUNDRA_DETAIL/START_01",
                 "TILES_ILLUSTRATED/START_01", "TILES_DEBUG_SVG1/START_01", "TILES_RASTER/START_01_384"]
        rows = [{"Name": name} for name in names]
        self.assertEqual(verify["validate_assets"](rows, {"START_01"}, {"START_01"}), 6)
        with self.assertRaisesRegex(ValueError, "Missing compiled.*TILES_DAWN"):
            verify["validate_assets"](rows[1:], {"START_01"}, {"START_01"})

    # A simulator with the same CPU architecture cannot pass the device identity check or be exported as a device ZIP.
    def test_device_bundle(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            app = root / "TundraClans.app"
            app.mkdir()
            info = {"CFBundlePackageType": "APPL", "CFBundleIdentifier": "do.waio.hg.app-ios",
                    "CFBundleExecutable": "TundraClans", "DTPlatformName": "iphoneos",
                    "CFBundleSupportedPlatforms": ["iPhoneOS"], "UIDeviceFamily": [1, 2]}
            p = app / "Info.plist"
            p.write_bytes(plistlib.dumps(info))
            exe = app / "TundraClans"
            exe.touch(mode=0o755)
            self.assertEqual(verify["PACK"]["bundle_executable"](app, "iphoneos"), exe)
            p.write_bytes(plistlib.dumps(info | {"DTPlatformName": "iphonesimulator"}))
            with self.assertRaisesRegex(ValueError, "different platform"):
                verify["PACK"]["bundle_executable"](app, "iphoneos")
            with self.assertRaisesRegex(ValueError, "Only signed Mac and Simulator"):
                verify["PACK"]["package_product"](app, "iphoneos", root, "Optimized")


if __name__ == "__main__":
    unittest.main()
