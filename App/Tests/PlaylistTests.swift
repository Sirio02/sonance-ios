import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Slices 7.1-7.2 (ADR 0048): the small rules of the playlist screens. The lists themselves are tested in the packages.
@MainActor
final class PlaylistTests: XCTestCase {
    func testTheYearStartsAtLocalMidnight() throws {
        var rome: Calendar = Calendar(identifier: .gregorian)
        rome.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        var utc: Calendar = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // 2026-12-31 23:30 UTC: already 2027 in Rome.
        let now: Int64 = 1_798_759_800_000
        XCTAssertEqual(PlaylistClock.yearStart(now: now, calendar: utc), 1_767_225_600_000)
        XCTAssertEqual(PlaylistClock.yearStart(now: now, calendar: rome), 1_798_758_000_000)
    }

    func testTheCollageTakesFourDifferentCoversOrOne() {
        let files: [String?] = ["a", nil, "a", "b", "c", "b", "d", "e"]
        XCTAssertEqual(PlaylistCollage.covers(of: files), ["a", "b", "c", "d"])
        XCTAssertEqual(PlaylistCollage.shown(["a", "b", "c", "d"]).count, 4)
        XCTAssertEqual(PlaylistCollage.shown(["a", "b", "c"]), ["a"])
        XCTAssertEqual(PlaylistCollage.shown([]), [])
    }

    func testANameIsTrimmedAndNeverEmpty() {
        XCTAssertEqual(PlaylistName.clean("  Viaggio di notte \n"), "Viaggio di notte")
        XCTAssertNil(PlaylistName.clean(" \n "))
        XCTAssertEqual(PlaylistName.clean(String(repeating: "a", count: 300))?.count, PlaylistName.maxLength)
    }

    func testTheDemoPlaylistsFollowTheRulesOfTheLibrary() {
        let demo: PlaylistDemo = PlaylistDemo(entries: [
            PlaylistDemo.Entry(id: 1, name: "Prima", trackIDs: [1, 2]),
            PlaylistDemo.Entry(id: 2, name: "Seconda", trackIDs: [3]),
        ])
        XCTAssertEqual(demo.add([2, 4], to: 2), 2)
        XCTAssertEqual(demo.add([4], to: 2), 0, "a track is in a playlist once")
        XCTAssertNil(demo.add([4], to: 9))
        XCTAssertEqual(demo.entry(id: 2)?.trackIDs, [3, 2, 4])
        XCTAssertEqual(demo.entries.map { (entry: PlaylistDemo.Entry) -> Int64 in entry.id }, [2, 1])
        XCTAssertEqual(demo.create(name: "Terza", trackIDs: []).id, 3)
        demo.delete(id: 1)
        XCTAssertFalse(demo.change(id: 1) { (entry: inout PlaylistDemo.Entry) in entry.name = "Altra" })
        XCTAssertEqual(demo.entries.map { (entry: PlaylistDemo.Entry) -> Int64 in entry.id }, [3, 2])
    }

    /// Nothing is written, and the pages are not told to read again.
    func testAnEmptyNameIsRefused() async {
        let library: PlaylistLibrary = PlaylistLibrary()
        let created: PlaylistTile? = await library.create(name: "  ")
        XCTAssertNil(created)
        let renamed: Bool = await library.rename(id: 1, name: " ")
        XCTAssertFalse(renamed)
        XCTAssertEqual(library.revision, 0)
        library.noteListening()
        XCTAssertEqual(library.revision, 1)
    }
}
