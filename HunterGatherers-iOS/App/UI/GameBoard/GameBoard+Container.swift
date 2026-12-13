import SwiftUI
import Relux
import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUIRelux

#if canImport(UIKit)
import UIKit
#endif

extension UI.GameBoard {
    @MainActor
    struct Container: Relux.UI.Container {
        @EnvironmentObject private var state: GameBoardState
        @EnvironmentObject private var multiplayerState: MultiplayerState
        @Environment(\.scenePhase) private var scenePhase

        private struct TurnStartSignature: Equatable {
            let sessionID: UUID
            let activePlayer: PlayerColor
        }

        private let placementValidator = PlacementValidator()
        @State private var lastSignaledTurnStart: TurnStartSignature?
        #if os(iOS)
        @State private var showPlayers = false
        #endif
#if os(macOS)
        // Shared with the app-level menu / ⌘⌥S toggle via the same AppStorage key.
        @AppStorage("macSidebarVisible") private var isSidebarVisible: Bool = true
#endif

        var body: some SwiftUI.View {
            boardAndHUD
            .onAppear {
                updateIdleTimer()
                if CampDeveloperTools.enabled && state.phase != .setup {
                    Task { await StdIOCaptureService.shared.startNewMatchCapture() }
                }
            }
            .onDisappear {
                restoreDefaultIdleTimer()
                if CampDeveloperTools.enabled { Task { await StdIOCaptureService.shared.stopCapture() } }
            }
            .onChange(of: state.phase) { oldPhase, newPhase in
                updateIdleTimer()
                if CampDeveloperTools.enabled, oldPhase == .setup, newPhase != .setup {
                    Task { await StdIOCaptureService.shared.startNewMatchCapture() }
                } else if CampDeveloperTools.enabled, oldPhase != .setup, newPhase == .setup {
                    Task { await StdIOCaptureService.shared.stopCapture() }
                }
                if newPhase == .meepleAction {
                    // Active local turn only:
                    // - Request the board camera to focus the active tile (handled by `BoardView`).
                    guard !state.isHotseatRestoreInProgress else { return }
                    guard isGameInputEnabled else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        state.focusCoordinate = state.meepleHighlights.tileCoordinate
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                updateIdleTimer()
            }
            .onChange(of: multiplayerState.snapshot.manifest?.sessionID) { _, sessionID in
                guard let sessionID else {
                    lastSignaledTurnStart = nil
                    return
                }

                // Reset on new session.
                if lastSignaledTurnStart?.sessionID != sessionID {
                    lastSignaledTurnStart = nil
                }
            }
            .onChange(of: state.keepScreenAwakeEnabled) { _, _ in
                updateIdleTimer()
            }
            .onChange(of: state.activePlayerIndex) { _, _ in
                signalLocalTurnIfNeeded()
            }
            .onChange(of: multiplayerState.snapshot.matchState) { _, _ in
                signalLocalTurnIfNeeded()
            }
        }

        @ViewBuilder
        private var boardAndHUD: some View {
            if state.isSetupPhase {
                UI.GameBoard.PlayerSetupContainer(state: state)
            } else {
                #if os(macOS)
                HStack(spacing: 0) {
                    if isSidebarVisible {
                        UI.GameBoard.HUDSidebar(
                            state: state, isInputEnabled: isGameInputEnabled,
                            shouldShowMeepleActions: isGameInputEnabled, multiplayerHUD: multiplayerHUDInfo,
                            onEndMatch: endMatch, onLeaveSession: leaveSession, onForceResync: forceResync,
                            onReturnMeeple: returnMeeple, onHide: { isSidebarVisible = false }
                        ).frame(width: 290)
                        Rectangle().fill(CampStyle.line).frame(width: 1)
                    }
                    boardView
                }.background(CampStyle.night)
                #else
                boardView.sheet(isPresented: $showPlayers) {
                    UI.GameBoard.GameSheetView(state: state, isInputEnabled: isGameInputEnabled,
                        shouldShowMeepleActions: isGameInputEnabled, multiplayerHUD: multiplayerHUDInfo,
                        onEndMatch: endMatch, onLeaveSession: leaveSession, onForceResync: forceResync,
                        onReturnMeeple: returnMeeple, onFoldSheet: { showPlayers = false })
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                }
                #endif
            }
        }

        private var boardView: some View {
            BoardView(
                state: state,
                artworkCatalog: artworkCatalog,
                isMultiplayerMatchActive: isMultiplayerMatchActive,
                isMultiplayerPaused: multiplayerHUDInfo?.pauseOverlay != nil,
                isInputEnabled: isGameInputEnabled,
                viewerPlayerColor: viewerPlayerColor,
                displayNameOverrides: multiplayerHUDInfo?.playerDisplayNames ?? state.setupPlayers.reduce(into: [:]) { names, clan in
                    if names[clan.color] == nil { names[clan.color] = clan.name }
                },
                onPlaceTile: placeTile,
                onRotatePlacedTile: rotatePlacedTile,
                onPlaceMeeple: placeMeeple,
                onPlaceHut: placeHut,
                onReturnMeeple: returnMeeple,
                onPassMeepleAction: passMeepleAction,
                onUndo: undo, onReturnToCamp: returnToCamp, onOpenPlayers: openPlayers
            )
        }

        private var artworkCatalog: TileDatabaseMode? {
            if let manifest = multiplayerState.snapshot.manifest {
                return TileDatabaseMode.allCases.first { $0.filename == manifest.tileDatabase.resourceName || ($0.filename + ".json") == manifest.tileDatabase.resourceName }
            }
            return state.matchArtworkCatalog
        }

        private var viewerPlayerColor: PlayerColor? {
            if isMultiplayerMatchActive { return multiplayerState.localPlayerColor }
            guard state.players.indices.contains(state.activePlayerIndex) else { return nil }
            return state.players[state.activePlayerIndex].id
        }

        private func openPlayers() {
            #if os(macOS)
            isSidebarVisible = true
            #else
            showPlayers = true
            #endif
        }

        private func returnToCamp() {
            guard !isMultiplayerMatchActive, !state.isHotseatRestoreInProgress else { return }
            #if os(iOS)
            showPlayers = false
            #endif
            Task { await actions { UI.GameBoard.Action.resetToSetup } }
        }

        private func signalLocalTurnIfNeeded() {
            guard let sessionID = multiplayerState.snapshot.manifest?.sessionID else {
                lastSignaledTurnStart = nil
                return
            }

            guard state.phase != .setup else { return }
            guard state.players.indices.contains(state.activePlayerIndex) else {
                lastSignaledTurnStart = nil
                return
            }

            let activePlayer = state.players[state.activePlayerIndex].id

            guard isGameInputEnabled else {
                // Clear signature so the next local-active turn can signal again.
                lastSignaledTurnStart = nil
                return
            }

            let signature = TurnStartSignature(sessionID: sessionID, activePlayer: activePlayer)
            guard signature != lastSignaledTurnStart else { return }
            lastSignaledTurnStart = signature

            let displayNames = multiplayerHUDInfo?.playerDisplayNames ?? [:]
            let notificationBody = state.lastMoveDescription.map { description in
                GameBoardLogic.moveSummary(description, displayNameOverrides: displayNames)
            }

            Task { @MainActor in
                await TurnFeedbackService.signalLocalTurnStart(
                    hapticsEnabled: state.turnHapticsEnabled,
                    soundEnabled: state.turnSoundsEnabled,
                    notificationsEnabled: state.turnBackgroundNotificationsEnabled,
                    notificationBody: notificationBody
                )
            }
        }

        private var isMultiplayerMatchActive: Bool {
            multiplayerState.snapshot.manifest != nil
        }

        private var multiplayerHUDInfo: MultiplayerHUDInfo? {
            guard let manifest = multiplayerState.snapshot.manifest else { return nil }

            // The manifest arrives over the network: duplicate seat colors in a malformed
            // payload must not crash the HUD (`uniqueKeysWithValues` traps on duplicates).
            let names = Dictionary(
                manifest.players.map { assignment in
                    (assignment.playerColor, assignment.displayName ?? assignment.playerColor.defaultName)
                },
                uniquingKeysWith: { first, _ in first }
            )

            let hostClientID = multiplayerState.snapshot.hostClientID
            let hostColor: PlayerColor? = {
                guard let hostClientID else { return nil }
                return manifest.players.first(where: { $0.clientID == hostClientID })?.playerColor
            }()

            let hostName: String? = {
                guard let hostClientID else { return nil }
                guard let assignment = manifest.players.first(where: { $0.clientID == hostClientID }) else { return nil }
                return assignment.displayName ?? assignment.playerColor.defaultName
            }()

            let isLocalHost: Bool = {
                multiplayerState.snapshot.hostClientID == multiplayerState.snapshot.localClientID
            }()

            let pauseOverlay: MultiplayerPauseOverlayInfo? = {
                let snapshot = multiplayerState.snapshot

                if case .connected = snapshot.connection {
                    if case let .paused(reason) = snapshot.matchState {
                        switch reason {
                        case .hostDisconnected:
                            let hostName = manifest.players.first(where: { $0.clientID == manifest.hostClientID })?.displayName
                                ?? "Host"
                            return MultiplayerPauseOverlayInfo(
                                title: "Host disconnected",
                                detail: "Match paused — waiting for \(hostName) to reconnect.",
                                isHostDisconnected: true
                            )
                        case let .playerDisconnected(color):
                            let name = manifest.players.first(where: { $0.playerColor == color })?.displayName
                                ?? color.rawValue.capitalized
                            return MultiplayerPauseOverlayInfo(
                                title: "Player disconnected",
                                detail: "Match paused — waiting for \(name) to reconnect.",
                                isHostDisconnected: false
                            )
                        case let .playerNetworkUnstable(color):
                            let name = manifest.players.first(where: { $0.playerColor == color })?.displayName
                                ?? color.rawValue.capitalized
                            return MultiplayerPauseOverlayInfo(
                                title: "Stabilizing connection…",
                                detail: "Match paused — waiting for \(name)'s connection to stabilize.",
                                isHostDisconnected: false
                            )
                        case .resyncing:
                            return MultiplayerPauseOverlayInfo(
                                title: "Syncing…",
                                detail: "Restoring match state…",
                                isHostDisconnected: false
                            )
                        }
                    }
                    return nil
                }

                // Local device is not connected (reconnect-in-progress UX).
                return MultiplayerPauseOverlayInfo(
                    title: "Connection lost",
                    detail: "Reconnecting…",
                    isHostDisconnected: false
                )
            }()

            return MultiplayerHUDInfo(
                hostPlayerColor: hostColor,
                hostDisplayName: hostName,
                isLocalHost: isLocalHost,
                localPlayerColor: multiplayerState.localPlayerColor,
                playerDisplayNames: names,
                pauseOverlay: pauseOverlay
            )
        }

        private var isGameInputEnabled: Bool {
            // Multiplayer hard rule: never “play in the void”.
            // Disable local input unless transport is connected, match is running, and it is the local player's turn.
            guard isMultiplayerMatchActive else { return true }
            guard case .connected = multiplayerState.snapshot.connection else { return false }
            guard multiplayerState.snapshot.matchState == .inMatchRunning else { return false }
            guard let localColor = multiplayerState.localPlayerColor else { return false }
            guard state.players.indices.contains(state.activePlayerIndex) else { return false }
            return state.players[state.activePlayerIndex].id == localColor
        }

        private func updateIdleTimer() {
#if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = state.keepScreenAwakeEnabled && state.phase != .setup
#endif
        }

        private func restoreDefaultIdleTimer() {
#if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = false
#endif
        }

        private func placeTile(_ request: TilePlacementRequest) {
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                guard let definition = state.currentTile else { return }
                if !state.boardSnapshot.isEmpty,
                   state.boardSnapshot.neighbors(of: request.coordinate).isEmpty {
                    await actions { GameAction.setPlacementMessage("Cannot place tile there.") }
                    return
                }
                let validation = placementValidator.validate(
                    definition: definition,
                    at: request.coordinate,
                    rotation: request.rotation,
                    on: state.boardSnapshot
                )
                guard validation.isValid else {
                    await actions { GameAction.setPlacementMessage("Cannot place tile there.") }
                    return
                }

                if isMultiplayerMatchActive {
                    let commandID = UUID()
                    // Optimistic UI: immediately show the placed tile locally (overlay only), but keep the
                    // underlying game loop authoritative. The optimistic state is cleared only when we observe
                    // `commandCommitted(commandID)` / `rejectCommand(commandID)` (or on pause/resync).
                    await actions {
                        UI.GameBoard.Action.setOptimisticPlacement(.init(
                            commandID: commandID,
                            tile: definition,
                            coordinate: request.coordinate,
                            rotation: request.rotation
                        ))
                        MultiplayerEffect.submit(commandID: commandID, command: .placeTile(coordinate: request.coordinate, rotation: request.rotation))
                    }
                } else {
                    let tileID = definition.id
                    let wasEmpty = state.boardSnapshot.tile(at: request.coordinate) == nil
                    await actions { GameEffect.placeTile(request) }
                    guard wasEmpty else { return }
                    guard state.boardSnapshot.tile(at: request.coordinate)?.definition.id == tileID else { return }
                    await EntryPoint.recordHotseatMove(.placeTile(coordinate: request.coordinate, rotation: request.rotation))
                }
            }
        }

        private func placeMeeple(_ request: MeeplePlacementRequest) {
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                let commit = TurnCommitRequest(
                    coordinate: request.coordinate,
                    rotation: committedRotation(at: request.coordinate),
                    pieceAction: .placeMeeple(
                        featureID: request.featureID,
                        pose: request.pose,
                        connectionID: request.connectionID
                    )
                )
                if isMultiplayerMatchActive {
                    let commandID = UUID()
                    await actions { MultiplayerEffect.submit(commandID: commandID, command: .commitTurn(commit)) }
                } else {
                    await actions { GameEffect.commitTurn(commit) }
                    await EntryPoint.recordHotseatMove(.commitTurn(commit))
                }
            }
        }

        private func placeHut(_ request: HutPlacementRequest) {
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                let commit = TurnCommitRequest(
                    coordinate: request.coordinate,
                    rotation: committedRotation(at: request.coordinate),
                    pieceAction: .placeHut(featureID: request.featureID, connectionID: request.connectionID)
                )
                if isMultiplayerMatchActive {
                    let commandID = UUID()
                    await actions { MultiplayerEffect.submit(commandID: commandID, command: .commitTurn(commit)) }
                } else {
                    await actions { GameEffect.commitTurn(commit) }
                    await EntryPoint.recordHotseatMove(.commitTurn(commit))
                }
            }
        }

        private func passMeepleAction() {
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                let coordinate = state.meepleHighlights.tileCoordinate
                let commit = TurnCommitRequest(
                    coordinate: coordinate,
                    rotation: committedRotation(at: coordinate),
                    pieceAction: .pass
                )
                if isMultiplayerMatchActive {
                    let commandID = UUID()
                    await actions { MultiplayerEffect.submit(commandID: commandID, command: .commitTurn(commit)) }
                } else {
                    await actions { GameEffect.commitTurn(commit) }
                    await EntryPoint.recordHotseatMove(.commitTurn(commit))
                }
            }
        }

        private func rotatePlacedTile(_ coordinate: Coordinate, _ rotation: Rotation) {
            guard isGameInputEnabled else { return }
            guard state.phase == .meepleAction else { return }
            Task { @MainActor in
                if isMultiplayerMatchActive {
                    guard state.pendingMeepleActionCommand == nil else { return }
                    let commandID = UUID()
                    await actions {
                        UI.GameBoard.Action.setPendingMeepleActionCommand(.init(
                            commandID: commandID,
                            kind: .rotate(coordinate: coordinate, rotation: rotation)
                        ))
                        MultiplayerEffect.submit(
                            commandID: commandID,
                            command: .rotateCommittedTile(coordinate: coordinate, rotation: rotation)
                        )
                    }
                } else {
                    await actions { GameEffect.rotateCommittedTile(.init(coordinate: coordinate, rotation: rotation)) }
                }
            }
        }

        private func committedRotation(at coordinate: Coordinate) -> Rotation {
            state.boardSnapshot.tile(at: coordinate)?.instance.rotation ?? state.draftRotation
        }

        private func returnMeeple(_ target: ShamanTarget) {
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                if isMultiplayerMatchActive {
                    let commandID = UUID()
                    await actions {
                        MultiplayerEffect.submit(commandID: commandID, command: .returnMeeple(
                            featureID: target.featureID,
                            occupantIndex: target.occupantIndex,
                            player: target.player,
                            piece: target.piece
                        ))
                    }
                } else {
                    await actions { GameEffect.returnMeeple(target) }
                    await EntryPoint.recordHotseatMove(.returnMeeple(
                        featureID: target.featureID,
                        occupantIndex: target.occupantIndex,
                        player: target.player,
                        piece: target.piece
                    ))
                }
            }
        }

        private func undo() {
            guard state.phase == .placement || state.phase == .meepleAction else { return }
            guard isGameInputEnabled else { return }
            Task { @MainActor in
                if isMultiplayerMatchActive {
                    guard state.pendingMeepleActionCommand == nil else { return }
                    guard state.phase == .meepleAction else { return }
                    let commandID = UUID()
                    let coordinate = state.meepleHighlights.tileCoordinate
                    await actions {
                        UI.GameBoard.Action.setPendingMeepleActionCommand(.init(
                            commandID: commandID,
                            kind: .undo(coordinate: coordinate)
                        ))
                        MultiplayerEffect.submit(commandID: commandID, command: .undoCommittedTilePlacement(coordinate: coordinate))
                    }
                    return
                }

                if state.phase == .meepleAction {
                    await actions { GameEffect.undoCommittedTilePlacement }
                    await EntryPoint.popLastHotseatMove()
                    return
                }
                await EntryPoint.undoLastHotseatMove()
            }
        }

        private func endMatch() {
            Task { @MainActor in
                await actions { MultiplayerEffect.endMatch }
            }
        }

        private func leaveSession() {
            Task { @MainActor in
                await actions { MultiplayerEffect.leaveSession }
            }
        }

        private func forceResync() {
            Task { @MainActor in
                await actions { MultiplayerEffect.forceResync }
            }
        }
    }
}
