import XCTest
#if os(iOS)
import UIKit
#endif

final class NativeTilePlacementUITests: XCTestCase {
    // Uses the displayed random hand, normal controls, and genuine pointer/touch events. No state or legal move is injected.
    @MainActor func testDraftCanMoveRotateAndCommitAtPointer() throws {
        continueAfterFailure = false
        let (app, platform) = try disposableApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-tundra.shared.language", "en"]
        app.launch()
        defer { app.terminate() }

        func element(_ id: String) -> XCUIElement {
            #if os(macOS)
            app.windows.descendants(matching: .any).matching(identifier: id).firstMatch
            #else
            app.descendants(matching: .any).matching(identifier: id).firstMatch
            #endif
        }
        func button(_ id: String) -> XCUIElement {
            #if os(macOS)
            app.windows.descendants(matching: .button).matching(identifier: id).firstMatch
            #else
            app.buttons[id].firstMatch
            #endif
        }
        func press(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 20), item.description)
            expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: item)
            waitForExpectations(timeout: 15)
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

        press(button("local.entry"))
        press(button("local.start"))
        let hand = element("board.hand")
        awaitNewHand(in: app, hand: hand, press: press)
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
                if let j = labels.indices.first(where: {
                    $0 != i && (labels[$0].contains("Edges match") || labels[$0].contains("different rotation fits"))
                }) {
                    mismatch = i
                    destination = j
                    break
                }
            }
            if mismatch != nil {
                initialAngle = angle * 90
                break
            }
            press(button("board.rotate.right"))
        }
        let bad = try XCTUnwrap(
            mismatch, "The actual first hand must allow a genuine mismatch on this mixed start tile")
        let good = try XCTUnwrap(destination)
        #if os(macOS)
        // The game publishes the actual map geometry for each accessible square. Use its
        // screen position to deliver a real pointer/touch drag at any display scale or layout.
        let origin = element("board.tile.0.0")
        XCTAssertTrue(origin.waitForExistence(timeout: 15))
        let center = midpoint(origin)
        func cellPoint(_ i: Int) -> XCUICoordinate { midpoint(cells[i]) }
        func spacing(to point: CGPoint) -> CGFloat {
            hypot(point.x - center.screenPoint.x, point.y - center.screenPoint.y)
        }
        let side = spacing(to: cellPoint(good).screenPoint)
        #else
        // The simulator supplies the canvas frame and the genuine starting map is centered in
        // it. Virtual UIKit child frames can describe accessibility layout instead of tile edges.
        let center = midpoint(canvas)
        let side = min(1.35, max(0.80, min(canvas.frame.width, canvas.frame.height) / (96 * 3.2))) * 96
        func cellPoint(_ i: Int) -> XCUICoordinate {
            center.withOffset(.init(dx: CGFloat(options[i].0) * side, dy: -CGFloat(options[i].1) * side))
        }
        #endif
        XCTAssertGreaterThan(side, 40, "Expected distinct real map squares")
        for cell in [cellPoint(bad), cellPoint(good)] {
            XCTAssertTrue(
                canvas.frame.contains(cell.screenPoint), "Expected a selectable square inside the game's map")
        }
        func location(_ i: Int, _ angle: Int) -> String { "(\(options[i].0), \(options[i].1)), \(angle)°" }
        let status = element("board.draftStatus")
        let confirm = button("board.place")
        XCTAssertTrue(!confirm.exists || !confirm.isEnabled)
        drag(midpoint(hand), cellPoint(bad))
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        try attachWindow(app, after: "board.preview", named: platform + "-local-draft")
        press(button("board.preview.left"))
        wait(status, location(bad, (initialAngle + 270) % 360))
        press(button("board.preview.right"))
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        drag(cellPoint(bad), center)
        wait(status, location(bad, initialAngle))
        XCTAssertFalse(confirm.isEnabled)
        press(button("board.preview.cancel"))
        wait(status, "Drag to a neighboring space")
        XCTAssertTrue(!confirm.exists || !confirm.isEnabled)
        drag(midpoint(hand), cellPoint(bad))
        wait(status, location(bad, initialAngle))
        drag(cellPoint(bad), cellPoint(good))
        #if os(iOS)
        let target = location(good, initialAngle)
        let condition = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", target, target)
        let reached = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: condition, object: status)], timeout: 15)
        guard reached == .completed else {
            if reached == .timedOut {
                // All observations happen after the original hard deadline. No repeat gesture or UI-tree dump.
                let report = try? status.snapshot()
                let board = try? canvas.snapshot().frame
                let box = try? element("board.preview").snapshot().frame
                let state = LocalDraftWitness.status(value: report?.value as? String, label: report?.label,
                    from: options[bad], to: options[good], angle: initialAngle)
                let picture = LocalDraftWitness.picture(board: board, box: box, side: side, from: options[bad], to: options[good])
                XCTContext.runActivity(named: "Local redrag after timeout: status " + state + ", preview " + picture) { _ in }
            }
            XCTFail("The physical redrag did not reach the requested square and angle within 15 seconds.")
            return
        }
        #else
        wait(status, location(good, initialAngle))
        #endif
        for _ in 0..<3 where !confirm.isEnabled { press(button("board.preview.right")) }
        XCTAssertTrue(confirm.isEnabled)
        let drop = cellPoint(good).screenPoint
        XCTAssertLessThan(
            hypot(confirm.frame.midX - drop.x, confirm.frame.midY - drop.y), side / 2 + 134,
            "Place belongs beside the real tile")
        #if os(iOS)
        try attachWindow(app, after: "board.place", named: platform + "-local-matched")
        let placementViewport = canvas.frame
        #endif
        press(confirm)
        let pass = button("board.pass")
        let reachedRoles = pass.waitForExistence(timeout: 15)
        try attachWindow(app, after: reachedRoles ? "board.pass" : "board.canvas", named: platform + "-local-follower")
        XCTAssertTrue(reachedRoles)
        XCTAssertLessThan(
            hypot(pass.frame.midX - drop.x, pass.frame.midY - drop.y), side / 2 + 145,
            "The role step stays within reach after confirming")
        #if os(iOS)
        // Measure the actual native 390-point layout with the current simulator's font metrics. Each
        // visible touch button has room for a complete word and glyph, and the board keeps its height.
        let followerViewport = canvas.frame
        XCTContext.runActivity(named: "Canvas geometry before placement \(placementViewport) and at roles \(followerViewport)") { _ in }
        XCTAssertEqual(followerViewport.height, placementViewport.height, accuracy: 2)
        XCTAssertEqual(followerViewport.minY, placementViewport.minY, accuracy: 2)
        let labels = app.windows.descendants(matching: .button).matching(NSPredicate(format: "identifier BEGINSWITH %@", "role.legend."))
            .allElementsBoundByIndex
        XCTAssertFalse(labels.isEmpty)
        let font = UIFont.preferredFont(forTextStyle: .callout)
        for item in labels {
            XCTAssertTrue(["Gatherer", "Fisher", "Hunter", "Hut"].contains(item.label))
            let word = (item.label as NSString).size(withAttributes: [.font: font]).width
            XCTAssertGreaterThanOrEqual(item.frame.width, word + 25)
            XCTAssertGreaterThanOrEqual(item.frame.height, 43)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(CGPoint(x:item.frame.midX, y:item.frame.midY)))
        }
        #endif
        press(pass)
        press(button("board.history"))
        let recordedPlacement = app.windows.descendants(matching: .any).matching(identifier: "board.history.event")
            .matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Placed a land tile", "Placed a land tile"
                )
            ).firstMatch
        XCTAssertTrue(
            recordedPlacement.waitForExistence(timeout: 15),
            "The chronicle must contain the confirmed placement even if scoring followed it.")
    }
    // A real native app picks the 95-tile catalog, switches its styles, and restores the original two-clan board after relaunch.
    @MainActor func testFirstLightAndTrailMapResumeTheSameAncientGame() throws {
        continueAfterFailure = false
        let (app, platform) = try disposableApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-tundra.shared.language", "en"]
        app.launch()
        defer { app.terminate() }
        func visible(_ id: String) -> XCUIElement {
            #if os(macOS)
            app.windows.descendants(matching: .any).matching(identifier: id).firstMatch
            #else
            app.descendants(matching: .any).matching(identifier: id).firstMatch
            #endif
        }
        func press(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 20))
            #if os(iOS)
                if item.identifier == "rules.classic" || item.identifier == "local.edition"
                    || item.identifier == "local.ancient.art"
                {
                    for _ in 0..<4 where !item.isHittable { app.swipeUp() }
                }
            #endif
            expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: item)
            waitForExpectations(timeout: 15)
            #if os(macOS)
                item.click()
            #else
                item.tap()
            #endif
        }
        func select(_ title: String, in picker: XCUIElement) {
            press(picker)
            #if os(macOS)
                press(app.menus.menuItems[title].firstMatch)
            #else
                press(app.buttons[title].firstMatch)
            #endif
        }
        func expectSelection(_ title: String, in picker: XCUIElement) {
            let selected = NSPredicate(format: "value CONTAINS[c] %@ OR label CONTAINS[c] %@", title, title)
            expectation(for: selected, evaluatedWith: picker)
            waitForExpectations(timeout: 15)
        }
        press(visible("local.entry"))
        press(visible("rules.classic"))
        select("Ancient Trails · 95", in: visible("local.edition"))
        let setupStyle = visible("local.ancient.art")
        select("First Light", in: setupStyle)
        expectSelection("First Light", in: setupStyle)
        press(visible("local.start"))
        let hand = visible("board.hand")
        awaitNewHand(in: app, hand: hand, press: press)
        XCTAssertTrue(hand.waitForExistence(timeout: 25))
        press(visible("board.nextCell"))
        let confirm = visible("board.place")
        XCTAssertTrue(confirm.waitForExistence(timeout: 15))
        for _ in 0..<3 where !confirm.isEnabled { press(visible("board.preview.right")) }
        press(confirm)
        press(visible("board.pass"))
        XCTAssertTrue(hand.waitForExistence(timeout: 25))
        try attachWindow(app, after: "board.hand", named: platform + "-ancient-first-light")
        press(visible("board.settings"))
        let art = visible("board.settings.art")
        expectSelection("First Light", in: art)
        select("Trail Map", in: art)
        expectSelection("Trail Map", in: art)
        press(visible("board.settings.close"))
        try attachWindow(app, after: "board.hand", named: platform + "-ancient-trail-map")
        app.terminate()
        app.launch()
        press(visible("local.resume"))
        XCTAssertTrue(hand.waitForExistence(timeout: 25))
        press(visible("board.history"))
        let recorded = app.windows.descendants(matching: .any).matching(identifier: "board.history.event")
            .matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Placed a land tile", "Placed a land tile"
                )
            ).firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 15))
        press(visible("board.history.close"))
        press(visible("board.settings"))
        expectSelection("Trail Map", in: art)
        select("First Light", in: art)
        expectSelection("First Light", in: art)
        press(visible("board.settings.close"))
        XCTAssertTrue(visible("board.tile.0.0").waitForExistence(timeout: 15))
    }

    #if os(iOS)
    // A picture can move while the logical draft stays on the starting cell; a post-deadline
    // target reading is also distinct from success. Output contains fixed categories only.
    func testRedragFailureEvidence() {
        let start = (0, -1), end = (0, 1)
        func state(_ value: String?, _ label: String? = nil) -> String {
            LocalDraftWitness.status(value: value, label: label, from: start, to: end, angle: 0)
        }
        XCTAssertEqual(state("(0, -1), 0°"), "source-same-angle")
        XCTAssertEqual(state("(0, 1), 0°"), "target-same-angle")
        XCTAssertEqual(state(nil, "(0, 1), 270°"), "target-different-angle")
        XCTAssertEqual(state("(1, 0), 0°"), "another-cell-same-angle")
        XCTAssertEqual(state("", "Drag to a neighboring space, or tap one."), "unstaged")
        XCTAssertEqual(state("(0, 1), 0° extra"), "unreported")
        XCTAssertEqual(state(nil), "unavailable")
        let board = CGRect(x: 10, y: 30, width: 400, height: 500)
        func picture(_ box: CGRect?) -> String {
            LocalDraftWitness.picture(board: board, box: box, side: 100, from: start, to: end)
        }
        XCTAssertEqual(picture(CGRect(x: 160, y: 330, width: 100, height: 100)), "source-projection")
        XCTAssertEqual(picture(CGRect(x: 160, y: 130, width: 100, height: 100)), "target-projection")
        XCTAssertEqual(picture(CGRect(x: 160, y: 230, width: 100, height: 100)), "elsewhere")
        XCTAssertEqual(picture(board), "unmeasured")
        XCTAssertEqual(picture(nil), "unmeasured")
    }
    #endif

    @MainActor private func awaitNewHand(in app: XCUIApplication, hand: XCUIElement, press: (XCUIElement) -> Void) {
        // macOS may duplicate both dialog choices in the Touch Bar. Only the visible pair
        // inside a real application window is eligible for this disposable-profile approval.
        func replacementInGameWindow() -> XCUIElement? {
            #if os(iOS)
            // UIKit may present this native confirmation above the game's window subtree. The
            // test has already verified the dedicated simulator and requested a normal new game.
            let choice = app.buttons["Start a new game"].firstMatch
            return choice.exists && choice.isEnabled && choice.isHittable ? choice : nil
            #else
            for window in app.windows.containing(.button, identifier: "Keep saved game").allElementsBoundByIndex {
                let frame = window.frame
                let containers =
                    window.sheets.allElementsBoundByIndex + window.alerts.allElementsBoundByIndex
                    + window.popovers.allElementsBoundByIndex
                let prompt = NSPredicate(
                    format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "current local table will be replaced",
                    "current local table will be replaced")
                // Some OS versions expose an alert as its own application window, instead of an AXSheet child.
                let promptWindow = window.staticTexts.matching(prompt).firstMatch.exists ? [window] : []
                for surface in containers + promptWindow {
                    let keep = surface.buttons.matching(identifier: "Keep saved game").allElementsBoundByIndex
                    let start = surface.buttons.matching(identifier: "Start a new game").allElementsBoundByIndex
                    func visible(_ option: XCUIElement) -> Bool {
                        option.exists && option.isEnabled && option.isHittable && !option.frame.isEmpty
                            && frame.contains(CGPoint(x: option.frame.midX, y: option.frame.midY))
                    }
                    if keep.contains(where: visible), let choice = start.first(where: visible) { return choice }
                }
            }
            return nil
            #endif
        }
        let decisionDeadline = Date().addingTimeInterval(30)
        while !hand.exists {
            if let choice = replacementInGameWindow() {
                press(choice)
                break
            }
            guard Date() < decisionDeadline else {
                XCTFail("Expected a real hand or the visible replacement sheet in the game window")
                return
            }
            _ = hand.waitForExistence(timeout: 0.3)
        }
    }

    private enum ProfileError: Error { case unsafeApplication }

    @MainActor private func disposableApplication() throws -> (XCUIApplication, String) {
        let environment = ProcessInfo.processInfo.environment
        #if os(macOS)
            let products = try XCTUnwrap(environment["TUNDRA_VISUAL_PRODUCTS"])
            let url = URL(fileURLWithPath: products).appendingPathComponent("TundraClans.app")
            let bundle = try XCTUnwrap(Bundle(url: url))
            guard bundle.bundleIdentifier == "org.tundraclans.visual.app-macos" else {
                XCTFail("Existing saves may only be replaced inside the dedicated Mac visual-test application")
                throw ProfileError.unsafeApplication
            }
            return (XCUIApplication(url: url), "macos")
        #elseif targetEnvironment(simulator)
            guard environment["TUNDRA_VISUAL_CONTEXT"] == "disposable-simulator" else {
                XCTFail("Existing saves may only be replaced on the explicitly disposable simulator")
                throw ProfileError.unsafeApplication
            }
            return (XCUIApplication(), "ios")
        #else
            XCTFail("This journey requires the disposable Mac or simulator profile")
            throw ProfileError.unsafeApplication
        #endif
    }

}


#if os(iOS)
// Only the four legal opening-space coordinates and quarter turns can produce named outcomes.
private enum LocalDraftWitness {
    static func status(value: String?, label: String?, from: (Int, Int), to: (Int, Int), angle: Int) -> String {
        if value == nil && label == nil { return "unavailable" }
        for cell in [(0, 1), (1, 0), (0, -1), (-1, 0)] {
            for turn in [0, 90, 180, 270] {
                let position = "(\(cell.0), \(cell.1)), \(turn)°"
                guard value == position || label == position else { continue }
                let location = cell == from ? "source" : (cell == to ? "target" : "another-cell")
                return location + (turn == angle ? "-same-angle" : "-different-angle")
            }
        }
        if (value ?? "").isEmpty && label?.hasPrefix("Drag to a neighboring space") == true { return "unstaged" }
        return "unreported"
    }

    static func picture(board: CGRect?, box: CGRect?, side: CGFloat, from: (Int, Int), to: (Int, Int)) -> String {
        guard let board, let box, !board.isEmpty, !box.isEmpty, side.isFinite, side > 0,
              (0.5...1.5).contains(box.width / side), (0.5...1.5).contains(box.height / side) else { return "unmeasured" }
        func covers(_ cell: (Int, Int)) -> Bool {
            box.contains(CGPoint(x: board.midX + CGFloat(cell.0)*side, y: board.midY - CGFloat(cell.1)*side))
        }
        if covers(from) { return "source-projection" }
        if covers(to) { return "target-projection" }
        return "elsewhere"
    }
}
#endif
