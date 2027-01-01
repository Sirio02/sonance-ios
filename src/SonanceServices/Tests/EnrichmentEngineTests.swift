import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// The enrichment lookup end to end on a fake transport (ADR 0034 #5). Names, IDs and codes are invented.
final class EnrichmentEngineTests: XCTestCase {
    private let lengthMs: Int = 200000
    private let recordingID: String = "a1b2c3d4-0100-4000-8000-000000000100"

    private func engine(_ fake: FakeTransport) -> EnrichmentEngine {
        let queue: ProviderQueue = ProviderQueue(
            version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced)
        return EnrichmentEngine(queue: queue)
    }

    private var oneRecording: FakeReply {
        return .json(Fixtures.musicBrainzOne(title: "Paper Lantern Song", artist: "Nobody Real", lengthMs: lengthMs))
    }

    func testQueries() {
        XCTAssertEqual(
            MusicBrainzProvider.recordingIDQuery("A1B2C3D4-0100-4000-8000-000000000100"),
            "rid:\"a1b2c3d4-0100-4000-8000-000000000100\"")
        XCTAssertNil(MusicBrainzProvider.recordingIDQuery("rec-1 OR artist:x"), "only a UUID reaches the query")
        XCTAssertEqual(MusicBrainzProvider.isrcQuery("zz-x0k-26-00001"), "isrc:ZZX0K2600001")
        XCTAssertNil(MusicBrainzProvider.isrcQuery("ZZX0K26*"))
    }

    func testTheRecordingIDIsTrustedAndGivesTheAlbum() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rid", [oneRecording])
        let result: EnrichmentResult = await engine(fake).enrich(
            EnrichmentRequest(title: "Something Else", artist: "Other Name", durationMs: 1, recordingMBID: recordingID),
            priority: .background)
        guard case .found(let match) = result else { return XCTFail("expected found, got \(result)") }
        XCTAssertEqual(match.recordingMBID, recordingID)
        XCTAssertEqual(match.release?.title, "Invented Album")
        XCTAssertEqual(match.release?.releaseGroupID, "b0000000-0000-4000-8000-000000000100")
        XCTAssertEqual(match.release?.year, 2020)
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1, "a trusted ID needs no other query")
    }

    func testTheAlbumTagMustMatchARelease() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rid", [oneRecording])
        let result: EnrichmentResult = await engine(fake).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", albumTitle: "Another Album",
                              durationMs: lengthMs, recordingMBID: recordingID),
            priority: .background)
        guard case .found(let match) = result else { return XCTFail("expected found, got \(result)") }
        XCTAssertEqual(match.recordingMBID, recordingID)
        XCTAssertNil(match.release, "no release of that title: no album data, no cover")
    }

    func testISRCAndFieldedResultsAreScoredAndAccepted() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("isrc", [oneRecording])
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
        let result: EnrichmentResult = await engine(fake).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", durationMs: lengthMs, isrc: "ZZX0K2600001"),
            priority: .background)
        guard case .found(let match) = result else { return XCTFail("expected found, got \(result)") }
        XCTAssertEqual(match.release?.title, "Invented Album")
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 2, "ISRC, then the fielded search")
    }

    func testAWeakFieldedMatchIsNotUsed() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [
            .json(Fixtures.musicBrainzOne(title: "Completely Different", artist: "Someone Else", lengthMs: 90000)),
        ])
        let result: EnrichmentResult = await engine(fake).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", durationMs: lengthMs),
            priority: .background)
        XCTAssertEqual(result, .notFound)
    }

    func testAnUnknownRecordingIDFallsBackToTheSearch() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rid", [.json(Fixtures.musicBrainzEmpty)])
        await fake.stub("musicbrainz.org", [oneRecording])
        let result: EnrichmentResult = await engine(fake).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", durationMs: lengthMs,
                              recordingMBID: "a1b2c3d4-0999-4000-8000-000000000999"),
            priority: .background)
        guard case .found(let match) = result else { return XCTFail("expected found, got \(result)") }
        XCTAssertEqual(match.recordingMBID, recordingID)
    }

    func testBusyAndFailures() async {
        let busy: FakeTransport = FakeTransport()
        await busy.stub("musicbrainz.org", [.code(503, retryAfter: "7")])
        let waited: EnrichmentResult = await engine(busy).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", durationMs: lengthMs),
            priority: .background)
        XCTAssertEqual(waited, .retryLater(afterSeconds: 7))

        let broken: FakeTransport = FakeTransport()
        await broken.stub("musicbrainz.org", [.json("{not json")])
        let failed: EnrichmentResult = await engine(broken).enrich(
            EnrichmentRequest(title: "Paper Lantern Song", artist: "Nobody Real", durationMs: lengthMs),
            priority: .background)
        XCTAssertEqual(failed, .retryLater(afterSeconds: nil))
    }

    func testEveryReleaseIsKeptOnTheEntry() throws {
        let body: Data = Data(Fixtures.musicBrainzSearch.utf8)
        guard case .matches(let entries) = MusicBrainzProvider.outcome(
            decoding: body, source: .musicBrainzIdentifier, fileIsLive: false)
        else { return XCTFail("expected matches") }
        let first: CatalogEntry = try XCTUnwrap(entries.first)
        XCTAssertEqual(first.releases.map { (release: CatalogRelease) -> String in release.title },
                       ["Harbor Songs Vol. 2", "Northern Lanterns"])
        XCTAssertEqual(first.releases.first?.albumArtist, "Various Artists")
        XCTAssertEqual(first.releases.last?.releaseGroupID, "b0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(first.source, .musicBrainzIdentifier)
    }
}
