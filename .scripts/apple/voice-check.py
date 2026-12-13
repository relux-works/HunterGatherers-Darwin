#!/usr/bin/env python3
"""Qualify decoded Apple table audio on a disposable simulator or run the two Linux controls."""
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


def build_for_testing(arguments, timeout=600):
    # check-mac.sh supplies its ordinary project, configuration, simulator and
    # package-cache arguments. No SFU, voice seat, or grant exists at this point.
    cmd = ["xcodebuild", *arguments, "build-for-testing"]
    env = clean_environment()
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
               str(ROOT / ".scripts/apple/voice-fixture.mjs"), mode, str(browser),
               str(directory), simulator]
    child = subprocess.Popen(command, cwd=ROOT, env=clean_environment(), start_new_session=True,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        stdout, _ = child.communicate(timeout=380 if mode == "simulator" else 85)
    finally:
        stop_command(child)
    # Never export arbitrary child, browser, Xcode or SFU output.
    rows = [json.loads(line[9:]) for line in stdout.splitlines() if line.startswith("VOICE-QA ")]
    expected = dict(mode=mode, verdict="pass", sourceTracks=1, listenerTracks=0, silence=True,
                    sequence=mode != "silent", departure=True)
    if child.returncode or rows != [expected]:
        stages = {"source-start", "listener-join", "silent-window", "decoded-window",
                  "listener-leave", "listener-published", "unexpected-seat", "unexpected-media-seat",
                  "native-test", "native-exit", "media-evidence", "browser-exit", "child-launch",
                  "peer", "setup", "cancelled"}
        role_stage = re.compile(r"(listener|source)-(table|grant|membership|subscribe|receipt|silent-control|decoded-signal|transport|sdk)")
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
    parser.add_argument("mode", choices=("simulator", "linux"))
    parser.add_argument("--scratch", type=Path, required=True, help="existing private disposable directory")
    parser.add_argument("--simulator", default="", help="UUID of the iPhone created by check-mac.sh")
    parser.add_argument("--browser", type=Path)
    parser.add_argument("--binary", type=Path, help="existing local SFU for Linux controls")
    args = parser.parse_args()
    if not args.scratch.is_absolute() or not args.scratch.is_dir():
        parser.error("--scratch must be an existing absolute directory")
    with tempfile.TemporaryDirectory(prefix="voice.", dir=args.scratch) as temporary:
        folder = Path(temporary)
        if args.mode == "simulator":
            if platform.system() != "Darwin" or platform.machine() != "arm64" or args.binary or args.browser:
                parser.error("Use an arm64 macOS runner and its stock Chrome browser")
            if not re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", args.simulator):
                parser.error("Expected a disposable iPhone Simulator UUID")
            devices = json.loads(subprocess.check_output(["xcrun","simctl","list","devices","booted","-j"],
                                 env=clean_environment()))["devices"]
            if not any(d["udid"].upper()==args.simulator.upper() and d["name"].startswith("Tundra Clans QA ui.")
                       and "iPhone" in d.get("deviceTypeIdentifier","")
                       for group in devices.values() for d in group):
                parser.error("Expected the booted disposable Tundra iPhone")
            browser = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome").resolve(strict=True)
            binary = darwin_server(folder)
            modes = ("simulator",)
        else:
            if platform.system() != "Linux" or not args.binary or not args.browser or args.simulator:
                parser.error("Linux controls need --binary and --browser")
            binary, browser = (p.resolve(strict=True) for p in (args.binary,args.browser))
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
    except (OSError,ValueError,KeyError,tarfile.TarError,subprocess.SubprocessError) as error:
        # HTTP errors can carry a signed URL. Print only our own enumerated
        # failure messages, never included headers, URLs or subprocess output.
        if type(error) is ValueError and re.fullmatch(r"(positive|silent|simulator) qualification failed at [a-z-]+",str(error)):
            sys.exit(str(error))
        sys.exit("Audio qualification stopped ("+type(error).__name__+").")
