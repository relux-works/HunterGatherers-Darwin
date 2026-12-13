import Foundation
import MultiplayerAPI
import MultiplayerCore
import Testing

struct MultiplayerStartupTests {
    // Listen-only startup publishes an actual idle snapshot. A subsequently delivered
    // real standalone session still passes through connecting and connected normally.
    @Test func aPassiveTransportDoesNotClaimTheTableOnStartup() async throws {
        let transport = StartupTransport()
        let engine = MultiplayerEngine(transport: transport, localClientID: ClientID("probe"))
        var events = await engine.events.makeAsyncIterator()
        try await engine.startClient()
        #expect(await engine.currentSnapshot().connection == .idle)
        guard case let .snapshot(snapshot)? = await events.next() else {
            Issue.record("Missing startup snapshot")
            return
        }
        #expect(snapshot.connection == .idle)
        await transport.emit(.connecting)
        guard case let .snapshot(starting)? = await events.next() else { Issue.record("Missing connection attempt"); return }
        #expect(starting.connection == .connecting)
        await transport.emit(.connected(localPeer: PeerID("apple"), peers: []))
        guard case let .snapshot(joined)? = await events.next() else { Issue.record("Missing joined session"); return }
        #expect(joined.connection == .connected(localPeer: PeerID("apple"), peers: []))
        await engine.stop()
    }

    // The relay announces its real connection attempt before the socket handshake
    // finishes. The application must be able to observe that state while still waiting.
    @Test func anActiveTransportPublishesItsOwnPendingConnection() async throws {
        let transport = StartupTransport(active: true)
        let engine = MultiplayerEngine(transport: transport, localClientID: ClientID("probe"))
        var events = await engine.events.makeAsyncIterator()
        let starting = Task { try await engine.startClient() }
        guard case let .snapshot(snapshot)? = await events.next() else {
            Issue.record("Missing the active transport's real connection attempt")
            return
        }
        #expect(snapshot.connection == .connecting)
        #expect(await engine.currentSnapshot().connection == .connecting)
        await transport.complete()
        try await starting.value
        await engine.stop()
        guard case .disconnected = await engine.currentSnapshot().connection else {
            Issue.record("A stopped active transport still owns the table")
            return
        }
    }
}

private actor StartupTransport: MultiplayerTransport {
    nonisolated let id = "startup-fixture"
    nonisolated let capabilities = TransportCapabilities(isOrderedReliable: true, supportsTargetedSend: true)
    nonisolated let events: AsyncStream<MultiplayerTransportEvent>
    nonisolated let incomingEnvelopes = AsyncStream<MultiplayerEnvelope> { _ in }
    private let publication: AsyncStream<MultiplayerTransportEvent>.Continuation
    private let completion: AsyncStream<Void>.Continuation
    private let handshake: AsyncStream<Void>
    private let active: Bool

    init(active: Bool = false) {
        self.active = active
        (events, publication) = AsyncStream.makeStream()
        (handshake, completion) = AsyncStream.makeStream()
    }

    func connect() async throws {
        guard active else { return }
        publication.yield(.connecting)
        for await _ in handshake { break }
    }

    func emit(_ event: MultiplayerTransportEvent) { publication.yield(event) }
    func complete() { completion.finish() }
    func disconnect() async { completion.finish() }
    func send(_ envelope: MultiplayerEnvelope, to peers: Set<PeerID>) async throws {}
    func broadcast(_ envelope: MultiplayerEnvelope) async throws {}
}
