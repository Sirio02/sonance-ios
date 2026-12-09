import Foundation
import XCTest
@testable import Sonance

/// The pure parts of the track list: sections and strip targets of a loaded list, and the play window.
@MainActor
final class TrackListLayoutTests: XCTestCase {
    private func row(_ id: Int64, key: String, hash: String = "h") -> TrackRow {
        TrackRow(id: id, title: "T\(id)", artist: nil, sortKey: key, contentHash: hash, fileExtension: "m4a")
    }

    func testIndexedLayoutGroupsRunsAndPointsStripAtFirstRow() {
        let rows: [TrackRow] = [
            row(1, key: "1 giorno"), row(2, key: "alba"), row(3, key: "anna"), row(4, key: "bruno"), row(5, key: "ziggy"),
            row(6, key: "ブルー"),
        ]
        let layout: TrackListModel.ListLayout = TrackListModel.layout(of: rows, indexed: true)
        XCTAssertEqual(layout.sections.map { (s: TrackListModel.ListSection) -> String in s.letter }, ["#", "A", "B", "Z", "#"])
        XCTAssertEqual(layout.sections[1].range, 1..<3)
        XCTAssertEqual(layout.sections[1].id, 2)
        // "#" appears twice in the sections but once in the strip, pointing at its first row.
        XCTAssertEqual(layout.stripTargets.map { (t: TrackListModel.StripTarget) -> String in t.letter }, ["#", "A", "B", "Z"])
        XCTAssertEqual(layout.stripTargets[0].rowID, 1)
        XCTAssertEqual(layout.stripTargets[2].rowID, 4)
    }

    func testUnindexedLayoutIsOneSectionWithoutStrip() {
        let rows: [TrackRow] = [row(7, key: "b"), row(8, key: "a")]
        let layout: TrackListModel.ListLayout = TrackListModel.layout(of: rows, indexed: false)
        XCTAssertEqual(layout.sections.count, 1)
        XCTAssertEqual(layout.sections[0].range, 0..<2)
        XCTAssertEqual(layout.sections[0].letter, "")
        XCTAssertTrue(layout.stripTargets.isEmpty)
    }

    func testEmptyLayoutHasNothing() {
        let layout: TrackListModel.ListLayout = TrackListModel.layout(of: [], indexed: true)
        XCTAssertTrue(layout.sections.isEmpty)
        XCTAssertTrue(layout.stripTargets.isEmpty)
    }

    func testSortChoiceIndexRules() {
        XCTAssertTrue(TrackSortChoice.title.hasIndex)
        XCTAssertTrue(TrackSortChoice.artist.hasIndex)
        XCTAssertFalse(TrackSortChoice.recent.hasIndex)
    }

    func testPlayWindowStartsAtTappedRowAndIsCapped() {
        let rows: [TrackRow] = (1...30).map { (i: Int) -> TrackRow in row(Int64(i), key: "k\(i)") }
        let window: [TrackRow] = LibraryPlayback.windowRows(rows, startAt: 5) { (_: TrackRow) -> Bool in true }
        XCTAssertEqual(window.count, LibraryPlayback.windowSize)
        XCTAssertEqual(window.first?.id, 6)
        XCTAssertEqual(window.last?.id, Int64(5 + LibraryPlayback.windowSize))
    }

    func testPlayWindowStopsAtEndOfList() {
        let rows: [TrackRow] = (1...5).map { (i: Int) -> TrackRow in row(Int64(i), key: "k\(i)") }
        let window: [TrackRow] = LibraryPlayback.windowRows(rows, startAt: 3) { (_: TrackRow) -> Bool in true }
        XCTAssertEqual(window.map { (r: TrackRow) -> Int64 in r.id }, [4, 5])
    }

    func testPlayWindowSkipsMissingFilesAndEmptyHashes() {
        let rows: [TrackRow] = [
            row(1, key: "a"), row(2, key: "b", hash: ""), row(3, key: "c"), row(4, key: "d"),
        ]
        let window: [TrackRow] = LibraryPlayback.windowRows(rows, startAt: 0) { (r: TrackRow) -> Bool in r.id != 3 }
        XCTAssertEqual(window.map { (r: TrackRow) -> Int64 in r.id }, [1, 4])
    }

    func testPlayWindowWithBadIndexIsEmpty() {
        let rows: [TrackRow] = [row(1, key: "a")]
        XCTAssertTrue(LibraryPlayback.windowRows(rows, startAt: 1) { (_: TrackRow) -> Bool in true }.isEmpty)
        XCTAssertTrue(LibraryPlayback.windowRows(rows, startAt: -1) { (_: TrackRow) -> Bool in true }.isEmpty)
    }
}
