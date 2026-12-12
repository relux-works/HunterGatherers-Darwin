#!/usr/bin/env python3
"""Start a configured LiveKit server or run one test command against an ephemeral local SFU."""
import argparse
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import subprocess
import sys
import time
import urllib.request


def port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def stop(process):
    if process and process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path, help="LiveKit server executable")
    mode = parser.add_subparsers(dest="mode", required=True)
    serve = mode.add_parser("serve")
    serve.add_argument("--config", required=True, type=Path, help="non-secret LiveKit JSON config")
    serve.add_argument("--webhook", required=True, help="room server /api/v1/media/webhook address")
    test = mode.add_parser("test")
    test.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    binary = str(args.binary.resolve(strict=True))

    if args.mode == "serve":
        config = json.loads(args.config.read_text())
        if "keys" in config:
            raise ValueError("Keep credentials out of the public configuration.")
        key = Path(os.environ["LIVEKIT_API_KEY_FILE"]).read_text().strip()
        secret = Path(os.environ["LIVEKIT_API_SECRET_FILE"]).read_text().strip()
        if not key or len(secret) < 32:
            raise ValueError("Supply the operator-owned key and secret files.")
        config["keys"] = {key: secret}
        config["webhook"] = {"api_key": key, "urls": [args.webhook]}
        # exec transfers signal handling to LiveKit; credentials are absent from argv and stdout.
        os.execve(binary, [binary], {**os.environ, "LIVEKIT_CONFIG": json.dumps(config)})

    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("Provide a test command after --")
    key, secret = "tc" + secrets.token_hex(12), secrets.token_hex(32)
    signal_port, rtc_port = port(socket.SOCK_STREAM), port(socket.SOCK_STREAM)
    while signal_port == rtc_port:
        rtc_port = port(socket.SOCK_STREAM)
    game_port = port(socket.SOCK_STREAM)
    while game_port in (signal_port, rtc_port):
        game_port = port(socket.SOCK_STREAM)
    loopback = [name for _, name in socket.if_nameindex()
                if name in ("lo", "lo0") or name.lower().startswith("loopback")]
    if not loopback:
        raise RuntimeError("The test fixture needs a local loopback network interface.")
    config = {
        "webhook": {"api_key": key, "urls": [f"http://127.0.0.1:{game_port}/api/v1/media/webhook"]},
        "port": signal_port, "bind_addresses": ["127.0.0.1"], "keys": {key: secret},
        "rtc": {"node_ip": "127.0.0.1", "enable_loopback_candidate": True,
                "interfaces": {"includes": loopback}, "tcp_port": rtc_port, "udp_port": port(socket.SOCK_DGRAM)},
        "logging": {"level": "warn"},
    }
    api = "http://127.0.0.1:" + str(signal_port)
    # No credential-bearing configuration is printed or placed on disk.
    media = subprocess.Popen([binary], env={**os.environ, "LIVEKIT_CONFIG": json.dumps(config)},
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    child = None
    def interrupt(signum, frame):
        raise SystemExit(128 + signum)
    signal.signal(signal.SIGTERM, interrupt)
    signal.signal(signal.SIGINT, interrupt)
    try:
        until = time.monotonic() + 15
        while True:
            if media.poll() is not None:
                raise RuntimeError("The LiveKit fixture exited before becoming ready.")
            try:
                with urllib.request.urlopen(api + "/", timeout=0.4) as response:
                    if response.status == 200:
                        break
            except OSError:
                pass
            if time.monotonic() >= until:
                raise RuntimeError("The local LiveKit fixture did not become ready.")
            time.sleep(0.1)
        env = {**os.environ, "LIVEKIT_URL": api.replace("http:", "ws:"), "LIVEKIT_API_URL": api,
               "LIVEKIT_API_KEY": key, "LIVEKIT_API_SECRET": secret, "TUNDRA_TEST_GAME_PORT": str(game_port)}
        env.pop("LIVEKIT_API_KEY_FILE", None)
        env.pop("LIVEKIT_API_SECRET_FILE", None)
        child = subprocess.Popen(command, env=env)
        return child.wait()
    finally:
        stop(child)
        stop(media)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, KeyError, ValueError, RuntimeError) as error:
        print(type(error).__name__ + ": " + str(error), file=sys.stderr)
        sys.exit(1)
