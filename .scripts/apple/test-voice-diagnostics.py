#!/usr/bin/env python3
"""Verify the safe diagnostic boundary without needing Xcode or a microphone."""
import importlib.util
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("voice-check.py")
spec = importlib.util.spec_from_file_location("voice_check", SCRIPT)
voice = importlib.util.module_from_spec(spec)
spec.loader.exec_module(voice)


class VoiceDiagnosticsTests(unittest.TestCase):
    def summary(self, message):
        return {"testFailures": [{"targetName": "app-ios-voice-tests",
                                  "testIdentifierString": voice.VOICE_TEST + "()",
                                  "failureText": message}]}

    # Accept only whole enumerated XCTFail messages from this specific method.
    # Unrelated errors, additional data, and malformed summaries stay private.
    def test_exact_native_failure(self):
        for category in voice.VOICE_PROOF_ERRORS:
            for prefix in ("", "failed - ", "XCTFail failed - "):
                self.assertEqual(category, voice.proof_category(self.summary(prefix + category)))
        for text in ("unrecognized", "failed - invalidPCM: unrelated information",
                     "prefix invalidPCM", "noisyControl\nunrelated", None):
            self.assertIsNone(voice.proof_category(self.summary(text)))
        for key in ("targetName", "testIdentifierString"):
            result = self.summary("failed - noisyControl")
            result["testFailures"][0][key] = "DifferentTest"
            self.assertIsNone(voice.proof_category(result))
            del result["testFailures"][0][key]
            self.assertIsNone(voice.proof_category(result))
        for malformed in (None, {}, {"testFailures": None}, {"testFailures": [None]}):
            self.assertIsNone(voice.proof_category(malformed))

    # The visible prebuild must carry its failure status and ordinary compiler
    # output. The disposable fixture checks exclusion of unrelated environment.
    def test_prebuild_failure_is_visible_before_voice(self):
        with tempfile.TemporaryDirectory() as directory:
            command = Path(directory, "xcodebuild")
            command.write_text("#!/bin/sh\n"
                               "test -z \"$TUNDRA_ENV_CONTROL\" || exit 78\n"
                               "test \"$3\" = build-for-testing || exit 79\n"
                               "echo 'fixture compile error' >&2\nexit 65\n")
            command.chmod(0o700)
            env = dict(os.environ, PATH=directory+os.pathsep+os.environ["PATH"], TUNDRA_ENV_CONTROL="set")
            result = subprocess.run([sys.executable, "-B", str(SCRIPT), "build-for-testing",
                                     "-scheme", "apple-voice-qualification"],
                                    env=env, capture_output=True, timeout=5)
        self.assertEqual(65, result.returncode)
        self.assertIn(b"fixture compile error", result.stderr)

    # Carry only one recognized enum from a failing, private result through
    # the public reporting entry. An arbitrary XCTest message never escapes.
    def test_only_safe_category_is_forwarded(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scripts = root / "Portable/scripts"
            scripts.mkdir(parents=True)
            (scripts / "livekit.py").write_text(
                'print(\'VOICE-QA {"mode":"simulator","verdict":"fail","at":"native-test"}\')\n'
                'raise SystemExit(65)\n')
            bundle = root / "private.xcresult"
            bundle.mkdir()
            tool = root / "xcrun"
            tool.write_text("#!/bin/sh\n"
                            "test \"$1 $2 $3 $4 $5\" = 'xcresulttool get test-results summary --path' || exit 3\n"
                            "cat \"$6/summary.json\"\necho 'private tool output' >&2\n")
            tool.chmod(0o700)
            with patch.object(voice, "ROOT", root), patch.dict(os.environ, PATH=directory+os.pathsep+os.environ["PATH"]):
                for message, expected in (("failed - invalidPCM", "Apple VoiceProofError: invalidPCM\n"),
                                          ("private failure details", "")):
                    (bundle / "summary.json").write_text(json.dumps(self.summary(message)))
                    log = io.StringIO()
                    with contextlib.redirect_stderr(log), self.assertRaisesRegex(ValueError, "at native-test$"):
                        voice.qualify("simulator", root/"unused", root/"unused", root, "fixture")
                    self.assertEqual(expected, log.getvalue())

    # Bound a stuck compile and reap its actual disposable process.
    def test_prebuild_timeout_reaps_process(self):
        with tempfile.TemporaryDirectory() as directory:
            command = Path(directory, "xcodebuild")
            pid_path = Path(directory, "owned.pid")
            command.write_text("#!/bin/sh\necho $$ > \""+str(pid_path)+"\"\nexec sleep 10\n")
            command.chmod(0o700)
            with patch.dict(os.environ, PATH=directory+os.pathsep+os.environ["PATH"]):
                self.assertEqual(124, voice.build_for_testing([], timeout=0.4))
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid_path.read_text()), 0)


if __name__ == "__main__":
    unittest.main()
