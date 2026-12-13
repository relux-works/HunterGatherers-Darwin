import CryptoKit
import Foundation
import MultiplayerAPI
import HunterGatherersCore

/// Events emitted by `MultiplayerEngine`.
public enum MultiplayerEngineEvent: Sendable, Equatable {
    /// A new snapshot of multiplayer state for UI.
    case snapshot(MultiplayerSnapshot)
    /// A committed command is ready to be applied to the local game loop.
    case readyToApply(sessionID: UUID, command: CommittedCommand)
    /// A proposed command was rejected by the host.
    case rejected(commandID: UUID, reason: String)
    /// The client detected a desync and should restart the match from the manifest and resync from seq 1.
    case needsFullResync(reason: String)
    /// A match ended and peers should transition back to lobby/setup state.
    case matchEnded(MatchEndedPayload)
}

/// Transport-agnostic multiplayer session engine.
///
/// Responsibilities:
/// - maintains lobby state and lobby-host election
/// - establishes `PeerID` ↔ `ClientID` mapping via handshake (`hello`)
/// - coordinates host-authoritative command replication (`commandProposed` → `commandCommitted`)
/// - pauses the match when connectivity is uncertain ("never play in the void")
/// - detects desync and requests full resync (manifest + committed log)
///
/// The engine is intentionally unaware of UI and game rules. It emits committed commands as events so that the
/// application can route them into the existing Relux game loop.
public actor MultiplayerEngine {
    private enum HeartbeatConfig {
        static let intervalSeconds: TimeInterval = 1.5
        static let timeoutSeconds: TimeInterval = 5.0
        static let initialGraceSeconds: TimeInterval = 3.0
    }

    private enum SyncRequestConfig {
        static let minRetryIntervalSeconds: TimeInterval = 1.0
    }

    private enum LobbyConfig {
        /// Sentinel session ID used to scope lobby messages.
        ///
        /// Each match uses a unique `SessionManifest.sessionID`.
        static let sessionID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    }

    private enum EndedSessionConfig {
        static let maxRemembered: Int = 8
    }

    private enum HostPauseSignal: Sendable, Equatable {
        case disconnected(ClientID)
        case networkUnstable(ClientID)
    }

    private struct ObservedClientStatus: Sendable, Equatable {
        let seq: Int
        let isStable: Bool
        let reason: String?
        let activeMatchSessionID: UUID?
        let updatedAt: Date
    }

    private let localClientID: ClientID
    private let transport: any MultiplayerTransport
    private let validator: any CommandValidating
    private let matchStore: (any MultiplayerMatchPersisting)?

    private var role: MultiplayerRole = .client
    private var manifest: SessionManifest?
    private var pendingMatchSessionID: UUID?
    private var endedMatchSessionIDs: [UUID] = []
    private var lobby: [ClientID: LobbyPlayerInfo] = [:]
    private var pendingLobbyUpdates: [(LobbyUpdatePayload, PeerID)] = []

    private var clientIDByPeerID: [PeerID: ClientID] = [:]
    private var peerIDByClientID: [ClientID: PeerID] = [:]

    private var localPeerID: PeerID?
    private var peers: Set<PeerID> = []
    private var connection: MultiplayerConnectionState = .idle
    private var sync: MultiplayerSyncState = .awaitingManifest

    private var lastCommittedSeq: Int = 0
    private var lastAppliedSeq: Int = 0

    private var committedBySeq: [Int: CommittedCommand] = [:]

    /// Best-effort tracking of peers that have already received a sync snapshot for the current match session.
    ///
    /// Why this exists:
    /// - SharePlay can miss/delay `.peerJoined` events; the host also uses `hello` as a reliable “I exist” signal.
    /// - Clients send a `hello` after processing `syncResponse` to converge `PeerID` ↔ `ClientID` mapping.
    /// - Without idempotence this can create a `hello` ↔ `syncResponse` feedback loop.
    ///
    /// This set is an optimization (not an authority signal) and is cleared on disconnect/match reset.
    private var didSendSyncToPeerIDs: Set<PeerID> = []

    private var connectionEstablishedAt: Date?

    private var heartbeatTask: Task<Void, Never>?
    private var firstSeenAtByClientID: [ClientID: Date] = [:]
    private var lastPongAtByClientID: [ClientID: Date] = [:]
    private var lastKnownAppliedSeqByClientID: [ClientID: Int] = [:]
    private var lastSentPauseSignal: HostPauseSignal?
    private var hostReportedPauseSignal: HostPauseSignal?
    private var lastHostHeartbeatAt: Date?
    private var lastHostReportedAppliedSeq: Int?
    private var matchEstablishedAt: Date?
    private var lastSyncRequestSessionID: UUID?
    private var lastSyncRequestFromSeq: Int?
    private var lastSyncRequestAt: Date?
    private var isResyncing: Bool = false
    private var cachedAppliedCommandsHash: (seq: Int, hex: String)?
    private var lastClientStatusByClientID: [ClientID: ObservedClientStatus] = [:]
    private var localClientStatusSeq: Int = 0

    private var eventContinuation: AsyncStream<MultiplayerEngineEvent>.Continuation?
    /// Stream of engine events (snapshots, commits, resync requests).
    public private(set) lazy var events: AsyncStream<MultiplayerEngineEvent> = {
        let (stream, continuation) = AsyncStream<MultiplayerEngineEvent>.makeStream()
        self.eventContinuation = continuation
        return stream
    }()

    private var tasks: [Task<Void, Never>] = []

    /// Creates a multiplayer engine.
    ///
    /// - Parameters:
    ///   - transport: Transport adapter responsible for connectivity and delivering envelopes.
    ///   - localClientID: Stable identity for the current device/user (persisted by the app).
    ///   - validator: Optional command validator used by the host to accept/reject proposed commands.
    public init(
        transport: any MultiplayerTransport,
        localClientID: ClientID,
        validator: any CommandValidating = AcceptAllCommandValidator(),
        matchStore: (any MultiplayerMatchPersisting)? = nil
    ) {
        self.localClientID = localClientID
        self.transport = transport
        self.validator = validator
        self.matchStore = matchStore
    }

    deinit {
        eventContinuation?.finish()
    }

    /// Starts the engine as host and connects the transport.
    ///
    /// This path is primarily used for non-SharePlay transports (or tests) where the host starts the match
    /// before peers join. SharePlay typically connects first and then uses `becomeHost(manifest:)`.
    public func startHosting(manifest: SessionManifest) async throws {
        await reset()
        role = .host
        self.manifest = manifest
        sync = .synced
        try await startTransport()
        emitSnapshot()
    }

    /// Starts the engine as a non-host client and connects the transport.
    ///
    /// The engine will wait for a manifest and sync responses from the host.
    public func startClient() async throws {
        await reset()
        role = .client
        manifest = nil
        sync = .awaitingManifest
        try await startTransport()
        emitSnapshot()
    }

    /// Switches the engine into host mode while keeping the current transport connection.
    ///
    /// This is used for SharePlay where participants typically connect first, then the host starts the match.
    public func becomeHost(manifest: SessionManifest) async throws {
        guard localPeerID != nil else { throw MultiplayerTransportError.notConnected }
        if let host = lobbyHostPeerID(), host != localPeerID {
            throw MultiplayerEngineError.notLobbyHost
        }
        guard manifest.hostClientID == localClientID else {
            throw MultiplayerEngineError.notLobbyHost
        }

        role = .host
        self.manifest = manifest
        sync = .synced

        lastCommittedSeq = 0
        lastAppliedSeq = 0
        committedBySeq.removeAll()
        didSendSyncToPeerIDs.removeAll()

        try await broadcastFullSync()
        didSendSyncToPeerIDs.formUnion(peers)
        emitSnapshot()
    }

    /// Leaves the current transport session but keeps the engine alive to join a future session.
    public func leaveSession() async {
        await transport.leaveSession()
    }

    /// Ends the current transport session for all participants, if supported.
    ///
    /// In SharePlay this ends the underlying `GroupSession` (equivalent to `GroupSession.end()`).
    ///
    /// - Important: This is a transport-level operation. It is separate from ending a match (`endMatch`).
    public func endTransportSessionForAll(message: String? = nil) async throws {
        guard localPeerID != nil else { throw MultiplayerTransportError.notConnected }
        if let manifest {
            guard manifest.hostClientID == localClientID else { throw MultiplayerEngineError.notMatchHost }
        } else {
            guard isLocalLobbyHost() else { throw MultiplayerEngineError.notLobbyHost }
        }

        guard let ending = transport as? any MultiplayerTransportSessionEnding else {
            throw MultiplayerTransportError.underlying("Transport does not support ending the session.")
        }

        await ending.endSessionForAll(reason: message.map(DisconnectReason.init(message:)))
    }

    /// Starts a full resync from the match host (from sequence 1).
    ///
    /// Intended as a recovery mechanism after detecting a desync.
    public func beginFullResyncFromStart() async {
        guard role == .client else { return }
        guard let manifest else { return }
        guard localPeerID != nil else { return }

        isResyncing = true
        lastCommittedSeq = 0
        lastAppliedSeq = 0
        committedBySeq.removeAll()
        cachedAppliedCommandsHash = nil
        lastKnownAppliedSeqByClientID[localClientID] = 0

        // A full resync is triggered when the local log is suspected wrong (hash mismatch or
        // Force Resync). The persisted record was written from that diverged log, so it is
        // tainted: clear it before requesting sync. Otherwise `seedFromPersistenceIfAvailable`
        // would restore `lastAppliedSeq` from the tainted prefix and suppress re-emission of
        // seqs 1…prefix, leaving the game loop on stale data while the engine's hash silently
        // re-matches the host.
        await matchStore?.clear(sessionID: manifest.sessionID)

        await requestSync(fromSeq: 1, force: true)
        emitSnapshot()
    }

    /// Host-only: replays the committed command log from sequence 1 by re-emitting `.readyToApply` events.
    ///
    /// This is intended as a recovery mechanism when the host suspects its local game loop state is corrupted.
    /// It does not modify the authoritative committed log.
    public func replayCommittedCommandsFromStart() async {
        guard role == .host else { return }
        guard let manifest else { return }

        isResyncing = true
        emitSnapshot()

        let committed = committedBySeq.keys
            .sorted()
            .compactMap { committedBySeq[$0] }

        for entry in committed {
            eventContinuation?.yield(.readyToApply(sessionID: manifest.sessionID, command: entry))
        }

        isResyncing = false
        emitSnapshot()
    }

    /// Stops the engine and disconnects the transport.
    public func stop() async {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        await transport.disconnect()
        connection = .disconnected(reason: nil)
        peers.removeAll()
        localPeerID = nil
        connectionEstablishedAt = nil
        emitSnapshot()
    }

    /// Submits a gameplay command.
    ///
    /// This overload generates a fresh `commandID` internally. Prefer the `commandID` overload when the caller
    /// maintains optimistic UI state and needs to correlate a later `commandCommitted` / `rejectCommand`.
    ///
    /// - Host: validates and commits immediately.
    /// - Client: proposes the command to the host.
    public func submit(_ command: GameCommand) async throws {
        try await submit(command, commandID: UUID())
    }

    /// Submits a gameplay command with a caller-supplied `commandID`.
    ///
    /// The host echoes this ID back in `commandCommitted` / `rejectCommand`, allowing the application layer to
    /// reconcile optimistic UI state (and remain unambiguous after reconnect).
    public func submit(_ command: GameCommand, commandID: UUID) async throws {
        guard let local = localPeerID else {
            throw MultiplayerTransportError.notConnected
        }
        guard let manifest else {
            throw CommandValidationError("Client is not synced yet.")
        }
        if let pause = matchPauseReason(for: manifest) {
            throw MultiplayerEngineError.matchPaused(pause)
        }
        switch role {
        case .host:
            try await commit(command: command, commandID: commandID, proposer: local, manifest: manifest)
        case .client:
            let proposal = CommandProposedPayload(commandID: commandID, baseSeq: lastAppliedSeq, command: command)
            let envelope = MultiplayerEnvelope(
                sessionID: manifest.sessionID,
                sender: local,
                payload: .commandProposed(proposal)
            )
            try await transport.broadcast(envelope)
        }
    }

    /// Ends the active match.
    ///
    /// Only the match host may end the match. Non-host peers should call `leaveSession()` instead.
    public func endMatch(message: String? = nil) async throws {
        guard let localPeerID else { throw MultiplayerTransportError.notConnected }
        guard let manifest else { throw MultiplayerEngineError.noActiveMatch }
        guard manifest.hostClientID == localClientID else { throw MultiplayerEngineError.notMatchHost }

        let payload = MatchEndedPayload(endedByClientID: localClientID, message: message)
        let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: localPeerID, payload: .matchEnded(payload))
        try await transport.broadcast(envelope)
        await handleMatchEnded(payload, sessionID: manifest.sessionID)
    }

    /// Host-only: pushes a full sync snapshot (manifest + committed log) to all peers.
    ///
    /// This is intended as a manual recovery mechanism (e.g. when a peer reconnects and SharePlay delivery
    /// is temporarily inconsistent).
    public func pushFullSyncToPeers() async throws {
        guard let manifest else { throw MultiplayerEngineError.noActiveMatch }
        guard manifest.hostClientID == localClientID else { throw MultiplayerEngineError.notMatchHost }
        try await broadcastFullSync()
        didSendSyncToPeerIDs.formUnion(peers)
    }

    /// Updates the local lobby identity (name/color/ready) and sends it to the lobby host.
    ///
    /// This method is ignored once a match manifest is active.
    public func updateLobby(displayName: String, preferredColor: PlayerColor?, isReady: Bool) async throws {
        guard let localPeer = localPeerID else {
            throw MultiplayerTransportError.notConnected
        }
        guard manifest == nil else { return }

        // Keep a local copy so UI updates immediately even before host snapshot arrives.
        lobby[localClientID] = LobbyPlayerInfo(
            clientID: localClientID,
            displayName: displayName,
            preferredColor: preferredColor,
            isReady: isReady,
            isConnected: true
        )
        emitSnapshot()

        let payload = LobbyUpdatePayload(clientID: localClientID, displayName: displayName, preferredColor: preferredColor, isReady: isReady)
        let envelope = MultiplayerEnvelope(
            sessionID: currentSessionID(),
            sender: localPeer,
            payload: .lobbyUpdate(payload)
        )

        if let hostPeer = lobbyHostPeerID(), hostPeer == localPeerID {
            await handleLobbyUpdate(payload, from: localPeer, isAuthoritativeHost: true)
            return
        }

        // Send to lobby host if possible; otherwise broadcast.
        if let hostPeer = lobbyHostPeerID(), hostPeer != localPeerID {
            do {
                try await transport.send(envelope, to: [hostPeer])
                return
            } catch {
                // fall back to broadcast
            }
        }
        try await transport.broadcast(envelope)
    }

    /// Reports local connection stability to the match host (and/or peers).
    ///
    /// This is an out-of-band signal used to proactively pause the match during transient network changes.
    /// The engine also updates its local pause state immediately (so local input is disabled right away).
    public func setLocalNetworkStability(isStable: Bool, reason: String? = nil) async {
        let previousPauseSignal: HostPauseSignal? = {
            guard let manifest, manifest.hostClientID == localClientID else { return nil }
            return pauseSignalForHeartbeat()
        }()

        localClientStatusSeq += 1
        let payload = ClientStatusPayload(
            clientID: localClientID,
            seq: localClientStatusSeq,
            isStable: isStable,
            reason: reason,
            activeMatchSessionID: manifest?.sessionID
        )

        lastClientStatusByClientID[localClientID] = ObservedClientStatus(
            seq: payload.seq,
            isStable: payload.isStable,
            reason: payload.reason,
            activeMatchSessionID: payload.activeMatchSessionID,
            updatedAt: Date()
        )

        if let localPeerID {
            let envelope = MultiplayerEnvelope(sessionID: currentSessionID(), sender: localPeerID, payload: .clientStatus(payload))

            // Best-effort: try targeted send to host when possible, otherwise broadcast.
            if let manifest, manifest.hostClientID != localClientID, transport.capabilities.supportsTargetedSend {
                let hostPeer = peerIDByClientID[manifest.hostClientID] ?? lobbyHostPeerID()
                if let hostPeer {
                    do {
                        try await transport.send(envelope, to: [hostPeer])
                    } catch {
                        try? await transport.broadcast(envelope)
                    }
                } else {
                    try? await transport.broadcast(envelope)
                }
            } else {
                try? await transport.broadcast(envelope)
            }
        }

        // If we are the match host, propagate pause/resume quickly via heartbeat.
        if let manifest, manifest.hostClientID == localClientID {
            let newPauseSignal = pauseSignalForHeartbeat()
            if newPauseSignal != previousPauseSignal {
                await sendHeartbeatTick()
            }
        }

        emitSnapshot()
    }

    /// Returns a point-in-time snapshot of multiplayer state for UI.
    public func currentSnapshot() -> MultiplayerSnapshot {
        buildSnapshot()
    }

    // MARK: - Internals

    private func reset() async {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        peers.removeAll()
        localPeerID = nil
        connection = .idle
        sync = .awaitingManifest
        lobby.removeAll()
        pendingLobbyUpdates.removeAll()
        clientIDByPeerID.removeAll()
        peerIDByClientID.removeAll()
        lastCommittedSeq = 0
        lastAppliedSeq = 0
        committedBySeq.removeAll()
        didSendSyncToPeerIDs.removeAll()

        pendingMatchSessionID = nil
        endedMatchSessionIDs.removeAll()
        isResyncing = false
        cachedAppliedCommandsHash = nil
        matchEstablishedAt = nil

        connectionEstablishedAt = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        lastPongAtByClientID.removeAll()
        firstSeenAtByClientID.removeAll()
        lastKnownAppliedSeqByClientID.removeAll()
        lastSentPauseSignal = nil
        hostReportedPauseSignal = nil
        lastHostHeartbeatAt = nil
        lastHostReportedAppliedSeq = nil
        lastSyncRequestSessionID = nil
        lastSyncRequestFromSeq = nil
        lastSyncRequestAt = nil
        lastClientStatusByClientID.removeAll()
    }

    private func startTransport() async throws {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()

        // The transport announces a real connection attempt. Starting a passive
        // invitation observer leaves the engine idle until the user actually joins.

        tasks.append(Task { [transport] in
            for await event in transport.events {
                await self.handleTransportEvent(event)
            }
        })

        tasks.append(Task { [transport] in
            for await envelope in transport.incomingEnvelopes {
                await self.handleEnvelope(envelope)
            }
        })

        try await transport.connect()
    }

    private func handleTransportEvent(_ event: MultiplayerTransportEvent) async {
        switch event {
        case .connecting:
            connection = .connecting
        case let .connected(localPeer, peers):
            localPeerID = localPeer
            self.peers = peers
            connection = .connected(localPeer: localPeer, peers: peers)
            connectionEstablishedAt = Date()

            peerIDByClientID[localClientID] = localPeer
            lastPongAtByClientID[localClientID] = Date()
            firstSeenAtByClientID[localClientID] = Date()
            lastKnownAppliedSeqByClientID[localClientID] = lastAppliedSeq

            if lobby[localClientID] == nil {
                lobby[localClientID] = LobbyPlayerInfo(
                    clientID: localClientID,
                    displayName: "Player",
                    preferredColor: nil,
                    isReady: false,
                    isConnected: true
                )
            } else {
                var entry = lobby[localClientID] ?? LobbyPlayerInfo(clientID: localClientID, displayName: "Player")
                entry.isConnected = true
                lobby[localClientID] = entry
            }

            await sendHelloBroadcast()

            // SharePlay may connect with peers already present; send initial sync/lobby snapshot to them.
            for peerID in peers {
                await sendHello(to: [peerID])
                await maybeSendSyncToNewPeer(peerID)
                await maybeSendLobbySnapshotToNewPeer(peerID)
            }

            if !pendingLobbyUpdates.isEmpty {
                let buffered = pendingLobbyUpdates
                pendingLobbyUpdates.removeAll()
                for (update, sender) in buffered {
                    await handleLobbyUpdate(update, from: sender)
                }
            }

            startHeartbeatLoopIfNeeded()

            // Reconnect recovery: if we already have a manifest, proactively request a sync from the host.
            // This reduces the window where the client is reconnected but still stale.
            if role == .client, manifest != nil {
                await requestSync(fromSeq: lastAppliedSeq + 1, force: true)
            }
        case let .peerJoined(peerID):
            peers.insert(peerID)
            if let localPeerID, case .connected = connection {
                connection = .connected(localPeer: localPeerID, peers: peers)
            }
            await sendHello(to: [peerID])
            await maybeSendSyncToNewPeer(peerID)
            await maybeSendLobbySnapshotToNewPeer(peerID)
            await maybeSendLocalLobbyUpdateToHost()
        case let .peerLeft(peerID):
            peers.remove(peerID)
            didSendSyncToPeerIDs.remove(peerID)
            if let clientID = clientIDByPeerID.removeValue(forKey: peerID) {
                peerIDByClientID.removeValue(forKey: clientID)
                markClientDisconnectedForMatchPause(clientID)
            } else if let manifest, manifest.hostClientID == localClientID {
                // If we don't have an identity mapping yet, conservatively treat the peer leave as a seated-player
                // disconnect. This prevents "moves in the void" while identities converge.
                for player in manifest.players where player.clientID != localClientID {
                    markClientDisconnectedForMatchPause(player.clientID)
                }
            }
            if let localPeerID, case .connected = connection {
                connection = .connected(localPeer: localPeerID, peers: peers)
            }
            await maybeSendLocalLobbyUpdateToHost()
            if manifest == nil, isLocalLobbyHost() {
                await broadcastLobbySnapshot(hostClientID: localClientID)
            }
        case let .disconnected(reason):
            connection = .disconnected(reason: reason)
            localPeerID = nil
            peers.removeAll()
            clientIDByPeerID.removeAll()
            peerIDByClientID.removeAll()
            didSendSyncToPeerIDs.removeAll()
            connectionEstablishedAt = nil
            heartbeatTask?.cancel()
            heartbeatTask = nil
            lastPongAtByClientID.removeAll()
            firstSeenAtByClientID.removeAll()
            lastKnownAppliedSeqByClientID.removeAll()
            lastSentPauseSignal = nil
            hostReportedPauseSignal = nil
            lastHostHeartbeatAt = nil
            lastHostReportedAppliedSeq = nil
            lastSyncRequestSessionID = nil
            lastSyncRequestFromSeq = nil
            lastSyncRequestAt = nil
            lastClientStatusByClientID.removeAll()
            for clientID in Array(lobby.keys) {
                guard var entry = lobby[clientID] else { continue }
                entry.isConnected = false
                lobby[clientID] = entry
            }

            // A transport-level disconnect with a reason is treated as a terminal session end (e.g. SharePlay invalidated).
            // In that case, clear match + lobby state so we can cleanly join a future session.
            if reason != nil {
                await resetMatchState()
                lobby.removeAll()
                pendingLobbyUpdates.removeAll()
            }
        }
        emitSnapshot()
    }

    private func handleEnvelope(_ envelope: MultiplayerEnvelope) async {
        guard envelope.protocolVersion == MultiplayerProtocolVersion.current else { return }

        // Always accept "out-of-band" identity + heartbeat messages so peers can recover from missed
        // match lifecycle events (e.g. a client missed `matchEnded` while disconnected).
        switch envelope.payload {
        case let .hello(hello):
            await handleHello(hello, from: envelope.sender)
            return
        case let .ping(ping):
            await handlePing(ping, from: envelope.sender, envelopeSessionID: envelope.sessionID)
            return
        case let .pong(pong):
            await handlePong(pong, from: envelope.sender)
            return
        case let .clientStatus(status):
            await handleClientStatus(status, from: envelope.sender)
            return
        default:
            break
        }

        // Drop straggler messages for recently-ended sessions.
        if endedMatchSessionIDs.contains(envelope.sessionID) {
            return
        }

        // RFC §14.1: only the authority commits. Reject authority-asserting payloads
        // (committed commands, sync responses, manifests, match end) from a peer we can
        // positively identify as a non-host client, so a forged/hostile peer cannot
        // overwrite the log, hijack the match, or end it for everyone.
        guard isAuthorizedAuthoritySender(envelope) else { return }

        // Lobby-scoped messages use the lobby session ID.
        if envelope.sessionID == LobbyConfig.sessionID {
            switch envelope.payload {
            case let .lobbyUpdate(update):
                await handleLobbyUpdate(update, from: envelope.sender)
            case let .lobbySnapshot(snapshot):
                await handleLobbySnapshot(snapshot, from: envelope.sender)
            default:
                break
            }
            return
        }

        // Match-scoped messages use a non-lobby session ID.
        if let current = manifest {
            guard envelope.sessionID == current.sessionID else {
                // If we receive a sync response for a new session, accept it as a match restart.
                if case let .syncResponse(syncResponse) = envelope.payload {
                    await handleSyncResponse(syncResponse, from: envelope.sender)
                } else if case let .manifest(incomingManifest) = envelope.payload {
                    await handleIncomingManifest(incomingManifest)
                }
                return
            }
        } else {
            // Without a manifest, avoid mixing two match sessions by "locking" onto the first one we see.
            if let pendingMatchSessionID, envelope.sessionID != pendingMatchSessionID {
                return
            }
            if pendingMatchSessionID == nil {
                switch envelope.payload {
                case .manifest, .syncResponse, .commandCommitted:
                    pendingMatchSessionID = envelope.sessionID
                default:
                    break
                }
            }
        }

        switch envelope.payload {
        case .hello, .ping, .pong, .clientStatus:
            break
        case let .manifest(incomingManifest):
            await handleIncomingManifest(incomingManifest)
        case let .syncResponse(syncResponse):
            await handleSyncResponse(syncResponse, from: envelope.sender)
        case let .commandProposed(proposed):
            await handleCommandProposed(proposed, from: envelope.sender)
        case let .commandCommitted(committed):
            await handleCommandCommitted(committed, from: envelope.sender)
        case let .rejectCommand(rejection):
            eventContinuation?.yield(.rejected(commandID: rejection.commandID, reason: rejection.reason))
        case let .syncRequest(request):
            await handleSyncRequest(request, from: envelope.sender)
        case let .matchEnded(payload):
            await handleMatchEnded(payload, sessionID: envelope.sessionID)
        case .lobbyUpdate, .lobbySnapshot:
            break
        }
    }

    /// Whether an authority-asserting payload may be trusted from its sender.
    ///
    /// Accepts when the sender is unmapped (initial handshake, or a host reconnecting with a
    /// fresh PeerID) or maps to the payload's declared host; rejects only a sender we can
    /// positively identify as a different, non-host client. Non-authority payloads pass through.
    private func isAuthorizedAuthoritySender(_ envelope: MultiplayerEnvelope) -> Bool {
        let expectedHost: ClientID?
        switch envelope.payload {
        case .commandCommitted, .matchEnded:
            expectedHost = manifest?.hostClientID
        case let .syncResponse(response):
            expectedHost = response.manifest.hostClientID
        case let .manifest(incoming):
            expectedHost = incoming.hostClientID
        default:
            return true
        }
        // No manifest to authenticate against yet (pre-match handshake): defer to the
        // existing session-locking / role guards downstream.
        guard let expectedHost else { return true }
        guard let senderClientID = clientIDByPeerID[envelope.sender] else { return true }
        return senderClientID == expectedHost
    }

    private func handleHello(_ hello: HelloPayload, from peer: PeerID) async {
        firstSeenAtByClientID[hello.clientID] = firstSeenAtByClientID[hello.clientID] ?? Date()
        clientIDByPeerID[peer] = hello.clientID

        if let previousPeer = peerIDByClientID[hello.clientID], previousPeer != peer {
            clientIDByPeerID.removeValue(forKey: previousPeer)
        }
        peerIDByClientID[hello.clientID] = peer

        // A hello means a fresh engine instance on that client, whose status stream seq
        // restarts at 1. Drop the old record or every status it sends (including the
        // "stable again" after a crash-relaunch) is discarded as stale and the match
        // can stay paused forever.
        lastClientStatusByClientID.removeValue(forKey: hello.clientID)

        if var entry = lobby[hello.clientID] {
            entry.isConnected = true
            if entry.displayName.isEmpty || entry.displayName == "Player" {
                entry.displayName = hello.displayName
            }
            lobby[hello.clientID] = entry
        } else {
            lobby[hello.clientID] = LobbyPlayerInfo(
                clientID: hello.clientID,
                displayName: hello.displayName,
                preferredColor: nil,
                isReady: false,
                isConnected: true
            )
        }

        // If we are the current lobby host, broadcast the updated lobby snapshot so everyone converges.
        if manifest == nil, isLocalLobbyHost() {
            await broadcastLobbySnapshot(hostClientID: localClientID)
        }

        // SharePlay can miss/delay participant events. If we're the match host, treat `hello` as a reliable
        // signal that the peer is present and push a sync snapshot directly.
        //
        // This is idempotent (per peer) to avoid a `hello` ↔ `syncResponse` feedback loop during reconnect churn.
        if role == .host, manifest != nil, peer != localPeerID {
            await maybeSendSyncToNewPeer(peer)
        }

        // If the lobby host changed (or joined late), re-send the local lobby update to the host.
        await maybeSendLocalLobbyUpdateToHost()
        emitSnapshot()
    }

    private func handleMatchEnded(_ payload: MatchEndedPayload, sessionID: UUID) async {
        eventContinuation?.yield(.matchEnded(payload))
        rememberEndedMatchSessionID(sessionID)
        await matchStore?.clear(sessionID: sessionID)
        await resetMatchState()
        clearLobbyReadyFlags()
        emitSnapshot()
    }

    private func sendHelloBroadcast() async {
        guard let localPeerID else { return }
        let displayName = lobby[localClientID]?.displayName ?? "Player"
        let payload = HelloPayload(clientID: localClientID, displayName: displayName)
        let envelope = MultiplayerEnvelope(sessionID: currentSessionID(), sender: localPeerID, payload: .hello(payload))

        do {
            try await transport.broadcast(envelope)
        } catch {
            // Best-effort.
        }
    }

    private func sendHello(to peers: Set<PeerID>) async {
        guard let localPeerID else { return }
        guard !peers.isEmpty else { return }
        let displayName = lobby[localClientID]?.displayName ?? "Player"
        let payload = HelloPayload(clientID: localClientID, displayName: displayName)
        let envelope = MultiplayerEnvelope(sessionID: currentSessionID(), sender: localPeerID, payload: .hello(payload))

        if transport.capabilities.supportsTargetedSend {
            try? await transport.send(envelope, to: peers)
        } else {
            try? await transport.broadcast(envelope)
        }
    }

    private func handleIncomingManifest(_ incoming: SessionManifest) async {
        // Clients accept the manifest; hosts ignore unexpected manifest updates for now.
        guard role == .client else { return }
        if let existing = manifest, existing.sessionID != incoming.sessionID {
            rememberEndedMatchSessionID(existing.sessionID)
            await matchStore?.clear(sessionID: existing.sessionID)
            lastCommittedSeq = 0
            lastAppliedSeq = 0
            committedBySeq.removeAll()
        }
    
        pendingMatchSessionID = nil
        manifest = incoming
        sync = .synced
        matchEstablishedAt = Date()
        hostReportedPauseSignal = nil
        lastHostHeartbeatAt = nil
        await seedFromPersistenceIfAvailable(sessionID: incoming.sessionID)
        await sendHelloBroadcast()
        await requestSync(fromSeq: lastAppliedSeq + 1, force: true)
        await persistCurrentMatchState()
        emitSnapshot()
    }

    private func handleLobbyUpdate(_ update: LobbyUpdatePayload, from peer: PeerID, isAuthoritativeHost: Bool = false) async {
        guard manifest == nil else { return }
        guard localPeerID != nil else {
            pendingLobbyUpdates.append((update, peer))
            return
        }
        guard let hostPeer = lobbyHostPeerID() else { return }

        // Only the lobby host applies updates and broadcasts a snapshot.
        if !isAuthoritativeHost {
            guard hostPeer == localPeerID else { return }
        }
        let hostClientID = localClientID

        if let mapped = clientIDByPeerID[peer] {
            if mapped != update.clientID {
                // Ignore if peer attempts to update a different client ID.
                return
            }
        } else {
            // If we haven't seen a hello yet, treat this update as a weak identity signal so the lobby
            // doesn't lose updates due to message ordering when a peer joins late.
            if peerIDByClientID[update.clientID] == nil {
                clientIDByPeerID[peer] = update.clientID
                peerIDByClientID[update.clientID] = peer
            }
        }

        firstSeenAtByClientID[update.clientID] = firstSeenAtByClientID[update.clientID] ?? Date()

        var entry = lobby[update.clientID] ?? LobbyPlayerInfo(clientID: update.clientID, displayName: update.displayName)
        entry.displayName = update.displayName
        entry.isReady = update.isReady
        entry.isConnected = true

        if let requested = update.preferredColor {
            let isTakenByOther = lobby.values.contains(where: { $0.clientID != update.clientID && $0.isConnected && $0.preferredColor == requested })
            entry.preferredColor = isTakenByOther ? nil : requested
        } else {
            entry.preferredColor = nil
        }

        lobby[update.clientID] = entry
        await broadcastLobbySnapshot(hostClientID: hostClientID)
    }

    private func handleLobbySnapshot(_ snapshot: LobbySnapshotPayload, from sender: PeerID) async {
        guard manifest == nil else { return }
        if let hostPeer = lobbyHostPeerID(), hostPeer != sender {
            // Ignore non-host lobby snapshots to avoid split-brain overwrites.
            return
        }

        let previousLocal = lobby[localClientID]
        // Network payloads are untrusted: duplicate clientIDs in a malformed snapshot must
        // not crash the receiver (`uniqueKeysWithValues` traps on duplicates).
        lobby = Dictionary(snapshot.players.map { ($0.clientID, $0) }, uniquingKeysWith: { first, _ in first })

        // Ensure we never regress local lobby choices due to timing (e.g. host snapshot arriving before our lobby update).
        if let previousLocal {
            if var localEntry = lobby[localClientID] {
                if localEntry.displayName.isEmpty || localEntry.displayName == "Player" {
                    localEntry.displayName = previousLocal.displayName
                }
                if localEntry.preferredColor == nil, let preferred = previousLocal.preferredColor {
                    let isTakenByOther = lobby.values.contains(where: {
                        $0.clientID != localClientID && $0.isConnected && $0.preferredColor == preferred
                    })
                    if !isTakenByOther {
                        localEntry.preferredColor = preferred
                    }
                }
                if !localEntry.isReady, previousLocal.isReady {
                    localEntry.isReady = true
                }
                lobby[localClientID] = localEntry
            } else {
                var entry = previousLocal
                if let preferred = entry.preferredColor {
                    let isTakenByOther = lobby.values.contains(where: {
                        $0.clientID != localClientID && $0.isConnected && $0.preferredColor == preferred
                    })
                    if isTakenByOther {
                        entry.preferredColor = nil
                    }
                }
                lobby[localClientID] = entry
            }
        }
        emitSnapshot()
    }

    private func handleSyncResponse(_ response: SyncResponsePayload, from sender: PeerID) async {
        // Client: accept manifest + log.
        guard role == .client else { return }
        if let existing = manifest, existing.sessionID != response.manifest.sessionID {
            rememberEndedMatchSessionID(existing.sessionID)
            await matchStore?.clear(sessionID: existing.sessionID)
            lastCommittedSeq = 0
            lastAppliedSeq = 0
            committedBySeq.removeAll()
        }
    
        pendingMatchSessionID = nil
        await seedFromPersistenceIfAvailable(sessionID: response.manifest.sessionID)
        manifest = response.manifest
        sync = .synced
        matchEstablishedAt = Date()
        hostReportedPauseSignal = nil
        lastHostHeartbeatAt = nil
        await sendHelloBroadcast()
        lastSyncRequestSessionID = nil
        lastSyncRequestFromSeq = nil
        lastSyncRequestAt = nil

        for cmd in response.committed {
            committedBySeq[cmd.seq] = cmd
            lastCommittedSeq = max(lastCommittedSeq, cmd.seq)
        }
        cachedAppliedCommandsHash = nil
        await applyCommittedInOrder()
        isResyncing = false
        await persistCurrentMatchState()
        emitSnapshot()
    }

    private func handleCommandProposed(_ proposed: CommandProposedPayload, from proposer: PeerID) async {
        guard role == .host else { return }
        guard let manifest else { return }

        if let pause = matchPauseReason(for: manifest) {
            await reject(proposed.commandID, to: proposer, in: manifest, reason: pauseReasonMessage(pause))
            return
        }

        // Ensure the proposer is fully synced before committing a new command.
        // This prevents "moves in the void" during transient disconnects where messages may be delivered late.
        if proposed.baseSeq != lastAppliedSeq {
            await handleSyncRequest(.init(fromSeq: proposed.baseSeq + 1), from: proposer)
            await reject(
                proposed.commandID,
                to: proposer,
                in: manifest,
                reason: "Out of sync (expected seq \(lastAppliedSeq), got \(proposed.baseSeq)). Resyncing…"
            )
            return
        }

        do {
            // Resolve the proposer's seat (peer → client → assignment) so the validator can
            // enforce turn ownership. The host validates only remote proposals; its own
            // commands go straight to `commit` and are trusted (it is the authority).
            let proposerSeat: PlayerColor? = clientIDByPeerID[proposer].flatMap { clientID in
                manifest.players.first(where: { $0.clientID == clientID })?.playerColor
            }
            try await validator.validate(proposed.command, from: proposer, proposerSeat: proposerSeat)
            try await commit(command: proposed.command, commandID: proposed.commandID, proposer: proposer, manifest: manifest)
        } catch {
            let reason: String
            if let e = error as? CommandValidationError {
                reason = e.message
            } else {
                reason = String(describing: error)
            }
            await reject(proposed.commandID, to: proposer, in: manifest, reason: reason)
        }
    }

    private func handleCommandCommitted(_ committed: CommandCommittedPayload, from sender: PeerID) async {
        // The host is the sole committer; it must never ingest a committed command from a
        // peer (that would let a peer overwrite the authoritative log). Only clients apply.
        guard role == .client else { return }
        let cmd = CommittedCommand(seq: committed.seq, commandID: committed.commandID, command: committed.command)
        committedBySeq[cmd.seq] = cmd
        lastCommittedSeq = max(lastCommittedSeq, cmd.seq)
        cachedAppliedCommandsHash = nil

        // If we detect a gap, request a sync from the host.
        if role == .client, cmd.seq > lastAppliedSeq + 1 {
            if manifest != nil {
                await requestSync(fromSeq: lastAppliedSeq + 1, force: true)
            } else if let pendingMatchSessionID {
                await requestSync(sessionID: pendingMatchSessionID, fromSeq: lastAppliedSeq + 1, hostPeerHint: sender, force: true)
            }
        }

        await applyCommittedInOrder()
        await persistCurrentMatchState()
        emitSnapshot()
    }

    private func handleSyncRequest(_ request: SyncRequestPayload, from peer: PeerID) async {
        guard role == .host else { return }
        guard let manifest else { return }

        let fromSeq = max(1, request.fromSeq)
        let committed = committedBySeq.keys
            .sorted()
            .filter { $0 >= fromSeq }
            .compactMap { committedBySeq[$0] }

        let payload = SyncResponsePayload(manifest: manifest, committed: committed)
        guard let local = localPeerID else { return }
        let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: local, payload: .syncResponse(payload))

        do {
            try await transport.send(envelope, to: [peer])
            didSendSyncToPeerIDs.insert(peer)
        } catch {
            // Targeted send may be unsupported; fallback to broadcast.
            do {
                try await transport.broadcast(envelope)
                didSendSyncToPeerIDs.formUnion(peers)
            } catch {
                // Best-effort.
            }
        }
    }

    private func maybeSendSyncToNewPeer(_ peer: PeerID) async {
        guard role == .host else { return }
        guard let manifest else { return }
        guard let local = localPeerID else { return }
        guard peer != local else { return }
        // Avoid spamming sync snapshots when SharePlay delivers repeated `hello`/participant updates.
        guard !didSendSyncToPeerIDs.contains(peer) else { return }

        let committed = committedBySeq.keys
            .sorted()
            .compactMap { committedBySeq[$0] }

        let payload = SyncResponsePayload(manifest: manifest, committed: committed)
        let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: local, payload: .syncResponse(payload))

        do {
            try await transport.send(envelope, to: [peer])
            didSendSyncToPeerIDs.insert(peer)
        } catch {
            // Fall back to broadcast; SharePlay can temporarily fail targeted sends during reconnect churn.
            do {
                try await transport.broadcast(envelope)
                didSendSyncToPeerIDs.formUnion(peers)
            } catch {
                // Best-effort.
            }
        }
    }

    private func maybeSendLobbySnapshotToNewPeer(_ peer: PeerID) async {
        guard manifest == nil else { return }
        guard localPeerID != nil else { return }
        guard isLocalLobbyHost() else { return }
        let host = localClientID

        do {
            try await transport.send(lobbySnapshotEnvelope(hostClientID: host), to: [peer])
        } catch {
            // Best-effort.
        }
    }

    private func broadcastLobbySnapshot(hostClientID: ClientID) async {
        guard manifest == nil else { return }
        do {
            try await transport.broadcast(lobbySnapshotEnvelope(hostClientID: hostClientID))
        } catch {
            // Ignore.
        }
        emitSnapshot()
    }

    private func maybeSendLocalLobbyUpdateToHost() async {
        guard manifest == nil else { return }
        guard let localPeer = localPeerID else { return }
        guard let hostPeer = lobbyHostPeerID(), hostPeer != localPeer else { return }
        guard let entry = lobby[localClientID] else { return }

        let payload = LobbyUpdatePayload(
            clientID: localClientID,
            displayName: entry.displayName,
            preferredColor: entry.preferredColor,
            isReady: entry.isReady
        )
        let envelope = MultiplayerEnvelope(sessionID: currentSessionID(), sender: localPeer, payload: .lobbyUpdate(payload))

        do {
            try await transport.send(envelope, to: [hostPeer])
            return
        } catch {
            // fall back to broadcast
        }

        // Best-effort; broadcast for transports without targeted send or if host peer is unknown.
        try? await transport.broadcast(envelope)
    }

    private func lobbySnapshotEnvelope(hostClientID: ClientID) -> MultiplayerEnvelope {
        let players = lobby.values.sorted(by: { $0.clientID.rawValue < $1.clientID.rawValue })
        let payload = LobbySnapshotPayload(hostClientID: hostClientID, players: players)
        let sender = localPeerID ?? peerIDByClientID[hostClientID] ?? "unknown"
        return MultiplayerEnvelope(
            sessionID: currentSessionID(),
            sender: sender,
            payload: .lobbySnapshot(payload)
        )
    }

    private func lobbyHostPeerID() -> PeerID? {
        guard let localPeerID else { return nil }
        let allPeers = peers.union([localPeerID])
        return allPeers.min(by: { $0.rawValue < $1.rawValue })
    }

    private func isLocalLobbyHost() -> Bool {
        guard let localPeerID else { return false }
        return lobbyHostPeerID() == localPeerID
    }

    private func currentSessionID() -> UUID {
        manifest?.sessionID ?? LobbyConfig.sessionID
    }

    private func broadcastFullSync() async throws {
        guard role == .host else { return }
        guard let manifest else { return }
        guard let local = localPeerID else { throw MultiplayerTransportError.notConnected }

        let committed = committedBySeq.keys
            .sorted()
            .compactMap { committedBySeq[$0] }

        let payload = SyncResponsePayload(manifest: manifest, committed: committed)
        let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: local, payload: .syncResponse(payload))
        try await transport.broadcast(envelope)
    }

    private func commit(command: GameCommand, commandID: UUID, proposer: PeerID, manifest: SessionManifest) async throws {
        guard let local = localPeerID else {
            throw MultiplayerTransportError.notConnected
        }
        if let pause = matchPauseReason(for: manifest) {
            throw MultiplayerEngineError.matchPaused(pause)
        }
        let seq = lastCommittedSeq + 1
        let committed = CommittedCommand(seq: seq, commandID: commandID, command: command)
        committedBySeq[seq] = committed
        lastCommittedSeq = seq
        cachedAppliedCommandsHash = nil

        let payload = CommandCommittedPayload(seq: seq, commandID: commandID, command: command)
        let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: local, payload: .commandCommitted(payload))

        // The command is committed the moment it enters the authoritative log. A transient
        // broadcast failure must not surface as an error: the caller would send
        // `rejectCommand` for a command that is still in the log, and the ghost move would
        // reappear on the next sync. Peers that missed the broadcast recover via
        // heartbeat/gap-detection sync.
        do {
            try await transport.broadcast(envelope)
        } catch {
            // Best-effort: peers behind will gap-detect via heartbeats and request a sync.
        }
        await applyCommittedInOrder()
        await persistCurrentMatchState()
    }

    private func reject(_ commandID: UUID, to peer: PeerID, in manifest: SessionManifest, reason: String) async {
        let payload = RejectCommandPayload(commandID: commandID, reason: reason)
        if let local = localPeerID {
            let envelope = MultiplayerEnvelope(sessionID: manifest.sessionID, sender: local, payload: .rejectCommand(payload))
            try? await transport.send(envelope, to: [peer])
        }
        eventContinuation?.yield(.rejected(commandID: commandID, reason: reason))
    }

    private func pauseReasonMessage(_ reason: MultiplayerPauseReason) -> String {
        switch reason {
        case .hostDisconnected:
            return "Match paused: host disconnected."
        case let .playerDisconnected(color):
            return "Match paused: waiting for \(color.rawValue.capitalized) to reconnect."
        case let .playerNetworkUnstable(color):
            return "Match paused: waiting for \(color.rawValue.capitalized)'s connection to stabilize."
        case .resyncing:
            return "Match paused: syncing…"
        }
    }

    private func markClientDisconnectedForMatchPause(_ clientID: ClientID) {
        // A transport-level disconnect is authoritative; mark the peer as stale so the host pauses immediately
        // instead of waiting for a heartbeat timeout.
        firstSeenAtByClientID[clientID] = Date.distantPast
        lastPongAtByClientID.removeValue(forKey: clientID)
        lastKnownAppliedSeqByClientID.removeValue(forKey: clientID)
        if var entry = lobby[clientID] {
            entry.isConnected = false
            lobby[clientID] = entry
        }
    }

    private func resetMatchState() async {
        role = .client
        manifest = nil
        pendingMatchSessionID = nil
        sync = .awaitingManifest
        lastCommittedSeq = 0
        lastAppliedSeq = 0
        committedBySeq.removeAll()
        didSendSyncToPeerIDs.removeAll()
        isResyncing = false
        cachedAppliedCommandsHash = nil
        matchEstablishedAt = nil
        hostReportedPauseSignal = nil
        lastSentPauseSignal = nil
        lastHostHeartbeatAt = nil
        lastHostReportedAppliedSeq = nil
        lastClientStatusByClientID.removeAll()
    }

    private func rememberEndedMatchSessionID(_ sessionID: UUID) {
        guard sessionID != LobbyConfig.sessionID else { return }
        endedMatchSessionIDs.removeAll(where: { $0 == sessionID })
        endedMatchSessionIDs.append(sessionID)
        if endedMatchSessionIDs.count > EndedSessionConfig.maxRemembered {
            endedMatchSessionIDs.removeFirst(endedMatchSessionIDs.count - EndedSessionConfig.maxRemembered)
        }
    }

    private func applyCommittedInOrder() async {
        while true {
            let expected = lastAppliedSeq + 1
            guard let next = committedBySeq[expected] else { return }
            lastAppliedSeq = next.seq
            lastKnownAppliedSeqByClientID[localClientID] = lastAppliedSeq
            cachedAppliedCommandsHash = nil
            let sessionID = manifest?.sessionID ?? pendingMatchSessionID ?? LobbyConfig.sessionID
            eventContinuation?.yield(.readyToApply(sessionID: sessionID, command: next))
        }
    }

    private func seedFromPersistenceIfAvailable(sessionID: UUID) async {
        guard let matchStore else { return }
        guard let persisted = await matchStore.load(sessionID: sessionID) else { return }

        // Best-effort merge: keep any newer in-memory entries, fill gaps from persistence.
        for entry in persisted.committed {
            if committedBySeq[entry.seq] == nil {
                committedBySeq[entry.seq] = entry
            }
        }

        let persistedMaxSeq = max(persisted.lastCommittedSeq, persisted.committed.map(\.seq).max() ?? 0)
        lastCommittedSeq = max(lastCommittedSeq, persistedMaxSeq)
        lastAppliedSeq = max(lastAppliedSeq, min(persisted.lastAppliedSeq, lastCommittedSeq))
        cachedAppliedCommandsHash = nil
    }

    private func persistCurrentMatchState() async {
        guard let matchStore else { return }
        guard let manifest else { return }

        let committed = committedBySeq.keys
            .sorted()
            .compactMap { committedBySeq[$0] }

        await matchStore.save(MultiplayerMatchPersistedState(
            manifest: manifest,
            committed: committed,
            lastAppliedSeq: lastAppliedSeq,
            lastCommittedSeq: lastCommittedSeq
        ))
    }

    private func appliedCommandsHash(for seq: Int) -> String? {
        guard seq > 0 else { return nil }
        if let cachedAppliedCommandsHash, cachedAppliedCommandsHash.seq == seq { return cachedAppliedCommandsHash.hex }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        var applied: [CommittedCommand] = []
        applied.reserveCapacity(seq)
        for index in 1...seq {
            guard let command = committedBySeq[index] else { continue }
            applied.append(command)
        }

        guard let data = try? encoder.encode(applied) else { return nil }
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        cachedAppliedCommandsHash = (seq: seq, hex: hex)
        return hex
    }

    private func startHeartbeatLoopIfNeeded() {
        heartbeatTask?.cancel()
        heartbeatTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(HeartbeatConfig.intervalSeconds * 1_000_000_000))
                await self.sendHeartbeatTick()
                // Emit a periodic snapshot so heartbeat-based pause detection can update UI even if
                // the transport doesn't deliver participant events promptly (SharePlay reality).
                self.emitSnapshot()
            }
        }
    }

    private func sendHeartbeatTick() async {
        guard let localPeerID else { return }

        // Only the current lobby host / match host sends heartbeats.
        let shouldSend: Bool = {
            if let manifest {
                return manifest.hostClientID == localClientID
            }
            return isLocalLobbyHost()
        }()
        guard shouldSend else { return }

        let pauseSignal = pauseSignalForHeartbeat()
        lastSentPauseSignal = pauseSignal

        let pausedClientID: ClientID?
        let pausedForNetworkUnstableClientID: ClientID?
        switch pauseSignal {
        case let .disconnected(clientID):
            pausedClientID = clientID
            pausedForNetworkUnstableClientID = nil
        case let .networkUnstable(clientID):
            pausedClientID = nil
            pausedForNetworkUnstableClientID = clientID
        case .none:
            pausedClientID = nil
            pausedForNetworkUnstableClientID = nil
        }

        let payload = PingPayload(
            clientID: localClientID,
            activeMatchSessionID: manifest?.sessionID,
            lastAppliedSeq: lastAppliedSeq,
            appliedCommandsHash: manifest == nil ? nil : appliedCommandsHash(for: lastAppliedSeq),
            pausedClientID: pausedClientID,
            pausedForNetworkUnstableClientID: pausedForNetworkUnstableClientID
        )
        let envelope = MultiplayerEnvelope(sessionID: currentSessionID(), sender: localPeerID, payload: .ping(payload))
        try? await transport.broadcast(envelope)
    }

    private func pauseClientIDForHeartbeat(now: Date = Date()) -> ClientID? {
        guard let manifest else { return nil }
        guard manifest.hostClientID == localClientID else { return nil }

        // If any seated client hasn't responded recently, pause the match.
        for player in manifest.players where player.clientID != localClientID {
            let firstSeenAt = firstSeenAtByClientID[player.clientID] ?? manifest.createdAt
            if now.timeIntervalSince(firstSeenAt) < HeartbeatConfig.timeoutSeconds {
                continue
            }

            guard let lastPong = lastPongAtByClientID[player.clientID] else { return player.clientID }
            if now.timeIntervalSince(lastPong) > HeartbeatConfig.timeoutSeconds { return player.clientID }
        }
        return nil
    }

    private func pauseSignalForHeartbeat(now: Date = Date()) -> HostPauseSignal? {
        guard let manifest else { return nil }
        guard manifest.hostClientID == localClientID else { return nil }

        if let disconnectedClientID = pauseClientIDForHeartbeat(now: now) {
            return .disconnected(disconnectedClientID)
        }
        if let unstableClientID = networkUnstableClientIDForMatchPause(manifest: manifest) {
            return .networkUnstable(unstableClientID)
        }
        return nil
    }

    private func handlePing(_ ping: PingPayload, from peer: PeerID, envelopeSessionID: UUID) async {
        guard peer != localPeerID else { return }

        firstSeenAtByClientID[ping.clientID] = firstSeenAtByClientID[ping.clientID] ?? Date()
        clientIDByPeerID[peer] = ping.clientID
        peerIDByClientID[ping.clientID] = peer
        lastKnownAppliedSeqByClientID[ping.clientID] = ping.lastAppliedSeq

        // Match lifecycle and heartbeat signals are only trusted from the match authority.
        // A manifest-less participant (fresh join, crash relaunch) elects itself lobby host
        // and broadcasts `ping(activeMatchSessionID: nil)` — that must never tear down an
        // active match or wipe its persisted restore record on other devices.
        let isFromMatchHost = manifest.map { $0.hostClientID == ping.clientID } ?? false

        if let manifest, isFromMatchHost, ping.activeMatchSessionID == nil {
            // The host is in the lobby but we still have a match; we likely missed `matchEnded` while disconnected.
            rememberEndedMatchSessionID(manifest.sessionID)
            await matchStore?.clear(sessionID: manifest.sessionID)
            await resetMatchState()
            clearLobbyReadyFlags()
        }

        if let manifest, isFromMatchHost, let active = ping.activeMatchSessionID, active != manifest.sessionID {
            // The host is running a different match session; switch over.
            rememberEndedMatchSessionID(manifest.sessionID)
            await matchStore?.clear(sessionID: manifest.sessionID)
            await resetMatchState()
            pendingMatchSessionID = active
            await requestSync(sessionID: active, fromSeq: 1, hostPeerHint: peer, force: true)
        }

        if let manifest, isFromMatchHost {
            lastHostHeartbeatAt = Date()
            lastHostReportedAppliedSeq = ping.lastAppliedSeq
            hostReportedPauseSignal = {
                if let clientID = ping.pausedClientID {
                    return .disconnected(clientID)
                }
                if let clientID = ping.pausedForNetworkUnstableClientID {
                    return .networkUnstable(clientID)
                }
                return nil
            }()

            if role == .client,
               !isResyncing,
               ping.activeMatchSessionID == Optional(manifest.sessionID),
               ping.lastAppliedSeq == lastAppliedSeq,
               let hostHash = ping.appliedCommandsHash,
               let localHash = appliedCommandsHash(for: lastAppliedSeq),
               hostHash != localHash
            {
                isResyncing = true
                eventContinuation?.yield(.needsFullResync(reason: "Match out of sync. Resyncing…"))
            }

            // If we are behind the host, request a sync.
            if role == .client, ping.lastAppliedSeq > lastAppliedSeq {
                await requestSync(fromSeq: lastAppliedSeq + 1)
            }
        }

        await sendPong(nonce: ping.nonce, to: peer, sessionID: envelopeSessionID)
        emitSnapshot()
    }

    private func clearLobbyReadyFlags() {
        for clientID in Array(lobby.keys) {
            guard var entry = lobby[clientID] else { continue }
            entry.isReady = false
            lobby[clientID] = entry
        }
    }

    private func handlePong(_ pong: PongPayload, from peer: PeerID) async {
        guard peer != localPeerID else { return }

        firstSeenAtByClientID[pong.clientID] = firstSeenAtByClientID[pong.clientID] ?? Date()
        clientIDByPeerID[peer] = pong.clientID
        peerIDByClientID[pong.clientID] = peer
        lastPongAtByClientID[pong.clientID] = Date()
        lastKnownAppliedSeqByClientID[pong.clientID] = pong.lastAppliedSeq

        // If this pong changes the pause state, immediately broadcast an updated heartbeat so clients resume
        // without waiting for the next periodic tick.
        if let manifest, manifest.hostClientID == localClientID {
            let pauseSignal = pauseSignalForHeartbeat()
            if pauseSignal != lastSentPauseSignal {
                await sendHeartbeatTick()
            }
        }
        emitSnapshot()
    }

    private func handleClientStatus(_ status: ClientStatusPayload, from peer: PeerID) async {
        guard peer != localPeerID else { return }

        firstSeenAtByClientID[status.clientID] = firstSeenAtByClientID[status.clientID] ?? Date()
        clientIDByPeerID[peer] = status.clientID
        peerIDByClientID[status.clientID] = peer

        if let existing = lastClientStatusByClientID[status.clientID], status.seq <= existing.seq {
            // Ignore stale/out-of-order delivery.
            return
        }

        lastClientStatusByClientID[status.clientID] = ObservedClientStatus(
            seq: status.seq,
            isStable: status.isStable,
            reason: status.reason,
            activeMatchSessionID: status.activeMatchSessionID,
            updatedAt: Date()
        )

        // If this status changes the host pause signal, immediately broadcast an updated heartbeat so
        // clients pause/resume without waiting for the next periodic tick.
        if let manifest, manifest.hostClientID == localClientID {
            let pauseSignal = pauseSignalForHeartbeat()
            if pauseSignal != lastSentPauseSignal {
                await sendHeartbeatTick()
            }
        }

        emitSnapshot()
    }

    private func sendPong(nonce: UUID, to peer: PeerID, sessionID: UUID) async {
        guard let localPeerID else { return }

        let payload = PongPayload(nonce: nonce, clientID: localClientID, lastAppliedSeq: lastAppliedSeq)
        let envelope = MultiplayerEnvelope(sessionID: sessionID, sender: localPeerID, payload: .pong(payload))

        if transport.capabilities.supportsTargetedSend {
            do {
                try await transport.send(envelope, to: [peer])
                return
            } catch {
                // Fall back to broadcast; SharePlay can temporarily fail targeted sends during reconnect churn.
                // Broadcasting the pong is safe (nonce-scoped) and helps the host resume quickly.
            }
        }

        try? await transport.broadcast(envelope)
    }

    private func requestSync(fromSeq: Int, force: Bool = false) async {
        guard role == .client else { return }
        guard let manifest else { return }
        guard fromSeq >= 1 else { return }

        let hostPeerHint = peerIDByClientID[manifest.hostClientID]
        await requestSync(sessionID: manifest.sessionID, fromSeq: fromSeq, hostPeerHint: hostPeerHint, force: force)
    }

    private func requestSync(sessionID: UUID, fromSeq: Int, hostPeerHint: PeerID?, force: Bool = false) async {
        guard role == .client else { return }
        guard let localPeerID else { return }
        guard fromSeq >= 1 else { return }

        let now = Date()
        if !force,
           lastSyncRequestSessionID == sessionID,
           lastSyncRequestFromSeq == fromSeq,
           let lastAt = lastSyncRequestAt
        {
            if now.timeIntervalSince(lastAt) < SyncRequestConfig.minRetryIntervalSeconds {
                return
            }
        }
        lastSyncRequestSessionID = sessionID
        lastSyncRequestFromSeq = fromSeq
        lastSyncRequestAt = now

        let payload = SyncRequestPayload(fromSeq: fromSeq)
        let envelope = MultiplayerEnvelope(sessionID: sessionID, sender: localPeerID, payload: .syncRequest(payload))

        if let hostPeer = hostPeerHint {
            do {
                try await transport.send(envelope, to: [hostPeer])
                return
            } catch {
                // fall back to broadcast
            }
        }
        try? await transport.broadcast(envelope)
    }

    private func emitSnapshot() {
        eventContinuation?.yield(.snapshot(buildSnapshot()))
    }

    private func buildSnapshot() -> MultiplayerSnapshot {
        let hostClient: ClientID? = {
            if let manifest { return manifest.hostClientID }
            guard let hostPeer = lobbyHostPeerID() else { return nil }
            if hostPeer == localPeerID { return localClientID }
            return clientIDByPeerID[hostPeer]
        }()

        let matchState: MultiplayerMatchState = {
            guard let manifest else { return .lobby }

            if let pause = matchPauseReason(for: manifest) {
                return .paused(reason: pause)
            }
    
            return .inMatchRunning
        }()

        let lobbySnapshot: MultiplayerLobbySnapshot? = {
            guard manifest == nil else { return nil }
            guard let host = hostClient else { return nil }
            let players = lobby.values.sorted(by: { $0.clientID.rawValue < $1.clientID.rawValue })
            return MultiplayerLobbySnapshot(hostClientID: host, players: players)
        }()

        return MultiplayerSnapshot(
            role: role,
            connection: connection,
            sync: sync,
            matchState: matchState,
            manifest: manifest,
            lobby: lobbySnapshot,
            peers: peers,
            localPeerID: localPeerID,
            localClientID: localClientID,
            hostClientID: hostClient,
            lastCommittedSeq: lastCommittedSeq,
            lastAppliedSeq: lastAppliedSeq
        )
    }

    private func isHostHeartbeatStale(for manifest: SessionManifest, now: Date = Date()) -> Bool {
        if manifest.hostClientID == localClientID { return false }
    
        // Avoid immediate pause right after match start or reconnect before the first heartbeat arrives.
        if let establishedAt = matchEstablishedAt, now.timeIntervalSince(establishedAt) < HeartbeatConfig.initialGraceSeconds {
            return false
        }
        if let connectedAt = connectionEstablishedAt, now.timeIntervalSince(connectedAt) < HeartbeatConfig.initialGraceSeconds {
            return false
        }

        guard let lastHostHeartbeatAt else { return true }
        return now.timeIntervalSince(lastHostHeartbeatAt) > HeartbeatConfig.timeoutSeconds
    }

    private func networkUnstableClientIDForMatchPause(manifest: SessionManifest) -> ClientID? {
        // Deterministic order: iterate the canonical player list from the manifest.
        for player in manifest.players {
            guard let status = lastClientStatusByClientID[player.clientID] else { continue }
            guard status.activeMatchSessionID == Optional(manifest.sessionID) else { continue }
            if !status.isStable { return player.clientID }
        }
        return nil
    }

    private func matchPauseReason(for manifest: SessionManifest, now: Date = Date()) -> MultiplayerPauseReason? {
        if isResyncing {
            return .resyncing
        }

        // Always pause locally if this device reports instability for the active match.
        //
        // Note: the match host derives its pause reason via `pauseSignalForHeartbeat()` so disconnects take precedence.
        if manifest.hostClientID != localClientID,
           let status = lastClientStatusByClientID[localClientID],
           status.activeMatchSessionID == Optional(manifest.sessionID),
           !status.isStable,
           let localColor = manifest.players.first(where: { $0.clientID == localClientID })?.playerColor
        {
            return .playerNetworkUnstable(localColor)
        }
    
        if manifest.hostClientID == localClientID {
            // Host pauses when a seated player becomes unresponsive or explicitly reports instability.
            if let pauseSignal = pauseSignalForHeartbeat(now: now) {
                switch pauseSignal {
                case let .disconnected(pausedClientID):
                    if pausedClientID == manifest.hostClientID { return .hostDisconnected }
                    if let color = manifest.players.first(where: { $0.clientID == pausedClientID })?.playerColor {
                        return .playerDisconnected(color)
                    }
                    return .hostDisconnected
                case let .networkUnstable(pausedClientID):
                    if let color = manifest.players.first(where: { $0.clientID == pausedClientID })?.playerColor {
                        return .playerNetworkUnstable(color)
                    }
                    return .hostDisconnected
                }
            }
            return nil
        }
    
        // Client pauses if the host heartbeat goes stale (silent disconnects).
        if isHostHeartbeatStale(for: manifest, now: now) {
            return .hostDisconnected
        }
    
        // Clients respect host-reported pause reason.
        if let pauseSignal = hostReportedPauseSignal {
            switch pauseSignal {
            case let .disconnected(pausedClientID):
                if pausedClientID == manifest.hostClientID { return .hostDisconnected }
                if let color = manifest.players.first(where: { $0.clientID == pausedClientID })?.playerColor {
                    return .playerDisconnected(color)
                }
                return .hostDisconnected
            case let .networkUnstable(pausedClientID):
                if let color = manifest.players.first(where: { $0.clientID == pausedClientID })?.playerColor {
                    return .playerNetworkUnstable(color)
                }
                return .hostDisconnected
            }
        }

        return nil
    }
}
