import Foundation
import XCTest
@testable import TundraClans

final class CampWindowGeometryTests: XCTestCase {
    // The observed 1180-wide cold window should fit the real 1024-wide desktop;
    // height, ordinary in-bounds placement and user-chosen dimensions are preserved.
    func testRestorationAndNormalPlacement() {
        let screen = CGRect(x: 0, y: 24, width: 1024, height: 674)
        let tooWide = CGRect(x: -78, y: 24, width: 1180, height: 674)
        XCTAssertEqual(CampWindowGeometry.correction(for: tooWide, displays: [screen], preferred: screen), screen)
        let normal = CGRect(x: 117, y: 80, width: 756, height: 495)
        XCTAssertNil(CampWindowGeometry.correction(for: normal, displays: [screen], preferred: screen))
        let outside = CGRect(x: 900, y: 90, width: 720, height: 480)
        XCTAssertEqual(CampWindowGeometry.correction(for: outside, displays: [screen], preferred: screen),
                       CGRect(x: 304, y: 90, width: 720, height: 480))
    }

    // Displays can be left of the primary or stacked. Preserve accessible
    // spans, choose the dominant display, and recover onto the active display
    // when the previously saved monitor is no longer present.
    func testAttachedAndRemovedScreens() {
        let primary = CGRect(x: 0, y: 0, width: 1024, height: 674)
        let left = CGRect(x: -900, y: 0, width: 900, height: 600)
        let span = CGRect(x: -240, y: 70, width: 600, height: 350)
        XCTAssertNil(CampWindowGeometry.correction(for: span, displays: [primary, left], preferred: primary))
        let mostlyLeft = CGRect(x: -840, y: 150, width: 550, height: 535)
        XCTAssertEqual(CampWindowGeometry.correction(for: mostlyLeft, displays: [primary, left], preferred: primary),
                       CGRect(x: -840, y: 65, width: 550, height: 535))
        let absent = CGRect(x: 3000, y: 1800, width: 1180, height: 790)
        XCTAssertEqual(CampWindowGeometry.correction(for: absent, displays: [primary, left], preferred: left), left)
        let small = CGRect(x: 20, y: 30, width: 640, height: 420)
        XCTAssertEqual(CampWindowGeometry.correction(for: absent, displays: [small], preferred: nil), small)
        XCTAssertEqual(CampWindowGeometry.contentSize(CGSize(width: 720, height: 480), in: small.size), small.size)
        XCTAssertNil(CampWindowGeometry.correction(for: primary, displays: [], preferred: nil))
    }
}
