import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// The engine end to end on a fake transport: accepted, conflict, busy → retry later, failures, the iTunes witness
/// switch. Names are invented; the expected verdicts follow ADR 0021 (score 1.0 candidates, so the scorer's exact
/// constants do not matter).
final class RecognitionEngineTests: XCTestCase {
    private let lengthMs: Int = 200000
    private let fileName: ParsedName = TestSupport.parsedName(
        tokens: ["nobody", "real", "paper", "lantern", "song"],
        splitPairs: [NameSplit(artist: "Nobody Real", title: "Paper Lantern Song")],
        cleaned: "Nobody Real - Paper Lantern Song"
    )

    private func engine(_ fake: FakeTransport, useITunes: Bool = true) -> RecognitionEngine {
        let queue: ProviderQueue = ProviderQueue(
            version: "1.0",
            transport: fake,
            clock: TestClock(),
            policy: TestSupport.unspaced
        )
        return RecognitionEngine(queue: queue, config: RecognitionConfig(), useITunes: useITunes)
    }

    private var musicBrainzMatch: FakeReply {
        return .json(Fixtures.musicBrainzOne(title: "Paper Lantern Song", artist: "Nobody Real", lengthMs: lengthMs))
    }

    func testAgreeingSourcesAreAccepted() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [musicBrainzMatch])
        await fake.stub("itunes.apple.com", [
            .json(Fixtures.iTunesOne(title: "Paper Lantern Song", artist: "Nobody Real", lengthMs: lengthMs)),
        ])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        guard case .accepted(let best, _) = result.decision else {
            return XCTFail("expected accepted, got \(result.decision)")
        }
        XCTAssertEqual(best.entry.title, "Paper Lantern Song")
        XCTAssertTrue(best.entry.source.isMusicBrainz, "MusicBrainz is the applied match (it has IDs)")
        XCTAssertNotNil(result.musicBrainz.best)
        XCTAssertNotNil(result.iTunes?.best)
        // Split-free, one fielded query, one iTunes query.
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.filter { (url: String) -> Bool in url.contains("musicbrainz.org") }.count, 2)
        XCTAssertEqual(urls.filter { (url: String) -> Bool in url.contains("itunes.apple.com") }.count, 1)
    }

    func testDisagreeingSourcesAreAConflict() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [musicBrainzMatch])
        // Same tokens read the other way round: a different song for the witness.
        await fake.stub("itunes.apple.com", [
            .json(Fixtures.iTunesOne(title: "Nobody Real", artist: "Paper Lantern Song", lengthMs: lengthMs)),
        ])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        guard case .review(let reason, _) = result.decision else {
            return XCTFail("expected review, got \(result.decision)")
        }
        XCTAssertEqual(reason, .conflict)
    }

    func testMusicBrainzBusyIsRetryLaterAndStopsTheLookup() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.code(503)])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        XCTAssertEqual(result.decision, .retryLater(afterSeconds: nil))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1, "no fielded or iTunes query after a busy answer")
    }

    /// A witness that refuses does not hold the verdict up.
    func testITunesRefusalIsDecidedWithoutTheWitness() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
        await fake.stub("itunes.apple.com", [.code(403)])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)
        guard case .review = result.decision else {
            return XCTFail("expected review, got \(result.decision)")
        }
        XCTAssertNil(result.iTunes)
    }

    /// A fault of iTunes is not "the song is not there".
    func testITunesFaultWithoutAMusicBrainzMatchIsRetryLater() async {
        for status: Int in [500, 502, 504] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
            await fake.stub("itunes.apple.com", [.code(status)])
            let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
                await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)
            XCTAssertEqual(result.decision, .retryLater(afterSeconds: nil), "\(status)")
        }
    }

    /// The first query found nothing, the second met a broken server: not a final "no match".
    func testAServerFaultInTheMiddleOfTheMusicBrainzQueriesIsRetryLater() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty), .code(502)])
        await fake.stub("itunes.apple.com", [.json(Fixtures.iTunesEmpty)])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)
        XCTAssertEqual(result.decision, .retryLater(afterSeconds: nil))
    }

    func testEveryMusicBrainzQueryFailedIsRetryLater() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.code(400)])
        await fake.stub("itunes.apple.com", [.json(Fixtures.iTunesEmpty)])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        XCTAssertEqual(result.decision, .retryLater(afterSeconds: nil))
    }

    func testITunesBusyWithAnAcceptedMusicBrainzMatchStillDecides() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [musicBrainzMatch])
        await fake.stub("itunes.apple.com", [.code(503, retryAfter: "9")])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        guard case .accepted = result.decision else {
            return XCTFail("expected accepted on MusicBrainz alone, got \(result.decision)")
        }
        XCTAssertNil(result.iTunes)
    }

    func testITunesBusyWithoutAMusicBrainzMatchIsRetryLater() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
        await fake.stub("itunes.apple.com", [.code(429, retryAfter: "9")])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: fileName, durationMs: lengthMs, priority: .background)

        XCTAssertEqual(result.decision, .retryLater(afterSeconds: 9))
    }

    func testITunesSwitchedOffSendsNoITunesRequest() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [musicBrainzMatch])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake, useITunes: false).recognize(name: fileName, durationMs: lengthMs, priority: .visible)

        XCTAssertNil(result.iTunes)
        let urls: [String] = await fake.urls()
        XCTAssertFalse(urls.contains { (url: String) -> Bool in url.contains("itunes.apple.com") })
    }

    func testUnknownDurationSkipsTheSplitFreeQuery() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
        _ = await engine(fake, useITunes: false).recognize(name: fileName, durationMs: 0, priority: .background)

        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1)
        XCTAssertFalse(urls.first?.contains("dur%3A") ?? true)
    }

    func testANameWithoutTokensGoesToTheInboxWithoutARequest() async {
        let fake: FakeTransport = FakeTransport()
        let empty: ParsedName = TestSupport.parsedName(tokens: [])
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine(fake).recognize(name: empty, durationMs: lengthMs, priority: .background)

        XCTAssertEqual(result.decision, .review(.noMatch, candidates: []))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }
}
