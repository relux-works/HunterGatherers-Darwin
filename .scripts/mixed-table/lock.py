"""Hold a per-user lab-device advisory lock until the runner closes its private pipe."""
import fcntl
import hashlib
import os
import stat
import sys

# Keep one stable inode in the machine-wide temporary directory. Unlinking it on release
# would let another process lock a different inode while an earlier contender is waiting.
key = hashlib.sha256("\0".join(sys.argv[1:]).encode()).hexdigest()
location = f"/tmp/tundra-mixed-{os.getuid()}-{key}.lock"
fd = os.open(location, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
try:
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise RuntimeError("Unsafe local device lock")
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("busy", flush=True)
        sys.exit(1)
    print("locked", flush=True)
    sys.stdin.buffer.read()
finally:
    os.close(fd)
