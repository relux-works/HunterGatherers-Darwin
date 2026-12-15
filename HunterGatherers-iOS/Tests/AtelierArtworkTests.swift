import HunterGatherersCore
import UIKit
import XCTest
@testable import TundraClans

final class AtelierArtworkTests: XCTestCase {
    private let id = "REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01"
    private let seasons: [TileSkin] = [.summer, .ochre, .snow, .aurora]

    // Sample one authored point from a native original-color rendition using UIKit's top-left image space.
    @MainActor private func pixel(_ image: UIImage, side: Int, x: Int, y: Int) throws -> [Int] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            image.draw(in: CGRect(x: CGFloat(-x), y: CGFloat(-y), width: CGFloat(side), height: CGFloat(side)))
        }
        let output = try XCTUnwrap(sample.cgImage)
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { raw in
            let bitmap = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            bitmap.draw(output, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes.map(Int.init)
    }

    // These sRGB reference points are inside original deer/menhir shapes removed in the counterfactual SVG,
    // or the fisher's colored clothing. Missing <use> paths, template tint, a role mix-up and a blank image fail.
    @MainActor func testNativeRenditionsRetainAuthoredMarksAndClanColors() throws {
        let references = [
            (TileSkin.summer, 60,74,0x3b2522, 330,318,0xab7442, 20,60),
            (.ochre, 64,80,0x381e19, 300,316,0xf1cb7f, 49,66),
            (.snow, 60,71,0x222440, 288,316,0xfff7dc, 37,49),
            (.aurora, 82,53,0xca784f, 324,314,0xc7ddea, 19,56)
        ]
        let ui = { (name: String) in UIImage(named: name, in: Bundle.main, compatibleWith: nil) }
        func compare(_ result: [Int], _ rgb: Int) {
            for (value, wanted) in zip(result, [(rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255, 255]) {
                XCTAssertLessThanOrEqual(abs(value - wanted), 12, "Original-color SVG pixel")
            }
        }
        for (skin, x, y, deer, sx, sy, stone, tx, ty) in references {
            let tile = try XCTUnwrap(ui(skin.imageName(for: id)))
            compare(try pixel(tile, side: 400, x: x, y: y), deer)
            compare(try pixel(tile, side: 400, x: sx, y: sy), stone)
            for (clan, clothing) in [(PlayerColor.red, 0xed856e), (.blue, 0x86c4dc)] {
                let name = try XCTUnwrap(skin.token("fisher", color: clan))
                let figure = try XCTUnwrap(ui(name))
                compare(try pixel(figure, side: 100, x: tx, y: ty), clothing)
                XCTAssertEqual(try pixel(figure, side: 100, x: 0, y: 0).last, 0)
            }
        }
    }

    // Bad data falls back to the tile's original feature geometry. Duplicate IDs must never win by order.
    func testMalformedArtistSitesAreRejected() throws {
        func data(_ items: String) -> Data { Data(("{\"ID\":{\"features\":[" + items + "]}}").utf8) }
        let site = #"{"connection_id":0,"type":"FOREST","x":0.5,"y":0.5,"size":0.3}"#
        XCTAssertNotNil(AtelierAnchors(data: data(site)))
        XCTAssertNil(AtelierAnchors(data: data(site + "," + site)))
        XCTAssertNil(AtelierAnchors(data: data(site.replacingOccurrences(of: "0.3", with: "0.8"))))
        XCTAssertNil(AtelierAnchors(data: data(site.replacingOccurrences(of: "FOREST", with: "CAVE"))))
    }

    // Eligible connections preserve the source site, size and upright rectangle in every orientation.
    // Lake-center connections and malformed/unrelated lookups cannot become extra legal roles.
    @MainActor func testAllAnchorsAndColdCampPolicy() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "tile_db_new", withExtension: "json"))
        let tiles = try JSONDecoder().decode(TileDatabase.self, from: Data(contentsOf: url)).tiles
        let atlas = try XCTUnwrap(AtelierAnchors.bundled)
        var count = 0
        for tile in tiles {
            let sites = try XCTUnwrap(atlas.sites(for: tile), tile.id)
            count += sites.count
            for connection in tile.connections {
                if connection.featureType == .lake { XCTAssertNil(sites[connection.id]); continue }
                let site = try XCTUnwrap(sites[connection.id])
                let rect = CGRect(x: 10, y: 20, width: 285, height: 285)
                var x = site.x, y = site.y
                for rotation in 0..<4 {
                    let box = site.frame(in: rect, rotation: rotation)
                    XCTAssertEqual(box.midX, rect.minX + x*285, accuracy: 1e-8)
                    XCTAssertEqual(box.midY, rect.minY + y*285, accuracy: 1e-8)
                    XCTAssertEqual(box.width, site.size*285, accuracy: 1e-8)
                    XCTAssertEqual(box.height, box.width)
                    (x, y) = (1-y, x)
                }
            }
        }
        XCTAssertEqual(count, 386)
        let tile = try XCTUnwrap(tiles.first { $0.id == id })
        let water = try XCTUnwrap(atlas.sites(for: tile)?[0])
        let example = water.frame(in: CGRect(x: 0, y: 0, width: 400, height: 400), rotation: 0)
        XCTAssertEqual(example.minX, 111, accuracy: 1e-8)
        XCTAssertEqual(example.minY, 47, accuracy: 1e-8)
        XCTAssertEqual(example.width, 126, accuracy: 1e-8)
        XCTAssertEqual(example.height, 126, accuracy: 1e-8)
        for skin in seasons {
            let appearance = CampTileAppearance.modern(skin)
            XCTAssertEqual(appearance.campOverlay(for: tile) != nil, skin == .snow || skin == .aurora)
            XCTAssertNil(appearance.image(for: "UNKNOWN_TILE"))
            XCTAssertNil(skin.token("pass", color: .yellow))
            XCTAssertEqual(CampTileAppearance(catalog: .legacy, modern: skin, mode: .assets, ancient: .firstLight), .firstLight)
        }
    }
}
