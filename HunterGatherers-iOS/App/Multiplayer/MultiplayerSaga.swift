import Foundation
import Relux
import MultiplayerCore
import MultiplayerAPI
import HunterGatherersCore
import HunterGatherersGameLoop
#if canImport(UIKit)
import UIKit
#endif

/// Relux saga bridging `MultiplayerEngine` events into the game loop.
///
/// Responsibilities:
/// - starts the multiplayer engine (SharePlay listener) when the app requests it
/// - updates `MultiplayerState` with `MultiplayerSnapshot` values for UI
/// - routes committed multiplayer commands into `GameLoopSaga` by dispatching `GameEffect`s
/// - coordinates recovery flows (full resync) when the engine reports a desync
public actor MultiplayerSaga: Relux.Saga {
    private enum ActiveEngine {
        case sharePlay
        case relay(roomCode: String)
    }

    private enum NetworkStabilityConfig {
        static let stabilizationDebounceSeconds: TimeInterval = 2.0
    }

    private var engine: MultiplayerEngine
    /// Builds a fresh SharePlay engine after Online mode has stopped. A fresh transport is needed
    /// because a stopped GroupActivities session listener cannot replay its prior connection event.
    private let makeSharePlayEngine: (@Sendable () -> MultiplayerEngine)?
    /// Builds a relay-backed engine for a room code, for "Play Online". Optional so existing
    /// SharePlay-only construction (and tests) need not provide it.
    private let makeRelayEngine: (@Sendable (String) throws -> MultiplayerEngine)?
    private let lobbyIdentityStore: LobbyIdentityStore
    private let matchStore: any MultiplayerMatchPersisting
    private let networkMonitor: (any NetworkConnectionMonitoring)?
    private let stabilizationDebounceSeconds: TimeInterval

    private var engineTask: Task<Void, Never>?
    private var networkMonitorTask: Task<Void, Never>?
    private var networkStabilizationTask: Task<Void, Never>?
    private var _injectedDispatcher: Relux.Dispatcher?

    private var didStartGameSessionID: UUID?
    private var didRestorePersistedSessionID: UUID?
    private var bufferedCommittedCommands: [(sessionID: UUID, command: CommittedCommand)] = []
    private var didSendInitialLobbyUpdate: Bool = false
    private var lastSnapshot: MultiplayerSnapshot?

    private var lastNetworkStatus: NetworkConnectionStatus?
    private var isNetworkStable: Bool = true
    private var lastReportedNetworkStabilitySessionID: UUID?
    private var activeEngine: ActiveEngine = .sharePlay

    init(
        engine: MultiplayerEngine,
        lobbyIdentityStore: LobbyIdentityStore,
        matchStore: any MultiplayerMatchPersisting,
        networkMonitor: (any NetworkConnectionMonitoring)? = nil,
        stabilizationDebounceSeconds: TimeInterval = NetworkStabilityConfig.stabilizationDebounceSeconds,
        makeSharePlayEngine: (@Sendable () -> MultiplayerEngine)? = nil,
        makeRelayEngine: (@Sendable (String) throws -> MultiplayerEngine)? = nil
    ) {
        self.engine = engine
        self.makeSharePlayEngine = makeSharePlayEngine
        self.makeRelayEngine = makeRelayEngine
        self.lobbyIdentityStore = lobbyIdentityStore
        self.matchStore = matchStore
        self.networkMonitor = networkMonitor
        self.stabilizationDebounceSeconds = stabilizationDebounceSeconds
    }

    /// Injects an isolated dispatcher for testing.
    public func injectDispatcher(_ dispatcher: Relux.Dispatcher) {
        self._injectedDispatcher = dispatcher
    }

    /// The dispatcher used to emit Relux actions/effects.
    ///
    /// In production this is `Relux.shared.dispatcher`. Tests can inject a local dispatcher.
    public var dispatcher: Relux.Dispatcher {
        get async {
            if let d = _injectedDispatcher { return d }
            return await Relux.shared.dispatcher
        }
    }

    /// Handles multiplayer-related effects.
    ///
    /// The UI layer dispatches `MultiplayerEffect` values, and this saga performs the required side effects.
    public func apply(_ effect: any Relux.Effect) async {
        guard let effect = effect as? MultiplayerEffect else { return }

        switch effect {
        case .startSharePlayListening:
            await startSharePlayListening()
        case let .startRelaySession(room):
            await startRelaySession(room: room)
        case let .localNetworkStabilityChanged(isStable, reason):
            await handleLocalNetworkStabilityChanged(isStable: isStable, reason: reason)
        case .stop:
            await stopCurrentEngine()
        case .leaveSession:
            await leaveSession()
        case .endMatch:
            await endMatch()
        case let .submit(commandID, command):
            await submit(commandID: commandID, command: command)
        case .forceResync:
            await forceResync()
        case let .updateLobby(displayName, preferredColor, isReady):
            await updateLobby(displayName: displayName, preferredColor: preferredColor, isReady: isReady)
        case let .hostMultiplayerMatch(sessionID):
            await hostMultiplayerMatch(sessionID: sessionID)
        }
    }

    /// Starts (or joins) a server-relay session for a room code: stops any current engine, swaps the
    /// engine onto the relay transport, and enters the shared lobby/match flow.
    private func startRelaySession(room: String) async {
        guard let makeRelayEngine else {
            await dispatcher.actions { MultiplayerAction.setLastError("Online play is unavailable in this build.") }
            return
        }
        let normalizedRoom = OnlineRoomCode.normalize(room)
        guard !normalizedRoom.isEmpty else {
            await dispatcher.actions { MultiplayerAction.setLastError("Enter a room code to play online.") }
            return
        }
        let relayEngine: MultiplayerEngine
        do {
            relayEngine = try makeRelayEngine(normalizedRoom)
        } catch {
            await reportError(error.localizedDescription)
            return
        }

        await stopCurrentEngine()
        engine = relayEngine
        activeEngine = .relay(roomCode: normalizedRoom)
        let initialSnapshot = await relayEngine.currentSnapshot()
        let dispatcher = await self.dispatcher
        await dispatcher.actions {
            MultiplayerAction.setActiveTransport(.online(roomCode: normalizedRoom))
            MultiplayerAction.setSnapshot(initialSnapshot)
        }
        await startListening(failureContext: "online session")
    }

    private func startSharePlayListening() async {
        if case .relay = activeEngine {
            guard let makeSharePlayEngine else {
                await reportError("SharePlay is unavailable until the app restarts.")
                return
            }
            let sharePlayEngine = makeSharePlayEngine()
            await stopCurrentEngine()
            engine = sharePlayEngine
            activeEngine = .sharePlay
            let initialSnapshot = await sharePlayEngine.currentSnapshot()
            let dispatcher = await self.dispatcher
            await dispatcher.actions {
                MultiplayerAction.setActiveTransport(.sharePlay)
                MultiplayerAction.setSnapshot(initialSnapshot)
            }
        }
        await startListening(failureContext: "SharePlay listener")
    }

    private func startListening(failureContext: String) async {
        guard engineTask == nil else { return }

        let observedEngine = engine
        let events = await observedEngine.events
        let dispatcher = await self.dispatcher
        guard engine === observedEngine, engineTask == nil else { return }
        let observation = Task {
            for await event in events {
                guard !Task.isCancelled else { break }
                switch event {
                case let .snapshot(snapshot):
                    let previous = lastSnapshot
                    lastSnapshot = snapshot
                    await dispatcher.actions { MultiplayerAction.setSnapshot(snapshot) }
                    await self.maybeClearOptimisticPlacementOnPauseTransition(previous: previous, current: snapshot)
                    await self.maybeSyncNetworkStabilityForMatchStart(previous: previous, current: snapshot)
                    await self.maybeHandleLostMatch(from: snapshot)
                    await self.maybeReportDisconnect(from: snapshot)
                    await self.maybeSendDefaultLobbyUpdate(from: snapshot)
                    await self.maybeStartGame(from: snapshot)
                case let .rejected(commandID, reason):
                    // Clear any optimistic UI tied to the rejected command so the local client never “sticks”
                    // in a pending state after reconnect.
                    await dispatcher.actions {
                        MultiplayerAction.setLastError(reason)
                        UI.GameBoard.Action.clearOptimisticPlacement(commandID: commandID)
                        UI.GameBoard.Action.clearPendingMeepleActionCommand(commandID: commandID)
                    }
                case let .needsFullResync(reason):
                    await self.handleNeedsFullResync(reason: reason)
                case let .readyToApply(sessionID, command):
                    await self.handleCommittedCommand(sessionID: sessionID, committed: command)
                case let .matchEnded(payload):
                    await self.handleMatchEnded(payload)
                }
            }
        }

        engineTask = observation
        do {
            try await observedEngine.startClient()
        } catch {
            guard engineTask == observation else { return }
            observation.cancel()
            await observedEngine.stop()
            let stopped = await observedEngine.currentSnapshot()
            guard engineTask == observation else { return }
            engineTask = nil
            lastSnapshot = stopped
            await dispatcher.actions {
                MultiplayerAction.setSnapshot(stopped)
                MultiplayerAction.setLastError("Failed to start \(failureContext): \(error)")
            }
            return
        }
        guard engineTask == observation else { return }
        startNetworkMonitoring(using: dispatcher)
    }

    private func maybeHandleLostMatch(from snapshot: MultiplayerSnapshot) async {
        guard didStartGameSessionID != nil else { return }
        guard snapshot.manifest == nil else { return }

        didStartGameSessionID = nil
        didRestorePersistedSessionID = nil
        bufferedCommittedCommands.removeAll()

        let dispatcher = await self.dispatcher
        await dispatcher.actions { UI.GameBoard.Action.resetToSetup }

        if case let .disconnected(reason) = snapshot.connection, let reason {
            await dispatcher.actions { MultiplayerAction.setLastError(reason.message) }
        }
    }

    private func maybeReportDisconnect(from snapshot: MultiplayerSnapshot) async {
        guard case let .disconnected(reason) = snapshot.connection, let reason else { return }
        let dispatcher = await self.dispatcher
        await dispatcher.actions { MultiplayerAction.setLastError(reason.message) }
    }

    private func handleNeedsFullResync(reason: String) async {
        let snapshot = await engine.currentSnapshot()
        guard let manifest = snapshot.manifest else { return }

        do {
            let builder = MultiplayerGameSetupBuilder()
            let setup = try await builder.makeSetup(from: manifest, localClientID: snapshot.localClientID)

            let dispatcher = await self.dispatcher
            await dispatcher.actions {
                MultiplayerAction.setLastError(reason)
                // Any local-only optimistic UI must be cleared before restarting the match state.
                UI.GameBoard.Action.clearOptimisticPlacementAll
                UI.GameBoard.Action.clearPendingMeepleActionCommandAll
                GameEffect.startGame(setup)
            }
            didStartGameSessionID = manifest.sessionID
            didRestorePersistedSessionID = nil
            bufferedCommittedCommands.removeAll()

            // Desync recovery must NOT replay the locally persisted prefix — it was written
            // from the diverged log and is the very data under suspicion. Rebuild the game loop
            // purely from the host's authoritative log, which `beginFullResyncFromStart`
            // re-requests from seq 1 (it also clears the tainted persisted record).
            await engine.beginFullResyncFromStart()
        } catch {
            await reportError("Failed to resync match: \(error.localizedDescription)")
        }
    }

    private func stopCurrentEngine(clearError: Bool = true) async {
        engineTask?.cancel()
        engineTask = nil
        networkMonitorTask?.cancel()
        networkMonitorTask = nil
        networkStabilizationTask?.cancel()
        networkStabilizationTask = nil
        lastReportedNetworkStabilitySessionID = nil
        await engine.stop()
        didStartGameSessionID = nil
        didRestorePersistedSessionID = nil
        bufferedCommittedCommands.removeAll()
        didSendInitialLobbyUpdate = false
        lastSnapshot = nil

        if clearError {
            let dispatcher = await self.dispatcher
            await dispatcher.actions { MultiplayerAction.setLastError(nil) }
        }
    }

    private func handleLocalNetworkStabilityChanged(isStable: Bool, reason: String?) async {
        let dispatcher = await self.dispatcher

        if !isStable {
            await dispatcher.actions {
                UI.GameBoard.Action.clearOptimisticPlacementAll
                UI.GameBoard.Action.clearPendingMeepleActionCommandAll
            }
        }

        await engine.setLocalNetworkStability(isStable: isStable, reason: reason)

        // Update state immediately (engine also emits snapshots via its event stream).
        let snapshot = await engine.currentSnapshot()
        await dispatcher.actions { MultiplayerAction.setSnapshot(snapshot) }
    }

    private func startNetworkMonitoring(using dispatcher: Relux.Dispatcher) {
        guard networkMonitorTask == nil else { return }
        guard let networkMonitor else { return }

        networkMonitorTask = Task { [weak self] in
            guard let self else { return }
            for await status in await networkMonitor.statusUpdates() {
                guard !Task.isCancelled else { break }
                await self.handleNetworkStatusUpdate(status, dispatcher: dispatcher)
            }
        }
    }

    private func handleNetworkStatusUpdate(_ status: NetworkConnectionStatus, dispatcher: Relux.Dispatcher) async {
        let previousStatus = lastNetworkStatus
        guard status != previousStatus else { return }
        lastNetworkStatus = status

        // Baseline: record first status and only pause if we're already unstable.
        if previousStatus == nil {
            isNetworkStable = status.isConnected
            if isMatchActive, !isNetworkStable {
                await dispatcher.actions {
                    MultiplayerEffect.localNetworkStabilityChanged(isStable: false, reason: "Connection lost.")
                }
            }
            return
        }

        // Any network change is treated as a transient instability.
        if isNetworkStable {
            isNetworkStable = false
            if isMatchActive {
                let reason = status.isConnected ? "Connection changed." : "Connection lost."
                await dispatcher.actions {
                    MultiplayerEffect.localNetworkStabilityChanged(isStable: false, reason: reason)
                }
            }
        }

        networkStabilizationTask?.cancel()
        networkStabilizationTask = nil

        guard status.isConnected else { return }

        networkStabilizationTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.stabilizationDebounceSeconds * 1_000_000_000))
            await self.finishNetworkStabilization(expected: status, dispatcher: dispatcher)
        }
    }

    private func finishNetworkStabilization(expected: NetworkConnectionStatus, dispatcher: Relux.Dispatcher) async {
        guard lastNetworkStatus == expected else { return }
        guard expected.isConnected else { return }
        guard !isNetworkStable else { return }

        isNetworkStable = true
        if isMatchActive {
            await dispatcher.actions {
                MultiplayerEffect.localNetworkStabilityChanged(isStable: true, reason: nil)
            }
        }
    }

    private var isMatchActive: Bool {
        lastSnapshot?.manifest != nil
    }

    private func maybeSyncNetworkStabilityForMatchStart(previous: MultiplayerSnapshot?, current: MultiplayerSnapshot) async {
        guard let manifest = current.manifest else {
            lastReportedNetworkStabilitySessionID = nil
            return
        }

        guard lastReportedNetworkStabilitySessionID != manifest.sessionID else { return }
        lastReportedNetworkStabilitySessionID = manifest.sessionID

        let stable = isNetworkStable
        let dispatcher = await self.dispatcher
        await dispatcher.actions {
            MultiplayerEffect.localNetworkStabilityChanged(isStable: stable, reason: stable ? nil : "Connection unstable.")
        }
    }

    private func maybeClearOptimisticPlacementOnPauseTransition(previous: MultiplayerSnapshot?, current: MultiplayerSnapshot) async {
        guard let previous else { return }

        let didEnterPausedState: Bool = {
            if case .inMatchRunning = previous.matchState, case .paused = current.matchState { return true }
            return false
        }()

        let didLoseConnection: Bool = {
            if case .connected = previous.connection, case .disconnected = current.connection { return true }
            return false
        }()

        guard didEnterPausedState || didLoseConnection else { return }

        let dispatcher = await self.dispatcher
        await dispatcher.actions {
            UI.GameBoard.Action.clearOptimisticPlacementAll
            UI.GameBoard.Action.clearPendingMeepleActionCommandAll
        }
    }

    private func leaveSession() async {
        if case .relay = activeEngine {
            let dispatcher = await self.dispatcher
            await dispatcher.actions { UI.GameBoard.Action.resetToSetup }
            await startSharePlayListening()
            return
        }

        let snapshot = await engine.currentSnapshot()
        if case .connected = snapshot.connection, snapshot.hostClientID == snapshot.localClientID {
            // SharePlay is transport-scoped; if the elected host leaves, end the session for everyone to avoid
            // stranding other peers in an unhosted session.
            do {
                try await engine.endTransportSessionForAll()
            } catch {
                await engine.leaveSession()
            }
        } else {
            await engine.leaveSession()
        }
        didStartGameSessionID = nil
        bufferedCommittedCommands.removeAll()
        didSendInitialLobbyUpdate = false

        let dispatcher = await self.dispatcher
        await dispatcher.actions { UI.GameBoard.Action.resetToSetup }
        await dispatcher.actions { MultiplayerAction.setLastError(nil) }
    }

    private func endMatch() async {
        let snapshot = await engine.currentSnapshot()
        if snapshot.manifest != nil, snapshot.hostClientID == snapshot.localClientID {
            do {
                try await engine.endMatch()
            } catch {
                await reportError("Failed to end match: \(error.localizedDescription)")
            }
        } else {
            await leaveSession()
        }
    }

    private func submit(commandID: UUID, command: GameCommand) async {
        do {
            try await engine.submit(command, commandID: commandID)
        } catch {
            let dispatcher = await self.dispatcher
            await dispatcher.actions {
                MultiplayerAction.setLastError("Failed to send command: \(error)")
                // If the submit failed locally (notConnected / paused / etc.), clear optimism immediately.
                UI.GameBoard.Action.clearOptimisticPlacement(commandID: commandID)
                UI.GameBoard.Action.clearPendingMeepleActionCommand(commandID: commandID)
            }
        }
    }

    private func forceResync() async {
        let snapshot = await engine.currentSnapshot()
        guard let manifest = snapshot.manifest else { return }

        // Host: also rebuild local match state from the committed log, not just push a snapshot to peers.
        if snapshot.role == .host {
            do {
                try await engine.pushFullSyncToPeers()
            } catch {
                // Best-effort: still rebuild locally even if we can't reach peers right now.
                await reportError("Failed to send sync snapshot: \(error)")
            }

            do {
                let builder = MultiplayerGameSetupBuilder()
                let setup = try await builder.makeSetup(from: manifest, localClientID: snapshot.localClientID)

                let dispatcher = await self.dispatcher
                await dispatcher.actions {
                    MultiplayerAction.setLastError("Manual resync requested.")
                    UI.GameBoard.Action.clearOptimisticPlacementAll
                    UI.GameBoard.Action.clearPendingMeepleActionCommandAll
                    GameEffect.startGame(setup)
                }
                didStartGameSessionID = manifest.sessionID
                bufferedCommittedCommands.removeAll()

                await engine.replayCommittedCommandsFromStart()
            } catch {
                await reportError("Failed to resync match: \(error.localizedDescription)")
            }
            return
        }

        await handleNeedsFullResync(reason: "Manual resync requested.")
    }

    private func updateLobby(displayName: String, preferredColor: PlayerColor?, isReady: Bool) async {
        do {
            try await engine.updateLobby(displayName: displayName, preferredColor: preferredColor, isReady: isReady)
            await lobbyIdentityStore.saveDisplayNameIfMeaningful(displayName)
            await lobbyIdentityStore.savePreferredColorIfPresent(preferredColor)
            didSendInitialLobbyUpdate = true
        } catch {
            await reportError("Failed to update lobby: \(error)")
        }
    }

    private func hostMultiplayerMatch(sessionID: UUID) async {
        let snapshot = await engine.currentSnapshot()

        guard case let .connected(_, peers) = snapshot.connection else {
            await reportError("SharePlay session is not connected yet.")
            return
        }

        let builder = MultiplayerGameSetupBuilder()
        let resourceName = builder.currentTileDatabaseResourceName()

        guard let lobby = snapshot.lobby else {
            await reportError("Lobby is not ready yet.")
            return
        }

        let orderedLobbyPlayers = lobby.players.sorted(by: { $0.clientID.rawValue < $1.clientID.rawValue })
        let expectedLobbyCount = 1 + peers.count
        let connectedLobbyPlayers = orderedLobbyPlayers.filter(\.isConnected)
        guard connectedLobbyPlayers.count == expectedLobbyCount else {
            await reportError("Waiting for all participants to join the lobby.")
            return
        }

        guard lobby.hostClientID == snapshot.localClientID else {
            await reportError("Only the lobby host can start the match.")
            return
        }

        guard connectedLobbyPlayers.allSatisfy(\.isReady) else {
            await reportError("All players must be Ready before starting.")
            return
        }

        let assignments: [PlayerAssignment] = connectedLobbyPlayers.compactMap { player in
            guard let color = player.preferredColor else { return nil }
            return PlayerAssignment(clientID: player.clientID, playerColor: color, displayName: player.displayName)
        }

        guard assignments.count == connectedLobbyPlayers.count else {
            await reportError("All players must pick a color before starting.")
            return
        }

        let colors = assignments.map(\.playerColor)
        guard Set(colors).count == colors.count else {
            await reportError("Each player must pick a unique color before starting.")
            return
        }

        do {
            let manifest = try await builder.makeManifest(
                sessionID: sessionID,
                hostClientID: snapshot.localClientID,
                assignments: assignments,
                tileDatabaseResourceName: resourceName
            )

            try await engine.becomeHost(manifest: manifest)
            let dispatcher = await self.dispatcher
            let updatedSnapshot = await engine.currentSnapshot()
            await dispatcher.actions { MultiplayerAction.setSnapshot(updatedSnapshot) }

            // Start local engine from the same manifest.
            let setup = try await builder.makeSetup(from: manifest, localClientID: snapshot.localClientID)
            await dispatcher.actions { GameEffect.startGame(setup) }
            didStartGameSessionID = manifest.sessionID

            await flushBufferedCommands()
        } catch {
            await reportError("Failed to start match: \(error.localizedDescription)")
        }
    }

    private func maybeStartGame(from snapshot: MultiplayerSnapshot) async {
        guard let manifest = snapshot.manifest else { return }
        guard snapshot.role != .host else { return }
        guard didStartGameSessionID != manifest.sessionID else { return }

        do {
            let builder = MultiplayerGameSetupBuilder()
            let setup = try await builder.makeSetup(from: manifest, localClientID: snapshot.localClientID)
            let dispatcher = await self.dispatcher
            await dispatcher.actions { GameEffect.startGame(setup) }
            didStartGameSessionID = manifest.sessionID
            didRestorePersistedSessionID = nil
            await restorePersistedMatchIfAvailable(sessionID: manifest.sessionID)
            await flushBufferedCommands()
        } catch MultiplayerGameSetupBuilder.BuilderError.localPeerNotInManifest {
            // We joined the SharePlay call after this match started and hold no seat. v1 does
            // not support spectating, so leave the match and return to setup with a reason,
            // instead of dead-ending on a board that never accepts input (and re-erroring on
            // every subsequent snapshot).
            await leaveSession()
            let dispatcher = await self.dispatcher
            await dispatcher.actions {
                MultiplayerAction.setLastError("You joined after this match started. Spectating isn't supported yet.")
            }
        } catch {
            await reportError("Failed to start multiplayer game: \(error.localizedDescription)")
        }
    }

    private func maybeSendDefaultLobbyUpdate(from snapshot: MultiplayerSnapshot) async {
        guard snapshot.manifest == nil else { return }
        guard !didSendInitialLobbyUpdate else { return }
        guard case .connected = snapshot.connection else { return }

        let name: String
        if let stored = await lobbyIdentityStore.loadDisplayName(), !stored.isEmpty {
            name = stored
        } else {
            #if canImport(UIKit)
            name = await MainActor.run { UIDevice.current.name }
            #else
            name = "Player"
            #endif
        }

        let preferredColor = await lobbyIdentityStore.loadPreferredColor()

        do {
            try await engine.updateLobby(displayName: name, preferredColor: preferredColor, isReady: false)
            didSendInitialLobbyUpdate = true
        } catch {
            // Retry on next snapshot.
        }
    }

    private func handleCommittedCommand(sessionID: UUID, committed: CommittedCommand) async {
        // If the local engine hasn’t started yet, buffer committed commands to apply after startGame.
        guard let startedSessionID = didStartGameSessionID else {
            bufferedCommittedCommands.append((sessionID: sessionID, command: committed))
            return
        }

        guard sessionID == startedSessionID else {
            bufferedCommittedCommands.append((sessionID: sessionID, command: committed))
            return
        }

        // Ignore stale buffered commands from previous sessions.
        let current = await engine.currentSnapshot()
        guard current.manifest?.sessionID == startedSessionID else {
            bufferedCommittedCommands.append((sessionID: sessionID, command: committed))
            return
        }

        await apply(commandID: committed.commandID, command: committed.command)
    }

    private func handleMatchEnded(_ payload: MatchEndedPayload) async {
        didStartGameSessionID = nil
        didRestorePersistedSessionID = nil
        bufferedCommittedCommands.removeAll()

        let dispatcher = await self.dispatcher
        await dispatcher.actions { UI.GameBoard.Action.resetToSetup }
        await dispatcher.actions { MultiplayerAction.setLastError(payload.message) }
    }

    private func flushBufferedCommands() async {
        guard let expectedSessionID = didStartGameSessionID else { return }
        guard !bufferedCommittedCommands.isEmpty else { return }

        let buffered = bufferedCommittedCommands
            .filter { $0.sessionID == expectedSessionID }
            .sorted(by: { $0.command.seq < $1.command.seq })
        bufferedCommittedCommands.removeAll(where: { $0.sessionID == expectedSessionID })
        for entry in buffered {
            await apply(commandID: entry.command.commandID, command: entry.command.command)
        }
    }

    private func restorePersistedMatchIfAvailable(sessionID: UUID) async {
        guard didRestorePersistedSessionID != sessionID else { return }
        guard let persisted = await matchStore.load(sessionID: sessionID) else { return }
        didRestorePersistedSessionID = sessionID

        let maxSeq = max(0, min(persisted.lastAppliedSeq, persisted.lastCommittedSeq))
        let committed = persisted.committed
            .filter { $0.seq <= maxSeq }
            .sorted(by: { $0.seq < $1.seq })

        guard !committed.isEmpty else { return }
        for entry in committed {
            await apply(commandID: entry.commandID, command: entry.command)
        }
    }

    private func apply(commandID: UUID, command: GameCommand) async {
        let effect: GameEffect
        switch command {
        case let .commitTurn(request):
            effect = .commitTurn(request)
        case let .placeTile(coordinate, rotation):
            effect = .placeTile(.init(coordinate: coordinate, rotation: rotation))
        case let .rotateCommittedTile(coordinate, rotation):
            effect = .rotateCommittedTile(.init(coordinate: coordinate, rotation: rotation))
        case .undoCommittedTilePlacement(_):
            effect = .undoCommittedTilePlacement
        case let .placeMeeple(featureID, pose, coordinate, connectionID):
            effect = .placeMeeple(.init(featureID: featureID, pose: pose, coordinate: coordinate, connectionID: connectionID))
        case let .placeHut(featureID, coordinate, connectionID):
            effect = .placeHut(.init(featureID: featureID, coordinate: coordinate, connectionID: connectionID))
        case .passMeepleAction:
            effect = .passMeepleAction
        case let .returnMeeple(featureID, occupantIndex, player, piece):
            effect = .returnMeeple(.init(featureID: featureID, occupantIndex: occupantIndex, player: player, piece: piece))
        }

        let dispatcher = await self.dispatcher
        await dispatcher.actions {
            effect
            // Only clear the optimistic placement for this move when we observe the authoritative commit
            // (or an explicit rejection). This keeps the UI unambiguous after reconnect.
            UI.GameBoard.Action.clearOptimisticPlacement(commandID: commandID)
        }
    }

    private func reportError(_ message: String) async {
        let dispatcher = await self.dispatcher
        await dispatcher.actions { MultiplayerAction.setLastError(message) }
    }
}
