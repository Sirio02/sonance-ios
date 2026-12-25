import XCTest

/// Xcode's accessibility audit on the main screens (SPEC 19 #12, slice 5.4): missing descriptions, traits, target size
/// and contrast, one audit each: all of them in one call do not finish in time on the CI Simulator (run 50546833539).
/// Every finding, and every audit that did not finish, goes into a text attachment exported with the screenshots. A
/// control without a description, or a description audit that did not finish, fails the test (VoiceOver would have
/// nothing to say); the rest is judged by eye, because the audit also flags text over the disc and system controls.
@MainActor
final class AccessibilityUITests: XCTestCase {
    private var findings: [String] = []
    private var undescribed: [String] = []

    private func launch(theme: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-skipSplash", "YES", "-library.demo", "1",
            "-library.section", "tracks", "-theme", theme,
        ]
        app.launch()
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 15), "the app did not launch")
        return app
    }

    private func audit(_ screen: String, _ app: XCUIApplication) {
        let audits: [(name: String, type: XCUIAccessibilityAuditType)] = [
            ("descrizioni", .sufficientElementDescription), ("ruoli", .trait), ("bersagli", .hitRegion),
            ("contrasto", .contrast),
        ]
        for audit in audits {
            // Elements are looked up after the audit: each lookup is a new snapshot and eats the audit's time.
            var issues: [XCUIAccessibilityAuditIssue] = []
            // One more try after a time-out only (the CI Simulator, 5.6 runs): what an audit finds is never retried.
            var failure: Error?
            for _ in 0..<2 {
                issues = []
                do {
                    try app.performAccessibilityAudit(for: audit.type) { (issue: XCUIAccessibilityAuditIssue) -> Bool in
                        issues.append(issue)
                        return true  // collected, judged below
                    }
                    failure = nil
                    break
                } catch {
                    failure = error
                }
            }
            if let error = failure {
                let line: String = "\(screen) · \(audit.name) · NON COMPLETATO: \(error.localizedDescription)"
                findings.append(line)
                if audit.type == .sufficientElementDescription { undescribed.append(line) }
            }
            for issue in issues {
                let element: String = describe(issue.element, path: audit.type != .contrast)
                let line: String = "\(screen) · \(audit.name) · \(issue.compactDescription) · \(element)"
                findings.append(line)
                // Layout shapes the app hides from VoiceOver on purpose (gaps, the handle) are flagged too: type "other",
                // reported only. A button, an image or a text without a description is a defect.
                if audit.type == .sufficientElementDescription, issue.element?.elementType != .other {
                    undescribed.append(line)
                }
            }
        }
    }

    /// The audit also judges what another layer hides (the prerendered tabs and player): "coperto" marks it.
    private func describe(_ element: XCUIElement?, path: Bool) -> String {
        guard let element, element.exists else { return "no element" }
        let f: CGRect = element.frame
        let place: String = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
        var text: String = "\(element.elementType.rawValue) id=\(element.identifier) label=\(element.label) · \(place)"
        if !element.isHittable { text += " · coperto" }
        if path, let range = element.debugDescription.range(of: "Path to element:") {
            text += "\n" + String(element.debugDescription[range.lowerBound...].prefix(2_500))
        }
        return text
    }

    private func report(_ name: String) {
        let text: String = findings.isEmpty ? "no finding" : findings.joined(separator: "\n")
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(undescribed.isEmpty, undescribed.joined(separator: " | "))
    }

    /// The CI Simulator sometimes loses the first tap after an audit (run 51566647942: the recording shows the button never
    /// pressed, and the queue was missing two minutes later). One more tap, written in the report; two lost taps fail.
    private func startMusic(_ shuffle: XCUIElement, _ app: XCUIApplication) {
        let mini = app.descendants(matching: .any)["miniVinyl"]
        for attempt in 1...2 {
            shuffle.tap()
            let playing = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value BEGINSWITH %@", "in riproduzione"), object: mini)
            if XCTWaiter().wait(for: [playing], timeout: 10) == .completed { return }
            findings.append("home · riproduzione non partita al tocco \(attempt)")
        }
        XCTFail("the music did not start")
    }

    private func auditScreens(theme: String) {
        let app = launch(theme: theme)
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        audit("home", app)
        startMusic(shuffle, app)
        app.buttons["tab.library"].tap()
        audit("libreria", app)
        app.buttons["tab.discover"].tap()
        audit("scopri", app)
        app.buttons["tab.settings"].tap()
        audit("impostazioni", app)
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "missing mini-vinyl")
        mini.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playerDisc"].waitForExistence(timeout: 10), "no player")
        Thread.sleep(forTimeInterval: 1)  // the open and the disc's start are over: the audit's snapshot stays still
        audit("player", app)
        app.descendants(matching: .any)["player.queue"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["queue.current"].waitForExistence(timeout: 10), "no queue")
        audit("coda", app)
    }

    func testAuditDarkTheme() {
        auditScreens(theme: "notte")
        report("130-accessibilita-notte")
    }

    /// The page of a record of "Scopri" and the player with a guest that is slow to come (slice 8.2). In the CI shard
    /// "discover": the two above fill theirs.
    func testDiscoverRecord() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-skipSplash", "YES", "-discover.demo", "1",
            "-discover.demoDownload", "late", "-theme", "crema", "-shell.mini.x", "0", "-shell.mini.y", "0",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["tab.discover"].waitForExistence(timeout: 15), "the app did not launch")
        app.buttons["tab.discover"].tap()
        let draw = app.descendants(matching: .any)["discover.draw"].firstMatch
        XCTAssertTrue(draw.waitForExistence(timeout: 10), "missing the draw button")
        draw.tap()
        let drawn = app.descendants(matching: .any)["discover.drawn"].firstMatch
        XCTAssertTrue(drawn.waitForExistence(timeout: 10), "nothing was drawn")
        Thread.sleep(forTimeInterval: 1)
        drawn.tap()
        let listen = app.descendants(matching: .any)["discover.listen"].firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 10), "the record did not open")
        listen.tap()
        XCTAssertTrue(app.descendants(matching: .any)["discover.listen.another"].firstMatch.waitForExistence(timeout: 10),
                      "no other record is offered")
        audit("disco di scopri", app)
        app.descendants(matching: .any)["miniVinyl"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playerDisc"].waitForExistence(timeout: 10), "no player")
        Thread.sleep(forTimeInterval: 1)
        audit("player in attesa", app)
        report("132-accessibilita-scopri")
    }

    func testAuditLightTheme() {
        auditScreens(theme: "crema")
        report("131-accessibilita-crema")
    }
}
