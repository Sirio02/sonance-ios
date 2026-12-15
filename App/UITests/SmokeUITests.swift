import XCTest

/// UI smoke test (ADR 0020 slice 2.3, ADR 0023): the app launches, the own tab bar works, the
/// mini-vinyl opens the player. Screenshots are kept as attachments and exported by CI
/// (`ci.yml`, job `ui-smoke`, manual dispatch only). The Simulator holds no personal data.
@MainActor
final class SmokeUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-skipSplash", "YES"]
        app.launch()
        return app
    }

    /// The `.isSelected` trait follows SwiftUI state on the next render pass: wait for it.
    private func waitSelected(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, "not selected", file: file, line: line)
    }

    private func keepScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTabBarNavigates() {
        let app = launch()
        for id in ["tab.home", "tab.library", "tab.discover", "tab.settings"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 15), "missing \(id)")
        }
        keepScreenshot("01-home", of: app)

        app.buttons["tab.settings"].tap()
        waitSelected(app.buttons["tab.settings"])
        keepScreenshot("02-impostazioni", of: app)

        app.buttons["tab.home"].tap()
        waitSelected(app.buttons["tab.home"])
    }

    func testMiniVinylOpensThePlayer() {
        let app = launch()
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "missing mini-vinyl")
        mini.tap()
        // The player's disc enters the accessibility tree once the flight ends.
        let disc = app.descendants(matching: .any)["playerDisc"]
        XCTAssertTrue(disc.waitForExistence(timeout: 10), "the player did not open")
        keepScreenshot("03-player", of: app)
    }
}
