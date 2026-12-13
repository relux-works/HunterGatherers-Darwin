import Foundation
import HunterGatherersCore
import XCTest

#if canImport(TundraClans)
  @testable import TundraClans
#endif

final class CampPaintedClueTests: XCTestCase {
  // At an extreme crop the artwork can fill all feasible space. Legal sites still retain separate
  // full-size hit areas and never cover the adjacent action bar just to improve an artwork score.
  func testPhysicalSiteControlsSurviveAnUnavoidableClue() {
    let view = CGRect(x: 0, y: 0, width: 169, height: 159)
    let tile = CGRect(x: 15, y: 10, width: 117, height: 117)
    let bar = CGRect(x: 12, y: 106, width: 120, height: 44)
    let sites = (0..<3).map {
      CampRoleLayout.Site(id: $0, anchor: CGPoint(x: 62 + $0, y: 66), protectsArtwork: true)
    }
    let placed = CampRoleLayout.centers(
      for: sites, tile: tile, viewport: view, hit: 44, avoiding: [bar], painted: [view])
    XCTAssertEqual(placed.count, sites.count)
    for (id, p) in placed {
      let hit = CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)
      XCTAssertTrue(view.contains(hit))
      XCTAssertFalse(bar.intersects(hit))
      for (other, q) in placed where other != id {
        XCTAssertGreaterThanOrEqual(hypot(p.x - q.x, p.y - q.y), 44)
      }
    }
  }

  private func resource(_ name: String) throws -> Data {
    #if os(Linux)
      let directory = try XCTUnwrap(
        ProcessInfo.processInfo.environment["TUNDRA_CLUE_TEST_RESOURCES"])
      return try Data(
        contentsOf: URL(fileURLWithPath: directory).appendingPathComponent(name + ".json"))
    #else
      return try Data(
        contentsOf: XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json")))
    #endif
  }

  // The true painted regions differ between the Northern, engraved and diagrammatic editions.
  // Missing data and malformed boxes must not protect the wrong tile or silently select another skin.
  func testArtworkNamespacesAndRotations() throws {
    let atlas = try XCTUnwrap(CampPaintedClues(data: resource("painted-clues")))
    let unit = CGRect(x: 0, y: 0, width: 256, height: 256)
    let id = "REG_FOREST_WNE_MENHIR_TIGER_01"
    let north = atlas.regions(.north, tile: id, rotation: 0, in: unit)
    XCTAssertEqual(north.count, 2)
    XCTAssertNotEqual(north, atlas.regions(.ink, tile: id, rotation: 0, in: unit))
    XCTAssertNotEqual(north, atlas.regions(.scout, tile: id, rotation: 0, in: unit))
    XCTAssertFalse(atlas.regions(.dawn, tile: "START_01", rotation: 0, in: unit).isEmpty)
    for r in 1...3 {
      let transformed = atlas.regions(.north, tile: id, rotation: r, in: unit)
      for (original, turned) in zip(north, transformed) {
        var middle = CGPoint(x: original.midX, y: original.midY)
        for _ in 0..<r { middle = .init(x: 256 - middle.y, y: middle.x) }
        XCTAssertEqual(turned.midX, middle.x, accuracy: 0.001)
        XCTAssertEqual(turned.midY, middle.y, accuracy: 0.001)
      }
    }
    XCTAssertEqual(
      CampTileAppearance.modern(.raster).clueFamily,
      CampTileAppearance.modern(.illustrated).clueFamily)
    XCTAssertTrue(atlas.regions(nil, tile: id, rotation: 0, in: unit).isEmpty)
    XCTAssertTrue(atlas.regions(.north, tile: "missing", rotation: 0, in: unit).isEmpty)
    XCTAssertNil(
      CampPaintedClues(data: Data(#"{"version":1,"families":{"north":{"tile":[[3,4,2,9]]}}}"#.utf8))
    )
  }

  // Both editions retain their exact tile sets. The twin tiger/deer groups on the old river each
  // use their First Light painting's own anchor and stay visible after rotation.
  func testOlderPaintedCatalogUsesItsOwnFootprints() throws {
    struct Manifest: Decodable { let families: [String: [String: [[Int]]]] }
    let data = try resource("painted-clues")
    let entries = try JSONDecoder().decode(Manifest.self, from: data).families
    let modern = try JSONDecoder().decode(TileDatabase.self, from: resource("tile_db_new")).tiles
    let early = try JSONDecoder().decode(TileDatabase.self, from: resource("tile_db")).tiles
    for key in ["north", "ink", "scout"] {
      XCTAssertEqual(Set(try XCTUnwrap(entries[key]).keys), Set(modern.map(\.id)))
    }
    XCTAssertEqual(Set(try XCTUnwrap(entries["dawn"]).keys), Set(early.map(\.id)))
    let atlas = try XCTUnwrap(CampPaintedClues(data: data))
    let anchors = try JSONDecoder().decode(
      FirstLightAtlas.self, from: resource("first_light_anchors"))
    let tile = try XCTUnwrap(early.first { $0.id == "REG_RIVER_STRAIGHT_04" })
    let points = CampTileAppearance.firstLight.displayAnchors(
      for: tile, atlas: anchors, painted: true)
    let viewport = CGRect(x: 0, y: 0, width: 390, height: 412)
    let rect = CGRect(x: 70, y: 58, width: 235, height: 235)
    for rotation in 0..<4 {
      let sites = try CampRoleLayout.catalogSites(tile).map { site in
        let anchor = try XCTUnwrap(points[site.id])
        var p = CGPoint(x: anchor.x, y: anchor.y)
        for _ in 0..<rotation { p = .init(x: 1 - p.y, y: p.x) }
        return CampRoleLayout.Site(
          id: site.id, anchor: .init(x: rect.minX + p.x * 235, y: rect.minY + p.y * 235),
          protectsArtwork: site.protectsArtwork)
      }
      let ink = atlas.regions(.dawn, tile: tile.id, rotation: rotation, in: rect)
      let placed = CampRoleLayout.centers(
        for: sites, tile: rect, viewport: viewport, hit: 53, avoiding: [], painted: ink)
      XCTAssertEqual(placed.count, sites.count)
      for site in sites {
        let p = try XCTUnwrap(placed[site.id])
        let token = CampFeatureMarker.settled(
          for: site.anchor, in: rect, diameter: 39,
          containsArtwork: site.protectsArtwork, painted: ink)
        for box in ink {
          let near = CGPoint(
            x: min(max(p.x, box.minX), box.maxX), y: min(max(p.y, box.minY), box.maxY))
          XCTAssertGreaterThanOrEqual(hypot(p.x - near.x, p.y - near.y), 26.5)
          XCTAssertFalse(
            box.intersects(CGRect(x: token.x - 19.5, y: token.y - 19.5, width: 39, height: 39)))
        }
      }
    }
  }

  // At real working zoom, every physical role remains accessible on the tiger/menhir, forest deer
  // and lake/deer fixtures and leaves the authored clue envelopes clear at each quarter turn.
  func testActiveAndSettledPiecesLeaveThePaintingsReadable() throws {
    let atlas = try XCTUnwrap(CampPaintedClues(data: resource("painted-clues")))
    let tiles = try JSONDecoder().decode(TileDatabase.self, from: resource("tile_db_new")).tiles
    for id in [
      "REG_FOREST_WNE_MENHIR_TIGER_01", "REG_RIVER_CURVE_NW_FOREST_E_DEER_01",
      "REG_LAKE_NWS_DEER_03",
    ] {
      let tile = try XCTUnwrap(tiles.first { $0.id == id })
      for side: CGFloat in [201, 235, 285] {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 412)
        let rect = CGRect(x: 20, y: 45, width: side, height: side)
        let tools = CGRect(x: 26, y: rect.maxY + 5, width: 176, height: 44)
        for rotation in 0..<4 {
          let sites = CampRoleLayout.catalogSites(tile).map { site in
            var p = site.anchor
            for _ in 0..<rotation { p = .init(x: 1 - p.y, y: p.x) }
            return CampRoleLayout.Site(
              id: site.id, anchor: .init(x: rect.minX + p.x * side, y: rect.minY + p.y * side),
              protectsArtwork: site.protectsArtwork)
          }
          for family in [CampPaintedClues.Family.north, .ink, .scout] {
            let ink = atlas.regions(family, tile: id, rotation: rotation, in: rect)
            XCTAssertFalse(ink.isEmpty)
            let diameter = min(53, max(44, side * 0.25))
            let positions = CampRoleLayout.centers(
              for: sites, tile: rect, viewport: viewport, hit: diameter,
              avoiding: [tools], painted: ink)
            XCTAssertEqual(positions.count, sites.count)
            for site in sites {
              let p = try XCTUnwrap(positions[site.id])
              // Independent simple disk-to-rectangle intersection, excluding antialiased edge contact.
              for box in ink {
                let near = CGPoint(
                  x: min(max(p.x, box.minX), box.maxX), y: min(max(p.y, box.minY), box.maxY))
                XCTAssertGreaterThanOrEqual(hypot(p.x - near.x, p.y - near.y), diameter / 2, id)
              }
              let d = min(39, max(19, side * 0.21))
              let settled = CampFeatureMarker.settled(
                for: site.anchor, in: rect, diameter: d,
                containsArtwork: site.protectsArtwork, painted: ink)
              let square = CGRect(x: settled.x - d / 2, y: settled.y - d / 2, width: d, height: d)
              XCTAssertFalse(ink.contains(where: { $0.intersects(square) }), id)
            }
          }
        }
      }
    }
  }
}
