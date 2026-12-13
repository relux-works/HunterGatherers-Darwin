import XCTest

final class NativeTilePlacementUITests: XCTestCase {
    // Uses the displayed random hand, normal controls, and genuine pointer/touch events. No state or legal move is injected.
    @MainActor func testDraftCanMoveRotateAndCommitAtPointer() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        #if os(macOS)
            let products = try XCTUnwrap(environment["TUNDRA_VISUAL_PRODUCTS"])
            let url = URL(fileURLWithPath: products).appendingPathComponent("TundraClans.app")
            let bundle = try XCTUnwrap(Bundle(url: url))
            guard bundle.bundleIdentifier == "org.tundraclans.visual.app-macos" else {
                XCTFail("Expected the isolated Mac visual-test application")
                return
            }
            let app = XCUIApplication(url: url)
            let platform = "macos"
        #else
            guard environment["TUNDRA_VISUAL_CONTEXT"] == "disposable-simulator" else {
                XCTFail("Expected a disposable simulator")
                return
            }
            let app = XCUIApplication()
            let platform = "ios"
        #endif
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-tundra.shared.language", "en"]
        app.launch()
        defer { app.terminate() }

        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func press(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 20), item.description)
            #if os(macOS)
                item.click()
            #else
                item.tap()
            #endif
        }
        func drag(_ a: XCUICoordinate, _ b: XCUICoordinate) {
            #if os(macOS)
                a.click(forDuration: 0.18, thenDragTo: b)
            #else
                a.press(forDuration: 0.18, thenDragTo: b)
            #endif
        }
        func text(_ item: XCUIElement) -> String { item.label + " " + (item.value as? String ?? "") }
        func wait(_ item: XCUIElement, _ words: String) {
            let condition = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", words, words)
            expectation(for: condition, evaluatedWith: item)
            waitForExpectations(timeout: 15)
        }
        func midpoint(_ item: XCUIElement) -> XCUICoordinate {
            item.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        }

        press(element("local.entry"))
        press(element("local.start"))
        let replace = app.buttons["Start a new game"].firstMatch
        if replace.waitForExistence(timeout: 2) { press(replace) }
        let hand = element("board.hand")
        let canvas = element("board.canvas")
        XCTAssertTrue(hand.waitForExistence(timeout: 25))
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(min(hand.frame.width, hand.frame.height), 70)
        let options = [(0, 1), (1, 0), (0, -1), (-1, 0)]
        let cells = options.map { element("board.cell.\($0.0).\($0.1)") }
        XCTAssertTrue(cells.allSatisfy { $0.waitForExistence(timeout: 10) })
        var mismatch: Int?
        var destination: Int?
        var initialAngle = 0
        // The start tile has different terrain on its edges. A symmetric hand may need a different
        // neighboring cell, and an asymmetric hand may first need an explicit rotation.
        for angle in 0..<4 {
            let labels = cells.map(text)
            for i in labels.indices
            where labels[i].contains("No rotation fits") || labels[i].contains("different rotation fits") {
                if let j = labels.indices.first(where: { $0 != i && !labels[$0].contains("No rotation fits") }) {
                    mismatch = i
                    destination = j
                    break
                }
            }
            if mismatch != nil {
                initialAngle = angle * 90
                break
            }
            press(element("board.rotate.right"))
        }
        let bad = try XCTUnwrap(
            mismatch, "The actual first hand must allow a genuine mismatch on this mixed start tile")
        let good = try XCTUnwrap(destination)
        let center = midpoint(canvas)
        let side = min(1.35, max(0.80, min(canvas.frame.width, canvas.frame.height) / (96 * 3.2))) * 96
        func cellPoint(_ i: Int) -> XCUICoordinate {
            center.withOffset(.init(dx: CGFloat(options[i].0) * side, dy: -CGFloat(options[i].1) * side))
        }
        func location(_ i: Int, _ angle: Int) -> String { "(\(options[i].0), \(options[i].1)), \(angle)°" }
        let status = element("board.draftStatus")
        let confirm = element("board.place")
        XCTAssertTrue(!confirm.exists || !confirm.isEnabled)
        drag(midpoint(hand), cellPoint(bad))
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        try attachWindow(app, after: "board.preview", named: platform + "-local-draft")
        press(element("board.preview.left"))
        wait(status, location(bad, (initialAngle + 270) % 360))
        press(element("board.preview.right"))
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        drag(cellPoint(bad), center)
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        press(element("board.preview.cancel"))
        wait(status, "Drag to a neighboring space")
        XCTAssertTrue(!confirm.exists || !confirm.isEnabled)
        drag(midpoint(hand), cellPoint(bad))
        wait(status, location(bad, initialAngle))
        drag(cellPoint(bad), cellPoint(good))
        wait(status, location(good, initialAngle))
        for _ in 0..<3 where !confirm.isEnabled { press(element("board.preview.right")) }
        XCTAssertTrue(confirm.isEnabled)
        let drop = cellPoint(good).screenPoint
        XCTAssertLessThan(
            hypot(confirm.frame.midX - drop.x, confirm.frame.midY - drop.y), side / 2 + 134,
            "Place belongs beside the real tile")
        press(confirm)
        let pass = element("board.pass")
        XCTAssertTrue(pass.waitForExistence(timeout: 15))
        XCTAssertLessThan(
            hypot(pass.frame.midX - drop.x, pass.frame.midY - drop.y), side / 2 + 145,
            "The role step stays within reach after confirming")
        try attachWindow(app, after: "board.pass", named: platform + "-local-follower")
        press(pass)
        press(element("board.history"))
        wait(element("board.history.event"), "Placed a land tile")
    }
}
