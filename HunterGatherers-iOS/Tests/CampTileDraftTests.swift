import HunterGatherersCore
import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif

#if canImport(UIKit) && canImport(SwiftUI)
    import SwiftUI
    import UIKit
#endif

final class CampTileDraftTests: XCTestCase {
    // At the observed 390pt phone width both the large hand and a two-row legend have
    // space. A short phone or accessibility type still leaves a usable map above the scrollable tray.
    func testCompactTrayReservesBothTurnPhasesFromTheOuterViewport() {
        let phone = CGSize(width: 390, height: 715 + 1.0 / 3)
        let hand = CampHandSize.side(in: phone, desktop: false)
        let tray = CampCompactTray.height(in: phone, handSide: hand, textLine: 22, accessibility: false)
        XCTAssertEqual(tray, 184)
        XCTAssertEqual(phone.height - tray, 531 + 1.0 / 3, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(tray, hand + 20 + 8 + 44)
        let summaryAndInsets: CGFloat = 77
        let twoRoleRows: CGFloat = 92
        XCTAssertGreaterThanOrEqual(tray, summaryAndInsets + twoRoleRows)
        let short = CGSize(width: 320, height: 295)
        for accessibility in [false, true] {
            let bounded = CampCompactTray.height(in: short, handSide: 96, textLine: 38, accessibility: accessibility)
            XCTAssertEqual(bounded, 153)
            XCTAssertGreaterThan(short.height - bounded, 140)
        }
        XCTAssertGreaterThan(CampCompactTray.height(in: phone, handSide: hand, textLine: 36, accessibility: false), tray)
        XCTAssertEqual(CampCompactTray.height(in: .zero, handSide: 96, textLine: 22, accessibility: false), 0)
    }

    #if canImport(UIKit) && canImport(SwiftUI)
    // Size the actual SwiftUI legend using the simulator's native fonts. At normal type size
    // two long names occupy one row, and four roles need no more than two full rows.
    @MainActor func testBilingualRoleLegendUsesWholeWordsAtPhoneWidths() {
        let phoneWidths: [CGFloat] = [320, 375, 390, 430]
        for width in phoneWidths {
            for language in ["en", "ru"] {
                func measured(_ roles: [String], type: DynamicTypeSize = .large) -> CGSize {
                    let legend = CampRoleLegend(roles: roles, selected: nil, pick: { _ in })
                        .environment(\.locale, Locale(identifier: language)).dynamicTypeSize(type)
                    let host = UIHostingController(rootView: legend)
                    return host.sizeThatFits(in: CGSize(width: width - 28, height: 1000))
                }
                let one = measured(["gatherer"])
                let two = measured(["gatherer", "hunter"])
                let all = measured(["gatherer", "fisher", "hunter", "hut"])
                XCTAssertGreaterThanOrEqual(one.height, 43)
                XCTAssertEqual(two.height, one.height, accuracy: 1)
                XCTAssertLessThanOrEqual(all.height, one.height * 2 + 5)
                XCTAssertLessThanOrEqual(all.width, width - 27)
                let large = measured(["gatherer", "fisher", "hunter", "hut"], type: .accessibility3)
                XCTAssertGreaterThanOrEqual(large.height, one.height)
                XCTAssertLessThanOrEqual(large.width, width - 27)
            }
        }
    }
    #endif

    private let origin = Coordinate(x: 0, y: 0)

    private func landscape(
        _ id: String, _ north: TerrainType, _ east: TerrainType, _ south: TerrainType, _ west: TerrainType
    ) -> TileDefinition {
        TileDefinition(
            id: id, deck: .regular, edges: [.north: north, .east: east, .south: south, .west: west], connections: [])
    }

    // Dropping commits no move. Even positions with no possible rotation stay editable at the chosen angle.
    func testMismatchSurvivesRelocationAndIndependentRotation() {
        let island = landscape("start", .forest, .river, .forest, .grass)
        let hand = landscape("hand", .forest, .grass, .grass, .grass)
        var board = BoardSnapshot()
        board.place(
            .init(
                instance: .init(definitionID: island.id, coordinate: origin, rotation: .degrees0), definition: island)
        )
        let mismatch = Coordinate(x: 0, y: 1)
        let impossible = Coordinate(x: 1, y: 0)
        var draft = CampTileDraft()
        XCTAssertTrue(draft.stage(mismatch, on: board, enabled: true))
        XCTAssertEqual(draft.rotation, .degrees0)
        XCTAssertFalse(draft.canConfirm(tile: hand, on: board, enabled: true))
        draft.quarterTurns -= 1
        XCTAssertEqual(draft.rotation, .degrees270)
        draft.quarterTurns += 1
        XCTAssertEqual(draft.rotation, .degrees0)
        XCTAssertTrue(draft.stage(impossible, on: board, enabled: true))
        for _ in 0..<4 {
            XCTAssertEqual(draft.coordinate, impossible)
            XCTAssertFalse(draft.canConfirm(tile: hand, on: board, enabled: true))
            draft.quarterTurns += 1
        }
        XCTAssertTrue(draft.stage(mismatch, on: board, enabled: true))
        draft.quarterTurns += 2
        XCTAssertTrue(draft.canConfirm(tile: hand, on: board, enabled: true))
        XCTAssertEqual(board.tilesMap.count, 1)
        XCTAssertFalse(draft.canConfirm(tile: hand, on: board, enabled: false))
        XCTAssertFalse(draft.canConfirm(tile: nil, on: board, enabled: true))
        for invalid in [Optional(origin), Coordinate(x: 8, y: 8), nil] {
            XCTAssertFalse(draft.stage(invalid, on: board, enabled: true))
            XCTAssertEqual(draft.coordinate, mismatch)
            XCTAssertEqual(draft.rotation, .degrees180)
        }
        XCTAssertFalse(draft.stage(impossible, on: board, enabled: false))
        XCTAssertEqual(draft.coordinate, mismatch)
        var changed = board
        changed.place(
            .init(
                instance: .init(definitionID: hand.id, coordinate: mismatch, rotation: .degrees180), definition: hand)
        )
        XCTAssertFalse(draft.canConfirm(tile: hand, on: changed, enabled: true))
        draft.clearPosition()
        XCTAssertNil(draft.coordinate)
        XCTAssertEqual(draft.rotation, .degrees180)
        XCTAssertFalse(draft.canConfirm(tile: hand, on: board, enabled: true))
    }

    // Context controls avoid the art and a blocking neighbor, and remain within a compact viewport.
    func testControlPlacementAndFiniteFeedback() {
        let phone = CampHandSize.side(in: .init(width: 390, height: 720), desktop: false)
        let smallMac = CampHandSize.side(in: .init(width: 430, height: 430), desktop: true)
        let largeMac = CampHandSize.side(in: .init(width: 1110, height: 840), desktop: true)
        XCTAssertTrue((100...119).contains(phone))
        XCTAssertTrue((84...110).contains(smallMac))
        XCTAssertTrue((132...154).contains(largeMac))
        XCTAssertLessThan(CampHandSize.side(in: .init(width: 700, height: 290), desktop: false), phone)
        let stage = CGRect(x: 0, y: 0, width: 390, height: 380)
        let size = CGSize(width: 176, height: 44)
        let tile = CGRect(x: 130, y: 120, width: 100, height: 100)
        let neighbor = tile.offsetBy(dx: 0, dy: 100)
        let center = CampPlacementAnchor.center(tile: tile, in: stage, controlSize: size, avoiding: [neighbor])
        let box = CGRect(
            x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        XCTAssertTrue(stage.contains(box))
        XCTAssertFalse(box.intersects(tile))
        XCTAssertFalse(box.intersects(neighbor))
        let corner = CGRect(x: -10, y: -18, width: 90, height: 90)
        let near = CampPlacementAnchor.center(tile: corner, in: stage, controlSize: size, avoiding: [])
        XCTAssertTrue(
            stage.contains(
                CGRect(
                    x: near.x - size.width / 2, y: near.y - size.height / 2, width: size.width, height: size.height)))
        let samples = stride(from: 0.0, through: 3.0, by: 0.05).map {
            CampMoveHighlight.opacity(elapsed: $0, reduceMotion: false)
        }
        XCTAssertGreaterThan(samples[0], 0)
        XCTAssertEqual(samples.last, 0)
        XCTAssertEqual(samples, samples.sorted(by: >))
        XCTAssertEqual(
            CampMoveHighlight.opacity(elapsed: 0.1, reduceMotion: true),
            CampMoveHighlight.opacity(elapsed: 1.5, reduceMotion: true))
        XCTAssertEqual(CampMoveHighlight.opacity(elapsed: 2, reduceMotion: true), 0)
    }

    // Exhaust both authored catalogs, including fallback anchors, at every rotation. The compact view also uses a
    // deliberately small manual zoom. Controls must remain distinct, visible, and clear of the active command strip.
    func testEveryCatalogRoleLayoutFitsAtAllAngles() throws {
        func catalog(_ name: String) throws -> [TileDefinition] {
            let path = ProcessInfo.processInfo.environment["TUNDRA_TEST_CATALOG"].map {
                URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent(name + ".json")
            }
            let url = try XCTUnwrap(path ?? Bundle.main.url(forResource: name, withExtension: "json"))
            return try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: url)).tiles
        }
        let early = try catalog("tile_db")
        let newer = try catalog("tile_db_new")
        XCTAssertEqual(early.count, 95)
        XCTAssertEqual(newer.count, 97)
        let extents = [
            CGSize(width: 320, height: 230), CGSize(width: 390, height: 490), CGSize(width: 930, height: 590),
        ]
        let bar = CGSize(width: 176, height: 44)
        var tested = 0
        for definition in early + newer {
            let sites = CampRoleLayout.catalogSites(definition)
            for k in 0..<4 {
                let rotated = sites.map { site -> CampRoleLayout.Site in
                    var p = site.anchor
                    for _ in 0..<k { p = CGPoint(x: 1 - p.y, y: p.x) }
                    return .init(id: site.id, anchor: p, protectsArtwork: site.protectsArtwork)
                }
                for (i, size) in extents.enumerated() {
                    let view = CGRect(origin: .zero, size: size)
                    let side =
                        i == 0
                        ? CGFloat(84) : CampRoleLayout.comfortableSide(anchors: rotated.map(\.anchor), viewport: size)
                    let hit: CGFloat = i == 0 ? 44 : 53
                    let tile = CGRect(
                        x: i == 0 ? 4 : (size.width - side) / 2, y: i == 0 ? 15 : (size.height - side) / 2,
                        width: side, height: side)
                    let camera = CGRect(x: 4, y: size.height - 58, width: 140, height: 54)
                    let center = CampPlacementAnchor.center(
                        tile: tile, in: view, controlSize: bar, avoiding: [camera])
                    let strip = CGRect(
                        x: center.x - bar.width / 2, y: center.y - bar.height / 2, width: bar.width,
                        height: bar.height)
                    let projected = rotated.map {
                        CampRoleLayout.Site(
                            id: $0.id,
                            anchor: CGPoint(x: tile.minX + $0.anchor.x * side, y: tile.minY + $0.anchor.y * side),
                            protectsArtwork: $0.protectsArtwork)
                    }
                    let points = CampRoleLayout.centers(
                        for: projected, tile: tile, viewport: view, hit: hit, avoiding: [strip, camera])
                    let items = Array(points.values)
                    guard points.count == projected.count else {
                        XCTFail("Missing site on \(definition.id), \(k), \(size)")
                        return
                    }
                    for (n, p) in items.enumerated() {
                        let target = CGRect(x: p.x - hit / 2, y: p.y - hit / 2, width: hit, height: hit)
                        guard view.contains(target), !strip.intersects(target), !camera.intersects(target),
                            !items[..<n].contains(where: { hypot($0.x - p.x, $0.y - p.y) < hit })
                        else {
                            XCTFail("Clipped or overlapping role on \(definition.id), \(k), \(size)")
                            return
                        }
                    }
                    tested += 1
                }
            }
        }
        XCTAssertEqual(tested, 2304)
        XCTAssertGreaterThanOrEqual(
            CampRoleLayout.comfortableSide(
                anchors: [
                    .init(x: 0.5, y: 0.18), .init(x: 0.24, y: 0.24), .init(x: 0.18, y: 0.5), .init(x: 0.77, y: 0.5),
                    .init(x: 0.24, y: 0.76), .init(x: 0.5, y: 0.81),
                ], viewport: .init(width: 390, height: 450)), 235)
        let before = CGRect(x: 200, y: 160, width: 130, height: 130)
        let viewport = CGRect(x: 0, y: 0, width: 780, height: 560)
        let side = CGFloat(230)
        let kept = CampPlacementAnchor.enlargedTileCenter(
            from: before, targetSide: side, viewport: viewport, preserving: .below)
        XCTAssertEqual(kept.y + side / 2, before.maxY)
        XCTAssertEqual(kept.x, before.midX)
        XCTAssertEqual(CampTileDraft.fit(of: .degrees0, among: []), .cannotFit)
        XCTAssertEqual(CampTileDraft.fit(of: .degrees0, among: [.degrees90]), .needsRotation)
        XCTAssertEqual(CampTileDraft.fit(of: .degrees90, among: [.degrees90]), .matches)
    }

    // Actual legal openings regress the compact bottom-corner conflict seen at 320×295 and 390×488.
    // The camera dock may move or yield to its tray menu. The primary control stays outside the tile within pointer reach.
    func testCompactLegalOpeningsKeepTheActionReachable() throws {
        let injected = ProcessInfo.processInfo.environment["TUNDRA_TEST_CATALOG"].map { URL(fileURLWithPath: $0) }
        let url = try XCTUnwrap(injected ?? Bundle.main.url(forResource: "tile_db_new", withExtension: "json"))
        let tiles = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: url)).tiles
        let start = try XCTUnwrap(tiles.first { $0.deck == .start })
        var board = BoardSnapshot()
        board.place(
            .init(instance: .init(definitionID: start.id, coordinate: origin, rotation: .degrees0), definition: start)
        )
        let bar = CGSize(width: 176, height: 44)
        var checks = 0
        for size in [
            CGSize(width: 320, height: 295), CGSize(width: 390, height: 488), CGSize(width: 900, height: 610),
        ] {
            let viewport = CGRect(origin: .zero, size: size)
            let side = min(1.35, max(0.8, min(size.width, size.height) / (96 * 3.2))) * 96
            let middle = CampPlacementAnchor.bounds(
                center: .init(x: viewport.midX, y: viewport.midY), size: .init(width: side, height: side))
            for point in board.openCoordinates {
                let offset = CGSize(width: CGFloat(point.x), height: -CGFloat(point.y))
                let before = middle.offsetBy(dx: offset.width * side, dy: offset.height * side)
                let previous = CampPlacementAnchor.placement(
                    tile: before, in: viewport, controlSize: bar, avoiding: [middle])
                for tile in tiles where tile.deck == .regular {
                    let desired = CampRoleLayout.comfortableSide(
                        anchors: CampRoleLayout.catalogSites(tile).map(\.anchor), viewport: size)
                    for angle in Rotation.allCases
                    where PlacementValidator().validate(definition: tile, at: point, rotation: angle, on: board)
                        .isValid
                    {
                        let layout = CampPlacementAnchor.roleFrame(
                            from: before, holding: previous, desired: desired, viewport: viewport, controlSize: bar,
                            relativeNeighbors: [.init(width: -offset.width, height: -offset.height)])
                        let strip = CampPlacementAnchor.bounds(center: layout.tools.center, size: bar)
                        let camera = CampPlacementAnchor.cameraDock(in: viewport, avoiding: [layout.tile, strip])
                        let pass = CGPoint(x: strip.minX + 66, y: strip.midY)
                        guard viewport.contains(strip), viewport.contains(layout.tile),
                            !strip.intersects(layout.tile), camera?.intersects(strip) != true,
                            hypot(pass.x - before.midX, pass.y - before.midY) <= side / 2 + 145
                        else {
                            XCTFail("Unreachable or obstructed follow-up: \(tile.id), \(point), \(size)")
                            return
                        }
                        if size.width == 900 {
                            XCTAssertLessThan(
                                hypot(
                                    layout.tools.center.x - previous.center.x,
                                    layout.tools.center.y - previous.center.y), 0.01)
                        }
                        checks += 1
                    }
                }
            }
        }
        XCTAssertEqual(checks, 1278)
    }

    // The three real fishing arms stay distinct and the hunter token moves away from the tiger's actual art anchor.
    func testOriginalLakeAndTigerArtworkWitnesses() throws {
        let url =
            ProcessInfo.processInfo.environment["TUNDRA_TEST_CATALOG"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.url(forResource: "tile_db_new", withExtension: "json")
        let catalog = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: try XCTUnwrap(url)))
        let lake = try XCTUnwrap(catalog.tiles.first { $0.id == "REG_LAKE_NWS_FISH2_01" })
        let arms = lake.connections.filter { $0.featureType == .riverSegment }
        XCTAssertEqual(arms.count, 3)
        let anchors = try XCTUnwrap(lake.visualAnchors?.features)
        let fishing = anchors.filter { a in arms.contains { $0.id == a.connectionID } }
        XCTAssertEqual(Set(fishing.map { "\($0.x)/\($0.y)" }).count, 3)
        let tile = try XCTUnwrap(catalog.tiles.first { $0.id == "REG_FOREST_WNE_MENHIR_TIGER_01" })
        let grass = try XCTUnwrap(tile.connections.first { $0.assets.animals.contains(.tiger) })
        let a = try XCTUnwrap(tile.visualAnchors?.features.first { $0.connectionID == grass.id })
        let rect = CGRect(x: 0, y: 0, width: 140, height: 140)
        let point = CGPoint(x: a.x * 140, y: a.y * 140)
        let drawn = CampFeatureMarker.center(for: point, in: rect, diameter: 34, containsArtwork: true)
        XCTAssertTrue(rect.insetBy(dx: 17, dy: 17).contains(drawn))
        XCTAssertGreaterThan(hypot(drawn.x - point.x, drawn.y - point.y), 17)
        XCTAssertEqual(CampFeatureMarker.center(for: point, in: rect, diameter: 34, containsArtwork: false), point)
    }
}
