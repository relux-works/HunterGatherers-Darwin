import Foundation

/// The board and conversation are sibling consumers of the same authenticated seat. Restarting or
/// stopping the observer cancels both; terminal board authority ends the chat subscription as well.
@MainActor
public final class TableObservation {
    public enum Failure: Equatable, Sendable { case offline, lostSeat, incompatible }
    public var authenticated: Bool { run?.authenticated ?? false }
    public var conversationReady: Bool { run?.chatEpoch != nil && authenticated }
    private let session: TableSession
    private var run: Run?
    private var watch: Task<Void, Never>?
    private var invalidation: Task<Void, Never>?

    public init(session: TableSession) { self.session = session }
    deinit { watch?.cancel() }

    public func stop() {
        run?.cancelled = true
        run = nil
        watch?.cancel()
        watch = nil
        // An older pause must finish before the next handshake; it must never mark a newer one offline.
        let prior = invalidation
        invalidation = Task { [session] in
            await prior?.value
            await session.markOffline()
        }
    }

    public func restart(
        update: @escaping @MainActor @Sendable (TableState) -> Void,
        failure: @escaping @MainActor @Sendable (Failure) -> Void
    ) {
        stop()
        let next = Run(session: session, update: update, failure: failure)
        let barrier = invalidation
        run = next
        // The task owns its run, not the observer which owns and cancels this task.
        watch = Task {
            await barrier?.value
            await next.observe()
        }
    }

    @MainActor
    private final class Run {
        let session: TableSession
        let update: @MainActor @Sendable (TableState) -> Void
        let failure: @MainActor @Sendable (Failure) -> Void
        var authenticated = false
        var chatEpoch: String?
        var cancelled = false
        var active: Bool { !cancelled && !Task.isCancelled }

        init(
            session: TableSession, update: @escaping @MainActor @Sendable (TableState) -> Void,
            failure: @escaping @MainActor @Sendable (Failure) -> Void
        ) {
            self.session = session
            self.update = update
            self.failure = failure
        }

        func observe() async {
            guard active else { return }
            let initial = await session.state
            guard active else { return }
            update(initial)
            guard initial.room != nil || initial.pendingAdmission else { return }
            await withTaskGroup(of: Void.self) { children in
                children.addTask { await self.board() }
                children.addTask { await self.conversation() }
                await children.next()
                children.cancelAll()
            }
        }

        private func board() async {
            var first = true
            var delay = 1
            while active {
                do {
                    if first { try await session.resume() } else { try await session.poll() }
                    let state = await session.state
                    guard active else { return }
                    authenticated = state.connected
                    if chatEpoch != state.room?.epoch { chatEpoch = nil }
                    update(state)
                    first = false
                    delay = 1
                } catch {
                    guard active else { return }
                    authenticated = false
                    chatEpoch = nil
                    let state = await session.state
                    guard active else { return }
                    update(state)
                    if case TableRoomError.server(let status, _) = error, [401, 404].contains(status) {
                        failure(.lostSeat)
                        return
                    }
                    if case TableRoomError.unsupported = error {
                        failure(.incompatible)
                        return
                    }
                    failure(.offline)
                    guard state.room != nil || state.pendingAdmission else { return }
                    first = true
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 8)
                }
            }
        }

        private func conversation() async {
            var first = true
            while active {
                guard authenticated else {
                    first = true
                    try? await Task.sleep(for: .milliseconds(200))
                    continue
                }
                do {
                    let epoch = await session.state.room?.epoch
                    guard active else { return }
                    try await session.pollChat(immediate: first || chatEpoch != epoch)
                    let state = await session.state
                    guard active else { return }
                    if authenticated, state.connected, epoch == state.room?.epoch {
                        chatEpoch = epoch
                        update(state)
                        first = false
                    } else {
                        first = true
                    }
                } catch {
                    guard active else { return }
                    let state = await session.state
                    guard active else { return }
                    chatEpoch = nil
                    if !state.connected { authenticated = false }
                    update(state)
                    first = true
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }
}
