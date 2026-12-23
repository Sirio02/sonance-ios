import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Mood trial (slice 7.5): the file with the measures, and what the page and the report get out of them.
final class MoodMeasurementTests: XCTestCase {
    private var url: URL = FileManager.default.temporaryDirectory

    override func setUp() {
        super.setUp()
        url = FileManager.default.temporaryDirectory.appending(path: "mood-\(UUID().uuidString).jsonl")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    private func record(_ id: Int64, level: Double = -12, tempo: Double? = 100) -> MoodRecord {
        return MoodRecord(
            id: id, hash: "h\(id)",
            features: MoodFeatures(
                energyDB: level, energyRangeDB: 5, brightnessHz: 2_000, tempo: tempo, beatStrength: 0.4),
            seconds: 0.5)
    }

    private func row(_ id: Int64, hash: String? = nil) -> TrackRow {
        return TrackRow(
            id: id, title: "Titolo inventato \(id)", artist: "Artista inventato", sortKey: "t\(id)",
            contentHash: hash ?? "h\(id)")
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: url)
    }

    func testMeasuresComeBackAfterTheAppIsClosed() async {
        let first: MoodFile = MoodFile(url: url, version: 1)
        let silent: MoodRecord = MoodRecord(id: 3, hash: "h3", features: nil, seconds: 0.1)
        for item: MoodRecord in [record(1), record(2, tempo: nil), silent, record(1, level: -20)] {
            let isSaved: Bool = await first.append(item)
            XCTAssertTrue(isSaved)
        }
        let loaded: [Int64: MoodRecord] = await MoodFile(url: url, version: 1).load()
        XCTAssertEqual(loaded, [1: record(1, level: -20), 2: record(2, tempo: nil), 3: silent])
    }

    func testADamagedLineCostsOnlyItsOwnTrack() async throws {
        let file: MoodFile = MoodFile(url: url, version: 1)
        _ = await file.append(record(1))
        // A line cut short by a kill, then the app goes on writing.
        var bytes: Data = try Data(contentsOf: url)
        bytes.append(Data("\n{\"id\":2,\"hash\":\"h2\",\"feat".utf8))
        try bytes.write(to: url)
        _ = await file.append(record(3))
        let loaded: [Int64: MoodRecord] = await file.load()
        XCTAssertEqual(loaded, [1: record(1), 3: record(3)])
    }

    func testAnUnknownFileIsDroppedAndTheNextMeasureStartsAgain() async throws {
        for text: String in ["", "not json at all", "{\"mood\":99}\n{}", "\u{0}\u{1}\n\n"] {
            try write(text)
            let file: MoodFile = MoodFile(url: url, version: 1)
            let nothing: [Int64: MoodRecord] = await file.load()
            XCTAssertTrue(nothing.isEmpty)
            let isSaved: Bool = await file.append(record(1))
            XCTAssertTrue(isSaved)
            let loaded: [Int64: MoodRecord] = await file.load()
            XCTAssertEqual(loaded, [1: record(1)])
        }
    }

    func testTheDigestLeavesOutDeletedAndReplacedTracks() async {
        let records: [Int64: MoodRecord] = [
            1: record(1), 2: record(2, tempo: nil), 3: record(3), 4: record(4),
            5: MoodRecord(id: 5, hash: "h5", features: nil, seconds: 0.1),
        ]
        // 4 was deleted; 3 is another file now (a restore gave its ID to another track).
        let digest: MoodMeasurement.Digest = await MoodMeasurement.Digest.make(
            rows: [row(1), row(2), row(3, hash: "other"), row(5), row(6)], records: records)
        XCTAssertEqual(digest.measured, 2)
        XCTAssertEqual(digest.withoutTempo, 1)
        XCTAssertEqual(digest.secondsPerTrack, 0.5)
        XCTAssertEqual(digest.groups.count, 6)
        let ids: [Int64] = digest.groups.flatMap { (group: MoodMeasurement.Group) -> [Int64] in
            group.tracks.map { (track: MoodMeasurement.Track) -> Int64 in track.id }
        }
        XCTAssertEqual(ids.sorted(), [1, 2])

        let empty: MoodMeasurement.Digest = await MoodMeasurement.Digest.make(rows: [row(1)], records: [:])
        XCTAssertEqual(empty, MoodMeasurement.Digest())
    }

    func testTheReportCarriesNoTitles() async {
        let digest: MoodMeasurement.Digest = await MoodMeasurement.Digest.make(
            rows: [row(1), row(2)], records: [1: record(1), 2: record(2)])
        let text: String = MoodText.report(digest, total: 3, unreadable: 1)
        XCTAssertTrue(text.contains("2 di 3"))
        XCTAssertFalse(text.contains("inventato"))
        XCTAssertEqual(text.components(separatedBy: "\n").count, 2)
    }

    func testTheDemoNumbersFillEveryGroup() async {
        let rows: [TrackRow] = (1...60).map { (id: Int64) -> TrackRow in row(id) }
        var records: [Int64: MoodRecord] = [:]
        for item: TrackRow in rows { records[item.id] = MoodMeasurement.demoRecord(item) }
        let digest: MoodMeasurement.Digest = await MoodMeasurement.Digest.make(rows: rows, records: records)
        XCTAssertEqual(digest.measured, 60)
        for group: MoodMeasurement.Group in digest.groups { XCTAssertGreaterThanOrEqual(group.tracks.count, 3) }
    }
}
