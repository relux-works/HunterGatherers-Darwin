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
        try attachWindow(app, after: "local.entry", named: platform + "-home")
        choose("local.entry")
        try attachWindow(app, after: "local.start", named: platform + "-local-setup")
        choose("local.start")
        try attachWindow(app, after: "board.turn", named: platform + "-first-turn")
        let turn = app.descendants(matching: .any)["board.turn"].firstMatch
        let first = turn.label
        XCTAssertFalse(first.isEmpty)
        choose("board.nextCell")
        choose("board.place")
        choose("board.pass")
        // A menhir can grant an extra turn. Chronicle below verifies the confirmed placement even then.
        choose("board.settings")
        try attachWindow(app, after: "board.settings.title", named: platform + "-settings")
        choose("board.settings.close")
        choose("board.history")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Placed a land tile"))
            .firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Debug Slot Info")).firstMatch.exists)
        try attachWindow(app, after: "board.history.title", named: platform + "-chronicle")
    }
}
