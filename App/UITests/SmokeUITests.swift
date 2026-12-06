import XCTest

/// UI smoke test (ADR 0020 slice 2.3, ADR 0023): the app launches, the own tab bar works, the
/// mini-vinyl opens the player. Screenshots are kept as attachments and exported by CI
/// (`ci.yml`, job `ui-smoke`, manual dispatch only). The Simulator holds no personal data.
@MainActor
final class SmokeUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        app.launch()
        return app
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
        XCTAssertTrue(app.buttons["tab.settings"].isSelected)
        keepScreenshot("02-impostazioni", of: app)

        app.buttons["tab.home"].tap()
        XCTAssertTrue(app.buttons["tab.home"].isSelected)
    }

    func testMiniVinylOpensThePlayer() {
        let app = launch()
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "missing mini-vinyl")
        mini.tap()
        // The player's disc ("Vinile") enters the accessibility tree once the flight ends.
        let disc = app.descendants(matching: .any)["Vinile"]
        XCTAssertTrue(disc.waitForExistence(timeout: 10), "the player did not open")
        keepScreenshot("03-player", of: app)
    }
}
