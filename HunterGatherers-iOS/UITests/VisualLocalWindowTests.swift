import XCTest

final class VisualLocalWindowTests: XCTestCase {
    // Capture the real launcher, advance one hot-seat turn through its normal controls, and
    // show Settings and Chronicle for that same match. No seed, saved board or backend is injected.
    @MainActor
    func testLocalGameWindows() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        #if os(macOS)
        let products = try XCTUnwrap(environment["TUNDRA_VISUAL_PRODUCTS"])
        let url = URL(fileURLWithPath: products).appendingPathComponent("TundraClans.app")
        let bundle = try XCTUnwrap(Bundle(url: url))
        guard bundle.bundleIdentifier == "org.tundraclans.visual.app-macos" else {
            XCTFail("Expected the isolated Mac visual-test application"); return
        }
        let app = XCUIApplication(url: url)
        let platform = "macos"
        #else
        guard environment["TUNDRA_VISUAL_CONTEXT"] == "disposable-simulator" else {
            XCTFail("The visual test requires a disposable simulator"); return
        }
        let app = XCUIApplication()
        let platform = "ios"
        #endif
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        func choose(_ id: String) {
            let item = app.buttons[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 30), id)
            expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: item)
            waitForExpectations(timeout: 20)
            #if os(macOS)
            item.click()
            #else
            item.tap()
            #endif
        }
        // A macOS static text may expose its spoken content as AXValue. Match the actual
        // human-readable text or value in a visible app window on both platforms.
        func visibleText(_ id: String, containing terms: [String]) -> XCUIElement {
            let text = terms.map {
                NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", $0, $0)
            }
            let element = app.descendants(matching: .any).matching(identifier: id)
                .matching(NSCompoundPredicate(andPredicateWithSubpredicates: text)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 25), id + " must expose " + terms.joined(separator: " / "))
            let window = app.windows.containing(.any, identifier: id).firstMatch
            XCTAssertTrue(window.exists && !element.frame.isEmpty && window.frame.intersects(element.frame), id)
            return element
        }
        try attachWindow(app, after: "local.entry", named: platform + "-home")
        choose("local.entry")
        try attachWindow(app, after: "local.start", named: platform + "-local-setup")
        choose("local.start")
        _ = visibleText("board.turn", containing: ["Yellow", "Place a land tile"])
        try attachWindow(app, after: "board.turn", named: platform + "-first-turn")
        let place = app.buttons["board.place"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 20))
        XCTAssertFalse(place.isEnabled, "An untouched map must have no chosen placement")
        #if os(macOS)
        choose("board.settings")
        _ = visibleText("board.settings.title", containing: ["Table settings"])
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        choose("board.settings.close")
        XCTAssertFalse(place.isEnabled, "The board command must not select a cell behind Settings")
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: place)
        waitForExpectations(timeout: 20)
        #else
        choose("board.nextCell")
        #endif
        choose("board.place")
        _ = visibleText("board.turn", containing: ["Yellow", "Choose a role or pass"])
        choose("board.pass")
        // A menhir can grant an extra turn. Chronicle below verifies the confirmed placement even then.
        choose("board.settings")
        try attachWindow(app, after: "board.settings.title", named: platform + "-settings")
        choose("board.settings.close")
        choose("board.history")
        let entry = visibleText("board.history.event", containing: ["Placed a land tile", "Yellow"])
        let spoken = entry.label + " " + (entry.value as? String ?? "")
        XCTAssertNil(spoken.range(of: #"(?:START|TILE|MENHIR|REG|MEN)_[A-Z0-9_]+"#, options: .regularExpression))
        let diagnostics = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Debug Slot Info", "Debug Slot Info")
        XCTAssertFalse(app.staticTexts.matching(diagnostics).firstMatch.exists)
        try attachWindow(app, after: "board.history.title", named: platform + "-chronicle")
    }
}
