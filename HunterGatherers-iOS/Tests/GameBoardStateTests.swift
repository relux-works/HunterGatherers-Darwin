import Foundation
import Testing
@testable import TundraClans
import HunterGatherersCore
import HunterGatherersGameLoop

struct GameBoardStateTests {
    // Final feature awards are presentation events. They survive repeated delivery exactly once in the Chronicle
    // and never alter the points the game loop has already banked.
    @Test @MainActor
    func finalAwardsStayInHistoryWithoutChangingScores() async {
        let state = UI.GameBoard.GameBoardState(preferences: InMemoryPreferencesStore())
        let scores = [Player(color: .red, score: 28), Player(color: .blue, score: 28)]
        let award = ScoreEvent(featureID: FeatureID(42), featureType: .grassland, totalPoints: 7, winners: [.red,.blue])
        await state.reduce(with: GameAction.setPlayers(scores))
        await state.reduce(with: GameAction.setPhase(.meepleAction))
        await state.reduce(with: GameAction.didScoreFeature(award))
        #expect(state.logs.isEmpty)
        await state.reduce(with: GameAction.setPhase(.finalScoring))
        await state.reduce(with: GameAction.didScoreFeature(award))
        await state.reduce(with: GameAction.didScoreFeature(award))
        #expect(state.logs.count == 1)
        #expect(state.logs.first?.detail == "Winners: RED, BLUE")
        #expect(state.players.map(\.score) == [28,28])
        await state.reduce(with: UI.GameBoard.Action.resetToSetup)
        #expect(state.logs.isEmpty)
        await state.reduce(with: GameAction.setPhase(.finalScoring))
        await state.reduce(with: GameAction.didScoreFeature(award))
        #expect(state.logs.count == 1)
    }

    @Test
    func sortedRenderableTilesOrdersByYThenX() {
        let tileA = makeTile(id: "A", x: 0, y: 0)
        let tileB = makeTile(id: "B", x: 1, y: 0)
        let tileC = makeTile(id: "C", x: 0, y: 1) // higher Y should come first

        let map: [Coordinate: BoardTile] = [
            tileA.instance.coordinate: tileA,
            tileB.instance.coordinate: tileB,
            tileC.instance.coordinate: tileC
        ]

        let ordered = GameBoardOrdering.sortedRenderableTiles(from: map)
        #expect(ordered.count == 3)
        #expect(ordered[0].tile.definition.id == "C")
        #expect(ordered[1].tile.definition.id == "A")
        #expect(ordered[2].tile.definition.id == "B")
    }

    @Test
    func sortedRenderableTilesStableWhenSameCoordinateReplaced() {
        let tileA1 = makeTile(id: "A1", x: 0, y: 0)
        let tileA2 = makeTile(id: "A2", x: 0, y: 0) // replace same coord
        let map: [Coordinate: BoardTile] = [
            tileA1.instance.coordinate: tileA2 // only latest kept
        ]
        let ordered = GameBoardOrdering.sortedRenderableTiles(from: map)
        #expect(ordered.count == 1)
        #expect(ordered[0].tile.definition.id == "A2")
    }

    private func makeTile(id: String, x: Int, y: Int, rotation: Rotation = .degrees0) -> BoardTile {
        let definition = TileDefinition(
            id: id,
            deck: .regular,
            edges: [:],
            connections: []
        )
        let instance = TileInstance(definitionID: id, coordinate: Coordinate(x: x, y: y), rotation: rotation)
        return BoardTile(instance: instance, definition: definition)
    }

    @Test
    func tileMapPopulatedOnRebuild() async throws {
        let tileA = makeTile(id: "A", x: 0, y: 0)
        let map: [Coordinate: BoardTile] = [tileA.instance.coordinate: tileA]
        let sorter = FakeSorter(result: [RenderableTile(tile: tileA)])
        let state = await UI.GameBoard.GameBoardState(sorter: sorter)
        await state.reduce(with: GameAction.updateBoard(map.toBoardSnapshot()))
        let lookup = await state.tile(for: tileA.instance.coordinate)?.definition.id
        #expect(lookup == "A")
    }

    @Test
    func reducerUsesSorterResult() async throws {
        let tileA = makeTile(id: "A", x: 0, y: 0)
        let tileB = makeTile(id: "B", x: 1, y: 1)
        let map: [Coordinate: BoardTile] = [
            tileA.instance.coordinate: tileA,
            tileB.instance.coordinate: tileB
        ]

        let fake = FakeSorter(result: [RenderableTile(tile: tileB), RenderableTile(tile: tileA)])
        let state = await UI.GameBoard.GameBoardState(sorter: fake)

        await state.reduce(with: GameAction.updateBoard(map.toBoardSnapshot()))

        let tiles = await state.tiles.elements.map(\.tile.definition.id)
        #expect(tiles == ["B", "A"])
        let called = await fake.calledWith
        #expect(called?.count == 2)
    }

    @Test
    func pendingRotateCommandClearsAfterAuthoritativeRotationSync() async throws {
        let coordinate = Coordinate(x: 0, y: 0)
        let tile0 = makeTile(id: "T", x: coordinate.x, y: coordinate.y, rotation: .degrees0)
        let tile90 = makeTile(id: "T", x: coordinate.x, y: coordinate.y, rotation: .degrees90)
        let board0 = [tile0.instance.coordinate: tile0].toBoardSnapshot()
        let board90 = [tile90.instance.coordinate: tile90].toBoardSnapshot()

        let state = await UI.GameBoard.GameBoardState(sorter: FakeSorter(result: [RenderableTile(tile: tile0)]))
        let commandID = UUID()
        let topology = await TopologyManager().snapshot()
        let options = MeeplePlacementOptions(
            tileCoordinate: coordinate,
            meepleTargets: [],
            hutTargets: [],
            shamanTargets: [],
            inventory: .init()
        )
        let highlights = MeepleHighlights(tileCoordinate: coordinate, anchors: [])

        await state.reduce(with: GameAction.setPhase(.meepleAction))
        await state.reduce(with: GameAction.updateBoard(board0))
        await state.reduce(with: UI.GameBoard.Action.setPendingMeepleActionCommand(.init(
            commandID: commandID,
            kind: .rotate(coordinate: coordinate, rotation: .degrees90)
        )))

        await state.reduce(with: GameAction.syncMeeplePhase(
            board: board0,
            topology: topology,
            options: options,
            highlights: highlights
        ))
        #expect(await state.pendingMeepleActionCommand?.commandID == commandID)

        await state.reduce(with: GameAction.syncMeeplePhase(
            board: board90,
            topology: topology,
            options: options,
            highlights: highlights
        ))
        #expect(await state.pendingMeepleActionCommand == nil)
    }

    @Test
    func pendingRotateCommandClearsOnlyDuringMeeplePhase() async throws {
        let coordinate = Coordinate(x: 0, y: 0)
        let tile90 = makeTile(id: "T", x: coordinate.x, y: coordinate.y, rotation: .degrees90)
        let board90 = [tile90.instance.coordinate: tile90].toBoardSnapshot()
        let state = await UI.GameBoard.GameBoardState(sorter: FakeSorter(result: [RenderableTile(tile: tile90)]))
        let commandID = UUID()

        await state.reduce(with: GameAction.setPhase(.placement))
        await state.reduce(with: GameAction.updateBoard(board90))
        await state.reduce(with: UI.GameBoard.Action.setPendingMeepleActionCommand(.init(
            commandID: commandID,
            kind: .rotate(coordinate: coordinate, rotation: .degrees90)
        )))

        await state.reduce(with: GameAction.updateBoard(board90))
        #expect(await state.pendingMeepleActionCommand?.commandID == commandID)

        await state.reduce(with: GameAction.setPhase(.meepleAction))
        await state.reduce(with: GameAction.updateBoard(board90))
        #expect(await state.pendingMeepleActionCommand == nil)
    }

    @Test
    func pendingUndoCommandClearsAfterAuthoritativeTileRemoval() async throws {
        let coordinate = Coordinate(x: 0, y: 0)
        let tile = makeTile(id: "T", x: coordinate.x, y: coordinate.y)
        let boardWithTile = [tile.instance.coordinate: tile].toBoardSnapshot()
        let state = await UI.GameBoard.GameBoardState(sorter: FakeSorter(result: [RenderableTile(tile: tile)]))
        let commandID = UUID()

        await state.reduce(with: GameAction.setPhase(.meepleAction))
        await state.reduce(with: GameAction.updateBoard(boardWithTile))
        await state.reduce(with: UI.GameBoard.Action.setPendingMeepleActionCommand(.init(
            commandID: commandID,
            kind: .undo(coordinate: coordinate)
        )))

        await state.reduce(with: GameAction.updateBoard(boardWithTile))
        #expect(await state.pendingMeepleActionCommand?.commandID == commandID)

        await state.reduce(with: GameAction.updateBoard(.init()))
        #expect(await state.pendingMeepleActionCommand == nil)
    }

    @Test
    func actorSorterOrdersByYThenX() async throws {
        let tileA = makeTile(id: "A", x: 0, y: 0)
        let tileB = makeTile(id: "B", x: 1, y: 0)
        let tileC = makeTile(id: "C", x: 0, y: 1) // higher Y should come first
        let map: [Coordinate: BoardTile] = [
            tileA.instance.coordinate: tileA,
            tileB.instance.coordinate: tileB,
            tileC.instance.coordinate: tileC
        ]

        let sorter = GameBoardTileSorter()
        let ordered = await sorter.sorted(from: map)
        #expect(ordered.map { $0.tile.definition.id } == ["C", "A", "B"])
    }

    @Test
    func renderableTileCachesConnectionLookup() {
        let connection = TileConnection(id: 7, from: .north, to: .south, featureType: .grassland, slots: [.nCenter, .sCenter])
        let tileDef = TileDefinition(
            id: "T",
            deck: .regular,
            edges: [:],
            connections: [connection]
        )
        let tile = BoardTile(instance: TileInstance(definitionID: "T", coordinate: .init(x: 0, y: 0), rotation: .degrees0), definition: tileDef)
        let renderable = RenderableTile(tile: tile)
        #expect(renderable.connectionLookup[7]?.featureType == .grassland)
        // Rotation changes should reflect in equality/hash but lookup remains cached from init
        let sameCoord = BoardTile(instance: TileInstance(definitionID: "T", coordinate: .init(x: 0, y: 0), rotation: .degrees90), definition: tileDef)
        let renderable2 = RenderableTile(tile: sameCoord)
        #expect(renderable != renderable2) // rotation differs
        #expect(renderable2.connectionLookup[7]?.featureType == .grassland)
    }

    @Test
    func renderableTileHandlesDuplicateConnectionIDs() {
        // Simulate a tile with duplicate connection IDs (data error scenario)
        let connection1 = TileConnection(id: 5, from: .center, to: .center, featureType: .lake, slots: [])
        let connection2 = TileConnection(id: 5, from: .west, to: .west, featureType: .grassland, slots: [.wLeft])
        let tileDef = TileDefinition(
            id: "DuplicateTest",
            deck: .regular,
            edges: [:],
            connections: [connection1, connection2]
        )
        let tile = BoardTile(
            instance: TileInstance(definitionID: "DuplicateTest", coordinate: .init(x: 0, y: 0), rotation: .degrees0),
            definition: tileDef
        )

        // Should not crash - keeps first connection with duplicate ID
        let renderable = RenderableTile(tile: tile)
        #expect(renderable.connectionLookup[5]?.featureType == .lake) // first one wins
    }

    @Test
    func renderableTileInitializesCoordinateFromInstance() {
        let tileDef = TileDefinition(id: "CoordTest", deck: .regular, edges: [:], connections: [])
        let coord = Coordinate(x: 42, y: -17)
        let tile = BoardTile(
            instance: TileInstance(definitionID: "CoordTest", coordinate: coord, rotation: .degrees0),
            definition: tileDef
        )
        let renderable = RenderableTile(tile: tile)

        #expect(renderable.coordinate == coord)
        #expect(renderable.id == coord)
    }

    @Test
    func renderableTileConnectionLookupWithMultipleConnections() {
        let connections = [
            TileConnection(id: 0, from: .north, to: .north, featureType: .riverSegment, slots: [.nCenter]),
            TileConnection(id: 1, from: .south, to: .south, featureType: .forest, slots: [.sLeft, .sCenter, .sRight]),
            TileConnection(id: 2, from: .east, to: .west, featureType: .grassland, slots: [.eCenter, .wCenter]),
            TileConnection(id: 3, from: .center, to: .center, featureType: .lake, slots: [])
        ]
        let tileDef = TileDefinition(id: "MultiConn", deck: .regular, edges: [:], connections: connections)
        let tile = BoardTile(
            instance: TileInstance(definitionID: "MultiConn", coordinate: .init(x: 0, y: 0), rotation: .degrees0),
            definition: tileDef
        )
        let renderable = RenderableTile(tile: tile)

        #expect(renderable.connectionLookup.count == 4)
        #expect(renderable.connectionLookup[0]?.featureType == .riverSegment)
        #expect(renderable.connectionLookup[1]?.featureType == .forest)
        #expect(renderable.connectionLookup[2]?.featureType == .grassland)
        #expect(renderable.connectionLookup[3]?.featureType == .lake)
        #expect(renderable.connectionLookup[99] == nil) // non-existent ID
    }

    @Test
    @MainActor
    func defaultsTileControlsPriorityWhenNotPersisted() {
        let state = UI.GameBoard.GameBoardState(
            sorter: FakeSorter(result: []),
            preferences: InMemoryPreferencesStore()
        )
        #expect(state.tileControlsEdgePriority == .southRightLeftNorth)
    }

    // A prior archive choice survives a cold app state while its 97-tile skin, map mode and ruleset remain independent.
    @Test @MainActor
    func ancientPreferencesAreIsolatedFromModernArtwork() {
        let preferences = InMemoryPreferencesStore()
        preferences.set(TileSkin.illustrated.rawValue, for: .tileSkin)
        preferences.set(RenderMode.skeleton.rawValue, for: .renderMode)
        preferences.set(GameRuleset.tundra.rawValue, for: .lastArtworkRuleset)
        let state = UI.GameBoard.GameBoardState(preferences: preferences)
        #expect(state.ancientTileStyle == .firstLight)
        state.prepareArtwork(for: .classic, catalog: .legacy)
        #expect(state.appearance(for: state.matchArtworkCatalog) == .firstLight)
        #expect(state.tileSkin == .illustrated && state.renderMode == .skeleton)
        #expect(preferences.string(for: .lastArtworkRuleset) == GameRuleset.tundra.rawValue)
        state.ancientTileStyle = .trailMap
        let cold = UI.GameBoard.GameBoardState(preferences: preferences)
        #expect(cold.appearance(for: cold.matchArtworkCatalog) == .trailMap)
        cold.ancientTileStyle = .firstLight
        cold.prepareArtwork(for: .tundra, catalog: .new)
        #expect(cold.appearance(for: cold.matchArtworkCatalog) == .trailMap)
        #expect(cold.tileSkin == .illustrated)
        cold.prepareArtwork(for: .classic, catalog: nil)
        #expect(cold.matchArtworkCatalog == nil && cold.appearance(for: nil) == .trailMap)
    }

    // A cold launch, a historic 95-tile table and a visual map on a different ruleset
    // must not replace the player's chosen New Horizons illustration.
    @MainActor @Test
    func illustratedEditionsRememberTheirOwnRulesetAndMap() {
        let preferences = InMemoryPreferencesStore()
        let local = UI.GameBoard.GameBoardState(preferences: preferences)
        local.prepareArtwork(for: .tundra, catalog: .new)
        #expect(local.tileSkin == .northern)
        local.tileSkin = .snow
        local.prepareArtwork(for: .classic, catalog: .new)
        #expect(local.tileSkin == .raster)
        local.tileSkin = .ochre
        local.renderMode = .skeleton
        local.prepareArtwork(for: .classic, catalog: .legacy)
        #expect(local.appearance(for: .legacy) == .firstLight)
        let resumed = UI.GameBoard.GameBoardState(preferences: preferences)
        resumed.prepareArtwork(for: .tundra, catalog: .new)
        #expect(resumed.appearance(for: .new) == .modern(.snow))
        resumed.prepareArtwork(for: .classic, catalog: .new)
        #expect(resumed.tileSkin == .ochre && resumed.appearance(for: .new) == .trailMap)
        #expect(TileSkin.sharedSkin("aurora", tundra: false) == .aurora)
        #expect(TileSkin.sharedSkin("automatic", tundra: true) == .northern)
        #expect(TileSkin.sharedSkin("automatic", tundra: false) == .raster)
    }

    @Test
    @MainActor
    func defaultsToRasterWithoutOverridingSavedArtwork() {
        let preferences = InMemoryPreferencesStore()
        let fresh = UI.GameBoard.GameBoardState(preferences: preferences)
        #expect(fresh.tileSkin == .raster)
        #expect(fresh.renderMode == .assets)

        preferences.set("Illustrated", for: .tileSkin)
        let restored = UI.GameBoard.GameBoardState(preferences: preferences)
        #expect(restored.tileSkin == .illustrated)
    }

    @Test
    @MainActor
    func loadsPersistedTileControlsPriority() {
        let preferences = InMemoryPreferencesStore()
        preferences.set(GameBoardLogic.TileControlsEdgePriority.southLeftRightNorth.rawValue, for: .tileControlsEdgePriority)

        let state = UI.GameBoard.GameBoardState(
            sorter: FakeSorter(result: []),
            preferences: preferences
        )
        #expect(state.tileControlsEdgePriority == .southLeftRightNorth)
    }

    @Test
    @MainActor
    func defaultsDoubleTapDragZoomDirectionWhenNotPersisted() {
        let state = UI.GameBoard.GameBoardState(
            sorter: FakeSorter(result: []),
            preferences: InMemoryPreferencesStore()
        )
        #expect(state.doubleTapDragZoomDirection == .appleMaps)
    }

    @Test
    @MainActor
    func loadsPersistedDoubleTapDragZoomDirection() {
        let preferences = InMemoryPreferencesStore()
        preferences.set(UI.GameBoard.DoubleTapDragZoomDirection.googleMaps.rawValue, for: .doubleTapDragZoomDirection)

        let state = UI.GameBoard.GameBoardState(
            sorter: FakeSorter(result: []),
            preferences: preferences
        )
        #expect(state.doubleTapDragZoomDirection == .googleMaps)
    }

    @Test
    @MainActor
    func persistsDoubleTapDragZoomDirectionOnChange() {
        let preferences = InMemoryPreferencesStore()
        let state = UI.GameBoard.GameBoardState(
            sorter: FakeSorter(result: []),
            preferences: preferences
        )

        state.doubleTapDragZoomDirection = .googleMaps

        #expect(preferences.integer(for: .doubleTapDragZoomDirection) == Optional(UI.GameBoard.DoubleTapDragZoomDirection.googleMaps.rawValue))
    }
}

private actor FakeSorter: GameBoardTileSorting {
    var calledWith: [Coordinate: BoardTile]?
    let result: [RenderableTile]

    init(result: [RenderableTile]) {
        self.result = result
    }

    func sorted(from map: [Coordinate: BoardTile]) async -> [RenderableTile] {
        calledWith = map
        return result
    }
}

private extension Dictionary where Key == Coordinate, Value == BoardTile {
    func toBoardSnapshot() -> BoardSnapshot {
        var snapshot = BoardSnapshot()
        for tile in values {
            snapshot.place(tile)
        }
        return snapshot
    }
}

@MainActor
private final class InMemoryPreferencesStore: GameBoardPreferencesStoring {
    private var boolValues: [GameBoardPreferenceKey: Bool] = [:]
    private var intValues: [GameBoardPreferenceKey: Int] = [:]
    private var stringValues: [GameBoardPreferenceKey: String] = [:]

    func bool(for key: GameBoardPreferenceKey) -> Bool? {
        boolValues[key]
    }

    func set(_ value: Bool, for key: GameBoardPreferenceKey) {
        boolValues[key] = value
    }

    func integer(for key: GameBoardPreferenceKey) -> Int? {
        intValues[key]
    }

    func set(_ value: Int, for key: GameBoardPreferenceKey) {
        intValues[key] = value
    }

    func string(for key: GameBoardPreferenceKey) -> String? {
        stringValues[key]
    }

    func set(_ value: String, for key: GameBoardPreferenceKey) {
        stringValues[key] = value
    }

    func hasValue(for key: GameBoardPreferenceKey) -> Bool {
        boolValues[key] != nil || intValues[key] != nil || stringValues[key] != nil
    }

    func removeValue(for key: GameBoardPreferenceKey) {
        boolValues.removeValue(forKey: key)
        intValues.removeValue(forKey: key)
        stringValues.removeValue(forKey: key)
    }
}
