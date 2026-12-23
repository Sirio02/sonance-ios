import XCTest

/// The in-app self-test (slice 5.4) on the demo library: the automatic part runs to its end, the guided steps are
/// skipped, the result shows. The Simulator's numbers mean nothing (SPEC 16.1): only that every step runs.
@MainActor
final class SelfTestUITests: XCTestCase {
    private func keep(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSelfTestRunsToTheResult() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-skipSplash", "YES", "-library.demo", "1",
            "-library.section", "tracks", "-audio.warmUp", "YES",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["tab.settings"].waitForExistence(timeout: 15), "the app did not launch")
        app.buttons["tab.settings"].tap()
        let advanced = app.descendants(matching: .any)["settings.advanced"]
        var swipes = 0
        while !(advanced.exists && advanced.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        advanced.tap()
        let link = app.buttons["selftest.link"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "missing the self-test link")
        link.tap()
        let start = app.buttons["selftest.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "missing the start button")
        keep("124-autotest", app)
        start.tap()

        let skip = app.buttons["Salta"]
        XCTAssertTrue(app.buttons["Annulla"].waitForExistence(timeout: 10), "the self-test did not start")
        keep("125-autotest-in-corso", app)
        if !skip.waitForExistence(timeout: 360) {
            keep("126-autotest-bloccato", app)
            XCTFail("the automatic part did not end")
        }
        keep("126-autotest-scratch", app)
        skip.tap()
        let enough = app.buttons["Basta così"]
        if !enough.waitForExistence(timeout: 8), skip.exists {
            // Seen once in CI (run 51020570750): a tap in the middle of "Salta" did nothing. Kept in the artifact.
            let note = XCTAttachment(string: "the first tap on Salta did nothing")
            note.name = "selftest-tocco-perso"
            note.lifetime = .keepAlways
            add(note)
            skip.tap()
        }
        XCTAssertTrue(enough.waitForExistence(timeout: 15), "missing the drag step")
        keep("127-autotest-mini", app)
        enough.tap()
        let result = app.staticTexts["selftest.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 20), "no result")
        keep("128-autotest-risultato", app)
        app.swipeUp()
        keep("129-autotest-risultato-2", app)

        // The artifact says what the Simulator measured for the newest step (its rows fall between two screenshots).
        let paused = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Scratch a disco in pausa")).firstMatch
        let row = XCTAttachment(string: paused.exists ? paused.label : "row not found")
        row.name = "selftest-scratch-in-pausa"
        row.lifetime = .keepAlways
        add(row)
        // Every automatic check must have a value: a step that silently does nothing would hide on the device too.
        for title in ["Dissolvenze", "Frame con scratch simulato", "Scratch a disco in pausa", "Karaoke, riga attiva",
                      "Karaoke, tocco su una riga", "Scorrimento della libreria"] {
            let row = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, "nessuna misura"))
            XCTAssertEqual(row.count, 0, "\(title): nothing measured")
        }
        // Last: the rows above leave the screen, and the checks read what is on it.
        app.swipeUp()
        app.swipeUp()
        keep("129-autotest-risultato-3", app)
    }
}
