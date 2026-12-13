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
        #if os(macOS)
        let products = try XCTUnwrap(ProcessInfo.processInfo.environment["TUNDRA_VISUAL_PRODUCTS"])
        let appURL = URL(fileURLWithPath: products).appendingPathComponent("TundraClans.app")
        guard Bundle(url: appURL)?.bundleIdentifier == "org.tundraclans.visual.app-macos" else {
            XCTFail("Expected the dedicated Mac shared-table sandbox"); return
        }
        let app = XCUIApplication(url: appURL)
        let platform = "macos"
        #else
        let app = XCUIApplication()
        let platform = "ios"
        #endif
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        func button(_ identifier: String) -> XCUIElement { app.buttons[identifier].firstMatch }
        func activate(_ item: XCUIElement) {
            #if os(macOS)
            item.click()
            #else
            if !item.isHittable { app.swipeUp() }
            item.tap()
            #endif
        }
        func tap(_ id: String) {
            let item = button(id)
            XCTAssertTrue(item.waitForExistence(timeout: 30), id)
            activate(item)
        }

        func drag(_ source: XCUIElement, to destination: XCUIElement) {
            XCTAssertTrue(source.waitForExistence(timeout: 20) && destination.waitForExistence(timeout: 20))
            XCTAssertTrue(source.isHittable && destination.isHittable)
            let start = source.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
            let end = destination.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
            #if os(macOS)
            start.click(forDuration: 0.7, thenDragTo: end)
            #else
            start.press(forDuration: 0.7, thenDragTo: end)
            #endif
        }
        tap("shared.entry")
        try attachWindow(app, after: "shared.server", named: platform + "-shared-setup")
        let server = app.textFields["shared.server"]
        let name = app.textFields["shared.clan"]
        XCTAssertTrue(server.waitForExistence(timeout: 15))
        activate(server)
        server.typeText(host + "\n")
        activate(name)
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
        try attachWindow(app, after: "shared.next", named: platform + "-shared-board")
        let hand = app.descendants(matching: .any)["shared.hand"].firstMatch
        let preview = app.descendants(matching: .any)["shared.preview"].firstMatch
        let place = button("shared.place")
        XCTAssertFalse(place.exists && place.isEnabled)
        // The shipping rules for the local fixture's seed 6 allow only +90° to the east
        // and only -90° to the south. The exact original angle must survive both drags.
        drag(hand, to: button("shared.cell.1.0"))
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(place.exists && !place.isEnabled)
        tap("shared.preview.right")
        XCTAssertTrue(place.isEnabled && place.isHittable)
        drag(preview, to: button("shared.cell.0.1"))
        XCTAssertTrue(place.exists && !place.isEnabled)
        tap("shared.preview.left")
        XCTAssertFalse(place.isEnabled)
        tap("shared.preview.left")
        XCTAssertTrue(place.isEnabled && place.isHittable)
        XCTAssertLessThan(hypot(place.frame.midX - preview.frame.midX, place.frame.midY - preview.frame.midY), 190)
        try attachWindow(app, after: "shared.preview", named: platform + "-shared-draft")
        tap("shared.place")
        let pass = button("shared.nearby.pass")
        XCTAssertTrue(pass.waitForExistence(timeout: 20) && pass.isHittable)
        try attachWindow(app, after: "shared.nearby.pass", named: platform + "-shared-follower")
        tap("shared.nearby.pass")
        XCTAssertTrue(app.staticTexts["shared.turn.waiting"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["shared.turn.name"].label, "Browser")
        app.terminate()
        app.launch()
        tap("shared.entry")
        XCTAssertTrue(app.staticTexts["shared.turn.waiting"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["shared.turn.name"].label, "Browser")
        XCTAssertFalse(button("shared.admit").exists)

        tap("shared.campfire.tab")
        let message = app.descendants(matching: .any)["shared.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        activate(message)
        let greeting = "Greetings from the valley"
        message.typeText(greeting)
        tap("shared.send")
        let received = app.staticTexts.matching(identifier: "shared.chat.body")
            .matching(NSPredicate(format: "label == %@", greeting)).firstMatch
        XCTAssertTrue(received.waitForExistence(timeout: 25))
        #if os(iOS)
        if app.keyboards.firstMatch.exists {
            tap("shared.keyboard.done")
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
            waitForExpectations(timeout: 10)
        }
        #endif
        try attachWindow(app, after: "shared.message", named: platform + "-shared-chat")
    }
}
