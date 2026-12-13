import HunterGatherersCore
import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif

final class CampTablePresentationTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let ru = Locale(identifier: "ru_RU")

    private func tile(_ id: String, north: TerrainType, east: TerrainType, south: TerrainType, west: TerrainType)
        -> TileDefinition
    {
        TileDefinition(
            id: id, deck: .regular, edges: [.north: north, .east: east, .south: south, .west: west], connections: [])
    }

    // Four cardinal frontier cells are visible. A tile with one forest edge fits each at exactly one rotation.
    func testLegalCellsChooseOnlyMatchingRotation() {
        let origin = tile("origin", north: .forest, east: .forest, south: .forest, west: .forest)
        let next = tile("next", north: .forest, east: .grass, south: .grass, west: .grass)
        var board = BoardSnapshot()
        board.place(
            BoardTile(
                instance: .init(definitionID: origin.id, coordinate: .init(x: 0, y: 0), rotation: .degrees0),
                definition: origin))
        let cells = CampTablePresentation.cells(for: next, on: board)
        XCTAssertEqual(cells.count, 4)
        XCTAssertEqual(
            cells.map(\.coordinate), [.init(x: 0, y: -1), .init(x: -1, y: 0), .init(x: 1, y: 0), .init(x: 0, y: 1)])
        XCTAssertTrue(cells.allSatisfy { $0.rotations.count == 1 })
        XCTAssertEqual(cells.first?.rotations, [.degrees0])
        XCTAssertEqual(cells.last?.rotations, [.degrees180])
        XCTAssertEqual(CampTablePresentation.nextCell(after: nil, in: cells), cells.first)
        XCTAssertEqual(CampTablePresentation.nextCell(after: cells.last?.coordinate, in: cells), cells.first)
        XCTAssertEqual(CampTablePresentation.nextCell(after: cells.first?.coordinate, in: cells), cells[1])
        XCTAssertEqual(CampTablePresentation.nextCell(after: .init(x: 120, y: 120), in: cells), cells.first)
        XCTAssertNil(CampTablePresentation.nextCell(after: nil, in: []))
        XCTAssertEqual(CampTablePresentation.nextLegalCell(after: nil, in: cells, rotation: .degrees180), cells.last)
        XCTAssertTrue(CampTablePresentation.cells(for: nil, on: board).isEmpty)
        let wrong = tile("river", north: .river, east: .river, south: .river, west: .river)
        XCTAssertTrue(CampTablePresentation.cells(for: wrong, on: board).isEmpty)
        XCTAssertEqual(
            CampTablePresentation.cells(for: next, on: BoardSnapshot()).map(\.coordinate), [.init(x: 0, y: 0)])
    }

    // Accessible hints describe the real edges after rotation and never speak the asset identifier.
    func testTileHintsRespectOrientationAndLanguage() {
        let land = tile("REG_INTERNAL_IDENTIFIER", north: .river, east: .grass, south: .forest, west: .grass)
        XCTAssertEqual(CampTablePresentation.landscape(land, locale: en), "Forest river")
        XCTAssertEqual(CampTablePresentation.landscape(land, locale: ru), "Лесная река")
        XCTAssertEqual(
            CampTablePresentation.edges(land, rotation: .degrees90, locale: en),
            "Top — meadow, Right — river, Bottom — meadow, Left — forest")
        XCTAssertTrue(CampTablePresentation.edges(land, rotation: .degrees90, locale: ru).contains("Справа — река"))
        let assets = TileAssets(fish: 2, animals: [.deer, .mammoth, .deer], mushrooms: 0, menhir: false)
        let site = TileDefinition(
            id: "secret-art-id", deck: .regular, edges: land.edges,
            connections: [.init(id: 1, from: .north, to: .south, featureType: .grassland, assets: assets)])
        let clues = CampTablePresentation.tileClues(site, rotation: .degrees0, locale: en)
        XCTAssertTrue(clues.contains("Mammoth × 1"))
        XCTAssertTrue(clues.contains("Deer × 2"))
        XCTAssertTrue(clues.contains("Fish × 2"))
        XCTAssertFalse(clues.contains(site.id))
        XCTAssertFalse(clues.contains("Tiger"))
        XCTAssertEqual(
            CampTablePresentation.role(.tribeMember(.standing), terrain: .riverSegment, locale: en), "Fisher")
        XCTAssertEqual(CampTablePresentation.role(.tribeMember(.standing), terrain: .forest, locale: en), "Gatherer")
        XCTAssertEqual(CampTablePresentation.role(.tribeMember(.lying), terrain: .grassland, locale: ru), "Охотник")
        XCTAssertEqual(CampTablePresentation.role(.hut, terrain: .riverSystem, locale: ru), "Хижина")
    }

    // The accessible turn includes the actual seat and phase. A finished game names no active seat.
    func testTurnAnnouncementFollowsTheGamePhase() {
        let first = CampTablePresentation.turnAnnouncement(name: "Cedar", phase: .placement, locale: en)
        XCTAssertEqual(first.label, "Clan turn")
        XCTAssertEqual(first.value, "Cedar · Place a land tile")
        let claim = CampTablePresentation.turnAnnouncement(name: "Кедр", phase: .meepleAction, locale: ru)
        XCTAssertEqual(claim.label, "Ход клана")
        XCTAssertEqual(claim.value, "Кедр · Выбрать роль или пропустить")
        let end = CampTablePresentation.turnAnnouncement(name: "Кедр", phase: .finalScoring, locale: ru)
        XCTAssertEqual(end.label, "Итоги партии")
        XCTAssertEqual(end.value, "Партия завершена")
    }

    // Historical records include raw topology/debug data. Only player events and real score numbers appear.
    func testHistoricalJournalWithTiedScore() throws {
        let names: [PlayerColor: String] = [.red: "Ruby", .yellow: "Sunny"]
        XCTAssertEqual(CampTablePresentation.emblem("star.fill"), "star.fill")
        XCTAssertEqual(CampTablePresentation.emblem("unknown.old.symbol"), "person.fill")
        XCTAssertEqual(CampTablePresentation.emblem(nil), "person.fill")
        let debug = GameLogEvent(category: .system, message: "Debug Slot Info", detail: "FeatureID(rawValue: 9)")
        XCTAssertNil(CampTablePresentation.history(debug, names: names, locale: en))
        let placement = GameLogEvent(
            category: .placement, message: "Red placed tile REG_LAKE_01", detail: "Rotation: 90°", relatedPlayer: .red
        )
        let row = try XCTUnwrap(CampTablePresentation.history(placement, names: names, locale: ru))
        XCTAssertEqual(row.title, "Выложен тайл местности")
        XCTAssertEqual(row.detail, "Ruby")
        XCTAssertTrue(row.accessibilityValue(locale: ru).hasPrefix("Ruby · "))
        XCTAssertFalse(row.accessibilityValue(locale: ru).contains("REG_"))
        let score = GameLogEvent(
            category: .scoring, message: "Scored 5 on riverSystem", detail: "Winners: YELLOW, RED")
        let scored = try XCTUnwrap(CampTablePresentation.history(score, names: names, locale: en))
        XCTAssertEqual(scored.title, "Water system · +5")
        XCTAssertEqual(scored.detail, "Sunny, Ruby")
        let undo = GameLogEvent(category: .scoring, message: "Undo reverted special tile bonus", detail: "-3")
        XCTAssertEqual(CampTablePresentation.history(undo, names: names, locale: en)?.title, "Bonus undone · -3")
        let hut = GameLogEvent(
            category: .meeple, message: "Red placed Hut", detail: "FeatureID(rawValue: 31)", relatedPlayer: .red)
        XCTAssertEqual(CampTablePresentation.history(hut, names: names, locale: ru)?.title, "Построена хижина")
    }
}
