import XCTest

final class SharedTableUITests: XCTestCase {
    // The test runner supplies a loopback room service and an isolated simulator. UI controls
    // must create a native table, play a full turn, and restore the same seat after relaunch.
    @MainActor
    func testSharedTableTurnAndColdRestore() throws {
        continueAfterFailure = false
        let host = try XCTUnwrap(ProcessInfo.processInfo.environment["TUNDRA_APPLE_TEST_SERVER"])
        let url = try XCTUnwrap(URL(string: host))
        XCTAssertEqual(url.host, "localhost")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        func button(_ identifier: String) -> XCUIElement { app.buttons[identifier].firstMatch }
        func tap(_ id: String) {
            let item = button(id)
            XCTAssertTrue(item.waitForExistence(timeout: 30), id)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        tap("shared.entry")
        let server = app.textFields["shared.server"]
        let name = app.textFields["shared.clan"]
        XCTAssertTrue(server.waitForExistence(timeout: 15))
        server.tap()
        server.typeText(host + "\n")
        name.tap()
        name.typeText("Swift UI\n")
        tap("shared.admit")
        let code = app.staticTexts["shared.lobby.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 20))
        let originalCode = code.label
        XCTAssertEqual(originalCode.count, 6)
        let start = button("shared.start")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 30)
        tap("shared.start")
        tap("shared.next")
        tap("shared.place")
        tap("shared.action.pass")
        tap("shared.confirm")
        XCTAssertTrue(app.staticTexts["shared.turn.waiting"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["shared.turn.name"].label, "Browser")
        app.terminate()
        app.launch()
        tap("shared.entry")
        XCTAssertTrue(app.staticTexts["shared.turn.waiting"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["shared.turn.name"].label, "Browser")
        XCTAssertFalse(button("shared.admit").exists)
    }
}
