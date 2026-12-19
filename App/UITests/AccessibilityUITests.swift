import XCTest

/// Xcode's accessibility audit on the main screens (SPEC 19 #12, slice 5.4): contrast, target size, missing
/// descriptions, clipped text, Dynamic Type. Every finding goes into a text attachment exported with the
/// screenshots; a missing description fails the test (VoiceOver would have nothing to say), the rest is judged by
/// eye because the audit also flags text over the disc, decorative elements and system controls.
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

    private func audit(_ screen: String, _ app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: .all) { (issue: XCUIAccessibilityAuditIssue) -> Bool in
            let element: String = issue.element.map { (e: XCUIElement) -> String in
                e.exists ? "\(e.elementType.rawValue) id=\(e.identifier) label=\(e.label)" : "gone"
            } ?? "no element"
            let line: String = "\(screen) · \(issue.compactDescription) · \(element)"
            self.findings.append(line)
            if issue.auditType == .sufficientElementDescription { self.undescribed.append(line) }
            return true  // collected, judged below
        }
    }

    private func report(_ name: String) {
        let text: String = findings.isEmpty ? "no finding" : findings.joined(separator: "\n")
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(undescribed.isEmpty, undescribed.joined(separator: " | "))
    }

    private func auditScreens(theme: String) throws {
        let app = launch(theme: theme)
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        try audit("home", app)
        shuffle.tap()
        app.buttons["tab.library"].tap()
        try audit("libreria", app)
        app.buttons["tab.settings"].tap()
        try audit("impostazioni", app)
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "missing mini-vinyl")
        mini.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playerDisc"].waitForExistence(timeout: 10), "no player")
        try audit("player", app)
        app.descendants(matching: .any)["player.queue"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["queue.current"].waitForExistence(timeout: 10), "no queue")
        try audit("coda", app)
    }

    func testAuditDarkTheme() throws {
        try auditScreens(theme: "notte")
        report("130-accessibilita-notte")
    }

    func testAuditLightTheme() throws {
        try auditScreens(theme: "crema")
        report("131-accessibilita-crema")
    }
}
