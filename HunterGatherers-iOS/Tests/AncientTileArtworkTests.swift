import Foundation
import HunterGatherersCore
import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif

final class AncientTileArtworkTests: XCTestCase {
    // START_01 is shared across editions. The catalog always decides the namespace, including when restoring a fresh board.
    func testCatalogOwnsTheStartingTileAndPreferences() {
        let early = CampTileAppearance(catalog: .legacy, modern: .raster, mode: .skeleton, ancient: .firstLight)
        XCTAssertEqual(early.assetName(for: "START_01"), "TILES_DAWN/START_01")
        XCTAssertNil(
            CampTileAppearance(catalog: .legacy, modern: .northern, mode: .assets, ancient: .trailMap).assetName(
                for: "START_01"))
        XCTAssertNil(
            CampTileAppearance(catalog: nil, modern: .raster, mode: .assets, ancient: .firstLight).assetName(
                for: "START_01"))
        XCTAssertEqual(
            CampTileAppearance(catalog: .new, modern: .raster, mode: .assets, ancient: .firstLight).assetName(
                for: "START_01"), "TILES_RASTER/START_01_384")
        XCTAssertNil(
            CampTileAppearance(catalog: .new, modern: .northern, mode: .skeleton, ancient: .firstLight).assetName(
                for: "START_01"))
        XCTAssertEqual(AncientTileStyle.firstLight.title(Locale(identifier: "ru_RU")), "Первый свет")
    }

    // Only valid artwork positions for a real connection on a painted ancient tile replace its presentation anchor.
    func testMissingPaintingMetadataAndUnknownConnectionsFallBack() throws {
        let original = VisualAnchor(connectionID: 2, type: "FOREST", x: 0.1, y: 0.8)
        let definition = TileDefinition(
            id: "START_01", deck: .start, edges: [:],
            connections: [.init(id: 2, from: .north, to: .west, featureType: .forest)],
            visualAnchors: .init(features: [original]))
        func atlas(_ coordinate: String, version: Int = 1) throws -> FirstLightAtlas {
            try JSONDecoder().decode(
                FirstLightAtlas.self,
                from: Data(
                    "{\"version\":\(version),\"tiles\":{\"START_01\":{\"2\":{\"x\":\(coordinate),\"y\":0.6},\"9\":{\"x\":0.4,\"y\":0.9}}}}"
                        .utf8))
        }
        let metadata = try atlas("0.42")
        let painted = CampTileAppearance.firstLight.displayAnchors(for: definition, atlas: metadata, painted: true)
        XCTAssertEqual(Set(painted.keys), [2])
        XCTAssertEqual(painted[2]?.x, 0.42)
        XCTAssertEqual(painted[2]?.y, 0.6)
        XCTAssertEqual(definition.visualAnchors?.features.first?.x, original.x)
        XCTAssertFalse(metadata.covers(definition), "Unknown binding must not silently replace terrain")
        XCTAssertEqual(
            CampTileAppearance.firstLight.displayAnchors(for: definition, atlas: metadata, painted: false)[2]?.x,
            original.x)
        XCTAssertEqual(
            CampTileAppearance.modern(.raster).displayAnchors(for: definition, atlas: metadata, painted: true)[2]?.x,
            original.x)
        XCTAssertEqual(
            CampTileAppearance.firstLight.displayAnchors(for: definition, atlas: try atlas("1.2"), painted: true)[2]?
                .x, original.x)
        XCTAssertEqual(
            CampTileAppearance.firstLight.displayAnchors(
                for: definition, atlas: try atlas("0.5", version: 2), painted: true)[2]?.x, original.x)
    }

    // Every painted PNG is paired with all and only the catalog's actual connections, and no existing anchor is mutated.
    func testRealFirstLightGeometryAcrossTheOldCatalog() throws {
        func url(_ resource: String) throws -> URL {
            if let root = ProcessInfo.processInfo.environment["TUNDRA_FIRST_LIGHT_SPECS"] {
                return URL(fileURLWithPath: root).appendingPathComponent(resource + ".json")
            }
            return try XCTUnwrap(Bundle.main.url(forResource: resource, withExtension: "json"))
        }
        let catalog = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: url("tile_db")))
        let atlas = try JSONDecoder().decode(FirstLightAtlas.self, from: Data(contentsOf: url("first_light_anchors")))
        XCTAssertEqual(catalog.tiles.count, 95)
        XCTAssertEqual(Set(catalog.tiles.map(\.id)), Set(atlas.tiles.keys))
        var total = 0
        for tile in catalog.tiles {
            XCTAssertTrue(atlas.covers(tile))
            let drawn = CampTileAppearance.firstLight.displayAnchors(for: tile, atlas: atlas, painted: true)
            XCTAssertEqual(Set(drawn.keys), Set(tile.connections.map(\.id)))
            for (id, a) in drawn {
                XCTAssertEqual(a.x, atlas.tiles[tile.id]?[String(id)]?.x)
                XCTAssertEqual(a.y, atlas.tiles[tile.id]?[String(id)]?.y)
                XCTAssertTrue((0...1).contains(a.x) && (0...1).contains(a.y))
            }
            let preserved = CampTileAppearance.trailMap.displayAnchors(for: tile, atlas: atlas, painted: true)
            for original in tile.visualAnchors?.features ?? [] {
                XCTAssertEqual(preserved[original.connectionID]?.x, original.x)
                XCTAssertEqual(preserved[original.connectionID]?.y, original.y)
            }
            total += drawn.count
        }
        XCTAssertEqual(total, 274)
    }

    #if canImport(SwiftUI)
        // These are the compiled app's real namespaced paintings. Missing graphics and unknown saves must still render the original map.
        @MainActor func testEveryBundledAncientPaintingHasItsOwnAnchorMap() throws {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "tile_db", withExtension: "json"))
            let definitions = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: url)).tiles
            let atlas = try XCTUnwrap(FirstLightAtlas.bundled)
            XCTAssertEqual(definitions.count, 95)
            XCTAssertEqual(atlas.version, 1)
            XCTAssertEqual(Set(atlas.tiles.keys), Set(definitions.map(\.id)))
            var connections = 0
            for tile in definitions {
                XCTAssertNotNil(CampTileAppearance.firstLight.image(for: tile), tile.id)
                XCTAssertEqual(
                    Set(atlas.tiles[tile.id]?.keys.map { $0 } ?? []), Set(tile.connections.map { String($0.id) }),
                    tile.id)
                let mapped = CampTileAppearance.firstLight.anchors(for: tile)
                XCTAssertEqual(Set(mapped.keys), Set(tile.connections.map(\.id)), tile.id)
                connections += mapped.count
            }
            XCTAssertEqual(connections, 274)
            XCTAssertNil(CampTileAppearance.firstLight.image(for: "MISSING_DAWN_PAINTING"))
            XCTAssertNil(CampTileAppearance.trailMap.image(for: "START_01"))
        }
    #endif
}
