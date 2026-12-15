import XCTest

extension XCTestCase {
    @MainActor
    func spokenRole(_ item: XCUIElement) -> String {
        #if os(macOS)
        return item.label.isEmpty ? item.title : item.label
        #else
        return item.label
        #endif
    }

    /// Read the real accessibility elements for the visible role sites. Each role name stands on
    /// its own; the optional site ordinal is a separate accessibility value.
    @MainActor
    func roleSites(_ app: XCUIApplication, prefix: String, russian: Bool) -> [XCUIElement] {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", prefix)
        let query = app.windows.buttons.matching(predicate)
        let appeared = query.firstMatch.waitForExistence(timeout: 12)
        let vocabulary: Set<String> = russian ? ["Собиратель", "Рыбак", "Охотник", "Хижина"]
                                              : ["Gatherer", "Fisher", "Hunter", "Hut"]
        var sites: [String: XCUIElement] = [:]
        var labels = Set<String>()
        var invalidLabels = 0
        let registered = app.windows.descendants(matching: .any).matching(predicate).allElementsBoundByIndex
        let buttons = query.allElementsBoundByIndex
        // A newly placed tile may still be animating. Require every offered site in this
        // full-inventory turn to become reachable in the game window within one bounded wait.
        let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
        let waits = buttons.map { XCTNSPredicateExpectation(predicate: ready, object: $0) }
        let settled = !waits.isEmpty && XCTWaiter.wait(for: waits, timeout: 8) == .completed
        var unavailable: [String] = []
        for (index, item) in buttons.enumerated() {
            let frame = item.frame
            guard item.isEnabled, item.isHittable, !frame.isEmpty else {
                if unavailable.count < 8 {
                    unavailable.append("#" + String(index + 1) + " " + String(describing: frame))
                }
                continue
            }
            let spoken = spokenRole(item)
            let parts = spoken.components(separatedBy: " / ")
            if !spoken.isEmpty && parts.allSatisfy(vocabulary.contains) { labels.insert(spoken) }
            else { invalidLabels += 1 }
            sites[item.identifier] = item
        }
        let water = russian ? Set(["Рыбак", "Хижина"]) : Set(["Fisher", "Hut"])
        let pairs = registered.filter { Set(spokenRole($0).components(separatedBy: " / ")) == water }
        let waterHits = pairs.filter { $0.isHittable }.count
        let summary = "Role sites: \(registered.count) nodes, \(buttons.count) buttons, \(sites.count) hittable; water \(pairs.count) nodes, \(waterHits) hittable; invalid labels \(invalidLabels)."
        let frames = unavailable.isEmpty ? "" : " Unreachable frames: " + unavailable.joined(separator: ", ")
        XCTContext.runActivity(named: summary + " Labels: " + labels.sorted().joined(separator: ", ") + frames) { _ in }
        XCTAssertEqual(invalidLabels, 0, "A site must announce the localized role names without a compass suffix")
        XCTAssertTrue(appeared && settled, "Every offered role site must be an enabled, hittable button")
        XCTAssertEqual(sites.count, registered.count, "Each announced physical site must be individually reachable")
        return Array(sites.values)
    }

    /// The public first shared hand at the southern square is the forest/river deer at 270°.
    /// The points sample the authored opaque body, legs, head and antlers independently of the layout atlas.
    @MainActor
    func assertSharedDeerClear(_ app: XCUIApplication, tile: XCUIElement) -> [XCUIElement] {
        let sites = roleSites(app, prefix: "shared.spot.", russian: false)
        XCTAssertEqual(sites.count, 4)
        let rect = tile.frame
        let radius = min(53, max(32, rect.width * 0.24)) / 2
        let ink = [CGPoint(x: 0.258, y: 0.756), CGPoint(x: 0.205, y: 0.679), CGPoint(x: 0.314, y: 0.818),
                   CGPoint(x: 0.249, y: 0.823), CGPoint(x: 0.318, y: 0.751), CGPoint(x: 0.205, y: 0.737),
                   CGPoint(x: 0.253, y: 0.703), CGPoint(x: 0.279, y: 0.793)]
        for site in sites {
            for sample in ink {
                let x = rect.minX + sample.x * rect.width, y = rect.minY + sample.y * rect.height
                XCTAssertGreaterThanOrEqual(hypot(site.frame.midX-x, site.frame.midY-y), radius-1,
                                            "A visible site covered the deer's painted clue")
            }
        }
        return sites
    }

    /// Capture only this application's window after a real screen-specific accessibility marker appears.
    @MainActor
    func attachWindow(_ app: XCUIApplication, after marker: String, named stage: String) throws {
        let window = app.windows.containing(.any, identifier: marker).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30), "Expected the game window for " + stage)
        let image = window.screenshot()
        XCTAssertGreaterThan(image.pngRepresentation.count, 8)
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = "tundra-window-" + stage
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
