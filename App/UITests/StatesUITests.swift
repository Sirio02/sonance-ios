import XCTest

/// Screenshots of the main visual states (SPEC 16 "visual review loop", slice 3.4), exported by CI with the
/// smoke test (`ci.yml`, job `ui-smoke`, manual dispatch). They are inspected before a build goes to the phone.
/// States are set with launch arguments that land in `UserDefaults` (argument domain, this run only): the demo library and
/// the other demos, the Dynamic Type size. No personal data.
@MainActor
final class StatesUITests: XCTestCase {
    /// One size of the accessibility range, for the screens where large text changes the layout most.
    private static let largeText: String = "UICTContentSizeCategoryAccessibilityXL"

    /// `splash: true` launches as a cold start with the splash (no `skipSplash`) and returns at once, without waiting
    /// for the tab bar; every other state skips the splash.
    private func launch(_ defaults: [String: String] = [:], contentSize: String? = nil,
                        splash: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        // The splash is skipped, or held on its last frame (XCUITest waits for an idle app, longer than it lasts).
        app.launchArguments += splash ? ["-holdSplash", "YES"] : ["-skipSplash", "YES"]
        // "Analogico" off unless the test asks for it: `testSoundAnalog` leaves it on in the Simulator's preferences, and the
        // tests that follow would play through it.
        let all: [String: String] = ["sound.analog": "NO"].merging(defaults) { (_: String, asked: String) -> String in asked }
        for (key, value) in all.sorted(by: { $0.key < $1.key }) {
            app.launchArguments += ["-\(key)", value]
        }
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        if splash { return app }
        let launched: Bool = app.buttons["tab.home"].waitForExistence(timeout: 15)
        if !launched {
            // Readable from Windows (the failure text is only in the xcresult): what the screen showed instead.
            keep("launch-failed", app)
        }
        XCTAssertTrue(launched, "the app did not launch")
        return app
    }

    private func settle(seconds: Double = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func showListens(_ app: XCUIApplication) {
        let tab = app.buttons["tab.listens"]
        tab.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 15), .completed, "Ascolti not selected")
    }

    /// Ascolti, then one of the pages it opens.
    private func openFromListens(_ app: XCUIApplication, _ identifier: String, title: String) {
        showListens(app)
        reach(app, identifier)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(title) did not open")
        settle(seconds: 0.8)
    }

    /// Hittable, and not under the floating tab bar (its top is 96 pt from the bottom): a page scrolls under it, and a tap
    /// there would reach a tab.
    private func reachable(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        element.exists && element.isHittable && element.frame.midY < app.frame.maxY - 110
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
        // The mini-vinyl leaves the tree while the player is open; the player's disc is in it always, so it proves
        // nothing. A tap as the first track started was lost once (run 53139448982, shard pages): one more, with a note.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: mini)
        if XCTWaiter.wait(for: [gone], timeout: 6) != .completed, mini.exists {
            keepText("nota-mini-vinile", "the first tap on the mini-vinyl did not open the player")
            mini.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "the player did not open")
        }
        XCTAssertTrue(app.descendants(matching: .any)["playerDisc"].waitForExistence(timeout: 10),
                      "the player did not open")
    }

    private func keepText(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Something with this identifier can be touched now. A tab out of sight keeps its page in the tree, and `exists`
    /// answers for that copy too (run 53139448982: a row deleted in Libreria and an error closed on Home were still
    /// found there 20 s later).
    private func isOnScreen(_ app: XCUIApplication, _ identifier: String) -> Bool {
        return app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
            .contains { (element: XCUIElement) -> Bool in element.exists && element.isHittable }
    }

    private func waitUntilOffScreen(_ app: XCUIApplication, _ identifiers: [String], timeout: TimeInterval = 20) {
        let deadline = Date().addingTimeInterval(timeout)
        var left: [String] = identifiers
        while true {
            left = identifiers.filter { (identifier: String) -> Bool in isOnScreen(app, identifier) }
            if left.isEmpty || Date() >= deadline { break }
            settle(seconds: 0.5)
        }
        XCTAssertTrue(left.isEmpty, "still on screen: \(left)")
    }

    /// Import (slice 4.2): the progress card, the finished summary and the Inbox list, from a fixed demo snapshot
    /// (`import.demo`, ImportSectionModel); no real import runs.
    func testImport() {
        let progress = launch(["import.demo": "progress"])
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

        let large = launch(["import.demo": "progress"], contentSize: Self.largeText)
        XCTAssertTrue(large.descendants(matching: .any)["import.progress"].waitForExistence(timeout: 10))
        keep("53-importa-avanzamento-testo-grande", large)
        large.terminate()

        let failed = launch(["import.demo": "failed"])
        XCTAssertTrue(failed.descendants(matching: .any)["import.failed"].waitForExistence(timeout: 10),
                      "missing failed card")
        keep("54-importa-interrotta", failed)
    }

    /// Review (slice 4.3c): the "Da rivedere" list and detail from invented demo data (`review.demo`,
    /// ReviewModel).
    func testReview() {
        let app = launch(["review.demo": "1"])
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
    }

    /// "Aggiungi da link" (slice 10.6) from Home's "Importa" menu, over the invented mailbox (`mailbox.demo`, MailboxDemo).
    private func openMailbox(_ demo: String, page: String = "mailbox.view", contentSize: String? = nil) -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "tracks", "mailbox.demo": demo], contentSize: contentSize)
        let menu = app.descendants(matching: .any)["import.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "missing the Importa menu")
        menu.tap()
        let entry = app.buttons["Aggiungi da link"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "missing the entry of the menu")
        entry.tap()
        XCTAssertTrue(element(app, page).waitForExistence(timeout: 10), "the page did not open")
        settle(seconds: 1.0)
        return app
    }

    private func typeLink(_ app: XCUIApplication, token: String, chat: String) {
        let secret = app.secureTextFields["mailbox.token"]
        XCTAssertTrue(secret.waitForExistence(timeout: 10), "missing the token field")
        secret.tap()
        secret.typeText(token)
        let number = app.textFields["mailbox.chat"]
        number.tap()
        number.typeText(chat)
        tapLink(app)
    }

    private func tapLink(_ app: XCUIApplication) {
        let link = app.buttons["mailbox.link"]
        // Under the keyboard on a small screen: a scroll closes it.
        if !link.isHittable { app.swipeUp(velocity: .slow) }
        link.tap()
    }

    private func says(_ app: XCUIApplication, _ words: String) -> Bool {
        let text = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        return text.waitForExistence(timeout: 10)
    }

    /// Not linked: the form, a token and a chat that are refused, then the link that works.
    func testMailboxLink() {
        let refused = openMailbox("unlinked", page: "mailbox.link.view")
        keep("310-link-non-collegato", refused)
        typeLink(refused, token: "0:invented-for-the-tests", chat: "42")
        XCTAssertTrue(says(refused, "questo token"), "nothing says the token is wrong")
        settle(seconds: 0.8)
        keep("311-link-token-sbagliato", refused)
        refused.terminate()

        let app = openMailbox("unlinked", page: "mailbox.link.view")
        typeLink(app, token: "100:invented-for-the-tests", chat: "2")
        XCTAssertTrue(says(app, "questa chat"), "nothing says the chat is wrong")
        settle(seconds: 0.8)
        keep("312-link-chat-sbagliata", app)
        // "2" becomes "24", which the demo accepts.
        let number = app.textFields["mailbox.chat"]
        number.tap()
        number.typeText("4")
        tapLink(app)
        XCTAssertTrue(app.textFields["mailbox.address"].waitForExistence(timeout: 10), "the bot was not linked")
        settle(seconds: 0.8)
        keep("313-link-collegato-vuoto", app)
    }

    /// Every state of a request; the box is full, so one more is refused; one is taken away.
    func testMailboxStates() {
        let app = openMailbox("states")
        XCTAssertTrue(element(app, "mailbox.request.demo08").waitForExistence(timeout: 10), "missing the requests")
        settle(seconds: 2.5)
        keep("314-link-stati", app)
        let field = app.textFields["mailbox.address"]
        field.tap()
        field.typeText("https://example.org/brano/9\n")
        XCTAssertTrue(says(app, "altre richieste"), "nothing says the box is full")
        settle(seconds: 0.8)
        keep("315-link-troppe-richieste", app)
        let remove = app.buttons["mailbox.remove.demo08"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the request cannot be taken away")
        remove.tap()
        waitUntilGone(remove)
        XCTAssertTrue(app.buttons["mailbox.remove.demo07"].exists)
        app.swipeUp()
        app.swipeUp()
        settle(seconds: 0.8)
        keep("316-link-stati-fondo", app)
    }

    /// The other failures and an import that is paused.
    func testMailboxTroubles() {
        let app = openMailbox("troubles")
        XCTAssertTrue(element(app, "mailbox.request.demo19").waitForExistence(timeout: 10), "missing the requests")
        settle()
        keep("317-link-problemi", app)
        app.swipeUp(velocity: .slow)
        settle(seconds: 0.8)
        keep("318-link-problemi-meta", app)
        for _ in 0..<3 { app.swipeUp() }
        settle(seconds: 0.8)
        keep("319-link-problemi-fondo", app)
    }

    /// An address that is no address, one that is delivered, then the link is taken away.
    func testMailboxDelivery() {
        let app = openMailbox("empty")
        let field = app.textFields["mailbox.address"]
        field.tap()
        field.typeText("una serata sul molo\n")
        XCTAssertTrue(says(app, "non è un indirizzo"), "nothing says it is no address")
        settle(seconds: 0.8)
        keep("320-link-indirizzo-non-valido", app)
        app.terminate()

        let fresh = openMailbox("empty")
        let address = fresh.textFields["mailbox.address"]
        address.tap()
        address.typeText("https://example.org/brano/1\n")
        XCTAssertTrue(element(fresh, "mailbox.arrival").waitForExistence(timeout: 60), "nothing arrived")
        settle(seconds: 0.8)
        keep("321-link-arrivato", fresh)
        fresh.buttons["mailbox.unlink"].tap()
        let alert = fresh.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no question before unlinking")
        settle(seconds: 0.5)
        keep("322-link-scollega", fresh)
        alert.buttons["Scollega"].tap()
        XCTAssertTrue(fresh.secureTextFields["mailbox.token"].waitForExistence(timeout: 10), "still linked")
    }

    /// Both faces with the largest text of the ordinary range.
    func testMailboxLargeText() {
        let size: String = "UICTContentSizeCategoryXL"
        let form = openMailbox("unlinked", page: "mailbox.link.view", contentSize: size)
        keep("323-link-non-collegato-testo-xl", form)
        form.terminate()
        let list = openMailbox("states", contentSize: size)
        settle(seconds: 2.5)
        keep("324-link-stati-testo-xl", list)
    }

    // MARK: Slice 10.6b: "Taglia"

    /// The page from the long press on the first row of Libreria, over an invented shape (`trim.demo`, TrimDemo). Returns the
    /// row's identifier too.
    private func openTrim(
        _ demo: String, contentSize: String? = nil, menuShot: String? = nil
    ) -> (app: XCUIApplication, row: String)? {
        let app = launch(["library.demo": "1", "library.section": "tracks", "trim.demo": demo], contentSize: contentSize)
        XCTAssertTrue(app.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10))
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else {
            XCTFail("no track row can be tapped")
            return nil
        }
        let identifier = row.identifier
        row.press(forDuration: Self.menuPress)
        let entry = app.buttons["track.menu.trim"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "the row's menu has no Taglia")
        settle(seconds: 0.8)
        if let menuShot { keep(menuShot, app) }
        entry.tap()
        XCTAssertTrue(app.buttons["trim.save"].waitForExistence(timeout: 10), "the page did not open")
        settle(seconds: 1.0)
        return (app, identifier)
    }

    private func handleValue(_ app: XCUIApplication, _ side: String) -> String {
        element(app, "trim.handle.\(side)").value as? String ?? ""
    }

    /// The silence is offered, taken away, stored; the list shows the new length.
    func testTrimSilence() {
        guard let (app, identifier) = openTrim("silence", menuShot: "330-menu-taglia") else { return }
        let save = app.buttons["trim.save"]
        XCTAssertFalse(save.isEnabled, "nothing changed yet")
        let silence = app.buttons["trim.silence"]
        XCTAssertTrue(silence.waitForExistence(timeout: 10), "the silence is not offered")
        keep("331-taglia-silenzio", app)
        silence.tap()
        XCTAssertTrue(app.buttons["trim.restore"].waitForExistence(timeout: 5), "no way back")
        settle(seconds: 0.8)
        keep("332-taglia-senza-silenzio", app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitUntilGone(save)
        // Home's list has the same row, out of sight.
        func shownRow() -> XCUIElement? {
            app.buttons.matching(identifier: identifier).allElementsBoundByIndex.first(where: { $0.isHittable })
        }
        guard let row = shownRow() else { return XCTFail("the row is gone") }
        keep("333-lista-dopo-il-taglio", app)

        // Again: the page starts from the cut, and the list has the whole length back afterwards.
        let short = row.label
        row.press(forDuration: Self.menuPress)
        let entry = app.buttons["track.menu.trim"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        settle(seconds: 0.8)
        entry.tap()
        let restore = app.buttons["trim.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "the cut was not kept")
        settle(seconds: 0.8)
        restore.tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitUntilGone(save)
        XCTAssertNotEqual(shownRow()?.label ?? short, short, "the length did not change")
    }

    /// The two strips under the finger: the handle, the wave; a finger that goes down neither scrolls nor closes the page.
    func testTrimByHand() {
        guard let (app, _) = openTrim("whole") else { return }
        keep("334-taglia-brano-intero", app)
        let start = app.buttons["trim.side.start"]
        let end = app.buttons["trim.side.end"]
        XCTAssertTrue(start.isSelected)
        XCTAssertFalse(app.buttons["trim.silence"].exists)
        XCTAssertFalse(app.buttons["trim.restore"].exists)

        let strip = start.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 170, dy: 74))
        strip.press(forDuration: 0.1, thenDragTo: strip.withOffset(CGVector(dx: 0, dy: 260)))
        settle(seconds: 0.8)
        XCTAssertTrue(start.isHittable, "a drag on the strip closed the page")

        let whole = handleValue(app, "end")
        let knob = element(app, "trim.handle.end").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
        knob.press(forDuration: 0.1, thenDragTo: knob.withOffset(CGVector(dx: -60, dy: 0)))
        settle(seconds: 0.5)
        XCTAssertTrue(end.isSelected, "the handle did not choose its side")
        let coarse = handleValue(app, "end")
        XCTAssertNotEqual(coarse, whole, "the handle did not move")
        strip.press(forDuration: 0.1, thenDragTo: strip.withOffset(CGVector(dx: 50, dy: 0)))
        settle(seconds: 0.5)
        XCTAssertNotEqual(handleValue(app, "end"), coarse, "the wave did not move")
        keep("335-taglia-a-mano", app)
        XCTAssertTrue(app.buttons["trim.save"].isEnabled)
        app.buttons["trim.cancel"].tap()
        waitUntilGone(end)
    }

    /// A track already cut, and the trial of its end.
    func testTrimListening() {
        guard let (app, _) = openTrim("playing") else { return }
        XCTAssertFalse(app.buttons["trim.save"].isEnabled, "the cut is the stored one")
        XCTAssertTrue(app.buttons["trim.restore"].exists)
        keep("336-taglia-gia-tagliato", app)
        app.buttons["trim.side.end"].tap()
        let listen = app.buttons["trim.listen"]
        XCTAssertTrue(listen.label.contains("la fine"), listen.label)
        listen.tap()
        settle(seconds: 3.5)
        XCTAssertTrue(listen.label.contains("Ferma"), listen.label)
        keep("337-taglia-in-ascolto", app)
        listen.tap()
        settle(seconds: 0.5)
        XCTAssertTrue(listen.label.contains("la fine"), listen.label)
    }

    func testTrimLargeText() {
        guard let (app, _) = openTrim("cut", contentSize: "UICTContentSizeCategoryXL") else { return }
        keep("338-taglia-testo-xl", app)
        app.terminate()
        guard let (largest, _) = openTrim("silence", contentSize: Self.largeText) else { return }
        keep("339-taglia-testo-massimo", largest)
        // From the length of the track: a swipe in the middle lands on a strip, which keeps the finger.
        largest.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.41))
            .press(forDuration: 0.05, thenDragTo: largest.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)))
        settle(seconds: 0.8)
        XCTAssertTrue(largest.buttons["trim.listen"].isHittable, "the page did not scroll")
        keep("340-taglia-testo-massimo-fondo", largest)
    }

    /// Library browsing (slice 4.4) from the invented demo library (`library.demo`, LibraryDemo; no store, no
    /// covers: the blank vinyl shows). Home, the album grid, an album page, artists, search and the empty library.
    func testLibrary() {
        let home = launch(["library.demo": "1", "library.section": "tracks"])
        XCTAssertTrue(home.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10),
                      "missing the shuffle button")
        XCTAssertTrue(home.descendants(matching: .any)["home.recent"].waitForExistence(timeout: 10),
                      "missing the recent strip")
        settle(seconds: 0.5)
        keep("58-home-libreria", home)
        XCTAssertTrue(home.descendants(matching: .any)["Sonance"].firstMatch.exists, "missing the name of the app in the bar")
        // Nothing stays behind: "Appena aggiunti" goes with the page, and the index comes in with the letters.
        home.swipeUp(velocity: .slow)
        settle(seconds: 0.8)
        keep("282-home-scorsa", home)
        home.swipeUp()
        settle(seconds: 0.8)
        keep("283-home-lettere", home)
        home.terminate()

        let albums = launch(["library.demo": "1", "library.section": "albums"])
        albums.buttons["tab.library"].tap()
        XCTAssertTrue(albums.descendants(matching: .any)["library.albums"].waitForExistence(timeout: 10),
                      "missing the album grid")
        settle(seconds: 0.5)
        keep("59-libreria-album", albums)
        let tile = albums.descendants(matching: .any)["library.album.2"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "missing the demo album")
        tile.tap()
        XCTAssertTrue(albums.descendants(matching: .any)["album.detail"].waitForExistence(timeout: 10),
                      "the album page did not open")
        settle(seconds: 0.5)
        keep("60-album-dettaglio", albums)
        // A track of the album that is not in the library: a tap explains, nothing plays (SPEC 19 #7).
        let missing = albums.buttons["album.missing.1.3"]
        // One swipe always, so the picture shows the whole row.
        albums.swipeUp(velocity: .slow)
        for _ in 0..<3 where !reachable(missing, albums) { albums.swipeUp(velocity: .slow) }
        XCTAssertTrue(missing.exists, "the missing track is not listed")
        settle(seconds: 0.5)
        keep("139-album-brani-mancanti", albums)
        missing.tap()
        let alert = albums.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no explanation for the missing track")
        settle(seconds: 0.5)
        keep("140-brano-mancante", albums)
        alert.buttons.firstMatch.tap()
        waitUntilGone(alert)
        albums.terminate()

        let artists = launch(["library.demo": "1", "library.section": "artists"])
        artists.buttons["tab.library"].tap()
        XCTAssertTrue(artists.descendants(matching: .any)["library.artists"].waitForExistence(timeout: 10),
                      "missing the artist list")
        settle(seconds: 0.5)
        keep("61-libreria-artisti", artists)
        // Artist 2 has a photo with its credits, artist 1 the monogram (ADR 0045).
        for (id, name) in [(2, "141-artista-foto"), (1, "142-artista-monogramma")] {
            let row = artists.descendants(matching: .any)["library.artist.\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 10), "missing the demo artist \(id)")
            row.tap()
            XCTAssertTrue(artists.descendants(matching: .any)["artist.header"].waitForExistence(timeout: 10),
                          "the artist page did not open")
            settle(seconds: 1.0)
            XCTAssertEqual(artists.descendants(matching: .any)["artist.photo.credit"].exists, id == 2)
            keep(name, artists)
            artists.navigationBars.buttons.firstMatch.tap()
        }
        artists.terminate()

        let search = launch(["library.demo": "1", "library.section": "tracks"])
        let field = search.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "missing the search field")
        field.tap()
        // iOS 26: tapping the toolbar field presents the active search field, a second element; type into
        // whichever field holds the keyboard focus.
        let focused = search.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 10), "the search field did not take the focus")
        focused.typeText("aurora")
        XCTAssertTrue(search.descendants(matching: .any)["search.results"].waitForExistence(timeout: 10),
                      "missing the search results")
        settle(seconds: 0.8)
        keep("62-ricerca", search)
        search.terminate()

        let empty = launch(["library.demo": "empty", "library.section": "tracks"])
        empty.buttons["tab.library"].tap()
        XCTAssertTrue(empty.descendants(matching: .any)["library.empty"].waitForExistence(timeout: 10),
                      "missing the empty-library state")
        settle(seconds: 0.5)
        keep("63-libreria-vuota", empty)
    }

    /// Backup (slice 4.5): the screen idle, opened from Ascolti → Archivio.
    func testBackup() {
        let backup = launch()
        openFromListens(backup, "listens.archive", title: "Archivio")
        let link = backup.descendants(matching: .any)["backup.link"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "missing the Backup row")
        link.tap()
        XCTAssertTrue(backup.descendants(matching: .any)["backup.view"].waitForExistence(timeout: 10),
                      "the Backup screen did not open")
        settle(seconds: 0.5)
        keep("64-backup", backup)
    }

    /// Recognition status card on Home (slice 4.5b) from the invented demo values (`recognition.demo`), over the
    /// invented demo library: running, then paused (with "Riprova ora"), then waiting for a retry time (4.5c).
    func testRecognitionStatus() {
        let running = launch(["library.demo": "1", "library.section": "tracks", "recognition.demo": "running"])
        XCTAssertTrue(running.descendants(matching: .any)["recognition.card"].waitForExistence(timeout: 10),
                      "missing the recognition card")
        settle(seconds: 0.5)
        keep("66-riconoscimento-in-corso", running)
        running.terminate()

        let paused = launch(["library.demo": "1", "library.section": "tracks", "recognition.demo": "paused"])
        XCTAssertTrue(paused.buttons["recognition.retry"].waitForExistence(timeout: 10),
                      "missing the retry button")
        settle(seconds: 0.5)
        keep("67-riconoscimento-in-pausa", paused)
        paused.terminate()

        // Slice 4.5c: only deferred tracks left, the worker wakes up by itself.
        let waiting = launch(["library.demo": "1", "library.section": "tracks", "recognition.demo": "waiting"])
        XCTAssertTrue(waiting.descendants(matching: .any)["recognition.card"].waitForExistence(timeout: 10),
                      "missing the recognition card")
        settle(seconds: 0.5)
        keep("68-riconoscimento-in-attesa", waiting)
    }

    /// The product player (slice 5.0) with a queue from the demo library (every demo track plays the synthetic tone):
    /// playing, the queue sheet and a large text size. Without a queue: screenshot 03 of the smoke test.
    func testPlayerQueue() {
        let cases: [(String, String?)] = [("70-player-coda", nil), ("72-player-testo-grande", Self.largeText)]
        for (name, contentSize) in cases {
            let app = launch(["library.demo": "1", "library.section": "tracks"], contentSize: contentSize)
            let shuffle = app.descendants(matching: .any)["home.shuffle"]
            XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
            shuffle.tap()
            openPlayer(app)
            XCTAssertTrue(app.descendants(matching: .any)["player.title"].waitForExistence(timeout: 10),
                          "the player shows no track")
            settle()
            keep(name, app)
            if name == "70-player-coda" {
                app.descendants(matching: .any)["player.queue"].tap()
                XCTAssertTrue(app.descendants(matching: .any)["queue.current"].waitForExistence(timeout: 10),
                              "the queue sheet did not open")
                settle(seconds: 0.8)
                keep("71-coda", app)
            }
            app.terminate()
        }
    }

    /// The track being played is marked in the lists, and VoiceOver says it.
    func testPlayingMark() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else { return XCTFail("no track row can be tapped") }
        row.tap()
        let marked = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'library.track.' AND value CONTAINS 'In riproduzione'"))
        XCTAssertTrue(marked.firstMatch.waitForExistence(timeout: 10), "no row says it is being played")
        settle(seconds: 0.5)
        keep("151-brano-in-riproduzione", app)
    }

    /// The photo menu of an artist's page and the framing (the demo skips the system's picker).
    func testArtistPhotoChoice() {
        let app = launch(["library.demo": "1", "library.section": "artists"])
        app.buttons["tab.library"].tap()
        let row = app.descendants(matching: .any)["library.artist.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing the demo artist")
        row.tap()
        let menu = app.buttons["artist.photo.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "missing the photo menu")
        settle(seconds: 0.8)
        menu.tap()
        let choose = app.buttons["Scegli dalle foto"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5), "the photo menu did not open")
        XCTAssertTrue(app.buttons["Togli la foto"].exists)
        settle(seconds: 0.5)
        keep("152-artista-menu-foto", app)
        choose.tap()
        let use = app.buttons["artist.photo.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 10), "the framing did not open")
        app.descendants(matching: .any)["artist.photo.crop"].firstMatch.pinch(withScale: 1.6, velocity: 1)
        settle(seconds: 0.5)
        keep("153-artista-inquadratura", app)
        use.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "the framing did not close")
    }

    /// Plays demo album `id` from its page (Libreria → Album → Riproduci), then opens the player.
    private func playAlbum(_ app: XCUIApplication, id: Int) {
        app.buttons["tab.library"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.albums"].waitForExistence(timeout: 10),
                      "missing the album grid")
        let tile = app.descendants(matching: .any)["library.album.\(id)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "missing the demo album \(id)")
        tile.tap()
        let play = app.buttons["album.play"]
        // With the largest text the album's header fills the screen, and the list builds the button only when reached.
        XCTAssertTrue(app.descendants(matching: .any)["album.header"].waitForExistence(timeout: 10),
                      "the album page did not open")
        var swipes = 0
        while !(play.waitForExistence(timeout: 2) && reachable(play, app)) && swipes < 12 {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(play.exists, "missing the album play button")
        play.tap()
        openPlayer(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.title"].waitForExistence(timeout: 10),
                      "the player shows no track")
        settle(seconds: 1.0)
    }

    /// The disc by cover (slice 5.1): a vivid cover (coloured pressing), a white one (too
    /// little colour: classic black vinyl, the cover on the label), no cover (classic black, brand mark), an empty queue.
    func testDiscFromCover() {
        let cases: [(String, Int)] = [
            ("74-disco-copertina-vivace", 1),
            ("75-disco-copertina-bianca-nero", 4),
            ("76-disco-senza-copertina", 6),
        ]
        for (name, album) in cases {
            let app = launch(["library.demo": "1", "library.section": "albums"])
            playAlbum(app, id: album)
            keep(name, app)
            app.terminate()
        }
        let empty = launch(["library.demo": "empty"])
        openPlayer(empty)
        settle(seconds: 1.0)
        // Stopped at angle zero: the brand label with its motto, upright.
        keep("77-disco-etichetta-sonance", empty)
    }

    /// The lyrics (slice 6.4) by demo album: 1 timed, 2 untimed, 3 instrumental, 4 none. The tone lasts 8 s, so the
    /// music is paused before the pictures.
    func testLyrics() {
        let cases: [(String, Int, String?)] = [
            ("143-testo-karaoke", 1, nil),
            ("146-testo-semplice", 2, nil),
            ("147-testo-strumentale", 3, nil),
            ("148-testo-assente", 4, nil),
            ("149-testo-grande", 1, Self.largeText),
        ]
        for (name, album, contentSize) in cases {
            // The full screen hides its controls after 4 s: on a slow Simulator the tap on "Esci" came after 14 s and
            // only brought them back (run 51825324185).
            let app = launch(["library.demo": "1", "library.section": "albums",
                              "lyrics.demoControlsSeconds": "120"], contentSize: contentSize)
            playAlbum(app, id: album)
            app.buttons["player.playPause"].tap()
            app.buttons["player.lyrics"].tap()
            XCTAssertTrue(app.buttons["lyrics.menu"].waitForExistence(timeout: 10), "the lyrics did not open")
            settle(seconds: 1.0)
            keep(name, app)
            if name == "143-testo-karaoke" {
                let line = app.buttons["lyrics.line.1"]
                XCTAssertTrue(line.waitForExistence(timeout: 5), "missing the second line")
                app.buttons["lyrics.immersive"].tap()
                XCTAssertTrue(app.buttons["lyrics.exit"].waitForExistence(timeout: 5), "no full screen")
                settle(seconds: 0.8)
                keep("144-testo-schermo-intero", app)
                app.buttons["lyrics.exit"].tap()
                settle(seconds: 0.8)
                app.buttons["player.lyrics"].tap()
                settle(seconds: 0.8)
                XCTAssertFalse(app.buttons["lyrics.menu"].exists, "the lyrics did not close")
                keep("145-testo-chiuso", app)
            }
            app.terminate()
        }
    }

    /// The splash at a cold launch, on its last frame (held), then dismissed by a tap.
    func testSplash() {
        let app = launch(splash: true)
        let splash = app.descendants(matching: .any)["splash"]
        XCTAssertTrue(splash.waitForExistence(timeout: 15), "splash shown at a cold launch")
        settle(seconds: 4.0)  // the whole line takes 2.4 s: the finished picture
        keep("80-splash-italiano", app)
        splash.tap()
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 5), "a tap dismisses the splash")
    }

    // MARK: Slice 9.3: the signing warning

    func testSigningNotice() {
        let app = launch(["library.demo": "1", "signing.demo": "5"])
        let notice = app.descendants(matching: .any)["signing.notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "no signing warning")
        settle(seconds: 1.0)
        keep("257-firma-in-scadenza", app)
        let close = app.buttons["signing.notice.close"]
        var swipes = 0
        while !close.isHittable && swipes < 3 {
            app.swipeUp()
            swipes += 1
        }
        close.tap()
        waitUntilGone(close)
    }

    // MARK: Slice 5.2, 10.2: the content and the bar with the mini-vinyl in its well

    /// Scrolls the Home track list to its end (the demo library is short: a few fast swipes).
    private func scrollToEnd(_ app: XCUIApplication) {
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        settle(seconds: 1.0)
    }

    /// Demo Home scrolled to the last row: the row must be fully visible above the bar, and the A-Z index must
    /// stop short of it.
    func testMiniClearanceBottom() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        XCTAssertTrue(app.descendants(matching: .any)["library.tracks"].waitForExistence(timeout: 10),
                      "missing the track list")
        scrollToEnd(app)
        keep("90-mini-basso-destra-fine-lista", app)
    }

    /// Search with the keyboard up (it covers the bar and the disc, and the field sits right above it), then the results with
    /// the keyboard dismissed: the last result clear of the bar.
    func testMiniSearch() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "missing the search field")
        field.tap()
        let focused = app.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 10), "the search field did not take the focus")
        focused.typeText("a")
        XCTAssertTrue(app.descendants(matching: .any)["search.results"].waitForExistence(timeout: 10),
                      "missing the search results")
        settle(seconds: 0.8)
        keep("101-mini-ricerca-tastiera", app)
        app.swipeUp(velocity: .fast)  // `scrollDismissesKeyboard(.immediately)`: the keyboard goes
        settle(seconds: 1.0)
        keep("102-mini-ricerca-risultati", app)
    }

    /// The quick actions (slice 5.3a: five): a press released without moving keeps them open.
    func testQuickActions() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        shuffle.tap()
        settle(seconds: 1.0)
        let mini = app.descendants(matching: .any)["miniVinyl"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "missing mini-vinyl")
        mini.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["miniVinyl.quick.like"].waitForExistence(timeout: 5), "the quick actions did not open")
        settle(seconds: 0.6)
        keep("110-azioni-rapide-angolo-basso", app)
    }

    /// "Mi piace" and the sleep timer (slice 5.3a): the sheet, the heart and the moon switched on in the player, the
    /// sheet with the time left, then a liked row.
    func testLikeAndSleepTimer() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.sleep"].tap()
        let fifteen = app.buttons["sleep.minutes.15"]
        XCTAssertTrue(fifteen.waitForExistence(timeout: 10), "the sleep timer sheet did not open")
        settle(seconds: 0.8)
        keep("113-timer-di-spegnimento", app)
        fifteen.tap()
        settle(seconds: 1.0)
        // Just before its screenshot: the demo tracks last a few seconds.
        let like = app.buttons["player.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 10), "missing the heart")
        like.tap()
        settle(seconds: 1.0)  // the ring is gone
        keep("114-player-mi-piace-e-timer", app)
        app.buttons["player.sleep"].tap()
        XCTAssertTrue(app.buttons["sleep.cancel"].waitForExistence(timeout: 10), "the timer is not running")
        settle(seconds: 0.8)
        keep("115-timer-attivo", app)
        app.buttons["sleep.cancel"].tap()
        // A touch during the sheet's dismissal is swallowed: wait until it is gone, then "Riduci" must work at once.
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.buttons["sleep.cancel"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "the sheet did not close")
        settle(seconds: 1.0)
        app.buttons["player.reduce"].tap()
        // The mini-vinyl is in the tree only while the player is closed.
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: app.buttons["miniVinyl"])
        let reduced = XCTWaiter.wait(for: [shown], timeout: 10)
        // Clear of the bar and the mini-vinyl: which row it is depends on how long the steps above took.
        let liked = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'album.track.' AND value CONTAINS 'Mi piace'")).firstMatch
        if reduced == .completed {
            for _ in 0..<8 where !reachable(liked, app) { app.swipeUp(velocity: .slow) }
        }
        settle(seconds: 0.8)
        keep("116-riga-che-piace", app)
        XCTAssertEqual(reduced, .completed, "the player did not reduce after the sheet")
        XCTAssertTrue(liked.exists, "no row of the album says it is liked")
    }

    /// The player's title row (slice 10.5, no menu): "Aggiungi a playlist", then Libreria on the track's album from the title
    /// and on its artist from the artist. A swipe that starts on the title still changes track.
    func testPlayerTitleLinks() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds: the track must not change
        XCTAssertTrue(app.descendants(matching: .any)["player.airplay"].firstMatch.exists, "missing the AirPlay button")
        XCTAssertFalse(app.descendants(matching: .any)["player.menu"].exists, "the player has no menu")
        settle(seconds: 0.8)
        keep("132-player-titolo", app)
        app.buttons["player.addToPlaylist"].tap()
        XCTAssertTrue(app.buttons["playlist.picker.2"].waitForExistence(timeout: 10), "the playlists did not open")
        settle(seconds: 0.8)
        keep("133-player-aggiungi-a-playlist", app)
        app.buttons["playlist.picker.2"].tap()
        // It closes by itself once the track is in. On a slow Simulator the pause above comes late, the next track is on the
        // disc and that one is in the playlist already: the sheet says so and stays, as it should.
        let already = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'playlist.picker.outcome' AND label CONTAINS 'già'")).firstMatch
        if already.waitForExistence(timeout: 2) { app.buttons["playlist.picker.cancel"].tap() }
        waitUntilGone(app.buttons["playlist.picker.2"])

        let title = app.buttons["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the title is not a link")
        title.tap()
        let album = app.descendants(matching: .any)["album.detail"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10), "the album page did not open")
        waitUntilPlayerClosed(app)
        settle()
        keep("134-vai-all-album", app)

        openPlayer(app)
        settle(seconds: 1.0)
        app.buttons["player.artist"].tap()
        let artist = app.descendants(matching: .any)["artist.detail"].firstMatch
        XCTAssertTrue(artist.waitForExistence(timeout: 10), "the artist page did not open")
        waitUntilPlayerClosed(app)
        XCTAssertFalse(album.exists, "the artist page replaces the album page")
        settle()
        keep("135-vai-all-artista", app)

        openPlayer(app)
        settle(seconds: 1.0)
        let before = title.label
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -150, dy: 0)))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, "the swipe did not change track")
        XCTAssertTrue(app.buttons["player.reduce"].isHittable, "the swipe opened the album")
    }

    /// "Modifica dati" (slice 6.6): from a long press on a row, with a second artist added.
    func testTrackEdit() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else { return XCTFail("no track row can be tapped") }
        row.press(forDuration: Self.menuPress)
        XCTAssertTrue(app.buttons["track.menu.edit"].waitForExistence(timeout: 5), "the row's menu did not open")
        settle(seconds: 0.8)
        keep("154-menu-brano", app)
        app.buttons["track.menu.edit"].tap()
        let save = app.buttons["track.edit.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the form did not open")
        XCTAssertTrue(app.textFields["track.edit.title"].waitForExistence(timeout: 10), "the form is empty")
        XCTAssertFalse(save.isEnabled, "nothing changed yet")
        app.buttons["track.edit.addArtist"].tap()
        let second = app.textFields["track.edit.artist.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5), "no second artist")
        second.tap()
        second.typeText("Orsa")
        settle(seconds: 0.8)
        keep("155-modifica-dati", app)
        XCTAssertTrue(save.isEnabled, "an artist was added")
        save.tap()
        waitUntilGone(save)
    }

    // MARK: Slice 10.6d: roles, version and a new lookup (ADR 0066)

    private func openEditor(contentSize: String? = nil) -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "tracks"], contentSize: contentSize)
        XCTAssertTrue(app.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10), "Home did not open")
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else {
            XCTFail("no track row can be tapped")
            return app
        }
        row.press(forDuration: Self.menuPress)
        XCTAssertTrue(app.buttons["track.menu.edit"].waitForExistence(timeout: 5), "the row's menu did not open")
        app.buttons["track.menu.edit"].tap()
        XCTAssertTrue(app.textFields["track.edit.title"].waitForExistence(timeout: 10), "the form is empty")
        return app
    }

    /// A version in one tap, a role from its menu, then a proposal that fills the form.
    func testTrackCreditsAndLookup() {
        let app = openEditor()
        app.buttons["track.edit.version.remix"].tap()
        XCTAssertEqual(app.textFields["track.edit.version"].value as? String, "Remix")
        app.buttons["track.edit.addArtist"].tap()
        let second = app.textFields["track.edit.artist.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5), "no second artist")
        second.tap()
        second.typeText("Orsa")
        let role = app.buttons["track.edit.role.1"]
        XCTAssertTrue(role.waitForExistence(timeout: 5), "no role to choose")
        role.tap()
        let producer = app.buttons["prod."].firstMatch
        XCTAssertTrue(producer.waitForExistence(timeout: 5), "the roles did not open")
        settle(seconds: 0.8)
        keep("350-modifica-ruoli", app)
        producer.tap()
        settle(seconds: 0.8)
        keep("351-modifica-versione-e-ruolo", app)
        reach(app, "track.edit.lookup")
        let proposal = element(app, "track.edit.proposal.0")
        XCTAssertTrue(proposal.waitForExistence(timeout: 10), "no proposal")
        settle(seconds: 1.0)
        keep("352-cerca-di-nuovo", app)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Usa questa")).firstMatch.tap()
        waitUntilGone(proposal)
        XCTAssertTrue(app.textFields["track.edit.title"].waitForExistence(timeout: 5), "the form did not come back to its top")
        settle(seconds: 1.0)
        keep("353-proposta-inserita", app)
        let save = app.buttons["track.edit.save"]
        XCTAssertTrue(save.isEnabled, "a proposal was taken")
        save.tap()
        waitUntilGone(save)
    }

    func testTrackEditLargeText() {
        let app = openEditor(contentSize: Self.largeText)
        settle(seconds: 0.8)
        keep("354-modifica-testo-grande", app)
    }

    /// Version and guest in the lists; the producer in the player only.
    func testVersionGuestAndProducerOnScreen() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        app.buttons["tab.library"].tap()
        let tile = element(app, "library.album.6")
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "missing the demo album")
        for _ in 0..<6 where !reachable(tile, app) { app.swipeUp(velocity: .slow) }
        tile.tap()
        let track = element(app, "album.track.52")
        XCTAssertTrue(track.waitForExistence(timeout: 10), "missing the track")
        for _ in 0..<6 where !reachable(track, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(track.label.contains("Remix"), "the version is not said")
        XCTAssertTrue(track.label.contains("feat. "), "the guest is not said")
        XCTAssertFalse(track.label.contains("prod."), "the producer is the player's only")
        settle(seconds: 0.8)
        keep("355-album-versione-e-ospite", app)
        track.tap()
        openPlayer(app)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds
        // On a slow Simulator the pause comes late, with the next track on the disc: back to this one.
        for _ in 0..<2 where !says(app, "prod. ") { app.buttons["player.previous"].tap() }
        XCTAssertTrue(says(app, "prod. "), "the player does not name the producer")
        settle(seconds: 1.0)
        keep("356-player-produttore", app)
        app.buttons["player.artist"].tap()
        XCTAssertTrue(app.buttons["Piccolo Faro"].waitForExistence(timeout: 5), "the producer has no way to their page")
        settle(seconds: 0.8)
        keep("357-player-scelta-artisti", app)
    }

    /// Slice 9.1: one track from its menu, two chosen in the list, then a whole album, whose page closes.
    func testDeleteTracks() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        XCTAssertTrue(app.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10))
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else { return XCTFail("no track row can be tapped") }
        let first = row.identifier
        row.press(forDuration: Self.menuPress)
        let item = app.buttons["track.menu.delete"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the row's menu did not open")
        settle(seconds: 0.8)
        keep("230-menu-elimina", app)
        item.tap()
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10), "nothing was asked")
        settle(seconds: 0.8)
        keep("231-elimina-brano", app)
        question.buttons["Annulla"].tap()
        waitUntilGone(question)
        XCTAssertTrue(app.buttons[first].exists, "deleted without a yes")

        app.buttons["library.select"].tap()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.select.' AND label CONTAINS ','"))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 5), "the list is not choosing")
        XCTAssertFalse(app.buttons["library.select.delete"].isEnabled)
        let shown = choices.allElementsBoundByIndex.filter { $0.isHittable }.prefix(2).map(\.identifier)
        XCTAssertEqual(shown.count, 2)
        for identifier in shown { app.buttons[identifier].tap() }
        settle(seconds: 0.8)
        keep("232-seleziona-brani", app)
        app.buttons["library.select.delete"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 10), "nothing was asked for two tracks")
        settle(seconds: 0.8)
        keep("233-elimina-due-brani", app)
        question.buttons["Elimina"].tap()
        waitUntilGone(question)
        XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 5), "still choosing")
        // The list is read again after the deletion: the rows go a moment later (run 53132507008). Then Home, which
        // was out of sight meanwhile: it must not show them either.
        let deleted: [String] = shown.map { (identifier: String) -> String in
            identifier.replacingOccurrences(of: "select", with: "track")
        }
        waitUntilOffScreen(app, deleted)
        keepText("albero-dopo-elimina", app.debugDescription)
        app.buttons["tab.home"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10))
        settle(seconds: 1.5)
        keep("235-home-dopo-elimina", app)
        waitUntilOffScreen(app, deleted, timeout: 5)
    }

    /// Its own launch: `-library.section` wins over a tap on the picker.
    func testDeleteAlbum() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        app.buttons["tab.library"].tap()
        let album = app.buttons["library.album.1"]
        XCTAssertTrue(album.waitForExistence(timeout: 10), "missing the album")
        settle(seconds: 0.8)
        album.tap()
        let menu = app.buttons["album.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "the album page did not open")
        settle(seconds: 1.0)
        menu.tap()
        let whole = app.buttons["album.menu.delete"]
        XCTAssertTrue(whole.waitForExistence(timeout: 5), "the album's menu did not open")
        whole.tap()
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10), "nothing was asked for the album")
        settle(seconds: 0.8)
        keep("234-elimina-album", app)
        question.buttons["Elimina"].tap()
        waitUntilGone(menu)
        XCTAssertFalse(album.exists, "the album is still there")
    }

    // MARK: Slices 7.1-7.2: the playlists

    /// Libreria → Playlist, with the demo's automatic lists and its two manual ones.
    private func launchPlaylists() -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "playlists"])
        app.buttons["tab.library"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.auto.recentlyPlayed"].firstMatch
            .waitForExistence(timeout: 10), "missing the automatic playlists")
        settle(seconds: 1.0)
        return app
    }

    /// The section, then an automatic page.
    func testAutomaticPlaylists() {
        let app = launchPlaylists()
        // All seven covers in one shot.
        for name: String in ["recentlyPlayed", "mostPlayed", "favorites", "thisYear", "favoriteArtists",
                             "recentlyAdded", "neverPlayed"] {
            XCTAssertTrue(app.descendants(matching: .any)["library.auto.\(name)"].firstMatch.exists,
                          "\(name): a list stays visible, also without tracks")
        }
        keep("157-playlist", app)
        app.descendants(matching: .any)["library.auto.mostPlayed"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playlist.header"].firstMatch.waitForExistence(timeout: 10),
                      "the automatic playlist did not open")
        settle(seconds: 1.0)
        XCTAssertFalse(app.buttons["playlist.menu"].exists, "an automatic playlist cannot be edited")
        keep("158-playlist-automatica", app)
    }

    /// A manual page: the menu, the edit mode, the deletion.
    func testManualPlaylist() {
        let app = launchPlaylists()
        app.swipeUp()
        settle(seconds: 1.0)
        let row = app.descendants(matching: .any)["library.playlist.1"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing the demo playlist")
        row.tap()
        let menu = app.buttons["playlist.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "the playlist did not open")
        settle(seconds: 1.0)
        keep("159-playlist-manuale", app)
        menu.tap()
        let edit = app.buttons["playlist.menu.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the playlist's menu did not open")
        edit.tap()
        let done = app.buttons["playlist.edit.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "no edit mode")
        done.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the edit mode did not end")
        settle(seconds: 0.8)
        menu.tap()
        let delete = app.buttons["playlist.menu.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the playlist's menu did not open again")
        delete.tap()
        settle(seconds: 1.0)
        let confirm = app.buttons["Elimina playlist"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "no confirmation")
        confirm.tap()
        // 10 s were not enough once on a very slow Simulator (run 53008467603).
        waitUntilGone(app.descendants(matching: .any)["playlist.header"].firstMatch, timeout: 45)
        waitUntilGone(row, timeout: 20)  // gone from the list too
    }

    /// From a long press on a track to one of the playlists.
    func testAddToPlaylist() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        app.buttons["tab.library"].tap()
        guard let row = firstTappableTrackRow(app) else { return XCTFail("no track row can be tapped") }
        row.press(forDuration: Self.menuPress)
        let item = app.buttons["track.menu.playlist"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the row's menu did not open")
        settle(seconds: 0.8)
        item.tap()
        let playlist = app.buttons["playlist.picker.2"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 10), "the sheet did not open")
        settle(seconds: 0.8)
        keep("160-aggiungi-a-playlist", app)
        playlist.tap()
        // The words stay for 1.5 s, then the sheet closes by itself, which it does only once the track was added. A slow
        // Simulator looks when they are gone already (run 51612264260: the recording shows them). A lost tap leaves it open.
        let outcome = app.descendants(matching: .any)["playlist.picker.outcome"].firstMatch
        if !outcome.waitForExistence(timeout: 5) {
            XCTAssertFalse(playlist.exists, "the track was not added")
        }
    }

    func testNewPlaylist() {
        let app = launchPlaylists()
        let new = app.buttons["playlist.new"]
        if !new.isHittable { app.swipeUp() }
        new.tap()
        let field = app.textFields["playlist.name.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the name sheet did not open")
        let save = app.buttons["playlist.name.save"]
        XCTAssertFalse(save.isEnabled, "a playlist needs a name")
        field.tap()
        field.typeText("Pioggia sui vetri")
        save.tap()
        waitUntilGone(save)
        app.swipeUp()
        let created = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'library.playlist.' AND label CONTAINS 'Pioggia'")).firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 10), "the new playlist is not in the list")
        settle(seconds: 1.0)
        keep("161-playlist-creata", app)
    }

    /// Home and Library list the same tracks and both stay alive: `firstMatch` is a row of the hidden tab, because the
    /// visible one comes last in the tree (`zIndex`).
    /// Long enough for the first menu after the boot of a loaded Simulator: with 1.2 s the finger was up before the menu
    /// came, and the row took it as a tap (runs 51843615520 and 51849245766).
    private static let menuPress: TimeInterval = 4

    private func firstTappableTrackRow(_ app: XCUIApplication) -> XCUIElement? {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.track.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "missing the track list")
        settle(seconds: 1.0)
        return rows.allElementsBoundByIndex.first(where: { $0.isHittable })
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 10) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, "still on screen")
        settle(seconds: 1.0)  // a touch during the dismissal is swallowed
    }

    /// The mini-vinyl is in the tree only while the player is closed. Not a tab's `isHittable`: the pages scroll under
    /// the floating bar, and with a row underneath a tab the hit test of XCUITest answers with the row (run 52813399873).
    private func waitUntilPlayerClosed(_ app: XCUIApplication) {
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: app.buttons["miniVinyl"])
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 10), .completed, "the player did not close")
        settle(seconds: 0.5)
    }

    // MARK: Slices 7.3-7.4: the statistics, the patina

    /// Ascolti → Mostra tutto, with the demo's invented history.
    private func launchStatistics() -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        openFromListens(app, "listens.statistics", title: "Statistiche")
        XCTAssertTrue(app.descendants(matching: .any)["statistics.totals"].firstMatch.waitForExistence(timeout: 10),
                      "the statistics did not open")
        settle(seconds: 1.0)
        return app
    }

    /// Seven days, then the year with its rankings, a whole ranking, and an artist's page from it.
    func testStatistics() {
        let app = launchStatistics()
        XCTAssertTrue(app.descendants(matching: .any)["statistics.chart"].firstMatch.exists, "missing the chart")
        keep("163-statistiche", app)
        app.buttons["Anno"].firstMatch.tap()
        settle(seconds: 1.0)
        let all = app.buttons["statistics.tracks.all"]
        for _ in 0..<12 where !reachable(all, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(all.exists, "the ranking has more than five tracks")
        settle(seconds: 0.5)
        keep("164-statistiche-classifiche", app)
        XCTAssertFalse(app.buttons["statistics.track.60"].exists, "only five before «Mostra tutto»")
        all.tap()
        settle(seconds: 0.5)
        keep("284-statistiche-mostra-tutto", app)
        let artist = app.descendants(matching: .any)["statistics.artist.2"].firstMatch
        for _ in 0..<12 where !reachable(artist, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(artist.exists, "missing the artists' ranking")
        artist.tap()
        XCTAssertTrue(app.descendants(matching: .any)["artist.header"].firstMatch.waitForExistence(timeout: 10),
                      "the artist page did not open")
    }

    /// The record of the year from its card, down to the names of its colours.
    func testYearRecord() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        openFromListens(app, "listens.year", title: "Disco dell'anno")
        XCTAssertTrue(element(app, "year.record").waitForExistence(timeout: 10), "missing the record of the year")
        settle(seconds: 2.0)  // drawn off the main thread
        keep("169-disco-dell-anno", app)
        app.swipeUp()
        settle(seconds: 0.5)
        keep("169-disco-dell-anno-in-fondo", app)
    }

    /// A record played 200 times (I-05), against the clean one of the other screenshots.
    func testPatina() {
        let app = launch(["library.demo": "1", "library.section": "albums", "disc.patinaDemoListens": "200"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        settle(seconds: 1.5)
        keep("172-patina", app)
    }

    // MARK: Slice 10.6c: the search on YouTube, over an invented one (`videosearch.demo`, VideoSearchDemo)

    /// Home's search with these words, down to the row that goes to YouTube.
    private func searchHome(_ words: String, demo: String, contentSize: String? = nil) -> XCUIApplication {
        let app = launch(
            ["library.demo": "1", "library.section": "tracks", "videosearch.demo": demo], contentSize: contentSize)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "missing the search field")
        field.tap()
        typeSearch(app, words)
        XCTAssertTrue(element(app, "search.results").waitForExistence(timeout: 10), "missing the search results")
        settle(seconds: 0.8)
        return app
    }

    private func typeSearch(_ app: XCUIApplication, _ words: String) {
        let focused = app.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 10), "the search field did not take the focus")
        focused.typeText(words)
    }

    func testVideoSearch() {
        let app = searchHome("porto", demo: "results")
        XCTAssertTrue(says(app, "87 ricerche rimaste oggi"), "nothing says how many searches are left")
        app.swipeUp(velocity: .slow)  // the keyboard goes
        settle(seconds: 0.8)
        keep("340-youtube-riga", app)
        reach(app, "search.youtube")
        let copy = app.buttons["youtube.copy.demo-video1"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "missing the results")
        XCTAssertTrue(says(app, "86 ricerche rimaste oggi"), "the search was not counted")
        settle(seconds: 0.8)
        keep("341-youtube-risultati", app)
        copy.tap()
        XCTAssertTrue(says(app, "Link copiato"), "nothing says the link was copied")
        keep("342-youtube-copiato", app)

        // Cleared, the field shows the last searches; a new one is counted, an old one is not.
        app.searchFields.firstMatch.tap()
        typeSearch(app, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "niente\n")
        XCTAssertTrue(element(app, "youtube.empty").waitForExistence(timeout: 10), "missing the empty answer")
        XCTAssertTrue(says(app, "85 ricerche rimaste oggi"))
        app.searchFields.firstMatch.tap()
        typeSearch(app, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        let recent = element(app, "youtube.recent.porto")
        XCTAssertTrue(recent.waitForExistence(timeout: 10), "missing the last searches")
        settle(seconds: 0.8)
        keep("343-youtube-ultime-ricerche", app)
        recent.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "today's results did not open again")
        XCTAssertTrue(says(app, "85 ricerche rimaste oggi"), "an old search was counted again")
    }

    /// None left: the row is off in Home; the page says it when they end there.
    func testVideoSearchOver() {
        let over = searchHome("porto", demo: "over")
        XCTAssertTrue(says(over, "Ricerche finite"), "the row does not say the day is over")
        XCTAssertFalse(over.buttons["search.youtube"].exists, "the row can still be tapped")
        over.swipeUp(velocity: .slow)  // the keyboard goes
        settle(seconds: 0.8)
        keep("344-youtube-finite-riga", over)
        over.terminate()

        let app = searchHome("porto", demo: "last")
        reach(app, "search.youtube")
        XCTAssertTrue(app.buttons["youtube.copy.demo-video1"].waitForExistence(timeout: 10), "missing the results")
        app.searchFields.firstMatch.tap()
        typeSearch(app, " vecchio\n")
        XCTAssertTrue(says(app, "Per oggi basta"), "nothing says the day is over")
        XCTAssertTrue(says(app, "Risultati di «porto»"), "nothing says the rows are of the search before")
        settle(seconds: 0.8)
        keep("345-youtube-finite-pagina", app)
    }

    /// No key: the page asks for it, refuses a wrong one, then searches by itself.
    func testVideoSearchKey() {
        let app = searchHome("porto", demo: "noKey")
        reach(app, "search.youtube")
        let field = app.secureTextFields["youtube.key"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the page did not ask for the key")
        settle(seconds: 0.8)
        keep("346-youtube-chiave", app)
        field.tap()
        field.typeText("wrong-invented-for-the-tests\n")
        XCTAssertTrue(says(app, "questa chiave"), "nothing says the key is wrong")
        settle(seconds: 0.8)
        keep("347-youtube-chiave-sbagliata", app)
        field.tap()
        // A secure field starts anew when it is typed in again.
        field.typeText("invented-for-the-tests-0123456789\n")
        XCTAssertTrue(app.buttons["youtube.copy.demo-video1"].waitForExistence(timeout: 10), "the search did not start")
    }

    func testVideoSearchLargeText() {
        let app = searchHome("porto", demo: "results", contentSize: Self.largeText)
        reach(app, "search.youtube")
        XCTAssertTrue(app.buttons["youtube.copy.demo-video1"].waitForExistence(timeout: 10), "missing the results")
        settle(seconds: 0.8)
        keep("348-youtube-xl", app)
    }

    // MARK: Slice 9.4: the groove of the track (I-01)

    func testGroove() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        let slider = app.sliders.firstMatch
        if slider.exists && slider.isHittable { slider.adjust(toNormalizedSliderPosition: 0.45) }
        settle(seconds: 2.0)
        keep("260-solco-copertina", app)
        app.buttons["player.reduce"].tap()
        settle(seconds: 1.5)
        keep("263-solco-mini-vinile", app)
    }

    // MARK: Slice 10.4: Ascolti, its pages, and Officina behind the version row

    /// The tab from top to bottom with another period, then Informazioni, the long press on the version, the page it opens
    /// and the report.
    func testListensAndOfficina() {
        let app = launch(["library.demo": "1", "library.section": "tracks", "signing.demo": "130"])
        showListens(app)
        XCTAssertTrue(element(app, "listens.heard").waitForExistence(timeout: 10), "missing the time heard")
        XCTAssertTrue(element(app, "statistics.chart").waitForExistence(timeout: 10), "missing the chart")
        settle(seconds: 1.0)
        keep("270-ascolti", app)
        let year = app.buttons["listens.period.year"]
        year.tap()
        settle(seconds: 1.0)
        XCTAssertTrue(year.isSelected, "the period was not chosen")
        keep("273-ascolti-anno", app)
        let information = element(app, "listens.information")
        for _ in 0..<12 where !reachable(information, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(information.label.contains("Firma: 5 giorni"), "the tile does not say the signature")
        settle(seconds: 0.5)
        keep("274-ascolti-in-fondo", app)
        reach(app, "listens.information")
        let version = element(app, "settings.version")
        XCTAssertTrue(version.waitForExistence(timeout: 10), "missing the version")
        settle(seconds: 0.8)
        keep("271-informazioni", app)
        let selfTest = app.buttons["selftest.link"]
        XCTAssertFalse(selfTest.exists, "the workshop shows by itself")
        version.press(forDuration: 2.5)
        XCTAssertTrue(selfTest.waitForExistence(timeout: 10), "the long press did not open Officina")
        settle(seconds: 1.0)
        keep("272-officina", app)
        app.buttons["report.link"].tap()
        XCTAssertTrue(app.navigationBars["Report"].waitForExistence(timeout: 10), "the report did not open")
        settle(seconds: 1.0)
        keep("265-report", app)
    }

    /// No plays yet: the page is whole without a chart, a ranking or a record. Then the page at the largest size checked
    /// (ADR 0059) and at one accessibility size.
    func testListensEmptyAndLargeText() {
        let empty = launch(["library.demo": "empty", "library.section": "tracks"])
        showListens(empty)
        XCTAssertTrue(element(empty, "listens.heard").waitForExistence(timeout: 10), "missing the time heard")
        XCTAssertTrue(element(empty, "listens.sound").waitForExistence(timeout: 10), "missing the tiles")
        XCTAssertFalse(element(empty, "statistics.chart").exists, "an empty chart")
        XCTAssertFalse(element(empty, "listens.statistics").exists, "an empty ranking")
        settle(seconds: 1.0)
        keep("275-ascolti-senza-ascolti", empty)
        empty.terminate()

        let sizes: [(String, String)] = [
            ("276-ascolti-testo-xl", "UICTContentSizeCategoryXL"), ("277-ascolti-testo-grande", Self.largeText),
        ]
        for (name, size) in sizes {
            let app = launch(["library.demo": "1", "library.section": "tracks"], contentSize: size)
            showListens(app)
            XCTAssertTrue(element(app, "statistics.chart").waitForExistence(timeout: 10), "missing the chart")
            settle(seconds: 1.0)
            keep(name, app)
            let last = element(app, "listens.information")
            for _ in 0..<12 where !reachable(last, app) { app.swipeUp(velocity: .slow) }
            settle(seconds: 0.5)
            keep("\(name)-in-fondo", app)
            app.terminate()
        }
    }

    // MARK: Slice 7.5: space, sources, restore notice

    func testStorageAndCredits() {
        let app = launch()
        openFromListens(app, "listens.archive", title: "Archivio")
        keep("278-archivio", app)
        element(app, "settings.storage").tap()
        XCTAssertTrue(app.descendants(matching: .any)["storage.total"].firstMatch.waitForExistence(timeout: 10),
                      "the space was not measured")
        settle(seconds: 0.5)
        keep("173-spazio", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Archivio"].waitForExistence(timeout: 10), "no way back to Archivio")
        settle(seconds: 0.8)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element(app, "listens.information").waitForExistence(timeout: 10), "no way back to Ascolti")
        settle(seconds: 0.8)
        openFromListens(app, "listens.information", title: "Informazioni")
        reach(app, "settings.credits")
        settle(seconds: 1.0)
        keep("174-fonti-licenze", app)
    }

    func testRestoreNotice() {
        let app = launch(["library.demo": "1", "library.section": "tracks", "restore.demoNotice": "YES"])
        let notice = app.buttons["restore.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 8), "the restore says nothing")
        settle(seconds: 1.0)
        keep("175-ripristino-completato", app)
        waitUntilGone(notice)
    }

    // MARK: Slice 5.3b: the equalizer and the Suono page

    /// An equalizer switched on with the "Vinile caldo" preset and the automatic preamp ("()" = an empty list),
    /// whatever another test stored (launch arguments win over `UserDefaults`).
    private let equalizerOn: [String: String] = [
        "sound.eq.enabled": "YES", "sound.eq.preset": "warmVinyl", "sound.eq.preamp": "()",
    ]

    /// Ascolti → Suono → Equalizzatore, waiting for the screen.
    private func openEqualizer(_ app: XCUIApplication) {
        openFromListens(app, "listens.sound", title: "Suono")
        let row = element(app, "sound.equalizer")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing the Equalizzatore row")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["eq.band.0"].waitForExistence(timeout: 10),
                      "the equalizer did not open")
        settle(seconds: 0.8)
    }

    /// The equalizer with a preset on, then the bottom of the screen (preamp, reset) once the manual preamp is chosen.
    func testEqualizer() {
        let app = launch(equalizerOn)
        openEqualizer(app)
        keep("119-equalizzatore-scuro", app)
        let manual = app.descendants(matching: .any)["eq.preamp"].buttons.element(boundBy: 1)
        if manual.waitForExistence(timeout: 5) { manual.tap() }
        let reset = app.descendants(matching: .any)["eq.reset"]
        var swipes = 0
        while !(reset.exists && reset.isHittable) && swipes < 4 {
            // From the margin: a swipe from the middle of the screen could start on a thumb.
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3))
            from.press(forDuration: 0.05, thenDragTo: to)
            swipes += 1
        }
        settle(seconds: 0.5)
        keep("122-equalizzatore-preamp", app)
    }

    /// Ascolti → Suono: the crossfade at 3 s and the equalizer row showing the preset.
    func testSoundSection() {
        let app = launch(equalizerOn)
        openFromListens(app, "listens.sound", title: "Suono")
        let slider = app.sliders["sound.crossfade"]
        if slider.exists && slider.isHittable { slider.adjust(toNormalizedSliderPosition: 0.25) }
        settle(seconds: 0.5)
        keep("123-suono", app)
    }

    // MARK: Slice 10.6e: even volume and "Analogico" (ADR 0067)

    /// "Analogico" goes on, the equalizer goes off.
    func testSoundAnalog() {
        let app = launch(equalizerOn)
        openFromListens(app, "listens.sound", title: "Suono")
        let toggle = app.switches["sound.analog"]
        for _ in 0..<6 where !reachable(toggle, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(toggle.exists, "missing Analogico")
        XCTAssertEqual(toggle.value as? String, "0", "the equalizer is on, so it is off")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let isOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [isOn], timeout: 10), .completed, "Analogico did not go on")
        settle(seconds: 0.8)
        keep("360-suono-analogico", app)
        element(app, "sound.equalizer").tap()
        let equalizer = app.switches["eq.switch"]
        XCTAssertTrue(equalizer.waitForExistence(timeout: 10), "the equalizer did not open")
        XCTAssertEqual(equalizer.value as? String, "0", "the equalizer stayed on")
    }

    /// A sign of the sound in the player; the door is tapped when they are in.
    private func soundSign(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let sign = app.buttons["player.sound.\(name)"]
        if !sign.waitForExistence(timeout: 2) {
            app.buttons["player.sound"].tap()
            XCTAssertTrue(sign.waitForExistence(timeout: 10), "the signs of the sound did not come out")
            settle(seconds: 0.8)  // they take the touch a moment after they come out
        }
        return sign
    }

    private func switchSound(_ app: XCUIApplication, _ name: String, to value: String) {
        let sign = soundSign(app, name)
        if sign.value as? String != value { sign.tap() }
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: sign)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, "\(name) is not \(value)")
    }

    /// The four signs of the sound in the place of their door (slice 10.6f, ADR 0068): out, on, in at a touch elsewhere, off
    /// again. They stay out as long as the test needs (`player.soundStay`).
    func testPlayerSoundSigns() {
        let app = launch([
            "library.demo": "1", "library.section": "albums", "sound.eq.enabled": "NO", "player.soundStay": "300",
        ])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        let door = app.buttons["player.sound"]
        XCTAssertTrue(door.waitForExistence(timeout: 10), "missing the door of the sound")
        settle(seconds: 0.5)
        // Every icon of the player in the record's colour.
        keep("361-player-colore-del-disco", app)
        for name in ["equalizer", "crossfade", "evenVolume", "analog"] { switchSound(app, name, to: "spento") }
        waitUntilGone(door)
        keep("363-player-suono-aperto", app)
        switchSound(app, "equalizer", to: "attivo")
        switchSound(app, "analog", to: "attivo")
        XCTAssertEqual(soundSign(app, "equalizer").value as? String, "spento", "Analogico did not turn the equalizer off")
        switchSound(app, "crossfade", to: "attivo")
        settle(seconds: 0.8)
        keep("364-player-suono-acceso", app)
        // A touch anywhere else, here on the disc, lets them back in and goes no further.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        waitUntilGone(app.buttons["player.sound.analog"])
        XCTAssertTrue(door.waitForExistence(timeout: 10), "the door did not come back")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Brano '")).firstMatch.exists,
                      "the position did not come back")
        keep("365-player-suono-chiuso", app)
        // As found: the Simulator keeps the preferences for the tests that follow.
        for name in ["crossfade", "analog"] { switchSound(app, name, to: "spento") }
    }

    /// Left alone, the signs go back in by themselves.
    func testPlayerSoundSignsGoBackIn() {
        let app = launch(["library.demo": "1", "library.section": "albums", "player.soundStay": "5"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        let door = app.buttons["player.sound"]
        XCTAssertTrue(door.waitForExistence(timeout: 10), "missing the door of the sound")
        door.tap()
        let sign = app.buttons["player.sound.analog"]
        XCTAssertTrue(sign.waitForExistence(timeout: 4), "the signs of the sound did not come out")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sign)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 20), .completed, "the signs stayed out")
        XCTAssertTrue(door.waitForExistence(timeout: 10), "the door did not come back")
    }

    /// The six versions of "Modifica dati", with their new names.
    func testSixVersions() {
        let app = openEditor()
        for version in ["live", "remix", "cover", "acoustic", "unplugged", "demo"] {
            XCTAssertTrue(app.buttons["track.edit.version.\(version)"].exists, "missing \(version)")
        }
        app.buttons["track.edit.version.acoustic"].tap()
        XCTAssertEqual(app.textFields["track.edit.version"].value as? String, "Acoustic")
        settle(seconds: 0.8)
        keep("362-modifica-sei-versioni", app)
    }

    // MARK: Slice 8.1: Scopri (invented records, no network)

    private func launchDiscover(_ demo: String = "1", download: String = "fast") -> XCUIApplication {
        let app = launch(["discover.demo": demo, "discover.demoDownload": download])
        let tab = app.buttons["tab.discover"]
        tab.tap()
        settle(seconds: 1.0)
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls until the element can be tapped, then taps it.
    private func reach(_ app: XCUIApplication, _ identifier: String) {
        let target = element(app, identifier)
        _ = target.waitForExistence(timeout: 5)
        for _ in 0..<12 where !reachable(target, app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(target.exists, "missing \(identifier)")
        settle(seconds: 0.5)
        target.tap()
    }

    private func drawOne(_ app: XCUIApplication) {
        XCTAssertTrue(element(app, "discover.draw").waitForExistence(timeout: 20), "missing the draw button")
        reach(app, "discover.draw")
        // 10 s were not enough once (run 53086363161).
        XCTAssertTrue(element(app, "discover.drawn").waitForExistence(timeout: 45), "nothing was drawn")
        settle(seconds: 1.0)
    }

    func testDiscover() {
        let app = launchDiscover()
        XCTAssertTrue(element(app, "discover.draw").waitForExistence(timeout: 10), "missing the draw button")
        keep("140-scopri-notte", app)
        drawOne(app)
        keep("141-scopri-pescato-notte", app)
        reach(app, "discover.shelf.jazz")
        XCTAssertTrue(element(app, "discover.record.demo-record-01").waitForExistence(timeout: 10), "the shelf is empty")
        settle(seconds: 1.0)
        keep("142-scopri-scaffale-notte", app)
        reach(app, "discover.record.demo-record-01")
        XCTAssertTrue(element(app, "discover.license").waitForExistence(timeout: 10), "missing the licence")
        settle(seconds: 1.0)
        keep("143-scopri-disco-notte", app)
        let source = element(app, "discover.source")
        for _ in 0..<8 where !(source.exists && source.isHittable) { app.swipeUp() }
        XCTAssertTrue(source.exists, "missing the link to the item")
        keep("181-scopri-licenza-notte", app)
        app.terminate()

        let search = launchDiscover()
        let field = search.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "missing the search field")
        field.tap()
        let focused = search.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 10), "the search field did not take the focus")
        focused.typeText("faro\n")
        XCTAssertTrue(element(search, "discover.record.demo-record-01").waitForExistence(timeout: 10), "missing the results")
        settle(seconds: 1.0)
        keep("144-scopri-risultati-notte", search)
    }

    func testDiscoverStates() {
        let offline = launchDiscover("offline")
        XCTAssertTrue(element(offline, "discover.offline").waitForExistence(timeout: 10), "missing the offline text")
        keep("150-scopri-offline", offline)
        offline.terminate()

        for (name, demo, identifier) in [("151-scopri-occupato", "busy", "discover.busy"),
                                         ("152-scopri-niente", "empty", "discover.empty")] {
            let app = launchDiscover(demo)
            reach(app, "discover.draw")
            XCTAssertTrue(element(app, identifier).waitForExistence(timeout: 10), "missing \(identifier)")
            settle(seconds: 0.5)
            keep(name, app)
            app.terminate()
        }
    }

    // MARK: Listening to a record of "Scopri" (slice 8.2)

    /// Draws a record and opens its page. `download`: see `GuestDemoFetcher`.
    private func openRecord(_ download: String = "fast") -> XCUIApplication {
        let app = launchDiscover(download: download)
        drawOne(app)
        reach(app, "discover.drawn")
        XCTAssertTrue(element(app, "discover.listen").waitForExistence(timeout: 10), "missing \"Ascolta\"")
        settle(seconds: 1.0)
        return app
    }

    private func waitForMini(_ app: XCUIApplication, _ value: String, timeout: TimeInterval = 15) {
        let mini = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'miniVinyl' AND value CONTAINS[c] %@", value)).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: timeout), "the mini-vinyl does not say \(value)")
    }

    func testDiscoverListen() {
        let app = openRecord()
        element(app, "discover.listen").tap()
        waitForMini(app, "in riproduzione")
        keep("183-scopri-ascolto", app)
        openPlayer(app)
        settle(seconds: 1.0)
        app.buttons["player.playPause"].tap()
        XCTAssertFalse(app.buttons["player.lyrics"].isEnabled, "no lyrics for a guest")
        keep("184-player-ospite", app)
        XCTAssertFalse(app.buttons["player.addToPlaylist"].exists, "a guest is in no playlist")
        XCTAssertFalse(app.buttons["player.like"].exists, "a guest has no heart")
        app.buttons["player.title"].tap()
        waitUntilPlayerClosed(app)
        XCTAssertTrue(element(app, "discover.listen").waitForExistence(timeout: 10), "the record did not open")
        // From a track of the record: the second one plays.
        reach(app, "discover.track.2")
        waitForMini(app, "in riproduzione")
    }

    func testDiscoverWaiting() {
        let slow = openRecord("slow")
        element(slow, "discover.listen").tap()
        waitForMini(slow, "Scarico")
        settle(seconds: 1.0)
        keep("187-scopri-attesa", slow)
        openPlayer(slow)
        settle(seconds: 1.0)
        keep("188-player-attesa", slow)
        slow.terminate()

        let late = openRecord("late")
        element(late, "discover.listen").tap()
        let another = element(late, "discover.listen.another")
        XCTAssertTrue(another.waitForExistence(timeout: 10), "no other record is offered")
        settle(seconds: 0.5)
        keep("189-scopri-attesa-lunga", late)
        another.tap()
        XCTAssertTrue(element(late, "discover.drawn").waitForExistence(timeout: 10), "no other record was drawn")
        late.terminate()

        let broken = openRecord("broken")
        element(broken, "discover.listen").tap()
        XCTAssertTrue(element(broken, "discover.listen.retry").waitForExistence(timeout: 10), "missing \"Riprova\"")
        settle(seconds: 0.5)
        keep("190-scopri-non-risponde", broken)
        openPlayer(broken)
        settle(seconds: 1.0)
        keep("191-player-non-risponde", broken)
    }

    /// The user's music goes on until the track is here (decided 12-25).
    func testDiscoverListenWithMusic() {
        let app = launch(["library.demo": "1", "library.section": "tracks", "discover.demoDownload": "slow"])
        let shuffle = element(app, "home.shuffle")
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        shuffle.tap()
        waitForMini(app, "in riproduzione")
        app.buttons["tab.discover"].tap()
        drawOne(app)
        reach(app, "discover.drawn")
        let listen = element(app, "discover.listen")
        XCTAssertTrue(listen.waitForExistence(timeout: 10), "missing \"Ascolta\"")
        listen.tap()
        XCTAssertTrue(element(app, "discover.listen.status").waitForExistence(timeout: 10), "nothing says it is on its way")
        waitForMini(app, "in riproduzione")
        settle(seconds: 1.0)
        keep("192-scopri-attesa-con-musica", app)
        listen.tap()
        waitUntilGone(element(app, "discover.listen.status"))
        waitForMini(app, "in riproduzione")
    }

    // MARK: Adding a record to the library (slice 8.3)

    private func openToKeep(_ extra: [String: String], contentSize: String? = nil) -> XCUIApplication {
        var arguments = ["library.demo": "1", "library.section": "tracks"]
        arguments.merge(extra) { _, new in new }
        let app = launch(arguments, contentSize: contentSize)
        app.buttons["tab.discover"].tap()
        drawOne(app)
        reach(app, "discover.drawn")
        XCTAssertTrue(element(app, "discover.keep").waitForExistence(timeout: 10), "missing \"Aggiungi alla libreria\"")
        settle(seconds: 1.0)
        return app
    }

    func testDiscoverKeep() {
        let app = openToKeep([:])
        keep("196-scopri-aggiungi", app)
        reach(app, "discover.keep")
        XCTAssertTrue(element(app, "discover.keep.done").waitForExistence(timeout: 90), "the record is not in the library")
        settle(seconds: 0.5)
        keep("197-scopri-in-libreria", app)
        // The page has the library's tracks (their album is offered) and its button plays them: pressed before, nothing was
        // queued once.
        XCTAssertTrue(element(app, "discover.keep.album").waitForExistence(timeout: 30), "the album is not offered")
        let listen = app.buttons.matching(
            NSPredicate(format: "identifier == 'discover.listen' AND label CONTAINS 'Ascolta'")).firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 30), "the record cannot be played")
        reach(app, "discover.listen")
        waitForMini(app, "in riproduzione", timeout: 60)
        reach(app, "discover.keep.album")
        XCTAssertTrue(element(app, "album.detail").waitForExistence(timeout: 10), "the album did not open")
        let source = element(app, "album.origin.source")
        for _ in 0..<8 where !(source.exists && source.isHittable) { app.swipeUp() }
        XCTAssertTrue(source.exists, "the album does not say where it comes from")
        settle(seconds: 0.5)
        keep("198-album-da-scopri", app)
    }

    func testDiscoverKeepStates() {
        let half = openToKeep(["discover.demoDownload": "half"])
        reach(half, "discover.keep")
        let third = half.staticTexts.matching(
            NSPredicate(format: "identifier == 'discover.keep.status' AND label CONTAINS '3'")).firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 60), "the third track is not on its way")
        settle(seconds: 1.0)
        keep("199-scopri-aggiungo", half)
        reach(half, "discover.keep.cancel")
        XCTAssertTrue(element(half, "discover.keep").waitForExistence(timeout: 30), "it was not given up")
        half.terminate()

        let metered = openToKeep(["discover.demoMetered": "1"])
        reach(metered, "discover.keep")
        let wait = metered.alerts.buttons["Aspetta il Wi-Fi"]
        XCTAssertTrue(wait.waitForExistence(timeout: 30), "a cellular network is not asked about")
        settle(seconds: 0.8)
        keep("200-scopri-aggiungi-cellulare", metered)
        wait.tap()
        XCTAssertTrue(element(metered, "discover.keep.metered").waitForExistence(timeout: 30), "it does not wait")
        settle(seconds: 0.5)
        keep("201-scopri-aspetta-wifi", metered)
        metered.terminate()

        let large = openToKeep(["discover.demoDownload": "half"], contentSize: Self.largeText)
        reach(large, "discover.keep")
        XCTAssertTrue(element(large, "discover.keep.status").waitForExistence(timeout: 30), "nothing says how far it is")
        settle(seconds: 1.0)
        keep("202-scopri-aggiungo-testo-grande", large)
    }

    // MARK: Slice 10.7: the closing

    /// The database does not open (`library.openFails`: the first open of the run only): Home says it, "Riprova" opens it.
    /// The real library of the Simulator, which is empty.
    func testLibraryThatDoesNotOpen() {
        let app = launch(["library.openFails": "1", "library.section": "tracks"])
        // Libreria shows the same out of sight, and may be in the tree too.
        let message = app.descendants(matching: .any).matching(identifier: "library.error").firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 30), "nothing says that the library did not open")
        XCTAssertTrue(app.buttons["tab.home"].isSelected)
        settle(seconds: 0.8)
        keep("370-libreria-non-si-apre", app)
        // Libreria, out of sight, has the same button at another height, and the tree does not tell them apart (run
        // 53132507008: the tap went to that place, an empty one on Home). From the top: a tap on an empty place does nothing.
        let retries: [XCUIElement] = app.buttons.matching(identifier: "library.retry").allElementsBoundByIndex
            .sorted { (a: XCUIElement, b: XCUIElement) -> Bool in a.frame.minY < b.frame.minY }
        XCTAssertFalse(retries.isEmpty, "Home has no Riprova")
        // What counts is what Home shows: the copy out of sight stays in the tree (run 53139448982).
        var opened: Bool = false
        for retry in retries where !opened && isOnScreen(app, "library.error") {
            retry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let deadline = Date().addingTimeInterval(20)
            while !opened && Date() < deadline {
                settle(seconds: 0.5)
                opened = !isOnScreen(app, "library.error") && isOnScreen(app, "library.empty")
            }
        }
        keepText("albero-dopo-riprova", app.debugDescription)
        XCTAssertTrue(opened, "the library did not open after Riprova")
        // Libreria was out of sight while the open failed and while it was tried again: it must show the library too.
        app.buttons["tab.library"].tap()
        settle(seconds: 2.0)
        keep("377-libreria-dopo-riprova", app)
        XCTAssertFalse(isOnScreen(app, "library.error"), "Libreria still says that the library does not open")
        XCTAssertTrue(isOnScreen(app, "library.empty"), "Libreria does not show the library")
    }

    /// ADR 0056 #5: the track on the disc is deleted and the next one of the queue takes its place, paused as it was.
    func testDeleteTheTrackOnTheDisc() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        app.buttons["tab.library"].tap()
        guard let first = firstTappableTrackRow(app) else { return XCTFail("no track row can be tapped") }
        first.tap()
        waitForMini(app, "in riproduzione", timeout: 30)
        // The demo tracks last a few seconds: paused, the one on the disc stays. Which one it is by then is read below.
        openPlayer(app)
        settle(seconds: 1.0)
        app.buttons["player.playPause"].tap()
        settle(seconds: 1.0)
        app.buttons["player.reduce"].tap()
        waitUntilPlayerClosed(app)
        waitForMini(app, "in pausa", timeout: 30)

        // The row of the disc and the one under it: the list is the queue.
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.track.'"))
        var pair: (row: XCUIElement, next: XCUIElement)?
        for attempt in 0..<8 {
            if attempt > 0 {
                app.swipeUp(velocity: .slow)
                settle(seconds: 1.0)
            }
            let shown: [XCUIElement] = rows.allElementsBoundByIndex.filter { reachable($0, app) }
                .sorted { (a: XCUIElement, b: XCUIElement) -> Bool in a.frame.minY < b.frame.minY }
            let place: Int? = shown.firstIndex { (row: XCUIElement) -> Bool in
                (row.value as? String ?? "").contains("In riproduzione")
            }
            if let place, place + 1 < shown.count {
                pair = (row: shown[place], next: shown[place + 1])
                break
            }
        }
        guard let found = pair else { return XCTFail("the row of the track on the disc was not found") }
        let identifier: String = found.row.identifier
        // A row is read as "title, artist, album, length".
        let nextTitle: String = found.next.label.components(separatedBy: ", ").first ?? ""
        XCTAssertFalse(nextTitle.isEmpty, "the next row has no title")

        found.row.press(forDuration: Self.menuPress)
        let item = app.buttons["track.menu.delete"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the row's menu did not open")
        settle(seconds: 0.8)
        item.tap()
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 20), "nothing was asked")
        settle(seconds: 0.8)
        question.buttons["Elimina"].tap()
        waitUntilGone(question, timeout: 20)
        waitUntilGone(app.buttons.matching(identifier: identifier).firstMatch, timeout: 20)

        let nextOnDisc = app.buttons.matching(
            NSPredicate(format: "identifier == 'miniVinyl' AND label CONTAINS %@", nextTitle)).firstMatch
        XCTAssertTrue(nextOnDisc.waitForExistence(timeout: 20), "the next track is not on the disc")
        waitForMini(app, "in pausa", timeout: 20)
        keep("371-eliminato-il-brano-sul-disco", app)
        openPlayer(app)
        let title = app.buttons.matching(
            NSPredicate(format: "identifier == 'player.title' AND label CONTAINS %@", nextTitle)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the player does not show the next track")
        settle(seconds: 1.0)
        keep("372-player-dopo-l-eliminazione", app)
    }

    /// "Scegli la copertina" in the album's menu, then its framing (the demo skips the system's picker, as for an artist).
    func testAlbumCoverChoice() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        app.buttons["tab.library"].tap()
        let album = app.buttons["library.album.1"]
        XCTAssertTrue(album.waitForExistence(timeout: 20), "missing the album")
        settle(seconds: 0.8)
        album.tap()
        let menu = app.buttons["album.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "the album page did not open")
        settle(seconds: 1.0)
        menu.tap()
        let choose = app.buttons["album.menu.cover"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "the album's menu has no Scegli la copertina")
        XCTAssertTrue(choose.isEnabled, "the cover cannot be chosen")
        settle(seconds: 0.8)
        keep("373-album-menu-copertina", app)
        choose.tap()
        let use = app.buttons["album.cover.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 20), "the framing did not open")
        XCTAssertTrue(app.buttons["album.cover.cancel"].exists, "no way out of the framing")
        XCTAssertTrue(element(app, "album.cover.crop").exists, "missing the picture to frame")
        settle(seconds: 0.8)
        keep("374-album-inquadratura", app)
        use.tap()
        waitUntilGone(use, timeout: 20)
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "the album page did not come back")
    }

    /// The accessibility hit test over the floating bar, with rows of the page under it: it must answer with the tab, as
    /// VoiceOver's touch exploration does. It answered with the row in run 52813399873 (see `waitUntilPlayerClosed`). Alone
    /// here: a failure says that the bar is not one container over the page.
    func testTabsAnswerTheHitTestOverTheRowsUnderTheBar() {
        let app = launch(["library.demo": "1", "library.section": "tracks"])
        let library = app.buttons["tab.library"]
        library.tap()
        XCTAssertNotNil(firstTappableTrackRow(app), "no track row can be tapped")
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: library)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 15), .completed, "Libreria not selected")
        // Every tab that fails is named, not the first one only.
        continueAfterFailure = true
        // Three places of the list: at one of them the title of a letter, which takes no touch, may lie under the bar.
        for place in 1...3 {
            app.swipeUp(velocity: .slow)
            settle(seconds: 1.5)
            keep("375-barra-sopra-le-righe-\(place)", app)
            for identifier in ["tab.home", "tab.library", "tab.discover", "tab.listens"] {
                XCTAssertTrue(app.buttons[identifier].isHittable, "\(identifier) is covered by the page (place \(place))")
            }
        }
        XCTAssertTrue(library.isSelected, "Libreria is not said to be selected")
    }

    /// The door of the sound says what is on. The crossfade: the equalizer and "Analogico" turn each other off.
    func testSoundDoorSaysWhatIsOn() {
        let app = launch([
            "library.demo": "1", "library.section": "albums", "sound.eq.enabled": "NO", "player.soundStay": "300",
        ])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        let door = app.buttons["player.sound"]
        XCTAssertTrue(door.waitForExistence(timeout: 20), "missing the door of the sound")
        // The Simulator keeps these two between tests: a test cut short may have left them on.
        for name in ["crossfade", "evenVolume"] { switchSound(app, name, to: "spento") }
        closeSound(app)
        waitForValue(door, "value == 'spento'", "the door does not say that all is off")
        switchSound(app, "crossfade", to: "attivo")
        closeSound(app)
        waitForValue(door, "value BEGINSWITH 'attivo' AND value CONTAINS 'Dissolvenza'", "the door does not say what is on")
        keep("376-suono-altoparlante-acceso", app)
        // As found, for the tests that follow.
        switchSound(app, "crossfade", to: "spento")
    }

    /// A touch on the disc lets the signs of the sound back in and goes no further.
    private func closeSound(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        waitUntilGone(app.buttons["player.sound.crossfade"], timeout: 20)
        XCTAssertTrue(app.buttons["player.sound"].waitForExistence(timeout: 10), "the door did not come back")
    }

    private func waitForValue(_ element: XCUIElement, _ condition: String, _ failure: String) {
        let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [said], timeout: 15), .completed, failure)
    }
}
