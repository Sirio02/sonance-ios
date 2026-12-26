import XCTest

/// Screenshots of the main visual states (SPEC 16 "visual review loop", slice 3.4), exported by CI with the
/// smoke test (`ci.yml`, job `ui-smoke`, manual dispatch). The `qa-engineer` inspects them before the user.
/// States are set with launch arguments that land in `UserDefaults` (argument domain, this run only):
/// theme, pressing (code-generated covers), mini-vinyl position, Dynamic Type size, language. No personal data.
@MainActor
final class StatesUITests: XCTestCase {
    /// `splash: true` launches as a cold start with the splash (no `skipSplash`) and returns at once, without waiting
    /// for the tab bar; every other state skips the splash.
    private func launch(_ defaults: [String: String] = [:], language: String = "it",
                        contentSize: String? = nil, splash: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let locale = language == "it" ? "it_IT" : "en_US"
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        // The splash is skipped, or held on its last frame (XCUITest waits for an idle app, longer than it lasts).
        app.launchArguments += splash ? ["-holdSplash", "YES"] : ["-skipSplash", "YES"]
        for (key, value) in defaults.sorted(by: { $0.key < $1.key }) {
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

    private func showSettings(_ app: XCUIApplication) {
        let tab = app.buttons["tab.settings"]
        tab.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 15), .completed, "Settings not selected")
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
            ("10-tema-notte", ["theme": "notte", "disc.pressingMode": "cover"]),
            ("11-tema-crema-mini-alto-sx", ["theme": "crema", "disc.pressingMode": "fixed.amber",
                                            "shell.mini.x": "0", "shell.mini.y": "0"]),
            ("12-tema-aura", ["theme": "aura", "disc.pressingMode": "fixed.sage"]),
            ("13-tema-carbone", ["theme": "carbone", "disc.pressingMode": "classicBlack"]),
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
        for (name, pressing) in [("20-player-colore-fisso", "fixed.night"), ("21-player-nero-classico", "classicBlack")] {
            let app = launch(["disc.pressingMode": pressing])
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
        while !(toggle.exists && toggle.isHittable) && swipes < 12 {
            settings.swipeUp()
            swipes += 1
        }
        settle(seconds: 0.5)
        keep("57-impostazioni-metadati", settings)
    }

    /// Library browsing (slice 4.4) from the invented demo library (`library.demo`, LibraryDemo; no store, no
    /// covers: the blank vinyl shows). Home, the album grid, an album page, artists, search and the empty library.
    func testLibrary() {
        let home = launch(["library.demo": "1", "library.section": "tracks", "theme": "crema"])
        XCTAssertTrue(home.descendants(matching: .any)["home.shuffle"].waitForExistence(timeout: 10),
                      "missing the shuffle button")
        XCTAssertTrue(home.descendants(matching: .any)["home.recent"].waitForExistence(timeout: 10),
                      "missing the recent strip")
        settle(seconds: 0.5)
        keep("58-home-libreria", home)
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
        // The row can count as hittable while it sits under the tab bar: one swipe always, so the picture shows it.
        albums.swipeUp(velocity: .slow)
        for _ in 0..<3 where !(missing.exists && missing.isHittable) { albums.swipeUp(velocity: .slow) }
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

    /// Backup (slice 4.5): the Backup screen idle, and Avanzate → Corpus reale after "Misura" with no corpus file
    /// (status line only, no names). No launch-argument hooks: both screens open from Settings.
    func testBackupAndCorpus() {
        let backup = launch(["theme": "crema"])
        showSettings(backup)
        let link = backup.descendants(matching: .any)["backup.link"]
        var swipes = 0
        while !(link.exists && link.isHittable) && swipes < 12 {
            backup.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(link.exists, "missing the Backup row")
        link.tap()
        XCTAssertTrue(backup.descendants(matching: .any)["backup.view"].waitForExistence(timeout: 10),
                      "the Backup screen did not open")
        settle(seconds: 0.5)
        keep("64-backup", backup)
        backup.terminate()

        let corpus = launch(["theme": "crema"])
        showSettings(corpus)
        let advanced = corpus.descendants(matching: .any)["settings.advanced"]
        swipes = 0
        while !(advanced.exists && advanced.isHittable) && swipes < 12 {
            corpus.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(advanced.exists, "missing the Avanzate row")
        advanced.tap()
        let corpusLink = corpus.descendants(matching: .any)["corpus.link"]
        XCTAssertTrue(corpusLink.waitForExistence(timeout: 10), "missing the Corpus reale row")
        corpusLink.tap()
        let run = corpus.descendants(matching: .any)["corpus.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10), "the Corpus reale screen did not open")
        run.tap()
        XCTAssertTrue(corpus.descendants(matching: .any)["corpus.status"].waitForExistence(timeout: 10),
                      "missing the status line")
        settle(seconds: 1.0)
        keep("65-corpus-reale-senza-file", corpus)
    }

    /// Recognition status card on Home (slice 4.5b) from the invented demo values (`recognition.demo`), over the
    /// invented demo library: running, then paused (with "Riprova ora"), then waiting for a retry time (4.5c, English).
    func testRecognitionStatus() {
        let running = launch(["library.demo": "1", "library.section": "tracks", "recognition.demo": "running",
                              "theme": "crema"])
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

        // Slice 4.5c: only deferred tracks left, the worker wakes up by itself (English strings).
        let waiting = launch(["library.demo": "1", "library.section": "tracks", "recognition.demo": "waiting"],
                             language: "en")
        XCTAssertTrue(waiting.descendants(matching: .any)["recognition.card"].waitForExistence(timeout: 10),
                      "missing the recognition card")
        settle(seconds: 0.5)
        keep("68-riconoscimento-in-attesa-inglese", waiting)
    }

    /// English: tab bar, Settings, theme names.
    func testEnglish() {
        let app = launch(language: "en")
        showSettings(app)
        keep("40-inglese-impostazioni", app)
    }
    /// The product player (slice 5.0) with a queue from the demo library (every demo track plays the synthetic tone):
    /// playing, the queue sheet, the largest text size and English. Without a queue: screenshot 03 of the smoke test.
    func testPlayerQueue() {
        let cases: [(String, String, String?)] = [
            ("70-player-coda", "it", nil),
            ("72-player-testo-grande", "it", "UICTContentSizeCategoryAccessibilityXXXL"),
            ("73-player-inglese", "en", nil),
        ]
        for (name, language, contentSize) in cases {
            let app = launch(["library.demo": "1", "library.section": "tracks"], language: language,
                             contentSize: contentSize)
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
        while !(play.waitForExistence(timeout: 2) && play.isHittable) && swipes < 12 {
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

    /// The disc by cover (slice 5.1, "Dalla copertina"): a vivid cover (coloured pressing), a white one (too
    /// little colour: classic black vinyl, the cover on the label), no cover (classic black, brand mark), an empty queue.
    func testDiscFromCover() {
        let cases: [(String, Int)] = [
            ("74-disco-copertina-vivace", 1),
            ("75-disco-copertina-bianca-nero", 4),
            ("76-disco-senza-copertina", 6),
        ]
        for (name, album) in cases {
            let app = launch(["library.demo": "1", "library.section": "albums", "disc.pressingMode": "cover"])
            playAlbum(app, id: album)
            keep(name, app)
            app.terminate()
        }
        let empty = launch(["library.demo": "empty", "disc.pressingMode": "cover"])
        openPlayer(empty)
        settle(seconds: 1.0)
        keep("77-disco-coda-vuota", empty)
    }

    /// The lyrics (slice 6.4) by demo album: 1 timed, 2 untimed, 3 instrumental, 4 none. The tone lasts 8 s, so the
    /// music is paused before the pictures.
    func testLyrics() {
        let cases: [(String, Int, String, String?)] = [
            ("143-testo-karaoke", 1, "it", nil),
            ("146-testo-semplice", 2, "it", nil),
            ("147-testo-strumentale", 3, "it", nil),
            ("148-testo-assente", 4, "it", nil),
            ("149-testo-grande", 1, "it", "UICTContentSizeCategoryAccessibilityXXXL"),
            ("150-testo-inglese", 4, "en", nil),
        ]
        for (name, album, language, contentSize) in cases {
            // The full screen hides its controls after 4 s: on a slow Simulator the tap on "Esci" came after 14 s and
            // only brought them back (run 51825324185).
            let app = launch(["library.demo": "1", "library.section": "albums", "disc.pressingMode": "cover",
                              "lyrics.demoControlsSeconds": "120"],
                             language: language, contentSize: contentSize)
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

    /// Impostazioni with the Giradischi section in the middle of the screen.
    private func showTurntable(_ app: XCUIApplication) {
        showSettings(app)
        scroll(app, to: app.descendants(matching: .any)["disc.pressing.mode"].firstMatch)
    }

    /// Impostazioni → Giradischi: cover mode (picker and footer), fixed colour (swatches), and at XXXL.
    func testTurntableSettings() {
        let cover = launch(["disc.pressingMode": "cover", "theme": "crema"])
        showTurntable(cover)
        keep("78-giradischi-copertina", cover)
        cover.terminate()

        let fixed = launch(["disc.pressingMode": "fixed.plum", "theme": "crema"])
        showTurntable(fixed)
        XCTAssertTrue(fixed.descendants(matching: .any)["disc.pressing.tint"].waitForExistence(timeout: 5),
                      "missing the colour swatches")
        keep("79-giradischi-colore-fisso", fixed)
        fixed.terminate()

        let large = launch(["disc.pressingMode": "fixed.plum"],
                           contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        showTurntable(large)
        // At XXXL the picker becomes hittable at the tab bar's edge: drag its row (from the left margin, outside the
        // card, so nothing is tapped) up to a fifth of the screen, which shows the row and the swatches.
        let picker = large.descendants(matching: .any)["disc.pressing.mode"]
        let top = large.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0))
        top.withOffset(CGVector(dx: 0, dy: picker.frame.minY))
            .press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: large.frame.height * 0.2)))
        settle(seconds: 0.8)
        keep("82-giradischi-testo-grande", large)
    }

    /// The splash at a cold launch, Italian and English, on its last frame (held), then dismissed by a tap.
    func testSplash() {
        for (name, language) in [("80-splash-italiano", "it"), ("81-splash-inglese", "en")] {
            let app = launch(language: language, splash: true)
            let splash = app.descendants(matching: .any)["splash"]
            XCTAssertTrue(splash.waitForExistence(timeout: 15), "splash shown at a cold launch")
            RunLoop.current.run(until: Date().addingTimeInterval(2.0))  // rings and wordmark settled
            keep(name, app)
            splash.tap()
            XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 5), "a tap dismisses the splash")
            app.terminate()
        }
    }

    // MARK: Slice 5.2: the mini-vinyl and the content

    /// Scrolls the Home track list to its end (the demo library is short: a few fast swipes).
    private func scrollToEnd(_ app: XCUIApplication) {
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        settle(seconds: 1.0)
    }

    /// Demo Home with the disc where `defaults` put it, scrolled to the last row: the row must be fully visible
    /// above the disc (bottom anchors), and the A-Z index must stop short of it.
    func testMiniClearanceBottom() {
        let cases: [(String, [String: String])] = [
            ("90-mini-basso-destra-fine-lista", ["shell.mini.x": "1", "shell.mini.y": "1"]),
            ("91-mini-basso-sinistra-fine-lista", ["shell.mini.x": "0", "shell.mini.y": "1"]),
        ]
        for (name, position) in cases {
            let app = launch(["library.demo": "1", "library.section": "tracks", "theme": "crema"]
                .merging(position) { (_: String, new: String) -> String in new })
            XCTAssertTrue(app.descendants(matching: .any)["library.tracks"].waitForExistence(timeout: 10),
                          "missing the track list")
            scrollToEnd(app)
            keep(name, app)
            app.terminate()
        }
    }

    /// The disc at the top (below the large title) on Home at rest, and on the Libreria album grid.
    func testMiniClearanceTop() {
        let home = launch(["library.demo": "1", "library.section": "tracks",
                           "shell.mini.x": "1", "shell.mini.y": "0"])
        settle(seconds: 0.8)
        keep("92-mini-alto-destra-home", home)
        home.terminate()

        let albums = launch(["library.demo": "1", "library.section": "albums",
                             "shell.mini.x": "0", "shell.mini.y": "0"])
        albums.buttons["tab.library"].tap()
        XCTAssertTrue(albums.descendants(matching: .any)["library.albums"].waitForExistence(timeout: 10),
                      "missing the album grid")
        settle(seconds: 0.8)
        keep("93-mini-alto-sinistra-album", albums)
    }

    /// Parked at each side edge (half a disc visible), over the track list.
    func testMiniParked() {
        let cases: [(String, [String: String])] = [
            ("94-mini-parcheggiato-destra",
             ["shell.mini.parked": "trailing", "shell.mini.x": "1", "shell.mini.y": "0.6"]),
            ("95-mini-parcheggiato-sinistra",
             ["shell.mini.parked": "leading", "shell.mini.x": "0", "shell.mini.y": "0.6"]),
        ]
        for (name, position) in cases {
            let app = launch(["library.demo": "1", "library.section": "tracks"]
                .merging(position) { (_: String, new: String) -> String in new })
            settle(seconds: 0.8)
            keep(name, app)
            app.terminate()
        }
    }

    /// Sizes S and L (the default M is in every other state), at the bottom right over the list end.
    func testMiniSizes() {
        for (name, size) in [("96-mini-piccolo", "small"), ("97-mini-grande", "large")] {
            let app = launch(["library.demo": "1", "library.section": "tracks", "shell.mini.size": size,
                              "shell.mini.x": "1", "shell.mini.y": "1"])
            scrollToEnd(app)
            keep(name, app)
            app.terminate()
        }
    }

    /// "Barra classica": with a track playing (bar with cover, title, artist, pause), with an empty queue, and the
    /// list end clear of the bar at XXXL.
    func testClassicBar() {
        let classic: [String: String] = ["shell.mini.style": "classicBar", "library.demo": "1"]
        let playing = launch(classic.merging(["library.section": "albums"]) { (_: String, new: String) -> String in new })
        playing.buttons["tab.library"].tap()
        XCTAssertTrue(playing.descendants(matching: .any)["library.albums"].waitForExistence(timeout: 10),
                      "missing the album grid")
        let tile = playing.descendants(matching: .any)["library.album.1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "missing the demo album")
        tile.tap()
        let play = playing.buttons["album.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "missing the album play button")
        play.tap()
        XCTAssertTrue(playing.descendants(matching: .any)["classicBar"].waitForExistence(timeout: 10),
                      "missing the classic bar")
        settle(seconds: 1.0)
        keep("98-barra-classica-in-riproduzione", playing)
        playing.terminate()

        let empty = launch(["shell.mini.style": "classicBar", "library.demo": "empty", "library.section": "tracks"])
        XCTAssertTrue(empty.descendants(matching: .any)["classicBar"].waitForExistence(timeout: 10),
                      "missing the classic bar")
        settle(seconds: 0.5)
        keep("99-barra-classica-vuota", empty)
        empty.terminate()

        let large = launch(classic.merging(["library.section": "tracks"]) { (_: String, new: String) -> String in new },
                           contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        scrollToEnd(large)
        keep("100-barra-classica-testo-grande", large)
    }

    /// Search with the keyboard up and the disc at the bottom right (the disc hides while typing), then the results
    /// with the keyboard dismissed: last result clear of the disc.
    func testMiniSearch() {
        let app = launch(["library.demo": "1", "library.section": "tracks",
                          "shell.mini.x": "1", "shell.mini.y": "1"])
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
        app.swipeUp(velocity: .fast)  // `scrollDismissesKeyboard(.immediately)`: the keyboard goes, the disc returns
        settle(seconds: 1.0)
        keep("102-mini-ricerca-risultati", app)
    }

    /// Impostazioni → Giradischi → Mini-player: style and size (S/M/L), and with the classic bar chosen (size
    /// disabled).
    func testMiniPlayerSettings() {
        for (name, style) in [("103-mini-player-impostazioni-vinile", "vinyl"),
                              ("104-mini-player-impostazioni-barra", "classicBar")] {
            let app = launch(["shell.mini.style": style, "theme": "crema", "disc.pressingMode": "fixed.plum"])
            showTurntable(app)
            let styleRow = app.descendants(matching: .any)["mini.style"]
            var swipes = 0
            while !(styleRow.exists && styleRow.isHittable) && swipes < 12 {
                app.swipeUp()
                swipes += 1
            }
            settle(seconds: 0.5)
            keep(name, app)
            app.terminate()
        }
    }

    /// The quick actions (slice 5.3a: five): a press released without moving keeps them open. Bottom corner, parked
    /// at an edge, and a top corner.
    func testQuickActions() {
        let cases: [(String, [String: String])] = [
            ("110-azioni-rapide-angolo-basso", ["shell.mini.x": "1", "shell.mini.y": "1"]),
            ("111-azioni-rapide-parcheggiato",
             ["shell.mini.parked": "trailing", "shell.mini.x": "1", "shell.mini.y": "0.6"]),
            ("112-azioni-rapide-angolo-alto", ["shell.mini.x": "0", "shell.mini.y": "0"]),
        ]
        for (name, position) in cases {
            let app = launch(["library.demo": "1", "library.section": "tracks"]
                .merging(position) { (_: String, new: String) -> String in new })
            let shuffle = app.descendants(matching: .any)["home.shuffle"]
            XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
            shuffle.tap()
            settle(seconds: 1.0)
            let mini = app.descendants(matching: .any)["miniVinyl"]
            XCTAssertTrue(mini.waitForExistence(timeout: 10), "missing mini-vinyl")
            mini.press(forDuration: 1.0)
            XCTAssertTrue(app.buttons["miniVinyl.quick.like"].waitForExistence(timeout: 5),
                          "the quick actions did not open")
            settle(seconds: 0.6)
            keep(name, app)
            app.terminate()
        }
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
        settle(seconds: 0.3)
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
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"), object: app.buttons["tab.home"])
        let reduced = XCTWaiter.wait(for: [shown], timeout: 10)
        settle(seconds: 0.5)
        keep("116-riga-che-piace", app)
        XCTAssertEqual(reduced, .completed, "the player did not reduce after the sheet")
    }

    /// The track's items of the player's menu (slice 5.5): the menu with the AirPlay button in the row below, the info
    /// sheet, then Libreria on the track's album and on its artist. The share sheet belongs to the system: only opened.
    func testPlayerTrackMenu() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds: the track must not change
        XCTAssertTrue(app.descendants(matching: .any)["player.airplay"].firstMatch.exists, "missing the AirPlay button")
        openTrackMenu(app)
        settle(seconds: 0.8)
        keep("132-player-menu", app)
        app.buttons["player.menu.info"].tap()
        XCTAssertTrue(app.buttons["track.info.done"].waitForExistence(timeout: 10), "the info sheet did not open")
        app.swipeUp()
        settle(seconds: 1.0)
        keep("133-info-brano", app)
        app.buttons["track.info.done"].tap()
        waitUntilGone(app.buttons["track.info.done"])

        openTrackMenu(app)
        app.buttons["player.menu.album"].tap()
        let album = app.descendants(matching: .any)["album.detail"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10), "the album page did not open")
        waitUntilHittable(app.buttons["tab.library"])
        settle()
        keep("134-vai-all-album", app)

        openPlayer(app)
        settle(seconds: 1.0)
        openTrackMenu(app)
        app.buttons["player.menu.artist"].tap()
        let artist = app.descendants(matching: .any)["artist.detail"].firstMatch
        XCTAssertTrue(artist.waitForExistence(timeout: 10), "the artist page did not open")
        waitUntilHittable(app.buttons["tab.library"])
        XCTAssertFalse(album.exists, "the artist page replaces the album page")
        settle()
        keep("135-vai-all-artista", app)

        openPlayer(app)
        settle(seconds: 1.0)
        openTrackMenu(app)
        app.buttons["player.menu.share"].tap()
        settle(seconds: 3.0)
        keep("136-condividi", app)
    }

    /// "Modifica dati" (slice 6.6): from a long press on a row, with a second artist added, then from the player's menu.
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

        app.buttons["tab.home"].tap()
        shuffle.tap()
        openPlayer(app)
        settle(seconds: 1.0)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds: the track must not change
        openTrackMenu(app)
        app.buttons["player.menu.edit"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the form did not open from the player")
        app.buttons["track.edit.cancel"].tap()
        waitUntilGone(save)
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
        for identifier in shown {
            XCTAssertFalse(
                app.buttons[identifier.replacingOccurrences(of: "select", with: "track")].exists, "still in the list")
        }
    }

    /// The track on the disc, from the player's menu: the question shows over the player, then the next track is there.
    func testDeleteFromPlayer() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds: the track must not change
        let title = app.descendants(matching: .any)["player.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the player shows no track")
        let before = title.label
        openTrackMenu(app)
        settle(seconds: 0.8)
        let item = app.buttons["player.menu.delete"]
        var swipes = 0
        while !(item.exists && item.isHittable) && swipes < 6 {
            app.swipeUp()
            settle(seconds: 0.5)
            swipes += 1
        }
        XCTAssertTrue(item.exists && item.isHittable, "the deletion cannot be reached")
        keep("235-player-menu-elimina", app)
        item.tap()
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10), "nothing was asked over the player")
        settle(seconds: 0.8)
        keep("236-elimina-dal-player", app)
        question.buttons["Elimina"].tap()
        waitUntilGone(question)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, "the deleted track is still on the disc")
        keep("237-dopo-elimina-dal-player", app)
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

    /// The form at the largest text size, in English.
    func testTrackEditLargeText() {
        let app = launch(["library.demo": "1", "library.section": "tracks"], language: "en",
                         contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        shuffle.tap()
        openPlayer(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.title"].waitForExistence(timeout: 10),
                      "the player shows no track")
        app.buttons["player.playPause"].tap()
        openTrackMenu(app)
        let edit = app.buttons["player.menu.edit"]
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(app.textFields["track.edit.title"].waitForExistence(timeout: 10), "the form did not open")
        settle(seconds: 1.0)
        keep("156-modifica-dati-testo-grande", app)
    }

    // MARK: Slices 7.1-7.2: the playlists

    /// Libreria → Playlist, with the demo's automatic lists and its two manual ones.
    private func launchPlaylists(language: String = "it", contentSize: String? = nil) -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "playlists"], language: language,
                         contentSize: contentSize)
        app.buttons["tab.library"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.auto.recentlyPlayed"].firstMatch
            .waitForExistence(timeout: 10), "missing the automatic playlists")
        settle(seconds: 1.0)
        return app
    }

    /// The section, then an automatic page.
    func testAutomaticPlaylists() {
        let app = launchPlaylists()
        XCTAssertTrue(app.descendants(matching: .any)["library.auto.favorites"].firstMatch.exists,
                      "a list without tracks stays visible")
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
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no confirmation")
        confirm.tap()
        waitUntilGone(app.descendants(matching: .any)["playlist.header"].firstMatch)
        XCTAssertFalse(row.exists, "the playlist is still in the list")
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

    func testPlaylistsLargeText() {
        let app = launchPlaylists(language: "en", contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        keep("162-playlist-testo-grande", app)
    }

    /// The info sheet at the largest text size, in English.
    func testTrackInfoLargeText() {
        let app = launch(["library.demo": "1", "library.section": "tracks"], language: "en",
                         contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        // Not from an album page: at this size its play button is below the cover, off screen.
        let shuffle = app.descendants(matching: .any)["home.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "missing the shuffle button")
        shuffle.tap()
        openPlayer(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.title"].waitForExistence(timeout: 10),
                      "the player shows no track")
        app.buttons["player.playPause"].tap()
        openTrackMenu(app)
        settle(seconds: 0.8)
        keep("137-player-menu-testo-grande", app)
        let info = app.buttons["player.menu.info"]
        if !info.isHittable { app.swipeUp() }
        info.tap()
        XCTAssertTrue(app.buttons["track.info.done"].waitForExistence(timeout: 10), "the info sheet did not open")
        settle(seconds: 1.0)
        keep("138-info-brano-testo-grande", app)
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

    private func openTrackMenu(_ app: XCUIApplication) {
        app.descendants(matching: .any)["player.menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["player.menu.info"].waitForExistence(timeout: 10), "the player's menu did not open")
    }

    private func waitUntilGone(_ element: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "still on screen")
        settle(seconds: 1.0)  // a touch during the dismissal is swallowed
    }

    private func waitUntilHittable(_ element: XCUIElement) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 10), .completed, "the player did not close")
    }

    /// Impostazioni → Schermata di blocco.
    func testLockScreenSettings() {
        let app = launch(["theme": "crema", "lockscreen.buttons": "seconds"])
        showSettings(app)
        let picker = app.descendants(matching: .any)["lockscreen.buttons"]
        var swipes = 0
        while !(picker.exists && picker.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(picker.exists, "missing the lock-screen buttons setting")
        settle(seconds: 0.5)
        keep("117-schermata-di-blocco", app)
    }

    // MARK: Slices 7.3-7.4: the statistics, the even volume, the motor, the speed

    /// Impostazioni → Statistiche, with the demo's invented history.
    private func launchStatistics(language: String = "it", contentSize: String? = nil) -> XCUIApplication {
        let app = launch(["library.demo": "1", "library.section": "tracks", "theme": "crema"], language: language,
                         contentSize: contentSize)
        showSettings(app)
        let row = app.descendants(matching: .any)["settings.statistics"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing the Statistiche row")
        row.tap()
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
        for _ in 0..<12 where !(all.exists && all.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(all.exists, "the ranking has more than five tracks")
        settle(seconds: 0.5)
        keep("164-statistiche-classifiche", app)
        XCTAssertFalse(app.buttons["statistics.track.60"].exists, "only five before «Mostra tutti»")
        all.tap()
        let artist = app.descendants(matching: .any)["statistics.artist.2"].firstMatch
        for _ in 0..<12 where !(artist.exists && artist.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(artist.exists, "missing the artists' ranking")
        artist.tap()
        XCTAssertTrue(app.descendants(matching: .any)["artist.header"].firstMatch.waitForExistence(timeout: 10),
                      "the artist page did not open")
    }

    /// The record of the year under the year's chart, and its postcard.
    func testYearRecordAndPostcard() {
        let app = launchStatistics()
        app.buttons["Anno"].firstMatch.tap()
        settle(seconds: 1.0)
        let make = app.buttons["year.record.postcard"]
        for _ in 0..<12 where !(make.exists && make.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(make.exists, "missing the record of the year")
        settle(seconds: 2.0)  // drawn off the main thread
        keep("169-disco-dell-anno", app)
        make.tap()
        let share = app.buttons["postcard.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "the postcard did not open")
        settle(seconds: 2.0)
        XCTAssertTrue(share.isEnabled, "the postcard was not drawn")
        keep("170-cartolina-anno", app)
        app.buttons["postcard.close"].tap()
        waitUntilGone(share)
    }

    func testTrackPostcard() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        openTrackMenu(app)
        app.buttons["player.menu.postcard"].tap()
        let field = app.textFields["postcard.message"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the postcard did not open")
        settle(seconds: 2.0)
        field.tap()
        field.typeText("Ascoltala stasera\n")
        settle(seconds: 1.0)
        keep("171-cartolina-brano", app)
    }

    func testStatisticsLargeText() {
        let app = launchStatistics(language: "en", contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        keep("165-statistiche-testo-grande", app)
    }

    /// Impostazioni → Suono with the even volume on (launch argument: this run only).
    func testEvenVolumeSetting() {
        let app = launch(["theme": "crema", "sound.evenVolume": "YES"])
        showSettings(app)
        scroll(app, to: app.switches["sound.evenVolume"].firstMatch)
        keep("166-volume-uniforme", app)
    }

    func testMotorSettings() {
        let app = launch(["theme": "crema", "disc.pressingMode": "cover"])
        showSettings(app)
        // The upper of the two: looking for the switch could push the brake, above it, out of the screen.
        scroll(app, to: app.sliders["turntable.brake"].firstMatch)
        XCTAssertTrue(app.switches["turntable.slip"].exists, "missing the slip mode")
        keep("167-giradischi-motore", app)
    }

    /// A record played 200 times (I-05), against the clean one of the other screenshots.
    func testPatina() {
        let app = launch(["library.demo": "1", "library.section": "albums", "disc.patinaDemoListens": "200"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()
        settle(seconds: 1.5)
        keep("172-patina", app)
    }

    // MARK: Slice 7.5: space, sources, language, restore notice

    func testStorageAndCredits() {
        let app = launch(["theme": "crema"])
        showSettings(app)
        let storage = app.descendants(matching: .any)["settings.storage"].firstMatch
        scroll(app, to: app.buttons["settings.language"].firstMatch)
        scroll(app, to: storage)
        storage.tap()
        XCTAssertTrue(app.descendants(matching: .any)["storage.total"].firstMatch.waitForExistence(timeout: 10),
                      "the space was not measured")
        settle(seconds: 0.5)
        keep("173-spazio", app)
        app.navigationBars.buttons.firstMatch.tap()
        let credits = app.descendants(matching: .any)["settings.credits"].firstMatch
        XCTAssertTrue(credits.waitForExistence(timeout: 5), "missing the sources")
        scroll(app, to: credits)
        credits.tap()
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

    /// Scrolls Impostazioni from the left margin: a swipe from the middle could start on a slider and move it.
    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        func drag() {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        var drags = 0
        while !(element.exists && element.isHittable) && drags < 16 {
            drag()
            drags += 1
        }
        XCTAssertTrue(element.exists, "missing the setting")
        // At the bottom edge it counts as hittable, but what comes after it is not on screen (nor made by the list) yet.
        if element.frame.midY > app.frame.height * 0.6 { drag() }
        settle(seconds: 0.8)
    }

    /// The speed from the player's menu: the sign beside the title, which also takes it back to 1.
    func testPlayerSpeed() {
        let app = launch(["library.demo": "1", "library.section": "albums"])
        playAlbum(app, id: 1)
        app.buttons["player.playPause"].tap()  // the demo tracks last a few seconds: the track must not change
        openTrackMenu(app)
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Velocità'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "missing the speed in the menu")
        menu.tap()
        let faster = app.buttons.matching(NSPredicate(format: "label CONTAINS '1,25'")).firstMatch
        XCTAssertTrue(faster.waitForExistence(timeout: 5), "the speeds did not open")
        faster.tap()
        let sign = app.buttons["player.speed"]
        XCTAssertTrue(sign.waitForExistence(timeout: 5), "nothing shows the speed")
        XCTAssertEqual(sign.label, "Velocità 1,25")
        settle(seconds: 1.0)
        keep("168-player-velocita", app)
        sign.tap()
        waitUntilGone(sign)
    }

    // MARK: Slice 5.3b: the equalizer and the Suono section

    /// An equalizer switched on with the "Vinile caldo" preset and the automatic preamp ("()" = an empty list),
    /// whatever another test stored (launch arguments win over `UserDefaults`).
    private let equalizerOn: [String: String] = [
        "sound.eq.enabled": "YES", "sound.eq.preset": "warmVinyl", "sound.eq.preamp": "()",
    ]

    /// Impostazioni scrolled until the "Suono" section's equalizer row is hittable.
    private func showSound(_ app: XCUIApplication) -> XCUIElement {
        showSettings(app)
        let row = app.descendants(matching: .any)["sound.equalizer"]
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.exists, "missing the Equalizzatore row")
        return row
    }

    /// Impostazioni → Suono → Equalizzatore, waiting for the screen.
    private func openEqualizer(_ app: XCUIApplication) {
        let row = showSound(app)
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["eq.band.0"].waitForExistence(timeout: 10),
                      "the equalizer did not open")
        settle(seconds: 0.8)
    }

    /// The equalizer in the light theme (Crema) and the dark one (Notte), with a preset on.
    func testEqualizerThemes() {
        for (name, theme) in [("118-equalizzatore-chiaro", "crema"), ("119-equalizzatore-scuro", "notte")] {
            let app = launch(equalizerOn.merging(["theme": theme]) { (_: String, new: String) -> String in new })
            openEqualizer(app)
            keep(name, app)
            app.terminate()
        }
    }

    /// The largest text size: the sliders scroll sideways.
    func testEqualizerLargeText() {
        let app = launch(equalizerOn, contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openEqualizer(app)
        keep("120-equalizzatore-testo-grande", app)
    }

    /// English strings, and the bottom of the screen (preamp, "Restore") once the manual preamp is chosen.
    func testEqualizerEnglish() {
        let app = launch(equalizerOn.merging(["theme": "crema"]) { (_: String, new: String) -> String in new },
                         language: "en")
        openEqualizer(app)
        keep("121-equalizzatore-inglese", app)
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
        keep("122-equalizzatore-inglese-preamp", app)
    }

    /// Impostazioni → Suono: the crossfade at 3 s and the equalizer row showing the preset.
    func testSoundSection() {
        let app = launch(equalizerOn.merging(["theme": "crema"]) { (_: String, new: String) -> String in new })
        _ = showSound(app)
        let slider = app.sliders["sound.crossfade"]
        if slider.exists && slider.isHittable { slider.adjust(toNormalizedSliderPosition: 0.25) }
        settle(seconds: 0.5)
        keep("123-suono-impostazioni", app)
    }

    // MARK: Slice 8.1: Scopri (invented records, no network)

    private func launchDiscover(_ demo: String = "1", theme: String = "notte", language: String = "it",
                                contentSize: String? = nil, download: String = "fast") -> XCUIApplication {
        let app = launch(["discover.demo": demo, "discover.demoDownload": download, "theme": theme,
                          "shell.mini.x": "0", "shell.mini.y": "0"],
                         language: language, contentSize: contentSize)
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
        for _ in 0..<12 where !(target.exists && target.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(target.exists, "missing \(identifier)")
        settle(seconds: 0.5)
        target.tap()
    }

    private func drawOne(_ app: XCUIApplication) {
        reach(app, "discover.draw")
        XCTAssertTrue(element(app, "discover.drawn").waitForExistence(timeout: 10), "nothing was drawn")
        settle(seconds: 1.0)
    }

    func testDiscover() {
        for (first, theme) in [(140, "notte"), (145, "crema")] {
            let app = launchDiscover(theme: theme)
            XCTAssertTrue(element(app, "discover.draw").waitForExistence(timeout: 10), "missing the draw button")
            keep("\(first)-scopri-\(theme)", app)
            drawOne(app)
            keep("\(first + 1)-scopri-pescato-\(theme)", app)
            reach(app, "discover.shelf.jazz")
            XCTAssertTrue(element(app, "discover.record.demo-record-01").waitForExistence(timeout: 10),
                          "the shelf is empty")
            settle(seconds: 1.0)
            keep("\(first + 2)-scopri-scaffale-\(theme)", app)
            reach(app, "discover.record.demo-record-01")
            XCTAssertTrue(element(app, "discover.license").waitForExistence(timeout: 10), "missing the licence")
            settle(seconds: 1.0)
            keep("\(first + 3)-scopri-disco-\(theme)", app)
            let source = element(app, "discover.source")
            for _ in 0..<8 where !(source.exists && source.isHittable) { app.swipeUp() }
            XCTAssertTrue(source.exists, "missing the link to the item")
            keep("\(first == 140 ? 181 : 182)-scopri-licenza-\(theme)", app)
            app.terminate()

            let search = launchDiscover(theme: theme)
            let field = search.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "missing the search field")
            field.tap()
            let focused = search.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            XCTAssertTrue(focused.waitForExistence(timeout: 10), "the search field did not take the focus")
            focused.typeText("faro\n")
            XCTAssertTrue(element(search, "discover.record.demo-record-01").waitForExistence(timeout: 10),
                          "missing the results")
            settle(seconds: 1.0)
            keep("\(first + 4)-scopri-risultati-\(theme)", search)
            search.terminate()
        }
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

        let off = launchDiscover("off")
        XCTAssertTrue(element(off, "discover.enable").waitForExistence(timeout: 10), "missing the switch-on button")
        keep("153-scopri-spento", off)
    }

    func testDiscoverLargeText() {
        let app = launchDiscover(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        drawOne(app)
        keep("176-scopri-testo-grande", app)
        reach(app, "discover.drawn")
        XCTAssertTrue(element(app, "discover.page").waitForExistence(timeout: 10), "the record did not open")
        settle(seconds: 1.0)
        keep("177-scopri-disco-testo-grande", app)
        let source = element(app, "discover.source")
        for _ in 0..<20 where !(source.exists && source.isHittable) { app.swipeUp() }
        XCTAssertTrue(source.exists, "missing the link to the item")
        keep("180-scopri-licenza-testo-grande", app)
    }

    func testDiscoverEnglish() {
        let app = launchDiscover(theme: "crema", language: "en")
        drawOne(app)
        keep("178-scopri-inglese", app)
        reach(app, "discover.drawn")
        XCTAssertTrue(element(app, "discover.page").waitForExistence(timeout: 10), "the record did not open")
        settle(seconds: 1.0)
        keep("179-scopri-disco-inglese", app)
    }

    // MARK: Listening to a record of "Scopri" (slice 8.2)

    /// Draws a record and opens its page. `download`: see `GuestDemoFetcher`.
    private func openRecord(_ download: String = "fast", theme: String = "notte", language: String = "it",
                            contentSize: String? = nil) -> XCUIApplication {
        let app = launchDiscover(theme: theme, language: language, contentSize: contentSize, download: download)
        drawOne(app)
        reach(app, "discover.drawn")
        XCTAssertTrue(element(app, "discover.listen").waitForExistence(timeout: 10), "missing \"Ascolta\"")
        settle(seconds: 1.0)
        return app
    }

    private func waitForMini(_ app: XCUIApplication, _ value: String) {
        let mini = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'miniVinyl' AND value CONTAINS[c] %@", value)).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "the mini-vinyl does not say \(value)")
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
        element(app, "player.menu").tap()
        XCTAssertTrue(app.buttons["player.menu.record"].waitForExistence(timeout: 10), "missing \"Vai al disco\"")
        settle(seconds: 0.8)
        XCTAssertFalse(app.buttons["player.menu.info"].exists, "a guest has no data to edit")
        keep("185-player-ospite-menu", app)
        app.buttons["player.menu.record"].tap()
        waitUntilHittable(app.buttons["tab.discover"])
        XCTAssertTrue(element(app, "discover.listen").waitForExistence(timeout: 10), "the record did not open")
        app.terminate()

        let light = openRecord(theme: "crema")
        reach(light, "discover.track.2")
        waitForMini(light, "in riproduzione")
        keep("186-scopri-ascolto-crema", light)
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

        let broken = openRecord("broken", theme: "crema")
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
        let app = launch(["library.demo": "1", "library.section": "tracks", "discover.demoDownload": "slow",
                          "shell.mini.x": "0", "shell.mini.y": "0"])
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

    func testDiscoverWaitingLargeText() {
        let app = openRecord("late", contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        reach(app, "discover.listen")
        XCTAssertTrue(element(app, "discover.listen.another").waitForExistence(timeout: 10), "no other record is offered")
        settle(seconds: 0.5)
        keep("193-scopri-attesa-testo-grande", app)
        openPlayer(app)
        settle(seconds: 1.0)
        keep("194-player-attesa-testo-grande", app)
        app.terminate()

        let english = openRecord("late", language: "en")
        element(english, "discover.listen").tap()
        XCTAssertTrue(element(english, "discover.listen.another").waitForExistence(timeout: 10), "no other record")
        settle(seconds: 0.5)
        keep("195-scopri-attesa-inglese", english)
    }

    // MARK: Adding a record to the library (slice 8.3)

    private func openToKeep(_ extra: [String: String], language: String = "it",
                            contentSize: String? = nil) -> XCUIApplication {
        var arguments = ["library.demo": "1", "library.section": "tracks", "shell.mini.x": "0", "shell.mini.y": "0"]
        arguments.merge(extra) { _, new in new }
        let app = launch(arguments, language: language, contentSize: contentSize)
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
        XCTAssertTrue(element(app, "discover.keep.done").waitForExistence(timeout: 40), "the record is not in the library")
        settle(seconds: 0.5)
        keep("197-scopri-in-libreria", app)
        reach(app, "discover.listen")
        waitForMini(app, "in riproduzione")
        reach(app, "discover.keep.album")
        XCTAssertTrue(element(app, "album.detail").waitForExistence(timeout: 10), "the album did not open")
        let source = element(app, "album.origin.source")
        for _ in 0..<8 where !(source.exists && source.isHittable) { app.swipeUp() }
        XCTAssertTrue(source.exists, "the album does not say where it comes from")
        settle(seconds: 0.5)
        keep("198-album-da-scopri", app)
    }

    func testDiscoverKeepStates() {
        let half = openToKeep(["discover.demoDownload": "half", "theme": "crema"])
        reach(half, "discover.keep")
        let third = half.staticTexts.matching(
            NSPredicate(format: "identifier == 'discover.keep.status' AND label CONTAINS '3'")).firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 20), "the third track is not on its way")
        settle(seconds: 1.0)
        keep("199-scopri-aggiungo", half)
        reach(half, "discover.keep.cancel")
        XCTAssertTrue(element(half, "discover.keep").waitForExistence(timeout: 10), "it was not given up")
        half.terminate()

        let metered = openToKeep(["discover.demoMetered": "1"])
        reach(metered, "discover.keep")
        let wait = metered.alerts.buttons["Aspetta il Wi-Fi"]
        XCTAssertTrue(wait.waitForExistence(timeout: 10), "a cellular network is not asked about")
        settle(seconds: 0.8)
        keep("200-scopri-aggiungi-cellulare", metered)
        wait.tap()
        XCTAssertTrue(element(metered, "discover.keep.metered").waitForExistence(timeout: 10), "it does not wait")
        settle(seconds: 0.5)
        keep("201-scopri-aspetta-wifi", metered)
        metered.terminate()

        let large = openToKeep(["discover.demoDownload": "half"], language: "en",
                               contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        reach(large, "discover.keep")
        XCTAssertTrue(element(large, "discover.keep.status").waitForExistence(timeout: 10), "nothing says how far it is")
        settle(seconds: 1.0)
        keep("202-scopri-aggiungo-testo-grande-inglese", large)
    }
}
