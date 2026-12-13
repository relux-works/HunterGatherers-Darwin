import HunterGatherersCore
import HunterGatherersGameLoop
import XCTest
#if os(iOS) || os(macOS)
import CoreGraphics
import SwiftUI
#endif

#if canImport(TundraClans)
    @testable import TundraClans
#endif

final class MeepleActionMenusOverlayTests: XCTestCase {
    // Both pieces remain at their actual river/system targets. Duplicate offers display just once,
    // and holding only one kind of piece still leaves the other menu item correctly disabled.
    func testWaterPairKeepsBothNamesAndTargets() {
        let fisher = make(2, 7, .riverSegment, .meeple(.standing))
        let hut = make(2, 8, .riverSystem, .hut)
        let ground = make(3, 10, .grassland, .meeple(.lying))
        let pair = CampFollowerMarker.distinctChoices([fisher, fisher, hut, hut])
        XCTAssertEqual(pair.map(CampFollowerMarker.code), ["fisher", "hut"])
        XCTAssertEqual(pair.map(\.featureID), [fisher.featureID, hut.featureID])
        XCTAssertEqual(pair.map(\.connectionID), [2, 2])
        XCTAssertEqual(pair.map { CampFollowerMarker.title($0, locale: Locale(identifier: "ru")) }, ["Рыбак", "Хижина"])
        XCTAssertEqual(CampFollowerMarker.distinctChoices([ground, ground]).map(CampFollowerMarker.code), ["hunter"])
        XCTAssertTrue(CampFollowerMarker.distinctChoices([]).isEmpty)
        XCTAssertFalse(CampFollowerMarker.available(hut, inventory: .init(meepleCount: 1, hutCount: 0)))
        XCTAssertTrue(CampFollowerMarker.available(fisher, inventory: .init(meepleCount: 1, hutCount: 0)))
    }

    #if os(iOS) || os(macOS)
    // Render the actual shared badge content. The paired badge must match both full native paths,
    // and a one-role or duplicate-only site must match the earlier 62%-diameter single drawing.
    @MainActor func testPairedRoleInkAndUnchangedSingleBadge() throws {
        let side: CGFloat = 50
        func rendered<V: View>(_ view: V) throws -> Data {
            let renderer = ImageRenderer(content: view.foregroundStyle(Color.black).background(Color.white))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width, 100)
            XCTAssertEqual(image.height, 100)
            // Compare RGBA pixels only; a CGImage provider can have platform-specific row padding.
            var pixels = [UInt8](repeating: 0, count: 100 * 100 * 4)
            try pixels.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 100, height: 100,
                    bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 100, height: 100))
            }
            return Data(pixels)
        }
        func badge(_ roles: [String]) throws -> Data {
            try rendered(CampRoleBadgeGlyphs(roles: roles, diameter: side, singleSide: side * 0.62) {
                CampRoleGlyph(role: $0)
            })
        }
        let single = try rendered(CampRoleGlyph(role: "fisher").frame(width: 31, height: 31).frame(width: side, height: side))
        let both = try rendered(HStack(spacing: 0) {
            CampRoleGlyph(role: "fisher").padding(1)
            CampRoleGlyph(role: "hut").padding(1)
        }.padding(4).frame(width: side, height: side))
        XCTAssertNotEqual(single, both)
        XCTAssertEqual(try badge(["fisher"]), single)
        XCTAssertEqual(try badge(["fisher", "fisher"]), single)
        XCTAssertEqual(try badge(["fisher", "hut"]), both)
        XCTAssertEqual(try badge(["fisher", "hut", "hut"]), both)
        XCTAssertNotEqual(try badge(["hut"]), both)
        let fisher = make(2, 7, .riverSegment, .meeple(.standing))
        let hut = make(2, 8, .riverSystem, .hut)
        let singleLocal = try rendered(CampFollowerMarker.badge(for: [fisher], diameter: side))
        let pairLocal = try rendered(CampFollowerMarker.badge(for: [fisher, hut], diameter: side))
        XCTAssertNotEqual(singleLocal, pairLocal)
        XCTAssertNotEqual(try rendered(CampFollowerMarker.badge(for: [hut], diameter: side)), pairLocal)
        XCTAssertEqual(try rendered(CampFollowerMarker.badge(for: [fisher, fisher], diameter: side)), singleLocal)
        XCTAssertEqual(try rendered(CampFollowerMarker.badge(for: [fisher, hut, hut], diameter: side)), pairLocal)
    }
    #endif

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
