import XCTest

extension XCTestCase {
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
