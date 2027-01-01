import Foundation
import XCTest
@testable import SonanceServices

/// The search on YouTube over canned answers: no network, an invented key, invented videos.
final class VideoSearchTests: XCTestCase {
    private static let secret: String = "TEST-key_for-the-tests-0123456789"

    private func key() throws -> VideoSearchKey { return try XCTUnwrap(VideoSearchKey(Self.secret)) }

    private func date(_ text: String) throws -> Date {
        return try XCTUnwrap(ISO8601DateFormatter().date(from: text))
    }

    private func hit(_ id: String) throws -> VideoHit {
        return try XCTUnwrap(VideoHit(id: id, title: id, channel: "Canale", thumbnail: nil))
    }

    // MARK: - The key

    func testAKeyIsTrimmedAndNeverPrinted() throws {
        let key: VideoSearchKey = try XCTUnwrap(VideoSearchKey("  \(Self.secret)\n"))
        XCTAssertEqual(key.value, Self.secret)
        XCTAssertFalse("\(key) \(String(reflecting: key))".contains(Self.secret))
        var dumped: String = ""
        dump(key, to: &dumped)
        XCTAssertFalse(dumped.contains(Self.secret))
        for wrong: String in ["", "short", "with a space in the middle of it", Self.secret + "\r\nX-Other: 1", Self.secret + "è"] {
            XCTAssertNil(VideoSearchKey(wrong), wrong)
        }
    }

    // MARK: - The day

    /// Midnight on the Pacific coast: 9:00 in Italy, 8:00 in the weeks when only America has changed its clocks.
    func testTheDayEndsAtMidnightOnThePacificCoast() throws {
        XCTAssertEqual(VideoSearchDay.name(of: try date("2026-12-31T07:59:59Z")), "2026-12-30")
        XCTAssertEqual(VideoSearchDay.name(of: try date("2026-12-31T08:00:00Z")), "2026-12-31")
        XCTAssertEqual(VideoSearchDay.end(of: try date("2026-12-31T07:00:00Z")), try date("2026-12-31T08:00:00Z"))
        XCTAssertEqual(VideoSearchDay.end(of: try date("2026-12-31T08:00:00Z")), try date("2027-01-01T08:00:00Z"))
        XCTAssertEqual(VideoSearchDay.end(of: try date("2027-07-10T12:00:00Z")), try date("2027-07-11T07:00:00Z"))
        // 14 March 2027, a day of 23 hours there.
        XCTAssertEqual(VideoSearchDay.end(of: try date("2027-03-14T12:00:00Z")), try date("2027-03-15T07:00:00Z"))
    }

    func testTheCountGoesDownAndStartsAgainTheNextDay() throws {
        let evening: Date = try date("2026-12-31T20:00:00Z")
        let morning: Date = try date("2027-01-01T08:00:00Z")
        var ledger: VideoSearchLedger = VideoSearchLedger()
        XCTAssertEqual(ledger.left(at: evening), 100)
        ledger.spend(at: evening)
        ledger.spend(at: evening)
        XCTAssertEqual(ledger.left(at: evening), 98)
        ledger.giveBack(at: evening)
        XCTAssertEqual(ledger.left(at: evening), 99)
        for _: Int in 0..<150 { ledger.spend(at: evening) }
        XCTAssertEqual(ledger.left(at: evening), 0)
        XCTAssertEqual(ledger.left(at: morning), 100)
        ledger.giveBack(at: morning)
        XCTAssertEqual(ledger.left(at: morning), 100, "a request of the day before gives nothing back")
        ledger.spend(at: morning)
        XCTAssertEqual(ledger.left(at: morning), 99)
        // A refusal of the evening, read after midnight.
        ledger.exhaust(at: evening)
        XCTAssertEqual(ledger.left(at: morning), 99)
        ledger.exhaust(at: morning)
        XCTAssertEqual(ledger.left(at: morning), 0)
    }

    func testTheSameWordsAreReadFromTheDaysResults() throws {
        let today: Date = try date("2026-12-31T20:00:00Z")
        let tomorrow: Date = try date("2027-01-01T20:00:00Z")
        var ledger: VideoSearchLedger = VideoSearchLedger()
        let hits: [VideoHit] = [try hit("abcdefghijk")]
        ledger.remember("Aurora", hits: hits, at: today)
        XCTAssertEqual(ledger.hits(for: " aurora ", at: today), hits)
        XCTAssertNil(ledger.hits(for: "aurora boreale", at: today))
        XCTAssertNil(ledger.hits(for: "aurora", at: tomorrow))
        ledger.remember("niente", hits: [], at: today)
        XCTAssertEqual(ledger.hits(for: "niente", at: today), [], "nothing found is an answer too")

        let read: VideoSearchLedger = try JSONDecoder().decode(VideoSearchLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(read, ledger)
        ledger.forgetOldHits(at: tomorrow)
        XCTAssertEqual(ledger.recents.map { (recent: VideoSearchLedger.Recent) -> String in recent.words }, ["niente", "Aurora"])
        XCTAssertTrue(ledger.recents.allSatisfy { (recent: VideoSearchLedger.Recent) -> Bool in recent.hits.isEmpty })
    }

    func testFiveRecentSearchesNewestFirstEachOnce() throws {
        let now: Date = try date("2026-12-31T20:00:00Z")
        var ledger: VideoSearchLedger = VideoSearchLedger()
        for words: String in ["uno", "due", "tre", "quattro", "cinque", "sei", "TRE"] { ledger.remember(words, hits: [], at: now) }
        XCTAssertEqual(
            ledger.recents.map { (recent: VideoSearchLedger.Recent) -> String in recent.words },
            ["TRE", "sei", "cinque", "quattro", "due"])
        ledger.forgetRecents()
        XCTAssertTrue(ledger.recents.isEmpty)
    }

    // MARK: - Reading

    func testTitlesLoseTheirEscapesOnce() {
        XCTAssertEqual(VideoSearchText.plain("L&#39;alba &amp; &quot;il mare&quot;"), "L'alba & \"il mare\"")
        XCTAssertEqual(VideoSearchText.plain("&amp;lt;3 &lt;3 &gt;"), "&lt;3 <3 >")
        XCTAssertEqual(VideoSearchText.plain("Pane & vino &copy;"), "Pane & vino &copy;")
    }

    func testLengths() {
        XCTAssertEqual(VideoSearchText.length("PT3M58S"), .seconds(238))
        XCTAssertEqual(VideoSearchText.length("PT1H2M3S"), .seconds(3_723))
        XCTAssertEqual(VideoSearchText.length("PT45S"), .seconds(45))
        XCTAssertEqual(VideoSearchText.length("P1DT2H"), .seconds(93_600))
        XCTAssertEqual(VideoSearchText.length("P0D"), .live)
        for wrong: String in ["", "P", "3M58S", "PT3", "PTM", "PT3X", "P3M", "PT99999999999999999999S"] {
            XCTAssertNil(VideoSearchText.length(wrong), wrong)
        }
    }

    func testOnlyAnOrdinaryVideoIDMakesAnAddress() throws {
        XCTAssertEqual(try hit("aB3-_efghij").address, "https://www.youtube.com/watch?v=aB3-_efghij")
        for wrong: String in ["", "a", "abc&list=1", "../../etc", "abcdefghijk\n"] {
            XCTAssertNil(VideoHit(id: wrong, title: "", channel: "", thumbnail: nil), wrong)
        }
    }

    // MARK: - The calls

    private static let page: String = #"""
        {"items":[
        {"id":{"videoId":"abcdefghij1"},"snippet":{"title":"L&#39;aurora","channelTitle":"Marea &amp; Co","thumbnails":{"medium":{"url":"https://i.ytimg.com/vi/abcdefghij1/mqdefault.jpg"}}}},
        {"id":{},"snippet":{"title":"Senza numero"}},
        {"id":{"videoId":"abcdefghij2"},"snippet":{"title":"In diretta","channelTitle":"Vento","thumbnails":{"medium":{"url":"http://example.org/a.jpg"}}}},
        {"id":{"videoId":"abcdefghij1"},"snippet":{"title":"Doppione","channelTitle":"Marea"}},
        {"id":{"videoId":"abcdefghij3"},"snippet":{"title":"Senza durata","channelTitle":"Colline"}}
        ]}
        """#

    func testASearchIsOneSearchAndOneReadingOfTheLengths() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("/search?", [.json(Self.page)])
        await transport.stub("/videos?", [.json(
            #"{"items":[{"id":"abcdefghij1","contentDetails":{"duration":"PT3M58S"}},{"id":"abcdefghij2","contentDetails":{"duration":"P0D"}},{"id":"abcdefghij3","contentDetails":{}}]}"#)])
        let client: VideoSearchClient = VideoSearchClient(transport: transport, userAgent: "Sonance/test")
        let hits: [VideoHit] = try await client.search("aurora & mare", key: key()).get()
        XCTAssertEqual(hits.map { (hit: VideoHit) -> String in hit.id }, ["abcdefghij1", "abcdefghij2", "abcdefghij3"])
        XCTAssertEqual(hits[0].title, "L'aurora")
        XCTAssertEqual(hits[0].channel, "Marea & Co")
        XCTAssertEqual(hits[0].thumbnail?.absoluteString, "https://i.ytimg.com/vi/abcdefghij1/mqdefault.jpg")
        XCTAssertNil(hits[1].thumbnail, "not over https")
        XCTAssertEqual(hits.map { (hit: VideoHit) -> VideoHit.Length? in hit.length }, [.seconds(238), .live, nil])

        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[0].url.absoluteString.contains("q=aurora%20%26%20mare&"))
        XCTAssertTrue(sent[0].url.absoluteString.contains("type=video"))
        XCTAssertTrue(sent[1].url.absoluteString.contains("id=abcdefghij1%2Cabcdefghij2%2Cabcdefghij3"))
        for request: HTTPRequest in sent {
            XCTAssertEqual(request.headers["X-Goog-Api-Key"], Self.secret)
            XCTAssertFalse(request.url.absoluteString.contains(Self.secret), "the key is in no address")
            XCTAssertNil(request.body)
        }
    }

    func testResultsWithoutLengthsAreStillResults() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("/search?", [.json(Self.page)])
        await transport.stub("/videos?", [.failure(.timeout)])
        let hits: [VideoHit] = try await VideoSearchClient(transport: transport).search("aurora", key: key()).get()
        XCTAssertEqual(hits.count, 3)
        XCTAssertTrue(hits.allSatisfy { (hit: VideoHit) -> Bool in hit.length == nil })
    }

    func testNothingFoundAsksForNoLengths() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("/search?", [.json("{}")])
        let hits: [VideoHit] = try await VideoSearchClient(transport: transport).search("aurora", key: key()).get()
        XCTAssertTrue(hits.isEmpty)
        let count: Int = await transport.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testTheKeyIsCheckedWithoutASearch() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("/i18nLanguages?", [.json(#"{"kind":"youtube#i18nLanguageListResponse"}"#)])
        let failure: VideoSearchError? = await VideoSearchClient(transport: transport).check(try key())
        XCTAssertNil(failure)
        let urls: [String] = await transport.urls()
        XCTAssertEqual(urls.count, 1)
        XCTAssertFalse(urls[0].contains("/search"))
    }

    func testRefusals() async throws {
        func refusal(_ status: Int, old: String = "", new: String = "") -> FakeReply {
            return .status(
                status, headers: [:],
                body: #"{"error":{"code":\#(status),"message":"words","errors":[{"reason":"\#(old)"}],"details":[{"@type":"x","reason":"\#(new)"},{"@type":"y"}]}}"#)
        }
        let cases: [(FakeReply, VideoSearchError)] = [
            (refusal(403, old: "quotaExceeded"), .dayIsOver),
            (refusal(403, old: "dailyLimitExceeded"), .dayIsOver),
            (refusal(429, old: "rateLimitExceeded", new: "RATE_LIMIT_EXCEEDED"), .busy),
            (refusal(403, old: "rateLimitExceeded"), .busy),
            (refusal(400, old: "badRequest", new: "API_KEY_INVALID"), .wrongKey),
            (refusal(400, old: "keyInvalid"), .wrongKey),
            (refusal(401, old: "authError"), .wrongKey),
            (refusal(403, old: "accessNotConfigured", new: "SERVICE_DISABLED"), .notAllowed),
            (refusal(403, old: "forbidden", new: "API_KEY_SERVICE_BLOCKED"), .notAllowed),
            (refusal(400, old: "invalid"), .badAnswer),
            (.status(429, headers: [:], body: #"{"error":{"details":[{"reason":"RATE_LIMIT_EXCEEDED","metadata":{"quota_limit":"defaultSearchPerDayPerProject","quota_limit_value":"100"}}]}}"#), .dayIsOver),
            (.status(429, headers: [:], body: #"{"error":{"details":[{"reason":"RATE_LIMIT_EXCEEDED","metadata":{"quota_limit":"SearchPerMinutePerProject","quota_unit":"1/min/{project}"}}]}}"#), .busy),
            (.failure(.lost), .busy),
            (.code(503), .busy),
            (.code(429), .busy),
            (.json("<html>"), .badAnswer),
            (.failure(.offline), .offline),
            (.failure(.timeout), .busy),
        ]
        for (reply, expected) in cases {
            let transport: FakeTransport = FakeTransport()
            await transport.stub("/search?", [reply])
            let answer: Result<[VideoHit], VideoSearchError> = await VideoSearchClient(transport: transport)
                .search("aurora", key: try key())
            XCTAssertEqual(answer, .failure(expected), "\(reply)")
        }
    }
}
