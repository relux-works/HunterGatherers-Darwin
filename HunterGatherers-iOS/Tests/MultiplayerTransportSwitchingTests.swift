import Foundation
import Testing
import Relux
import MultiplayerAPI
import MultiplayerCore
@testable import TundraClans

@Suite("Multiplayer transport switching", .serialized)
struct MultiplayerTransportSwitchingTests {
    // Leaving an Apple session keeps its engine available at camp. Replacing the engine
    // must use the stronger disconnect operation so the old transport cannot take new offers.
    @Test func aSessionExitAndAnEngineShutdownHaveDifferentLifetimes() async throws {
        let tracker = SwitchingTransportTracker()
        let transport = SwitchingTransport(name: "standalone", tracker: tracker)
        let engine = MultiplayerEngine(transport: transport, localClientID: ClientID("local"))
        try await engine.startClient()
        await engine.leaveSession()
        #expect(await transport.leftSession)
        #expect(await !tracker.didDisconnect("standalone"))
        await engine.stop()
        #expect(await tracker.didDisconnect("standalone"))
    }

    @Test func leavingOnlineRestoresAFreshSharePlayListener() async throws {
        try await ReluxTestIsolation.shared.withExclusiveRelux {
            let relux = await Relux(
                logger: Relux.Testing.Logger(),
                appStore: Relux.Store(),
                rootSaga: Relux.RootSaga()
            )

            let suiteName = "MultiplayerTransportSwitchingTests.\(UUID().uuidString)"
            let lobbyStore = LobbyIdentityStore(suiteName: suiteName)
            let matchStore = MultiplayerMatchStore(suiteName: suiteName)
            let tracker = SwitchingTransportTracker()
            let localClientID = ClientID("local-client")

            let (relayHandshake, releaseRelay) = AsyncStream<Void>.makeStream()
            let initialSharePlay = SwitchingTransport(name: "shareplay-initial", tracker: tracker)
            let initialEngine = MultiplayerEngine(transport: initialSharePlay, localClientID: localClientID)
            let multiplayerState = await MainActor.run { MultiplayerState(localClientID: localClientID) }
            let saga = MultiplayerSaga(
                engine: initialEngine,
                lobbyIdentityStore: lobbyStore,
                matchStore: matchStore,
                makeSharePlayEngine: {
                    MultiplayerEngine(
                        transport: SwitchingTransport(name: "shareplay-restored", tracker: tracker),
                        localClientID: localClientID
                    )
                },
                makeRelayEngine: { roomCode in
                    MultiplayerEngine(
                        transport: SwitchingTransport(name: "relay-\(roomCode)", tracker: tracker, handshake: relayHandshake),
                        localClientID: localClientID
                    )
                }
            )

            let module = await MainActor.run { MultiplayerModule(state: multiplayerState, saga: saga) }
            _ = await relux.register { module }
            await saga.injectDispatcher(relux.dispatcher)

            await relux.dispatcher.actions { MultiplayerEffect.startSharePlayListening }
            try await waitUntil {
                await tracker.didConnect("shareplay-initial")
            }

            // The real saga must publish the pending relay on the UI state before its
            // socket finishes connecting. Cleanup also releases a failed test's transport.
            let join = Task { await relux.dispatcher.actions { MultiplayerEffect.startRelaySession(room: " ab-cd ") } }
            defer { releaseRelay.finish() }
            try await waitUntil(timeout: 5) {
                guard await tracker.didConnect("relay-ABCD") else { return false }
                return await MainActor.run {
                    multiplayerState.activeTransport == .online(roomCode: "ABCD")
                        && multiplayerState.snapshot.connection == .connecting
                }
            }
            releaseRelay.finish()
            await join.value
            try await waitUntil {
                let selection = await MainActor.run { multiplayerState.activeTransport }
                guard selection == .online(roomCode: "ABCD") else { return false }
                return await tracker.didConnect("relay-ABCD")
            }

            await relux.dispatcher.actions { MultiplayerEffect.leaveSession }
            try await waitUntil {
                let selection = await MainActor.run { multiplayerState.activeTransport }
                guard selection == .sharePlay else { return false }
                return await tracker.didConnect("shareplay-restored")
            }

            #expect(await tracker.didDisconnect("shareplay-initial"))
            #expect(await tracker.didDisconnect("relay-ABCD"))
        }
    }
}

private actor SwitchingTransportTracker {
    private var connected: Set<String> = []
    private var disconnected: Set<String> = []

    func recordConnected(_ name: String) {
        connected.insert(name)
    }

    func recordDisconnected(_ name: String) {
        disconnected.insert(name)
    }

    func didConnect(_ name: String) -> Bool {
        connected.contains(name)
    }

    func didDisconnect(_ name: String) -> Bool {
        disconnected.contains(name)
    }
}

private actor SwitchingTransport: MultiplayerTransport {
    nonisolated let id: String
    nonisolated let capabilities = TransportCapabilities(
        isOrderedReliable: true,
        supportsTargetedSend: true,
        maxPayloadBytes: nil
    )

    private let name: String
    private let tracker: SwitchingTransportTracker
    private let handshake: AsyncStream<Void>?
    private let eventsStream: AsyncStream<MultiplayerTransportEvent>
    private let eventContinuation: AsyncStream<MultiplayerTransportEvent>.Continuation
    private let incomingStream: AsyncStream<MultiplayerEnvelope>

    nonisolated var events: AsyncStream<MultiplayerTransportEvent> { eventsStream }
    nonisolated var incomingEnvelopes: AsyncStream<MultiplayerEnvelope> { incomingStream }

    init(name: String, tracker: SwitchingTransportTracker, handshake: AsyncStream<Void>? = nil) {
        self.handshake = handshake
        self.id = name
        self.name = name
        self.tracker = tracker
        (eventsStream, eventContinuation) = AsyncStream<MultiplayerTransportEvent>.makeStream()
        (incomingStream, _) = AsyncStream<MultiplayerEnvelope>.makeStream()
    }

    func connect() async throws {
        await tracker.recordConnected(name)
        eventContinuation.yield(.connecting)
        if let handshake { for await _ in handshake { break } }
        eventContinuation.yield(.connected(localPeer: PeerID("peer-\(name)"), peers: []))
    }

    private(set) var leftSession = false
    func leaveSession() async { leftSession = true }

    func disconnect() async {
        await tracker.recordDisconnected(name)
        eventContinuation.yield(.disconnected(reason: nil))
    }

    func send(_ envelope: MultiplayerEnvelope, to peers: Set<PeerID>) async throws {}
    func broadcast(_ envelope: MultiplayerEnvelope) async throws {}
}

private func waitUntil(
    timeout: TimeInterval = 2,
    condition: @escaping @Sendable () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    struct Timeout: Error {}
    throw Timeout()
}
