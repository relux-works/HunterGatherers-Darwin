import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop
import Relux

struct Trace: Decodable {
    let mode: GameRuleset?
    let count: Int
    let regular, menhir: [String]
    let turns: [Turn]
}
struct Recall: Decodable { let x, y, connection: Int }
struct Turn: Decodable {
    let recalled: Recall?
    let x, y, rotation, current: Int
    let id, role: String
    let connection: Int?
    let scores, meeples, huts: [Int]
}
struct Difference: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

// The production Swift saga applies every portable turn. Check the tile in hand, active seat,
// score and remaining pieces at each step, including the final round's automatic returns.
@MainActor
func compare(_ trace: Trace, tiles: [TileDefinition]) async throws {
    Relux.shared = nil
    let relux = await Relux(logger: Relux.Testing.Logger(), appStore: Relux.Store(), rootSaga: Relux.RootSaga())
    let module = GameLoopModule()
    _ = await relux.register { module }
    if let saga = module.sagas.first as? GameLoopSaga { await saga.injectDispatcher(relux.dispatcher) }
    let colors = Array(PlayerColor.allCases.prefix(trace.count))
    guard let start = tiles.first(where: { $0.deck == .start }) else { throw Difference("Missing start tile") }
    let setup = GameSetup(tileDefinitions: tiles,
        decks: .init(startTileID: start.id, regularDeck: trace.regular, menhirDeck: trace.menhir),
        players: colors.map { Player(color: $0) }, ruleset: trace.mode ?? .classic)
    await relux.dispatcher.actions { GameEffect.startGame(setup) }
    let state = relux.store.getState(GameState.self)
    for (index, turn) in trace.turns.enumerated() {
        let before = await state.snapshot()
        let context = "Turn \(index + 1), \(turn.id), \(turn.role), \(turn.x),\(turn.y)"
        guard before.currentTile?.id == turn.id, before.activePlayerIndex == turn.current,
              let rotation = Rotation(rawValue: turn.rotation)
        else { throw Difference(context + ": drawn tile or active player differs") }
        let coordinate = Coordinate(x: turn.x, y: -turn.y)
        await relux.dispatcher.actions { GameEffect.placeTile(.init(coordinate: coordinate, rotation: rotation)) }
        var placed = await state.snapshot()
        if let recall = turn.recalled {
            let from = Coordinate(x: recall.x, y: -recall.y)
            guard let feature = placed.topology?.tileFeatures[from]?[recall.connection],
                  let target = placed.meepleOptions?.shamanTargets.first(where: { $0.featureID == feature })
            else { throw Difference(context + ": no native shaman target") }
            await relux.dispatcher.actions { GameEffect.returnMeeple(target) }
            placed = await state.snapshot()
        }
        if turn.role == "pass" {
            if placed.phase == .meepleAction { await relux.dispatcher.actions { GameEffect.passMeepleAction } }
        } else {
            guard placed.phase == .meepleAction, let connection = turn.connection,
                  let feature = placed.topology?.tileFeatures[coordinate]?[connection]
            else { throw Difference(context + ": no native target") }
            if turn.role == "hut" {
                await relux.dispatcher.actions {
                    GameEffect.placeHut(.init(featureID: feature, coordinate: coordinate, connectionID: connection))
                }
            } else {
                let pose: MeeplePose = turn.role == "hunter" ? .lying : .standing
                await relux.dispatcher.actions {
                    GameEffect.placeMeeple(.init(featureID: feature, pose: pose, coordinate: coordinate, connectionID: connection))
                }
            }
        }
        let result = await state.snapshot().players
        guard result.map(\.score) == turn.scores, result.map(\.inventory.meepleCount) == turn.meeples,
              result.map(\.inventory.hutCount) == turn.huts
        else { throw Difference(context + ": expected \(turn.scores), \(turn.meeples), \(turn.huts); native \(result)") }
    }
    let finished = await state.snapshot()
    guard finished.phase == .finalScoring else { throw Difference("Game did not finish in Swift") }
    // Duplicate transport or restore input cannot award a winter camp twice or change final results.
    await relux.dispatcher.actions { GameEffect.drawTile; GameEffect.passMeepleAction }
    let repeated = await state.snapshot()
    guard repeated.phase == .finalScoring, repeated.activePlayerIndex == finished.activePlayerIndex,
          repeated.players.map(\.score) == finished.players.map(\.score) else { throw Difference("Final state advanced twice") }
}

do {
    let arguments = CommandLine.arguments
    guard arguments.count >= 3 else { throw Difference("Usage: Compare tile_db_new.json trace.json [...]") }
    let definitions = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1]))).tiles
    for filename in arguments.dropFirst(2) {
        let trace = try JSONDecoder().decode(Trace.self, from: Data(contentsOf: URL(fileURLWithPath: filename)))
        try await compare(trace, tiles: definitions)
        print("MATCH \(filename): \(trace.turns.count) completed turns")
    }
} catch {
    FileHandle.standardError.write(Data("FAIL: \(error)\n".utf8))
    exit(1)
}
