import HunterGatherersCore
import HunterGatherersGameLoop
import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif

final class MeepleActionMenusOverlayTests: XCTestCase {
    // Three fishing arms and two legal hunting grounds remain distinct even if links share a feature elsewhere on the board.
    func testPhysicalSitesKeepTheirActionsAndExactTargets() {
        let original = [
            make(0, 7, .riverSegment, .meeple(.standing)), make(0, 9, .riverSystem, .hut),
            make(1, 7, .riverSegment, .meeple(.standing)), make(1, 9, .riverSystem, .hut),
            make(2, 8, .riverSegment, .meeple(.standing)), make(2, 9, .riverSystem, .hut),
            make(3, 10, .grassland, .meeple(.lying)), make(5, 11, .grassland, .meeple(.lying)),
        ]
        let highlights = MeepleHighlights(tileCoordinate: .init(x: 2, y: 1), anchors: original)
        let all = CampFollowerMarker.sites(in: highlights)
        XCTAssertEqual(all.map(\.id), [0, 1, 2, 3, 5])
        XCTAssertEqual(all[0].choices.map(\.featureID.rawValue), [7, 9])
        XCTAssertEqual(CampFollowerMarker.sites(in: highlights, role: "fisher").map(\.id), [0, 1, 2])
        XCTAssertEqual(CampFollowerMarker.sites(in: highlights, role: "hut").map(\.id), [0, 1, 2])
        XCTAssertEqual(CampFollowerMarker.sites(in: highlights, role: "hunter").map(\.id), [3, 5])
        XCTAssertTrue(CampFollowerMarker.sites(in: highlights, role: "gatherer").isEmpty)
        XCTAssertEqual(CampFollowerMarker.title(original[0], locale: Locale(identifier: "en")), "Fisher")
        XCTAssertEqual(CampFollowerMarker.title(original[1], locale: Locale(identifier: "ru")), "Хижина")
        XCTAssertFalse(CampFollowerMarker.available(original[0], inventory: .init(meepleCount: 0, hutCount: 1)))
        XCTAssertTrue(CampFollowerMarker.available(original[1], inventory: .init(meepleCount: 0, hutCount: 1)))
    }

    private func make(
        _ connection: Int, _ feature: Int, _ terrain: FeatureType, _ kind: MeepleHighlights.AnchorHighlight.Kind
    ) -> MeepleHighlights.AnchorHighlight {
        .init(
            connectionID: connection, featureID: FeatureID(feature), featureType: terrain,
            anchor: .init(
                connectionID: connection, type: terrain.rawValue, x: 0.2 + Double(connection) * 0.1, y: 0.3),
            isOpen: true, kind: kind)
    }
}
