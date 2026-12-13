import Foundation

@MainActor protocol AppleMicrophoneDriver {
    associatedtype Publication: AnyObject
    var connected: Bool { get }
    var current: Publication? { get }
    func transmitting(_ publication: Publication) -> Bool
    func setEnabled(_ enabled: Bool) async throws -> Publication?
    func stopCapture(_ publication: Publication) async throws
    func disconnect() async
    func denied(_ error: any Error) -> Bool
}

enum AppleMicrophoneState { case off, enabling, on, muting, securing, interrupted, denied, failed }

/// One room owns one serialized publisher. Delegate events never authorize capture.
@MainActor final class AppleMicrophoneSession<Driver: AppleMicrophoneDriver> {
    typealias Publication = Driver.Publication
    private let driver: Driver
    private let changed: (AppleMicrophoneState) -> Void
    private let stopTimeout: Duration
    private(set) var state = AppleMicrophoneState.off
    private(set) var wantsMicrophone = false
    private var active = true
    private var closing = false
    private var task: Task<Void, Never>?
    private var command: Bool?
    private var stopDeadline: Task<Void, Never>?
    private var owned: Publication?
    private var stopping: Publication?
    private var retiring: [Publication] = []
    private var earlyWithdrawals: [Publication] = []

    init(_ driver: Driver, stopTimeout: Duration = .seconds(8), changed: @escaping (AppleMicrophoneState) -> Void) {
        self.driver = driver
        self.stopTimeout = stopTimeout
        self.changed = changed
    }

    func request(_ enabled: Bool) {
        guard active, state != .securing, state != .failed else { return }
        wantsMicrophone = enabled
        if !enabled, state == .on || state == .enabling {
            update(.muting)
            boundStop()
        }
        schedule()
    }

    func disconnect() {
        guard !closing else { return }
        closing = true
        remember(driver.current)
        active = false
        wantsMicrophone = false
        stopDeadline?.cancel()
        stopDeadline = nil
        Task {
            await driver.disconnect()
            await stopDetachedCaptures()
        }
    }

    /// Once the old room has disconnected, also stop any capture whose publication the SDK
    /// had already removed from its registry. All references belong to this session's driver.
    private func stopDetachedCaptures() async {
        guard !active else { return }
        remember(owned)
        for item in earlyWithdrawals { remember(item) }
        let detached = retiring.filter { $0 !== stopping }
        retiring.removeAll { $0 !== stopping }
        for item in detached { try? await driver.stopCapture(item) }
    }

    func changedMute(_ publication: Publication, muted: Bool) {
        guard active, driver.current === publication else { return }
        if muted, !driver.transmitting(publication), wantsMicrophone, command != false {
            interrupt(publication)
        } else if !muted {
            published(publication)
        }
    }

    func published(_ publication: Publication) {
        guard active, driver.current === publication, driver.transmitting(publication),
              command == nil else { return }
        if !wantsMicrophone || owned !== publication { interrupt(publication) }
    }

    func unpublished(_ publication: Publication) {
        guard active, driver.current == nil, state != .securing else { return }
        if command == true {
            // Until the SDK returns we may not know which publication the enable created.
            if !earlyWithdrawals.contains(where: { $0 === publication }) { earlyWithdrawals.append(publication) }
            boundStop()
        } else if owned === publication, wantsMicrophone || state == .on {
            interrupt(publication)
        }
    }

    private func update(_ next: AppleMicrophoneState) {
        if next == .off || next == .on || next == .interrupted || next == .denied || next == .failed {
            stopDeadline?.cancel()
            stopDeadline = nil
        }
        guard state != next else { return }
        state = next
        changed(next)
    }

    private func remember(_ publication: Publication?) {
        if let publication, !retiring.contains(where: { $0 === publication }) { retiring.append(publication) }
    }

    private func interrupt(_ publication: Publication?) {
        remember(publication)
        wantsMicrophone = false
        update(.securing)
        boundStop()
        schedule()
    }

    private func boundStop() {
        guard stopDeadline == nil else { return }
        let timeout = stopTimeout
        stopDeadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, active else { return }
            fail()
        }
    }

    private func schedule() {
        guard task == nil else { return }
        task = Task { await run() }
    }

    private func run() async {
        defer { task = nil }
        while active {
            if state == .securing {
                guard await secure() else { return }
                continue
            }
            if wantsMicrophone == (state == .on), ![.enabling, .muting].contains(state) { return }
            let enabling = wantsMicrophone
            command = enabling
            earlyWithdrawals.removeAll()
            update(enabling ? .enabling : .muting)
            do {
                let result = try await driver.setEnabled(enabling)
                command = nil
                guard active else {
                    if let result { try? await driver.stopCapture(result) }
                    await driver.disconnect()
                    return
                }
                if state == .securing {
                    if enabling, result == nil { fail(); return }
                    remember(result)
                    continue
                }
                if enabling {
                    guard let result else { fail(); return }
                    guard driver.current === result, driver.transmitting(result),
                          !earlyWithdrawals.contains(where: { $0 === result }) else {
                        interrupt(result)
                        continue
                    }
                    owned = result
                    // A release can arrive while setEnabled(true) is suspended.
                    if wantsMicrophone { update(.on) } else { update(.muting) }
                } else {
                    if let current = driver.current, driver.transmitting(current) { interrupt(current); continue }
                    owned = driver.current
                    update(.off)
                }
            } catch {
                command = nil
                guard active else { await driver.disconnect(); return }
                if state == .securing {
                    // An interrupted enable threw without handing back a possibly started track.
                    fail()
                    return
                }
                if enabling, driver.denied(error), driver.current.map(driver.transmitting) != true,
                   owned.map(driver.transmitting) != true {
                    wantsMicrophone = false
                    update(.denied)
                    return
                }
                fail()
                return
            }
        }
    }

    private func secure() async -> Bool {
        remember(owned)
        remember(driver.current)
        do {
            while active, let publication = retiring.first {
                stopping = publication
                try await driver.stopCapture(publication)
                stopping = nil
                retiring.removeAll { $0 === publication }
            }
            guard active else { await driver.disconnect(); return false }
            guard driver.connected, driver.current == nil else { fail(); return false }
            owned = nil
            earlyWithdrawals.removeAll()
            update(.interrupted)
            return true
        } catch {
            stopping = nil
            if active { fail() } else { await stopDetachedCaptures() }
            return false
        }
    }

    private func fail() {
        disconnect()
        update(.failed)
    }
}
