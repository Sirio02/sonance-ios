import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// Lyrics on synthetic LRCLIB answers (every name and line is invented).
final class LyricsProviderTests: XCTestCase {
    private struct Record: Encodable {
        var id: Int = 1
        var trackName: String = "Lanterna"
        var artistName: String = "Banda Uno"
        var duration: Double? = 200
        var instrumental: Bool = false
        var plainLyrics: String? = nil
        var syncedLyrics: String? = nil
    }

    private let lrc: String = "[00:01.00]il faro gira\n[00:05.00]"

    private func json(_ record: Record) -> String {
        return String(decoding: (try? JSONEncoder().encode(record)) ?? Data(), as: UTF8.self)
    }

    private func list(_ records: [Record]) -> String {
        return String(decoding: (try? JSONEncoder().encode(records)) ?? Data(), as: UTF8.self)
    }

    private func provider(_ fake: FakeTransport) -> LyricsProvider {
        return LyricsProvider(
            queue: ProviderQueue(version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced))
    }

    private func lookup(
        _ fake: FakeTransport, title: String = "Lanterna", version: String? = nil, artist: String = "Banda Uno",
        guests: [String] = [], album: String? = "Porto", durationMs: Int? = 200_000
    ) async -> LyricsLookupOutcome {
        return await provider(fake).lookup(
            title: title, version: version, artists: [artist] + guests, album: album, durationMs: durationMs,
            priority: .visible)
    }

    /// The answer of a lookup that goes straight to the search.
    private func searched(
        _ records: [Record], title: String = "Lanterna", version: String? = nil, durationMs: Int? = 200_000
    ) async -> LyricsLookupOutcome {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/search?", [.json(list(records))])
        return await lookup(fake, title: title, version: version, album: nil, durationMs: durationMs)
    }

    func testTheExactSignatureIsAskedFirstAndTrusted() async {
        let fake: FakeTransport = FakeTransport()
        let other: Record = Record(
            trackName: "Altro nome", artistName: "Altra banda", duration: 999, plainLyrics: "il faro",
            syncedLyrics: lrc)
        await fake.stub("/api/get?", [.json(json(other))])
        let outcome: LyricsLookupOutcome = await lookup(fake, durationMs: 200_500)
        XCTAssertEqual(outcome, .synced(lrc: lrc, plain: "il faro"))
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1)
        XCTAssertTrue(urls[0].hasPrefix("https://lrclib.net/api/get?"))
        XCTAssertEqual(TestSupport.queryValue("track_name", in: urls[0]), "Lanterna")
        XCTAssertEqual(TestSupport.queryValue("artist_name", in: urls[0]), "Banda Uno")
        XCTAssertEqual(TestSupport.queryValue("album_name", in: urls[0]), "Porto")
        XCTAssertEqual(TestSupport.queryValue("duration", in: urls[0]), "201", "whole seconds, rounded")
    }

    func testNamesAreSentAsShownAndStrictlyEncoded() async {
        let fake: FakeTransport = FakeTransport()
        _ = await lookup(fake, title: "Più Sale + Pepe (Live)", artist: "Uno & Due", album: "A=B?#")
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls[0].contains("track_name=Pi%C3%B9%20Sale%20%2B%20Pepe%20%28Live%29&"), urls[0])
        XCTAssertTrue(urls[0].contains("artist_name=Uno%20%26%20Due&"), urls[0])
        XCTAssertTrue(urls[0].contains("album_name=A%3DB%3F%23&"), urls[0])
        XCTAssertTrue(urls[1].hasPrefix("https://lrclib.net/api/search?"))
        XCTAssertEqual(TestSupport.queryValue("track_name", in: urls[1]), "Più Sale + Pepe (Live)")
        XCTAssertEqual(TestSupport.queryValue("artist_name", in: urls[1]), "Uno & Due")
    }

    func testA404FallsBackToTheSearch() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/get?", [.code(404)])
        await fake.stub("/api/search?", [.json(list([Record(plainLyrics: "il faro")]))])
        let outcome: LyricsLookupOutcome = await lookup(fake)
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testWithoutAlbumOrDurationOnlyTheSearchRuns() async {
        let cases: [(album: String?, durationMs: Int?)] = [
            (nil, 200_000), ("  ", 200_000), ("Porto", nil), ("Porto", 0), ("Porto", Int.max),
        ]
        for each in cases {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("/api/search?", [.json("[]")])
            let outcome: LyricsLookupOutcome = await lookup(fake, album: each.album, durationMs: each.durationMs)
            XCTAssertEqual(outcome, .notFound)
            let urls: [String] = await fake.urls()
            XCTAssertEqual(urls.count, each.durationMs == 200_000 ? 2 : 1, "the last search needs our length")
            XCTAssertTrue(urls.allSatisfy { (url: String) -> Bool in url.contains("/api/search?") })
        }
    }

    func testBlankNamesAskNothing() async {
        let fake: FakeTransport = FakeTransport()
        let noTitle: LyricsLookupOutcome = await lookup(fake, title: "  ")
        let noArtist: LyricsLookupOutcome = await lookup(fake, artist: "")
        XCTAssertEqual(noTitle, .notFound)
        XCTAssertEqual(noArtist, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testTheSearchKeepsOnlyTheSameTitleArtistAndLength() async {
        let wrong: [Record] = [
            Record(trackName: "Lanterna (ripresa)", plainLyrics: "a"),
            Record(artistName: "Banda Due", plainLyrics: "b"),
            Record(artistName: "Banda Uno & Ada", duration: 203.5, plainLyrics: "c"),
        ]
        let none: LyricsLookupOutcome = await searched(wrong)
        XCTAssertEqual(none, .notFound)
        let right: Record = Record(
            id: 9, trackName: "LANTERNA (feat. Neon Corsari)", artistName: "banda  uno", duration: 203,
            plainLyrics: "il faro")
        let found: LyricsLookupOutcome = await searched(wrong + [right])
        XCTAssertEqual(found, .plain("il faro", isFinal: true))
    }

    /// Another cut of the song: its words, never its times, and only when nothing has our length.
    func testAnotherLengthLendsItsWordsOnly() async {
        let longer: Record = Record(id: 1, duration: 206, plainLyrics: "il faro", syncedLyrics: lrc)
        let words: LyricsLookupOutcome = await searched([longer])
        XCTAssertEqual(words, .plain("il faro", isFinal: true))
        let fitting: Record = Record(id: 2, duration: 202, plainLyrics: "il molo")
        let best: LyricsLookupOutcome = await searched([longer, fitting])
        XCTAssertEqual(best, .plain("il molo", isFinal: true))
        let intro: LyricsLookupOutcome = await searched([Record(duration: 300, plainLyrics: "il faro")])
        XCTAssertEqual(intro, .notFound, "too far: another piece of the same name")
        let twin: Record = Record(id: 3, duration: 195, plainLyrics: "Il faro!")
        let agreed: LyricsLookupOutcome = await searched([longer, twin])
        XCTAssertEqual(agreed, .plain("Il faro!", isFinal: true), "the closest one")
        let stranger: Record = Record(id: 4, duration: 194, plainLyrics: "vento sul molo")
        let split: LyricsLookupOutcome = await searched([longer, stranger])
        XCTAssertEqual(split, .notFound, "two songs of the same name: no telling which")
        let timesOnly: LyricsLookupOutcome = await searched([Record(duration: 206, syncedLyrics: lrc)])
        XCTAssertEqual(timesOnly, .notFound)
        let backing: LyricsLookupOutcome = await searched([Record(duration: 206, instrumental: true)])
        XCTAssertEqual(backing, .notFound)
    }

    /// The first search is by the first artist and finds nothing; the answer of the last one, and what it asked.
    private func lastSearch(
        _ records: [Record], title: String = "Lanterna", version: String? = nil, artist: String = "Banda Uno",
        guests: [String] = []
    ) async -> (outcome: LyricsLookupOutcome, url: String) {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/search?", [.json("[]"), .json(list(records))])
        let outcome: LyricsLookupOutcome = await lookup(
            fake, title: title, version: version, artist: artist, guests: guests, album: nil)
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 2)
        return (outcome, urls.last ?? "")
    }

    func testTheSecondArtistFindsAFirstOneUnderAnotherName() async {
        let record: Record = Record(artistName: "Banda, Ada", syncedLyrics: lrc)
        let found = await lastSearch([record], guests: ["Ada", "Orsa"])
        XCTAssertEqual(found.outcome, .synced(lrc: lrc, plain: nil))
        XCTAssertEqual(TestSupport.queryValue("artist_name", in: found.url), "Ada")
        var other: Record = record
        other.duration = 206
        other.plainLyrics = "il faro"
        let far = await lastSearch([other], guests: ["Ada"])
        XCTAssertEqual(far.outcome, .notFound, "a doubtful artist needs our length, for the words too")
    }

    func testAShorterOrLongerNameNeedsOurLength() async {
        for name: String in ["Banda", "Banda Uno Quartet", "Banda feat. Orsa"] {
            let found = await lastSearch([Record(artistName: name, syncedLyrics: lrc)])
            XCTAssertEqual(found.outcome, .synced(lrc: lrc, plain: nil), name)
            XCTAssertFalse(found.url.contains("artist_name"), "the title alone")
            let far = await lastSearch([Record(artistName: name, duration: 206, plainLyrics: "x", syncedLyrics: lrc)])
            XCTAssertEqual(far.outcome, .notFound, name)
        }
        for name: String in ["Banda Due", "Bandana", "Uno", "Orsa"] {
            let other = await lastSearch([Record(artistName: name, syncedLyrics: lrc)])
            XCTAssertEqual(other.outcome, .notFound, name)
        }
    }

    func testAVersionInTheTitleBorrowsTheWordsOfTheOriginal() async {
        let original: Record = Record(plainLyrics: "il faro", syncedLyrics: lrc)
        let found = await lastSearch([original], title: "Lanterna (Orsa remix)", guests: ["Ada"])
        XCTAssertEqual(found.outcome, .plain("il faro", isFinal: true), "never its times")
        XCTAssertEqual(TestSupport.queryValue("track_name", in: found.url), "Lanterna")
        XCTAssertEqual(TestSupport.queryValue("artist_name", in: found.url), "Banda Uno")
    }

    func testOnlyTheVersionBracketIsLeftOut() async {
        let original: Record = Record(trackName: "Lanterna (Parte 2)", duration: 260, plainLyrics: "il faro", syncedLyrics: lrc)
        let other: Record = Record(id: 2, plainLyrics: "il molo")
        let found = await lastSearch([other, original], title: "Lanterna (Parte 2) (Live)")
        XCTAssertEqual(found.outcome, .plain("il faro", isFinal: true), "a live one may be longer")
        XCTAssertEqual(TestSupport.queryValue("track_name", in: found.url), "Lanterna (Parte 2)")
        let remaster = await lastSearch([Record(syncedLyrics: lrc)], title: "Lanterna (Remastered 2011)")
        XCTAssertEqual(remaster.outcome, .synced(lrc: lrc, plain: nil), "the same recording")
    }

    func testTheLastSearchIsSkippedWithAnAnswerAndABusyOneIsNoMiss() async {
        let answered: FakeTransport = FakeTransport()
        await answered.stub("/api/get?", [.code(404)])
        await answered.stub("/api/search?", [.json(list([Record(plainLyrics: "il faro")]))])
        _ = await lookup(answered, guests: ["Ada"])
        let count: Int = await answered.requestCount()
        XCTAssertEqual(count, 2)
        let busy: FakeTransport = FakeTransport()
        await busy.stub("/api/search?", [.json("[]"), .code(503)])
        let later: LyricsLookupOutcome = await lookup(busy, guests: ["Ada"], album: nil)
        XCTAssertEqual(later, .retryLater)
        let instrumental: FakeTransport = FakeTransport()
        await instrumental.stub("/api/search?", [.json("[]")])
        _ = await lookup(instrumental, version: "Strumentale", album: nil)
        let once: Int = await instrumental.requestCount()
        XCTAssertEqual(once, 1)
    }

    func testSyncedThenClosestThenLowestID() async {
        let plain: Record = Record(id: 1, duration: 200, plainLyrics: "vicino")
        let far: Record = Record(id: 2, duration: 202, syncedLyrics: "[00:01.00]lontano")
        let near: Record = Record(id: 7, duration: 201, syncedLyrics: "[00:01.00]vicino")
        let twin: Record = Record(id: 5, duration: 199, syncedLyrics: "[00:01.00]gemello")
        let synced: LyricsLookupOutcome = await searched([plain, far, near])
        XCTAssertEqual(synced, .synced(lrc: "[00:01.00]vicino", plain: nil))
        let tie: LyricsLookupOutcome = await searched([near, twin])
        XCTAssertEqual(tie, .synced(lrc: "[00:01.00]gemello", plain: nil))
    }

    func testAResultWithNothingToShowIsPassedOver() async {
        let empty: Record = Record(id: 1, duration: 200, plainLyrics: "", syncedLyrics: "")
        let useful: Record = Record(id: 2, duration: 202, plainLyrics: "il faro")
        let outcome: LyricsLookupOutcome = await searched([empty, useful])
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
    }

    func testWithoutOurLengthTheResultsMustAgree() async {
        let first: Record = Record(id: 4, duration: 200, plainLyrics: "primo")
        let second: Record = Record(id: 3, duration: 203, plainLyrics: "secondo")
        let unknown: Record = Record(id: 8, duration: nil, plainLyrics: "senza durata")
        let agreed: LyricsLookupOutcome = await searched([first, second, unknown], durationMs: nil)
        XCTAssertEqual(agreed, .plain("secondo", isFinal: true), "equal reasons: the lowest id")
        let third: Record = Record(id: 1, duration: 260, plainLyrics: "altra versione")
        let split: LyricsLookupOutcome = await searched([first, third], durationMs: nil)
        XCTAssertEqual(split, .notFound)
    }

    func testSyncedTextWithoutWordsFallsBackToPlain() async {
        for empty: String in ["[00:01.00]\n[00:02.00]", "[ar:Banda Uno]", "senza tempi"] {
            let both: LyricsLookupOutcome = LyricsProvider.outcome(of: LRCLIBRecord(
                id: 1, name: nil, trackName: nil, artistName: nil, duration: nil, instrumental: nil,
                plainLyrics: "il faro", syncedLyrics: empty))
            XCTAssertEqual(both, .plain("il faro", isFinal: true), empty)
            let alone: LyricsLookupOutcome = LyricsProvider.outcome(of: LRCLIBRecord(
                id: 1, name: nil, trackName: nil, artistName: nil, duration: nil, instrumental: nil,
                plainLyrics: nil, syncedLyrics: empty))
            XCTAssertEqual(alone, .notFound, empty)
        }
    }

    func testInstrumentalWins() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/get?", [.json(json(Record(instrumental: true, plainLyrics: "x", syncedLyrics: lrc)))])
        let exact: LyricsLookupOutcome = await lookup(fake)
        XCTAssertEqual(exact, .instrumental)
        let found: LyricsLookupOutcome = await searched([Record(instrumental: true)])
        XCTAssertEqual(found, .instrumental)
    }

    func testBlankAndOversizedTextsAreAbsent() async {
        let huge: String = "[00:01.00]" + String(repeating: "a", count: LyricsProvider.maxTextBytes)
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/get?", [.json(json(Record(plainLyrics: "il faro", syncedLyrics: huge)))])
        let oversized: LyricsLookupOutcome = await lookup(fake)
        XCTAssertEqual(oversized, .plain("il faro", isFinal: false))
        let blankPlain: LyricsLookupOutcome = await searched([Record(plainLyrics: "  \n", syncedLyrics: lrc)])
        XCTAssertEqual(blankPlain, .synced(lrc: lrc, plain: nil))
        let nothing: LyricsLookupOutcome = await searched([Record(plainLyrics: "", syncedLyrics: "")])
        XCTAssertEqual(nothing, .notFound)
    }

    func testBusyOfflineAndOddAnswersAreNotRemembered() async {
        let replies: [FakeReply] = [
            .code(503), .code(429), .code(400), .failure(.offline), .failure(.timeout), .json("<html>"),
            .json("{\"duration\": \"long\"}"), .json(""),
        ]
        for reply: FakeReply in replies {
            let exact: FakeTransport = FakeTransport()
            await exact.stub("/api/get?", [reply])
            let first: LyricsLookupOutcome = await lookup(exact)
            XCTAssertEqual(first, .retryLater)
            let asked: Int = await exact.requestCount()
            XCTAssertEqual(asked, 1, "no search after an answer that is not a 404")

            let search: FakeTransport = FakeTransport()
            await search.stub("/api/search?", [reply])
            let second: LyricsLookupOutcome = await lookup(search, album: nil)
            XCTAssertEqual(second, .retryLater)
        }
        let gone: LyricsLookupOutcome = await lookup(FakeTransport(), album: nil)
        XCTAssertEqual(gone, .retryLater, "the search answers a list, never a 404")
    }

    func testMoreArtistsAfterOursNeedAMatchingLength() async {
        let duet: Record = Record(artistName: "Banda Uno & Ada", plainLyrics: "il faro")
        let found: LyricsLookupOutcome = await searched([duet])
        XCTAssertEqual(found, .plain("il faro", isFinal: true))
        let unknownLength: LyricsLookupOutcome = await searched([duet], durationMs: nil)
        XCTAssertEqual(unknownLength, .notFound)
        let other: LyricsLookupOutcome = await searched([Record(artistName: "Banda Unodue", plainLyrics: "x")])
        XCTAssertEqual(other, .notFound)
    }

    func testAnEmptyOrUntimedExactRecordIsNotTheLastWord() async {
        for (exact, expected) in [
            (Record(), LyricsLookupOutcome.synced(lrc: lrc, plain: nil)),
            (Record(plainLyrics: "il faro"), .synced(lrc: lrc, plain: nil)),
        ] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("/api/get?", [.json(json(exact))])
            await fake.stub("/api/search?", [.json(list([Record(id: 2, syncedLyrics: lrc)]))])
            let outcome: LyricsLookupOutcome = await lookup(fake)
            XCTAssertEqual(outcome, expected)
        }
        let nothingBetter: FakeTransport = FakeTransport()
        await nothingBetter.stub("/api/get?", [.json(json(Record(plainLyrics: "il faro")))])
        await nothingBetter.stub("/api/search?", [.code(503)])
        let kept: LyricsLookupOutcome = await lookup(nothingBetter)
        XCTAssertEqual(kept, .plain("il faro", isFinal: false), "the timed text was not looked for")
        let empty: FakeTransport = FakeTransport()
        await empty.stub("/api/get?", [.json(json(Record()))])
        await empty.stub("/api/search?", [.code(503)])
        let later: LyricsLookupOutcome = await lookup(empty)
        XCTAssertEqual(later, .retryLater, "an empty record and a busy search are not a miss")
    }

    func testATrackOverAnHourGoesStraightToTheSearch() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/search?", [.json(list([Record(duration: 4_001, plainLyrics: "il faro")]))])
        let outcome: LyricsLookupOutcome = await lookup(fake, durationMs: 4_000_000)
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testGuestsAndApostrophesDoNotHideATitle() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/search?", [.json(list([Record(plainLyrics: "il faro")]))])
        let outcome: LyricsLookupOutcome = await lookup(fake, title: "Lanterna (feat. Neon Corsari)", album: nil)
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
        let urls: [String] = await fake.urls()
        XCTAssertEqual(TestSupport.queryValue("track_name", in: urls[0]), "Lanterna")
        let curly: LyricsLookupOutcome = await searched(
            [Record(trackName: "Lombra", plainLyrics: "x")], title: "L\u{2019}ombra")
        XCTAssertEqual(curly, .plain("x", isFinal: true))
    }

    func testOursAmongOtherArtists() async {
        for credit: String in ["Banda Uno feat. Ada", "Ada, Banda Uno", "Ada & Banda Uno"] {
            let outcome: LyricsLookupOutcome = await searched([Record(artistName: credit, plainLyrics: "il faro")])
            XCTAssertEqual(outcome, .plain("il faro", isFinal: true), credit)
        }
    }

    func testWordsBeforeAnInstrumentalFlag() async {
        let flagged: Record = Record(id: 1, duration: 200, instrumental: true)
        let words: Record = Record(id: 2, duration: 201, plainLyrics: "il faro")
        let outcome: LyricsLookupOutcome = await searched([flagged, words])
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
    }

    func testARecordWithoutWordsOrLengthDoesNotDecide() async {
        let useful: Record = Record(id: 2, duration: 200, syncedLyrics: lrc)
        let unknown: LyricsLookupOutcome = await searched([Record(id: 1, duration: 260), useful], durationMs: nil)
        XCTAssertEqual(unknown, .synced(lrc: lrc, plain: nil), "the empty one does not count as a disagreement")
        let noLength: Record = Record(id: 1, duration: 0, syncedLyrics: lrc)
        let fitting: Record = Record(id: 2, duration: 200, plainLyrics: "il faro")
        let outcome: LyricsLookupOutcome = await searched([noLength, fitting])
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true), "times of an unknown length may be another recording's")
        let alone: LyricsLookupOutcome = await searched([noLength])
        XCTAssertEqual(alone, .synced(lrc: lrc, plain: nil))
    }

    func testAnotherVersionLendsItsWordsNotItsTimes() async {
        let studio: Record = Record(id: 1, plainLyrics: "il faro", syncedLyrics: lrc)
        let acoustic: Record = Record(id: 2, trackName: "Lanterna (Acoustic)", syncedLyrics: "[00:03.00]piano")
        let words: LyricsLookupOutcome = await searched([studio], version: "Acoustic")
        XCTAssertEqual(words, .plain("il faro", isFinal: true))
        let own: LyricsLookupOutcome = await searched([studio, acoustic], version: "Acoustic")
        XCTAssertEqual(own, .synced(lrc: "[00:03.00]piano", plain: nil))
        let original: LyricsLookupOutcome = await searched([acoustic])
        XCTAssertEqual(original, .notFound)
        let remaster: LyricsLookupOutcome = await searched([studio], version: "Remastered 2011")
        XCTAssertEqual(remaster, .synced(lrc: lrc, plain: "il faro"), "the same recording")
        let instrumental: LyricsLookupOutcome = await searched([studio], version: "Instrumental")
        XCTAssertEqual(instrumental, .notFound)
        let fake: FakeTransport = FakeTransport()
        _ = await lookup(fake, version: "Live")
        let urls: [String] = await fake.urls()
        XCTAssertEqual(TestSupport.queryValue("track_name", in: urls[0]), "Lanterna (Live)")
        XCTAssertEqual(TestSupport.queryValue("track_name", in: urls[1]), "Lanterna")
    }

    func testALongerNameIsAnotherArtist() async {
        let other: Record = Record(id: 1, artistName: "Banda Uno Latina", syncedLyrics: lrc)
        let ours: Record = Record(id: 2, plainLyrics: "il faro")
        let outcome: LyricsLookupOutcome = await searched([other, ours])
        XCTAssertEqual(outcome, .plain("il faro", isFinal: true))
        for name: String in ["ada", "banda uno", "orsa", "neon"] {
            XCTAssertTrue(LyricsProvider.credit("Ada & Banda Uno (feat. Orsa) x Neon", names: name), name)
        }
        for name: String in ["banda", "uno", "orsa minore", "x", ""] {
            XCTAssertFalse(LyricsProvider.credit("Ada & Banda Uno (feat. Orsa) x Neon", names: name), name)
        }
    }

    func testANameWithASeparatorIsFoundBesideAGuest() {
        for name: String in ["Orsa, The Minore", "Ada & Brina", "OR/SA", "Ada and the Tide", "And Due", "Terra, Vento & Mare"] {
            let artist: String = LyricsProvider.key(name)
            XCTAssertTrue(LyricsProvider.credit(name + " feat. Neon", names: artist), name)
            XCTAssertTrue(LyricsProvider.credit("Neon, " + name, names: artist), name)
        }
        XCTAssertTrue(LyricsProvider.credit("Ada & the Tide feat. Neon", names: "ada and the tide"))
    }

    func testAVersionWrittenAfterADashIsTheVersion() async {
        let live: Record = Record(id: 1, trackName: "Lanterna (Live)", syncedLyrics: lrc)
        let ours: LyricsLookupOutcome = await searched([live], title: "Lanterna - Live", version: "Live")
        XCTAssertEqual(ours, .synced(lrc: lrc, plain: nil))
        let studio: Record = Record(id: 2, plainLyrics: "il faro", syncedLyrics: lrc)
        let words: LyricsLookupOutcome = await searched([studio], title: "Lanterna - Live", version: "Live")
        XCTAssertEqual(words, .plain("il faro", isFinal: true), "the words, not the studio's times")
    }

    func testAKindWordInsideTheTitleIsNotAVersion() async {
        let studio: Record = Record(trackName: "Live Lanterna", plainLyrics: "il faro", syncedLyrics: lrc)
        let original: LyricsLookupOutcome = await searched([studio], title: "Live Lanterna")
        XCTAssertEqual(original, .synced(lrc: lrc, plain: "il faro"))
        let live: LyricsLookupOutcome = await searched([studio], title: "Live Lanterna", version: "Live at the Porto")
        XCTAssertEqual(live, .plain("il faro", isFinal: true), "the words, not the studio's times")
    }
}
