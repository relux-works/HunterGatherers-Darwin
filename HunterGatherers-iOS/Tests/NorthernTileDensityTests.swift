import Foundation
import XCTest
#if canImport(TundraClans)
@testable import TundraClans
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

final class NorthernTileDensityTests: XCTestCase {
    // Resolution follows displayed physical pixels, including 1x, 2x and 3x displays, rather than tile zoom alone.
    func testPhysicalThresholdAndOriginalThumbnailIdentity() {
        let small = "NorthernPreviews/START_01", large = "TILES_TUNDRA_DETAIL/START_01"
        XCTAssertEqual(TileSkin.northern.imageName(for: "START_01"), "TILES_TUNDRA/START_01")
        let thumbnailWidths: [Double] = [0, 72, 143.99, 144, 72 * 2, .nan, .infinity]
        for pixels in thumbnailWidths {
            var requested: [String] = []
            let choice = TileSkin.northernPainting(for: "START_01", pixelSize: pixels) { name in requested.append(name); return name }
            XCTAssertEqual(choice, small); XCTAssertEqual(requested, [small])
        }
        let detailedWidths: [Double] = [144.01, 50 * 3, 144 * 2, 285 * 2, 285 * 3]
        for pixels in detailedWidths {
            var requested: [String] = []
            let choice = TileSkin.northernPainting(for: "START_01", pixelSize: pixels) { name in requested.append(name); return name }
            XCTAssertEqual(choice, large); XCTAssertEqual(requested, [large])
        }
        XCTAssertEqual(TileSkin.raster.imageName(for: "START_01", pixelSize: 600), "TILES_RASTER/START_01_768")
        XCTAssertEqual(TileSkin.illustrated.imageName(for: "START_01", pixelSize: 600), "TILES_ILLUSTRATED/START_01")
    }

    // Missing art at either size falls back to the original. A small board never asks for a full-resolution tile.
    func testMissingDetailFallsBackOnlyToItsOwnThumbnail() {
        let small = "TILES_TUNDRA/START_01", large = "TILES_TUNDRA_DETAIL/START_01"
        var queries: [String] = []
        let choice = TileSkin.northernPainting(for: "START_01", pixelSize: 600) { key -> String? in
            queries.append(key); return key == small ? key : nil
        }
        XCTAssertEqual(choice, small); XCTAssertEqual(queries, [large, small])
        queries = []
        let preview = TileSkin.northernPainting(for: "START_01", pixelSize: 64) { key -> String? in
            queries.append(key); return key == small ? key : nil
        }
        XCTAssertEqual(preview, small); XCTAssertEqual(queries, ["NorthernPreviews/START_01", small])
        let neither: String? = TileSkin.northernPainting(for: "MISSING_ART", pixelSize: 600) { _ in nil }
        XCTAssertNil(neither)
    }

    #if canImport(UIKit) || canImport(AppKit)
    // The app test uses the real compiled catalog. Both resolutions must decode for every 97-tile northern definition.
    @MainActor func testEveryCompiledNorthernPaintingHasBothPixelSizes() throws {
        struct Catalog: Decodable { struct Definition: Decodable { let id: String }; let tiles: [Definition] }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "tile_db_new", withExtension: "json"))
        let ids = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).tiles.map(\.id)
        XCTAssertEqual(Set(ids).count, 97)
        func width(_ key: String) -> Int? {
            let directory = TileSkin.northernPreviewDirectory
            if key.hasPrefix(directory + "/") {
                guard let url = Bundle.main.url(
                    forResource: String(key.dropFirst(directory.count + 1)), withExtension: "png", subdirectory: directory
                ) else { return nil }
                #if canImport(UIKit)
                return UIImage(contentsOfFile: url.path)?.cgImage?.width
                #else
                return NSImage(contentsOf: url)?.representations.map(\.pixelsWide).max()
                #endif
            }
            #if canImport(UIKit)
            return UIImage(named: key, in: .main, compatibleWith: nil)?.cgImage?.width
            #else
            return NSImage(named: NSImage.Name(key))?.representations.map(\.pixelsWide).max()
            #endif
        }
        for id in ids {
            XCTAssertEqual(width("NorthernPreviews/" + id), 144, id)
            XCTAssertEqual(width("TILES_TUNDRA/" + id), 144, id)
            XCTAssertEqual(TileSkin.northernPainting(for: id, pixelSize: 144, load: width), 144, id)
            XCTAssertEqual(TileSkin.northernPainting(for: id, pixelSize: 145, load: width), 432, id)
        }
    }
    #endif
}
