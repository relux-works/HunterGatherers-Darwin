#if os(iOS)
import UIKit
import XCTest

final class IPadRotationUITests: XCTestCase {
    // A real local iPad match must retain the exact legal draft while rotating, wait
    // for deliberate confirmation, expose its nearby role step and record the clan's turn.
    @MainActor
    func testStagedTileSurvivesRotationAndCompletesItsTurn() async throws {
        continueAfterFailure = false
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["TUNDRA_VISUAL_CONTEXT"] == "disposable-ipad",
              UIDevice.current.userInterfaceIdiom == .pad else {
            XCTFail("This test requires the dedicated disposable iPad Simulator.")
            return
        }
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.orientation = .portrait
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        func element(_ id: String) -> XCUIElement {
            app.windows.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func press(_ id: String) {
            let item = app.windows.descendants(matching: .button).matching(identifier: id).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 20), id)
            XCTAssertTrue(item.isEnabled && item.isHittable, id)
            item.tap()
        }
        func text(_ id: String, includes terms: [String]) -> XCUIElement {
            let match = NSCompoundPredicate(andPredicateWithSubpredicates: terms.map {
                NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", $0, $0)
            })
            let item = app.windows.descendants(matching: .any).matching(identifier: id).matching(match).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 20), id + " must expose " + terms.joined(separator: " / "))
            return item
        }
        func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
        func waitForWindow(landscape: Bool) async throws -> XCUIElement {
            let window = app.windows.containing(.any, identifier: "board.canvas").firstMatch
            XCTAssertTrue(window.waitForExistence(timeout: 20))
            for _ in 0..<100 {
                let frame = window.frame
                if !frame.isEmpty && (landscape ? frame.width > frame.height : frame.height > frame.width) {
                    return window
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTFail("The actual game window must rotate with the simulator")
            return window
        }

        XCTAssertFalse(element("local.resume").exists, "The disposable iPad must start without a saved match")
        press("local.entry")
        let clanField = app.textFields["local.clan.0"].firstMatch
        XCTAssertTrue(clanField.waitForExistence(timeout: 20))
        let first = try XCTUnwrap((clanField.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertFalse(first.isEmpty)
        XCTAssertNotEqual(first, clanField.placeholderValue)
        press("local.start")
        _ = text("board.turn", includes: [first, "Place a land tile"])
        _ = try await waitForWindow(landscape: false)
        XCTAssertFalse(element("board.preview").exists)
        press("board.nextCell")
        let preview = element("board.preview")
        let place = element("board.place")
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(place.waitForExistence(timeout: 20))
        for _ in 0..<4 where !place.isEnabled { press("board.preview.right") }
        XCTAssertTrue(place.isEnabled && place.isHittable)
        let draft = try XCTUnwrap(element("board.draftStatus").value as? String)
        XCTAssertNotNil(draft.range(of: #"^\(-?\d+, -?\d+\), (0|90|180|270)°$"#, options: .regularExpression))
        try attachWindow(app, after: "board.preview", named: "ipad-portrait-draft")

        device.orientation = .landscapeLeft
        let window = try await waitForWindow(landscape: true)
        _ = text("board.turn", includes: [first, "Place a land tile"])
        _ = text("board.draftStatus", includes: [draft])
        XCTAssertFalse(element("board.pass").exists)
        let canvas = element("board.canvas")
        let map = canvas.frame.intersection(window.frame)
        XCTAssertTrue(map.contains(center(preview.frame)))
        XCTAssertTrue(place.isEnabled && place.isHittable && map.contains(center(place.frame)))
        XCTAssertLessThan(hypot(place.frame.midX-preview.frame.midX, place.frame.midY-preview.frame.midY),
                          preview.frame.width / 2 + 145)
        try attachWindow(app, after: "board.place", named: "ipad-landscape-draft")

        let staged = preview.frame
        press("board.place")
        _ = text("board.turn", includes: [first, "Choose a role or pass"])
        let pass = element("board.pass")
        XCTAssertTrue(pass.waitForExistence(timeout: 20))
        XCTAssertTrue(pass.isEnabled && pass.isHittable && map.contains(center(pass.frame)))
        XCTAssertLessThan(hypot(pass.frame.midX-staged.midX, pass.frame.midY-staged.midY),
                          staged.width / 2 + 155)
        try attachWindow(app, after: "board.pass", named: "ipad-landscape-follower")
        press("board.pass")
        _ = text("board.turn", includes: ["Place a land tile"])
        XCTAssertFalse(pass.exists)
        press("board.history")
        _ = text("board.history.event", includes: ["Placed a land tile", first])
        #else
        XCTFail("Only the disposable simulator is supported.")
        #endif
    }
}
#endif
