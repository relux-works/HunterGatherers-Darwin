import Foundation
import XCTest
#if canImport(TundraClans)
@testable import TundraClans
#endif

final class SharedPhoneTableLayoutTests: XCTestCase {
    // The total stage begins below Table/Campfire and ends at the lower safe area.
    // Both phases reserve the same tray, leaving room for a 44pt camera row and a real map.
    func testPortraitMapAndFallbacks() {
        for area in [CGSize(width: 350, height: 565), CGSize(width: 375, height: 605), CGSize(width: 390, height: 658)] {
            let tray = SharedPhoneTableLayout.trayHeight(in: area, line: 22, accessibility: false)
            XCTAssertGreaterThanOrEqual(area.height - tray - 51, 360)
            XCTAssertGreaterThanOrEqual(SharedPhoneTableLayout.handSide(in: area), 104)
        }
        let stage = CGSize(width: 390, height: 658)
        XCTAssertEqual(SharedPhoneTableLayout.trayHeight(in: stage, line: 22, accessibility: false), 194)
        XCTAssertGreaterThanOrEqual(SharedPhoneTableLayout.handSide(in: stage), 104)
        let short = CGSize(width: 320, height: 295)
        XCTAssertEqual(SharedPhoneTableLayout.trayHeight(in: short, line: 40, accessibility: true), 153)
        XCTAssertEqual(SharedPhoneTableLayout.trayHeight(in: .zero, line: 22, accessibility: true), 0)
        let landscape = CGRect(x: 0, y: 0, width: 390, height: 245)
        XCTAssertEqual(SharedPhoneTableLayout.roleBounds(landscape, portrait: false), landscape)
    }

    // The hosted seed's southern square contains four distinct rotated sites. The large
    // phone role tile and its complete control strip remain inside the map, with visible margins.
    func testSouthernRoleFitsTheWorkingArea() {
        let area = CGSize(width: 390, height: 658)
        let rail = SharedPhoneTableLayout.trayHeight(in: area, line: 22, accessibility: false)
        let view = CGRect(x: 0, y: 0, width: area.width, height: area.height - rail - 51)
        let side = min(130, max(74, min(view.width, view.height) / 3.2))
        let old = CGRect(x: view.midX - side / 2, y: view.midY + side / 2, width: side, height: side)
        let size = CGSize(width: 176, height: 44)
        let prior = CampPlacementAnchor.placement(tile: old, in: view, controlSize: size,
                                                  avoiding: [old.offsetBy(dx: 0, dy: -side)])
        let anchors = [CGPoint(x: 0.34, y: 0.66), CGPoint(x: 0.24, y: 0.76),
                       CGPoint(x: 0.50, y: 0.19), CGPoint(x: 0.67, y: 0.52)]
        let bounds = SharedPhoneTableLayout.roleBounds(view, portrait: true)
        let desired = max(232, CampRoleLayout.comfortableSide(anchors: anchors, viewport: bounds.size))
        let framed = CampPlacementAnchor.roleFrame(from: old, holding: prior, desired: desired, viewport: bounds,
                                                   controlSize: size, relativeNeighbors: [.init(width: 0, height: -1)])
        let tools = CGRect(x: framed.tools.center.x - 88, y: framed.tools.center.y - 22, width: 176, height: 44)
        XCTAssertGreaterThanOrEqual(framed.tile.width, 200)
        XCTAssertTrue(bounds.contains(framed.tile) && bounds.contains(tools))
        XCTAssertFalse(tools.intersects(framed.tile))
    }
}
