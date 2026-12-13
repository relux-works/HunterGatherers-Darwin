import Foundation
import Relux
import HunterGatherersCore

public actor GameLoopSaga: Relux.Saga {
    private struct PendingMoveDescription {
        let player: PlayerColor
        let tile: MoveDescription.TileDescriptor
        let coordinate: Coordinate
    }

    /// Animals removed from the board by a hunting trap. Keyed by stable coordinates so
    /// the removal can be re-applied after topology rebuilds (which restore tile assets).
    private struct ScavengeRecord {
        let center: Coordinate
        let contributions: [HuntingTrapResult.Contribution]
    }

    /// Points granted by an immediate special action (logboat/hunting trap) for the most
    /// recent placement, so undoing that placement can take them back.
    private struct ImmediateBonusRecord {
        let coordinate: Coordinate
        let player: PlayerColor
        let points: Int
    }

    private var definitions: [TileDefinition.ID: TileDefinition] = [:]
    private var deck: TileDeckSet = .init(startTileID: "", regularDeck: [], menhirDeck: [])
    private var ruleset: GameRuleset = .classic
    private var hasFinalized = false
    private var board: BoardSnapshot = .init()
    private var activePlayerIndex: Int = 0
    private var currentTile: TileDefinition?
    private var currentRotation: Rotation = .degrees0
    private var scoredFeatures: Set<FeatureID> = []
    private var playerCount: Int = 1
    private var players: [Player] = []
    private var pendingClosedFeatures: [FeatureID] = []
    private var currentMeepleOptions: MeeplePlacementOptions?
    private var currentMeepleHighlights: MeepleHighlights?
    private var lastPlacedTile: BoardTile?
    private var isBonusTurn: Bool = false
    private var menhirBonusPending: Bool = false
    private var lastMovesHighlights: LastMovesHighlights = .empty
    private var lastMovesSeq: Int = 0
    private var lastMovesGroupID: Int = 0
    private var currentTurnMoveGroupID: Int?
    private var pendingMenhirMoveGroupID: Int?
    private var totalRegularCount: Int = 0
    private var totalMenhirCount: Int = 0
    private var placedRegularCount: Int = 0
    private var shouldFinalizeAfterMeeple: Bool = false
    private var currentTurnStartPlayer: PlayerColor?
    private var currentTurnStartScore: Int = 0
    private var pendingMoveDescription: PendingMoveDescription?
    private var pendingMeepleAction: MoveDescription.MeepleAction = .none
    private var scavengeRecords: [ScavengeRecord] = []
    private var lastImmediateBonus: ImmediateBonusRecord?
    private var pendingShamanReturn: PieceOccupant?
    private var shamanUsedThisTurn: Bool = false
    private var placementMessageToken: Int = 0

    private let placementValidator: PlacementValidator
    private let topologyManager: TopologyManager
    private let scorer: FeatureScorer
    private let menhirResolver: MenhirActionResolver
    private let finalScorer: FinalScorer

    private var _injectedDispatcher: Relux.Dispatcher?

    public func injectDispatcher(_ dispatcher: Relux.Dispatcher) {
        self._injectedDispatcher = dispatcher
    }

    public var dispatcher: Relux.Dispatcher {
        get async {
            if let d = _injectedDispatcher { return d }
            return await Relux.shared.dispatcher
        }
    }

    public init(
        placementValidator: PlacementValidator = .init(),
        topologyManager: TopologyManager = .init(),
        scorer: FeatureScorer = .init(),
        menhirResolver: MenhirActionResolver = .init(),
        finalScorer: FinalScorer = .init()
    ) {
        self.placementValidator = placementValidator
        self.topologyManager = topologyManager
        self.scorer = scorer
        self.menhirResolver = menhirResolver
        self.finalScorer = finalScorer
    }

    public func apply(_ effect: any Relux.Effect) async {
        guard let effect = effect as? GameEffect else { return }
        switch effect {
        case let .startGame(setup):
            await startGame(setup)
        case .drawTile:
            await drawNextTile()
        case let .setDraftRotation(rotation):
            await setDraftRotation(rotation)
        case let .commitTurn(request):
            await commitTurn(request)
        case let .placeTile(request):
            await placeTile(request)
        case let .rotateCommittedTile(request):
            await rotateCommittedTile(request)
        case .undoCommittedTilePlacement:
            await undoCommittedTilePlacement()
        case let .placeMeeple(request):
            await placeMeeple(request)
        case let .placeHut(request):
            await placeHut(request)
        case .passMeepleAction:
            // A stray pass (duplicated multiplayer command, corrupted replay) outside the
            // meeple phase would advance the turn and destroy the in-hand tile.
            guard currentMeepleOptions != nil else { return }
            pendingMeepleAction = .pass
            await resolveMeeplePhase()
        case let .returnMeeple(target):
            await returnMeeple(target)
#if DEBUG
        case let .debugForceBonus(tile, isBonus):
            currentTile = tile
            isBonusTurn = isBonus
            let deckState = currentDeckState()
            await actions {
                GameAction.setDeckState(deckState)
            }
#endif
        }
    }

    private func startGame(_ setup: GameSetup) async {
        board = .init()
        scoredFeatures.removeAll()
        pendingClosedFeatures.removeAll()
        currentTile = nil
        currentMeepleOptions = nil
        currentMeepleHighlights = nil
        lastPlacedTile = nil
        isBonusTurn = false
        menhirBonusPending = false
        lastMovesHighlights = .empty
        lastMovesSeq = 0
        lastMovesGroupID = 0
        currentTurnMoveGroupID = nil
        pendingMenhirMoveGroupID = nil
        placedRegularCount = 0
        shouldFinalizeAfterMeeple = false
        currentTurnStartPlayer = nil
        currentTurnStartScore = 0
        pendingMoveDescription = nil
        pendingMeepleAction = .none
        scavengeRecords.removeAll()
        lastImmediateBonus = nil
        pendingShamanReturn = nil
        shamanUsedThisTurn = false
        placementMessageToken += 1
        let deduplicated = deduplicateDefinitions(setup.tileDefinitions)
        definitions = deduplicated.lookup
        hasFinalized = false
        ruleset = setup.ruleset
        deck = setup.decks
        totalRegularCount = deck.regularDeck.count
        totalMenhirCount = deck.menhirDeck.count
        activePlayerIndex = 0
        players = setup.players
        for index in players.indices { players[index].winterCamp = nil }
        playerCount = max(1, players.count)
        currentRotation = .degrees0
        await topologyManager.reset()

        if !deduplicated.duplicates.isEmpty {
            let list = deduplicated.duplicates.joined(separator: ", ")
            await actions {
                GameAction.log(.init(category: .system, message: "Duplicate tile IDs detected", detail: list))
            }
        }

        if let startDefinition = definitions[deck.startTileID] {
            let startInstance = TileInstance(
                definitionID: startDefinition.id,
                coordinate: setup.startCoordinate,
                rotation: .degrees0
            )
            let startBoardTile = BoardTile(instance: startInstance, definition: startDefinition)
            let snapshot = await topologyManager.integrate(tile: startBoardTile, board: board)
            board.place(startBoardTile)
            let boardCopy = board
            await actions {
                GameAction.updateBoard(boardCopy)
                GameAction.updateTopology(snapshot)
            }
        } else {
            let startTileID = deck.startTileID
            await actions {
                GameAction.log(.init(category: .system, message: "Start tile not found", detail: startTileID))
            }
        }

        let initialDeckState = currentDeckState()
        let activeIndex = activePlayerIndex
        await actions {
            GameAction.setPlayers(setup.players)
            GameAction.setActivePlayerIndex(activeIndex)
            GameAction.setPhase(.draft)
            GameAction.setDeckState(initialDeckState)
            GameAction.setLastMoveDescription(nil)
            GameAction.setLastHuntingTrapSummary(nil)
            GameAction.setLastMovesHighlights(.empty)
            GameAction.setMeepleOptions(nil)
            GameAction.setMeepleHighlights(.empty)
            GameAction.setBonusStatus(nil)
            GameAction.setPlacementMessage(nil)
            GameAction.setScoredFeatures([])
        }

        await drawNextTile()
    }

    private func drawNextTile() async {
        // A draw while a tile is already in hand would silently replace (destroy) it.
        guard !hasFinalized, currentTile == nil else { return }
        let totalAttempts = isBonusTurn ? deck.menhirDeck.count : (deck.regularDeck.count + deck.menhirDeck.count)
        var remainingAttempts = totalAttempts
        while remainingAttempts > 0 {
            guard let candidate = popNextTile() else {
                break
            }

            if placementValidator.hasAnyLegalPlacement(definition: candidate, on: board) {
                currentTile = candidate
                currentRotation = .degrees0
                if players.indices.contains(activePlayerIndex) {
                    currentTurnStartPlayer = players[activePlayerIndex].id
                    currentTurnStartScore = players[activePlayerIndex].score
                } else {
                    currentTurnStartPlayer = nil
                    currentTurnStartScore = 0
                }
                pendingMoveDescription = nil
                pendingMeepleAction = .none
                let deckState = currentDeckState()
                if isBonusTurn {
                    // Keep the "Bonus turn!" prompt visible while the menhir tile is in hand.
                    await actions {
                        GameAction.setCurrentTile(candidate)
                        GameAction.setDeckState(deckState)
                        GameAction.setPhase(.placement)
                        GameAction.setDraftRotation(.degrees0)
                    }
                } else {
                    await actions {
                        GameAction.setCurrentTile(candidate)
                        GameAction.setDeckState(deckState)
                        GameAction.setPhase(.placement)
                        GameAction.setDraftRotation(.degrees0)
                        GameAction.setPlacementMessage(nil)
                    }
                }
                return
            } else {
                // No legal placement: requeue the tile to the bottom of its deck and try next.
                requeue(tile: candidate)
                remainingAttempts -= 1
            }
        }
        if isBonusTurn {
            placementMessageToken += 1
            await actions {
                GameAction.setPlacementMessage("No legal Menhir placements. Bonus turn forfeited.")
                GameAction.setBonusStatus(nil)
            }
            isBonusTurn = false
            menhirBonusPending = false
            pendingMenhirMoveGroupID = nil
            await advanceTurn()
        } else {
            await showPlacementMessage("No legal moves remain. Ending game.")
            await startFinalScoring(rotateActivePlayer: false)
        }
    }

    private func setDraftRotation(_ rotation: Rotation) async {
        guard currentTile != nil else { return }
        currentRotation = rotation
        await actions {
            GameAction.setDraftRotation(rotation)
        }
    }

    private func commitTurn(_ request: TurnCommitRequest) async {
        if currentTile != nil {
            await placeTile(.init(coordinate: request.coordinate, rotation: request.rotation))
            guard currentMeepleOptions != nil else {
                // No follower action was available for this placement, or placement failed.
                return
            }
        } else {
            guard currentMeepleOptions != nil else {
                await showPlacementMessage("No meeple action pending.")
                return
            }
            guard lastPlacedTile?.instance.coordinate == request.coordinate else {
                await showPlacementMessage("Meeple action must target the current tile.")
                return
            }
            if lastPlacedTile?.instance.rotation != request.rotation {
                await rotateCommittedTile(.init(coordinate: request.coordinate, rotation: request.rotation))
                guard lastPlacedTile?.instance.rotation == request.rotation else { return }
            }
        }

        switch request.pieceAction {
        case .pass:
            pendingMeepleAction = .pass
            await resolveMeeplePhase()
        case let .placeMeeple(featureID, pose, connectionID):
            await placeMeeple(.init(
                featureID: featureID,
                pose: pose,
                coordinate: request.coordinate,
                connectionID: connectionID
            ))
        case let .placeHut(featureID, connectionID):
            await placeHut(.init(
                featureID: featureID,
                coordinate: request.coordinate,
                connectionID: connectionID
            ))
        }
    }

    private func placeTile(_ request: TilePlacementRequest) async {
        guard let definition = currentTile else {
            await showPlacementMessage("Draw a tile before placing.")
            return
        }

        let isBonus = currentDeckState().isBonusTurn
        if isBonus && definition.deck != .menhir {
            await showPlacementMessage("Cannot play a regular tile during a bonus turn.")
            return
        }
        if !isBonus && definition.deck == .menhir {
            await showPlacementMessage("Cannot play a Menhir tile during a regular turn.")
            return
        }

        if !board.isEmpty, board.neighbors(of: request.coordinate).isEmpty {
            await showPlacementMessage("Tile must be placed adjacent to existing tiles.")
            return
        }

        let validation = placementValidator.validate(
            definition: definition,
            at: request.coordinate,
            rotation: request.rotation,
            on: board
        )

        guard validation.isValid else {
            await showPlacementMessage(placementMessage(for: validation.errors))
            return
        }

        let rotation = request.rotation

        // Claim the in-hand tile before the first suspension point: a reentrant duplicate
        // placeTile (double-tap, racing multiplayer command) must fail the currentTile guard
        // instead of validating against a board that doesn't contain this tile yet.
        currentTile = nil
        currentRotation = .degrees0
        lastImmediateBonus = nil

        let instance = TileInstance(
            definitionID: definition.id,
            coordinate: request.coordinate,
            rotation: rotation
        )
        let boardTile = BoardTile(instance: instance, definition: definition)
        await logSlotNotation(for: boardTile)
        let topologySnapshot = await topologyManager.integrate(tile: boardTile, board: board)
        board.place(boardTile)

        if players.indices.contains(activePlayerIndex) {
            let player = players[activePlayerIndex].id
            let kind: LastMoveHighlightKind = definition.deck == .menhir ? .menhir : .regular
            let groupID: Int
            switch kind {
            case .regular:
                lastMovesGroupID += 1
                groupID = lastMovesGroupID
                currentTurnMoveGroupID = groupID
            case .menhir:
                if let pending = pendingMenhirMoveGroupID {
                    groupID = pending
                } else {
                    lastMovesGroupID += 1
                    groupID = lastMovesGroupID
                    currentTurnMoveGroupID = groupID
                }
            }

            lastMovesSeq += 1
            let highlight = LastMoveTileHighlight(
                player: player,
                coordinate: request.coordinate,
                kind: kind,
                moveGroupID: groupID,
                seq: lastMovesSeq
            )

            var highlights = lastMovesHighlights.byPlayer[player, default: []]
            switch kind {
            case .regular:
                highlights = [highlight]
            case .menhir:
                highlights = highlights.filter { $0.moveGroupID == groupID }
                highlights.append(highlight)
                if highlights.count > 2 { highlights = Array(highlights.suffix(2)) }
                pendingMenhirMoveGroupID = nil
            }

            lastMovesHighlights.byPlayer[player] = highlights
            lastMovesHighlights.latestMoveGroupID = max(lastMovesHighlights.latestMoveGroupID, groupID)
        }

        if players.indices.contains(activePlayerIndex) {
            pendingMoveDescription = PendingMoveDescription(
                player: players[activePlayerIndex].id,
                tile: tileDescriptor(for: definition),
                coordinate: request.coordinate
            )
        }
        
        // Log placement for user HUD
        if players.indices.contains(activePlayerIndex) {
            let player = players[activePlayerIndex]
            let detail = "Rotation: \(rotation.angle)°"
            let playerName = player.id.rawValue.capitalized
            await actions {
                GameAction.log(.init(
                    category: .placement,
                    message: "\(playerName) placed tile \(definition.id)",
                    detail: detail,
                    relatedPlayer: player.id
                ))
            }
        }

        let boardCopy = board
        let highlightsSnapshot = lastMovesHighlights
        await actions {
            GameAction.updateBoard(boardCopy)
            GameAction.updateTopology(topologySnapshot)
            GameAction.setCurrentTile(nil)
            GameAction.setDraftRotation(.degrees0)
            GameAction.setPlacementMessage(nil)
            GameAction.setLastMovesHighlights(highlightsSnapshot)
        }

        pendingClosedFeatures = topologySnapshot.features.values
            .filter { $0.openConnectors == 0 && !scoredFeatures.contains($0.id) }
            .map(\.id)
        lastPlacedTile = boardTile
        if definition.deck == .regular {
            placedRegularCount += 1
            if placedRegularCount >= totalRegularCount {
                // Last regular tile has been placed; finish after meeple/scoring for this turn.
                shouldFinalizeAfterMeeple = true
            }
        }
        await resolveImmediateActions(tile: boardTile, topology: topologySnapshot)
        await prepareMeeplePhase(tile: boardTile, topology: topologySnapshot)
    }

    private func rotateCommittedTile(_ request: TilePlacementRequest) async {
        guard currentTile == nil else { return }
        guard currentMeepleOptions != nil else {
            await showPlacementMessage("No meeple action pending.")
            return
        }
        guard let placedTile = lastPlacedTile else {
            await showPlacementMessage("No placed tile to rotate.")
            return
        }
        guard placedTile.instance.coordinate == request.coordinate else {
            await showPlacementMessage("Rotation must target the current tile.")
            return
        }
        guard request.rotation != placedTile.instance.rotation else { return }

        var tiles = board.tilesMap
        tiles.removeValue(forKey: request.coordinate)
        let boardWithoutCurrentTile = BoardSnapshot(tiles: tiles)

        let validation = placementValidator.validate(
            definition: placedTile.definition,
            at: request.coordinate,
            rotation: request.rotation,
            on: boardWithoutCurrentTile
        )
        guard validation.isValid else {
            await showPlacementMessage("Cannot rotate tile to this orientation.")
            return
        }

        let rotated = BoardTile(
            instance: TileInstance(
                definitionID: placedTile.definition.id,
                coordinate: request.coordinate,
                rotation: request.rotation
            ),
            definition: placedTile.definition
        )
        var updatedBoard = boardWithoutCurrentTile
        updatedBoard.place(rotated)

        let previousTopology = await topologyManager.snapshot()
        let rebuiltTopology = await rebuildTopology(for: updatedBoard, preserving: previousTopology)

        board = updatedBoard
        lastPlacedTile = rotated
        currentRotation = request.rotation
        pendingClosedFeatures = rebuiltTopology.features.values
            .filter { $0.openConnectors == 0 && !scoredFeatures.contains($0.id) }
            .map(\.id)

        let inventory = players.indices.contains(activePlayerIndex)
            ? players[activePlayerIndex].inventory
            : players.first?.inventory ?? PlayerInventory()
        let options = buildMeeplePlacementOptions(tile: rotated, topology: rebuiltTopology, inventory: inventory)
        let highlights = buildMeepleHighlights(tile: rotated, topology: rebuiltTopology, options: options)
        currentMeepleOptions = options
        currentMeepleHighlights = highlights.anchors.isEmpty ? nil : highlights

        let boardSnapshot = updatedBoard
        let topologySnapshot = rebuiltTopology
        let optionsSnapshot = options
        let highlightsSnapshot = highlights
        let scoredSnapshot = scoredFeatures
        await actions {
            GameAction.syncMeeplePhase(
                board: boardSnapshot,
                topology: topologySnapshot,
                options: optionsSnapshot,
                highlights: highlightsSnapshot
            )
            GameAction.setScoredFeatures(scoredSnapshot)
            GameAction.setPlacementMessage(nil)
        }
    }

    private func undoCommittedTilePlacement() async {
        guard currentTile == nil else { return }
        // Undo is only legal while the meeple phase for the placement is still open;
        // without this, an undo arriving after final scoring resurrects a finished game.
        guard currentMeepleOptions != nil else { return }
        guard let placedTile = lastPlacedTile else { return }

        var tiles = board.tilesMap
        guard tiles.removeValue(forKey: placedTile.instance.coordinate) != nil else { return }

        // Claim before the first suspension point so a reentrant duplicate undo bails out.
        lastPlacedTile = nil
        currentMeepleOptions = nil
        currentMeepleHighlights = nil

        // Take back what this placement's immediate actions granted before rebuilding.
        scavengeRecords.removeAll { $0.center == placedTile.instance.coordinate }
        var revertedBonusPoints = 0
        if let bonus = lastImmediateBonus, bonus.coordinate == placedTile.instance.coordinate {
            if let idx = players.firstIndex(where: { $0.id == bonus.player }) {
                players[idx].score -= bonus.points
                revertedBonusPoints = bonus.points
            }
            lastImmediateBonus = nil
        }

        let updatedBoard = BoardSnapshot(tiles: tiles)
        let previousTopology = await topologyManager.snapshot()
        var rebuiltTopology = await rebuildTopology(for: updatedBoard, preserving: previousTopology)

        // A meeple returned by the shaman this turn goes back on the board: the shaman action
        // belongs to the placement being undone.
        if let returned = pendingShamanReturn {
            if let placement = returned.placement,
               let featureID: FeatureID = {
                   if let connectionID = placement.connectionID {
                       return rebuiltTopology.tileFeatures[placement.coordinate]?[connectionID]
                   }
                   return rebuiltTopology.tileFeatures[placement.coordinate]?.values.first
               }() {
                rebuiltTopology = await topologyManager.occupy(feature: featureID, with: returned)
            }
            if players.indices.contains(activePlayerIndex) {
                switch returned.piece {
                case .tribeMember:
                    players[activePlayerIndex].inventory.meepleCount -= 1
                case .hut:
                    players[activePlayerIndex].inventory.hutCount -= 1
                }
            }
            pendingShamanReturn = nil
            shamanUsedThisTurn = false
        }

        board = updatedBoard
        currentTile = placedTile.definition
        currentRotation = placedTile.instance.rotation
        pendingClosedFeatures.removeAll()
        pendingMoveDescription = nil
        pendingMeepleAction = .none

        if placedTile.definition.deck == .regular {
            placedRegularCount = max(0, placedRegularCount - 1)
            shouldFinalizeAfterMeeple = false
        }

        if players.indices.contains(activePlayerIndex) {
            let player = players[activePlayerIndex].id
            if let groupID = currentTurnMoveGroupID, var highlights = lastMovesHighlights.byPlayer[player] {
                highlights.removeAll { $0.moveGroupID == groupID && $0.coordinate == placedTile.instance.coordinate }
                lastMovesHighlights.byPlayer[player] = highlights
            }
            lastMovesHighlights.latestMoveGroupID = lastMovesHighlights.byPlayer.values
                .flatMap { $0 }
                .map(\.moveGroupID)
                .max() ?? 0
        }
        if placedTile.definition.deck == .menhir {
            // Undoing a bonus menhir tile: keep the triggering regular move's group and restore
            // the pending pairing so re-placing the menhir re-pairs with it (otherwise the
            // regular move's highlight is wiped into a fresh, unpaired group).
            pendingMenhirMoveGroupID = currentTurnMoveGroupID
        } else {
            currentTurnMoveGroupID = nil
            pendingMenhirMoveGroupID = nil
        }

        let boardSnapshot = updatedBoard
        let topologySnapshot = rebuiltTopology
        let highlightsSnapshot = lastMovesHighlights
        let playersSnapshot = players
        let scoredSnapshot = scoredFeatures
        await actions {
            GameAction.updateBoard(boardSnapshot)
            GameAction.updateTopology(topologySnapshot)
            GameAction.setPlayers(playersSnapshot)
            GameAction.setScoredFeatures(scoredSnapshot)
            GameAction.setCurrentTile(placedTile.definition)
            GameAction.setDraftRotation(placedTile.instance.rotation)
            GameAction.setMeepleOptions(nil)
            GameAction.setMeepleHighlights(.empty)
            GameAction.setLastMovesHighlights(highlightsSnapshot)
            GameAction.setLastHuntingTrapSummary(nil)
            GameAction.setPlacementMessage(nil)
            GameAction.setPhase(.placement)
        }

        if revertedBonusPoints > 0 {
            let points = revertedBonusPoints
            await actions {
                GameAction.log(.init(
                    category: .scoring,
                    message: "Undo reverted special tile bonus",
                    detail: "-\(points)"
                ))
            }
        }
    }

    private func rebuildTopology(
        for board: BoardSnapshot,
        preserving previousTopology: TopologySnapshot
    ) async -> TopologySnapshot {
        await topologyManager.reset()

        let orderedTiles = board.tilesMap.values.sorted { lhs, rhs in
            let lc = lhs.instance.coordinate
            let rc = rhs.instance.coordinate
            if lc.y == rc.y { return lc.x < rc.x }
            return lc.y < rc.y
        }

        var progressiveBoard = BoardSnapshot()
        for tile in orderedTiles {
            _ = await topologyManager.integrate(tile: tile, board: progressiveBoard)
            progressiveBoard.place(tile)
        }

        var rebuilt = await topologyManager.snapshot()
        // Re-occupy in a stable order: dictionary traversal differs between processes, and
        // occupant indices travel over the wire (shaman targets) — peers must agree on them.
        let occupants = previousTopology.features.values.flatMap(\.occupants).sorted { lhs, rhs in
            occupantSortKey(lhs) < occupantSortKey(rhs)
        }
        for occupant in occupants {
            guard let placement = occupant.placement else { continue }

            let featureID: FeatureID? = {
                if let connectionID = placement.connectionID {
                    return rebuilt.tileFeatures[placement.coordinate]?[connectionID]
                }
                return rebuilt.tileFeatures[placement.coordinate]?.values.first
            }()

            guard let featureID else { continue }
            rebuilt = await topologyManager.occupy(feature: featureID, with: occupant)
        }

        // Re-integration restores tile assets, resurrecting animals a hunting trap already
        // scavenged. Re-apply the removals; records are keyed by coordinates, which survive
        // feature renumbering. Records whose trap tile left the board (undo) are skipped.
        for record in scavengeRecords where board.tile(at: record.center) != nil {
            for contribution in record.contributions {
                guard let featureID = rebuilt.tileFeatures[contribution.coordinate]?[contribution.connectionID] else { continue }
                var counts: [AnimalType: Int] = [:]
                for animal in contribution.animals {
                    counts[animal, default: 0] += 1
                }
                rebuilt = await topologyManager.removeAnimals(counts, from: featureID)
            }
        }

        // Rebuilding renumbers every FeatureID, so the "already handled" set must be remapped
        // or closed menhir forests re-grant bonus turns and recycled IDs suppress real scoring.
        scoredFeatures = remapFeatureIDs(scoredFeatures, from: previousTopology, to: rebuilt)

        return rebuilt
    }

    private func occupantSortKey(_ occupant: PieceOccupant) -> (Int, Int, Int, String, String) {
        let coordinate = occupant.placement?.coordinate
        let connection = occupant.placement?.connectionID ?? -1
        let piece: String
        switch occupant.piece {
        case let .tribeMember(pose): piece = "tribe-\(pose.rawValue)"
        case .hut: piece = "hut"
        }
        return (coordinate?.y ?? Int.min, coordinate?.x ?? Int.min, connection, occupant.player.rawValue, piece)
    }

    private func remapFeatureIDs(
        _ ids: Set<FeatureID>,
        from previous: TopologySnapshot,
        to rebuilt: TopologySnapshot
    ) -> Set<FeatureID> {
        guard !ids.isEmpty else { return [] }
        var remapped: Set<FeatureID> = []
        for (coordinate, connectionMap) in previous.tileFeatures {
            guard let rebuiltMap = rebuilt.tileFeatures[coordinate] else { continue }
            for (connectionID, featureID) in connectionMap where ids.contains(featureID) {
                if let newID = rebuiltMap[connectionID] {
                    remapped.insert(newID)
                }
            }
        }
        return remapped
    }

    private func recordLastMoveDescriptionIfPossible() async {
        guard let pending = pendingMoveDescription else { return }

        let endScore: Int = {
            guard let idx = players.firstIndex(where: { $0.id == pending.player }) else { return currentTurnStartScore }
            return players[idx].score
        }()

        let startScore: Int = {
            guard currentTurnStartPlayer == pending.player else { return endScore }
            return currentTurnStartScore
        }()

        let delta = max(0, endScore - startScore)
        let description = MoveDescription(
            player: pending.player,
            tile: pending.tile,
            coordinate: pending.coordinate,
            meepleAction: pendingMeepleAction,
            scoreDelta: delta
        )

        self.pendingMoveDescription = nil
        pendingMeepleAction = .none

        await actions {
            GameAction.setLastMoveDescription(description)
        }
    }

    private func tileDescriptor(for definition: TileDefinition) -> MoveDescription.TileDescriptor {
        if definition.deck == .menhir {
            return .menhir
        }

        switch definition.special {
        case .logboat:
            return .logboat
        case .huntingTrap:
            return .huntingTrap
        case .shaman:
            return .shaman
        case .wildfire:
            return .wildfire
        case .pitTrap:
            return .pitTrap
        case .raft:
            return .raft
        case .mushrooms:
            return .mushrooms
        case .none:
            break
        }

        if definition.connections.contains(where: { $0.featureType.isRiver }) {
            return .river
        }

        if definition.connections.contains(where: { $0.featureType == .forest }) {
            return .forest
        }

        if definition.connections.contains(where: { $0.featureType == .grassland }) {
            return .grassland
        }

        return .unknown
    }

    private func advanceTurn() async {
        let enteringBonusTurn = menhirBonusPending
        if menhirBonusPending {
            // Enter bonus mode without rotating the active player.
            isBonusTurn = true
        } else if isBonusTurn {
            // Bonus turn just finished; rotate to next player.
            isBonusTurn = false
            activePlayerIndex = (activePlayerIndex + 1) % playerCount
        } else {
            activePlayerIndex = (activePlayerIndex + 1) % playerCount
        }
        let index = activePlayerIndex
        lastPlacedTile = nil
        currentMeepleOptions = nil
        lastImmediateBonus = nil
        pendingShamanReturn = nil
        shamanUsedThisTurn = false
        let deckState = currentDeckState()
        if enteringBonusTurn {
            // Keep the bonus banner alive for the bonus turn it announces; it is cleared
            // when the bonus turn finishes or is forfeited.
            await actions {
                GameAction.setActivePlayerIndex(index)
                GameAction.setPhase(.draft)
                GameAction.setDeckState(deckState)
            }
        } else {
            await actions {
                GameAction.setActivePlayerIndex(index)
                GameAction.setPhase(.draft)
                GameAction.setDeckState(deckState)
                GameAction.setBonusStatus(nil)
            }
        }
        await drawNextTile()
    }

    private func popNextTile() -> TileDefinition? {
        if menhirBonusPending {
            menhirBonusPending = false
            isBonusTurn = true
        }

        if isBonusTurn {
            // Skip deck IDs with no matching definition (a data inconsistency) rather than
            // treating a missing definition as deck exhaustion, which would end the game early.
            while !deck.menhirDeck.isEmpty {
                let menhirID = deck.menhirDeck.removeFirst()
                if let definition = definitions[menhirID] { return definition }
            }
            return nil
        }

        while !deck.regularDeck.isEmpty {
            let nextID = deck.regularDeck.removeFirst()
            if let definition = definitions[nextID] { return definition }
        }
        return nil
    }

    private func requeue(tile: TileDefinition) {
        switch tile.deck {
        case .menhir:
            deck.menhirDeck.append(tile.id)
        case .regular, .start:
            deck.regularDeck.append(tile.id)
        }
    }

    private func currentDeckState() -> DeckState {
        DeckState(
            regularDeckCount: deck.regularDeck.count,
            menhirDeckCount: deck.menhirDeck.count,
            regularTotalCount: totalRegularCount,
            menhirTotalCount: totalMenhirCount,
            isBonusTurn: isBonusTurn || menhirBonusPending
        )
    }

    // MARK: - Debug helpers

    private func logSlotNotation(for tile: BoardTile) async {
#if DEBUG
        guard ProcessInfo.processInfo.environment["TUNDRA_DEVELOPER_TOOLS"] == "1" else { return }
        let rotation = tile.instance.rotation
        let connectionLines = tile.definition.connections.map { connection -> String in
            let slots = resolveSlots(connection, rotation: rotation).sorted { $0.rawValue < $1.rawValue }
            let slotList = slots.map(slotKeyword).joined(separator: ", ")
            return "[\(connection.id)] \(connection.featureType): \(slotList)"
        }.joined(separator: " | ")

        let message = "[Tile] \(tile.definition.id) @ \(tile.instance.coordinate) rot=\(rotation.angle)° -> \(connectionLines)"
        await actions {
            GameAction.log(.init(category: .system, message: "Debug Slot Info", detail: message))
        }
#endif
    }

    private func resolveSlots(_ connection: TileConnection, rotation: Rotation) -> [EdgeSlot] {
        let base = connection.slots.isEmpty
            ? connection.cardinalDirections.compactMap { $0.centerSlot }
            : connection.slots
        return base.map { $0.rotated(by: rotation) }
    }

    private func slotKeyword(_ slot: EdgeSlot) -> String {
        switch slot {
        case .nLeft: return "N_LEFT"
        case .nCenter: return "N_CENTER"
        case .nRight: return "N_RIGHT"
        case .eLeft: return "E_LEFT"
        case .eCenter: return "E_CENTER"
        case .eRight: return "E_RIGHT"
        case .sLeft: return "S_LEFT"
        case .sCenter: return "S_CENTER"
        case .sRight: return "S_RIGHT"
        case .wLeft: return "W_LEFT"
        case .wCenter: return "W_CENTER"
        case .wRight: return "W_RIGHT"
        }
    }

    private func prepareMeeplePhase(tile: BoardTile, topology: TopologySnapshot) async {
        let inventory = players.indices.contains(activePlayerIndex)
            ? players[activePlayerIndex].inventory
            : players.first?.inventory ?? PlayerInventory()
        let options = buildMeeplePlacementOptions(tile: tile, topology: topology, inventory: inventory)
        let highlights = buildMeepleHighlights(tile: tile, topology: topology, options: options)
        currentMeepleOptions = options
        currentMeepleHighlights = highlights.anchors.isEmpty ? nil : highlights

        guard options.hasActions else {
            currentMeepleHighlights = nil
            await actions {
                GameAction.setMeepleOptions(nil)
                GameAction.setMeepleHighlights(.empty)
            }
            await resolveMeeplePhase()
            return
        }

        await actions {
            GameAction.setMeepleOptions(options)
            GameAction.setMeepleHighlights(highlights)
            GameAction.setPhase(.meepleAction)
        }
    }

    private func resolveMeeplePhase() async {
        currentMeepleOptions = nil
        currentMeepleHighlights = nil
        await actions {
            GameAction.setMeepleOptions(nil)
            GameAction.setMeepleHighlights(.empty)
            GameAction.setPlacementMessage(nil)
            GameAction.setPhase(.scoring)
        }
        await scorePendingFeatures()
        await recordLastMoveDescriptionIfPossible()
        
        if menhirBonusPending {
            await advanceTurn()
            return
        }

        if shouldFinalizeAfterMeeple {
            shouldFinalizeAfterMeeple = false
            await startFinalScoring()
        } else {
            await advanceTurn()
        }
    }

    private func scorePendingFeatures() async {
        guard !pendingClosedFeatures.isEmpty else { return }
        let topologySnapshot = await topologyManager.snapshot()
        var scoredNow: Set<FeatureID> = []
        var menhirClosedNow: Set<FeatureID> = []
        var inventoryChanged = false
        var latestTopologySnapshot: TopologySnapshot?
        var menhirTriggered = false

        for featureID in pendingClosedFeatures {
            guard let feature = topologySnapshot.features[featureID] else { continue }

            // Menhir Bonus Check: Triggers on completion, regardless of occupancy
            if feature.type == .forest && feature.hasMenhir {
                menhirTriggered = true
                // Forests can close with no scoring outcome (e.g. no meeple). Mark as handled
                // so it never re-triggers bonus on subsequent turns.
                menhirClosedNow.insert(feature.id)
            }

            // Scoring Check: Requires occupancy (majority)
            if let outcome = scorer.score(feature: feature, topology: topologySnapshot) {
                scoredNow.insert(feature.id)
                for assignment in outcome.assignments {
                    if let idx = players.firstIndex(where: { $0.id == assignment.player }) {
                        players[idx].score += assignment.points
                    }
                    await actions {
                        GameAction.applyScore(player: assignment.player, delta: assignment.points)
                    }
                }
                let event = ScoreEvent(
                    featureID: outcome.featureID,
                    featureType: outcome.featureType,
                    totalPoints: outcome.totalPoints,
                    winners: outcome.winners
                )
                await actions {
                    GameAction.didScoreFeature(event)
                    GameAction.log(.init(
                        category: .scoring,
                        message: "Scored \(outcome.totalPoints) on \(outcome.featureType)",
                        detail: "Winners: \(outcome.winners.map { $0.rawValue }.joined(separator: ", "))"
                    ))
                }

                if outcome.shouldReturnMeeples {
                    let returnableMeeples = feature.occupants.filter { occupant in
                        if case .tribeMember = occupant.piece { return true }
                        return false
                    }
                    if !returnableMeeples.isEmpty {
                        for occupant in returnableMeeples {
                            guard let idx = players.firstIndex(where: { $0.id == occupant.player }) else { continue }
                            players[idx].inventory.meepleCount += 1
                            inventoryChanged = true
                        }
                        latestTopologySnapshot = await topologyManager.clearTribeMembers(feature: feature.id)
                    }
                }
                
                // Show info message only if we participated in the scoring but didn't get a Menhir
                if feature.type == .forest && !feature.hasMenhir {
                    await showPlacementMessage("Forest completed. No Menhir present.")
                    let token = placementMessageToken
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        await self?.clearPlacementMessage(ifTokenMatches: token)
                    }
                }
            }
        }

        pendingClosedFeatures.removeAll()

        if let snapshot = latestTopologySnapshot {
            await actions {
                GameAction.updateTopology(snapshot)
            }
        }

        if inventoryChanged {
            let updatedPlayers = players
            await actions {
                GameAction.setPlayers(updatedPlayers)
            }
        }

        let handledNow = scoredNow.union(menhirClosedNow)
        if !handledNow.isEmpty {
            scoredFeatures.formUnion(handledNow)
            let scoredBatch = handledNow
            await actions {
                GameAction.markFeaturesScored(scoredBatch)
            }
        }

        await handleMenhirBonus(triggered: menhirTriggered)
    }

    private func placeMeeple(_ request: MeeplePlacementRequest) async {
        guard let options = currentMeepleOptions else {
            await showPlacementMessage("No meeple action pending.")
            return
        }

        // Ensure we are placing on the tile that was just placed in this turn.
        guard let lastPlaced = lastPlacedTile, lastPlaced.instance.coordinate == request.coordinate else {
            await showPlacementMessage("Can only place meeple on the current tile.")
            return
        }

        guard options.meepleTargets.contains(where: { $0.id == request.featureID && $0.pose == request.pose }) else {
            await showPlacementMessage("Cannot place on that feature.")
            return
        }

        guard options.tileCoordinate == request.coordinate else {
            await showPlacementMessage("Meeple must be placed on the current tile.")
            return
        }

        guard let highlights = currentMeepleHighlights,
              highlights.anchors.first(where: {
                  guard $0.connectionID == request.connectionID, $0.featureID == request.featureID else { return false }
                  if case let .meeple(pose) = $0.kind, pose == request.pose { return true }
                  return false
              }) != nil else {
            await showPlacementMessage("Invalid meeple anchor.")
            return
        }

        guard players.indices.contains(activePlayerIndex) else { return }
        guard players[activePlayerIndex].inventory.meepleCount > 0 else {
            await showPlacementMessage("No meeples remaining.")
            return
        }

        pendingMeepleAction = .placedMeeple

        // Claim the meeple phase before the first suspension point so a reentrant duplicate
        // placeMeeple cannot occupy twice and drive the inventory negative.
        currentMeepleOptions = nil
        currentMeepleHighlights = nil

        let placement = PiecePlacement(coordinate: request.coordinate, connectionID: request.connectionID)
        let occupant = PieceOccupant(player: players[activePlayerIndex].id, piece: .tribeMember(request.pose), placement: placement)
        let snapshot = await topologyManager.occupy(feature: request.featureID, with: occupant)
        players[activePlayerIndex].inventory.meepleCount -= 1

        let updatedPlayers = players
        let player = players[activePlayerIndex]
        let playerName = player.id.rawValue.capitalized
        await actions {
            GameAction.setPlayers(updatedPlayers)
            GameAction.updateTopology(snapshot)
            GameAction.setPlacementMessage(nil)
            GameAction.log(.init(
                category: .meeple,
                message: "\(playerName) placed Meeple",
                detail: "On feature \(request.featureID)",
                relatedPlayer: player.id
            ))
        }

        await resolveMeeplePhase()
    }

    private func placeHut(_ request: HutPlacementRequest) async {
        guard let options = currentMeepleOptions else {
            await showPlacementMessage("No meeple action pending.")
            return
        }

        // Ensure we are placing on the tile that was just placed in this turn.
        guard let lastPlaced = lastPlacedTile, lastPlaced.instance.coordinate == request.coordinate else {
            await showPlacementMessage("Can only place hut on the current tile.")
            return
        }

        guard options.hutTargets.contains(where: { $0.id == request.featureID }) else {
            await showPlacementMessage("Cannot place a hut there.")
            return
        }

        guard options.tileCoordinate == request.coordinate else {
            await showPlacementMessage("Hut must be placed on the current tile.")
            return
        }

        guard let highlights = currentMeepleHighlights,
              highlights.anchors.contains(where: {
                  guard $0.connectionID == request.connectionID, $0.featureID == request.featureID else { return false }
                  if case .hut = $0.kind { return true }
                  return false
              }) else {
            await showPlacementMessage("Invalid hut anchor.")
            return
        }

        guard players.indices.contains(activePlayerIndex) else { return }
        guard players[activePlayerIndex].inventory.hutCount > 0 else {
            await showPlacementMessage("No huts remaining.")
            return
        }

        pendingMeepleAction = .placedHut

        // Claim the meeple phase before the first suspension point (see placeMeeple).
        currentMeepleOptions = nil
        currentMeepleHighlights = nil

        let placement = PiecePlacement(coordinate: request.coordinate, connectionID: request.connectionID)
        let occupant = PieceOccupant(player: players[activePlayerIndex].id, piece: .hut, placement: placement)
        let snapshot = await topologyManager.occupy(feature: request.featureID, with: occupant)
        players[activePlayerIndex].inventory.hutCount -= 1
        if ruleset == .tundra, players[activePlayerIndex].winterCamp == nil {
            players[activePlayerIndex].winterCamp = request.coordinate
        }

        let updatedPlayers = players
        let player = players[activePlayerIndex]
        let playerName = player.id.rawValue.capitalized
        await actions {
            GameAction.setPlayers(updatedPlayers)
            GameAction.updateTopology(snapshot)
            GameAction.setPlacementMessage(nil)
            GameAction.log(.init(
                category: .meeple,
                message: "\(playerName) placed Hut",
                detail: "On river system \(request.featureID)",
                relatedPlayer: player.id
            ))
        }

        await resolveMeeplePhase()
    }

    private func returnMeeple(_ target: ShamanTarget) async {
        guard let options = currentMeepleOptions else { return }
        guard options.shamanTargets.contains(where: { $0.id == target.id }) else { return }
        // The shaman returns exactly one meeple per placement. The flag also claims the
        // action before the first suspension point (actor reentrancy guard).
        guard !shamanUsedThisTurn else { return }
        shamanUsedThisTurn = true

        // Occupant indices captured in the options can go stale (topology rebuilds reorder
        // occupants), so remove by identity and only refund when something was removed.
        let (snapshot, removed) = await topologyManager.removeFirstOccupant(
            feature: target.featureID,
            player: target.player,
            piece: target.piece
        )
        guard let removed else {
            shamanUsedThisTurn = false
            await showPlacementMessage("Cannot return that meeple.")
            return
        }
        pendingShamanReturn = removed

        if players.indices.contains(activePlayerIndex) {
            switch removed.piece {
            case .tribeMember:
                players[activePlayerIndex].inventory.meepleCount += 1
            case .hut:
                players[activePlayerIndex].inventory.hutCount += 1
            }
        }

        let updatedOptions = MeeplePlacementOptions(
            tileCoordinate: options.tileCoordinate,
            meepleTargets: options.meepleTargets,
            hutTargets: options.hutTargets,
            shamanTargets: [],
            inventory: players.indices.contains(activePlayerIndex) ? players[activePlayerIndex].inventory : options.inventory
        )
        currentMeepleOptions = updatedOptions

        let updatedPlayers = players
        
        let player = players.indices.contains(activePlayerIndex) ? players[activePlayerIndex] : nil
        let targetPlayer = players.first(where: { $0.id == target.player })
        
        var logAction: GameAction?
        if let active = player, let returned = targetPlayer {
            let activeName = active.id.rawValue.capitalized
            let returnedName = returned.id.rawValue.capitalized
            logAction = .log(.init(
                category: .meeple,
                message: "\(activeName) returned Meeple",
                detail: "Returned \(returnedName)'s meeple from feature \(target.featureID)",
                relatedPlayer: active.id
            ))
        }
        
        await actions {
            GameAction.setPlayers(updatedPlayers)
            GameAction.updateTopology(snapshot)
            GameAction.setMeepleOptions(updatedOptions)
        }
        
        if let log = logAction {
            await actions { log }
        }
    }

    private func handleMenhirBonus(triggered: Bool) async {
        guard triggered, !(isBonusTurn || menhirBonusPending), !deck.menhirDeck.isEmpty else { return }
        isBonusTurn = true
        menhirBonusPending = true
        pendingMenhirMoveGroupID = currentTurnMoveGroupID
        let deckState = currentDeckState()
        placementMessageToken += 1
        await actions {
            GameAction.setDeckState(deckState)
            GameAction.setPlacementMessage("Bonus turn! Draw a Menhir tile.")
        }
        if let bonusPlayer = players.indices.contains(activePlayerIndex) ? players[activePlayerIndex].id : nil {
            await actions {
                GameAction.setBonusStatus(.init(player: bonusPlayer, reason: "Closed a menhir forest"))
            }
        }
    }

    private func resolveImmediateActions(tile: BoardTile, topology: TopologySnapshot) async {
        switch tile.definition.special {
        case .logboat:
            // Score 2 points per unique lake connected to the river system.
            let connectionMap = topology.tileFeatures[tile.instance.coordinate] ?? [:]
            let riverFeatureIDsOnTile = Set(connectionMap.values).filter { featureID in
                topology.features[featureID]?.type.isRiver == true
            }

            let systemKeysOnTile: Set<AnyHashable> = Set(
                riverFeatureIDsOnTile.map { featureID in
                    let system = topology.features[featureID]?.systemID
                    return system.map(AnyHashable.init) ?? AnyHashable("feature-\(featureID.rawValue)")
                }
            )

            let riverFeaturesInSystems = topology.features.values.filter { feature in
                guard feature.type.isRiver else { return false }
                let key = feature.systemID.map(AnyHashable.init) ?? AnyHashable("feature-\(feature.id.rawValue)")
                return systemKeysOnTile.contains(key)
            }

            let lakeIDs: Set<FeatureID> = riverFeaturesInSystems.reduce(into: Set<FeatureID>()) { set, feature in
                set.formUnion(feature.terminatingLakes)
            }

            let lakes = lakeIDs.count
            let result = menhirResolver.resolveLogboat(lakeCount: lakes)
            if result.points > 0, players.indices.contains(activePlayerIndex) {
                players[activePlayerIndex].score += result.points
                let player = players[activePlayerIndex].id
                lastImmediateBonus = ImmediateBonusRecord(
                    coordinate: tile.instance.coordinate,
                    player: player,
                    points: result.points
                )
                await actions {
                    GameAction.applyScore(player: player, delta: result.points)
                    GameAction.log(.init(category: .scoring, message: "Logboat Bonus", detail: "+\(result.points) for \(player.rawValue)", relatedPlayer: player))
                }
            }
        case .huntingTrap:
            let connectionMap = topology.tileFeatures[tile.instance.coordinate] ?? [:]
            let grassFeatureIDs: Set<FeatureID> = Set(
                connectionMap.compactMap { _, featureID in
                    guard let feature = topology.features[featureID], feature.type == .grassland else { return nil }
                    return featureID
                }
            )

            var totalPoints = 0
            var scavenged: [AnimalType: Int] = [:]
            var eatenDeer = 0
            var scavengeContributions: [HuntingTrapResult.Contribution] = []
            var scavengedTopology: TopologySnapshot?

            for featureID in grassFeatureIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
                let result = menhirResolver.resolveHuntingTrap(
                    center: tile.instance.coordinate,
                    board: board,
                    topology: topology,
                    targetFeatureID: featureID
                )
                totalPoints += result.points
                let deer = result.scavengedAnimals[.deer] ?? 0
                let tigers = result.scavengedAnimals[.tiger] ?? 0
                eatenDeer += min(deer, tigers)
                for (animal, count) in result.scavengedAnimals {
                    scavenged[animal, default: 0] += count
                }
                // Scavenged animals leave the board (rules: they are excluded from end-game
                // grassland scoring), so remove them from the feature accumulator.
                if !result.scavengedAnimals.isEmpty {
                    scavengedTopology = await topologyManager.removeAnimals(result.scavengedAnimals, from: featureID)
                    scavengeContributions.append(contentsOf: result.contributions)
                }
            }

            if !scavengeContributions.isEmpty {
                scavengeRecords.append(ScavengeRecord(
                    center: tile.instance.coordinate,
                    contributions: scavengeContributions
                ))
            }
            if let snapshot = scavengedTopology {
                await actions {
                    GameAction.updateTopology(snapshot)
                }
            }

            if totalPoints > 0, players.indices.contains(activePlayerIndex) {
                players[activePlayerIndex].score += totalPoints
                let player = players[activePlayerIndex].id
                let points = totalPoints
                lastImmediateBonus = ImmediateBonusRecord(
                    coordinate: tile.instance.coordinate,
                    player: player,
                    points: points
                )
                await actions {
                    GameAction.applyScore(player: player, delta: points)
                    GameAction.log(.init(category: .scoring, message: "Hunting Trap Bonus", detail: "+\(points) for \(player.rawValue)", relatedPlayer: player))
                }
            }

            if eatenDeer > 0 {
                let summary = HuntingTrapSummary(
                    center: tile.instance.coordinate,
                    points: totalPoints,
                    animals: scavenged,
                    eatenDeer: eatenDeer
                )
                await actions {
                    GameAction.setLastHuntingTrapSummary(summary)
                }
            }
        case .shaman:
            // handled via shamanTargets in meeple phase
            break
        case .none, .wildfire, .pitTrap, .raft, .mushrooms:
            break
        }
    }

    private func startFinalScoring(rotateActivePlayer: Bool = true) async {
        // A replayed draw or pass must never score a permanent winter camp again.
        guard !hasFinalized else { return }
        hasFinalized = true
        await scorePendingFeatures()
        isBonusTurn = false
        menhirBonusPending = false
        // The finished placement can no longer be undone or amended once final scoring banks
        // points and returns pieces.
        lastPlacedTile = nil
        currentMeepleOptions = nil
        currentMeepleHighlights = nil
        // Rotate to the next player so the end-of-game state reflects whose turn would have
        // been next if play continued (expected by tests/UI). The deck-exhaustion path already
        // rotated in advanceTurn, so it must not rotate a second time.
        if rotateActivePlayer {
            activePlayerIndex = (activePlayerIndex + 1) % playerCount
        }
        let finalActiveIndex = activePlayerIndex
        let topologySnapshot = await topologyManager.snapshot()
        let outcomes = finalScorer.score(topology: topologySnapshot)
        var scoreEvents: [ScoreEvent] = []
        var scoreDeltas: [PlayerColor: Int] = [:]
        var inventoryReturns: [PlayerColor: PlayerInventory] = [:]
        var occupiedFeatureIDs: Set<FeatureID> = []

        for feature in topologySnapshot.features.values {
            guard !feature.occupants.isEmpty else { continue }
            occupiedFeatureIDs.insert(feature.id)
            for occupant in feature.occupants {
                let player = occupant.player
                let inventory = inventoryReturns[player, default: PlayerInventory(meepleCount: 0, hutCount: 0)]
                switch occupant.piece {
                case .tribeMember:
                    inventoryReturns[player] = PlayerInventory(
                        meepleCount: inventory.meepleCount + 1,
                        hutCount: inventory.hutCount
                    )
                case .hut:
                    inventoryReturns[player] = PlayerInventory(
                        meepleCount: inventory.meepleCount,
                        hutCount: inventory.hutCount + 1
                    )
                }
            }
        }

        for outcome in outcomes {
            let winners = Array(Set(outcome.assignments.map(\.player))).sorted { $0.rawValue < $1.rawValue }
            if let points = outcome.assignments.first?.points {
                scoreEvents.append(ScoreEvent(
                    featureID: outcome.featureID,
                    featureType: outcome.featureType,
                    totalPoints: points,
                    winners: winners
                ))
            }
            for assignment in outcome.assignments {
                scoreDeltas[assignment.player, default: 0] += assignment.points
            }
        }

        let campAwards = players.map { ($0.id, ruleset.campPoints(at: $0.winterCamp, on: board)) }.filter { $0.1 > 0 }
        for (color, points) in campAwards { scoreDeltas[color, default: 0] += points }
        var updatedPlayers = players
        for idx in updatedPlayers.indices {
            let player = updatedPlayers[idx].id
            if let delta = scoreDeltas[player], delta != 0 {
                updatedPlayers[idx].score += delta
            }
            if let returns = inventoryReturns[player], (returns.meepleCount != 0 || returns.hutCount != 0) {
                updatedPlayers[idx].inventory.meepleCount += returns.meepleCount
                updatedPlayers[idx].inventory.hutCount += returns.hutCount
            }
        }

        let sortedOccupied = occupiedFeatureIDs.sorted { $0.rawValue < $1.rawValue }
        var clearedTopologySnapshot = topologySnapshot
        for featureID in sortedOccupied {
            clearedTopologySnapshot = await topologyManager.clearOccupants(feature: featureID)
        }

        players = updatedPlayers
        let deckState = currentDeckState()
        let _updatedPlayers = updatedPlayers
        let _topologySnapshot = clearedTopologySnapshot
        await actions {
            GameAction.setPlayers(_updatedPlayers)
            GameAction.setCurrentTile(nil)
            GameAction.setDeckState(deckState)
            GameAction.setActivePlayerIndex(finalActiveIndex)
            GameAction.updateTopology(_topologySnapshot)
            GameAction.setBonusStatus(nil)
            GameAction.setPhase(.finalScoring)
        }
        for (color, points) in campAwards {
            await actions {
                GameAction.log(.init(category: .scoring, message: "Winter camp", detail: "+\(points) for \(color.rawValue)", relatedPlayer: color))
            }
        }


        for event in scoreEvents {
            await actions { GameAction.didScoreFeature(event) }
        }
    }

    private func buildMeeplePlacementOptions(
        tile: BoardTile,
        topology: TopologySnapshot,
        inventory: PlayerInventory
    ) -> MeeplePlacementOptions {
        guard let connectionMap = topology.tileFeatures[tile.instance.coordinate] else {
            return MeeplePlacementOptions(
                tileCoordinate: tile.instance.coordinate,
                meepleTargets: [],
                hutTargets: [],
                shamanTargets: [],
                inventory: inventory
            )
        }

        var meepleTargets: [FeatureID: MeepleTarget] = [:]
        var hutTargets: [FeatureID: MeepleTarget] = [:]

        for connection in tile.definition.connections {
            guard let featureID = connectionMap[connection.id],
                  let feature = topology.features[featureID],
                  feature.memberTiles.contains(tile.instance.coordinate)
            else { continue }

            let hasMeeple = feature.occupants.contains(where: { occ in
                if case .tribeMember = occ.piece { return true }
                return false
            })
            let hasHut = feature.occupants.contains(where: { occ in
                if case .hut = occ.piece { return true }
                return false
            })

            switch feature.type {
            case .grassland:
                if meepleTargets[feature.id] == nil, !hasMeeple {
                    meepleTargets[feature.id] = MeepleTarget(
                        featureID: feature.id,
                        featureType: feature.type,
                        pose: .lying
                    )
                }
            case .forest, .riverSegment, .riverSystem:
                if meepleTargets[feature.id] == nil, !hasMeeple {
                    meepleTargets[feature.id] = MeepleTarget(
                        featureID: feature.id,
                        featureType: feature.type,
                        pose: .standing
                    )
                }
                if feature.type.isRiver,
                   hutTargets[feature.id] == nil,
                   !hasHut,
                   !systemHasHut(for: feature, in: topology) {
                    hutTargets[feature.id] = MeepleTarget(
                        featureID: feature.id,
                        featureType: feature.type,
                        pose: nil
                    )
                }
            case .lake:
                // Lakes do not accept meeples or huts directly.
                continue
            }
        }

        let shaman = shamanTargets(for: topology)

        // Filter options that are impossible due to empty inventory.
        if inventory.meepleCount <= 0 {
            meepleTargets.removeAll()
        }
        if inventory.hutCount <= 0 {
            hutTargets.removeAll()
        }

        return MeeplePlacementOptions(
            tileCoordinate: tile.instance.coordinate,
            meepleTargets: Array(meepleTargets.values),
            hutTargets: Array(hutTargets.values),
            shamanTargets: shaman,
            inventory: inventory
        )
    }

    private func buildMeepleHighlights(
        tile: BoardTile,
        topology: TopologySnapshot,
        options: MeeplePlacementOptions
    ) -> MeepleHighlights {
        guard let connectionMap = topology.tileFeatures[tile.instance.coordinate] else {
            return .empty
        }

        let anchorLookup = Dictionary(uniqueKeysWithValues: tile.definition.visualAnchors?.features.map { ($0.connectionID, $0) } ?? [])
        let meepleSet = Set(options.meepleTargets.map { $0.id })
        let hutSet = Set(options.hutTargets.map { $0.id })
        var anchors: [MeepleHighlights.AnchorHighlight] = []

        for connection in tile.definition.connections {
            guard let featureID = connectionMap[connection.id],
                  let feature = topology.features[featureID],
                  feature.memberTiles.contains(tile.instance.coordinate),
                  feature.occupants.contains(where: { occ in
                      if case .hut = occ.piece { return false }
                      if case .tribeMember = occ.piece { return false }
                      return false
                  }) == false
            else { continue }

            guard let anchor = anchorLookup[connection.id] ?? fallbackAnchor(for: connection) else { continue }
            let isOpen = feature.openConnectors > 0

            let hasMeeple = feature.occupants.contains { occ in
                if case .tribeMember = occ.piece { return true }
                return false
            }
            let hasHut = feature.occupants.contains { occ in
                if case .hut = occ.piece { return true }
                return false
            }

            if meepleSet.contains(feature.id),
               let pose = options.meepleTargets.first(where: { $0.id == feature.id })?.pose,
               !hasMeeple {
                anchors.append(.init(connectionID: connection.id,
                                     featureID: feature.id,
                                     featureType: feature.type,
                                     anchor: anchor,
                                     isOpen: isOpen,
                                     kind: .meeple(pose)))
            }

            if hutSet.contains(feature.id), !hasHut {
                anchors.append(.init(connectionID: connection.id,
                                     featureID: feature.id,
                                     featureType: feature.type,
                                     anchor: anchor,
                                     isOpen: isOpen,
                                     kind: .hut))
            }
        }

        guard !anchors.isEmpty else { return .empty }
        return MeepleHighlights(tileCoordinate: tile.instance.coordinate, anchors: anchors)
    }

    private func shamanTargets(for topology: TopologySnapshot) -> [ShamanTarget] {
        guard (currentTile?.special == .shaman || lastPlacedTile?.definition.special == .shaman),
              !shamanUsedThisTurn,
              players.indices.contains(activePlayerIndex)
        else { return [] }

        let playerColor = players[activePlayerIndex].id
        var targets: [ShamanTarget] = []

        for feature in topology.features.values {
            for (index, occupant) in feature.occupants.enumerated() {
                guard occupant.player == playerColor else { continue }
                if case .tribeMember = occupant.piece {
                    targets.append(ShamanTarget(
                        featureID: feature.id,
                        occupantIndex: index,
                        player: occupant.player,
                        piece: occupant.piece
                    ))
                }
            }
        }

        return targets
    }

    private func systemHasHut(for feature: Feature, in topology: TopologySnapshot) -> Bool {
        guard feature.type.isRiver else { return false }
        let system = feature.systemID
        return topology.features.values.contains { other in
            guard other.type.isRiver else { return false }
            // If we have a system ID, match on it; otherwise, only match the same feature.
            if let system {
                guard other.systemID == system else { return false }
            } else {
                guard other.id == feature.id else { return false }
            }
            return other.occupants.contains {
                if case .hut = $0.piece { return true }
                return false
            }
        }
    }

    /// Dispatches a placement message and invalidates any pending auto-clear timer,
    /// so a stale timer cannot erase a newer message from under the player.
    private func showPlacementMessage(_ message: String) async {
        placementMessageToken += 1
        await actions {
            GameAction.setPlacementMessage(message)
        }
    }

    private func clearPlacementMessage(ifTokenMatches token: Int) async {
        guard token == placementMessageToken else { return }
        await actions {
            GameAction.setPlacementMessage(nil)
        }
    }

    private func placementMessage(for errors: [PlacementValidationError]) -> String {
        guard !errors.isEmpty else { return "Invalid placement." }
        if errors.count == 1, let first = errors.first {
            return describe(first)
        }
        let descriptions = errors
            .map(describe)
        return descriptions.joined(separator: "\n")
    }

    private func fallbackAnchor(for connection: TileConnection) -> VisualAnchor? {
        let direction = connection.from.direction ?? connection.to.direction
        let point: (Double, Double)
        switch direction {
        case .north:
            point = (0.5, 0.1)
        case .south:
            point = (0.5, 0.9)
        case .east:
            point = (0.9, 0.5)
        case .west:
            point = (0.1, 0.5)
        case .center, .none:
            point = (0.5, 0.5)
        }
        return VisualAnchor(connectionID: connection.id, type: connection.featureType.rawValue, x: point.0, y: point.1)
    }

    private func deduplicateDefinitions(_ definitions: [TileDefinition]) -> (lookup: [TileDefinition.ID: TileDefinition], duplicates: [TileDefinition.ID]) {
        var lookup: [TileDefinition.ID: TileDefinition] = [:]
        var duplicates = Set<TileDefinition.ID>()

        for definition in definitions {
            if lookup[definition.id] != nil {
                duplicates.insert(definition.id)
                continue
            }
            lookup[definition.id] = definition
        }

        return (lookup, Array(duplicates).sorted())
    }

    private func describe(_ error: PlacementValidationError) -> String {
        switch error {
        case .tileAlreadyPlaced:
            return "A tile already occupies that coordinate."
        case .noAdjacentTile:
            return "Placement must touch at least one existing tile."
        case let .edgeMismatch(direction):
            return "\(direction.displayName) edge doesn't match its neighbor."
        }
    }

#if DEBUG
    func debugSetCurrentTile(_ tile: TileDefinition?, bonusTurn: Bool) {
        currentTile = tile
        isBonusTurn = bonusTurn
    }
#endif
}

private extension Direction {
    var displayName: String {
        switch self {
        case .north: return "North"
        case .east: return "East"
        case .south: return "South"
        case .west: return "West"
        case .center: return "Center"
        }
    }
}
