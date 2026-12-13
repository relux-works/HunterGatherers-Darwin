import Foundation
import XCTest
#if canImport(TundraClans)
@testable import TundraClans
#endif

final class AppleVoiceReceptionTests: XCTestCase {
    // Missing audio is specific to its member. A verified replacement recovery or withdrawal clears it,
    // while a late failure about withdrawn audio and a stale participant's departure cannot reinstate it.
    func testPeerSubscriptionRecoveryAndReplacement() {
        let prior = NSObject(), replacement = NSObject(), other = NSObject()
        let a = ObjectIdentifier(prior), b = ObjectIdentifier(replacement), c = ObjectIdentifier(other)
        var state = AppleVoiceReception()
        state.failed("cedar", participant: a, track: "first", hearingAudio: false)
        state.failed("birch", participant: c, track: "remote", hearingAudio: false)
        state.withdrew("cedar", participant: a, track: "different")
        XCTAssertTrue(state.isUnavailable("cedar"))
        state.withdrew("cedar", participant: a, track: "first")
        state.failed("cedar", participant: a, track: "first", hearingAudio: false)
        XCTAssertFalse(state.isUnavailable("cedar"))
        state.failed("cedar", participant: a, track: "old", hearingAudio: false)
        state.arrived("cedar", participant: b)
        XCTAssertFalse(state.isUnavailable("cedar"))
        state.failed("cedar", participant: b, track: "new", hearingAudio: false)
        state.departed(a)
        XCTAssertTrue(state.isUnavailable("cedar"))
        state.heard("cedar", participant: b, track: "republished")
        state.failed("cedar", participant: b, track: "late", hearingAudio: true)
        XCTAssertFalse(state.isUnavailable("cedar"))
        XCTAssertTrue(state.isUnavailable("birch"))
        state.retain(["cedar"])
        XCTAssertFalse(state.isUnavailable("birch"))
    }

    // A held target survives the listening-to-speaking transition until its single release,
    // including a release during startup. An already latched or busy microphone offers no new hold.
    func testPressTracksItsReleaseButCannotStartWhileLatched() {
        var hold = AppleVoiceHold()
        XCTAssertFalse(hold.offered(listening: false, changing: false))
        XCTAssertFalse(hold.begin(listening: true, changing: true))
        XCTAssertTrue(hold.begin(listening: true, changing: false))
        XCTAssertTrue(hold.offered(listening: false, changing: true))
        XCTAssertFalse(hold.begin(listening: true, changing: false))
        XCTAssertTrue(hold.end())
        XCTAssertFalse(hold.end())
        XCTAssertFalse(hold.offered(listening: false, changing: false))
        XCTAssertTrue(hold.offered(listening: true, changing: false))
    }
}
