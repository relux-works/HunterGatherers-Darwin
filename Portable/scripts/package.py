#!/usr/bin/env python3
"""Create deterministic static-web and standalone Node room-server distributions."""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


PORTABLE = Path(__file__).resolve().parents[1]
START = """import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {listen} from './scripts/server.mjs';
const root = path.dirname(fileURLToPath(import.meta.url));
listen(path.join(root, 'public'), path.join(root, 'rooms'));
"""
QUICKSTART = """Tundra Clans
Install Node.js 22 or later. From the extracted directory run:

    node start.mjs

Open http://localhost:8080/ in a browser. No npm installation is required.
The default listen address is 127.0.0.1. Configure HTTPS before inviting remote
players. Give the room server persistent writable storage outside public/.
Read README.md for environment variables, multiplayer, offline and licensing.
"""


def write_archive(output, entries):
    with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as tmp:
        pending = Path(tmp.name)
    try:
        with ZipFile(pending, "w", compression=ZIP_DEFLATED, compresslevel=9) as archive:
            for name, data in sorted(entries.items()):
                info = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.compress_type = ZIP_DEFLATED
                info.external_attr = 0o100644 << 16
                archive.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
        digest = hashlib.sha256()
        with pending.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        size = pending.stat().st_size
        pending.chmod(0o644)
        pending.replace(output)
        return {"bytes": size, "sha256": digest.hexdigest()}
    finally:
        pending.unlink(missing_ok=True)



def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist", type=Path, default=PORTABLE.parent / ".temp/portable-dist")
    parser.add_argument("--output", type=Path, default=PORTABLE.parent / ".temp/portable-artifacts")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    release = (args.dist / ".tundra-dist").read_text().strip()
    if not (len(release) == 20 and all(c in "0123456789abcdef" for c in release)):
        raise ValueError("Unrecognized web build")
    public = {file.relative_to(args.dist).as_posix(): file.read_bytes()
              for file in args.dist.rglob("*")
              if file.is_file() and not file.name.startswith(".")}
    server = {"public/" + name: data for name, data in public.items()}
    server.update({name: data for name, data in public.items() if name.startswith("engine/")})
    for module in ("server.mjs", "room-chat.mjs", "media.mjs", "projection.mjs", "vendor/livekit-server.mjs"):
        server["scripts/" + module] = (PORTABLE / "scripts" / module).read_bytes()
    for name in ("scripts/livekit.py", "deploy/livekit-public.json", "deploy/Caddyfile", "TABLE-SERVER.md", "TABLE-PROTOCOL.md"):
        server[name] = (PORTABLE / name).read_bytes()
    server["scripts/vendor/LiveKit-NOTICES.txt"] = public["vendor/LiveKit-NOTICES.txt"]
    version = json.loads((PORTABLE / "package.json").read_text())["version"]
    server["package.json"] = (json.dumps({"name": "tundra-clans-server", "version": version,
                                           "private": True, "type": "module", "engines": {"node": ">=22"}})
                              + "\n").encode()
    server["start.mjs"] = START.encode()
    server["README.md"] = (PORTABLE / "README.md").read_bytes()
    server["START-HERE.txt"] = QUICKSTART.encode()
    if "LICENSE.txt" in public:
        server["LICENSE.txt"] = public["LICENSE.txt"]
    manifest = {"version": version, "webRelease": release, "archives": {}}
    for name, entries in [("tundra-clans-web.zip", public), ("tundra-clans-server.zip", server)]:
        manifest["archives"][name] = write_archive(args.output / name, entries)
    (args.output / "web-artifacts.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
