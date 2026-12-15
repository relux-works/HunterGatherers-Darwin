import Foundation
import Relux
import HunterGatherersCore
import HunterGatherersGameLoop
import OrderedIDSet
import ActionLog
import SwiftUI

// MARK: - GameBoard Actions

extension UI.GameBoard {
    enum Action: Relux.Action {
        case addPlayer
        case removePlayer(id: UUID)
        case updatePlayerName(id: UUID, name: String)
        case updatePlayerColor(id: UUID, color: PlayerColor)
        case updatePlayerSymbol(id: UUID, symbol: String)
        case setOptimisticPlacement(OptimisticPlacement)
        case clearOptimisticPlacement(commandID: UUID)
        case clearOptimisticPlacementAll
        case setPendingMeepleActionCommand(PendingMeepleActionCommand)
        case clearPendingMeepleActionCommand(commandID: UUID)
        case clearPendingMeepleActionCommandAll
        case setHotseatRestoreInProgress(Bool)
        case resetToSetup
    }
}

extension UI.GameBoard {
    /// Local-only optimistic UI overlay for a pending tile placement in multiplayer.
    ///
    /// This is correlated by `commandID` with the multiplayer engine's `commandCommitted` / `rejectCommand` events.
    /// It is intentionally not applied to the game loop; it only affects rendering while waiting for host authority.
    ///
    /// Note: this type is intentionally not `Equatable` because it contains `TileDefinition`.
    struct OptimisticPlacement: Sendable {
        let commandID: UUID
        let tile: TileDefinition
        let coordinate: Coordinate
        let rotation: Rotation

        init(commandID: UUID, tile: TileDefinition, coordinate: Coordinate, rotation: Rotation) {
            self.commandID = commandID
            self.tile = tile
            self.coordinate = coordinate
            self.rotation = rotation
        }
    }

    /// Local-only multiplayer UI state used while awaiting an authoritative commit/reject for a meeple-phase command.
    ///
    /// This lets the UI:
    /// - render an immediate rotation preview (for rotate commands),
    /// - block meeple actions/confirm/undo while the command is in-flight.
    struct PendingMeepleActionCommand: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            case rotate(coordinate: Coordinate, rotation: Rotation)
            case undo(coordinate: Coordinate)
        }

        let commandID: UUID
        let kind: Kind

        init(commandID: UUID, kind: Kind) {
            self.commandID = commandID
            self.kind = kind
        }
    }
}

// MARK: - Player Configuration (Setup Phase)

extension UI.GameBoard {
    struct PlayerConfig: Identifiable, Equatable, Sendable, Codable {
        let id: UUID
        var name: String
        var color: PlayerColor
        var symbol: String

        init(id: UUID = UUID(), name: String = "", color: PlayerColor, symbol: String = "person.fill") {
            self.id = id
            self.name = name.isEmpty ? color.defaultName : name
            self.color = color
            self.symbol = symbol
        }

        func toPlayer() -> Player {
            Player(color: color)
        }

        static var defaultSetup: [PlayerConfig] {
            [
                PlayerConfig(color: .yellow),
                PlayerConfig(color: .red)
            ]
        }

        static var symbols: [String] {
            CampTablePresentation.emblems
        }
    }
}

extension PlayerColor {
    var defaultName: String {
        rawValue.capitalized
    }

    static var availableForSetup: [PlayerColor] {
        allCases
    }
}

// MARK: - Sheet Detent Configuration

extension UI.GameBoard {
    enum SheetDetent: Hashable, Sendable {
        case large
        case medium
        case peek

        var presentationDetent: PresentationDetent {
            switch self {
            case .large: return .large
            case .medium: return .medium
            case .peek: return .fraction(0.08)
            }
        }

        static var peekFraction: CGFloat { 0.08 }

        /// Detent sized to show the Meeple Action controls (inventory + pass + specials).
        static var meepleActionFraction: CGFloat {
            // Approximate heights (in points):
            // - Sheet handle: ~17pt
            // - Header row: ~30pt
            // - Action buttons: ~50pt
            // - Section padding: ~36pt
            let baseHeight: CGFloat = 17 + 30 + 50 + 36

            // Assume average screen height ~850pt, clamp fraction between 0.15 and 0.75
            let fraction = baseHeight / 850.0
            return min(0.75, max(0.15, fraction))
        }

        static var setupDetents: Set<PresentationDetent> {
            [PresentationDetent.large, PresentationDetent.medium]
        }

        static var gameDetents: Set<PresentationDetent> {
            [
                PresentationDetent.fraction(peekFraction),
                PresentationDetent.fraction(meepleActionFraction),
                PresentationDetent.medium,
                PresentationDetent.large
            ]
        }
    }
}

// MARK: - Tile Sorting

protocol GameBoardTileSorting: Actor {
    func sorted(from map: [Coordinate: BoardTile]) async -> [RenderableTile]
}

actor GameBoardTileSorter: GameBoardTileSorting {
    func sorted(from map: [Coordinate: BoardTile]) async -> [RenderableTile] {
        map.values
            .map { RenderableTile(tile: $0) }
            .sorted(by: RenderableTile.renderOrder)
    }
}

extension UI.GameBoard {
    @MainActor
    final class GameBoardState: Relux.HybridState, ObservableObject {
        // MARK: - Board State
        @Published var tiles: OrderedIDSet<RenderableTile> = []
        @Published var boardSnapshot: BoardSnapshot = .init()
        @Published var phase: GamePhase = .setup
        @Published var deckState: DeckState = .init()
        @Published var currentTile: TileDefinition?
        @Published var draftRotation: Rotation = .degrees0
        @Published var placementMessage: String?
        /// Local-only optimistic tile placement (multiplayer only).
        ///
        /// Set when the local player submits a `.placeTile` command and cleared only when that `commandID`
        /// is committed/rejected (or when the match resets/pauses/resyncs).
        @Published var optimisticPlacement: OptimisticPlacement?
        /// Local-only in-flight meeple action command (multiplayer only).
        @Published var pendingMeepleActionCommand: PendingMeepleActionCommand?
        @Published var meepleOptions: MeeplePlacementOptions?
        @Published var isShamanSelectionActive: Bool = false
        @Published var meepleHighlights: MeepleHighlights = .empty
        @Published var topology: TopologySnapshot?
        /// Monotonically increasing token for forcing board invalidation on topology-only updates.
        ///
        /// SwiftUI `Canvas` rendering can miss redraws when only the topology changes (tiles unchanged),
        /// which can leave feature-ownership visuals stale until a full state rebuild.
        @Published var topologyRevision: Int = 0
        private var finalAwardFeatures = Set<FeatureID>()
        @Published var lastScoreEvent: ScoreEvent?
        @Published var scoreDeltas: [PlayerColor: Int] = [:]
        @Published var players: [Player] = []
        @Published var activePlayerIndex: Int = 0
        @Published var bonusStatus: BonusStatus?
        @Published var logs: [ActionLog.LogEntry] = []
        @Published var lastMoveDescription: MoveDescription?
        @Published var lastHuntingTrapSummary: HuntingTrapSummary?
        @Published var lastMovesHighlights: LastMovesHighlights = .empty

        // MARK: - Last Move Highlight UI (Local)
        @Published var lastMoveHighlightMode: UI.GameBoard.LastMoveHighlightMode = .off {
            didSet {
                preferences.set(lastMoveHighlightMode.rawValue, for: .lastMoveHighlightMode)
            }
        }

        @Published var hideMyLastMoveHighlights: Bool = false {
            didSet {
                preferences.set(hideMyLastMoveHighlights, for: .hideMyLastMoveHighlights)
            }
        }

        @Published var acknowledgedMoveGroupIDByViewer: [PlayerColor: Int] = [:]

        // MARK: - Setup State
        @Published var setupPlayers: [PlayerConfig] = PlayerConfig.defaultSetup

        // MARK: - Board Focus
        /// When set, the board should animate to center on this coordinate
        @Published var focusCoordinate: Coordinate?

        // MARK: - Hot-seat Restore
        /// Set to `true` while replaying hot-seat moves to restore game state (load/undo).
        ///
        /// This is used to suppress user-facing toasts and camera auto-focus that are appropriate for live play,
        /// but confusing during deterministic replays.
        @Published var isHotseatRestoreInProgress: Bool = false

        // MARK: - UI Preferences
        @Published var isHUDVisible: Bool = false
        @Published var autoZoomEnabled: Bool = true {
            didSet {
                preferences.set(autoZoomEnabled, for: .autoZoomEnabled)
            }
        }

        @Published var doubleTapDragZoomDirection: DoubleTapDragZoomDirection = .appleMaps {
            didSet {
                preferences.set(doubleTapDragZoomDirection.rawValue, for: .doubleTapDragZoomDirection)
            }
        }

        @Published var keepScreenAwakeEnabled: Bool = true {
            didSet {
                preferences.set(keepScreenAwakeEnabled, for: .keepScreenAwakeEnabled)
            }
        }

        @Published var turnHapticsEnabled: Bool = true {
            didSet {
                preferences.set(turnHapticsEnabled, for: .turnHapticsEnabled)
            }
        }

        @Published var turnSoundsEnabled: Bool = true {
            didSet {
                preferences.set(turnSoundsEnabled, for: .turnSoundsEnabled)
            }
        }

        @Published var turnBackgroundNotificationsEnabled: Bool = false {
            didSet {
                preferences.set(turnBackgroundNotificationsEnabled, for: .turnBackgroundNotificationsEnabled)
            }
        }

        @Published var tileControlsEdgePriority: GameBoardLogic.TileControlsEdgePriority = .southRightLeftNorth {
            didSet {
                preferences.set(tileControlsEdgePriority.rawValue, for: .tileControlsEdgePriority)
            }
        }
        
        enum FeatureOverlayMode: String, CaseIterable, Identifiable {
            case hidden = "Hidden"
            case activeTileOnly = "Active Tile"
            case alwaysVisible = "Always"
            var id: String { rawValue }
        }

        @Published var featureOverlayMode: FeatureOverlayMode = .activeTileOnly {
            didSet {
                preferences.set(featureOverlayMode.rawValue, for: .featureOverlayMode)
            }
        }

        @Published var showConnectionIndicators: Bool = false {
            didSet {
                preferences.set(showConnectionIndicators, for: .showConnectionIndicators)
            }
        }

        @Published var replicateOccupantsAcrossFeature: Bool = false {
            didSet {
                preferences.set(replicateOccupantsAcrossFeature, for: .replicateOccupantsAcrossFeature)
            }
        }

        @Published var showFriendlyFeatureIndicators: Bool = true {
            didSet {
                preferences.set(showFriendlyFeatureIndicators, for: .showFriendlyFeatureIndicators)
            }
        }

        @Published var renderMode: RenderMode {
            didSet {
                preferences.set(renderMode.rawValue, for: .renderMode)
            }
        }

        @Published var databaseMode: TileDatabaseMode {
            didSet {
                preferences.set(databaseMode.rawValue, for: .tileDatabaseMode)
            }
        }

        @Published private(set) var matchArtworkCatalog: TileDatabaseMode?

        @Published var ancientTileStyle: AncientTileStyle {
            didSet { preferences.set(ancientTileStyle.rawValue, for: .ancientTileStyle) }
        }

        func appearance(for catalog: TileDatabaseMode?) -> CampTileAppearance {
            CampTileAppearance(catalog: catalog, modern: tileSkin, mode: renderMode, ancient: ancientTileStyle)
        }

        @Published var tileSkin: TileSkin {
            didSet {
                preferences.set(tileSkin.rawValue, for: .tileSkin)
            }
        }

        /// A Tundra table can choose new terrain without overwriting the player's memorial classic skin.
        func prepareArtwork(for ruleset: GameRuleset, catalog: TileDatabaseMode?) {
            matchArtworkCatalog = catalog
            if let catalog { databaseMode = catalog }
            guard catalog == .new else { return }
            let previous = preferences.string(for: .lastArtworkRuleset).flatMap(GameRuleset.init(rawValue:)) ?? .classic
            // Preserve a historic global Trail Map preference when introducing independent mode choices.
            for key: GameBoardPreferenceKey in [.classicRenderMode, .tundraRenderMode] where preferences.string(for: key) == nil {
                preferences.set(renderMode.rawValue, for: key)
            }
            guard previous != ruleset else { return }
            preferences.set(renderMode.rawValue, for: previous == .classic ? .classicRenderMode : .tundraRenderMode)
            let presentation = preferences.string(for: ruleset == .classic ? .classicRenderMode : .tundraRenderMode)
            renderMode = presentation.flatMap(RenderMode.init(rawValue:)) ?? .assets
            preferences.set(tileSkin.rawValue, for: previous == .classic ? .classicTileSkin : .tundraTileSkin)
            let preferred = preferences.string(for: ruleset == .classic ? .classicTileSkin : .tundraTileSkin)
            tileSkin = preferred.flatMap(TileSkin.init(rawValue:)) ?? (ruleset == .tundra ? .northern : .fallback)
            preferences.set(ruleset.rawValue, for:.lastArtworkRuleset)
        }

        // MARK: - Computed Properties
        var isSetupPhase: Bool {
            phase == .setup
        }

        var availableDetents: Set<PresentationDetent> {
            isSetupPhase ? SheetDetent.setupDetents : SheetDetent.gameDetents
        }

        var canStartGame: Bool {
            setupPlayers.count >= 2
        }

        var canAddPlayer: Bool {
            setupPlayers.count < 5
        }

        var canRemovePlayer: Bool {
            setupPlayers.count > 2
        }

        var usedColors: Set<PlayerColor> {
            Set(setupPlayers.map(\.color))
        }

        func availableColors(excluding current: PlayerColor? = nil) -> [PlayerColor] {
            let used = usedColors
            return PlayerColor.availableForSetup.filter { color in
                color == current || !used.contains(color)
            }
        }

        // MARK: - Private
        private var deltaTasks: [PlayerColor: Task<Void, Never>] = [:]
        private let sorter: any GameBoardTileSorting
        private let preferences: any GameBoardPreferencesStoring

        init(
            sorter: any GameBoardTileSorting = GameBoardTileSorter(),
            preferences: any GameBoardPreferencesStoring = GameBoardPreferencesStore()
        ) {
            self.sorter = sorter
            self.preferences = preferences

            let savedRenderMode = preferences.string(for: .renderMode)
            self.renderMode = savedRenderMode.flatMap(RenderMode.init(rawValue:)) ?? .assets

            let savedDbMode = preferences.string(for: .tileDatabaseMode)
            let edition = savedDbMode.flatMap(TileDatabaseMode.init(rawValue:)) ?? .new
            self.databaseMode = edition
            self.matchArtworkCatalog = edition
            self.ancientTileStyle = preferences.string(for: .ancientTileStyle).flatMap(AncientTileStyle.init(rawValue:)) ?? .firstLight

            let savedSkin = preferences.string(for: .tileSkin)
            self.tileSkin = savedSkin.flatMap(TileSkin.init(rawValue:)) ?? .fallback

            self.lastMoveHighlightMode = preferences.integer(for: .lastMoveHighlightMode).flatMap(UI.GameBoard.LastMoveHighlightMode.init(rawValue:)) ?? .off
            self.hideMyLastMoveHighlights = preferences.bool(for: .hideMyLastMoveHighlights) ?? false

            if let savedMode = preferences.string(for: .featureOverlayMode),
               let mode = FeatureOverlayMode(rawValue: savedMode) {
                self.featureOverlayMode = mode
            } else if preferences.hasValue(for: .showDebugIndicatorsLegacy) {
                // Migration path
                let legacyBool = preferences.bool(for: .showDebugIndicatorsLegacy) ?? false
                let migratedMode: FeatureOverlayMode = legacyBool ? .alwaysVisible : .hidden
                self.featureOverlayMode = migratedMode
                preferences.set(migratedMode.rawValue, for: .featureOverlayMode)
                preferences.removeValue(for: .showDebugIndicatorsLegacy)
            }

            if preferences.hasValue(for: .showConnectionIndicators) {
                self.showConnectionIndicators = preferences.bool(for: .showConnectionIndicators) ?? false
            }

            self.replicateOccupantsAcrossFeature = preferences.bool(for: .replicateOccupantsAcrossFeature) ?? false

            self.showFriendlyFeatureIndicators = preferences.bool(for: .showFriendlyFeatureIndicators) ?? true

            self.autoZoomEnabled = preferences.bool(for: .autoZoomEnabled) ?? true
            self.doubleTapDragZoomDirection = preferences.integer(for: .doubleTapDragZoomDirection)
                .flatMap(DoubleTapDragZoomDirection.init(rawValue:))
                ?? .appleMaps
            self.keepScreenAwakeEnabled = preferences.bool(for: .keepScreenAwakeEnabled) ?? true
            self.turnHapticsEnabled = preferences.bool(for: .turnHapticsEnabled) ?? true
            self.turnSoundsEnabled = preferences.bool(for: .turnSoundsEnabled) ?? true
            self.turnBackgroundNotificationsEnabled = preferences.bool(for: .turnBackgroundNotificationsEnabled) ?? false
            self.tileControlsEdgePriority = preferences.string(for: .tileControlsEdgePriority)
                .flatMap(GameBoardLogic.TileControlsEdgePriority.init(rawValue:))
                ?? .southRightLeftNorth
        }

        func reduce(with action: any Relux.Action) async {
            // Handle GameBoard UI actions
            if let boardAction = action as? UI.GameBoard.Action {
                reduceBoardAction(boardAction)
                return
            }

            // Handle GameLoop actions
            switch action as? GameAction {
            case let .setPhase(newPhase):
                let oldPhase = phase
                phase = newPhase
                if oldPhase == .setup, newPhase != .setup {
                    acknowledgedMoveGroupIDByViewer = [:]
                }
                if newPhase != .meepleAction {
                    meepleHighlights = .empty
                    meepleOptions = nil
                    isShamanSelectionActive = false
                }
            case let .setDeckState(state):
                deckState = state
            case let .setCurrentTile(tile):
                currentTile = tile
            case let .setDraftRotation(rotation):
                draftRotation = rotation
            case let .setPlacementMessage(message):
                placementMessage = message
                if message != nil {
                    // The game loop is reporting an invalid placement or similar error; clear any local optimism.
                    optimisticPlacement = nil
                }
            case let .setLastMoveDescription(description):
                lastMoveDescription = description
            case let .setLastHuntingTrapSummary(summary):
                lastHuntingTrapSummary = summary
            case let .setLastMovesHighlights(highlights):
                lastMovesHighlights = highlights
            case let .setMeepleOptions(options):
                meepleOptions = options
            case let .setMeepleHighlights(highlights):
                meepleHighlights = highlights
            case let .syncMeeplePhase(board, snapshot, options, highlights):
                boardSnapshot = board
                topology = snapshot
                topologyRevision &+= 1
                meepleOptions = options
                meepleHighlights = highlights
                resolvePendingMeepleActionCommandIfAuthoritativeStateCaughtUp()
                await rebuildTiles(from: board.tilesMap)
            case let .updateTopology(snapshot):
                topology = snapshot
                topologyRevision &+= 1
            case let .setPlayers(players):
                self.players = players
            case let .setActivePlayerIndex(index):
                activePlayerIndex = index
            case let .updateBoard(board):
                boardSnapshot = board
                resolvePendingMeepleActionCommandIfAuthoritativeStateCaughtUp()
                await rebuildTiles(from: board.tilesMap)
            case let .didScoreFeature(event):
                lastScoreEvent = event
                // FinalScorer has already banked the score. Preserve the individual resolved award for the Chronicle.
                if phase == .finalScoring, event.totalPoints > 0, !event.winners.isEmpty,
                   finalAwardFeatures.insert(event.featureID).inserted {
                    logs.append(LogEntry(category: .scoring, message: "Scored \(event.totalPoints) on \(event.featureType)",
                                         detail: "Winners: " + event.winners.map(\.rawValue).joined(separator: ", ")))
                }
            case let .applyScore(player, delta):
                guard let idx = players.firstIndex(where: { $0.id == player }) else { break }
                var snapshot = players
                var model = snapshot[idx]
                model.score += delta
                snapshot[idx] = model
                players = snapshot
                registerDelta(delta, for: player)
            case let .setBonusStatus(status):
                bonusStatus = status
            case let .log(event):
                let entry = LogEntry(
                    id: event.id,
                    timestamp: event.timestamp,
                    category: mapCategory(event.category),
                    message: event.message,
                    detail: event.detail,
                    relatedPlayer: event.relatedPlayer?.rawValue,
                    accentColor: mapColor(event.relatedPlayer)
                )
                logs.append(entry)
            default:
                break
            }
        }

        private func reduceBoardAction(_ action: UI.GameBoard.Action) {
            switch action {
            case .addPlayer:
                guard canAddPlayer else { return }
                guard let nextColor = PlayerColor.availableForSetup.first(where: { !usedColors.contains($0) }) else { return }
                setupPlayers.append(PlayerConfig(color: nextColor))

            case let .removePlayer(id):
                guard canRemovePlayer else { return }
                guard let index = setupPlayers.firstIndex(where: { $0.id == id }) else { return }
                setupPlayers.remove(at: index)

            case let .updatePlayerName(id, name):
                guard let index = setupPlayers.firstIndex(where: { $0.id == id }) else { return }
                setupPlayers[index].name = name

            case let .updatePlayerColor(id, color):
                guard let index = setupPlayers.firstIndex(where: { $0.id == id }) else { return }
                setupPlayers[index].color = color

            case let .updatePlayerSymbol(id, symbol):
                guard let index = setupPlayers.firstIndex(where: { $0.id == id }) else { return }
                setupPlayers[index].symbol = symbol

            case let .setOptimisticPlacement(placement):
                // Set only by the container at the moment we start optimism (before submit).
                optimisticPlacement = placement

            case let .clearOptimisticPlacement(commandID):
                // Clear only when we observe the authoritative commit/reject for the same commandID.
                guard optimisticPlacement?.commandID == commandID else { return }
                optimisticPlacement = nil

            case .clearOptimisticPlacementAll:
                optimisticPlacement = nil

            case let .setPendingMeepleActionCommand(command):
                pendingMeepleActionCommand = command

            case let .clearPendingMeepleActionCommand(commandID):
                guard pendingMeepleActionCommand?.commandID == commandID else { return }
                pendingMeepleActionCommand = nil

            case .clearPendingMeepleActionCommandAll:
                pendingMeepleActionCommand = nil

            case let .setHotseatRestoreInProgress(inProgress):
                isHotseatRestoreInProgress = inProgress

            case .resetToSetup:
                tiles = []
                boardSnapshot = .init()
                phase = .setup
                deckState = .init()
                currentTile = nil
                draftRotation = .degrees0
                placementMessage = nil
                optimisticPlacement = nil
                pendingMeepleActionCommand = nil
                meepleOptions = nil
                isShamanSelectionActive = false
                meepleHighlights = .empty
                topology = nil
                topologyRevision = 0
                lastScoreEvent = nil
                scoreDeltas = [:]
                deltaTasks.values.forEach { $0.cancel() }
                deltaTasks.removeAll()
                players = []
                activePlayerIndex = 0
                bonusStatus = nil
                logs = []
                finalAwardFeatures.removeAll()
                lastMoveDescription = nil
                lastHuntingTrapSummary = nil
                lastMovesHighlights = .empty
                acknowledgedMoveGroupIDByViewer = [:]
                setupPlayers = PlayerConfig.defaultSetup
                focusCoordinate = nil
                isHotseatRestoreInProgress = false
                isHUDVisible = false
            }
        }

        /// Multiplayer rotate/undo acknowledgements can arrive before `GameLoopSaga` publishes board changes.
        /// Keep the pending-command lock active until the authoritative board snapshot reflects the command.
        private func resolvePendingMeepleActionCommandIfAuthoritativeStateCaughtUp() {
            guard let pendingMeepleActionCommand else { return }

            switch pendingMeepleActionCommand.kind {
            case let .rotate(coordinate, rotation):
                guard phase == .meepleAction else { return }
                guard let tile = boardSnapshot.tile(at: coordinate) else { return }
                guard tile.instance.rotation == rotation else { return }
                self.pendingMeepleActionCommand = nil

            case let .undo(coordinate):
                guard boardSnapshot.tile(at: coordinate) == nil else { return }
                self.pendingMeepleActionCommand = nil
            }
        }

        func cleanup() async {
            tiles = []
            boardSnapshot = .init()
            phase = .setup
            deckState = .init()
            currentTile = nil
            draftRotation = .degrees0
            placementMessage = nil
            optimisticPlacement = nil
            pendingMeepleActionCommand = nil
            meepleOptions = nil
            isShamanSelectionActive = false
            meepleHighlights = .empty
            topology = nil
            topologyRevision = 0
            lastScoreEvent = nil
            scoreDeltas = [:]
            deltaTasks.values.forEach { $0.cancel() }
            deltaTasks.removeAll()
            players = []
            activePlayerIndex = 0
            bonusStatus = nil
            logs = []
            finalAwardFeatures.removeAll()
            lastMoveDescription = nil
            lastHuntingTrapSummary = nil
            lastMovesHighlights = .empty
            acknowledgedMoveGroupIDByViewer = [:]
            setupPlayers = PlayerConfig.defaultSetup
            isHotseatRestoreInProgress = false
        }

        private func rebuildTiles(from map: [Coordinate: BoardTile]) async {
            let sorted = await sorter.sorted(from: map)
            var set = OrderedIDSet<RenderableTile>()
            for item in sorted { set.append(item) }
            tiles = set
        }

        static func renderOrder(_ lhs: RenderableTile, _ rhs: RenderableTile) -> Bool {
            let a = lhs.coordinate
            let b = rhs.coordinate
            if a.y == b.y { return a.x < b.x }
            return a.y > b.y
        }

        func tile(for coordinate: Coordinate) -> BoardTile? {
            tiles[id: coordinate]?.tile
        }

        private func mapCategory(_ category: GameLogCategory) -> LogEntry.LogCategory {
            switch category {
            case .placement: return .placement
            case .meeple: return .meeple
            case .scoring: return .scoring
            case .system: return .system
            }
        }

        private func mapColor(_ player: PlayerColor?) -> Color {
            guard let player = player else { return .gray }
            switch player {
            case .yellow: return .yellow
            case .red: return .red
            case .green: return .green
            case .blue: return .blue
            case .violet: return .purple
            }
        }

        private func registerDelta(_ delta: Int, for player: PlayerColor) {
            scoreDeltas[player, default: 0] += delta
            deltaTasks[player]?.cancel()
            deltaTasks[player] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await MainActor.run {
                    self?.scoreDeltas[player] = nil
                    self?.deltaTasks[player]?.cancel()
                    self?.deltaTasks[player] = nil
                }
            }
        }

        func cycleLastMoveHighlightMode() {
            lastMoveHighlightMode = lastMoveHighlightMode.next
        }

        func acknowledgeLastMoves(for viewer: PlayerColor?) {
            guard let viewer else { return }
            let latest = lastMovesHighlights.latestMoveGroupID
            guard latest > 0 else { return }
            acknowledgedMoveGroupIDByViewer[viewer] = latest
        }

        func acknowledgedMoveGroupID(for viewer: PlayerColor?) -> Int {
            guard let viewer else { return 0 }
            return acknowledgedMoveGroupIDByViewer[viewer] ?? 0
        }
    }
}

extension UI.GameBoard {
    @MainActor
    struct Module: Relux.Module {
        let states: [any Relux.AnyState]
        let sagas: [any Relux.Saga] = []

        init() {
            self.states = [GameBoardState()]
        }
    }
}
