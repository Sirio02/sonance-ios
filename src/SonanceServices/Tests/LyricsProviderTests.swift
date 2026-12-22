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
        _ fake: FakeTransport, title: String = "Lanterna", artist: String = "Banda Uno", album: String? = "Porto",
        durationMs: Int? = 200_000
    ) async -> LyricsLookupOutcome {
        return await provider(fake).lookup(
            title: title, artist: artist, album: album, durationMs: durationMs, priority: .visible)
    }

    /// The answer of a lookup that goes straight to the search.
    private func searched(_ records: [Record], durationMs: Int? = 200_000) async -> LyricsLookupOutcome {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/api/search?", [.json(list(records))])
        return await lookup(fake, album: nil, durationMs: durationMs)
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
        XCTAssertEqual(outcome, .plain("il faro"))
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
            XCTAssertEqual(urls.count, 1)
            XCTAssertTrue(urls[0].contains("/api/search?"))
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
            Record(duration: 203.5, plainLyrics: "c"),
            Record(duration: 196.5, plainLyrics: "d"),
        ]
        let none: LyricsLookupOutcome = await searched(wrong)
        XCTAssertEqual(none, .notFound)
        let right: Record = Record(
            id: 9, trackName: "LANTERNA (feat. Neon Corsari)", artistName: "banda  uno", duration: 203,
            plainLyrics: "il faro")
        let found: LyricsLookupOutcome = await searched(wrong + [right])
        XCTAssertEqual(found, .plain("il faro"))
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
        XCTAssertEqual(outcome, .plain("il faro"))
    }

    func testWithoutOurLengthTheResultsMustAgree() async {
        let first: Record = Record(id: 4, duration: 200, plainLyrics: "primo")
        let second: Record = Record(id: 3, duration: 203, plainLyrics: "secondo")
        let unknown: Record = Record(id: 8, duration: nil, plainLyrics: "senza durata")
        let agreed: LyricsLookupOutcome = await searched([first, second, unknown], durationMs: nil)
        XCTAssertEqual(agreed, .plain("secondo"), "equal reasons: the lowest id")
        let third: Record = Record(id: 1, duration: 260, plainLyrics: "altra versione")
        let split: LyricsLookupOutcome = await searched([first, third], durationMs: nil)
        XCTAssertEqual(split, .notFound)
    }

    func testSyncedTextWithoutWordsFallsBackToPlain() async {
        for empty: String in ["[00:01.00]\n[00:02.00]", "[ar:Banda Uno]", "senza tempi"] {
            let both: LyricsLookupOutcome = LyricsProvider.outcome(of: LRCLIBRecord(
                id: 1, name: nil, trackName: nil, artistName: nil, duration: nil, instrumental: nil,
                plainLyrics: "il faro", syncedLyrics: empty))
            XCTAssertEqual(both, .plain("il faro"), empty)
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
        XCTAssertEqual(oversized, .plain("il faro"))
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
        XCTAssertEqual(found, .plain("il faro"))
        let unknownLength: LyricsLookupOutcome = await searched([duet], durationMs: nil)
        XCTAssertEqual(unknownLength, .notFound)
        let other: LyricsLookupOutcome = await searched([Record(artistName: "Banda Unodue", plainLyrics: "x")])
        XCTAssertEqual(other, .notFound)
    }
}
