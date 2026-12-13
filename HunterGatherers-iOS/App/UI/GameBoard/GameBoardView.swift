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
		            let shamanSelectionMenusOverlay: AnyView
		            let meepleActionMenusOverlay: AnyView
		            let meepleZoomHintBanner: AnyView
		            let shamanZoomHintBanner: AnyView
	            let topControls: AnyView
	            let topBanners: AnyView
	            let placementMessageBanner: AnyView
	            let finalScoringBanner: AnyView

	            var body: some View {
	                ZStack(alignment: .topLeading) {
	                    CampStyle.night

	                    boardCanvas

	                    lastMovesHighlightsOverlay

	                    gestureLayer

	                    displayLinkLayer

		                    optimisticPlacementOverlayView

		                    dragGhostOverlayView

		                    temporaryIllegalRotationOverlayView
		                    

		                    shamanSelectionMenusOverlay

		                    meepleActionMenusOverlay


		                    meepleZoomHintBanner

	                    shamanZoomHintBanner



	                    topControls

	                    topBanners
	                        .padding(.top, 8)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)


	                    placementMessageBanner
	                        .padding(.bottom, 58)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

	                    finalScoringBanner
	                        .padding(.top)
	                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	                }
	            }
	        }

		        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.displayScale) private var displayScale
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
        let onReturnToCamp: () -> Void
        let onOpenPlayers: () -> Void
	        @State private var boardOffset: CGSize = .zero
        @State private var zoom: CGFloat = GameBoardCameraHUDLogic.defaultZoom
        @State private var boardSize: CGSize = .zero
        @State private var boardFrame: CGRect = .zero
        @State private var placementCells: [CampTablePresentation.Cell] = []
        @Environment(\.locale) private var locale
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast
#if os(macOS)
        @Environment(\.controlActiveState) private var windowActivity
        @FocusState private var mapHasKeyFocus: Bool
        @AppStorage("macSidebarVisible") private var clansSidebarVisible = true
#endif
        @Environment(\.dynamicTypeSize) private var textSize
        @ScaledMetric(relativeTo: .title3) private var turnTitleSize: CGFloat = 23
        @State private var dragCoordinate: Coordinate?
        @State private var placementIsValid: Bool = false
        @State private var isDebugMenuVisible: Bool = false
        @State private var isLogVisible: Bool = false
        @State private var shareSheetItem: ShareableURL?
        @State private var exportAlert: ExportAlert?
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
#if os(macOS)
            boardWithPanels.focusedSceneValue(\.campBoardCommands, sceneCommands)
#else
            boardWithPanels
#endif
        }

        private var boardWithPanels: some View {
            boardWithObservers
                .sheet(isPresented: $isDebugMenuVisible) { panel(history: false) }
                .sheet(isPresented: $isLogVisible) { panel(history: true) }
        }

        private var boardWithObservers: some View {
            boardLayout
                .onChange(of: state.currentTile?.id, initial: true) { _, _ in refreshCells() }
                .onChange(of: state.phase) { _, _ in refreshCells() }
                .onChange(of: state.topologyRevision) { _, _ in refreshCells() }
                .onChange(of: state.tiles.count) { _, _ in refreshCells() }
        }

        private var boardLayout: some View {
            VStack(spacing: 0) {
                tableToolbar
                GeometryReader { area in tableAndTray(in: area.size) }
            }
            .background(CampStyle.night)
        }

        private var viewport: some View {
            GeometryReader { proxy in boardContent(proxy: proxy) }.clipped()
        }

        @ViewBuilder private func tableAndTray(in size: CGSize) -> some View {
            if size.width >= 700 && size.height < 455 {
                HStack(spacing: 0) {
                    viewport
                    if state.phase != .setup {
                        let trayWidth = min(315, size.width * 0.42)
                        ScrollView { turnTray(width: trayWidth) }
                            .frame(width: trayWidth)
                            .background(CampStyle.surface)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    viewport
                    if state.phase != .setup {
                        if textSize.isAccessibilitySize {
                            ScrollView { turnTray(width: size.width) }
                                .frame(maxHeight: size.height * 0.52)
                                .background(CampStyle.surface)
                        } else {
                            turnTray(width: size.width)
                        }
                    }
                }
            }
        }

#if os(macOS)
        private var sceneCommands: CampBoardCommands? {
            guard !isDebugMenuVisible, !isLogVisible, windowActivity != .inactive else { return nil }
            var commands = CampBoardCommands()
            commands.history = { isLogVisible = true }
            commands.settings = { isDebugMenuVisible = true }
            if cameraAvailable {
                if zoom < maxZoom { commands.zoomIn = { zoomInViaHUD() } }
                if zoom > minZoom { commands.zoomOut = { zoomOutViaHUD() } }
                if cameraNeedsReset { commands.resetCamera = { resetCameraViaHUD() } }
                commands.pan = { direction in panCamera(direction) }
            }
            if canChoose {
                commands.rotate = { rotateClockwise() }
                if !placementCells.isEmpty { commands.nextCell = { selectNextCell() } }
                if placementIsValid { commands.confirm = { placeFromTray() } }
            } else {
                if canEditPlaced { commands.rotate = { rotateCommittedClockwise() } }
                if canFinish { commands.confirm = { confirmMeepleAction() } }
            }
            return commands
        }
#endif

	        private func boardContent(proxy: GeometryProxy) -> AnyView {
		            let stack = BoardLayerStack(
		                boardCanvas: AnyView(ZStack {
                        CampBoardSurface(offset: boardOffset, side: tileSize * zoom, cells: canChoose ? placementCells : [], selected: dragCoordinate)
                        interactiveMap
                    }),
		                lastMovesHighlightsOverlay: AnyView(lastMovesHighlightsOverlay),
		                gestureLayer: AnyView(gestureLayer),
		                displayLinkLayer: AnyView(displayLinkLayer),
		                optimisticPlacementOverlayView: AnyView(optimisticPlacementOverlayView),
		                dragGhostOverlayView: AnyView(dragGhostOverlayView),
                        temporaryIllegalRotationOverlayView: AnyView(temporaryIllegalRotationOverlayView(boardSize: proxy.size)),
		                shamanSelectionMenusOverlay: AnyView(shamanSelectionMenusOverlay(boardSize: proxy.size)),
		                meepleActionMenusOverlay: AnyView(meepleActionMenusOverlay(boardSize: proxy.size)),
		                meepleZoomHintBanner: AnyView(meepleZoomHintBanner),
		                shamanZoomHintBanner: AnyView(shamanZoomHintBanner),
	                topControls: AnyView(cameraTools),
	                topBanners: AnyView(topBanners),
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
			            })

	            view = AnyView(view.onDisappear {
	                moveSummaryDismissTask?.cancel()
	                moveSummaryDismissTask = nil
	                huntingTrapDismissTask?.cancel()
	                huntingTrapDismissTask = nil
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

	            view = AnyView(view.onChange(of: state.placementMessage) { _, newMessage in
	                guard newMessage != nil else { return }
	                clearPlacementOverlayAfterPlacementMessageIfNeeded()
	            })

	            view = AnyView(view.onChange(of: state.lastMoveDescription?.id) { _, _ in
	                guard !state.isHotseatRestoreInProgress else { return }
	                guard state.phase != .setup else { return }
	                guard let description = state.lastMoveDescription else { return }

	                moveSummaryDismissTask?.cancel()

	                let player = CampTablePresentation.name(description.player, overrides: playerNames, locale: locale)
                let points = description.scoreDelta > 0 ? " · +\(description.scoreDelta)" : ""
                let message = t("\(player) completed a turn", "Ход завершён · \(player)") + points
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
	                    // The pinned tray is outside the viewport, so centering uses its actual free area.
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

        @ViewBuilder private var interactiveMap: some View {
#if os(macOS)
            boardCanvas
                .focusable()
                .focused($mapHasKeyFocus)
                .accessibilityHint(t("When the map has keyboard focus, use the arrow keys to pan.", "Когда карта в фокусе, её можно перемещать клавишами со стрелками."))
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                    guard mapHasKeyFocus, let pan = sceneCommands?.pan,
                          press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
                    switch press.key {
                    case .upArrow: pan(.up)
                    case .downArrow: pan(.down)
                    case .leftArrow: pan(.left)
                    case .rightArrow: pan(.right)
                    default: return .ignored
                    }
                    return .handled
                }
#else
            boardCanvas
#endif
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
	                        
	                        if CampDeveloperTools.enabled, shouldDrawDebug, let topologySnapshot {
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
            .accessibilityElement(children: .contain)
            .accessibilityLabel(t("Playing field", "Игровое поле"))
            .accessibilityChildren {
                let bounds = GameBoardLogic.visibleCoordinateBounds(canvasSize: boardSize, boardOffset: boardOffset, tileSize: tileSize, zoom: zoom, paddingTiles: 0)
                ForEach(Array(state.tiles).filter { bounds.contains($0.coordinate) }, id: \.coordinate) { item in
                    Text(CampTablePresentation.landscape(item.tile.definition, locale: locale))
                        .accessibilityValue(spokenTile(item.tile))
                }
                if canChoose {
                    ForEach(placementCells.filter { bounds.contains($0.coordinate) }) { cell in
                        Button(t("Select (\(cell.coordinate.x), \(cell.coordinate.y))", "Выбрать клетку (\(cell.coordinate.x), \(cell.coordinate.y))")) { selectCell(cell, reveal: true) }
                        .accessibilityHint(t("Selects this space for the tile in hand.", "Выбирает клетку для тайла в руке."))
                    }
                }
            }
        }

        private var gestureLayer: some View {
            BoardGestureView(
                zoom: $zoom,
                offset: $boardOffset,
                doubleTapDragZoomDirection: $state.doubleTapDragZoomDirection,
                onTap: selectPoint
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isCameraAnimating)
                .accessibilityHidden(true)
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

        @ViewBuilder
        private var meepleZoomHintBanner: some View {
            if state.phase == .meepleAction,
               !state.isShamanSelectionActive,
               isInputEnabled,
               !isCameraAnimating,
               zoom < minZoomForMeepleMenus,
               !state.meepleHighlights.anchors.isEmpty {
                Text(t("Choose a role below, or zoom in to select a feature.", "Выберите роль внизу или приблизьте участок поля."))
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
                Text(t("Zoom in to recall a clan member.", "Приблизьте поле, чтобы вернуть жителя."))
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

        private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

        private var playerNames: [PlayerColor: String] {
            if isMultiplayerMatchActive { return displayNameOverrides }
            return state.setupPlayers.reduce(into: displayNameOverrides) { result, config in
                if result[config.color] == nil { result[config.color] = config.name }
            }
        }

        private var canChoose: Bool {
            state.phase == .placement && isInputEnabled && state.currentTile != nil && resolvedPlacementOverlay == nil
        }

        private var canEditPlaced: Bool {
            state.phase == .meepleAction && isInputEnabled && !isCommittedRotationAwaitingAuthoritativeSync && state.pendingMeepleActionCommand == nil
        }

        private var canFinish: Bool {
            canEditPlaced && !isMeepleRotationTemporarilyIllegal
        }

        private func refreshCells() {
            placementCells = state.phase == .placement ? CampTablePresentation.cells(for: state.currentTile, on: state.boardSnapshot) : []
        }

        private func spokenTile(_ tile: BoardTile) -> String {
            let point = tile.instance.coordinate
            var clues = ["(\(point.x), \(point.y))", CampTablePresentation.tileClues(tile.definition, rotation: tile.instance.rotation, locale: locale)]
            if let topology = state.topology {
                let features = GameBoardOccupantRenderSelectionLogic.selections(for: point, topology: topology, replicateAcrossFeature: false, isShamanSelectionActive: false)
                for feature in features {
                    let type = topology.features[feature.featureID]?.type
                    for occupant in feature.occupantsPlacedOnTile + feature.occupantsWithoutPlacement {
                        let name = CampTablePresentation.name(occupant.player, overrides: playerNames, locale: locale)
                        clues.append(name + " — " + CampTablePresentation.role(occupant.piece, terrain: type, locale: locale))
                    }
                }
            }
            if state.players.contains(where: { $0.winterCamp == point }) { clues.append(t("Winter camp", "Зимовье")) }
            return clues.joined(separator: ". ")
        }

        private func selectCell(_ cell: CampTablePresentation.Cell, reveal: Bool) {
            guard canChoose, let rotation = cell.preferredRotation(draftRotation) else { return }
            acknowledgeLastMoves()
            setStagedDraftRotation(rotation, resetContinuity: true)
            dragCoordinate = cell.coordinate
            placementIsValid = true
            if reveal {
                let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
                let center = GameBoardLogic.point(for: cell.coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
                let inset = tileSize * zoom / 2
                if !CGRect(origin: .zero, size: boardSize).insetBy(dx: inset, dy: inset).contains(center) {
                    animateCamera(to: zoom, offset: offsetCenteringTile(at: cell.coordinate, zoom: zoom))
                }
            }
        }

        private func selectNextCell() {
            guard let cell = CampTablePresentation.nextCell(after: dragCoordinate, in: placementCells) else { return }
            selectCell(cell, reveal: true)
        }

        private func selectPoint(_ point: CGPoint) {
            guard canChoose, let coordinate = GameBoardLogic.coordinate(for: point, boardSize: boardSize, boardOffset: boardOffset, tileSize: tileSize, zoom: zoom), let cell = placementCells.first(where: { $0.coordinate == coordinate }) else { return }
            selectCell(cell, reveal: false)
        }

        private func placeFromTray() {
            guard canChoose, placementIsValid else { return }
            if state.autoZoomEnabled, zoomReturnState == nil { zoomReturnState = ZoomReturnState(zoom: zoom, offset: boardOffset) }
            confirmStagedPlacement()
        }

        private var tableToolbar: some View {
            HStack(spacing: 6) {
                if !isMultiplayerMatchActive {
                    toolbarButton(t("Camp", "Лагерь"), icon: "chevron.backward", id: "board.camp", action: onReturnToCamp)
                }
                Text("Tundra Clans").font(CampStyle.heading(22)).foregroundStyle(CampStyle.paper)
                    .lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                #if os(macOS)
                if !clansSidebarVisible { playersButton }
                #else
                playersButton
                #endif
                toolbarButton(t("Chronicle", "Хроника"), icon: "book", id: "board.history") { isLogVisible = true }
                toolbarButton(t("Settings", "Настройки"), icon: "slider.horizontal.3", id: "board.settings") { isDebugMenuVisible = true }
            }
            .padding(.horizontal, 10).frame(minHeight: 48).background(CampStyle.night)
            .overlay(alignment: .bottom) { Rectangle().fill(CampStyle.line).frame(height: 1) }
        }

        private var playersButton: some View {
            toolbarButton(t("Clans and scores", "Кланы и очки"), icon: "person.2", id: "board.players", action: onOpenPlayers)
        }

        private func toolbarButton(_ label: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                CampUtilityLabel(title: label, icon: icon, compact: boardSize.width < 680 || textSize.isAccessibilitySize)
            }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
        }

        private func tool(_ label: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(CampStyle.gold).help(label).accessibilityLabel(label).accessibilityIdentifier(id)
        }

        private var cameraTools: some View {
            cameraBar.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }

        @ViewBuilder private var cameraBar: some View {
            if #available(macOS 26, iOS 26, *), !reduceTransparency, contrast == .standard {
                cameraButtons.glassEffect(.regular, in: .capsule)
            } else {
                cameraButtons.background(CampStyle.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(CampStyle.line, lineWidth: 1))
            }
        }

        private var cameraButtons: some View {
            HStack(spacing: 0) {
                tool(t("Zoom out", "Отдалить"), icon: "minus", id: "board.zoomOut", action: zoomOutViaHUD)
                    .disabled(!cameraAvailable || zoom <= minZoom)
                tool(t("Zoom in", "Приблизить"), icon: "plus", id: "board.zoomIn", action: zoomInViaHUD)
                    .disabled(!cameraAvailable || zoom >= maxZoom)
#if os(macOS)
                    // The menu owns Command-Plus. The same key without Shift on a US keyboard also zooms in.
                    .keyboardShortcut(zoomInAlias)
#endif
                tool(t("Center map", "К центру карты"), icon: "scope", id: "board.center", action: resetCameraViaHUD)
                    .disabled(!cameraAvailable || !cameraNeedsReset)
            }
        }

        private func turnTray(width: CGFloat) -> some View {
            let horizontal = width >= 640 && !textSize.isAccessibilitySize
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
            return layout {
                turnSummary
                turnActions.fixedSize(horizontal: horizontal, vertical: false)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading).background(CampStyle.surface)
            .overlay(alignment: .top) { Rectangle().fill(CampStyle.line).frame(height: 1) }
        }

        private var turnSummary: some View {
            let active = state.players.indices.contains(state.activePlayerIndex) ? state.players[state.activePlayerIndex] : nil
            return HStack(alignment: .center, spacing: 12) {
                    if let tile = state.currentTile, state.phase == .placement {
                        previewTile(for: tile)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(CampTablePresentation.landscape(tile, locale: locale))
                            .accessibilityValue(CampTablePresentation.tileClues(tile, rotation: draftRotation, locale: locale))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(CampStyle.paper.opacity(0.36), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 4)).gesture(tileDragGesture)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let active {
                            let name = CampTablePresentation.name(active.id, overrides: playerNames, locale: locale)
                            let announcement = CampTablePresentation.turnAnnouncement(name: name, phase: state.phase, locale: locale)
                            HStack(spacing: 7) {
                                let emblem = isMultiplayerMatchActive ? nil : state.setupPlayers.first { $0.color == active.id }?.symbol
                                Image(systemName: CampTablePresentation.emblem(emblem)).font(.caption.weight(.bold))
                                    .foregroundStyle(CampStyle.night).frame(width: 24, height: 24)
                                    .background(active.id.tint, in: Circle()).accessibilityHidden(true)
                                Text(verbatim: name)
                                    .font(CampStyle.heading(turnTitleSize)).foregroundStyle(CampStyle.paper)
                                    .accessibilityLabel(Text(verbatim: announcement.label))
                                    .accessibilityValue(Text(verbatim: announcement.value))
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("board.turn")
                                if state.phase != .finalScoring {
                                    Text(t("Clan turn", "Ход клана")).font(.caption).foregroundStyle(CampStyle.muted)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        if let tile = state.currentTile, state.phase == .placement {
                            Text(CampTablePresentation.landscape(tile, locale: locale))
                                .font(.callout.weight(.semibold)).foregroundStyle(CampStyle.gold)
                        }
                        Text(turnHint).font(.body).foregroundStyle(CampStyle.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
        }

        @ViewBuilder private var turnActions: some View {
            if state.phase == .placement && isInputEnabled {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { placementControls }
                        VStack(alignment: .leading, spacing: 6) { placementControls }
                    }
                } else if state.phase == .meepleAction && isInputEnabled {
                    HStack(spacing: 8) {
                        Menu {
                            Button(t("Rotate clockwise", "Повернуть вправо"), action: rotateCommittedClockwise)
                            Button(t("Rotate counterclockwise", "Повернуть влево"), action: rotateCommittedCounterClockwise)
                            Button(t("Undo placement", "Снять тайл"), action: onUndo)
                        } label: { Label(t("Tile", "Тайл"), systemImage: "rotate.3d") }
                        .menuStyle(.button).buttonStyle(CampTableButton())
                        .disabled(!canEditPlaced)
                        if !state.meepleHighlights.anchors.isEmpty { followerChoices }
                        Button(t("Pass", "Пропустить"), action: confirmMeepleAction)
                            .buttonStyle(CampTableButton(primary: true)).disabled(!canFinish).accessibilityIdentifier("board.pass")
                    }
                }
        }

        @ViewBuilder private var placementControls: some View {
            Button(action: rotateClockwise) { Label(t("Rotate", "Повернуть"), systemImage: "rotate.right") }
                .buttonStyle(CampTableButton()).disabled(!canChoose).accessibilityIdentifier("board.rotate")
            Button(t("Next cell", "Другая клетка"), action: selectNextCell)
                .buttonStyle(CampTableButton()).disabled(!canChoose || placementCells.isEmpty).accessibilityIdentifier("board.nextCell")
            Button(t("Place tile", "Положить тайл"), action: placeFromTray)
                .buttonStyle(CampTableButton(primary: true)).disabled(!canChoose || !placementIsValid).accessibilityIdentifier("board.place")
        }

        private var turnHint: String {
            if !isInputEnabled && isMultiplayerMatchActive { return t("Another clan is playing.", "Ход другого клана.") }
            switch state.phase {
            case .placement:
                if let p = dragCoordinate {
                    return placementIsValid ? t("Selected space (\(p.x), \(p.y)). Place your tile.", "Выбрана клетка (\(p.x), \(p.y)). Положите тайл.") : t("Rotate the tile until the edges match.", "Поверните тайл, чтобы края совпали.")
                }
                return t("Choose a + space. Rivers, forest and meadow must meet.", "Выберите клетку с плюсом. Реки, лес и луг должны совпасть.")
            case .meepleAction: return isMeepleRotationTemporarilyIllegal ? t("Rotate the tile until the edges match.", "Поверните тайл, чтобы края совпали.") : t("Choose a role on your tile, or pass.", "Выберите роль на тайле или пропустите этот шаг.")
            case .finalScoring: return t("The match is finished. Open the clan scores.", "Партия завершена. Итоговые очки — в списке кланов.")
            case .immediateAction: return t("Resolving the tile’s special action.", "Разыгрывается особое действие тайла.")
            case .scoring, .endTurn: return t("Counting this turn’s points…", "Подсчёт очков за ход…")
            case .draft: return t("Drawing the next tile…", "Клан берёт следующий тайл…")
            case .setup: return ""
            }
        }

        private var followerChoices: some View {
            Menu {
                ForEach(Array(state.meepleHighlights.anchors.enumerated()), id: \.offset) { _, choice in
                    Button {
                        let coordinate = state.meepleHighlights.tileCoordinate
                        switch choice.kind {
                        case let .meeple(pose): onPlaceMeeple(.init(featureID: choice.featureID, pose: pose, coordinate: coordinate, connectionID: choice.connectionID))
                        case .hut: onPlaceHut(.init(featureID: choice.featureID, coordinate: coordinate, connectionID: choice.connectionID))
                        }
                    } label: {
                        Label(CampFollowerMarker.title(choice, rotation: activeCommittedRotation ?? .degrees0, locale: locale), systemImage: CampFollowerMarker.icon(choice))
                    }.disabled(!CampFollowerMarker.available(choice, inventory: state.meepleOptions?.inventory))
                }
            } label: { Label(t("Choose a role", "Выбрать роль"), systemImage: "person.crop.circle.badge.plus") }
            .menuStyle(.button).buttonStyle(CampTableButton()).disabled(!canFinish || state.isShamanSelectionActive)
        }

        @ViewBuilder private func panel(history: Bool) -> some View {
            let title = history ? t("Chronicle", "Хроника") : t("Table settings", "Настройки стола")
            let id = history ? "board.history" : "board.settings"
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).font(CampStyle.heading(30)).accessibilityAddTraits(.isHeader).accessibilityIdentifier(id + ".title")
                    Spacer()
                    Button(t("Done", "Готово")) { isDebugMenuVisible = false; isLogVisible = false }
                        .buttonStyle(CampTableButton()).accessibilityIdentifier(id + ".close")
                }.padding()
                Divider().overlay(CampStyle.line)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if history { BoardHistoryView(entries: state.logs, names: playerNames) }
                        else { BoardPreferencesView(state: state) }
                        if CampDeveloperTools.enabled {
                            DisclosureGroup("Developer diagnostics") {
                                Button("Export action log", action: exportMinimalActionLog)
                                Button("Export diagnostics", action: exportFullDiagnosticsLog)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                }
            }.foregroundStyle(CampStyle.paper).background(CampStyle.surface)
#if os(macOS)
            .frame(minWidth: 360, idealWidth: 455, minHeight: 340, idealHeight: 475)
#endif
        }

        private func cancelOpponentFollow() {
            opponentFollowTask?.cancel()
            opponentFollowTask = nil
            opponentFollowReturnState = nil
        }

        private var cameraAvailable: Bool {
            !isCameraAnimating && boardSize.width > 0 && boardSize.height > 0 && state.phase != .setup
        }

        private var cameraNeedsReset: Bool {
            let target = GameBoardCameraHUDLogic.resetTarget()
            return abs(zoom - target.zoom) > 0.0001 || boardOffset != target.offset
        }

#if os(macOS)
        private var zoomInAlias: KeyboardShortcut? {
            guard sceneCommands?.zoomIn != nil else { return nil }
            return KeyboardShortcut("=", modifiers: .command)
        }

        private func panCamera(_ direction: MoveCommandDirection) {
            guard cameraAvailable else { return }
            let step = tileSize * zoom
            var target = boardOffset
            // Moving the viewpoint north moves the map down inside the viewport.
            switch direction {
            case .up: target.height += step
            case .down: target.height -= step
            case .left: target.width += step
            case .right: target.width -= step
            @unknown default: return
            }
            cancelOpponentFollow()
            animateCamera(to: zoom, offset: target)
        }
#endif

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
            guard boardSize.width > 0, boardSize.height > 0 else { return }
            let available = min(boardSize.width, boardSize.height) * 0.62
            let target = min(maxZoom, max(minZoomForMeepleMenus, available / tileSize))
            animateCamera(to: target, offset: offsetCenteringTile(at: coordinate, zoom: target))
        }

        private var isCameraAnimating: Bool {
            cameraAnimation != nil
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
            if reduceMotion { cameraAnimation = nil; zoom = targetZoom; boardOffset = targetOffset; return }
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
        
        private var previewSize: CGFloat {
            55
        }
        
        private func localizedPlacementMessage(_ message: String) -> String {
            guard locale.language.languageCode?.identifier == "ru" else { return message }
            if message.hasPrefix("Bonus turn!") { return "Дополнительный ход: возьмите тайл менгира." }
            if message.contains("No legal Menhir") { return "Тайл менгира разместить невозможно. Дополнительный ход пропущен." }
            if message.contains("Forest completed") { return "Лес завершён. В нём нет менгира." }
            if message.contains("No meeples remaining") { return "В клане не осталось свободных жителей." }
            if message.contains("No huts remaining") { return "В клане не осталось свободных хижин." }
            if message.contains("meeple") || message.contains("hut") || message.contains("feature") { return "Выберите доступную роль на выложенном тайле." }
            return "Выберите свободную клетку и поверните тайл, чтобы все края совпали."
        }

        private var placementMessageBanner: some View {
            Group {
                if let message = state.placementMessage {
                    Text(localizedPlacementMessage(message))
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
            guard state.players.indices.contains(state.activePlayerIndex) else { return t("Another clan is playing…", "Ход другого клана…") }
            let activeColor = state.players[state.activePlayerIndex].id
            let name = CampTablePresentation.name(activeColor, overrides: playerNames, locale: locale)
            return t("\(name) is playing…", "Ход клана \(name)…")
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
                        Text(t("Hunting trap +\(summary.points)", "Охотничья ловушка +\(summary.points)"))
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
                    let overlayColor: Color = placementIsValid ? .clear : .red.opacity(0.24)
                    drawingContext.fill(Path(rect), with: .color(overlayColor))
                    let borderColor: Color = placementIsValid ? CampStyle.gold : .red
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
            
	            if state.renderMode == .assets && state.databaseMode == .new {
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
            if CampDeveloperTools.enabled && state.renderMode == .skeleton {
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
                replicateAcrossFeature: CampDeveloperTools.enabled && state.replicateOccupantsAcrossFeature,
                isShamanSelectionActive: state.isShamanSelectionActive
            )

            for selection in selections {
                let fallbackConnectionID = selection.fallbackConnectionID
                let terrain = topology.features[selection.featureID]?.type

                for occupant in selection.occupantsPlacedOnTile {
                    let anchor = anchorForOccupant(
                        occupant,
                        fallbackConnectionID: fallbackConnectionID,
                        tile: tile,
                        anchorLookup: anchorLookup
                    )
                    let point = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupants: [occupant], terrain: terrain, at: point, scale: scale, in: &context)
                }

                if !selection.occupantsWithoutPlacement.isEmpty {
                    let anchor = anchorForOccupant(
                        selection.occupantsWithoutPlacement[0],
                        fallbackConnectionID: fallbackConnectionID,
                        tile: tile,
                        anchorLookup: anchorLookup
                    )
                    let point = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupants: selection.occupantsWithoutPlacement, terrain: terrain, at: point, scale: scale, in: &context)
                }

                if !selection.replicatedOccupants.isEmpty,
                   let connectionID = fallbackConnectionID,
                   let connection = tile.definition.connections.first(where: { $0.id == connectionID }) {
                    let anchor = anchorLookup[connectionID] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
                    let basePoint = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
                    draw(occupants: selection.replicatedOccupants, terrain: terrain, at: basePoint, scale: scale, in: &context)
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
        
        private func draw(occupants: [PieceOccupant], terrain: FeatureType?, at point: CGPoint, scale: CGFloat, spread: Bool = true, in context: inout GraphicsContext) {
            let total = max(1, occupants.count)
            let baseline = spread ? CGFloat(total - 1) / 2.0 : 0
            let size: CGFloat = max(10, 16 * scale)
            let spacing = max(14 * scale, size * 0.85)
            for (index, occupant) in occupants.enumerated() {
                let offsetX = spread ? (CGFloat(index) - baseline) * spacing : 0
                let position = CGPoint(x: point.x + offsetX, y: point.y)
                drawOccupantMarker(occupant, terrain: terrain, at: position, size: size, scale: scale, in: &context)
            }
        }

        private func drawOccupantMarker(
            _ occupant: PieceOccupant,
            terrain: FeatureType?,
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

            let backgroundFill = CampStyle.night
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

            let systemImage = occupantMarkerSystemImage(for: occupant.piece, terrain: terrain)
            let iconSize = max(6, size * 0.55)

            let icon = Text(Image(systemName: systemImage))
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(CampStyle.paper)
            let iconShadow = Text(Image(systemName: systemImage))
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.black.opacity(colorScheme == .dark ? 0.30 : 0.25))

            context.draw(iconShadow, at: CGPoint(x: rect.midX, y: rect.midY + max(0.5, 0.8 * scale)))
            context.draw(icon, at: CGPoint(x: rect.midX, y: rect.midY))
        }

        private func occupantMarkerSystemImage(for piece: Piece, terrain: FeatureType?) -> String {
            switch piece {
            case .hut:
                return "tent.fill"
            case .tribeMember(.lying):
                return "pawprint.fill"
            case .tribeMember(.standing):
                return terrain?.isRiver == true ? "fish.fill" : "leaf.fill"
            }
        }
        
        private func rotateClockwise() {
            acknowledgeLastMoves()
            stagedDraftQuarterTurns += 1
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
        
        private var finalScoringBanner: some View {
            Group {
                if GameBoardLogic.shouldShowFinalScoring(state.phase) {
                    Text(t("Final scores", "Итоги партии"))
                        .font(.callout.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(CampStyle.surface)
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
