#!/usr/bin/env python3
"""Qualify the loopback browser audio source or its decoded output on a disposable iPhone."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
BOTTLE_SHA = "a1fc2842ea39d6999ad14bb7ff6f46d0d925d3ee2cc82c486761ae66a7ce3c8d"
VOICE_TEST = "AppleReceiveOnlyVoiceTests/testDecodesBrowserTonesAfterSilentControl"
# AppleReceiveOnlyVoiceTests.swift calls XCTFail with VoiceProofError.rawValue.
# Only these public diagnostic categories may cross the live test boundary.
VOICE_PROOF_ERRORS = frozenset({
    "simulatorRequired", "missingLocalFixture", "microphoneAlreadyAuthorized", "unexpectedPermissionChange",
    "admissionFailed", "incorrectRoster", "inputNotDisabled", "connectionFailed", "waitExpired",
    "invalidPCM", "noisyControl", "chatFailed", "missingBrowserReceipt", "cleanupFailed", "timedOut",
})


class PublicBlobRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if redirected:
            if not redirected.full_url.startswith("https://"):
                raise ValueError("Insecure bottle redirect")
            redirected.remove_header("Authorization")
        return redirected


def darwin_server(folder):
    # Homebrew's arm64_tahoe bottle, formula livekit 1.14.0 at blob
    # 8065c2c991e2514dfc32363a4a384d781b552ce4. Fetching by immutable
    # digest keeps future Homebrew updates out of this qualification.
    opener = urllib.request.build_opener(PublicBlobRedirect)
    auth = "https://ghcr.io/token?service=ghcr.io&scope=repository%3Ahomebrew%2Fcore%2Flivekit%3Apull"
    with opener.open(auth, timeout=15) as result:
        token = json.load(result)["token"]
    blob = "https://ghcr.io/v2/homebrew/core/livekit/blobs/sha256:" + BOTTLE_SHA
    request = urllib.request.Request(blob, headers={"Authorization": "Bearer " + token})
    bottle = folder / "livekit.bottle"
    digest = hashlib.sha256()
    deadline = time.monotonic() + 75
    with opener.open(request, timeout=35) as result, bottle.open("wb") as target:
        for chunk in iter(lambda: result.read(1024 * 1024), b""):
            if target.tell() > 128*1024*1024 or time.monotonic() > deadline:
                raise ValueError("Bottle download exceeded its bound")
            digest.update(chunk)
            target.write(chunk)
    if digest.hexdigest() != BOTTLE_SHA:
        raise ValueError("Unexpected Homebrew bottle digest")
    binary = folder / "livekit-server"
    with tarfile.open(bottle, "r:*") as archive:
        member = archive.getmember("livekit/1.14.0/bin/livekit-server")
        if not member.isfile():
            raise ValueError("Missing server executable")
        with archive.extractfile(member) as source, binary.open("wb") as target:
            shutil.copyfileobj(source, target)
    binary.chmod(0o700)
    return binary


def clean_environment():
    names = ("PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL",
             "DEVELOPER_DIR", "XDG_CACHE_HOME", "XDG_CONFIG_HOME")
    return {name: os.environ[name] for name in names if name in os.environ}


class SimulatorReadinessError(ValueError):
    """Only fixed, non-private readiness diagnostics cross the qualification boundary."""


def ready_simulator(scratch, serial, timeout=7 * 60, *, report=None):
    if not re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", serial):
        raise SimulatorReadinessError("Expected the disposable iPhone Simulator UUID.")
    if not re.fullmatch(r"ui\.[a-zA-Z0-9]{6}", scratch.name):
        raise SimulatorReadinessError("Expected this run's disposable simulator directory.")
    try:
        # check-mac.sh records these before creating the named device from its template.
        runtime, device_type = (scratch / "template").read_text().splitlines()
    except (OSError, ValueError):
        raise SimulatorReadinessError("The disposable simulator template is unavailable.") from None
    if not runtime.startswith("com.apple.CoreSimulator.SimRuntime.iOS-") or not device_type.startswith(
        "com.apple.CoreSimulator.SimDeviceType.iPhone-"
    ):
        raise SimulatorReadinessError("Expected an iOS iPhone simulator template.")
    deadline = time.monotonic() + timeout

    def remaining(barrier):
        seconds = deadline - time.monotonic()
        if seconds <= 0:
            raise SimulatorReadinessError(f"Timed out during iPhone simulator {barrier}.")
        return seconds

    def simctl(arguments, barrier, stdout=subprocess.DEVNULL):
        try:
            return subprocess.run(
                ["xcrun", "simctl", *arguments], env=clean_environment(),
                stdout=stdout, stderr=subprocess.DEVNULL, timeout=remaining(barrier), check=False,
            )
        except subprocess.TimeoutExpired:
            raise SimulatorReadinessError(f"Timed out during iPhone simulator {barrier}.") from None
        except OSError:
            raise SimulatorReadinessError(f"Could not run simctl during iPhone simulator {barrier}.") from None

    def state(barrier):
        try:
            # A CoreSimulator helper can inherit stdout beyond xcrun's lifetime. Wait for the
            # direct process, then read the unlinked private file independently of its writer.
            with tempfile.TemporaryFile(dir=scratch) as listing:
                result = simctl(["list", "devices", "-j"], barrier, stdout=listing)
                size = os.fstat(listing.fileno()).st_size
                if result.returncode or not 0 < size <= 4 * 1024 * 1024:
                    raise ValueError
                data = os.pread(listing.fileno(), size + 1, 0)
                if len(data) != size:
                    raise ValueError
            devices = json.loads(data)["devices"]
            if not isinstance(devices, dict) or not all(isinstance(group, list) for group in devices.values()):
                raise ValueError
            matches = [(key, d) for key, group in devices.items() for d in group
                       if isinstance(d, dict) and isinstance(d.get("udid"), str) and d["udid"].upper() == serial.upper()]
        except SimulatorReadinessError:
            raise
        except (OSError, ValueError, KeyError, TypeError):
            raise SimulatorReadinessError(f"Could not verify the simulator {barrier}.") from None
        if len(matches) != 1:
            raise SimulatorReadinessError("Expected exactly one simulator with this run's UUID.")
        key, device = matches[0]
        if (key != runtime or device.get("name") != "Tundra Clans QA " + scratch.name
                or device.get("deviceTypeIdentifier") != device_type or device.get("isAvailable") is not True):
            raise SimulatorReadinessError("The selected simulator is not this run's available iPhone.")
        status = device.get("state")
        if status not in ("Booted", "Booting", "Shutdown", "Shutting Down"):
            raise SimulatorReadinessError("The disposable iPhone Simulator has an unexpected state.")
        remaining(barrier)
        return status

    status = state("initial inventory")
    if report:
        report("Apple voice: initial simulator identity verified.")
    # Xcode can shut down a destination after its UI suite. bootstatus -b waits for
    # system services and boots a stopped device. Never target a default or an alias.
    for _ in range(2):
        while status == "Shutting Down":
            time.sleep(min(0.5, remaining("shutdown transition")))
            status = state("shutdown transition")
        boot = simctl(["bootstatus", serial, "-b"], "boot services")
        if report and not boot.returncode:
            report("Apple voice: boot services completed; checking final simulator inventory.")
        status = state("post-boot inventory")
        if boot.returncode == 0 and status == "Booted":
            return
    raise SimulatorReadinessError("The disposable iPhone Simulator did not become ready.")


def stop_command(child):
    if child.poll() is not None:
        return
    try:
        os.killpg(child.pid, signal.SIGTERM)
    except ProcessLookupError:
        child.wait()
        return
    try:
        child.wait(timeout=8)
    except subprocess.TimeoutExpired:
        os.killpg(child.pid, signal.SIGKILL)
        child.wait()


def build_for_testing(arguments, timeout=900):
    # check-mac.sh supplies its ordinary project, configuration, simulator and
    # package-cache arguments. No SFU, voice seat, or grant exists at this point.
    cmd = ["xcodebuild", *arguments, "build-for-testing"]
    env = clean_environment()
    env["GIT_TERMINAL_PROMPT"] = "0"
    # Preserve only the public SSH-to-HTTPS rewrite explicitly set by
    # check-mac.sh, never inherited Git headers or arbitrary configuration.
    public_git = {"GIT_CONFIG_COUNT":"1", "GIT_CONFIG_KEY_0":"url.https://github.com/.insteadOf",
                  "GIT_CONFIG_VALUE_0":"git@github.com:"}
    if all(os.environ.get(key) == value for key, value in public_git.items()):
        env.update(public_git)
    child = subprocess.Popen(cmd, cwd=ROOT, env=env, start_new_session=True)
    try:
        return child.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        print("Apple voice build-for-testing timed out.", file=sys.stderr, flush=True)
        return 124
    finally:
        stop_command(child)


def proof_category(summary):
    if not isinstance(summary, dict) or not isinstance(summary.get("testFailures"), list):
        return None
    for failure in summary["testFailures"]:
        if not isinstance(failure, dict):
            continue
        if failure.get("targetName") != "app-ios-voice-tests":
            continue
        if failure.get("testIdentifierString") not in (VOICE_TEST, VOICE_TEST+"()"):
            continue
        message = failure.get("failureText")
        if not isinstance(message, str):
            continue
        for prefix in ("", "failed - ", "XCTFail failed - "):
            if message.startswith(prefix) and message[len(prefix):] in VOICE_PROOF_ERRORS:
                return message[len(prefix):]
    return None


def native_diagnostic(bundle):
    if not bundle.is_dir():
        return None
    try:
        result = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                 "--path", str(bundle)], env=clean_environment(), timeout=8,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if result.returncode == 0 and len(result.stdout) <= 1024 * 1024:
            return proof_category(json.loads(result.stdout))
    except (OSError, ValueError, UnicodeError, subprocess.TimeoutExpired):
        pass
    return None


def qualify(mode, binary, browser, directory, simulator):
    command = [sys.executable, "-B", str(ROOT / "Portable/scripts/livekit.py"),
               "--binary", str(binary), "test", "--", "node",
               str(ROOT / ".scripts/apple/voice-fixture.mjs"), mode, str(browser or ""),
               str(directory), simulator]
    environment = clean_environment()
    if "PLAYWRIGHT_BROWSERS_PATH" in os.environ:
        environment["PLAYWRIGHT_BROWSERS_PATH"] = os.environ["PLAYWRIGHT_BROWSERS_PATH"]
    child = subprocess.Popen(command, cwd=ROOT, env=environment, start_new_session=True,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        stdout, _ = child.communicate(timeout=460 if mode == "simulator" else 240)
    finally:
        stop_command(child)
    # Never export arbitrary child, browser, Xcode or SFU output.
    rows = [json.loads(line[9:]) for line in stdout.splitlines() if line.startswith("VOICE-QA ")]
    expected = dict(mode=mode, verdict="pass", sourceTracks=1, listenerTracks=0, silence=True,
                    sequence=mode != "silent", departure=True)
    if child.returncode or rows != [expected]:
        stages = {"source-start", "listener-join", "silent-window", "decoded-window",
                  "listener-leave", "listener-published", "unexpected-seat", "unexpected-media-seat",
                  "native-test", "native-exit", "media-evidence", "browser-exit", "browser-cleanup", "child-launch",
                  "peer", "setup", "cancelled"}
        role_stage = re.compile(r"(listener|source)-(table|grant|membership|subscribe|receipt|silent-control|decoded-signal|transport|sdk|browser-launch|browser-context|navigation|page-module|activation|audio-context|sdk-load|config|admission|signaling|publication|ice|webhook)")
        at = next((r.get("at") for r in rows if r.get("at") in stages or role_stage.fullmatch(str(r.get("at")))), "fixture")
        if mode == "simulator" and at == "native-test":
            category = native_diagnostic(directory / "private.xcresult")
            if category:
                print("Apple VoiceProofError: "+category, file=sys.stderr, flush=True)
        raise ValueError(f"{mode} qualification failed at {at}")
    print("Apple voice qualification " + json.dumps(expected, sort_keys=True), flush=True)


def main():
    if sys.argv[1:2] == ["build-for-testing"]:
        raise SystemExit(build_for_testing(sys.argv[2:]))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("simulator", "browser", "linux"))
    parser.add_argument("--scratch", type=Path, required=True, help="existing private disposable directory")
    parser.add_argument("--simulator", default="", help="UUID of the iPhone created by check-mac.sh")
    parser.add_argument("--browser", type=Path, help="optional existing local Linux qualification launcher")
    parser.add_argument("--binary", type=Path, help="existing local SFU for Linux controls")
    args = parser.parse_args()
    if not args.scratch.is_absolute() or not args.scratch.is_dir():
        parser.error("--scratch must be an existing absolute directory")
    cache = Path(os.environ.get("PLAYWRIGHT_BROWSERS_PATH", ""))
    if (not args.browser or "PLAYWRIGHT_BROWSERS_PATH" in os.environ) and not (cache.is_absolute() and cache.is_dir()):
        parser.error("Set PLAYWRIGHT_BROWSERS_PATH to the installed private browser cache.")
    with tempfile.TemporaryDirectory(prefix="voice.", dir=args.scratch) as temporary:
        folder = Path(temporary)
        if args.mode == "simulator" or (args.mode == "browser" and platform.system() == "Darwin"):
            if platform.system() != "Darwin" or platform.machine() != "arm64" or args.binary or args.browser:
                parser.error("Use an arm64 macOS runner with the pinned Playwright shell.")
            if args.mode == "simulator":
                ready_simulator(args.scratch, args.simulator, report=lambda message: print(message, flush=True))
                print("Apple voice: disposable simulator confirmed Booted.", flush=True)
            elif args.simulator:
                parser.error("Browser qualification does not use a simulator.")
            browser = None
            binary = darwin_server(folder)
            modes = ("simulator",) if args.mode == "simulator" else ("positive", "silent")
        else:
            if platform.system() != "Linux" or not args.binary or args.simulator:
                parser.error("Linux browser controls need --binary.")
            binary = args.binary.resolve(strict=True)
            browser = args.browser.resolve(strict=True) if args.browser else None
            modes = ("positive", "silent")
        for mode in modes:
            with tempfile.TemporaryDirectory(prefix=mode+".",dir=folder) as working:
                qualify(mode,binary,browser,Path(working),args.simulator)


if __name__ == "__main__":
    def interrupt(_signum, _frame):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, interrupt)
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("Audio qualification interrupted.")
    except SimulatorReadinessError as error:
        sys.exit(str(error))
    except (OSError,ValueError,KeyError,tarfile.TarError,subprocess.SubprocessError) as error:
        # HTTP errors can carry a signed URL. Print only our own enumerated
        # failure messages, never included headers, URLs or subprocess output.
        if type(error) is ValueError and re.fullmatch(r"(positive|silent|simulator) qualification failed at [a-z-]+",str(error)):
            sys.exit(str(error))
        sys.exit("Audio qualification stopped ("+type(error).__name__+").")
