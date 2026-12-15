#!/usr/bin/env python3
"""Local regression controls for the allowlisted, failure-only Mac XCUI log."""
import base64
import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from mac_ui_diagnostics import collect, MAX_BYTES, MAX_REPORTS

export = runpy.run_path(str(Path(__file__).with_name("export-windows.py")))["export"]
ID = "11111111-2222-3333-4444-555555555555"
NAME = ID + ".ips"
PRIVATE = "private-label-with-address-0x1234"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAGQAAABkCAAAAABVicqIAAAAIUlEQVR42u3BgQAAAADDoPlTX+EAVQEAAAAAAAAAAACPASd0AAEQdiWNAAAAAElFTkSuQmCC")


def fixture(process="TundraClans"):
    contents = {
        "procName": process, "procPath": "/" + PRIVATE, "incident": ID, "asi": PRIVATE,
        "exception": {"type": "EXC_CRASH", "signal": "SIGABRT", "message": PRIVATE},
        "termination": {"namespace": "SIGNAL", "indicator": PRIVATE}, "faultingThread": 1,
        "usedImages": [{"name": "AppKit"}, {"name": "TundraClans.debug.dylib"}, {"name": PRIVATE}],
        "threads": [
            {"queue": "com.apple.main-thread", "frames": [{"imageIndex": 0, "symbol": "NSMenu." + PRIVATE},
                                                         {"imageIndex": 0, "symbol": "NSMenu." + PRIVATE}]},
            {"triggered": True, "frames": [{"imageIndex": 1, "symbol": "CampTileAppearance." + PRIVATE},
                                           {"imageIndex": 2, "symbol": PRIVATE, "imageOffset": 1234}]}
        ],
    }
    return json.dumps({"bug_type": "309", "name": PRIVATE, "uuid": ID}) + "\n" + json.dumps(contents)


class MacCrashEvidenceTests(unittest.TestCase):
    # A two-object Apple report distinguishes the main and faulting threads; no raw metadata or symbol escapes.
    def test_only_structural_categories(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            for name, category in [("TundraClans","game"), ("testmanagerd","test-runner"),
                                   ("WindowServer","window-server"),(PRIVATE,"other")]:
                (folder / NAME).write_text(fixture(name))
                self.assertEqual(collect(folder), [{"status": "parsed", "process": category,
                    "exception": "EXC_CRASH", "signal": "SIGABRT", "termination": "SIGNAL",
                    "main": ["appkit-menu"], "fault": ["game-artwork", "other"]}])

    # Only the named system process and the exact Metal method from runner-images #14751
    # identify its icon-rendering signature. Unrelated graphics failures keep generic labels.
    def test_icon_service_signature(self):
        method = "+[MTLLoader sliceIDForDevice:legacyDriverVersion:airntDriverVersion:]"
        crash = json.loads(fixture("iconservicesagent").split("\n", 1)[1])
        crash["usedImages"] = [{"name": "Metal"}, {"name": "RenderBox"}, {"name": "IconServices"}]
        crash["threads"][1]["frames"] = [{"imageIndex": 0, "symbol": method},
                                          {"imageIndex": 1, "symbol": PRIVATE}, {"imageIndex": 2}]
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            for name, symbol, image, process, expected in [
                ("iconservicesagent", method, "Metal", "system-icon-agent", "metal-slice-lookup"),
                ("iconservicesagent-extra", method + PRIVATE, "Metal", "other", "graphics"),
                ("TundraClans", method, "TundraClans", "game", "game"),
            ]:
                crash["procName"] = name
                crash["usedImages"][0]["name"] = image
                crash["threads"][1]["frames"][0]["symbol"] = symbol
                (folder / NAME).write_text(json.dumps(crash))
                result = collect(folder)[0]
                self.assertEqual(result["process"], process)
                self.assertEqual(result["fault"], [expected, "icon-rendering"])

    # Truncated, oversized, malformed and non-report input has a fixed result and cannot perturb a test verdict.
    def test_bad_input_and_limits(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            for payload, status in [(b"", "unread"), (b"[", "unread"), (b'{"foo":"bar"}',"unsupported-format"),
                                    (bytes(MAX_BYTES+1), "unread"), (b"\xff", "unread")]:
                (folder / NAME).write_bytes(payload)
                self.assertEqual(collect(folder), [{"status": status}])
            malformed = {"procName": ["secret"], "exception": {"type": {}}, "faultingThread": -1,
                         "threads": [{"triggered": True, "frames": [{"imageIndex": -1}, {"imageIndex": True}]}]}
            (folder / NAME).write_text(json.dumps(malformed))
            first = collect(folder)[0]
            self.assertEqual(first["process"], "other")
            self.assertEqual(first["fault"], ["other"])
            for index in range(MAX_REPORTS+2):
                (folder / (str(index).zfill(8) + NAME[8:])).write_text(fixture())
            self.assertEqual(len(collect(folder)), MAX_REPORTS)

    # A symlinked root, links, directories, nested files, and free-form filenames never supply report data.
    def test_confinement(self):
        with tempfile.TemporaryDirectory() as root:
            parent = Path(root); folder = parent/"export"; folder.mkdir()
            outside = parent/"outside.ips"; outside.write_text(fixture())
            (folder / NAME).symlink_to(outside)
            self.assertEqual(collect(folder), [{"status":"unread"}])
            (folder / NAME).unlink()
            os.link(outside, folder / NAME)
            self.assertEqual(collect(folder), [{"status":"unread"}])
            (folder / NAME).unlink()
            (folder / NAME).mkdir()
            (folder / NAME / NAME).write_text(fixture())
            (folder / "private.ips").write_text(fixture())
            self.assertEqual(collect(folder), [{"status":"unread"}])
            (parent / "alias").symlink_to(folder, target_is_directory=True)
            self.assertEqual(collect(parent / "alias"), [{"status":"unread"}])

    # The normal exporter keeps only allowed PNGs. The same failure on iOS, or success on macOS, emits no new facts.
    def test_exporter_boundary(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root); result = root/"test.xcresult"; dest=root/"windows"
            arguments=[]
            def exported(command, **kwargs):
                arguments.append(kwargs)
                tmp=Path(command[-1])
                (tmp/NAME).write_text(fixture())
                (tmp/"window.png").write_bytes(PNG)
                attachments = [{"suggestedHumanReadableName": PRIVATE, "exportedFileName": NAME}]
                for platform in ("macos", "ios"):
                    attachments.append({"suggestedHumanReadableName": "tundra-window-" + platform + "-home",
                                        "exportedFileName": "window.png"})
                (tmp/"manifest.json").write_text(json.dumps([{"attachments": attachments}]))
            with patch("subprocess.run", side_effect=exported):
                for group, success, logged in [("macos-local",False,True),("ios-local",False,False),("macos-local",True,False)]:
                    with self.subTest(group=group, success=success), contextlib.redirect_stdout(io.StringIO()) as out:
                        if success:
                            with self.assertRaisesRegex(ValueError, "Missing game windows"):export(result,dest,group,success)
                        else:export(result,dest,group,success)
                        self.assertEqual("Mac UI crash evidence" in out.getvalue(),logged)
                        self.assertNotIn(PRIVATE,out.getvalue())
                        self.assertNotIn(ID,out.getvalue())
                        self.assertEqual(arguments[-1]["stdout"], subprocess.DEVNULL if logged else None)
                        self.assertEqual(arguments[-1]["stderr"], subprocess.DEVNULL if logged else None)
                        self.assertTrue(all(p.suffix == ".png" for p in dest.iterdir()))
                        self.assertEqual((dest / (group.split("-")[0] + "-home.png")).read_bytes(), PNG)


if __name__ == "__main__":
    unittest.main()
