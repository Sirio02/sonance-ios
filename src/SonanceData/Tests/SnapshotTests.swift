import Foundation
import SonanceCore
import SonanceData
import XCTest

/// `LibraryStore.snapshot(to:)` (slice 4.5, ADR 0033 #1). Every title, artist and file name here is invented.
final class SnapshotTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancesnapshot-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(_ name: String) -> URL {
        return directory.appendingPathComponent(name)
    }

    private func newTrack(_ number: Int, artist: String, album: String?) -> NewTrack {
        return NewTrack(
            contentHash: "hash\(number)",
            fileExtension: "m4a",
            byteSize: Int64(5000 + number),
            title: "Piece \(number)",
            artists: [ArtistCredit(name: artist, role: .primary)],
            album: album.map { (title: String) -> AlbumRef in AlbumRef(title: title) },
            recognition: .pending
        )
    }

    private func filledStore(at url: URL) async throws -> LibraryStore {
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let first: TrackRecord = try await store.insertTrack(newTrack(1, artist: "Alpha Trio", album: "First Record"))
        _ = try await store.insertTrack(newTrack(2, artist: "Alpha Trio", album: "First Record"))
        _ = try await store.insertTrack(newTrack(3, artist: "Beta Duo", album: "Second Record"))
        _ = try await store.insertTrack(newTrack(4, artist: "Gamma Solo", album: nil))
        if let albumID: Int64 = first.albumID {
            try await store.setAlbumCover(albumID: albumID, fileName: "1-abcdef-e.jpg")
        }
        return store
    }

    /// The user's artist photos exist nowhere else: the backup must list them with the covers.
    func testTheUsersArtistPhotosAreInTheBackup() async throws {
        let store: LibraryStore = try await filledStore(at: fileURL("live.sqlite"))
        let artists: [ArtistRecord] = try await store.artists()
        let first: Int64 = try XCTUnwrap(artists.first?.id)
        let last: Int64 = try XCTUnwrap(artists.last?.id)
        _ = try await store.setArtistPhotoChoice(artistID: first, .own(fileName: "own-artist-1.jpg"), at: 1)
        _ = try await store.setArtistPhotoChoice(artistID: last, .hidden, at: 1)
        let info: LibrarySnapshotInfo = try await store.snapshot(to: fileURL("copy.sqlite"))
        XCTAssertEqual(info.coverFiles, ["1-abcdef-e.jpg", "own-artist-1.jpg"])
    }

    func testSnapshotOpensAsALibraryWithTheSameCountsAndVersion() async throws {
        let store: LibraryStore = try await filledStore(at: fileURL("live.sqlite"))
        let target: URL = fileURL("copy.sqlite")
        let info: LibrarySnapshotInfo = try await store.snapshot(to: target)

        XCTAssertEqual(info.schemaVersion, LibrarySchema.latestVersion)
        XCTAssertEqual(info.trackCount, 4)
        XCTAssertEqual(info.albumCount, 2)
        XCTAssertEqual(info.artistCount, 3)
        XCTAssertEqual(info.audioFiles.map { (ref: LibraryFileRef) -> String in ref.name },
                       ["hash1.m4a", "hash2.m4a", "hash3.m4a", "hash4.m4a"])
        XCTAssertEqual(info.audioFiles.first?.byteSize, 5001)
        XCTAssertEqual(info.coverFiles, ["1-abcdef-e.jpg"])

        // The copy is a valid library of its own.
        do {
            let raw: SQLiteConnection = try SQLiteConnection(path: target.path)
            XCTAssertEqual(try raw.readUserVersion(), LibrarySchema.latestVersion)
        }
        let copy: LibraryStore = try LibraryStore(databaseURL: target)
        let copyCount: Int = try await copy.trackCount()
        XCTAssertEqual(copyCount, 4)
        let albums: [AlbumRecord] = try await copy.albums()
        XCTAssertEqual(albums.count, 2)
        let artists: [ArtistRecord] = try await copy.artists()
        XCTAssertEqual(artists.count, 3)
        let found: [TrackRecord] = try await copy.search("piece", limit: 10)
        XCTAssertEqual(found.count, 4, "the full-text index travels with the snapshot")
        let covers: Set<String> = try await copy.albumCoverFiles()
        XCTAssertEqual(covers, ["1-abcdef-e.jpg"])
    }

    func testSnapshotIsIndependentOfLaterWrites() async throws {
        let store: LibraryStore = try await filledStore(at: fileURL("live.sqlite"))
        let target: URL = fileURL("copy.sqlite")
        try await store.snapshot(to: target)
        _ = try await store.insertTrack(newTrack(9, artist: "Delta Band", album: "Third Record"))
        let live: Int = try await store.trackCount()
        XCTAssertEqual(live, 5)
        let copy: LibraryStore = try LibraryStore(databaseURL: target)
        let copied: Int = try await copy.trackCount()
        XCTAssertEqual(copied, 4)
    }

    func testSnapshotRefusesAnExistingTargetAndLeavesItUntouched() async throws {
        let store: LibraryStore = try await filledStore(at: fileURL("live.sqlite"))
        let target: URL = fileURL("existing.sqlite")
        try Data([1, 2, 3]).write(to: target)
        do {
            try await store.snapshot(to: target)
            XCTFail("an existing file must be refused")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.snapshotTargetExists)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data([1, 2, 3]))
        // The live database path is a file that exists: refused as well.
        do {
            try await store.snapshot(to: fileURL("live.sqlite"))
            XCTFail("the live database must never be the target")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.snapshotTargetExists)
        }
        let stillThere: Int = try await store.trackCount()
        XCTAssertEqual(stillThere, 4)
    }

    func testSnapshotIntoAMissingFolderFailsAndLeavesNothing() async throws {
        let store: LibraryStore = try await filledStore(at: fileURL("live.sqlite"))
        let target: URL = directory.appendingPathComponent("nowhere", isDirectory: true).appendingPathComponent("copy.sqlite")
        do {
            try await store.snapshot(to: target)
            XCTFail("a missing folder must fail")
        } catch {
            XCTAssertTrue(error is SQLiteError, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        // The store still works.
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 4)
    }

    func testSnapshotOfAnEmptyLibrary() async throws {
        let store: LibraryStore = try LibraryStore(databaseURL: fileURL("live.sqlite"))
        let info: LibrarySnapshotInfo = try await store.snapshot(to: fileURL("copy.sqlite"))
        XCTAssertEqual(info.trackCount, 0)
        XCTAssertEqual(info.albumCount, 0)
        XCTAssertEqual(info.artistCount, 0)
        XCTAssertTrue(info.audioFiles.isEmpty)
        XCTAssertTrue(info.coverFiles.isEmpty)
        let copy: LibraryStore = try LibraryStore(databaseURL: fileURL("copy.sqlite"))
        let copied: Int = try await copy.trackCount()
        XCTAssertEqual(copied, 0)
    }
}
