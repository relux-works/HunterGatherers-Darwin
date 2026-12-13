import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop
import XCTest
@testable import TundraClans

final class CampLocalStorageTests: XCTestCase {
    // Both editions must produce their own definitions and rules through the real start transaction.
    // Declining replacement or failing to load the next edition retains the exact previous save.
    func testSwitchEditionsWithoutReplacingAnUnconfirmedOrFailedTable() async throws {
        let suite = "CampLocalStorageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HotseatGameStore(defaults: { UserDefaults(suiteName: suite)! })
        let library = CampTileLibrary(bundle: Self.catalogBundle)
        let clans = [
            UI.GameBoard.PlayerConfig(name: "Willow", color: .yellow, symbol: "leaf.fill"),
            UI.GameBoard.PlayerConfig(name: "River", color: .red, symbol: "star.fill")
        ]
        let modern = try await CampLocalTables.prepare(clans: clans, rules: .tundra, resourceName: "tile_db_new",
                                                      replacing: false, store: store, library: library)
        XCTAssertEqual(modern.tileDefinitions.count, 97)
        XCTAssertEqual(modern.ruleset, .tundra)
        await store.appendMove(.setDraftRotation(.degrees90))
        let key = "com.tundraclans.huntergatherers.hotseat.save"
        let before = try XCTUnwrap(defaults.data(forKey: key))
        do {
            _ = try await CampLocalTables.prepare(clans: clans, rules: .classic, resourceName: "tile_db", replacing: false, store: store, library: library)
            XCTFail("Replacement needs explicit confirmation")
        } catch CampSaveError.existingTable {}
        XCTAssertEqual(defaults.data(forKey: key), before)
        do {
            _ = try await CampLocalTables.prepare(clans: clans, rules: .tundra, resourceName: "tile_db",
                                                  replacing: true, store: store, library: library)
            XCTFail("Winter camp rules use the current 97-tile edition")
        } catch CampSaveError.unsupportedEdition {}
        XCTAssertEqual(defaults.data(forKey: key), before)
        do {
            _ = try await CampLocalTables.prepare(clans: clans, rules: .classic, resourceName: "absent-test-catalog",
                                                  replacing: true, store: store, library: library)
            XCTFail("The selected catalog is missing")
        } catch TileDataError.resourceMissing {}
        XCTAssertEqual(defaults.data(forKey: key), before)
        let restored = try await store.resumeRecord()
        XCTAssertEqual(restored.0.moves.count, 1)
        XCTAssertEqual(restored.1, clans)
        let old = try await CampLocalTables.prepare(clans: clans, rules: .classic, resourceName: "tile_db",
                                                    replacing: true, store: store, library: library)
        XCTAssertEqual(old.tileDefinitions.count, 95)
        XCTAssertEqual(old.ruleset, .classic)
        let next = try await store.resumeRecord()
        XCTAssertEqual(next.0.moves.count, 0)
        XCTAssertEqual(next.1, clans)
        // A previous client can still decode the enriched record.
        let priorFormat = try JSONDecoder().decode(HotseatSave.self, from: XCTUnwrap(defaults.data(forKey: key)))
        XCTAssertEqual(priorFormat.setup.tileDefinitions.count, 95)
        // A pre-profile save remains restorable, with names derived from seat colors.
        defaults.set(try JSONEncoder().encode(priorFormat), forKey: key)
        let legacy = try await store.resumeRecord()
        XCTAssertEqual(legacy.0.setup.players.map(\.id), [.yellow, .red])
        XCTAssertNil(legacy.1)
        let recognized = await library.packagedEdition(matching: Set(legacy.0.setup.tileDefinitions.map(\.id)))
        XCTAssertEqual(recognized, TileDatabaseMode.legacy.rawValue)
        let classic97 = try await CampLocalTables.prepare(clans: clans, rules: .classic, resourceName: "tile_db_new",
                                                         replacing: true, store: store, library: library)
        XCTAssertEqual(classic97.tileDefinitions.count, 97)
        // A syntactically valid old record can still have repeat seats. Never
        // pass it to the UI/engine or erase it while reporting the error.
        var damaged = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String: Any])
        var setup = try XCTUnwrap(damaged["setup"] as? [String: Any])
        let seats = try XCTUnwrap(setup["players"] as? [[String: Any]])
        setup["players"] = [seats[0], seats[0]]
        damaged["setup"] = setup
        let raw = try JSONSerialization.data(withJSONObject: damaged)
        defaults.set(raw, forKey: key)
        do {
            _ = try await store.resumeRecord()
            XCTFail("Duplicate player colors must not enter replay")
        } catch CampSaveError.unreadableSave {}
        XCTAssertEqual(defaults.data(forKey: key), raw)
    }

    private static var catalogBundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }
}
