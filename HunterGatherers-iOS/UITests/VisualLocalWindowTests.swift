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
        #if os(iOS)
        let tundraRules = app.buttons["rules.tundra"].firstMatch
        for _ in 0..<4 where !tundraRules.isHittable { app.swipeUp() }
        #endif
        choose("rules.tundra")
        // Read the first actual profile from the form. A clan’s display name is independent
        // of its piece color, and both must survive starting the match.
        func clanName(at index: Int) throws -> String {
            let field = app.textFields["local.clan.\(index)"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20), "Expected an editable clan in turn order")
            let name = try XCTUnwrap((field.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
            XCTAssertFalse(name.isEmpty)
            XCTAssertNotEqual(name, field.placeholderValue)
            return name
        }
        let firstClan = try clanName(at: 0)
        #if os(macOS)
        let secondClan = try clanName(at: 1)
        XCTAssertNotEqual(firstClan, secondClan)
        #endif
        choose("local.start")
        _ = visibleText("board.turn", containing: [firstClan, "Place a land tile"])
        #if os(macOS)
        // The idle desktop table must teach the real pointer action in each supported language.
        _ = visibleText("board.draftStatus", containing: ["Drag to a neighboring space, or click one."])
        #endif
        try attachWindow(app, after: "board.turn", named: platform + "-first-turn")
        let place = app.buttons["board.place"].firstMatch
        let preview = app.descendants(matching: .any)["board.preview"].firstMatch
        XCTAssertFalse(preview.exists)
        XCTAssertFalse(place.exists && place.isEnabled, "An untouched map must have no chosen placement")
        #if os(macOS)
        choose("board.settings")
        _ = visibleText("board.settings.title", containing: ["Table settings"])
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        choose("board.settings.close")
        XCTAssertFalse(preview.exists, "The board command must not select a cell behind Settings")
        XCTAssertFalse(place.exists && place.isEnabled)
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        #else
        choose("board.nextCell")
        #endif
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(place.waitForExistence(timeout: 20))
        for _ in 0..<4 where !place.isEnabled { choose("board.preview.right") }
        XCTAssertTrue(place.isEnabled && place.isHittable)
        XCTAssertLessThan(hypot(place.frame.midX - preview.frame.midX, place.frame.midY - preview.frame.midY), 190)
        choose("board.place")
        _ = visibleText("board.turn", containing: [firstClan, "Choose a role or pass"])
        choose("board.pass")
        #if os(macOS)
        // The extra turn from a menhir may legitimately leave the same clan active.
        let following = visibleText("board.turn", containing: ["Place a land tile"])
        let followingText = following.label + " " + (following.value as? String ?? "")
        let nextClan = try XCTUnwrap([firstClan, secondClan].first { followingText.contains($0) })
        #endif
        choose("board.settings")
        try attachWindow(app, after: "board.settings.title", named: platform + "-settings")
        // The native menu must repaint a real, already-played board and preserve its previous preference.
        #if os(macOS)
        let art = app.windows.descendants(matching: .any).matching(identifier: "board.settings.art").firstMatch
        #else
        let art = app.descendants(matching: .any).matching(identifier: "board.settings.art").firstMatch
        #endif
        XCTAssertTrue(art.waitForExistence(timeout: 12))
        let original = try XCTUnwrap(art.value as? String)
        func selectArtwork(_ title: String) {
            let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
            expectation(for: ready, evaluatedWith: art)
            waitForExpectations(timeout: 12)
            #if os(macOS)
            art.click()
            let choice = app.menus.menuItems[title].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 12))
            choice.click()
            #else
            art.tap()
            let choice = app.buttons[title].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 12))
            choice.tap()
            #endif
            expectation(for: NSPredicate(format: "value == %@", title), evaluatedWith: art)
            waitForExpectations(timeout: 12)
        }
        selectArtwork("Polar Night")
        choose("board.settings.close")
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: art)
        waitForExpectations(timeout: 12)
        try attachWindow(app, after: "board.hand", named: platform + "-atelier-aurora")
        choose("board.settings")
        selectArtwork(original)
        choose("board.settings.close")
        choose("board.history")
        let entry = visibleText("board.history.event", containing: ["Placed a land tile", firstClan])
        let spoken = entry.label + " " + (entry.value as? String ?? "")
        XCTAssertNil(spoken.range(of: #"(?:START|TILE|MENHIR|REG|MEN)_[A-Z0-9_]+"#, options: .regularExpression))
        let diagnostics = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Debug Slot Info", "Debug Slot Info")
        XCTAssertFalse(app.staticTexts.matching(diagnostics).firstMatch.exists)
        try attachWindow(app, after: "board.history.title", named: platform + "-chronicle")

        #if os(macOS)
        // A new process must restore the same player and placement under a genuinely
        // different locale. The QA app has its own sandbox, so the existing save is kept.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        _ = visibleText("local.resume", containing: ["Продолжить сохранённую партию"])
        try attachWindow(app, after: "local.resume", named: "macos-ru-home")
        choose("local.resume")
        _ = visibleText("board.turn", containing: [nextClan, "Выложить тайл местности"])
        _ = visibleText("board.draftStatus", containing: ["Перетащите тайл на соседнюю клетку или щёлкните по ней."])
        try attachWindow(app, after: "board.turn", named: "macos-ru-restored")
        choose("board.history")
        _ = visibleText("board.history.event", containing: ["Выложен тайл местности", firstClan])
        choose("board.history.close")
        choose("board.settings")
        _ = visibleText("board.settings.title", containing: ["Настройки стола"])
        try attachWindow(app, after: "board.settings.title", named: "macos-ru-settings")
        // The preceding clan passed on the first turn. This restored local table has all its
        // followers available, so any offered legal second tile can exercise the Russian site labels.
        choose("board.settings.close")
        choose("board.nextCell")
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        for _ in 0..<3 where !place.isEnabled { choose("board.preview.right") }
        XCTAssertTrue(place.isEnabled)
        choose("board.place")
        XCTAssertTrue(app.buttons["board.pass"].firstMatch.waitForExistence(timeout: 15))
        let sites = roleSites(app, prefix: "board.site.", russian: true)
        let site = try XCTUnwrap(sites.sorted { $0.identifier < $1.identifier }.first)
        let siteName = spokenRole(site)
        site.click()
        if siteName.contains(" / ") {
            choose("board.siteChoices.option.fisher")
        }
        // A real click must reach the game and write the chosen clan's action to its Chronicle.
        choose("board.history")
        let event = siteName == "Хижина" ? "Построена хижина" : "На тайл отправлен житель"
        _ = visibleText("board.history.event", containing: [event, nextClan])
        #endif
    }
}
