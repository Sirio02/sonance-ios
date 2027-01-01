import XCTest

/// The in-app self-test (slice 5.4) on the demo library: the automatic part runs to its end, the guided step is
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
        XCTAssertTrue(app.buttons["tab.listens"].waitForExistence(timeout: 15), "the app did not launch")
        app.buttons["tab.listens"].tap()
        // The hidden page Officina: Ascolti, Informazioni, a long press on the version.
        let information = app.descendants(matching: .any)["listens.information"].firstMatch
        XCTAssertTrue(information.waitForExistence(timeout: 10), "missing the Informazioni tile")
        var swipes = 0
        // Above the floating tab bar too (its top is 96 pt from the bottom): the page scrolls under it.
        while !(information.isHittable && information.frame.midY < app.frame.maxY - 110) && swipes < 12 {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
        Thread.sleep(forTimeInterval: 1)  // the page has stopped: a tap on a moving page only stops it
        information.tap()
        let version = app.descendants(matching: .any)["settings.version"].firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 10), "missing the version")
        Thread.sleep(forTimeInterval: 1)
        version.press(forDuration: 2.5)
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
        let result = app.staticTexts["selftest.result"]
        if !result.waitForExistence(timeout: 12), skip.exists {
            // Seen once in CI (run 51020570750): a tap in the middle of "Salta" did nothing. Kept in the artifact.
            let note = XCTAttachment(string: "the first tap on Salta did nothing")
            note.name = "selftest-tocco-perso"
            note.lifetime = .keepAlways
            add(note)
            skip.tap()
        }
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
