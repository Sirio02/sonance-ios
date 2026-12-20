import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Slice 5.5: the track's items of the player's menu, and the IO buffer choice read at launch.
@MainActor
final class PlayerTrackMenuTests: XCTestCase {
    func testTheSharedCopyHasAReadableNameAndGoesAway() async throws {
        let manager: FileManager = FileManager.default
        let base: URL = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }
        let source: URL = base.appending(path: "0f3a.m4a", directoryHint: .notDirectory)
        try Data([1, 2, 3]).write(to: source)
        let root: URL = base.appending(path: "shared", directoryHint: .isDirectory)

        let file: SharedTrackFile = try await SharedTrackFile.prepare(source, name: "Marea Alta - Dune", root: root)
        XCTAssertEqual(file.url.lastPathComponent, "Marea Alta - Dune.m4a")
        XCTAssertEqual(try Data(contentsOf: file.url), Data([1, 2, 3]))
        // A second share does not touch the copy of the first one, which may still be on its way.
        let second: SharedTrackFile = try await SharedTrackFile.prepare(source, name: "Marea Alta - Dune", root: root)
        XCTAssertTrue(manager.fileExists(atPath: file.url.path(percentEncoded: false)))

        file.delete()
        file.delete()
        second.delete()
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path(percentEncoded: false)), [])
        XCTAssertTrue(manager.fileExists(atPath: source.path(percentEncoded: false)), "the library keeps its file")
    }

    func testAMissingFileLeavesNothingBehind() async throws {
        let root: URL = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            _ = try await SharedTrackFile.prepare(root.appending(path: "gone.mp3"), name: "x", root: root)
            XCTFail("no file to share")
        } catch {
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false)), [])
        }
    }

    func testARowKeepsItsCreditsWithANewPalette() {
        let credits: [TrackCredit] = [TrackCredit(id: 1, name: "Uno"), TrackCredit(id: 2, name: "Due")]
        let row: TrackRow = TrackRow(id: 7, title: "Brano", artist: "Uno, Due", sortKey: "brano", credits: credits)
        XCTAssertEqual(row.with(palette: nil).credits, credits)
    }

    func testDestinationsOfTheSamePageAreEqual() {
        let a: LibraryDestination = .album(AlbumTile(id: 1, title: "A", artist: nil, trackCount: 3))
        let same: LibraryDestination = .album(AlbumTile(id: 1, title: "A", artist: nil, trackCount: 3))
        XCTAssertEqual(a, same)
        XCTAssertEqual(a.hashValue, same.hashValue)
        XCTAssertNotEqual(a, .artist(ArtistRow(id: 1, name: "A", trackCount: 3)))
    }

    func testTheStoredBufferChoiceIsShortUnlessChanged() {
        let key: String = "vinyl.ioBuffer"
        let before: String? = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(IOBufferChoice.stored, .ms2_5)
        UserDefaults.standard.set("system", forKey: key)
        XCTAssertEqual(IOBufferChoice.stored, .system)
        UserDefaults.standard.set("unknown", forKey: key)
        XCTAssertEqual(IOBufferChoice.stored, .ms2_5)
    }
}
