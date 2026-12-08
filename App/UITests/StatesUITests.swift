import XCTest

/// Screenshots of the main visual states (SPEC 16 "visual review loop", slice 3.4), exported by CI with the
/// smoke test (`ci.yml`, job `ui-smoke`, manual dispatch). The `qa-engineer` inspects them before the user.
/// States are set with launch arguments that land in `UserDefaults` (argument domain, this run only):
/// theme, pressing (code-generated covers), mini-vinyl position, Dynamic Type size, language. No personal data.
@MainActor
final class StatesUITests: XCTestCase {
    private func launch(_ defaults: [String: String] = [:], language: String = "it",
                        contentSize: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let locale = language == "it" ? "it_IT" : "en_US"
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        for (key, value) in defaults.sorted(by: { $0.key < $1.key }) {
            app.launchArguments += ["-\(key)", value]
        }
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 15), "the app did not launch")
        return app
    }

    private func settle(seconds: Double = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func showSettings(_ app: XCUIApplication) {
        let tab = app.buttons["tab.settings"]
        tab.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, "Settings not selected")
    }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openPlayer(_ app: XCUIApplication) {
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "missing mini-vinyl")
        mini.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playerDisc"].waitForExistence(timeout: 10),
                      "the player did not open")
    }

    /// Home in each theme; Aura with a coloured pressing (it is tinted by the disc), Crema with the mini-vinyl
    /// in the top-left corner.
    func testThemes() {
        let cases: [(String, [String: String])] = [
            ("10-tema-notte", ["theme": "notte", "vinyl.pressing": "vivid"]),
            ("11-tema-crema-mini-alto-sx", ["theme": "crema", "vinyl.pressing": "monochrome",
                                            "shell.mini.x": "0", "shell.mini.y": "0"]),
            ("12-tema-aura", ["theme": "aura", "vinyl.pressing": "gradient"]),
            ("13-tema-carbone", ["theme": "carbone", "vinyl.pressing": "classicBlack"]),
        ]
        for (name, defaults) in cases {
            let app = launch(defaults)
            // Aura is tinted once the disc texture of this pressing lands (~0.2 s): let it settle.
            settle()
            keep(name, app)
            app.terminate()
        }
    }

    /// The player disc with a long title (truncation on the arc) and without a cover (brand label).
    func testPlayerPressings() {
        for (name, pressing) in [("20-player-titolo-lungo", "gradient"), ("21-player-senza-cover", "classicBlack")] {
            let app = launch(["vinyl.pressing": pressing])
            openPlayer(app)
            keep(name, app)
            app.terminate()
        }
    }

    /// Largest accessibility text size: Home and Impostazioni.
    func testLargeDynamicType() {
        let app = launch(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        keep("30-testo-grande-home", app)
        showSettings(app)
        keep("31-testo-grande-impostazioni", app)
    }

    /// Import (slice 4.2): the progress card, the finished summary and the Inbox list, from a fixed demo snapshot
    /// (`import.demo`, ImportSectionModel); no real import runs.
    func testImport() {
        let progress = launch(["import.demo": "progress", "theme": "crema"])
        XCTAssertTrue(progress.descendants(matching: .any)["import.progress"].waitForExistence(timeout: 10),
                      "missing progress card")
        keep("50-importa-avanzamento", progress)
        progress.terminate()

        let summary = launch(["import.demo": "summary"])
        XCTAssertTrue(summary.descendants(matching: .any)["import.summary"].waitForExistence(timeout: 10),
                      "missing summary card")
        keep("51-importa-riepilogo", summary)
        summary.terminate()

        let inbox = launch(["import.demo": "inbox"])
        let row = inbox.descendants(matching: .any)["import.inbox"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing Inbox row")
        row.tap()
        XCTAssertTrue(inbox.descendants(matching: .any)["import.inbox.list"].waitForExistence(timeout: 10),
                      "the Inbox list did not open")
        settle(seconds: 0.5)
        keep("52-importa-inbox", inbox)
        inbox.terminate()

        let large = launch(["import.demo": "progress"], contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(large.descendants(matching: .any)["import.progress"].waitForExistence(timeout: 10))
        keep("53-importa-avanzamento-testo-grande", large)
        large.terminate()

        let failed = launch(["import.demo": "failed"])
        XCTAssertTrue(failed.descendants(matching: .any)["import.failed"].waitForExistence(timeout: 10),
                      "missing failed card")
        keep("54-importa-interrotta", failed)
    }

    /// Review (slice 4.3c): the "Da rivedere" list and detail from invented demo data (`review.demo`,
    /// ReviewModel), then Settings scrolled to "Metadati online".
    func testReview() {
        let app = launch(["review.demo": "1", "theme": "crema"])
        let homeRow = app.descendants(matching: .any)["review.row"]
        XCTAssertTrue(homeRow.waitForExistence(timeout: 10), "missing review row")
        homeRow.tap()
        XCTAssertTrue(app.descendants(matching: .any)["review.list"].waitForExistence(timeout: 10),
                      "the review list did not open")
        settle(seconds: 0.5)
        keep("55-da-rivedere-lista", app)

        let first = app.descendants(matching: .any)["review.row.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "missing first review row")
        first.tap()
        XCTAssertTrue(app.descendants(matching: .any)["review.detail"].waitForExistence(timeout: 10),
                      "the review detail did not open")
        settle(seconds: 0.5)
        keep("56-da-rivedere-dettaglio", app)
        app.terminate()

        let settings = launch(["review.demo": "1"])
        showSettings(settings)
        let toggle = settings.descendants(matching: .any)["metadata.online"]
        var swipes = 0
        while !(toggle.exists && toggle.isHittable) && swipes < 5 {
            settings.swipeUp()
            swipes += 1
        }
        settle(seconds: 0.5)
        keep("57-impostazioni-metadati", settings)
    }

    /// English: tab bar, Settings, theme names.
    func testEnglish() {
        let app = launch(language: "en")
        showSettings(app)
        keep("40-inglese-impostazioni", app)
    }
}
