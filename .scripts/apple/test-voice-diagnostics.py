#!/usr/bin/env python3
"""Verify the safe diagnostic boundary without needing Xcode or a microphone."""
import importlib.util
import contextlib
import io
import json
import os
import signal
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
                               "test \"$GIT_TERMINAL_PROMPT\" = 0 || exit 77\n"
                               "test \"$GIT_CONFIG_COUNT\" = 1 || exit 76\n"
                               "test \"$GIT_CONFIG_KEY_0\" = 'url.https://github.com/.insteadOf' || exit 76\n"
                               "test \"$GIT_CONFIG_VALUE_0\" = 'git@github.com:' || exit 76\n"
                               "test \"$3\" = build-for-testing || exit 79\n"
                               "echo 'fixture compile error' >&2\nexit 65\n")
            command.chmod(0o700)
            env = dict(os.environ, PATH=directory+os.pathsep+os.environ["PATH"], TUNDRA_ENV_CONTROL="set",
                       GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0="url.https://github.com/.insteadOf",
                       GIT_CONFIG_VALUE_0="git@github.com:")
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

    # Only recognized milestones can leave the child. Arbitrary error text, fake stage suffixes
    # and additional fields such as a browser URL cannot appear in the runner output.
    def test_browser_startup_reports_only_fixed_stages(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scripts = root / "Portable/scripts"
            scripts.mkdir(parents=True)
            for label, expected in (("source-browser-launch", "source-browser-launch"), ("browser-cleanup", "browser-cleanup"),
                                    ("source-sdk-load", "source-sdk-load"), ("source-webhook", "source-webhook"),
                                    ("source-ice PRIVATE", "fixture"), ("source-unknown", "fixture")):
                row = json.dumps({"mode": "positive", "verdict": "fail", "at": label, "extra": "PRIVATE"})
                (scripts / "livekit.py").write_text("print(" + repr("VOICE-QA " + row) + ")\nraise SystemExit(1)\n")
                with patch.object(voice, "ROOT", root), self.assertRaises(ValueError) as failure:
                    voice.qualify("positive", root/"unused", root/"unused", root, "")
                self.assertEqual(str(failure.exception), "positive qualification failed at " + expected)

    # Bound a stuck compile and reap its actual disposable process.
    def test_prebuild_timeout_reaps_process(self):
        with tempfile.TemporaryDirectory() as directory:
            command = Path(directory, "xcodebuild")
            pid_path = Path(directory, "owned.pid")
            command.write_text("#!/bin/sh\necho $$ > \""+str(pid_path)+"\"\nexec sleep 10\n")
            command.chmod(0o700)
            output = io.StringIO()
            with patch.dict(os.environ, PATH=directory+os.pathsep+os.environ["PATH"]), contextlib.redirect_stderr(output):
                self.assertEqual(124, voice.build_for_testing([], timeout=0.4))
            self.assertEqual(output.getvalue(), "Apple voice build-for-testing timed out.\n")
            with self.assertRaises(ProcessLookupError):
                os.kill(int(pid_path.read_text()), 0)


class SimulatorReadinessTests(unittest.TestCase):
    serial = "00000000-0000-4000-8000-000000000001"
    other = "00000000-0000-4000-8000-000000000002"
    runtime = "com.apple.CoreSimulator.SimRuntime.iOS-26-0"
    device_type = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.scratch = self.root / "ui.A1b2C3"
        self.scratch.mkdir()
        (self.scratch / "template").write_text(self.runtime + "\n" + self.device_type + "\n")
        # A real subprocess exercises argument selection, bounded calls, scrubbed environment
        # and suppressed device output. The transcript contains only synthetic simulator rows.
        tool = self.root / "xcrun"
        tool.write_text("#!" + sys.executable + "\n" + """
import json, os, subprocess, sys, time
from pathlib import Path
root = Path(__file__).parent
argv = sys.argv[1:]
with (root / "calls").open("a") as calls:
    calls.write(json.dumps(argv) + "\\n")
steps = root / "steps"
plan = json.loads(steps.read_text())
args, response, status, delay = plan.pop(0)
steps.write_text(json.dumps(plan))
if argv != ["simctl", *args] or os.environ.get("TUNDRA_ENV_CONTROL"):
    sys.exit(71)
print("private simulator details", file=sys.stderr)
if (root / "retain-stdout").exists() and args[0] == "list" and not (root / "holder.pid").exists():
    helper = subprocess.Popen([sys.executable, "-c", "import signal; signal.alarm(20); signal.pause()"],
                              stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    (root / "holder.pid").write_text(str(helper.pid))
time.sleep(delay)
print(json.dumps(response))
sys.exit(status)
""")
        tool.chmod(0o700)

    def device(self, state="Booted", **changes):
        return dict({"udid": self.serial, "name": "Tundra Clans QA " + self.scratch.name,
                     "deviceTypeIdentifier": self.device_type, "isAvailable": True, "state": state}, **changes)

    def inventory(self, *devices, runtime=None):
        return [["list", "devices", "-j"], {"devices": {runtime or self.runtime: list(devices)}}, 0, 0]

    def boot(self, status=0, delay=0):
        return [["bootstatus", self.serial, "-b"], "private boot output", status, delay]

    def exercise(self, steps, failure=None, timeout=5):
        (self.root / "steps").write_text(json.dumps(steps))
        (self.root / "calls").write_text("")
        with patch.dict(os.environ, PATH=str(self.root) + os.pathsep + os.environ["PATH"], TUNDRA_ENV_CONTROL="set"):
            if failure:
                with self.assertRaisesRegex(voice.SimulatorReadinessError, failure):
                    voice.ready_simulator(self.scratch, self.serial, timeout=timeout)
            else:
                voice.ready_simulator(self.scratch, self.serial, timeout=timeout)
        calls = [json.loads(v) for v in (self.root / "calls").read_text().splitlines()]
        self.assertEqual(calls, [["simctl", *step[0]] for step in steps])

    # Shutdown, starting and already-booted phones must all finish the service-readiness
    # barrier. An unrelated booted iPhone is never targeted. Revalidate after the barrier.
    def test_only_the_named_phone_is_booted_and_rechecked(self):
        other = self.device(udid=self.other, name="Unrelated iPhone")
        for state in ("Shutdown", "Booting", "Booted"):
            with self.subTest(state=state):
                self.exercise([self.inventory(other, self.device(state)), self.boot(), self.inventory(self.device())])
        self.exercise([self.inventory(self.device("Shutting Down")), self.inventory(self.device("Shutdown")),
                       self.boot(), self.inventory(self.device())])
        self.exercise([self.inventory(self.device()), self.boot(status=1), self.inventory(self.device("Shutdown")),
                       self.boot(), self.inventory(self.device())])

    # A missing/duplicated UUID, wrong name, platform, type, availability or unknown state
    # cannot authorize a boot. A changed identity after boot cannot authorize the audio fixture.
    def test_foreign_or_ambiguous_simulator_is_refused(self):
        for listing, message in (
            (self.inventory(self.device(udid=self.other)), "exactly one"),
            (self.inventory(self.device(), self.device()), "exactly one"),
            (self.inventory(self.device(name="Tundra Clans QA ui.other1")), "not this run"),
            (self.inventory(self.device(deviceTypeIdentifier=self.device_type + "-Pro")), "not this run"),
            (self.inventory(self.device(), runtime="com.apple.CoreSimulator.SimRuntime.tvOS-26-0"), "not this run"),
            (self.inventory(self.device(isAvailable=False)), "not this run"),
            (self.inventory(self.device(isAvailable=None)), "not this run"),
            (self.inventory(self.device("Creating")), "unexpected state"),
        ):
            with self.subTest(message=message):
                self.exercise([listing], message)
        self.exercise([self.inventory(self.device("Shutdown")), self.boot(),
                       self.inventory(self.device(name="Private device"))], "not this run")

    # A zero exit without the Booted readback is insufficient, and a stalled boot is bounded.
    def test_boot_must_finish_and_produce_a_booted_device(self):
        self.exercise([self.inventory(self.device("Booting")), self.boot(), self.inventory(self.device("Booting")),
                       self.boot(), self.inventory(self.device("Shutdown"))], "did not become ready")
        self.exercise([self.inventory(self.device("Shutdown")), self.boot(delay=5)], "Timed out.*boot services", timeout=1)
        stalled = self.inventory(self.device("Shutdown"))
        stalled[3] = 5
        self.exercise([self.inventory(self.device("Shutting Down")), stalled], "Timed out.*shutdown transition", timeout=1.5)

    # A cold seven-minute allowance covers slow inventories and a multi-minute service startup.
    # Virtual elapsed time feeds the real deadline calculation; exhaustion must name its barrier.
    def test_cold_budget_and_barrier_diagnostics(self):
        steps = [self.inventory(self.device("Shutdown")), self.boot(), self.inventory(self.device())]
        for durations, failure in (
            ((35, 245, 95), None),
            ((65, 245, 95), None),
            ((421,), "initial inventory"),
            ((35, 400), "boot services"),
            ((35, 365, 25), "post-boot inventory"),
        ):
            with self.subTest(durations=durations):
                now = 0.0
                calls = []

                def complete(command, *, timeout, stdout, **_):
                    nonlocal now
                    i = len(calls)
                    calls.append(command[2:])
                    self.assertEqual(command[2:], steps[i][0])
                    elapsed = durations[i]
                    now += min(elapsed, timeout)
                    if elapsed > timeout:
                        raise subprocess.TimeoutExpired(command, timeout)
                    data = json.dumps(steps[i][1]).encode()
                    if stdout not in (subprocess.PIPE, subprocess.DEVNULL):
                        stdout.write(data)
                        stdout.flush()
                    return subprocess.CompletedProcess(command, 0, data if stdout == subprocess.PIPE else None, b"")

                with patch.object(voice.time, "monotonic", lambda: now), patch.object(voice.subprocess, "run", complete):
                    if failure:
                        with self.assertRaisesRegex(voice.SimulatorReadinessError, "Timed out.*" + failure):
                            voice.ready_simulator(self.scratch, self.serial)
                    else:
                        voice.ready_simulator(self.scratch, self.serial)
                self.assertEqual(len(calls), len(durations))

    # A helper retaining inventory stdout cannot hold a completed xcrun invocation open.
    def test_inventory_finishes_while_inherited_stdout_remains_open(self):
        (self.root / "retain-stdout").touch()
        pid_file = self.root / "holder.pid"
        try:
            self.exercise([self.inventory(self.device("Shutdown")), self.boot(), self.inventory(self.device())], timeout=3)
            os.kill(int(pid_file.read_text()), 0)
        finally:
            if pid_file.exists():
                with contextlib.suppress(ProcessLookupError):
                    os.kill(int(pid_file.read_text()), signal.SIGTERM)
        self.assertEqual(list(self.scratch.iterdir()), [self.scratch / "template"])

    # Even well-formed JSON cannot exceed the private inventory read limit or authorize a boot.
    def test_oversized_inventory_is_rejected_and_discarded(self):
        listing = self.inventory(self.device())
        listing[1]["padding"] = "x" * (4 * 1024 * 1024)
        self.exercise([listing], "Could not verify the simulator initial inventory")
        self.assertEqual(list(self.scratch.iterdir()), [self.scratch / "template"])

    # Never send a simctl command for an alias, a non-fixture directory or a tablet template.
    def test_exact_identity_inputs_are_required(self):
        with patch.object(voice.subprocess, "run") as process:
            for serial, directory in (("booted", self.scratch), (self.serial, self.root)):
                with self.assertRaises(voice.SimulatorReadinessError):
                    voice.ready_simulator(directory, serial)
            (self.scratch / "template").write_text(self.runtime + "\ncom.apple.CoreSimulator.SimDeviceType.iPad-Pro\n")
            with self.assertRaisesRegex(voice.SimulatorReadinessError, "iPhone simulator template"):
                voice.ready_simulator(self.scratch, self.serial)
            process.assert_not_called()


if __name__ == "__main__":
    unittest.main()
