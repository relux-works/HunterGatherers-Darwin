#!/usr/bin/env python3
"""Exercise the offline packaged game and process restore on one explicitly selected Android device."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


APP = "org.tundraclans.game.smoke"
TEST_APP = APP + ".test"
RUNNER = "androidx.test.runner.AndroidJUnitRunner"
ARCHIVE_RUNNER = "org.tundraclans.game.ArchiveTestRunner"
NATIVE_CASE = "org.tundraclans.game.NativeTableTest#offlineTurnAndColdRestore"
ARCHIVE_CASE = "org.tundraclans.game.PackagedGameTest#offlineTurnAndRestore"
PORTABLE = Path(__file__).resolve().parents[1]
OUTPUT = PORTABLE / "android/app/build/outputs/apk"


def tool(override, subpath, name):
    if override:
        return str(Path(override).resolve(strict=True))
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if sdk:
        candidate = Path(sdk) / subpath / (name + (".exe" if os.name == "nt" else ""))
        if candidate.is_file():
            return str(candidate)
    executable = shutil.which(name)
    if executable:
        return executable
    raise ValueError(f"Provide --{name} or set ANDROID_HOME to the SDK.")


def run(argv, timeout=90):
    completed = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
    if completed.returncode:
        raise RuntimeError(completed.stderr.strip() or completed.stdout.strip() or f"Exit {completed.returncode}")
    return completed.stdout.strip()


def verify_apks(aapt, app, tests, archive=False):
    # Reject production or unrelated packages before the first installation command.
    for apk, expected in ((app, APP), (tests, TEST_APP)):
        info = run([aapt, "dump", "badging", str(apk)])
        actual = re.search(r"^package: name='([^']+)'", info, re.MULTILINE)
        if not actual or actual.group(1) != expected:
            raise ValueError(f"Expected {expected} in {apk.name}.")
        if "uses-permission: name='android.permission.INTERNET'" in info:
            raise ValueError(f"{apk.name} must be an offline-only test package.")
    manifest = run([aapt, "dump", "xmltree", str(tests), "AndroidManifest.xml"])
    wanted = ARCHIVE_RUNNER if archive else RUNNER
    blocks = re.split(r"(?m)^\s*E: instrumentation\b", manifest)[1:]
    for section in blocks:
        attributes = re.split(r"(?m)^\s*E: ", section, maxsplit=1)[0]
        fields = dict(re.findall(r'android:(name|targetPackage|targetProcesses)\([^)]*\)="([^"]+)"', attributes))
        if fields.get("name") != wanted:
            continue
        if fields.get("targetPackage") != APP:
            raise ValueError("The chosen instrumentation does not target the disposable smoke application.")
        expected_process = APP + ":archive" if archive else APP
        if fields.get("targetProcesses", APP) != expected_process:
            raise ValueError("The chosen instrumentation does not target the expected smoke process.")
        break
    else:
        raise ValueError(f"The test APK does not contain the requested instrumentation: {wanted}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True, help="exact adb serial of the dedicated emulator or lab device")
    parser.add_argument("--lab-device", action="store_true", help="explicitly select a physical lab device")
    parser.add_argument("--adb-port", type=int, help="optional private host adb server port")
    parser.add_argument("--adb", help="path to adb")
    parser.add_argument("--aapt", help="path to Android Build Tools aapt")
    parser.add_argument("--apk", type=Path, default=OUTPUT / "smoke/app-smoke.apk")
    parser.add_argument("--test-apk", type=Path, default=OUTPUT / "androidTest/smoke/app-smoke-androidTest.apk")
    parser.add_argument("--archive", action="store_true", help="Exercise the compatibility WebView instead of the native table")
    args = parser.parse_args()
    adb = [tool(args.adb, "platform-tools", "adb")]
    if args.adb_port:
        adb += ["-P", str(args.adb_port)]
    adb += ["-s", args.serial]
    aapt = tool(args.aapt, "build-tools/37.0.0", "aapt")
    app, tests = args.apk.resolve(strict=True), args.test_apk.resolve(strict=True)
    verify_apks(aapt, app, tests, args.archive)
    if run(adb + ["get-state"]) != "device":
        raise RuntimeError("The selected device is unavailable.")
    if args.archive and int(run(adb + ["shell", "getprop", "ro.build.version.sdk"])) < 26:
        raise ValueError("The archive instrumentation requires API 26+ for android:targetProcesses. Native smoke and normal archive use support API 24+.")
    is_virtual = any(run(adb + ["shell", "getprop", prop]) == "1"
                     for prop in ("ro.kernel.qemu", "ro.boot.qemu"))
    if not is_virtual and not args.lab_device:
        raise ValueError("This is not an emulator. For an explicitly dedicated physical lab device add --lab-device.")
    for apk in (app, tests):
        reply = run(adb + ["install", "-r", "-t", str(apk)], timeout=180)
        if "Success" not in reply:
            raise RuntimeError(reply or f"Could not install {apk.name}.")
    for phase in ("turn", "restore"):
        run(adb + ["shell", "am", "force-stop", APP])
        case = ARCHIVE_CASE if args.archive else NATIVE_CASE
        runner = ARCHIVE_RUNNER if args.archive else RUNNER
        output = run(adb + ["shell", "am", "instrument", "-w", "-r", "-e", "class", case,
                            "-e", "phase", phase, TEST_APP + "/" + runner], timeout=300)
        print(f"Android smoke phase {phase}\n{output}", flush=True)
        if not re.search(r"^OK \(1 tests?\)\s*$", output, re.MULTILINE):
            raise RuntimeError(f"The {phase} phase did not report one passing instrumented test.")
    print("Both offline phases passed, including a new Android process with the same saved turn.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
