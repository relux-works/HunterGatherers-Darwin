"""Classify bounded IPS attachments from a failed Mac UI test. Only fixed labels leave this module."""
import itertools
import json
import os
import re
import stat

MAX_REPORTS = 4
MAX_BYTES = 4 * 1024 * 1024
REPORT = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.ips", re.IGNORECASE)
PROCESSES = {
    "game": {"TundraClans"},
    "test-runner": {"app-macos-visual-tests-Runner", "xctest", "XCTRunner", "testmanagerd", "XCUIAutomationAgent"},
    "system-accessibility": {"AXUIServer", "AccessibilityUIServer", "AXVisualSupportAgent"},
    "window-server": {"WindowServer"},
    "system-icon-agent": {"iconservicesagent"},
    "system-ui": {"tccd", "CoreServicesUIAgent", "SecurityAgent", "UserNotificationCenter"},
}
MODULES = {
    "game": {"TundraClans", "TundraClans.debug.dylib", "HunterGatherersCore", "HunterGatherersGameLoop", "TundraRoomKit"},
    "test-automation": {"XCTest", "XCUIAutomation", "XCTestCore", "XCTAutomationSupport"},
    "accessibility": {"AXCoreUtilities", "AXRuntime", "Accessibility", "HIServices"},
    "appkit": {"AppKit"}, "swiftui": {"SwiftUI", "SwiftUICore", "AttributeGraph"},
    "graphics": {"CoreGraphics", "QuartzCore", "CoreUI", "ImageIO", "Metal", "SkyLight"},
    "icon-rendering": {"IconServices", "RenderBox"},
    "run-loop": {"CoreFoundation", "Foundation", "libdispatch.dylib", "libsystem_kernel.dylib"},
    "runtime": {"libswiftCore.dylib", "libsystem_pthread.dylib", "libsystem_c.dylib", "libobjc.A.dylib"},
}

# A symbol may contain source text or paths. It is never printed.
FRAME_HINTS = {
    "game": {"game-artwork": ("CampTileAppearance", "AtelierAnchors", "CampPaintedClues"),
             "game-local": ("GameBoardView", "GameBoard.BoardView", "GameLoopSaga"),
             "game-shared": ("SharedNativeBoard", "SharedTablePresentation"),
             "game-setup": ("CampLocalSetup", "PlayerSetupView")},
    "appkit": {"appkit-accessibility": ("NSAccessibility",), "appkit-menu": ("NSMenu",)},
    "run-loop": {"system-wait": ("mach_msg", "semaphore_wait", "__ulock_wait")},
}


def category(value, groups):
    return next((tag for tag, values in groups.items() if isinstance(value, str) and value in values), "other")


def field(value, allowed):
    return value if isinstance(value, str) and value in allowed else "other"


def frames(thread, images):
    result = []
    for frame in thread.get("frames", [])[:12] if isinstance(thread.get("frames"), list) else []:
        index = frame.get("imageIndex") if isinstance(frame, dict) else None
        image = images[index] if type(index) is int and 0 <= index < len(images) else None
        tag = category(image.get("name") if isinstance(image, dict) else None, MODULES)
        symbol = frame.get("symbol") if isinstance(frame, dict) else None
        if (isinstance(image, dict) and image.get("name") == "Metal" and
                symbol == "+[MTLLoader sliceIDForDevice:legacyDriverVersion:airntDriverVersion:]"):
            tag = "metal-slice-lookup"
        elif isinstance(symbol, str):
            tag = next((hint for hint, needles in FRAME_HINTS.get(tag, {}).items()
                        if any(needle in symbol[:1024] for needle in needles)), tag)
        if not result or tag != result[-1]:
            result.append(tag)
    return result


def summarize(content):
    decoder = json.JSONDecoder()
    record, end = decoder.raw_decode(content.lstrip())
    rest = content.lstrip()[end:].strip()
    if rest:      # Apple's modern format prefixes the crash body with a separate metadata JSON object.
        record = json.loads(rest)
    if not isinstance(record, dict) or not isinstance(record.get("threads"), list):
        return {"status": "unsupported-format"}
    threads = record["threads"]
    images = record.get("usedImages", [])
    images = images if isinstance(images, list) else []
    main = next((t for t in threads[:256] if isinstance(t, dict) and (t.get("queue") == "com.apple.main-thread" or t.get("name") == "main")), None)
    index = record.get("faultingThread")
    fault = threads[index] if type(index) is int and 0 <= index < len(threads) else None
    if not isinstance(fault, dict):
        fault = next((t for t in threads[:256] if isinstance(t, dict) and t.get("triggered") is True), {})
    exception = record.get("exception")
    termination = record.get("termination")
    exception = exception if isinstance(exception, dict) else {}
    termination = termination if isinstance(termination, dict) else {}
    summary = {
        "status": "parsed", "process": category(record.get("procName"), PROCESSES),
        "exception": field(exception.get("type"), {"EXC_BAD_ACCESS", "EXC_BREAKPOINT", "EXC_CRASH", "EXC_RESOURCE", "EXC_GUARD", "EXC_BAD_INSTRUCTION"}),
        "signal": field(exception.get("signal"), {"SIGSEGV", "SIGTRAP", "SIGABRT", "SIGILL", "SIGKILL", "SIGBUS"}),
        "termination": field(termination.get("namespace"), {"SIGNAL", "WATCHDOG", "RUNNINGBOARD", "JETSAM", "CODESIGNING", "DYLD", "TCC"}),
        "main": frames(main or {}, images), "fault": frames(fault, images),
    }
    if main is None and threads and isinstance(threads[0], dict):
        summary["first"] = frames(threads[0], images)
    return summary


def attachment(directory_fd, name):
    if not REPORT.fullmatch(name):
        return {"status": "unread"}
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory_fd)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size > MAX_BYTES:
            return {"status": "unread"}
        with os.fdopen(fd, "rb", closefd=False) as stream:
            data = stream.read(MAX_BYTES + 1)
        return summarize(data.decode("utf-8")) if len(data) <= MAX_BYTES else {"status": "unread"}
    finally:
        os.close(fd)


def collect(directory):
    """Read only flat, Xcode-named regular files in this private attachment export."""
    results = []
    try:
        directory_fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError:
        return [{"status": "unread"}]
    try:
        with os.scandir(directory_fd) as entries:
            for entry in itertools.islice(entries, 2048):
                if not REPORT.fullmatch(entry.name):
                    continue
                try:
                    results.append(attachment(directory_fd, entry.name))
                except (OSError, ValueError, RecursionError):
                    results.append({"status": "unread"})
                if len(results) >= MAX_REPORTS:
                    break
    except OSError:
        return [{"status": "unread"}]
    finally:
        os.close(directory_fd)
    return results or [{"status": "no-report"}]
