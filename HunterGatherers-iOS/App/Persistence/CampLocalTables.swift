import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop

/// Validates the requested catalog before making one durable replacement of the prior table.
/// The stored setup is self-contained, so restoring or replaying an older game never reloads it.
enum CampLocalTables {
    static func prepare(clans: [UI.GameBoard.PlayerConfig], rules: GameRuleset, resourceName: String,
                        replacing: Bool, store: HotseatGameStore, library: CampTileLibrary = .shared) async throws -> GameSetup {
        guard (2...5).contains(clans.count), Set(clans.map(\.color)).count == clans.count,
              Set(clans.map(\.id)).count == clans.count else { throw CampSaveError.invalidRoster }
        guard rules != .tundra || resourceName == TileDatabaseMode.new.filename else { throw CampSaveError.unsupportedEdition }
        let setup = try await library.makeSetup(players: clans.map { $0.toPlayer() }, rules: rules, resourceName: resourceName)
        try await store.startConfiguredGame(setup: setup, players: clans, replacing: replacing)
        return setup
    }
}

actor CampTileLibrary {
    static let shared = CampTileLibrary()
    private let bundle: Bundle

    init(bundle: Bundle = .main) { self.bundle = bundle }

    private var cached: (name: String, definitions: [TileDefinition])?

    func definitions(named resourceName: String) async throws -> [TileDefinition] {
        if let cached, cached.name == resourceName { return cached.definitions }
        let definitions = try await TileDefinitionLoader(bundle: bundle, resourceName: resourceName).loadDefinitions()
        guard definitions.contains(where: { $0.id == "START_01" }) else { throw TileDataError.missingStartTile }
        cached = (resourceName, definitions)
        return definitions
    }

    func makeSetup(players: [Player], rules: GameRuleset, resourceName: String) async throws -> GameSetup {
        let definitions = try await definitions(named: resourceName)
        let decks = try TileDeckBuilder().makeDecks(from: definitions, startTileID: "START_01")
        return GameSetup(tileDefinitions: definitions, decks: decks, players: players, ruleset: rules)
    }

    func packagedEdition(matching ids: Set<String>) async -> String? {
        for edition in TileDatabaseMode.allCases {
            if let catalog = try? await definitions(named: edition.filename), Set(catalog.map(\.id)) == ids {
                return edition.rawValue
            }
        }
        return nil
    }
}
