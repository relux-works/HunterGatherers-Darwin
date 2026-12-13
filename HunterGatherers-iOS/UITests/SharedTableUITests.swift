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

        // AppKit can expose a second button through the Touch Bar. Only the game
        // window contains the controls and drag targets a player sees.
        let windows = app.windows
        func element(_ type: XCUIElement.ElementType, _ identifier: String) -> XCUIElement {
            windows.descendants(matching: type).matching(identifier: identifier).firstMatch
        }
        func button(_ identifier: String) -> XCUIElement { element(.button, identifier) }
        func visibleText(_ identifier: String?, matching predicate: NSPredicate) -> XCUIElement {
            let texts = windows.descendants(matching: .any)
            let candidates = identifier.map { texts.matching(identifier: $0) } ?? texts
            let text = candidates.matching(predicate).firstMatch
            if !text.waitForExistence(timeout: 25) {
                if windows.containing(.any, identifier: "shared.next").firstMatch.exists {
                    try? attachWindow(app, after: "shared.next", named: platform + "-shared-diagnostics")
                }
                XCTFail(identifier ?? "Visible table text")
            }
            let window = windows.containing(.any, identifier: identifier ?? "shared.table.tab").firstMatch
            XCTAssertTrue(window.exists && !text.frame.isEmpty && window.frame.intersects(text.frame))
            return text
        }
        func equals(_ content: String) -> NSPredicate {
            // SwiftUI Text uses AXValue on macOS and usually AXLabel on iOS.
            NSPredicate(format: "label == %@ OR value == %@", content, content)
        }
        func activate(_ item: XCUIElement) {
            #if os(iOS)
            if !item.isHittable { app.swipeUp() }
            #endif
            expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: item)
            waitForExpectations(timeout: 15)
            #if os(macOS)
            item.click()
            #else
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
            for label in ["Zoom out", "Zoom in", "Last tile"] {
                let camera = windows.descendants(matching: .button).matching(equals(label)).firstMatch
                if camera.exists && camera.isHittable {
                    XCTAssertFalse(camera.frame.contains(start.screenPoint), "Camera covers the drag source")
                    XCTAssertFalse(camera.frame.contains(end.screenPoint), "Camera covers the drop destination")
                }
            }
            #if os(macOS)
            start.click(forDuration: 0.18, thenDragTo: end)
            #else
            start.press(forDuration: 0.18, thenDragTo: end)
            #endif
        }
        tap("shared.entry")
        try attachWindow(app, after: "shared.server", named: platform + "-shared-setup")
        let server = element(.textField, "shared.server")
        let name = element(.textField, "shared.clan")
        XCTAssertTrue(server.waitForExistence(timeout: 15))
        activate(server)
        server.typeText(host + "\n")
        activate(name)
        name.typeText("Swift UI\n")
        tap("shared.admit")
        let codeFormat = "^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$"
        let code = visibleText("shared.lobby.code", matching: NSPredicate(
            format: "label MATCHES %@ OR value MATCHES %@", codeFormat, codeFormat))
        let originalCode = try XCTUnwrap([code.label, code.value as? String].compactMap { $0 }.first {
            $0.range(of: codeFormat, options: .regularExpression) != nil
        })
        XCTAssertEqual(originalCode.count, 6)
        // The real cross-platform lobby shares a public invitation through the platform share sheet.
        _ = visibleText("shared.invite.link", matching: equals("Share invitation"))
        let start = button("shared.start")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 30)
        tap("shared.start")
        try attachWindow(app, after: "shared.next", named: platform + "-shared-board")
        _ = visibleText("shared.turn.name", matching: equals("Swift UI"))
        let hand = element(.any, "shared.hand")
        let preview = element(.any, "shared.preview")
        let place = button("shared.place")
        let viewport = element(.any, "shared.canvas")
        #if os(iOS)
        // Measure the visible playing surface, excluding the camera row, in the real hosted phone window.
        let windowSize = windows.firstMatch.frame.size
        let regularPortrait = (350..<600).contains(windowSize.width) && windowSize.height >= 760
        let initialMap = viewport.frame
        if regularPortrait {
            XCTAssertGreaterThanOrEqual(initialMap.height, 360)
            XCTAssertGreaterThanOrEqual(hand.frame.width, 104)
            XCTAssertGreaterThanOrEqual(hand.frame.height, 104)
            for id in ["shared.rotate.left", "shared.rotate.right", "shared.next", "shared.clans.open"] {
                let control = button(id)
                XCTAssertTrue(control.isEnabled && control.isHittable, id)
                XCTAssertGreaterThanOrEqual(control.frame.height, 43)
            }
        }
        #endif
        XCTAssertFalse(place.exists && place.isEnabled)
        // The shipping rules for the local fixture's seed 6 allow only +90° to the east
        // and only -90° to the south. The exact original angle must survive both drags.
        drag(hand, to: button("shared.occupied.0.0"))
        XCTAssertFalse(preview.exists)
        XCTAssertFalse(place.exists && place.isEnabled)
        drag(hand, to: button("shared.cell.1.0"))
        if !preview.waitForExistence(timeout: 20) {
            try attachWindow(app, after: "shared.next", named: platform + "-shared-diagnostics")
            XCTFail("Dragging the actual hand onto the free east square must stage its original rotation")
        }
        try attachWindow(app, after: "shared.preview", named: platform + "-shared-mismatch")
        func assertNearbyPlace(enabled: Bool) throws {
            if !place.waitForExistence(timeout: 12) {
                try attachWindow(app, after: "shared.preview", named: platform + "-shared-diagnostics")
                XCTFail("The staged square must expose its nearby Place button even when the edges do not fit")
                return
            }
            let state = NSPredicate(format: enabled ? "isEnabled == true AND isHittable == true" : "isEnabled == false")
            let ready = XCTNSPredicateExpectation(predicate: state, object: place)
            if XCTWaiter.wait(for: [ready], timeout: 12) != .completed {
                try attachWindow(app, after: "shared.preview", named: platform + "-shared-diagnostics")
                XCTFail("Nearby Place must reflect the staged tile's actual rotation")
                return
            }
            let previewWindow = windows.containing(.any, identifier: "shared.preview").firstMatch
            XCTAssertFalse(place.frame.isEmpty)
            XCTAssertTrue(previewWindow.frame.intersects(place.frame))
            XCTAssertLessThan(hypot(place.frame.midX - preview.frame.midX, place.frame.midY - preview.frame.midY), 190)
        }
        try assertNearbyPlace(enabled: false)
        #if os(iOS)
        if regularPortrait {
            // Opening real standings while a mismatched draft is selected must preserve the square and angle.
            let before = try XCTUnwrap(preview.value as? String)
            tap("shared.clans.open")
            for (index, name) in ["Swift UI", "Browser"].enumerated() {
                let row = element(.any, "shared.clans.row.\(index)")
                XCTAssertTrue(row.waitForExistence(timeout: 10))
                let spoken = row.label + " " + (row.value as? String ?? "")
                XCTAssertTrue(spoken.contains(name) && spoken.contains("0"))
            }
            tap("shared.clans.done")
            try assertNearbyPlace(enabled: false)
            XCTAssertEqual(preview.value as? String, before)
            XCTAssertEqual(viewport.frame.height, initialMap.height, accuracy: 2)
        }
        #endif
        tap("shared.preview.right")
        try assertNearbyPlace(enabled: true)
        let stagedAt = preview.frame
        drag(preview, to: hand)
        try assertNearbyPlace(enabled: true)
        XCTAssertLessThan(hypot(preview.frame.midX - stagedAt.midX, preview.frame.midY - stagedAt.midY), 2)
        let southernCell = button("shared.cell.0.1")
        let southernFrame = southernCell.frame
        let mapFrame = element(.any, "shared.canvas").frame
        let center = CGPoint(x: southernFrame.midX, y: southernFrame.midY)
        let strip = ["shared.preview.left", "shared.place", "shared.preview.right", "shared.preview.cancel"]
            .map { button($0).frame }.reduce(CGRect.null) { $0.union($1) }
        if max(mapFrame.maxX - center.x, center.x - mapFrame.minX) >= strip.width + 5 {
            XCTAssertFalse(strip.contains(center), "The nearby controls can leave this other square's center tappable")
        }
        drag(preview, to: southernCell)
        // The finger crosses the previous action strip on compact maps. The preview
        // itself must arrive on the southern cell with the original 90-degree orientation.
        // The shipping fixture permits only 270° here. Rejection, rejection, then acceptance
        // after two real left turns proves the retained 90° angle independently of AXValue presentation.
        try assertNearbyPlace(enabled: false)
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        let arrival = hypot(preview.frame.midX - southernFrame.midX, preview.frame.midY - southernFrame.midY)
        if arrival >= max(8, southernFrame.width / 4) {
            try attachWindow(app, after: "shared.preview", named: platform + "-shared-diagnostics")
            XCTFail("The visible draft must land on the southern square; measured center distance \(Int(arrival.rounded())) pt")
        }
        tap("shared.preview.left")
        try assertNearbyPlace(enabled: false)
        tap("shared.preview.left")
        try assertNearbyPlace(enabled: true)
        try attachWindow(app, after: "shared.preview", named: platform + "-shared-draft")
        let placeCenter = CGPoint(x: place.frame.midX, y: place.frame.midY)
        tap("shared.place")
        // The real server now reports an occupied square and the same clan's role step.
        // Confirming against the wrong board must never look like a successful turn.
        let committed = button("shared.occupied.0.1")
        if !committed.waitForExistence(timeout: 20) {
            try attachWindow(app, after: "shared.turn.name", named: platform + "-shared-diagnostics")
            XCTFail("The confirmed room must contain the newly placed southern square")
        }
        try attachWindow(app, after: "shared.turn.name", named: platform + "-shared-committed")
        _ = visibleText("shared.turn.name", matching: equals("Swift UI"))
        _ = visibleText("shared.phase.role", matching: equals("Choose a role or pass."))
        let pass = button("shared.nearby.pass")
        let roleMenu = element(.any, "shared.nearby.role")
        func roleGeometry() {
            func box(_ e: XCUIElement) -> String {
                guard e.exists else { return "absent" }
                let rect = e.frame
                let values = [rect.minX, rect.minY, rect.width, rect.height]
                guard !rect.isNull, !rect.isInfinite, values.allSatisfy(\.isFinite) else { return "unavailable frame" }
                let metrics = values.map { String(format: "%.0f", Double($0)) }
                return metrics.joined(separator: ",") + (e.isHittable ? " hit" : " no-hit")
            }
            XCTContext.runActivity(named: "Role geometry | map " + box(viewport) + " | occupied " + box(committed)
                + " | role " + box(roleMenu) + " | pass " + box(pass)
                + " | locate " + String(element(.any, "shared.locate-active").exists)) { _ in }
        }
        if !pass.waitForExistence(timeout: 20) || !pass.isEnabled || !pass.isHittable {
            roleGeometry()
            try attachWindow(app, after: "shared.turn.name", named: platform + "-shared-diagnostics")
            XCTFail("A confirmed placement must expose the enabled nearby Pass control")
        }
        if !roleMenu.exists || !roleMenu.isEnabled || !roleMenu.isHittable || !viewport.exists ||
            !viewport.frame.contains(CGPoint(x: committed.frame.midX, y: committed.frame.midY)) ||
            !viewport.frame.contains(CGPoint(x: pass.frame.midX, y: pass.frame.midY)) { roleGeometry() }
        XCTAssertTrue(roleMenu.exists && roleMenu.isEnabled && roleMenu.isHittable)
        XCTAssertTrue(viewport.exists && viewport.frame.contains(CGPoint(x: committed.frame.midX, y: committed.frame.midY)))
        XCTAssertTrue(viewport.frame.contains(CGPoint(x: pass.frame.midX, y: pass.frame.midY)))
        XCTAssertLessThan(hypot(pass.frame.midX - committed.frame.midX, pass.frame.midY - committed.frame.midY),
                          max(committed.frame.width, committed.frame.height) / 2 + 150)
        #if os(macOS)
        if viewport.frame.width >= 600 && viewport.frame.height >= 460 {
            func travel() -> CGFloat { hypot(pass.frame.midX - placeCenter.x, pass.frame.midY - placeCenter.y) }
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline && (committed.frame.width < 280 || travel() > 44) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            }
            if committed.frame.width < 280 || travel() > 44 { roleGeometry() }
            try attachWindow(app, after: "shared.nearby.pass", named: platform + "-shared-follower")
            XCTAssertGreaterThanOrEqual(committed.frame.width, 280, "Keep the available 285pt working view")
            let distance = travel()
            XCTAssertLessThanOrEqual(distance, 44, "The next actual click should be within one 44pt button")
            XCTContext.runActivity(named: "Actual Place to Pass distance \(Int(distance.rounded())) pt") { _ in }
        } else {
            try attachWindow(app, after: "shared.nearby.pass", named: platform + "-shared-follower")
        }
        #else
        if regularPortrait {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline && (committed.frame.width < 200 || committed.frame.height < 200) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            }
        }
        try attachWindow(app, after: "shared.nearby.pass", named: platform + "-shared-follower")
        if regularPortrait {
            XCTAssertGreaterThanOrEqual(committed.frame.width, 200, "Use the available portrait role zoom")
            XCTAssertGreaterThanOrEqual(committed.frame.height, 200)
            XCTAssertEqual(viewport.frame.height, initialMap.height, accuracy: 2)
            XCTAssertEqual(viewport.frame.minY, initialMap.minY, accuracy: 2)
            XCTAssertTrue(viewport.frame.insetBy(dx: -2, dy: -2).contains(committed.frame))
            for id in ["role.legend.fisher", "role.legend.hunter", "role.legend.gatherer", "role.legend.hut"] {
                XCTAssertTrue(button(id).isHittable, id)
            }
            XCTContext.runActivity(named: "Shared portrait map \(Int(viewport.frame.height)) pt, role tile \(Int(committed.frame.width)) pt") { _ in }
        }
        #endif
        let actualSites = assertSharedDeerClear(app, tile: committed)
        try exerciseWaterChoices(app, sites: actualSites, pass: pass)
        tap("shared.nearby.pass")
        _ = visibleText("shared.turn.waiting", matching: equals("Waiting for the other clan."))
        _ = visibleText("shared.turn.name", matching: equals("Browser"))
        #if os(iOS)
        if regularPortrait {
            XCTAssertEqual(viewport.frame.height, initialMap.height, accuracy: 2)
            XCTAssertTrue(button("shared.clans.open").isHittable)
        }
        #endif
        app.terminate()
        app.launch()
        tap("shared.entry")
        _ = visibleText("shared.turn.waiting", matching: equals("Waiting for the other clan."))
        _ = visibleText("shared.turn.name", matching: equals("Browser"))
        #if os(macOS)
        _ = visibleText(nil, matching: equals(originalCode))
        #endif
        XCTAssertFalse(button("shared.admit").exists)

        tap("shared.campfire.tab")
        let message = element(.any, "shared.message")
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        activate(message)
        let greeting = "Greetings from the valley"
        message.typeText(greeting)
        tap("shared.send")
        _ = visibleText("shared.chat.body", matching: equals(greeting))
        #if os(iOS)
        if app.keyboards.firstMatch.exists {
            tap("shared.keyboard.done")
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
            waitForExpectations(timeout: 10)
        }
        #endif
        try attachWindow(app, after: "shared.message", named: platform + "-shared-chat")

        // The Node/JS peer still owns this table's other seat after a cold restore.
        // Its fixture has no SFU configured. Campfire must reflect the host's voice
        // availability without offering a separate FaceTime call or requesting a microphone.
        let panels = element(.segmentedControl, "shared.campfire.panels")
        if panels.exists {
            activate(panels.buttons["Voice"])
        }
        _ = visibleText("shared.voice.unavailable", matching: equals("Voice is unavailable on this server."))
        let sharePlay = windows.descendants(matching: .any).matching(equals("Invite through SharePlay")).firstMatch
        XCTAssertFalse(sharePlay.exists)
        XCTAssertFalse(button("shared.voice.quickMute").exists)
    }

    // On the real hosted turn, a water site is a single ordinary button. Canceling is inert.
    // Choosing Hut only stages its exact action. Clear restores the original Pass without a network move.
    @MainActor private func exerciseWaterChoices(_ app: XCUIApplication, sites: [XCUIElement], pass: XCUIElement) throws {
        let water = try XCTUnwrap(sites.first { Set(spokenRole($0).components(separatedBy: " / ")) == ["Fisher", "Hut"] })
        let names = sites.map { spokenRole($0) }
        XCTAssertEqual(names.filter { $0 == "Hunter" }.count, 2)
        XCTAssertEqual(names.filter { $0 == "Gatherer" }.count, 1)
        let fisher = app.buttons["shared.siteChoices.option.fisher"].firstMatch
        let hut = app.buttons["shared.siteChoices.option.hut"].firstMatch
        let cancel = app.buttons["shared.siteChoices.cancel"].firstMatch
        let confirm = app.buttons["shared.confirm"].firstMatch
        let clear = app.buttons["shared.clear-role"].firstMatch

        func ready(_ item: XCUIElement, _ stage: String) {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true"), object: item)
            if XCTWaiter.wait(for: [expectation], timeout: 8) != .completed {
                XCTContext.runActivity(named: "Water site \(stage): options \(fisher.exists)/\(hut.exists), cancel \(cancel.exists), confirm \(confirm.exists), pass \(pass.exists)") { _ in }
                XCTFail("The expected water-site control was unavailable at \(stage)")
            }
        }
        func press(_ item: XCUIElement, _ stage: String) {
            ready(item, stage)
            #if os(macOS)
            item.click()
            #else
            item.tap()
            #endif
        }
        func opened() {
            ready(fisher, "fisher"); ready(hut, "hut"); ready(cancel, "cancel")
            XCTAssertTrue(spokenRole(fisher) == "Fisher" && spokenRole(hut) == "Hut")
            XCTAssertGreaterThanOrEqual(fisher.frame.height, 43)
            XCTAssertGreaterThanOrEqual(hut.frame.height, 43)
        }

        press(water, "first open")
        opened()
        #if os(macOS)
        app.typeKey(.escape, modifierFlags: [])
        #else
        press(cancel, "cancel action")
        #endif
        ready(pass, "after cancel")
        XCTAssertFalse(confirm.exists)
        press(water, "second open")
        opened()
        press(hut, "stage hut")
        ready(confirm, "provisional hut")
        XCTAssertTrue(spokenRole(confirm) == "Confirm action · Hut")
        XCTAssertFalse(pass.exists)
        press(clear, "clear provisional hut")
        ready(pass, "after clear")
        XCTAssertFalse(confirm.exists)
    }
}
