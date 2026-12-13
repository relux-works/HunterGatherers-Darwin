import XCTest

extension XCTestCase {
    /// Read the real accessibility elements for the visible role sites. Each role name stands on
    /// its own; the optional site ordinal is a separate accessibility value.
    @MainActor
    func roleSites(_ app: XCUIApplication, prefix: String, russian: Bool) -> [XCUIElement] {
        let query = app.windows.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 12))
        let vocabulary: Set<String> = russian ? ["Собиратель", "Рыбак", "Охотник", "Хижина"]
                                              : ["Gatherer", "Fisher", "Hunter", "Hut"]
        var sites: [String: XCUIElement] = [:]
        var labels = Set<String>()
        for item in query.allElementsBoundByIndex where item.isHittable && !item.frame.isEmpty {
            #if os(macOS)
            let spoken = item.label.isEmpty ? item.title : item.label
            #else
            let spoken = item.label
            #endif
            let parts = spoken.components(separatedBy: " / ")
            XCTAssertTrue(!spoken.isEmpty && parts.allSatisfy(vocabulary.contains),
                          "A site must announce the localized role names without a compass suffix")
            if parts.allSatisfy(vocabulary.contains) { labels.insert(spoken) }
            sites[item.identifier] = item
        }
        XCTAssertFalse(sites.isEmpty)
        XCTContext.runActivity(named: "Role accessibility labels: " + labels.sorted().joined(separator: ", ")) { _ in }
        return Array(sites.values)
    }

    /// The public first shared hand at the southern square is the forest/river deer at 270°.
    /// The points sample the authored opaque body, legs, head and antlers independently of the layout atlas.
    @MainActor
    func assertSharedDeerClear(_ app: XCUIApplication, tile: XCUIElement) {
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
