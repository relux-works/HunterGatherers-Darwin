import Foundation
import SwiftUI
import HunterGatherersCore
import HunterGatherersGameLoop
import ActionLog

extension UI.GameBoard {
    struct BoardView: View {
        /// Local-only overlay for a tile that has been dropped but is not yet present in the authoritative
        /// `state.tiles` collection (e.g. multiplayer command commit / state rebuild in-flight).
        ///
        /// This prevents a brief “tile disappears” gap after the user releases the drag.
        private struct PendingTilePlacementOverlay {
            let tile: TileDefinition
            let coordinate: Coordinate
            let rotation: Rotation
        }

        /// Snapshot of the camera immediately before zooming in to a newly placed tile.
        ///
        /// Restored after the move completes so the next player (or the same player) returns to the
        /// “observe the board” camera state.
        private struct ZoomReturnState: Equatable {
            let zoom: CGFloat
            let offset: CGSize
        }

        private struct CameraAnimation: Equatable {
            var startTime: CFTimeInterval
            let duration: CFTimeInterval
            let fromZoom: CGFloat
            let toZoom: CGFloat
            let fromOffset: CGSize
            let toOffset: CGSize
        }

        private struct ExportAlert: Identifiable {
            let id = UUID()
            let message: String
        }

        private struct CurrentTilePreviewFramePreferenceKey: PreferenceKey {
            static var defaultValue: CGRect { .zero }

            static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
                value = nextValue()
            }
        }

        private struct HighlightCycleSignature: Equatable {
            var latestMoveGroupID: Int
            var lastMoveHighlightMode: UI.GameBoard.LastMoveHighlightMode
            var hideMyLastMoveHighlights: Bool
            var acknowledgedMoveGroupIDByViewer: [PlayerColor: Int]
            var viewerPlayerColor: PlayerColor?
        }

	        private struct OpponentFollowCancellationSignature: Equatable {
	            var isInputEnabled: Bool
	            var autoZoomEnabled: Bool
	        }

		        private struct BoardLayerStack: View {
		            let boardCanvas: AnyView
		            let lastMovesHighlightsOverlay: AnyView
		            let gestureLayer: AnyView
		            let displayLinkLayer: AnyView
		            let optimisticPlacementOverlayView: AnyView
		            let dragGhostOverlayView: AnyView
                    let temporaryIllegalRotationOverlayView: AnyView
		            let stagedPlacementControlsOverlay: AnyView
		            let shamanSelectionMenusOverlay: AnyView
		            let meepleActionMenusOverlay: AnyView
		            let meepleActionTileControlsOverlay: AnyView
		            let meepleZoomHintBanner: AnyView
		            let shamanZoomHintBanner: AnyView
	            let debugPanelOverlayView: AnyView
	            let actionLogOverlayView: AnyView
	            let topControls: AnyView
	            let topBanners: AnyView
	            let currentTilePreviewOverlayView: AnyView
	            let placementMessageBanner: AnyView
	            let finalScoringBanner: AnyView

	            var body: some View {
	                ZStack(alignment: .topLeading) {
	                    Color.appSystemBackground

	                    boardCanvas

	                    lastMovesHighlightsOverlay

	                    gestureLayer

	                    displayLinkLayer

		                    optimisticPlacementOverlayView

		                    dragGhostOverlayView

		                    temporaryIllegalRotationOverlayView
		                    
		                    stagedPlacementControlsOverlay

		                    shamanSelectionMenusOverlay

		                    meepleActionMenusOverlay

		                    meepleActionTileControlsOverlay

		                    meepleZoomHintBanner

	                    shamanZoomHintBanner

	                    debugPanelOverlayView

	                    actionLogOverlayView

	                    topControls

	                    topBanners
	                        .padding(.top, 110)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

	                    currentTilePreviewOverlayView

	                    placementMessageBanner
	                        .padding(.bottom, 120)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

	                    finalScoringBanner
	                        .padding(.top)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	                }
	            }
	        }

        private struct DebugPanelView: View {
            @ObservedObject var state: GameBoardState
            let turnNotificationsToggleBinding: Binding<Bool>
            let turnNotificationsAuthorization: TurnFeedbackService.NotificationAuthorization
            let isTurnNotificationsAuthorizationRequestInFlight: Bool
            let onOpenTurnNotificationsSettings: () -> Void

            var body: some View {
                VStack(alignment: .leading, spacing: 12) {
                    DisclosureGroup("Diagnostics") {
                        VStack(alignment: .leading, spacing: 2) {
                        Text("Phase: \(state.phase.label)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Current tile: \(state.currentTile?.id ?? "–")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    }

                    Picker("Landscape", selection: $state.renderMode) {
                        ForEach(RenderMode.allCases) { mode in
                            Text(LocalizedStringKey(mode.displayName)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("Tile Art", selection: $state.tileSkin) {
                        ForEach(TileSkin.allCases) { skin in
                            Text(LocalizedStringKey(skin.displayName)).tag(skin)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(state.renderMode != .assets)

                    Picker("Tile Set", selection: $state.databaseMode) {
                        ForEach(TileDatabaseMode.allCases) { mode in
                            Text(LocalizedStringKey(mode.displayName)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("Overlay", selection: $state.featureOverlayMode) {
                        ForEach(UI.GameBoard.GameBoardState.FeatureOverlayMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Toggle("Friendly feature indicators", isOn: $state.showFriendlyFeatureIndicators)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    Toggle("Hide my highlights", isOn: $state.hideMyLastMoveHighlights)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    Toggle("Auto-zoom on placement", isOn: $state.autoZoomEnabled)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Double-tap-drag zoom direction", selection: $state.doubleTapDragZoomDirection) {
                            ForEach(UI.GameBoard.DoubleTapDragZoomDirection.allCases) { direction in
                                Text(direction.displayLabel).tag(direction)
                            }
                        }
                        .pickerStyle(.menu)
                        .font(.caption)
                    }

                    Picker("Controls Priority", selection: $state.tileControlsEdgePriority) {
                        ForEach(GameBoardLogic.TileControlsEdgePriority.allCases, id: \.self) { priority in
                            Text(priority.displayLabel).tag(priority)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(.caption)

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Keep screen awake", isOn: $state.keepScreenAwakeEnabled)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .tint(.blue)

                        Text("Prevents dimming/auto-lock during a match.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Toggle("Turn haptics", isOn: $state.turnHapticsEnabled)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    Toggle("Turn sounds", isOn: $state.turnSoundsEnabled)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Turn notifications", isOn: turnNotificationsToggleBinding)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .tint(.blue)
                            .disabled(isTurnNotificationsAuthorizationRequestInFlight || turnNotificationsAuthorization == .denied)

                        Text("Get notified when it’s your turn while the app is in the background.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if turnNotificationsAuthorization == .denied {
                            HStack(spacing: 8) {
                                Text("Disabled in Settings.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                Button("Open Settings", action: onOpenTurnNotificationsSettings)
                                    .font(.caption2)
                            }
                        }
                    }

                    Toggle("Connection Indicators", isOn: $state.showConnectionIndicators)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)

                    Toggle("Legacy: replicate occupants across feature", isOn: $state.replicateOccupantsAcrossFeature)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .tint(.blue)
                }
                .padding(12)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }

		        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.displayScale) private var displayScale
		        @Environment(\.scenePhase) private var scenePhase
	        @ObservedObject var state: GameBoardState
	        let isMultiplayerMatchActive: Bool
        let isMultiplayerPaused: Bool
	        let isInputEnabled: Bool
	        let viewerPlayerColor: PlayerColor?
	        let displayNameOverrides: [PlayerColor: String]
        let onPlaceTile: (TilePlacementRequest) -> Void
        let onRotatePlacedTile: (Coordinate, Rotation) -> Void
	        let onPlaceMeeple: (MeeplePlacementRequest) -> Void
	        let onPlaceHut: (HutPlacementRequest) -> Void
	        let onReturnMeeple: (ShamanTarget) -> Void
	        let onPassMeepleAction: () -> Void
	        let onUndo: () -> Void
	        @State private var boardOffset: CGSize = .zero
        @State private var zoom: CGFloat = GameBoardCameraHUDLogic.defaultZoom
        @State private var boardSize: CGSize = .zero
        @State private var boardFrame: CGRect = .zero
        @State private var currentTilePreviewFrame: CGRect = .zero
        @State private var dragCoordinate: Coordinate?
        @State private var placementIsValid: Bool = false
        @State private var isDebugMenuVisible: Bool = false
        @State private var isLogVisible: Bool = false
        @State private var shareSheetItem: ShareableURL?
        @State private var exportAlert: ExportAlert?
        @State private var turnNotificationsAuthorization: TurnFeedbackService.NotificationAuthorization = .notDetermined
        @State private var isTurnNotificationsAuthorizationRequestInFlight: Bool = false
        @State private var singleModeCycleStart: Date = .now
        @State private var didAcknowledgeDuringDrag: Bool = false
        @State private var moveSummaryText: String?
        @State private var moveSummaryDismissTask: Task<Void, Never>?
        @State private var huntingTrapSummary: HuntingTrapSummary?
        @State private var huntingTrapDismissTask: Task<Void, Never>?
        @State private var stagedDraftQuarterTurns: Int = 0
        @State private var stagedCommittedQuarterTurns: Int = 0
        @State private var stagedCommittedCoordinate: Coordinate?
        @State private var temporaryIllegalCommittedRotation: Rotation?
        @GestureState private var isDraggingTile: Bool = false
        /// Active camera animation driven by `CADisplayLink` (`DisplayLinkView`).
        @State private var cameraAnimation: CameraAnimation?
        /// Camera to restore once the turn advances back to the “observe the board” phases.
        @State private var zoomReturnState: ZoomReturnState?
        /// Snapshot of the camera immediately before following an opponent move.
        @State private var opponentFollowReturnState: ZoomReturnState?
        @State private var opponentFollowTask: Task<Void, Never>?
        @State private var lastFollowedMoveGroupID: Int = 0
        /// Set when the turn advances while a camera animation is still running.
        ///
        /// Without this, the game can briefly enter `.draft` during a zoom-in animation and immediately
        /// advance again to `.placement` before the animation completes. The return camera would never
        /// be restored and the in-hand preview stays hidden (`zoomReturnState != nil`).
        @State private var isCameraReturnQueued: Bool = false
        /// Local overlay used to keep the dropped tile visible until the authoritative state commits it.
        @State private var placementOverlay: PendingTilePlacementOverlay?
        /// The tile ID that should be hidden in the in-hand preview while a placement is committing.
        ///
        /// Prevents the brief “tile appears both on the board and in-hand preview” flash immediately after drop.
        @State private var suppressedPreviewTileID: String?

        private let minZoom: CGFloat = 0.25
        private let maxZoom: CGFloat = 4.0
        private let minZoomForMeepleMenus: CGFloat = 0.5
        private let zoomHUDStepFactor: CGFloat = 1.25

        private let tileSize: CGFloat = GameBoardLogic.baseTileSize
        private let validator = PlacementValidator()
        private let singleModeCycleInterval: TimeInterval = 1.2
        private let cameraAnimationDuration: TimeInterval = 0.35
        
        private var highlightCycleSignature: HighlightCycleSignature {
            HighlightCycleSignature(
                latestMoveGroupID: state.lastMovesHighlights.latestMoveGroupID,
                lastMoveHighlightMode: state.lastMoveHighlightMode,
                hideMyLastMoveHighlights: state.hideMyLastMoveHighlights,
                acknowledgedMoveGroupIDByViewer: state.acknowledgedMoveGroupIDByViewer,
                viewerPlayerColor: viewerPlayerColor
            )
        }

        private var opponentFollowCancellationSignature: OpponentFollowCancellationSignature {
            OpponentFollowCancellationSignature(
                isInputEnabled: isInputEnabled,
                autoZoomEnabled: state.autoZoomEnabled
            )
        }

        private var isMeepleRotationTemporarilyIllegal: Bool {
            state.phase == .meepleAction && temporaryIllegalCommittedRotation != nil
        }

        /// True while the local committed-tile preview rotation has advanced but authoritative board state
        /// has not caught up yet.
        ///
        /// This can happen for a short window after tapping rotate in multiplayer because local staging is
        /// immediate, while pending-command state and authoritative snapshots are asynchronous.
        private var isCommittedRotationAwaitingAuthoritativeSync: Bool {
            let coordinate = state.meepleHighlights.tileCoordinate
            let stagedRotation = (stagedCommittedCoordinate == coordinate) ? stagedCommittedRotation : nil
            return GameBoardLogic.isCommittedRotationAwaitingAuthoritativeSync(
                isMeeplePhase: state.phase == .meepleAction,
                committed: state.boardSnapshot.tile(at: coordinate)?.instance.rotation,
                staged: stagedRotation,
                temporaryIllegal: temporaryIllegalCommittedRotation
            )
        }

        private var activeCommittedRotation: Rotation? {
            guard state.phase == .meepleAction else { return nil }
            let coordinate = state.meepleHighlights.tileCoordinate
            return state.boardSnapshot.tile(at: coordinate)?.instance.rotation
        }

	        var body: some View {
	            GeometryReader { proxy in
	                boardContent(proxy: proxy)
	            }
	        }

	        private func boardContent(proxy: GeometryProxy) -> AnyView {
		            let stack = BoardLayerStack(
		                boardCanvas: AnyView(boardCanvas),
		                lastMovesHighlightsOverlay: AnyView(lastMovesHighlightsOverlay),
		                gestureLayer: AnyView(gestureLayer),
		                displayLinkLayer: AnyView(displayLinkLayer),
		                optimisticPlacementOverlayView: AnyView(optimisticPlacementOverlayView),
		                dragGhostOverlayView: AnyView(dragGhostOverlayView),
                        temporaryIllegalRotationOverlayView: AnyView(temporaryIllegalRotationOverlayView(boardSize: proxy.size)),
		                stagedPlacementControlsOverlay: AnyView(EmptyView()),
		                shamanSelectionMenusOverlay: AnyView(shamanSelectionMenusOverlay(boardSize: proxy.size)),
		                meepleActionMenusOverlay: AnyView(meepleActionMenusOverlay(boardSize: proxy.size)),
		                meepleActionTileControlsOverlay: AnyView(meepleActionTileControlsOverlay(boardSize: proxy.size)),
		                meepleZoomHintBanner: AnyView(meepleZoomHintBanner),
		                shamanZoomHintBanner: AnyView(shamanZoomHintBanner),
	                debugPanelOverlayView: AnyView(debugPanelOverlayView),
	                actionLogOverlayView: AnyView(actionLogOverlayView),
	                topControls: AnyView(topControls),
	                topBanners: AnyView(topBanners),
	                currentTilePreviewOverlayView: AnyView(currentTilePreviewOverlayView),
	                placementMessageBanner: AnyView(placementMessageBanner),
	                finalScoringBanner: AnyView(finalScoringBanner)
	            )

		            var view: AnyView = AnyView(stack)

			            view = AnyView(view.onAppear {
			                boardSize = proxy.size
			                boardFrame = proxy.frame(in: .global)
			                setStagedDraftRotation(state.draftRotation, resetContinuity: true)
			                if let rotation = activeCommittedRotation {
			                    setStagedCommittedRotation(rotation, at: state.meepleHighlights.tileCoordinate, resetContinuity: true)
			                }
			                refreshTurnNotificationsAuthorization()
			            })

	            view = AnyView(view.onDisappear {
	                moveSummaryDismissTask?.cancel()
	                moveSummaryDismissTask = nil
	                huntingTrapDismissTask?.cancel()
	                huntingTrapDismissTask = nil
	            })

	            view = AnyView(view.onChange(of: isDebugMenuVisible) { _, isVisible in
	                guard isVisible else { return }
	                refreshTurnNotificationsAuthorization()
	            })

	            view = AnyView(view.onChange(of: scenePhase) { _, newPhase in
	                guard newPhase == .active else { return }
	                refreshTurnNotificationsAuthorization()
	            })

	            view = AnyView(view.onChange(of: proxy.size) { _, newSize in
	                boardSize = newSize
	                boardFrame = proxy.frame(in: .global)
	            })

	            view = AnyView(view.onChange(of: proxy.frame(in: .global)) { _, newFrame in
	                boardFrame = newFrame
	            })

			            view = AnyView(view.onChange(of: state.currentTile?.id) { _, _ in
			                resetDrag()
			                setStagedDraftRotation(state.draftRotation, resetContinuity: true)
			                        temporaryIllegalCommittedRotation = nil
			                updateSuppressedPreviewState()
			                if state.phase == .placement, state.currentTile != nil {
			                    placementOverlay = nil
			                    suppressedPreviewTileID = nil
			                }
			            })

				            view = AnyView(view.onChange(of: state.draftRotation) { _, newRotation in
				                setStagedDraftRotation(newRotation, resetContinuity: false)
				                updatePlacementValidityForStagedCoordinateIfNeeded()
				            })

				            view = AnyView(view.onChange(of: activeCommittedRotation) { _, newRotation in
				                guard let newRotation else { return }
				                setStagedCommittedRotation(newRotation, at: state.meepleHighlights.tileCoordinate, resetContinuity: false)
				            })

                        view = AnyView(view.onChange(of: state.pendingMeepleActionCommand?.commandID) { oldCommandID, newCommandID in
                            guard isMultiplayerMatchActive else { return }
                            guard oldCommandID != nil, newCommandID == nil else { return }
                            guard state.phase == .meepleAction else { return }
                            guard temporaryIllegalCommittedRotation == nil else { return }
                            let coordinate = state.meepleHighlights.tileCoordinate
                            guard let rotation = state.boardSnapshot.tile(at: coordinate)?.instance.rotation else { return }
                            setStagedCommittedRotation(rotation, at: coordinate, resetContinuity: true)
                        })

		            view = AnyView(view.onChange(of: highlightCycleSignature) { oldValue, newValue in
		                singleModeCycleStart = .now
		                if newValue.latestMoveGroupID != oldValue.latestMoveGroupID {
		                    maybeFollowOpponentMove(for: newValue.latestMoveGroupID)
	                }
	                if newValue.viewerPlayerColor != oldValue.viewerPlayerColor {
	                    didAcknowledgeDuringDrag = false
	                }
	            })

	            view = AnyView(view.onChange(of: opponentFollowCancellationSignature) { _, newValue in
	                if newValue.isInputEnabled || !newValue.autoZoomEnabled {
                        restoreOpponentFollowIfNeeded()
	                }
	            })

	            view = AnyView(view.onChange(of: state.databaseMode) { _, _ in
	                Task {
	                    await EntryPoint.restartGame()
	                }
	            })

	            view = AnyView(view.onChange(of: state.placementMessage) { _, newMessage in
	                guard newMessage != nil else { return }
	                clearPlacementOverlayAfterPlacementMessageIfNeeded()
	            })

	            view = AnyView(view.onChange(of: state.lastMoveDescription?.id) { _, _ in
	                guard !state.isHotseatRestoreInProgress else { return }
	                guard state.phase != .setup else { return }
	                guard let description = state.lastMoveDescription else { return }

	                moveSummaryDismissTask?.cancel()

	                let message = GameBoardLogic.moveSummary(description, displayNameOverrides: displayNameOverrides)
	                withAnimation(.easeInOut(duration: 0.2)) {
	                    moveSummaryText = message
	                }

	                let currentID = description.id
	                moveSummaryDismissTask = Task { [currentID] in
	                    try? await Task.sleep(nanoseconds: 3_000_000_000)
	                    guard !Task.isCancelled else { return }
	                    await MainActor.run {
	                        guard state.lastMoveDescription?.id == currentID else { return }
	                        withAnimation(.easeInOut(duration: 0.2)) {
	                            moveSummaryText = nil
	                        }
	                    }
	                }
	            })

	            view = AnyView(view.onChange(of: state.lastHuntingTrapSummary?.id) { _, _ in
	                guard !state.isHotseatRestoreInProgress else { return }
	                guard state.phase != .setup else { return }
	                guard let summary = state.lastHuntingTrapSummary else { return }

	                huntingTrapDismissTask?.cancel()

	                withAnimation(.easeInOut(duration: 0.2)) {
	                    huntingTrapSummary = summary
	                }

	                let currentID = summary.id
	                huntingTrapDismissTask = Task { [currentID] in
	                    try? await Task.sleep(nanoseconds: 4_000_000_000)
	                    guard !Task.isCancelled else { return }
	                    await MainActor.run {
	                        guard state.lastHuntingTrapSummary?.id == currentID else { return }
	                        withAnimation(.easeInOut(duration: 0.2)) {
	                            huntingTrapSummary = nil
	                        }
	                    }
	                }
	            })

	            view = AnyView(view.onChange(of: state.isHotseatRestoreInProgress) { _, inProgress in
	                guard inProgress else { return }
	                moveSummaryDismissTask?.cancel()
	                moveSummaryDismissTask = nil
	                huntingTrapDismissTask?.cancel()
	                huntingTrapDismissTask = nil
	                cancelOpponentFollow()
	                withAnimation(.easeInOut(duration: 0.2)) {
	                    moveSummaryText = nil
	                    huntingTrapSummary = nil
	                }
	            })

	            view = AnyView(view.onChange(of: state.tiles.count) { _, _ in
	                clearPlacementOverlayIfCommitted()
                updatePlacementValidityForStagedCoordinateIfNeeded()
	            })

		            view = AnyView(view.onChange(of: state.phase) { _, newPhase in
	                    if newPhase == .meepleAction {
	                        let coordinate = state.meepleHighlights.tileCoordinate
	                        if let rotation = state.boardSnapshot.tile(at: coordinate)?.instance.rotation {
	                            setStagedCommittedRotation(rotation, at: coordinate, resetContinuity: true)
	                        }
	                    } else {
	                        temporaryIllegalCommittedRotation = nil
	                        stagedCommittedCoordinate = nil
	                        stagedCommittedQuarterTurns = 0
	                    }
	                    restoreOpponentFollowAfterTurnIfNeeded(for: newPhase)
		                restoreCameraAfterTurnIfNeeded(for: newPhase)
		                restoreCameraAfterUndoIfNeeded(for: newPhase)
		            })

	                view = AnyView(view.onChange(of: state.meepleHighlights.tileCoordinate) { _, _ in
	                    temporaryIllegalCommittedRotation = nil
	                    guard state.phase == .meepleAction else { return }
	                    let coordinate = state.meepleHighlights.tileCoordinate
	                    if let rotation = state.boardSnapshot.tile(at: coordinate)?.instance.rotation {
	                        setStagedCommittedRotation(rotation, at: coordinate, resetContinuity: true)
	                    }
	                })

	            view = AnyView(view.onChange(of: state.focusCoordinate) { _, coordinate in
	                guard let coordinate else { return }
	                if state.autoZoomEnabled {
	                    // `focusCoordinate` is set by the container when meeple actions begin. We bake the
	                    // sheet-aware offset into the auto-zoom target so we land in the correct final position
	                    // (avoids a “late correction” animation at the end of zoom-in).
	                    focusMeepleAction(on: coordinate)
	                }
	                state.focusCoordinate = nil
	            })

	            view = AnyView(view.presentShareSheet(item: $shareSheetItem))

	            view = AnyView(view.alert(item: $exportAlert) { alert in
	                Alert(
	                    title: Text("Export Failed"),
	                    message: Text(alert.message),
	                    dismissButton: .default(Text("OK"))
	                )
	            })

	            return view
	        }

        private var boardCanvas: some View {
            Canvas { context, size in
                let camps = Set(state.players.compactMap(\.winterCamp))
                let origin = GameBoardLogic.boardOrigin(size: size, offset: boardOffset)
                let visibleBounds = GameBoardLogic.visibleCoordinateBounds(canvasSize: size,
                                                                          boardOffset: boardOffset,
                                                                          tileSize: tileSize,
                                                                          zoom: zoom,
                                                                          paddingTiles: 2)
                context.drawLayer { layer in
	                    for renderable in state.tiles {
	                        let coordinate = renderable.coordinate
	                        guard visibleBounds.contains(coordinate) else { continue }
	                        let tile = renderable.tile
                        // While the local temporary-illegal rotation preview overlay draws
                        // this tile, skip the base draw: in skeleton mode the semi-transparent
                        // fills would ghost-blend both rotations.
                        let isCoveredByTemporaryIllegalOverlay = state.phase == .meepleAction
                            && temporaryIllegalCommittedRotation != nil
                            && coordinate == state.meepleHighlights.tileCoordinate
                        if isCoveredByTemporaryIllegalOverlay { continue }
	                        let shouldRenderStagedCommittedRotation = state.phase == .meepleAction
	                            && temporaryIllegalCommittedRotation == nil
	                            && coordinate == state.meepleHighlights.tileCoordinate
	                            && stagedCommittedCoordinate == coordinate
	                        let tileForRendering: BoardTile
	                        let renderRotationAngle: Angle?
	                        if shouldRenderStagedCommittedRotation {
	                            tileForRendering = BoardTile(
	                                instance: TileInstance(
	                                    definitionID: tile.definition.id,
	                                    coordinate: coordinate,
	                                    rotation: stagedCommittedRotation
	                                ),
	                                definition: tile.definition
	                            )
	                            renderRotationAngle = stagedCommittedRotationRenderAngle
	                        } else {
	                            tileForRendering = tile
	                            renderRotationAngle = nil
	                        }
	                        let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
	                        draw(
	                            tile: tileForRendering,
	                            at: center,
	                            in: &layer,
	                            tileSize: tileSize * zoom,
	                            renderRotationAngle: renderRotationAngle,
	                            topology: state.topology
	                        )
	                        
	                        if camps.contains(coordinate) {
	                            let side = tileSize * zoom
	                            let outline = CGRect(x:center.x - side/2 + 2, y:center.y - side/2 + 2, width:max(1,side-4), height:max(1,side-4))
	                            layer.stroke(Path(roundedRect:outline,cornerRadius:3), with:.color(.orange), lineWidth:2)
	                        }
	                        var shouldDrawDebug: Bool
	                        switch state.featureOverlayMode {
	                        case .hidden: shouldDrawDebug = false
	                        case .alwaysVisible: shouldDrawDebug = true
                        case .activeTileOnly:
                            shouldDrawDebug = (state.phase == .meepleAction) &&
                            (coordinate == state.meepleHighlights.tileCoordinate)
                            if isMultiplayerMatchActive, !isInputEnabled {
                                // Active-tile overlays are only actionable for the active player. Keep
                                // "Always" as the explicit debug option for observers.
                                shouldDrawDebug = false
                            }
                        }

                        if isInputEnabled,
                           state.phase == .meepleAction,
                           coordinate == state.meepleHighlights.tileCoordinate {
                            // The active tile's feature IDs are rendered as SwiftUI menus.
                            shouldDrawDebug = false
                        }
	                        
	                        if shouldDrawDebug, let topologySnapshot {
	                            GameBoardDebugRenderer.renderDebugFeatureInfo(
	                                tile: tileForRendering,
	                                topology: topologySnapshot,
	                                connectionLookup: renderable.connectionLookup,
	                                coordinate: coordinate,
	                                tileSize: tileSize * zoom,
	                                origin: origin,
                                context: &layer,
                                showConnectionIndicators: state.showConnectionIndicators
                            )
                        }
                    }
                }
            }
            // Force Canvas to redraw when topology changes (meeple/hut placement, scoring cleanup).
            .id(state.topologyRevision)
            .coordinateSpace(name: "boardSpace")
        }

        private var gestureLayer: some View {
            BoardGestureView(
                zoom: $zoom,
                offset: $boardOffset,
                doubleTapDragZoomDirection: $state.doubleTapDragZoomDirection
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isCameraAnimating)
        }

        private var displayLinkLayer: some View {
            DisplayLinkView(isActive: isCameraAnimating) { timestamp in
                updateCameraAnimation(at: timestamp)
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }

        @ViewBuilder
        private var optimisticPlacementOverlayView: some View {
            if let pending = resolvedPlacementOverlay, let size = optionalBoardSize {
                optimisticOverlay(
                    tile: pending.tile,
                    coordinate: pending.coordinate,
                    rotation: pending.rotation,
                    canvasSize: size
                )
            }
        }

	        @ViewBuilder
	        private var dragGhostOverlayView: some View {
	            if let coordinate = dragCoordinate,
	               let tile = state.currentTile,
	               let size = optionalBoardSize {
	                ghostOverlay(tile: tile,
	                             coordinate: coordinate,
	                             canvasSize: size)
	            }
	        }

        @ViewBuilder
	        private func temporaryIllegalRotationOverlayView(boardSize: CGSize) -> some View {
	            if state.phase == .meepleAction,
	               let rotation = temporaryIllegalCommittedRotation,
	               let tile = state.boardSnapshot.tile(at: state.meepleHighlights.tileCoordinate) {
	                let renderRotationAngle: Angle? = {
	                    let coordinate = state.meepleHighlights.tileCoordinate
	                    guard stagedCommittedCoordinate == coordinate else { return nil }
	                    guard stagedCommittedRotation == rotation else { return nil }
	                    return stagedCommittedRotationRenderAngle
	                }()
	                optimisticOverlay(
	                    tile: tile.definition,
	                    coordinate: tile.instance.coordinate,
	                    rotation: rotation,
	                    renderRotationAngle: renderRotationAngle,
	                    canvasSize: boardSize
	                )
	            }
	        }

	        @ViewBuilder
	        private func stagedPlacementControlsOverlay(boardSize: CGSize) -> some View {
	            if state.phase == .placement,
	               isInputEnabled,
	               !isCameraAnimating,
	               !isDraggingTile,
	               let coordinate = dragCoordinate,
	               state.currentTile != nil {
	                StagedPlacementControlsOverlay(
	                    coordinate: coordinate,
	                    board: state.boardSnapshot,
                    edgePriority: state.tileControlsEdgePriority,
	                    zoom: zoom,
	                    boardOffset: boardOffset,
	                    boardSize: boardSize,
	                    tileSize: tileSize,
	                    isPlacementValid: placementIsValid,
	                    onRotateCounterClockwise: rotateCounterClockwise,
	                    onConfirm: confirmStagedPlacement,
	                    onRotateClockwise: rotateClockwise
	                )
	            }
	        }

        @ViewBuilder
	        private func meepleActionMenusOverlay(boardSize: CGSize) -> some View {
	            if state.phase == .meepleAction,
	               !isMeepleRotationTemporarilyIllegal,
                   !isCommittedRotationAwaitingAuthoritativeSync,
                   state.pendingMeepleActionCommand == nil,
	               !state.isShamanSelectionActive,
	               isInputEnabled,
	               !isCameraAnimating,
	               zoom >= minZoomForMeepleMenus,
	               !state.meepleHighlights.anchors.isEmpty,
	               let tile = state.boardSnapshot.tile(at: state.meepleHighlights.tileCoordinate) {
	                MeepleActionMenusOverlay(
	                    highlights: state.meepleHighlights,
	                    tile: tile,
	                    showFriendlyFeatureIndicators: state.showFriendlyFeatureIndicators,
	                    zoom: zoom,
	                    boardOffset: boardOffset,
                    boardSize: boardSize,
                    tileSize: tileSize,
                    inventory: state.meepleOptions?.inventory,
                    onPlaceMeeple: onPlaceMeeple,
                    onPlaceHut: onPlaceHut
                )
            }
	        }

        @ViewBuilder
	        private func meepleActionTileControlsOverlay(boardSize: CGSize) -> some View {
	            if state.phase == .meepleAction,
	               isInputEnabled,
	               !isCameraAnimating,
	               state.boardSnapshot.tile(at: state.meepleHighlights.tileCoordinate) != nil {
                    let isInteractionEnabled = (state.pendingMeepleActionCommand == nil) &&
                        !isCommittedRotationAwaitingAuthoritativeSync
	                MeepleActionTileControlsOverlay(
	                    coordinate: state.meepleHighlights.tileCoordinate,
	                    board: state.boardSnapshot,
                    edgePriority: state.tileControlsEdgePriority,
	                    zoom: zoom,
	                    boardOffset: boardOffset,
	                    boardSize: boardSize,
	                    tileSize: tileSize,
	                    showsUndo: true,
                        showsRotate: true,
                        isInteractionEnabled: isInteractionEnabled,
                    onUndo: onUndo,
                    onRotateCounterClockwise: rotateCommittedCounterClockwise,
                    onRotateClockwise: rotateCommittedClockwise,
                    isConfirmEnabled: !isMeepleRotationTemporarilyIllegal &&
                        !isCommittedRotationAwaitingAuthoritativeSync &&
                        isInteractionEnabled,
                    onConfirmTurn: confirmMeepleAction
	                )
	            }
	        }

        @ViewBuilder
	        private func shamanSelectionMenusOverlay(boardSize: CGSize) -> some View {
	            if state.phase == .meepleAction,
                   !isCommittedRotationAwaitingAuthoritativeSync,
                   state.pendingMeepleActionCommand == nil,
	               state.isShamanSelectionActive,
	               isInputEnabled,
	               !isCameraAnimating,
               zoom >= minZoomForMeepleMenus,
               let options = state.meepleOptions,
               !options.shamanTargets.isEmpty,
               let topologySnapshot {
                ShamanSelectionMenusOverlay(
                    targets: options.shamanTargets,
                    topology: topologySnapshot,
                    board: state.boardSnapshot,
                    zoom: zoom,
                    boardOffset: boardOffset,
                    boardSize: boardSize,
                    tileSize: tileSize
                ) { target in
                    acknowledgeLastMoves()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        state.isShamanSelectionActive = false
                    }
                    onReturnMeeple(target)
                }
	            }
	        }

	        private func confirmStagedPlacement() {
	            guard isInputEnabled else { return }
            guard state.phase == .placement else { return }
	            guard let coordinate = dragCoordinate else { return }
	            guard let tile = state.currentTile else { return }
            if !state.boardSnapshot.isEmpty,
               state.boardSnapshot.neighbors(of: coordinate).isEmpty {
                placementIsValid = false
                return
            }
            let validation = validator.validate(
                definition: tile,
                at: coordinate,
                rotation: draftRotation,
                on: state.boardSnapshot
            )
            guard validation.isValid else {
                placementIsValid = false
                return
            }
            placementIsValid = true

	            acknowledgeLastMoves()

	            // Commit-safe UI:
	            // - Keep the tile visible on the board until it is committed into `state.tiles`.
	            // - Suppress the in-hand preview for this tile ID to avoid a brief “tile in two places” flash.
	            placementOverlay = PendingTilePlacementOverlay(tile: tile, coordinate: coordinate, rotation: draftRotation)
	            suppressedPreviewTileID = tile.id
	            resetDrag()

	            onPlaceTile(.init(coordinate: coordinate, rotation: draftRotation))
	        }

	        private struct StagedPlacementControlsOverlay: View {
	            let coordinate: Coordinate
	            let board: BoardSnapshot
            let edgePriority: GameBoardLogic.TileControlsEdgePriority
	            let zoom: CGFloat
	            let boardOffset: CGSize
	            let boardSize: CGSize
	            let tileSize: CGFloat
	            let isPlacementValid: Bool
	            let onRotateCounterClockwise: () -> Void
	            let onConfirm: () -> Void
	            let onRotateClockwise: () -> Void

	            var body: some View {
	                let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
	                let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
	                let scaledTileSize = tileSize * zoom
	                let tileRect = CGRect(
	                    x: center.x - scaledTileSize / 2,
	                    y: center.y - scaledTileSize / 2,
	                    width: scaledTileSize,
	                    height: scaledTileSize
	                )

	                let edge = GameBoardLogic.tileControlsEdge(for: coordinate, board: board, priority: edgePriority)
	                let scale = max(0.5, min(3.0, zoom))
                    let spacingRatio = CGFloat(10.0 / 32.0)
                    let isVertical = edge == .east || edge == .west
                    let maxButtonSize = scaledTileSize / (3 + (2 * spacingRatio))
	                let buttonSize = min(32 * scale, maxButtonSize)
	                let spacing = min(10 * scale, buttonSize * spacingRatio)
	                let controlSize = CGSize(
                        width: isVertical ? buttonSize : ((buttonSize * 3) + (spacing * 2)),
                        height: isVertical ? ((buttonSize * 3) + (spacing * 2)) : buttonSize
	                )

	                let rawPoint = GameBoardLogic.edgeControlPoint(
                        for: edge,
                        tileRect: tileRect,
                        controlSize: controlSize,
                        gap: 6
                    )
	                let point = GameBoardLogic.clampedControlPointPreservingEdge(
	                    rawPoint,
                        edge: edge,
	                    controlSize: controlSize,
	                    boardSize: boardSize,
	                    reservedBottomFraction: UI.GameBoard.SheetDetent.peekFraction,
	                    padding: 10 * scale
	                )

	                return ZStack(alignment: .topLeading) {
                    Group {
                        if isVertical {
                            VStack(spacing: spacing) {
                                TileControlButton(
                                    systemImage: "rotate.left",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: true,
                                    tint: .white,
                                    onTap: onRotateCounterClockwise
                                )
                                TileControlButton(
                                    systemImage: "checkmark",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: isPlacementValid,
                                    tint: isPlacementValid ? .white : .white.opacity(0.4),
                                    fill: isPlacementValid ? Color.green.opacity(0.85) : Color.black.opacity(0.55),
                                    onTap: onConfirm
                                )
                                TileControlButton(
                                    systemImage: "rotate.right",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: true,
                                    tint: .white,
                                    onTap: onRotateClockwise
                                )
                            }
                        } else {
                            HStack(spacing: spacing) {
                                TileControlButton(
                                    systemImage: "rotate.left",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: true,
                                    tint: .white,
                                    onTap: onRotateCounterClockwise
                                )
                                TileControlButton(
                                    systemImage: "checkmark",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: isPlacementValid,
                                    tint: isPlacementValid ? .white : .white.opacity(0.4),
                                    fill: isPlacementValid ? Color.green.opacity(0.85) : Color.black.opacity(0.55),
                                    onTap: onConfirm
                                )
                                TileControlButton(
                                    systemImage: "rotate.right",
                                    size: buttonSize,
                                    scale: scale,
                                    isEnabled: true,
                                    tint: .white,
                                    onTap: onRotateClockwise
                                )
                            }
                        }
                    }
                    .position(point)
	                }
	                .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
	            }

	            private struct TileControlButton: View {
	                let systemImage: String
	                let size: CGFloat
	                let scale: CGFloat
	                let isEnabled: Bool
	                let tint: Color
	                var fill: Color = Color.black.opacity(0.7)
	                let onTap: () -> Void

	                var body: some View {
	                    Button(action: onTap) {
	                        Circle()
	                            .fill(fill)
	                            .frame(width: size, height: size)
	                            .overlay(
	                                Circle()
	                                    .stroke(Color.white.opacity(0.65), lineWidth: 2 * scale)
	                            )
	                            .overlay(
	                                Image(systemName: systemImage)
	                                    .font(.system(size: 12 * scale, weight: .bold))
	                                    .foregroundStyle(tint)
	                            )
	                            .contentShape(Circle())
	                    }
	                    .buttonStyle(.plain)
	                    .disabled(!isEnabled)
	                }
	            }
	        }

	        private struct MeepleActionTileControlsOverlay: View {
	            let coordinate: Coordinate
	            let board: BoardSnapshot
            let edgePriority: GameBoardLogic.TileControlsEdgePriority
	            let zoom: CGFloat
	            let boardOffset: CGSize
	            let boardSize: CGSize
	            let tileSize: CGFloat
	            let showsUndo: Bool
                let showsRotate: Bool
                let isInteractionEnabled: Bool
	            let onUndo: () -> Void
            let onRotateCounterClockwise: () -> Void
            let onRotateClockwise: () -> Void
            let isConfirmEnabled: Bool
	            let onConfirmTurn: () -> Void

	            var body: some View {
	                let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
	                let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
	                let scaledTileSize = tileSize * zoom
	                let tileRect = CGRect(
	                    x: center.x - scaledTileSize / 2,
	                    y: center.y - scaledTileSize / 2,
	                    width: scaledTileSize,
	                    height: scaledTileSize
	                )

	                let edge = GameBoardLogic.tileControlsEdge(for: coordinate, board: board, priority: edgePriority)
	                let scale = max(0.5, min(3.0, zoom))
                    let spacingRatio = CGFloat(10.0 / 28.0)
                    let isVertical = edge == .east || edge == .west
                    let canRotate = showsRotate
                    let itemCount = (showsUndo ? 1 : 0) + (canRotate ? 2 : 0) + 1
                    let maxBadgeSize: CGFloat = {
                        let denominator = CGFloat(itemCount) + (CGFloat(max(0, itemCount - 1)) * spacingRatio)
                        return scaledTileSize / max(1, denominator)
                    }()
	                let badgeSize = min(28 * scale, maxBadgeSize)
	                let spacing = min(10 * scale, badgeSize * spacingRatio)
	                let controlSize = CGSize(
                        width: isVertical
                            ? badgeSize
                            : (CGFloat(itemCount) * badgeSize) + (CGFloat(max(0, itemCount - 1)) * spacing),
                        height: isVertical ? (CGFloat(itemCount) * badgeSize) + (CGFloat(max(0, itemCount - 1)) * spacing) : badgeSize
	                )

	                let rawPoint = GameBoardLogic.edgeControlPoint(
                        for: edge,
                        tileRect: tileRect,
                        controlSize: controlSize,
                        gap: 6
                    )
	                let point = GameBoardLogic.clampedControlPointPreservingEdge(
	                    rawPoint,
                        edge: edge,
	                    controlSize: controlSize,
	                    boardSize: boardSize,
	                    reservedBottomFraction: UI.GameBoard.SheetDetent.peekFraction,
	                    padding: 10 * scale
	                )

	                return ZStack(alignment: .topLeading) {
                    Group {
                        if isVertical {
                            VStack(spacing: spacing) {
                                if showsUndo {
                                    Menu {
                                        Button("Undo Placement", role: .destructive, action: onUndo)
                                    } label: {
                                        UndoTurnBadge(size: badgeSize, scale: scale)
                                    }
                                    .menuStyle(.button)
                                    .buttonStyle(.plain)
                                    .disabled(!isInteractionEnabled)
                                }

                                if canRotate {
                                    Button(action: onRotateCounterClockwise) {
                                        RotateBadge(systemImage: "rotate.left", size: badgeSize, scale: scale)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!isInteractionEnabled)

                                    Button(action: onRotateClockwise) {
                                        RotateBadge(systemImage: "rotate.right", size: badgeSize, scale: scale)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!isInteractionEnabled)
                                }

                                Menu {
                                    Button("Confirm Turn", action: onConfirmTurn)
                                } label: {
                                    ConfirmTurnCircleBadge(size: badgeSize, scale: scale, isEnabled: isConfirmEnabled)
                                }
                                .menuStyle(.button)
                                .buttonStyle(.plain)
                                .disabled(!isConfirmEnabled)
                            }
                        } else {
	                        HStack(spacing: spacing) {
	                            if showsUndo {
                                    Menu {
                                        Button("Undo Placement", role: .destructive, action: onUndo)
                                    } label: {
		                                    UndoTurnBadge(size: badgeSize, scale: scale)
	                                }
                                    .menuStyle(.button)
		                                .buttonStyle(.plain)
		                                .disabled(!isInteractionEnabled)
	                            }

                            if canRotate {
                                Button(action: onRotateCounterClockwise) {
                                    RotateBadge(systemImage: "rotate.left", size: badgeSize, scale: scale)
                                }
                                .buttonStyle(.plain)
                                .disabled(!isInteractionEnabled)

                                Button(action: onRotateClockwise) {
                                    RotateBadge(systemImage: "rotate.right", size: badgeSize, scale: scale)
                                }
	                                .buttonStyle(.plain)
	                                .disabled(!isInteractionEnabled)
	                            }

                                Menu {
                                    Button("Confirm Turn", action: onConfirmTurn)
                                } label: {
	                                ConfirmTurnCircleBadge(size: badgeSize, scale: scale, isEnabled: isConfirmEnabled)
	                            }
                                .menuStyle(.button)
		                            .buttonStyle(.plain)
	                                .disabled(!isConfirmEnabled)
		                        }
                        }
                    }
                    .position(point)
	                }
	                .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
	            }

	            private struct UndoTurnBadge: View {
	                let size: CGFloat
	                let scale: CGFloat

	                var body: some View {
	                    Circle()
	                        .fill(Color.black.opacity(0.7))
	                        .frame(width: size, height: size)
	                        .overlay(
	                            Circle()
	                                .stroke(Color.white.opacity(0.65), lineWidth: 2 * scale)
	                        )
	                        .overlay(
	                            Image(systemName: "arrow.uturn.backward")
	                                .font(.system(size: 10 * scale, weight: .bold))
	                                .foregroundStyle(.white)
	                        )
	                        .contentShape(Circle())
	                }
	            }

	            private struct ConfirmTurnCircleBadge: View {
                let size: CGFloat
                let scale: CGFloat
                let isEnabled: Bool

                var body: some View {
                    let fill = isEnabled ? Color.black.opacity(0.7) : Color.black.opacity(0.45)
                    let strokeOpacity = isEnabled ? 0.65 : 0.35
                    let iconOpacity = isEnabled ? 1.0 : 0.45
                    Circle()
                        .fill(fill)
                        .frame(width: size, height: size)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(strokeOpacity), lineWidth: 2 * scale)
                        )
                        .overlay(
                            Image(systemName: "checkmark")
                                .font(.system(size: 10 * scale, weight: .bold))
                                .foregroundStyle(.white.opacity(iconOpacity))
                        )
                        .contentShape(Circle())
                }
            }

            private struct RotateBadge: View {
                let systemImage: String
                let size: CGFloat
                let scale: CGFloat

                var body: some View {
                    Circle()
                        .fill(Color.black.opacity(0.7))
                        .frame(width: size, height: size)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.65), lineWidth: 2 * scale)
                        )
                        .overlay(
                            Image(systemName: systemImage)
                                .font(.system(size: 10 * scale, weight: .bold))
                                .foregroundStyle(.white)
                        )
                        .contentShape(Circle())
                }
            }
	        }

        @ViewBuilder
        private var meepleZoomHintBanner: some View {
            if state.phase == .meepleAction,
               !state.isShamanSelectionActive,
               isInputEnabled,
               !isCameraAnimating,
               zoom < minZoomForMeepleMenus,
               !state.meepleHighlights.anchors.isEmpty {
                Text("Zoom in to place meeple")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 160)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.2), value: zoom)
            }
        }

        @ViewBuilder
        private var shamanZoomHintBanner: some View {
            if state.phase == .meepleAction,
               state.isShamanSelectionActive,
               isInputEnabled,
               !isCameraAnimating,
               zoom < minZoomForMeepleMenus,
               let options = state.meepleOptions,
               !options.shamanTargets.isEmpty {
                Text("Zoom in to select a meeple")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 160)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.2), value: zoom)
            }
        }

        @ViewBuilder
        private var debugPanelOverlayView: some View {
            if isDebugMenuVisible {
                debugPanel
                    .frame(maxWidth: 340, alignment: .leading)
                    .padding(.leading)
                    .padding(.top, 110)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(101)
            }
        }

        @ViewBuilder
        private var actionLogOverlayView: some View {
            if isLogVisible {
                ActionLogView(logs: state.logs)
                    .overlay(alignment: .topTrailing) {
                        Menu {
                            Button("Export Minimal") {
                                exportMinimalActionLog()
                            }

                            Button("Export Full (stdout/stderr)") {
                                exportFullDiagnosticsLog()
                            }
                            .disabled(state.phase == .setup)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .padding(8)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                                .shadow(radius: 4, y: 2)
                                .accessibilityLabel("Export logs")
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: 320, maxHeight: 400)
                    .padding(.leading)
                    .padding(.top, 230)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(102)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }

        private func exportMinimalActionLog() {
            do {
                let url = try ActionLogExportService.exportMinimal(logs: state.logs)
                shareSheetItem = ShareableURL(url: url)
            } catch {
                exportAlert = ExportAlert(message: "Could not export minimal log: \(error)")
            }
        }

        private func exportFullDiagnosticsLog() {
            Task {
                do {
                    let url = try await StdIOCaptureService.shared.makeExportCopy()
                    await MainActor.run {
                        shareSheetItem = ShareableURL(url: url)
                    }
                } catch let error as StdIOCaptureService.ExportError {
                    let message: String
                    switch error {
                    case .noCaptureAvailable:
                        message = "No stdout/stderr capture is available yet. Start a match and try again."
                    case .failedToCreateCaptureFile:
                        message = "Could not create stdout/stderr capture file."
                    }
                    await MainActor.run {
                        exportAlert = ExportAlert(message: message)
                    }
                } catch {
                    await MainActor.run {
                        exportAlert = ExportAlert(message: "Could not export full log: \(error)")
                    }
                }
            }
        }

        private struct CameraZoomHUD: View {
            let canZoomIn: Bool
            let canZoomOut: Bool
            let isInteractionEnabled: Bool
            let onZoomIn: () -> Void
            let onZoomOut: () -> Void
            let onReset: () -> Void

            var body: some View {
                VStack(spacing: 10) {
                    HUDButton(
                        systemImage: "plus",
                        label: "Zoom in",
                        isEnabled: isInteractionEnabled && canZoomIn,
                        action: onZoomIn
                    )
                    HUDButton(
                        systemImage: "minus",
                        label: "Zoom out",
                        isEnabled: isInteractionEnabled && canZoomOut,
                        action: onZoomOut
                    )
                    HUDButton(
                        systemImage: "scope",
                        label: "Center board",
                        isEnabled: isInteractionEnabled,
                        action: onReset
                    )
                }
            }

            private struct HUDButton: View {
                let systemImage: String
                let label: String
                let isEnabled: Bool
                let action: () -> Void

                var body: some View {
                    Button(action: action) {
                        Image(systemName: systemImage)
                            .font(.system(size: 16))
                            .foregroundStyle(.primary)
                            .padding(10)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .shadow(radius: 4, y: 2)
                            .opacity(isEnabled ? 1 : 0.4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                    .accessibilityLabel(label)
                }
            }
        }

        private var topControls: some View {
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 12) {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            state.cycleLastMoveHighlightMode()
                            singleModeCycleStart = .now
                        }
                    }) {
                        Image(systemName: state.lastMoveHighlightMode.systemImageName)
                            .font(.system(size: 20))
                            .foregroundColor(state.lastMoveHighlightMode == .off ? .primary : .yellow)
                            .padding(12)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .shadow(radius: 4)
                    }
                    .accessibilityLabel(state.lastMoveHighlightMode.accessibilityLabel)

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            isDebugMenuVisible.toggle()
                        }
                    }) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 20))
                            .foregroundColor(isDebugMenuVisible ? .yellow : .primary)
                            .padding(12)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .shadow(radius: 4)
                    }

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            isLogVisible.toggle()
                        }
                    }) {
                        Image(systemName: isLogVisible ? "list.bullet.rectangle.portrait.fill" : "list.bullet.rectangle.portrait")
                            .font(.system(size: 20))
                            .foregroundColor(isLogVisible ? .yellow : .primary)
                            .padding(12)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .shadow(radius: 4)
                    }
                }

                Spacer(minLength: 12)

                CameraZoomHUD(
                    canZoomIn: zoom < (maxZoom - 0.0001),
                    canZoomOut: zoom > (minZoom + 0.0001),
                    isInteractionEnabled: !isCameraAnimating,
                    onZoomIn: zoomInViaHUD,
                    onZoomOut: zoomOutViaHUD,
                    onReset: resetCameraViaHUD
                )
            }
            .padding(.horizontal)
            .padding(.top, 50)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }

	        @ViewBuilder
	        private var currentTilePreviewOverlayView: some View {
	            if shouldShowCurrentTilePreview {
	                currentTilePreview
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: CurrentTilePreviewFramePreferenceKey.self,
                                    value: geo.frame(in: .global)
                                )
                            }
                        }
                        .onPreferenceChange(CurrentTilePreviewFramePreferenceKey.self) { newFrame in
                            currentTilePreviewFrame = newFrame
                        }
	                    .padding(.trailing)
	                    // Keep the rotation controls clear of the peek bottom sheet while keeping the preview
	                    // as low as possible.
	                    .padding(.bottom, inHandPreviewBottomPadding)
	                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
	                    .opacity(inHandPreviewShouldHide ? 0 : 1)
	                    .allowsHitTesting(!inHandPreviewShouldHide)
	                    .animation(.easeInOut(duration: 0.2), value: inHandPreviewShouldHide)
	            }
	        }

	        private var inHandPreviewBottomPadding: CGFloat {
	            guard boardSize != .zero else { return 160 }
	            let peekHeight = boardSize.height * UI.GameBoard.SheetDetent.peekFraction
	            return peekHeight + 24
	        }

        private var inHandPreviewShouldHide: Bool {
            guard currentTilePreviewFrame != .zero else { return false }
            guard boardSize != .zero else { return false }
            guard boardFrame != .zero else { return false }

            let previewRect = currentTilePreviewFrame.insetBy(dx: 1, dy: 1)
            let scaledTileSize = tileSize * zoom
            guard scaledTileSize > 0.0001 else { return false }

            let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
            let boardOriginGlobal = CGPoint(x: boardFrame.minX, y: boardFrame.minY)

            for tile in state.tiles {
                let center = GameBoardLogic.point(for: tile.coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
                let localRect = CGRect(
                    x: center.x - (scaledTileSize / 2),
                    y: center.y - (scaledTileSize / 2),
                    width: scaledTileSize,
                    height: scaledTileSize
                )
                let globalRect = localRect.offsetBy(dx: boardOriginGlobal.x, dy: boardOriginGlobal.y)
                if globalRect.intersects(previewRect) { return true }
            }

            return false
        }

        private func cancelOpponentFollow() {
            opponentFollowTask?.cancel()
            opponentFollowTask = nil
            opponentFollowReturnState = nil
        }

        private func zoomInViaHUD() {
            zoomViaHUD(factor: zoomHUDStepFactor)
        }

        private func zoomOutViaHUD() {
            zoomViaHUD(factor: 1 / zoomHUDStepFactor)
        }

        private func zoomViaHUD(factor: CGFloat) {
            guard !isCameraAnimating else { return }
            guard zoom > 0.0001 else { return }

            let targetZoom = max(minZoom, min(maxZoom, zoom * factor))
            let ratio = targetZoom / zoom
            let targetOffset = CGSize(
                width: boardOffset.width * ratio,
                height: boardOffset.height * ratio
            )
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        private func resetCameraViaHUD() {
            guard !isCameraAnimating else { return }
            cancelOpponentFollow()
            zoomReturnState = nil
            isCameraReturnQueued = false
            let target = GameBoardCameraHUDLogic.resetTarget()
            animateCamera(to: target.zoom, offset: target.offset)
        }

        private func maybeFollowOpponentMove(for moveGroupID: Int) {
            guard state.autoZoomEnabled else { return }
            guard !isInputEnabled else { return }
            guard !isMultiplayerPaused else { return }
            guard zoomReturnState == nil else { return }
            guard opponentFollowReturnState == nil else { return }
            guard moveGroupID != lastFollowedMoveGroupID else { return }

            let highlights = state.lastMovesHighlights.byPlayer
                .values
                .flatMap { $0 }
                .filter { $0.moveGroupID == moveGroupID }

            guard let latest = highlights.max(by: { $0.seq < $1.seq }) else { return }
            if let viewerPlayerColor, latest.player == viewerPlayerColor { return }

            lastFollowedMoveGroupID = moveGroupID
            followOpponentPlacement(to: latest.coordinate)
        }

        private func followOpponentPlacement(to coordinate: Coordinate) {
            guard boardSize != .zero else { return }
            guard !isCameraAnimating else { return }

            opponentFollowTask?.cancel()
            opponentFollowReturnState = ZoomReturnState(zoom: zoom, offset: boardOffset)

            // Follow is intentionally less aggressive than local placement auto-zoom.
            // Aim for ~50% of the local zoom delta so the observer keeps broader context.
            let desiredZoom = (boardSize.width * 0.8) / tileSize
            let fullTargetZoom = max(zoom, min(maxZoom, max(minZoom, desiredZoom)))
            let targetZoom = max(minZoom, min(maxZoom, zoom + (fullTargetZoom - zoom) * 0.5))
            let targetOffset = offsetCenteringTile(at: coordinate, zoom: targetZoom)
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        @MainActor
        private func restoreOpponentFollowIfNeeded() {
            guard let opponentFollowReturnState else { return }
            guard !isCameraAnimating else {
                opponentFollowTask?.cancel()
                opponentFollowTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    restoreOpponentFollowIfNeeded()
                }
                return
            }

            opponentFollowTask?.cancel()
            self.opponentFollowReturnState = nil
            opponentFollowTask = nil

            let targetZoom = max(minZoom, min(maxZoom, opponentFollowReturnState.zoom))
            let targetOffset = opponentFollowReturnState.offset
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        private func restoreOpponentFollowAfterTurnIfNeeded(for phase: GamePhase) {
            guard GameBoardCameraReturnLogic.isRestorePhase(phase) else { return }
            guard opponentFollowReturnState != nil else { return }
            restoreOpponentFollowIfNeeded()
        }

        /// Zooms to the active tile for follower placement while preserving tile-centered framing.
        private func focusMeepleAction(on coordinate: Coordinate) {
            guard boardSize != .zero else { return }

            let desiredZoom = (boardSize.width * 0.8) / tileSize
            let targetZoom = fittedCenteredZoomAcrossEdges(
                at: coordinate,
                desiredZoom: desiredZoom,
                minimumZoom: max(zoom, minZoomForMeepleMenus),
                edges: [.south, .east, .west, .north]
            ) { candidateZoom, edge in
                // Must mirror meepleActionTileControlsOverlay, which always renders
                // undo + rotate + confirm; sizing the fit for fewer badges lets the real
                // control stack overlap the tile or escape the safe area.
                meepleControlsSize(
                    for: candidateZoom,
                    showsUndo: true,
                    showsRotate: true,
                    edge: edge
                )
            }
            let targetOffset = offsetCenteringTile(at: coordinate, zoom: targetZoom)
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        private var isCameraAnimating: Bool {
            cameraAnimation != nil
        }

        private var shouldShowCurrentTilePreview: Bool {
            // Hide the in-hand / deck UI while the camera is in the “zoomed-in move” context.
            //
            // `zoomReturnState != nil` means we haven't restored back to the user's previous camera yet.
            // This avoids layout jitter and prevents the deck UI from popping back in between chained
            // zoom-in → zoom-out animations.
            !isCameraAnimating && zoomReturnState == nil
        }

        /// Returns the `boardOffset` that centers a tile coordinate in the viewport at a given zoom.
        ///
        /// Note: `Coordinate.y` is inverted in screen-space (`+y` is up on the board, but down in pixels).
        private func offsetCenteringTile(at coordinate: Coordinate, zoom: CGFloat) -> CGSize {
            CGSize(
                width: -CGFloat(coordinate.x) * tileSize * zoom,
                height: CGFloat(coordinate.y) * tileSize * zoom
            )
        }

        private func fittedCenteredZoom(
            at coordinate: Coordinate,
            desiredZoom: CGFloat,
            minimumZoom: CGFloat,
            controlSizeProvider: ((CGFloat) -> CGSize?)? = nil
        ) -> CGFloat {
            let floorZoom = max(minZoom, min(maxZoom, minimumZoom))
            var candidate = max(floorZoom, min(maxZoom, desiredZoom))
            while candidate >= floorZoom {
                let controlSize = controlSizeProvider?(candidate)
                if centeredLayoutFits(at: coordinate, zoom: candidate, controlSize: controlSize) {
                    return candidate
                }
                candidate -= 0.05
            }
            return floorZoom
        }

        private func fittedCenteredZoomAcrossEdges(
            at coordinate: Coordinate,
            desiredZoom: CGFloat,
            minimumZoom: CGFloat,
            edges: [Direction],
            controlSizeProvider: (CGFloat, Direction) -> CGSize?
        ) -> CGFloat {
            let floorZoom = max(minZoom, min(maxZoom, minimumZoom))
            var candidate = max(floorZoom, min(maxZoom, desiredZoom))
            while candidate >= floorZoom {
                let fitsAllEdges = edges.allSatisfy { edge in
                    centeredLayoutFits(
                        at: coordinate,
                        zoom: candidate,
                        controlSize: controlSizeProvider(candidate, edge),
                        edgeOverride: edge
                    )
                }
                if fitsAllEdges {
                    return candidate
                }
                candidate -= 0.05
            }
            return floorZoom
        }

        private func centeredLayoutFits(
            at coordinate: Coordinate,
            zoom: CGFloat,
            controlSize: CGSize?,
            edgeOverride: Direction? = nil
        ) -> Bool {
            guard boardSize != .zero else { return false }

            let offset = offsetCenteringTile(at: coordinate, zoom: zoom)
            let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: offset)
            let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
            let scaledTileSize = tileSize * zoom
            let tileRect = CGRect(
                x: center.x - scaledTileSize / 2,
                y: center.y - scaledTileSize / 2,
                width: scaledTileSize,
                height: scaledTileSize
            )

            let scale = max(0.5, min(3.0, zoom))
            let padding = 10 * scale
            let safeRect = CGRect(
                x: padding,
                y: padding,
                width: boardSize.width - (padding * 2),
                height: (boardSize.height * (1 - SheetDetent.peekFraction)) - (padding * 2)
            )
            guard safeRect.width > 0, safeRect.height > 0 else { return false }
            guard safeRect.contains(tileRect) else { return false }
            guard let controlSize else { return true }

            let edge = edgeOverride ?? GameBoardLogic.tileControlsEdge(
                for: coordinate,
                board: state.boardSnapshot,
                priority: state.tileControlsEdgePriority
            )
            let rawPoint = GameBoardLogic.edgeControlPoint(
                for: edge,
                tileRect: tileRect,
                controlSize: controlSize,
                gap: 6
            )
            let point = GameBoardLogic.clampedControlPointPreservingEdge(
                rawPoint,
                edge: edge,
                controlSize: controlSize,
                boardSize: boardSize,
                reservedBottomFraction: SheetDetent.peekFraction,
                padding: padding
            )
            let controlRect = CGRect(
                x: point.x - (controlSize.width / 2),
                y: point.y - (controlSize.height / 2),
                width: controlSize.width,
                height: controlSize.height
            )

            return safeRect.contains(controlRect) && !controlRect.intersects(tileRect)
        }

        private func stagedControlsSize(for zoom: CGFloat, edge: Direction) -> CGSize {
            let scaledTileSize = tileSize * zoom
            let scale = max(0.5, min(3.0, zoom))
            let spacingRatio = CGFloat(10.0 / 32.0)
            let isVertical = edge == .east || edge == .west
            let maxButtonSize = scaledTileSize / (3 + (2 * spacingRatio))
            let buttonSize = min(32 * scale, maxButtonSize)
            let spacing = min(10 * scale, buttonSize * spacingRatio)
            return CGSize(
                width: isVertical ? buttonSize : ((buttonSize * 3) + (spacing * 2)),
                height: isVertical ? ((buttonSize * 3) + (spacing * 2)) : buttonSize
            )
        }

        private func meepleControlsSize(
            for zoom: CGFloat,
            showsUndo: Bool,
            showsRotate: Bool,
            edge: Direction
        ) -> CGSize {
            let scaledTileSize = tileSize * zoom
            let scale = max(0.5, min(3.0, zoom))
            let spacingRatio = CGFloat(10.0 / 28.0)
            let isVertical = edge == .east || edge == .west
            let itemCount = (showsUndo ? 1 : 0) + (showsRotate ? 2 : 0) + 1
            let denominator = CGFloat(itemCount) + (CGFloat(max(0, itemCount - 1)) * spacingRatio)
            let maxBadgeSize = scaledTileSize / max(1, denominator)
            let badgeSize = min(28 * scale, maxBadgeSize)
            let spacing = min(10 * scale, badgeSize * spacingRatio)
            let horizontalWidth = CGFloat(itemCount) * badgeSize + CGFloat(max(0, itemCount - 1)) * spacing
            return CGSize(
                width: isVertical ? badgeSize : horizontalWidth,
                height: isVertical
                    ? (CGFloat(itemCount) * badgeSize) + (CGFloat(max(0, itemCount - 1)) * spacing)
                    : badgeSize
            )
        }

	        /// Zooms in and centers the tile that was just dropped.
	        ///
	        /// The target zoom aims for the tile width to be ~80% of the screen.
	        private func zoomToPlacedTile(at coordinate: Coordinate) {
            guard boardSize != .zero else { return }

            let desiredZoom = (boardSize.width * 0.8) / tileSize
            let targetZoom = max(zoom, min(maxZoom, max(minZoom, desiredZoom)))
            let targetOffset = offsetCenteringTile(at: coordinate, zoom: targetZoom)

	            animateCamera(to: targetZoom, offset: targetOffset)
	        }

	        /// Zooms in on the staged placement while keeping controls visible with tile-centered framing.
	        private func zoomToStagedPlacement(at coordinate: Coordinate) {
	            guard boardSize != .zero else { return }

	            let desiredZoom = (boardSize.width * 0.8) / tileSize
	            let targetZoom = fittedCenteredZoom(at: coordinate, desiredZoom: desiredZoom, minimumZoom: zoom) { candidateZoom in
                    let edge = GameBoardLogic.tileControlsEdge(
                        for: coordinate,
                        board: state.boardSnapshot,
                        priority: state.tileControlsEdgePriority
                    )
                    return stagedControlsSize(for: candidateZoom, edge: edge)
                }
	            let targetOffset = offsetCenteringTile(at: coordinate, zoom: targetZoom)
	            animateCamera(to: targetZoom, offset: targetOffset)
	        }

        /// Restores the pre-drop camera after the move completes and the game advances to a new turn.
        private func restoreCameraAfterTurnIfNeeded(for phase: GamePhase) {
            guard GameBoardCameraReturnLogic.isRestorePhase(phase) else { return }
            guard let zoomReturnState else { return }
            guard !isCameraAnimating else {
                isCameraReturnQueued = true
                return
            }

            self.zoomReturnState = nil

            let targetZoom = max(minZoom, min(maxZoom, zoomReturnState.zoom))
            let targetOffset = zoomReturnState.offset
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        /// Restores the pre-drop camera when undoing a placement.
        ///
        /// Hot-seat undo can move the game back to `.placement` while the board is still in the
        /// “zoomed-in move” context (`zoomReturnState != nil`). In that case, bring the camera back so
        /// the in-hand preview reappears and the user can place again.
        private func restoreCameraAfterUndoIfNeeded(for phase: GamePhase) {
            guard phase == .placement else { return }
            guard let zoomReturnState else { return }
            guard !isCameraAnimating else {
                isCameraReturnQueued = true
                return
            }

            self.zoomReturnState = nil

            let targetZoom = max(minZoom, min(maxZoom, zoomReturnState.zoom))
            let targetOffset = zoomReturnState.offset
            animateCamera(to: targetZoom, offset: targetOffset)
        }

        /// Manual camera tween for `zoom` and `boardOffset` (Canvas immediate-mode).
        ///
        /// Uses `CADisplayLink` (via `DisplayLinkView`) to drive a cosine ease-in-out curve at refresh rate.
        /// This matches the smoothness of UIKit-driven gesture zoom/pan and avoids `Task.sleep` jitter.
        private func animateCamera(to targetZoom: CGFloat, offset targetOffset: CGSize) {
            let zoomDelta = abs(targetZoom - zoom)
            let offsetDelta = hypot(targetOffset.width - boardOffset.width, targetOffset.height - boardOffset.height)
            guard zoomDelta > 0.0001 || offsetDelta > 0.5 else { return }

            cameraAnimation = CameraAnimation(
                startTime: 0,
                duration: cameraAnimationDuration,
                fromZoom: zoom,
                toZoom: targetZoom,
                fromOffset: boardOffset,
                toOffset: targetOffset
            )
        }

        private func updateCameraAnimation(at timestamp: CFTimeInterval) {
            guard var animation = cameraAnimation else { return }
            if animation.startTime == 0 {
                animation.startTime = timestamp
                cameraAnimation = animation
            }

            let elapsed = max(0, timestamp - animation.startTime)
            let progress = min(1, elapsed / max(0.0001, animation.duration))
            let eased = CGFloat(0.5 - cos(.pi * progress) / 2)

            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                zoom = animation.fromZoom + (animation.toZoom - animation.fromZoom) * eased
                boardOffset = CGSize(
                    width: animation.fromOffset.width + (animation.toOffset.width - animation.fromOffset.width) * eased,
                    height: animation.fromOffset.height + (animation.toOffset.height - animation.fromOffset.height) * eased
                )
            }

            guard progress >= 1 else { return }

            withTransaction(transaction) {
                zoom = animation.toZoom
                boardOffset = animation.toOffset
            }

            let shouldRestoreQueuedCamera = GameBoardCameraReturnLogic.shouldRestoreAfterAnimation(
                phase: state.phase,
                hasZoomReturnState: zoomReturnState != nil,
                isReturnQueued: isCameraReturnQueued
            )

            if let zoomReturnState, shouldRestoreQueuedCamera {
                let targetZoom = max(minZoom, min(maxZoom, zoomReturnState.zoom))
                let targetOffset = zoomReturnState.offset
                isCameraReturnQueued = false
                self.zoomReturnState = nil
                cameraAnimation = CameraAnimation(
                    startTime: 0,
                    duration: cameraAnimationDuration,
                    fromZoom: zoom,
                    toZoom: targetZoom,
                    fromOffset: boardOffset,
                    toOffset: targetOffset
                )
                return
            }

            if zoomReturnState == nil {
                isCameraReturnQueued = false
            }

            cameraAnimation = nil
        }

        private var draftRotation: Rotation {
            Rotation(rawValue: normalizedDraftQuarterTurns) ?? .degrees0
        }

        private var draftRotationRenderAngle: Angle {
            .degrees(Double(stagedDraftQuarterTurns) * 90)
        }

        private var normalizedDraftQuarterTurns: Int {
            let normalized = stagedDraftQuarterTurns % 4
            return normalized >= 0 ? normalized : normalized + 4
        }

        private func setStagedDraftRotation(_ rotation: Rotation, resetContinuity: Bool) {
            if resetContinuity {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    stagedDraftQuarterTurns = rotation.rawValue
                }
                return
            }

            stagedDraftQuarterTurns = liftedQuarterTurns(for: rotation, near: stagedDraftQuarterTurns)
        }

        private var stagedCommittedRotation: Rotation {
            Rotation(rawValue: normalizedCommittedQuarterTurns) ?? .degrees0
        }

        private var stagedCommittedRotationRenderAngle: Angle {
            .degrees(Double(stagedCommittedQuarterTurns) * 90)
        }

        private var normalizedCommittedQuarterTurns: Int {
            let normalized = stagedCommittedQuarterTurns % 4
            return normalized >= 0 ? normalized : normalized + 4
        }

        private func setStagedCommittedRotation(_ rotation: Rotation, at coordinate: Coordinate, resetContinuity: Bool) {
            let shouldReset = resetContinuity || stagedCommittedCoordinate != coordinate
            stagedCommittedCoordinate = coordinate

            if shouldReset {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    stagedCommittedQuarterTurns = rotation.rawValue
                }
                return
            }

            stagedCommittedQuarterTurns = liftedQuarterTurns(for: rotation, near: stagedCommittedQuarterTurns)
        }

        private func liftedQuarterTurns(for rotation: Rotation, near currentQuarterTurns: Int) -> Int {
            let target = rotation.rawValue
            let k = Int(round(Double(currentQuarterTurns - target) / 4.0))
            return target + 4 * k
        }

        private var optionalBoardSize: CGSize? {
            boardSize == .zero ? nil : boardSize
        }

        /// The best-effort “pending placement” overlay to draw above the board.
        ///
        /// Priority:
        /// 1) Multiplayer optimistic placement (`state.optimisticPlacement`) until the tile is committed.
        /// 2) Local `placementOverlay` (hot-seat / single-player) until the tile is committed.
        private var resolvedPlacementOverlay: PendingTilePlacementOverlay? {
            if let pending = state.optimisticPlacement, !state.tiles.contains(where: { $0.coordinate == pending.coordinate }) {
                return PendingTilePlacementOverlay(tile: pending.tile, coordinate: pending.coordinate, rotation: pending.rotation)
            }
            if let placementOverlay, !state.tiles.contains(where: { $0.coordinate == placementOverlay.coordinate }) {
                return placementOverlay
            }
            return nil
        }

        private var activeMeepleHighlights: MeepleHighlights? {
            let highlights = state.meepleHighlights
            return highlights.anchors.isEmpty ? nil : highlights
        }
        
        private var topologySnapshot: TopologySnapshot? { state.topology }

        private func acknowledgeLastMoves() {
            withAnimation(.easeInOut(duration: 0.25)) {
                state.acknowledgeLastMoves(for: viewerPlayerColor)
            }
        }

        private func visibleMoveHighlightGroupsByPlayer(for viewer: PlayerColor?) -> [PlayerColor: [LastMoveTileHighlight]] {
            let acknowledged = state.acknowledgedMoveGroupID(for: viewer)
            let committedTileCoordinates = Set(state.tiles.map(\.coordinate))
            let activePlayerColor = state.players.indices.contains(state.activePlayerIndex) ? state.players[state.activePlayerIndex].id : nil
            var result: [PlayerColor: [LastMoveTileHighlight]] = [:]
            for (player, highlights) in state.lastMovesHighlights.byPlayer {
                let committedHighlights = highlights.filter { committedTileCoordinates.contains($0.coordinate) }
                guard let first = committedHighlights.first else { continue }
                guard first.moveGroupID > acknowledged else { continue }
                if let viewer, player == viewer, viewer == activePlayerColor { continue }
                if state.hideMyLastMoveHighlights, let viewer, player == viewer { continue }
                result[player] = committedHighlights
            }
            return result
        }

        private func lastMoveHighlightPlayerOrder() -> [PlayerColor] {
            let colors = state.players.map(\.id)
            guard !colors.isEmpty else { return [] }

            let activeIndex = state.players.indices.contains(state.activePlayerIndex) ? state.activePlayerIndex : 0
            let startIndex = (activeIndex - 1 + colors.count) % colors.count
            return Array(colors[startIndex...]) + Array(colors[..<startIndex])
        }

        @ViewBuilder
        private var lastMovesHighlightsOverlay: some View {
            let groupsByPlayer = visibleMoveHighlightGroupsByPlayer(for: viewerPlayerColor)
            let overlayOpacity: Double = (state.lastMoveHighlightMode == .off || groupsByPlayer.isEmpty) ? 0.0 : 1.0

            TimelineView(.periodic(from: .now, by: 1 / 20)) { timeline in
                Canvas { context, size in
                    guard state.lastMoveHighlightMode != .off else { return }
                    guard !groupsByPlayer.isEmpty else { return }

                    let zoomValue = zoom
                    let cycleStart = singleModeCycleStart
                    let origin = GameBoardLogic.boardOrigin(size: size, offset: boardOffset)
                    let scaledTileSize = tileSize * zoomValue
                    let scale = max(0.5, scaledTileSize / tileSize)

                    let orderedPlayers = lastMoveHighlightPlayerOrder()
                    let fallbackOrder = groupsByPlayer.keys.sorted(by: { $0.rawValue < $1.rawValue })
                    let fullOrder = orderedPlayers.isEmpty ? fallbackOrder : orderedPlayers

                    var playersToDraw: [PlayerColor] = []
                    var alphaByPlayer: [PlayerColor: Double] = [:]

                    switch state.lastMoveHighlightMode {
                    case .all:
                        playersToDraw = fullOrder.filter { groupsByPlayer[$0] != nil }
                        for player in playersToDraw {
                            alphaByPlayer[player] = 1.0
                        }
                    case .single:
                        let eligible = fullOrder.filter { groupsByPlayer[$0] != nil }
                        guard !eligible.isEmpty else { return }

                        let elapsed = timeline.date.timeIntervalSince(cycleStart)
                        let t = elapsed / singleModeCycleInterval
                        let step = Int(t)
                        let idx = step % eligible.count
                        let progress = t - Double(step)

                        let fadeFraction = 0.18
                        let fadeIn = min(1.0, progress / fadeFraction)
                        let fadeOut = min(1.0, (1.0 - progress) / fadeFraction)
                        let alpha = min(fadeIn, fadeOut)

                        let player = eligible[idx]
                        playersToDraw = [player]
                        alphaByPlayer[player] = alpha
                    case .off:
                        return
                    }

                    guard !playersToDraw.isEmpty else { return }

                    func drawHighlight(_ highlight: LastMoveTileHighlight, color: Color, alpha: Double) {
                        guard alpha > 0.001 else { return }

                        let center = GameBoardLogic.point(for: highlight.coordinate, origin: origin, tileSize: tileSize, zoom: zoomValue)
                        let rect = CGRect(
                            x: center.x - scaledTileSize / 2,
                            y: center.y - scaledTileSize / 2,
                            width: scaledTileSize,
                            height: scaledTileSize
                        )
                        let path = Path(rect)

                        let lineWidth = 3 * scale
                        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .square, lineJoin: .miter)
                        context.stroke(path, with: .color(color.opacity(0.95 * alpha)), style: style)
                    }

                    for player in playersToDraw {
                        guard let highlights = groupsByPlayer[player] else { continue }
                        let color = player.tint
                        let alpha = alphaByPlayer[player] ?? 1.0

                        for highlight in highlights {
                            drawHighlight(highlight, color: color, alpha: alpha)
                        }
                    }
                }
            }
            .opacity(overlayOpacity)
            .animation(.easeInOut(duration: 0.25), value: overlayOpacity)
            .allowsHitTesting(false)
        }
        
	        private var tileDragGesture: some Gesture {
	            DragGesture(coordinateSpace: .global)
	                .updating($isDraggingTile) { _, state, _ in
	                    guard isInputEnabled else { return }
	                    state = true
	                }
	                .onChanged { value in
	                    guard isInputEnabled else { return }
	                    if !didAcknowledgeDuringDrag {
	                        acknowledgeLastMoves()
	                        didAcknowledgeDuringDrag = true
	                    }
	                    guard state.currentTile != nil,
	                          boardSize != .zero,
	                          let point = convertToBoardSpace(value.location)
	                    else { return }
	                    updateGhost(for: point)
	                }
	                .onEnded { value in
	                    defer { didAcknowledgeDuringDrag = false }
	                    guard isInputEnabled else { return }
	                    guard state.currentTile != nil else { return }
	                    guard let point = convertToBoardSpace(value.location) else {
	                        resetDrag()
	                        return
	                    }
	                    updateGhost(for: point)
	                    guard dragCoordinate != nil else { return }
                    guard placementIsValid else {
                        resetDrag()
                        return
                    }

	                    if state.autoZoomEnabled, zoomReturnState == nil {
	                        // Restore this camera once the move completes and the game advances.
	                        zoomReturnState = ZoomReturnState(zoom: zoom, offset: boardOffset)
	                    }
                    // Commit tile placement immediately; follower selection + confirm remains in one phase.
                    confirmStagedPlacement()
	                }
	        }
        
        private var currentTilePreview: some View {
            let hasPendingPlacement = placementOverlay != nil || state.optimisticPlacement != nil
            let isPreviewSuppressedByTileID: Bool = {
                guard let suppressedPreviewTileID else { return false }
                return state.currentTile?.id == suppressedPreviewTileID
            }()
            // Keep the preview out of the hierarchy while auto-zooming to prevent layout jitter and to ensure
            // the “next tile” doesn't reappear until the camera has fully restored.
            let shouldHidePreviewTile = isDraggingTile || hasPendingPlacement || isCameraAnimating
            let isPreviewInteractionEnabled = isInputEnabled && !hasPendingPlacement && !isCameraAnimating
	            return VStack(alignment: .trailing, spacing: 12) {
	                if let tile = state.currentTile {
                        let activePlayerTint: SwiftUI.Color = {
                            guard state.players.indices.contains(state.activePlayerIndex) else { return .clear }
                            return state.players[state.activePlayerIndex].id.tint
                        }()
                        let borderScale = max(0.5, min(3.0, previewSize / tileSize))
	                    previewTile(for: tile)
	                        .frame(width: previewSize, height: previewSize)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(activePlayerTint, lineWidth: 3 * borderScale)
                                    .allowsHitTesting(false)
                            }
	                        .opacity((shouldHidePreviewTile || isPreviewSuppressedByTileID) ? 0 : 1)
                        .gesture(tileDragGesture)
                        .allowsHitTesting(isPreviewInteractionEnabled)
                    HStack {
                        Button(action: rotateCounterClockwise) {
                            Label("Rotate", systemImage: "rotate.left")
                        }
                        Button(action: rotateClockwise) {
                            Label("Rotate", systemImage: "rotate.right")
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .disabled(!isInputEnabled)
                } else {
                    Text("Waiting for next tile...")
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                acknowledgeLastMoves()
            })
        }
        
        private func color(for debugColor: GameBoardLogic.DebugColor) -> SwiftUI.Color {
            switch debugColor {
                case .red: return .red
                case .green: return .green
                case .black: return .black
                case .white: return .white
            }
        }
        
        private var previewSize: CGFloat {
            tileSize * zoom
        }
        
        private var placementMessageBanner: some View {
            Group {
                if let message = state.placementMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.85))
                        .clipShape(Capsule())
                        .shadow(radius: 4, y: 2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .animation(.easeInOut(duration: 0.2), value: state.placementMessage)
                }
            }
            .allowsHitTesting(false)
        }

        private func previewTile(for definition: TileDefinition) -> some View {
            GeometryReader { geo in
                Canvas { context, _ in
                    let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                    let boardTile = BoardTile(
                        instance: TileInstance(definitionID: definition.id, coordinate: .init(x: 0, y: 0), rotation: draftRotation),
                        definition: definition
                    )
	                    context.drawLayer { layer in
	                        var mutableLayer = layer
	                        draw(
	                            tile: boardTile,
	                            at: center,
	                            in: &mutableLayer,
	                            tileSize: min(geo.size.width, geo.size.height),
	                            renderRotationAngle: draftRotationRenderAngle
	                        )
	                    }
	                }
	            }
            .frame(width: previewSize, height: previewSize)
        }

        private var topBanners: some View {
            VStack(spacing: 8) {
                opponentThinkingBanner
                lastMoveSummaryBanner
                huntingTrapSummaryBanner
            }
        }

        private var opponentThinkingBanner: some View {
            Group {
                if shouldShowOpponentThinkingBanner {
                    Text(opponentThinkingBannerText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(radius: 4, y: 2)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .allowsHitTesting(false)
        }

        private var shouldShowOpponentThinkingBanner: Bool {
            guard isMultiplayerMatchActive else { return false }
            guard !isMultiplayerPaused else { return false }
            guard !isInputEnabled else { return false }
            guard state.phase == .meepleAction else { return false }
            guard state.boardSnapshot.tile(at: state.meepleHighlights.tileCoordinate) != nil else { return false }
            return true
        }

        private var opponentThinkingBannerText: String {
            guard state.players.indices.contains(state.activePlayerIndex) else { return "Opponent is thinking…" }
            let activeColor = state.players[state.activePlayerIndex].id
            let name = displayNameOverrides[activeColor] ?? activeColor.defaultName
            return "\(name) is thinking…"
        }

        private var lastMoveSummaryBanner: some View {
            Group {
                if let message = moveSummaryText {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(radius: 4, y: 2)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .allowsHitTesting(false)
        }

        private var huntingTrapSummaryBanner: some View {
            Group {
                if let summary = huntingTrapSummary {
                    let animals = summary.animals
                    let mammoths = animals[.mammoth] ?? 0
                    let aurochs = animals[.aurochs] ?? 0
                    let deer = animals[.deer] ?? 0
                    let tigers = animals[.tiger] ?? 0
                    let eatenDeer = summary.eatenDeer
                    let remainingDeer = max(0, deer - eatenDeer)

                    HStack(spacing: 10) {
                        Text("Trap +\(summary.points)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)

                        animalCount("🦣", count: mammoths)
                        animalCount("🦬", count: aurochs)
                        animalCount("🦌", count: remainingDeer)

                        if eatenDeer > 0 {
                            Text("🦌×\(eatenDeer)")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(.red)
                                .strikethrough()
                        }

                        animalCount("🐅", count: tigers)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(radius: 4, y: 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .allowsHitTesting(false)
        }

        @ViewBuilder
        private func animalCount(_ emoji: String, count: Int) -> some View {
            if count > 0 {
                Text("\(emoji)×\(count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        
	        private func ghostOverlay(tile: TileDefinition, coordinate: Coordinate, canvasSize: CGSize) -> some View {
	            Canvas(rendersAsynchronously: false) { context, size in
	                let origin = GameBoardLogic.boardOrigin(size: size, offset: boardOffset)
	                let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
	                let ghostSize = tileSize * zoom
	                let scale = max(0.5, ghostSize / tileSize)
	                let ghostTile = BoardTile(
                    instance: TileInstance(definitionID: tile.id, coordinate: coordinate, rotation: draftRotation),
                    definition: tile
                )
	                context.drawLayer { layer in
	                    var drawingContext = layer
	                    draw(
	                        tile: ghostTile,
	                        at: center,
	                        in: &drawingContext,
	                        tileSize: ghostSize,
	                        renderRotationAngle: draftRotationRenderAngle
	                    )
	                    
	                    let rect = CGRect(
	                        x: center.x - (ghostSize / 2),
	                        y: center.y - (ghostSize / 2),
                        width: ghostSize,
                        height: ghostSize
                    )
                    let overlayColor: Color = placementIsValid ? .white.opacity(0.2) : .red.opacity(0.35)
                    drawingContext.fill(Path(rect), with: .color(overlayColor))
                    let borderColor: Color = placementIsValid ? .green : .red
	                    drawingContext.stroke(Path(rect), with: .color(borderColor), lineWidth: 3 * scale)
	                }
	            }
	            .transaction { transaction in
	                transaction.animation = nil
	                transaction.disablesAnimations = true
	            }
	            .frame(width: canvasSize.width, height: canvasSize.height)
	            .allowsHitTesting(false)
	        }

        private func updateSuppressedPreviewState() {
            guard let suppressedPreviewTileID else { return }
            guard state.currentTile?.id == suppressedPreviewTileID else {
                self.suppressedPreviewTileID = nil
                return
            }
        }

        private func clearPlacementOverlayIfCommitted() {
            guard let placementOverlay else { return }
            guard state.tiles.contains(where: { $0.coordinate == placementOverlay.coordinate }) else { return }
            self.placementOverlay = nil
        }

        private func clearPlacementOverlayAfterPlacementMessageIfNeeded() {
            guard let placementOverlay else { return }
            guard state.phase == .placement else { return }
            guard !state.tiles.contains(where: { $0.coordinate == placementOverlay.coordinate }) else { return }
            self.placementOverlay = nil
        }
        
        private func optimisticOverlay(
            tile: TileDefinition,
            coordinate: Coordinate,
            rotation: Rotation,
            renderRotationAngle: Angle? = nil,
            canvasSize: CGSize
        ) -> some View {
            Canvas(rendersAsynchronously: false) { context, size in
                let origin = GameBoardLogic.boardOrigin(size: size, offset: boardOffset)
                let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
                let ghostSize = tileSize * zoom
                let ghostTile = BoardTile(
                    instance: TileInstance(definitionID: tile.id, coordinate: coordinate, rotation: rotation),
                    definition: tile
                )
                context.drawLayer { layer in
                    var drawingContext = layer
                    draw(
                        tile: ghostTile,
                        at: center,
                        in: &drawingContext,
                        tileSize: ghostSize,
                        renderRotationAngle: renderRotationAngle
                    )
                }
            }
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .allowsHitTesting(false)
        }
        
	        private func draw(
	            tile: BoardTile,
	            at center: CGPoint,
	            in context: inout GraphicsContext,
	            tileSize: CGFloat,
	            renderRotationAngle: Angle? = nil,
	            topology: TopologySnapshot? = nil
	        ) {
            let scale = max(0.5, tileSize / self.tileSize)
            let rect = CGRect(x: center.x - tileSize / 2, y: center.y - tileSize / 2, width: tileSize, height: tileSize)
            
	            if state.renderMode == .assets {
	                // Asset Mode
	                var layerContext = context
	                layerContext.translateBy(x: center.x, y: center.y)
	                let angle = renderRotationAngle ?? Angle.degrees(Double(tile.instance.rotation.angle))
	                layerContext.rotate(by: angle)
	                layerContext.translateBy(x: -center.x, y: -center.y)
                
                // Draw the image
                // Each skin is its own namespaced asset-catalog group.
                let imageName = state.tileSkin.imageName(
                    for: tile.definition.id,
                    pixelSize: Double(tileSize * displayScale)
                )
                if let resolved = context.resolveSymbol(id: imageName) {
                    layerContext.draw(resolved, in: rect)
                } else {
                    // Try loading directly (standard Image)
                    let image = Image(imageName)
                    layerContext.draw(image, in: rect)
                }
                
                // Draw minimal overlay for debugging (coordinates/IDs) if needed?
                // For now, let's keep visual anchors and occupants as they are essential for gameplay.
                // We might want to hide the complex skeleton lines.
                
            } else {
                GameBoardSkeletonRenderer.render(
                    tile: tile,
                    rect: rect,
                    scale: scale,
                    context: &context,
                    colorForPalette: GameBoardSkeletonRenderer.color(for:)
                )
            }
            
            // Common Overlays (Meeples, Anchors)
            // In Asset mode, we might not need connection lines, but anchors/meeples are needed.
            // Let's draw visual anchors and occupants on top of assets too.
            if state.renderMode == .skeleton {
                drawVisualAnchors(for: tile, in: rect, scale: scale, context: &context)
            }
            drawMeepleOccupants(for: tile, in: rect, scale: scale, topology: topology, context: &context)
	        }
	        
	        private func updatePlacementValidityForStagedCoordinateIfNeeded() {
	            guard state.phase == .placement else { return }
	            guard let definition = state.currentTile else { return }
	            guard let coordinate = dragCoordinate else { return }

	            let validation = validator.validate(
	                definition: definition,
	                at: coordinate,
	                rotation: draftRotation,
	                on: state.boardSnapshot
	            )
	            placementIsValid = validation.isValid
	        }

	        private func updateGhost(for location: CGPoint) {
	            guard let definition = state.currentTile,
	                  let coordinate = GameBoardLogic.coordinate(
	                    for: location,
                    boardSize: boardSize,
                    boardOffset: boardOffset,
                    tileSize: tileSize,
                    zoom: zoom
                  ) else {
                resetDrag()
                return
            }
            dragCoordinate = coordinate
            
            let validation = validator.validate(
                definition: definition,
                at: coordinate,
                rotation: draftRotation,
                on: state.boardSnapshot
            )
            placementIsValid = validation.isValid
        }
        
        private func resetDrag() {
            dragCoordinate = nil
            placementIsValid = false
        }
        
        private func convertToBoardSpace(_ globalPoint: CGPoint) -> CGPoint? {
            GameBoardLogic.boardSpacePoint(globalPoint: globalPoint, boardFrame: boardFrame)
        }
        
        private func drawVisualAnchors(for tile: BoardTile, in rect: CGRect, scale: CGFloat, context: inout GraphicsContext) {
            guard let anchors = tile.definition.visualAnchors?.features else { return }
            for anchor in anchors {
                var point = CGPoint(
                    x: rect.minX + CGFloat(anchor.x) * rect.width,
                    y: rect.minY + CGFloat(anchor.y) * rect.height
                )
                point = GameBoardLogic.rotate(point, around: rect.center, rotation: tile.instance.rotation)
                var overlay = Path()
                let dot: CGFloat = 3 * scale
                overlay.addEllipse(in: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2))
                context.fill(overlay, with: .color(.primary))
            }
        }
        
        private func drawMeepleOccupants(for tile: BoardTile, in rect: CGRect, scale: CGFloat, topology: TopologySnapshot?, context: inout GraphicsContext) {
            guard let topology else { return }
            
            let anchorLookup = Dictionary(uniqueKeysWithValues: tile.definition.visualAnchors?.features.map { ($0.connectionID, $0) } ?? [])
            let selections = GameBoardOccupantRenderSelectionLogic.selections(
                for: tile.instance.coordinate,
                topology: topology,
                replicateAcrossFeature: state.replicateOccupantsAcrossFeature,
                isShamanSelectionActive: state.isShamanSelectionActive
            )

            for selection in selections {
                let fallbackConnectionID = selection.fallbackConnectionID

                for occupant in selection.occupantsPlacedOnTile {
                    let anchor = anchorForOccupant(
                        occupant,
                        fallbackConnectionID: fallbackConnectionID,
                        tile: tile,
                        anchorLookup: anchorLookup
                    )
                    let point = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupant: occupant, at: point, scale: scale, in: &context)
                }

                if !selection.occupantsWithoutPlacement.isEmpty {
                    let anchor = anchorForOccupant(
                        selection.occupantsWithoutPlacement[0],
                        fallbackConnectionID: fallbackConnectionID,
                        tile: tile,
                        anchorLookup: anchorLookup
                    )
                    let point = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupants: selection.occupantsWithoutPlacement, at: point, scale: scale, in: &context)
                }

                if !selection.replicatedOccupants.isEmpty,
                   let connectionID = fallbackConnectionID,
                   let connection = tile.definition.connections.first(where: { $0.id == connectionID }) {
                    let anchor = anchorLookup[connectionID] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
                    let basePoint = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupants: selection.replicatedOccupants, at: basePoint, scale: scale, in: &context)
                }
            }
        }

        private func anchorForOccupant(
            _ occupant: PieceOccupant,
            fallbackConnectionID: Int?,
            tile: BoardTile,
            anchorLookup: [Int: VisualAnchor]
        ) -> VisualAnchor {
            if let placement = occupant.placement,
               let connectionID = placement.connectionID {
                if let anchor = anchorLookup[connectionID] {
                    return anchor
                }
                if let connection = tile.definition.connections.first(where: { $0.id == connectionID }) {
                    return GameBoardLogic.fallbackVisualAnchor(for: connection)
                }
            }
            
            if let fallbackID = fallbackConnectionID,
               let connection = tile.definition.connections.first(where: { $0.id == fallbackID }) {
                return anchorLookup[fallbackID] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
            }
            
            if let connection = tile.definition.connections.first {
                return anchorLookup[connection.id] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
            }
            
            return VisualAnchor(connectionID: -1, type: FeatureType.grassland.rawValue, x: 0.5, y: 0.5)
        }
        
        private func draw(occupant: PieceOccupant, at point: CGPoint, scale: CGFloat, in context: inout GraphicsContext) {
            draw(occupants: [occupant], at: point, scale: scale, spread: false, in: &context)
        }
        
        private func draw(occupants: [PieceOccupant], at point: CGPoint, scale: CGFloat, spread: Bool = true, in context: inout GraphicsContext) {
            let total = max(1, occupants.count)
            let baseline = spread ? CGFloat(total - 1) / 2.0 : 0
            let size: CGFloat = max(10, 16 * scale)
            let spacing = max(14 * scale, size * 0.85)
            for (index, occupant) in occupants.enumerated() {
                let offsetX = spread ? (CGFloat(index) - baseline) * spacing : 0
                let position = CGPoint(x: point.x + offsetX, y: point.y)
                drawOccupantMarker(occupant, at: position, size: size, scale: scale, in: &context)
            }
        }

        private func drawOccupantMarker(
            _ occupant: PieceOccupant,
            at position: CGPoint,
            size: CGFloat,
            scale: CGFloat,
            in context: inout GraphicsContext
        ) {
            let rect = CGRect(x: position.x - size / 2, y: position.y - size / 2, width: size, height: size)

            let path: Path = {
                switch occupant.piece {
                case .hut:
                    let cornerRadius = max(3, 4 * scale)
                    return Path(
                        roundedRect: rect,
                        cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
                        style: .continuous
                    )
                case .tribeMember:
                    return Path(ellipseIn: rect)
                }
            }()

            let backgroundFill = Color.appSystemBackground.opacity(colorScheme == .dark ? 0.55 : 0.78)
            context.drawLayer { layer in
                let shadowColor = Color.black.opacity(colorScheme == .dark ? 0.65 : 0.30)
                layer.addFilter(
                    .shadow(
                        color: shadowColor,
                        radius: max(1, 2 * scale),
                        x: 0,
                        y: max(0.5, 1 * scale)
                    )
                )
                layer.fill(path, with: .color(backgroundFill))
            }

            context.fill(path, with: .color(occupant.player.tint.opacity(colorScheme == .dark ? 0.14 : 0.10)))

            context.stroke(
                path,
                with: .color(Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.18)),
                lineWidth: max(0.75, 1 * scale)
            )
            context.stroke(path, with: .color(occupant.player.tint.opacity(0.95)), lineWidth: max(1.25, 1.5 * scale))

            let systemImage = occupantMarkerSystemImage(for: occupant.piece)
            let iconSize = max(6, size * 0.55)

            let icon = Text(Image(systemName: systemImage))
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.92))
            let iconShadow = Text(Image(systemName: systemImage))
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.black.opacity(colorScheme == .dark ? 0.30 : 0.25))

            context.draw(iconShadow, at: CGPoint(x: rect.midX, y: rect.midY + max(0.5, 0.8 * scale)))
            context.draw(icon, at: CGPoint(x: rect.midX, y: rect.midY))
        }

        private func occupantMarkerSystemImage(for piece: Piece) -> String {
            switch piece {
            case .hut:
                return "house.fill"
            case .tribeMember:
                return "person.fill"
            }
        }
        
        private func featureSlots(for connectionID: Int, in coordinate: Coordinate, connectionLookup: [Int: TileConnection]) -> [EdgeSlot] {
            guard let topology = topologySnapshot,
                  let tile = state.tile(for: coordinate),
                  let connection = connectionLookup[connectionID] else { return [] }
            return GameBoardLogic.featureSlots(
                for: connectionID,
                coordinate: coordinate,
                topology: topology,
                tileDefinition: tile.definition,
                connection: connection
            )
        }
        
        private func rotateClockwise() {
            acknowledgeLastMoves()
            stagedDraftQuarterTurns += 1
            updatePlacementValidityForStagedCoordinateIfNeeded()
        }
        
        private func rotateCounterClockwise() {
            acknowledgeLastMoves()
            stagedDraftQuarterTurns -= 1
            updatePlacementValidityForStagedCoordinateIfNeeded()
        }

        private func confirmMeepleAction() {
            guard !isMeepleRotationTemporarilyIllegal else { return }
            guard !isCommittedRotationAwaitingAuthoritativeSync else { return }
            guard state.pendingMeepleActionCommand == nil else { return }
            onPassMeepleAction()
        }

        private func committedRotationIsLegal(_ rotation: Rotation, at coordinate: Coordinate) -> Bool {
            guard let tile = state.boardSnapshot.tile(at: coordinate) else { return false }

            var tiles = state.boardSnapshot.tilesMap
            tiles.removeValue(forKey: coordinate)
            let boardWithoutCurrentTile = BoardSnapshot(tiles: tiles)

            let validation = validator.validate(
                definition: tile.definition,
                at: coordinate,
                rotation: rotation,
                on: boardWithoutCurrentTile
            )
            return validation.isValid
        }

	        private func rotateCommitted(_ transform: (Rotation) -> Rotation) {
	            guard state.phase == .meepleAction else { return }
            guard !isCommittedRotationAwaitingAuthoritativeSync else { return }
	            let coordinate = state.meepleHighlights.tileCoordinate
	            guard let committedRotation = state.boardSnapshot.tile(at: coordinate)?.instance.rotation else { return }

	            acknowledgeLastMoves()
	            let hasStagedRotationForCoordinate = (stagedCommittedCoordinate == coordinate)
	            let stagedRotationForCoordinate: Rotation? = hasStagedRotationForCoordinate ? stagedCommittedRotation : nil
	            let baseRotation = GameBoardLogic.displayedCommittedRotation(
	                committed: committedRotation,
	                staged: stagedRotationForCoordinate,
	                temporaryIllegal: temporaryIllegalCommittedRotation
	            )
	            let targetRotation = transform(baseRotation)
	            setStagedCommittedRotation(targetRotation, at: coordinate, resetContinuity: !hasStagedRotationForCoordinate)

	            guard committedRotationIsLegal(targetRotation, at: coordinate) else {
	                temporaryIllegalCommittedRotation = targetRotation
	                return
	            }

	            temporaryIllegalCommittedRotation = nil
	            guard targetRotation != committedRotation else { return }
	            onRotatePlacedTile(coordinate, targetRotation)
	        }

        private func rotateCommittedClockwise() {
            rotateCommitted { $0.rotatedClockwise }
        }

        private func rotateCommittedCounterClockwise() {
            rotateCommitted { $0.rotatedCounterClockwise }
        }
        
        private var debugPanel: some View {
            DebugPanelView(
                state: state,
                turnNotificationsToggleBinding: turnNotificationsToggleBinding,
                turnNotificationsAuthorization: turnNotificationsAuthorization,
                isTurnNotificationsAuthorizationRequestInFlight: isTurnNotificationsAuthorizationRequestInFlight,
                onOpenTurnNotificationsSettings: TurnFeedbackService.openNotificationSettings
            )
        }

        private var turnNotificationsToggleBinding: Binding<Bool> {
            Binding(
                get: {
                    guard turnNotificationsAuthorization != .denied else { return false }
                    return state.turnBackgroundNotificationsEnabled
                },
                set: { isEnabled in
                    handleTurnNotificationsToggled(isEnabled)
                }
            )
        }

        private func handleTurnNotificationsToggled(_ isEnabled: Bool) {
            guard isEnabled else {
                state.turnBackgroundNotificationsEnabled = false
                return
            }

            guard turnNotificationsAuthorization != .denied else {
                state.turnBackgroundNotificationsEnabled = false
                return
            }

            state.turnBackgroundNotificationsEnabled = true
            isTurnNotificationsAuthorizationRequestInFlight = true
            Task { @MainActor in
                defer { isTurnNotificationsAuthorizationRequestInFlight = false }

                let authorization = await TurnFeedbackService.requestNotificationAuthorizationIfNeeded()
                turnNotificationsAuthorization = authorization

                let canEnable: Bool = {
                    switch authorization {
                    case .authorized, .provisional, .ephemeral:
                        return true
                    case .notSupported, .notDetermined, .denied:
                        return false
                    }
                }()

                state.turnBackgroundNotificationsEnabled = canEnable
            }
        }

        private func refreshTurnNotificationsAuthorization() {
            Task { @MainActor in
                let authorization = await TurnFeedbackService.notificationAuthorization()
                turnNotificationsAuthorization = authorization

                if authorization == .denied || authorization == .notSupported {
                    state.turnBackgroundNotificationsEnabled = false
                }
            }
        }

        private var finalScoringBanner: some View {
            Group {
                if GameBoardLogic.shouldShowFinalScoring(state.phase) {
                    Text("Final scoring in progress")
                        .font(.callout.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.9))
                        .clipShape(Capsule())
                        .shadow(radius: 8)
                }
            }
        }
    }
}

extension PlayerColor {
    var tint: SwiftUI.Color {
        switch self {
            case .yellow: return .yellow
            case .red: return .red
            case .green: return .green
            case .blue: return .blue
            case .violet: return .purple
        }
    }
    
    var displayName: String {
        rawValue.capitalized
    }
}

private extension GamePhase {
    var label: String {
        switch self {
            case .setup: return "Setup"
            case .draft: return "Draft"
            case .placement: return "Placement"
            case .immediateAction: return "Immediate Action"
            case .meepleAction: return "Meeple"
            case .scoring: return "Scoring"
            case .endTurn: return "End Turn"
            case .finalScoring: return "Final Scoring"
        }
    }
}

private extension FeatureType {
    var displayName: String {
        switch self {
            case .forest: return "Forest"
            case .grassland: return "Grassland"
            case .riverSegment: return "River Segment"
            case .riverSystem: return "River System"
            case .lake: return "Lake"
        }
    }
}

private extension Rotation {
    var rotatedClockwise: Rotation {
        switch self {
            case .degrees0: return .degrees90
            case .degrees90: return .degrees180
            case .degrees180: return .degrees270
            case .degrees270: return .degrees0
        }
    }
    
    var rotatedCounterClockwise: Rotation {
        switch self {
            case .degrees0: return .degrees270
            case .degrees90: return .degrees0
            case .degrees180: return .degrees90
            case .degrees270: return .degrees180
        }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
