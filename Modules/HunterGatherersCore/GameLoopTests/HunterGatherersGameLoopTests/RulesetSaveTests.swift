import Foundation
import HunterGatherersCore
import Testing

@testable import HunterGatherersGameLoop

@Suite("Versioned Apple game setup")
struct RulesetSaveTests {
    private func sample(_ rules: GameRuleset) -> HotseatSave {
        HotseatSave(
            setup: GameSetup(
                tileDefinitions: [], decks: .init(startTileID: "START", regularDeck: [], menhirDeck: []),
                players: [Player(color: .green)], ruleset: rules), moves: [.passMeepleAction])
    }

    // A real pre-ruleset save has neither field; migration keeps the native move history and inventory.
    @Test func legacySaveDefaultsToClassicAndPreservesHistory() throws {
        var doc = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(sample(.tundra))) as? [String: Any])
        var setup = try #require(doc["setup"] as? [String: Any])
        setup.removeValue(forKey: "ruleset")
        setup.removeValue(forKey: "rulesetVersion")
        doc["setup"] = setup
        let restored = try JSONDecoder().decode(
            HotseatSave.self, from: JSONSerialization.data(withJSONObject: doc))
        #expect(restored.setup.ruleset == .classic && restored.setup.rulesetVersion == 1)
        #expect(restored.moves.count == 1 && restored.setup.players.first?.inventory.hutCount == 3)
    }

    // A future pack cannot silently play as classic or overwrite a usable older record.
    @Test func tundraRoundTripsAndFutureRulesAreRejected() throws {
        let data = try JSONEncoder().encode(sample(.tundra))
        #expect(try JSONDecoder().decode(HotseatSave.self, from: data).setup.ruleset == .tundra)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var setup = try #require(object["setup"] as? [String: Any])
        setup["rulesetVersion"] = 2
        object["setup"] = setup
        let future = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(HotseatSave.self, from: future) }
    }
    // A diagonal scores nothing; the four edge neighbors cap the Tundra award at four.
    @Test func onlyOccupiedEdgesScoreForTheFirstHutInTundra() {
        let start = Coordinate(x: 0, y: 0)
        let tile = TileDefinition(id: "CAMP", deck: .regular, edges: [:], connections: [])
        var board = BoardSnapshot()
        func record(at point: Coordinate) -> BoardTile {
            BoardTile(instance: .init(definitionID: tile.id, coordinate: point), definition: tile)
        }
        board.place(record(at: start))
        board.place(record(at: .init(x: 1, y: 1)))
        #expect(GameRuleset.tundra.campPoints(at: start, on: board) == 0)
        for side in Direction.cardinals { board.place(record(at: start.neighbor(in: side))) }
        #expect(GameRuleset.tundra.campPoints(at: start, on: board) == 4)
        #expect(GameRuleset.classic.campPoints(at: start, on: board) == 0)
        #expect(GameRuleset.tundra.campPoints(at: nil, on: board) == 0)
    }
}
