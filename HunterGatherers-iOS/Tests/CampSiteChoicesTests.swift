import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif

final class CampSiteChoicesTests: XCTestCase {
    private let rod = CampSiteChoice(id: "fisher:2", role: "fisher", title: "Рыбак", enabled: true)
    private let tent = CampSiteChoice(id: "hut:2", role: "hut", title: "Хижина", enabled: true)

    // Both choices refer to the same physical site. Opening or canceling produces no move,
    // and a valid second choice is forwarded exactly once with its original connection ID.
    func testDualSiteNeedsAnExplicitFreshChoice() {
        var picker = CampSiteChoices<Int>()
        let pair = [rod, tent]
        XCTAssertNil(picker.activate(pair, site: "water", in: 7, current: true))
        XCTAssertEqual(picker.openedFor, 7)
        XCTAssertNil(picker.select(rod.id, from: pair, site: "elsewhere", in: 7, current: true))
        XCTAssertEqual(picker.site, "water")
        picker.cancel()
        XCTAssertNil(picker.select(tent.id, from: pair, site: "water", in: 7, current: true))
        XCTAssertNil(picker.activate(pair, site: "water", in: 7, current: true))
        XCTAssertEqual(picker.select(tent.id, from: pair, site: "water", in: 7, current: true), "hut:2")
        XCTAssertNil(picker.select(rod.id, from: pair, site: "water", in: 7, current: true))
    }

    // At most one site is open. An outside site tap can cancel but cannot both dismiss and
    // choose a figure. A queued choice from the old presenter cannot close a different presenter.
    func testOtherSitesCannotBorrowTheOpenPicker() {
        var picker = CampSiteChoices<Int>()
        let pair = [rod, tent]
        _ = picker.activate(pair, site: "water", in: 1, current: true)
        XCTAssertNil(picker.activate([tent], site: "lake", in: 1, current: true))
        XCTAssertNil(picker.site)
        _ = picker.activate(pair, site: "lake", in: 1, current: true)
        XCTAssertNil(picker.select(tent.id, from: pair, site: "water", in: 1, current: true))
        XCTAssertEqual(picker.site, "lake")
        XCTAssertNil(picker.select(rod.id, from: pair, site: "lake", in: 0, current: false))
        XCTAssertNil(picker.activate(pair, site: "lake", in: 0, current: false))
        XCTAssertEqual(picker.openedFor, 1)
        XCTAssertEqual(picker.select(rod.id, from: pair, site: "lake", in: 1, current: true), rod.id)
    }

    // One authorized option remains a direct action. An unavailable option, lost authority,
    // removal or a new turn cannot reuse the old selector even when its IDs recur.
    func testSingleDisabledAndStaleChoices() {
        var picker = CampSiteChoices<Int>()
        let blocked = CampSiteChoice(id: tent.id, role: tent.role, title: tent.title, enabled: false)
        XCTAssertEqual(picker.activate([rod], site: "water", in: 7, current: true), rod.id)
        XCTAssertNil(picker.openedFor)
        XCTAssertNil(picker.activate([blocked], site: "water", in: 7, current: true))
        XCTAssertNil(picker.activate([rod], site: "water", in: 7, current: false))
        XCTAssertNil(picker.activate([], site: "water", in: 7, current: true))
        _ = picker.activate([rod, blocked], site: "water", in: 7, current: true)
        XCTAssertNil(
            picker.select(blocked.id, from: [rod, blocked], site: "water", in: 7, current: true))
        XCTAssertNil(picker.select("hut:4", from: [rod, blocked], site: "water", in: 7, current: true))
        XCTAssertNil(picker.select(tent.id, from: [rod], site: "water", in: 7, current: true))
        XCTAssertNil(picker.select(rod.id, from: [rod, blocked], site: "water", in: 8, current: true))
        picker.cancel()  // the board observed a new turn
        _ = picker.activate([rod, tent], site: "water", in: 8, current: true)
        XCTAssertNil(picker.select(tent.id, from: [rod, tent], site: "water", in: 8, current: false))
        XCTAssertNil(picker.openedFor)
    }
}
