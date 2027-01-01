import Foundation
import XCTest
import SonanceCore
import SonanceData

/// `LibraryStore.recognitionAudit()` (slice 4.5). Every name here is invented.
final class RecognitionAuditTests: XCTestCase {
    private func track(
        _ number: Int,
        sourceName: String?,
        title: String,
        version: String? = nil,
        artists: [String],
        recognition: RecognitionState
    ) -> NewTrack {
        return NewTrack(
            contentHash: "audit-hash-\(number)", fileExtension: "m4a", byteSize: Int64(2000 + number), title: title,
            version: version, artists: artists.map { (name: String) -> ArtistCredit in ArtistCredit(name: name) },
            sourceName: sourceName, recognition: recognition)
    }

    func testAuditReturnsTheFieldsRecognitionAppliedInInsertionOrder() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(track(
            1, sourceName: "Alpha Trio - Night Road.m4a", title: "Night Road", artists: ["Alpha Trio", "Beta Duo"],
            recognition: .autoAccepted(score: 0.93, source: "mb_s")))
        _ = try await store.insertTrack(track(
            2, sourceName: "Gamma Solo - Glass Tower (Live).flac", title: "Glass Tower", version: "Live",
            artists: ["Gamma Solo"], recognition: .toVerify(score: 0.7, source: "mb_f")))
        _ = try await store.insertTrack(track(
            3, sourceName: "Untitled Jam.mp3", title: "Untitled Jam", artists: [], recognition: .pending))
        _ = try await store.insertTrack(track(
            4, sourceName: nil, title: "Added Without A Name", artists: ["Nobody"], recognition: .tagged))

        let entries: [RecognitionAuditEntry] = try await store.recognitionAudit()
        XCTAssertEqual(entries.count, 3, "a track without a stored file name is left out")
        XCTAssertEqual(entries[0].baseName, "Alpha Trio - Night Road")
        XCTAssertEqual(entries[0].state, .autoAccepted)
        XCTAssertEqual(entries[0].score, 0.93)
        XCTAssertEqual(entries[0].title, "Night Road")
        XCTAssertNil(entries[0].version)
        XCTAssertEqual(entries[0].primaryArtist, "Alpha Trio")
        XCTAssertEqual(entries[1].baseName, "Gamma Solo - Glass Tower (Live)")
        XCTAssertEqual(entries[1].state, .toVerify)
        XCTAssertEqual(entries[1].version, "Live")
        XCTAssertEqual(entries[2].baseName, "Untitled Jam")
        XCTAssertEqual(entries[2].state, .pending)
        XCTAssertNil(entries[2].score)
        XCTAssertNil(entries[2].primaryArtist)
    }

    func testAuditFeedsThePrecisionMeasurement() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(track(
            1, sourceName: "Alpha Trio - Night Road.m4a", title: "Night Road", artists: ["Alpha Trio"],
            recognition: .autoAccepted(score: 0.9, source: "mb_s")))
        _ = try await store.insertTrack(track(
            2, sourceName: "Delta Band - Quiet Hours.m4a", title: "Quiet Hours", artists: ["Someone Else"],
            recognition: .autoAccepted(score: 0.95, source: "mb_s")))
        let truth: [NameCorpusRow] = [
            NameCorpusRow(name: "Alpha Trio - Night Road", artists: ["Alpha Trio"], title: "Night Road", version: ""),
            NameCorpusRow(name: "Delta Band - Quiet Hours", artists: ["Delta Band"], title: "Quiet Hours", version: ""),
        ]
        let entries: [RecognitionAuditEntry] = try await store.recognitionAudit()
        let result: RecognitionPrecisionResult = RecognitionPrecision.audit(truth: truth, entries: entries)
        XCTAssertEqual(result.autoAccepted, 2)
        XCTAssertEqual(result.autoAcceptedCorrect, 1)
        XCTAssertEqual(result.wrongEntryIndices, [1])
    }

    func testAuditOfAnEmptyLibrary() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let entries: [RecognitionAuditEntry] = try await store.recognitionAudit()
        XCTAssertTrue(entries.isEmpty)
    }
}
