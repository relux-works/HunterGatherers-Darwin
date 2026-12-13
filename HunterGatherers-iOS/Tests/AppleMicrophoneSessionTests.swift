import Foundation
import XCTest
@testable import TundraClans
#if os(iOS) || os(macOS)
import LiveKit
import AVFoundation
#endif

@MainActor private final class MicrophoneFixture: AppleMicrophoneDriver {
    final class Publication { var sending = false; var capturing = false }
    enum Failure: Error { case denied, stop, timeout }
    var connected = true
    var current: Publication?
    var suspended = false, failStop = false, denyEnable = false, missingResult = false
    var opening: CheckedContinuation<Void, Never>?, stopping: CheckedContinuation<Void, Never>?
    var pauseStop = false
    var enables = 0, completedEnables = 0, mutes = 0, disconnects = 0

    func transmitting(_ publication: Publication) -> Bool { publication.sending }
    func setEnabled(_ enabled: Bool) async throws -> Publication? {
        if !enabled {
            mutes += 1
            current?.sending = false
            return current
        }
        enables += 1
        if denyEnable { throw Failure.denied }
        if missingResult { return nil }
        let publication = current ?? Publication()
        current = publication
        if suspended { await withCheckedContinuation { opening = $0 } }
        publication.sending = true
        publication.capturing = true
        completedEnables += 1
        return publication
    }
    func stopCapture(_ publication: Publication) async throws {
        if pauseStop { await withCheckedContinuation { stopping = $0 } }
        if failStop { throw Failure.stop }
        publication.sending = false
        publication.capturing = false
        if current === publication { current = nil }
    }
    func disconnect() async { disconnects += 1; connected = false }
    func denied(_ error: any Error) -> Bool { (error as? Failure) == .denied }
    func finishOpen() { let waiter = opening; opening = nil; suspended = false; waiter?.resume() }
    func finishStop() { let waiter = stopping; stopping = nil; pauseStop = false; waiter?.resume() }
}

@MainActor final class AppleMicrophoneSessionTests: XCTestCase {
    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            if ContinuousClock.now >= deadline { throw MicrophoneFixture.Failure.timeout }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    // A real interruption must retire the local capture. A fresh explicit press may publish again,
    // but unrelated, stale or old-publication events cannot stop that replacement.
    func testMuteAndRemovalAffectOnlyTheCurrentPublication() async throws {
        let driver = MicrophoneFixture()
        let session = AppleMicrophoneSession(driver) { _ in }
        session.request(true)
        try await wait { session.state == .on }
        let first = try XCTUnwrap(driver.current)
        session.changedMute(first, muted: true) // callback which is already obsolete in the SDK
        XCTAssertEqual(session.state, .on)
        first.sending = false
        session.changedMute(first, muted: true)
        XCTAssertEqual(session.state, .securing)
        session.request(true) // no restart during safety cleanup
        try await wait { session.state == .interrupted }
        XCTAssertFalse(first.capturing)
        XCTAssertTrue(driver.connected)
        XCTAssertEqual(driver.enables, 1)
        session.request(true)
        try await wait { session.state == .on }
        let next = try XCTUnwrap(driver.current)
        XCTAssertFalse(first === next)
        session.unpublished(first)
        session.changedMute(first, muted: true)
        XCTAssertEqual(session.state, .on)
        driver.current = nil
        session.unpublished(next)
        try await wait { session.state == .interrupted }
        XCTAssertFalse(next.capturing)
        XCTAssertEqual(driver.enables, 2)
    }

    // A server withdrawal races the result of the same enable. The detached track is stopped
    // even if the late result says sending; no transient "microphone on" is reported.
    func testWithdrawalDuringEnableAndUnsolicitedPublication() async throws {
        let driver = MicrophoneFixture()
        var updates: [AppleMicrophoneState] = []
        let session = AppleMicrophoneSession(driver) { updates.append($0) }
        driver.suspended = true
        session.request(true)
        try await wait { driver.opening != nil }
        let first = try XCTUnwrap(driver.current)
        driver.current = nil
        session.unpublished(first)
        driver.finishOpen()
        try await wait { session.state == .interrupted }
        XCTAssertFalse(updates.contains(.on))
        XCTAssertFalse(first.capturing)
        let unsolicited = MicrophoneFixture.Publication()
        unsolicited.sending = true; unsolicited.capturing = true; driver.current = unsolicited
        session.published(unsolicited)
        try await wait { session.state == .interrupted }
        XCTAssertFalse(unsolicited.capturing)
        XCTAssertEqual(driver.enables, 1)
        session.request(true)
        try await wait { session.state == .on }
        let expected = try XCTUnwrap(driver.current)
        let replacement = MicrophoneFixture.Publication()
        replacement.sending = true; replacement.capturing = true; driver.current = replacement
        session.changedMute(replacement, muted: false)
        try await wait { session.state == .interrupted }
        XCTAssertFalse(expected.capturing || replacement.capturing)
        XCTAssertEqual(driver.enables, 2)
    }

    // Releasing PTT during startup queues the ordinary mute. A defunct room cannot announce
    // or leave a new room when its delayed enable finally returns.
    func testEarlyReleaseAndInvalidatedRoom() async throws {
        let driver = MicrophoneFixture()
        var states: [AppleMicrophoneState] = []
        let old = AppleMicrophoneSession(driver) { states.append($0) }
        driver.suspended = true
        old.request(true)
        try await wait { driver.opening != nil }
        old.request(false)
        driver.finishOpen()
        try await wait { old.state == .off }
        XCTAssertEqual(driver.mutes, 1)
        XCTAssertFalse(states.contains(.on))
        driver.suspended = true
        old.request(true)
        try await wait { driver.opening != nil }
        old.disconnect()
        let other = MicrophoneFixture()
        let fresh = AppleMicrophoneSession(other) { _ in }
        fresh.request(true)
        try await wait { fresh.state == .on }
        driver.finishOpen()
        try await wait { driver.completedEnables == 2 && driver.disconnects > 0 && driver.current == nil }
        XCTAssertTrue(other.connected && other.current?.sending == true)
        XCTAssertFalse(states.contains(.on))
    }

    // A denied first capture can still listen. Nil enable results, failing capture retirement
    // and a stop that never answers all disconnect the affected room.
    func testPermissionAmbiguityAndBoundedStop() async throws {
        let driver = MicrophoneFixture()
        driver.denyEnable = true
        let first = AppleMicrophoneSession(driver) { _ in }
        first.request(true)
        try await wait { first.state == .denied }
        XCTAssertTrue(driver.connected)
        driver.denyEnable = false
        driver.missingResult = true
        first.request(true)
        try await wait { first.state == .failed && !driver.connected }
        for slow in [false, true] {
            let d = MicrophoneFixture()
            let service = AppleMicrophoneSession(d, stopTimeout: .milliseconds(60)) { _ in }
            service.request(true)
            try await wait { service.state == .on }
            let track = try XCTUnwrap(d.current)
            d.pauseStop = slow; d.failStop = !slow; track.sending = false
            service.changedMute(track, muted: true)
            try await wait { service.state == .failed && !d.connected }
            XCTAssertFalse(service.wantsMicrophone)
            service.request(true)
            XCTAssertEqual(d.enables, 1)
            d.finishStop()
        }
    }

    // A withdrawn first publication whose enable is hung also has a deadline. Its late capture
    // must stop even though the foreground owner has already disconnected.
    func testUnansweredEnableAfterWithdrawal() async throws {
        let driver = MicrophoneFixture()
        driver.suspended = true
        let session = AppleMicrophoneSession(driver, stopTimeout: .milliseconds(50)) { _ in }
        session.request(true)
        try await wait { driver.opening != nil }
        let pending = try XCTUnwrap(driver.current)
        driver.current = nil
        session.unpublished(pending)
        try await wait { session.state == .failed && !driver.connected }
        driver.finishOpen()
        try await wait { driver.completedEnables == 1 && !pending.capturing }
        XCTAssertFalse(session.wantsMicrophone)
        XCTAssertEqual(session.state, .failed)
    }

    #if os(iOS) || os(macOS)
    // Calls the pinned SDK's real empty-room microphone-off path. No connect, grant or capture is requested.
    func testLiveKitEmptyRoomMuteDoesNotCreateACapture() async throws {
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        let current = LiveKit.Room(), previous = LiveKit.Room()
        let driver = LiveKitMicrophoneDriver(current)
        XCTAssertTrue(LiveKitMicrophoneDriver.owns(current, eventRoom: current, participant: current.localParticipant, source: .microphone))
        XCTAssertFalse(LiveKitMicrophoneDriver.owns(current, eventRoom: previous, participant: previous.localParticipant, source: .microphone))
        XCTAssertFalse(LiveKitMicrophoneDriver.owns(current, eventRoom: current, participant: previous.localParticipant, source: .microphone))
        XCTAssertFalse(LiveKitMicrophoneDriver.owns(current, eventRoom: current, participant: current.localParticipant, source: .screenShareAudio))
        XCTAssertFalse(driver.connected)
        XCTAssertNil(driver.current)
        let result = try await driver.setEnabled(false)
        XCTAssertNil(result)
        XCTAssertNil(driver.current)
        XCTAssertEqual(AVCaptureDevice.authorizationStatus(for: .audio), permission)
    }
    #endif
}
