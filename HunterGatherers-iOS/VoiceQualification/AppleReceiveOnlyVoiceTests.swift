import AVFoundation
import Foundation
import LiveKit
import TundraRoomKit
import XCTest
@testable import TundraClans

/// This target is hosted by the game and is absent from the ordinary test plan.
/// Only aggregate window counts leave this process. No PCM buffer or seat material is logged.
private final class ReceivedPCM: NSObject, AudioRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var sequence = ToneSequence()
    private var rejectedFormat = false

    func begin(_ phase: ToneSequence.Phase) {
        lock.lock()
        defer { lock.unlock() }
        rejectedFormat = false
        sequence.begin(phase)
    }

    func beginTonesIfQuiet() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !rejectedFormat, !sequence.noisyControl, sequence.silentWindows >= 10 else { return false }
        sequence.begin(.tones)
        return true
    }

    func snapshot() -> (sequence: ToneSequence, invalid: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (sequence, rejectedFormat)
    }

    func render(pcmBuffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard sequence.phase != .idle, pcmBuffer.frameLength > 0 else { return }
        let format = pcmBuffer.format
        // LiveKit 2.21.0's mixed renderer delivers signed 16-bit PCM. The browser sends mono.
        guard format.commonFormat == .pcmFormatInt16, format.channelCount > 0,
              (8_000...192_000).contains(format.sampleRate), let data = pcmBuffer.int16ChannelData
        else { rejectedFormat = true; return }
        let stride = format.isInterleaved ? Int(format.channelCount) : 1
        for frame in 0..<Int(pcmBuffer.frameLength) {
            sequence.add(Double(data[0][frame * stride]) / 32768, rate: format.sampleRate)
        }
    }
}

private enum VoiceProofError: String, Error {
    case simulatorRequired, missingLocalFixture, microphoneAlreadyAuthorized, unexpectedPermissionChange
    case admissionFailed, incorrectRoster, inputNotDisabled, connectionFailed, waitExpired
    case invalidPCM, noisyControl, chatFailed, missingBrowserReceipt, cleanupFailed, timedOut
}

final class AppleReceiveOnlyVoiceTests: XCTestCase {
    // Proves the shipping listener decoded a silent window and the agreed 440→880→440 sequence.
    // Works only in a dedicated iPhone Simulator with an actual, authenticated synthetic browser publisher.
    func testDecodesBrowserTonesAfterSilentControl() async {
        #if targetEnvironment(simulator) && os(iOS)
        do {
            try await withThrowingTaskGroup(of: Void.self) { tasks in
                tasks.addTask { try await Self.receive() }
                tasks.addTask {
                    try await Task.sleep(for: .seconds(130))
                    throw VoiceProofError.timedOut
                }
                defer { tasks.cancelAll() }
                _ = try await tasks.next()
            }
        } catch let failure as VoiceProofError { XCTFail(failure.rawValue) }
        catch { XCTFail("The receive-only fixture could not complete.") }
        #else
        XCTFail(VoiceProofError.simulatorRequired.rawValue)
        #endif
    }

    @MainActor private static func receive() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let raw = environment["TUNDRA_APPLE_VOICE_ENDPOINT"], let url = URLComponents(string: raw),
              url.scheme == "http", url.host == "localhost", let port = url.port, (1...65535).contains(port),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path), let address = try? TableAddress(raw),
              let value = environment["TUNDRA_APPLE_VOICE_CODE"], let code = try? TableAddress.code(value)
        else { throw VoiceProofError.missingLocalFixture }
        let priorPermission = AVCaptureDevice.authorizationStatus(for: .audio)
        guard priorPermission != .authorized else { throw VoiceProofError.microphoneAlreadyAuthorized }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try TableSession(file: folder.appendingPathComponent("seat.json"))
        do { try await session.open(address: address, code: code, name: "Apple Listener") }
        catch { throw VoiceProofError.admissionFailed }
        do {
            try await observe(session: session, priorPermission: priorPermission)
        } catch {
            try? await session.leaveLobby()
            throw error
        }
        do { try await session.leaveLobby() } catch { throw VoiceProofError.cleanupFailed }
    }

    @MainActor private static func observe(session: TableSession, priorPermission: AVAuthorizationStatus) async throws {
        let state = await session.state
        guard let table = state.room, state.connected, table.phase == .lobby, !table.host, table.voiceAvailable,
              table.players.count == 2, let host = table.players.first(where: { $0.id != table.memberId })
        else { throw VoiceProofError.incorrectRoster }

        let manager = AudioManager.shared
        let previous = manager.engineAvailability
        try manager.setEngineAvailability(.init(isInputAvailable: false, isOutputAvailable: true))
        defer {
            do { try manager.setEngineAvailability(previous) }
            catch { XCTFail("Could not restore the simulator audio configuration.") }
        }
        guard !manager.engineAvailability.isInputAvailable else { throw VoiceProofError.inputNotDisabled }
        let meter = ReceivedPCM()
        let voice = AppleTableVoice()
        manager.add(remoteAudioRenderer: meter)
        defer {
            meter.begin(.idle)
            manager.remove(remoteAudioRenderer: meter)
            voice.leave()
            if AVCaptureDevice.authorizationStatus(for: .audio) != priorPermission {
                XCTFail(VoiceProofError.unexpectedPermissionChange.rawValue)
            }
        }
        voice.setRoster(Set(table.players.map(\.id)))
        voice.join {
            let grant = try await session.voice()
            guard let endpoint = URLComponents(string: grant.url), endpoint.scheme == "ws",
                  ["localhost", "127.0.0.1", "::1", "[::1]"].contains(endpoint.host ?? ""),
                  let mediaPort = endpoint.port, (1...65535).contains(mediaPort),
                  endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil
            else { throw VoiceProofError.missingLocalFixture }
            return grant
        }
        try await wait(seconds: 25) {
            if voice.status == .failed { throw VoiceProofError.connectionFailed }
            return voice.status == .listening
        }
        func checkListener() throws {
            guard voice.status == .listening, !voice.requestingPermission,
                  !manager.engineAvailability.isInputAvailable else { throw VoiceProofError.connectionFailed }
            if meter.snapshot().invalid { throw VoiceProofError.invalidPCM }
        }
        meter.begin(.silence)
        try await wait(seconds: 25) {
            try checkListener()
            let sample = meter.snapshot().sequence
            if sample.noisyControl { throw VoiceProofError.noisyControl }
            return sample.silentWindows >= 10
        }
        let silent = meter.snapshot().sequence.silentWindows
        guard meter.beginTonesIfQuiet() else { throw VoiceProofError.noisyControl }
        func say(_ text: String) async throws {
            let head = await session.state.chatHead
            do { try await session.send(.init(type: .text, text: text, base: head)) }
            catch { throw VoiceProofError.chatFailed }
        }
        try await say("Apple listener checked silence")
        try await wait(seconds: 60) {
            try checkListener()
            return meter.snapshot().sequence.observedTones == 3
        }
        let observed = meter.snapshot().sequence
        print("Apple receive qualification: silent windows=\(silent), tone windows=\(observed.windows), ordered tones=\(observed.observedTones)")
        try await say("Apple received browser audio")
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        var acknowledged = false
        while !acknowledged, ContinuousClock.now < deadline {
            try checkListener()
            try Task.checkCancellation()
            do { try await session.pollChat(immediate: true) } catch { throw VoiceProofError.chatFailed }
            acknowledged = await session.state.chat.contains {
                $0.memberId == host.id && $0.text == "Browser confirmed Apple receipt"
            }
            if !acknowledged { try await Task.sleep(for: .milliseconds(200)) }
        }
        guard acknowledged else { throw VoiceProofError.missingBrowserReceipt }
        try checkListener()
    }

    @MainActor private static func wait(seconds: Int, for condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if try condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw VoiceProofError.waitExpired
    }
}
