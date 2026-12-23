import Foundation
import XCTest
import SonanceCore
import SonanceData

/// A clock that advances by one millisecond on every read (the store reads it once per write).
private final class PlaylistClock: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var value: Int64 = 1_700_000_000_000

    func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// The user's playlists in the store (ADR 0048 #6 and #7). Every name here is invented.
final class PlaylistTests: XCTestCase {
    private func openStore() throws -> LibraryStore {
        let clock: PlaylistClock = PlaylistClock()
        return try LibraryStore.inMemory(clock: { () -> Int64 in clock.next() })
    }

    private func insert(
        _ store: LibraryStore, _ number: Int, album: String? = nil, durationMs: Int? = nil
    ) async throws -> Int64 {
        let record: TrackRecord = try await store.insertTrack(NewTrack(
            contentHash: "list-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(3000 + number),
            title: "Listed \(number)",
            artists: [ArtistCredit(name: "Ivy Lane", role: .primary)],
            album: album.map { (title: String) -> AlbumRef in AlbumRef(title: title) },
            durationMs: durationMs
        ))
        if let albumID: Int64 = record.albumID, let title: String = album {
            try await store.setAlbumCover(albumID: albumID, fileName: "cover-\(title).jpg")
        }
        return record.id
    }

    private func insertMany(_ store: LibraryStore, _ count: Int) async throws -> [Int64] {
        var result: [Int64] = []
        for number: Int in 1...count {
            let id: Int64 = try await insert(store, number)
            result.append(id)
        }
        return result
    }

    private func order(_ store: LibraryStore, _ playlist: Int64) async throws -> [Int64] {
        let rows: [TrackRecord] = try await store.playlistTracks(id: playlist)
        return rows.map { (row: TrackRecord) -> Int64 in row.id }
    }

    private func playlistRecord(_ store: LibraryStore, _ playlist: Int64) async throws -> PlaylistRecord {
        let found: PlaylistRecord? = try await store.playlist(id: playlist)
        return try XCTUnwrap(found)
    }

    private func updatedAt(_ store: LibraryStore, _ playlist: Int64) async throws -> Int64 {
        let found: PlaylistRecord = try await playlistRecord(store, playlist)
        return found.updatedAt
    }

    private func assertThrows(
        _ expected: LibraryError, _ label: String, _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("must throw: \(label)")
        } catch {
            XCTAssertEqual(error as? LibraryError, expected, label)
        }
    }

    // MARK: - Create and read

    func testANewPlaylistKeepsTheGivenOrderOnceEach() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 3)
        let made: PlaylistRecord = try await store.createPlaylist(name: "Evening", trackIDs: [t[2], 999, t[0], t[2], t[1]])
        XCTAssertEqual(made.name, "Evening")
        XCTAssertEqual(made.trackCount, 3)
        XCTAssertNil(made.coverFile)
        XCTAssertEqual(made.createdAt, made.updatedAt)
        let found: [Int64] = try await order(store, made.id)
        XCTAssertEqual(found, [t[2], t[0], t[1]])
        let read: PlaylistRecord? = try await store.playlist(id: made.id)
        XCTAssertEqual(read, made)
        let missing: PlaylistRecord? = try await store.playlist(id: made.id + 1)
        XCTAssertNil(missing)
    }

    func testAnEmptyPlaylist() async throws {
        let store: LibraryStore = try openStore()
        let made: PlaylistRecord = try await store.createPlaylist(name: "Later", trackIDs: [])
        XCTAssertEqual(made.trackCount, 0)
        XCTAssertEqual(made.durationMs, 0)
        XCTAssertEqual(made.collage, [])
        let found: [Int64] = try await order(store, made.id)
        XCTAssertEqual(found, [])
    }

    func testNamesAreCleaned() async throws {
        let store: LibraryStore = try openStore()
        let cases: [(String, String)] = [
            ("  Slow morning \n", "Slow morning"), ("Slow\nmorning", "Slow morning"), ("Slow\r\nmorning", "Slow morning"),
            (String(repeating: "a", count: 130), String(repeating: "a", count: 100)),
            (String(repeating: "a", count: 99) + " b", String(repeating: "a", count: 99)),
        ]
        for (raw, clean): (String, String) in cases {
            let made: PlaylistRecord = try await store.createPlaylist(name: raw, trackIDs: [])
            XCTAssertEqual(made.name, clean)
        }
        let made: PlaylistRecord = try await store.createPlaylist(name: "Slow morning", trackIDs: [])
        for empty: String in ["", "   ", "\n\r\n\t"] {
            await assertThrows(.emptyMetadata, "create") {
                _ = try await store.createPlaylist(name: empty, trackIDs: [])
            }
            await assertThrows(.emptyMetadata, "rename") { try await store.renamePlaylist(id: made.id, name: empty) }
            await assertThrows(.emptyMetadata, "duplicate") {
                _ = try await store.duplicatePlaylist(id: made.id, name: empty, coverFile: nil)
            }
        }
        let all: [PlaylistRecord] = try await store.playlists()
        XCTAssertEqual(all.count, cases.count + 1, "a refused name writes nothing; equal names are fine")
    }

    func testTheCollageAndTheDuration() async throws {
        let store: LibraryStore = try openStore()
        let e: Int64 = try await insert(store, 1, album: "E", durationMs: 1_000)
        let a: Int64 = try await insert(store, 2, album: "A", durationMs: 2_000)
        let bare: Int64 = try await insert(store, 3)
        let second: Int64 = try await insert(store, 4, album: "E", durationMs: 4_000)
        let c: Int64 = try await insert(store, 5, album: "C")
        let b: Int64 = try await insert(store, 6, album: "B", durationMs: 8_000)
        let d: Int64 = try await insert(store, 7, album: "D")
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: [bare, e, second, d, a, c, b])
        XCTAssertEqual(made.collage, ["cover-E.jpg", "cover-D.jpg", "cover-A.jpg", "cover-C.jpg"])
        XCTAssertEqual(made.durationMs, 15_000)
        XCTAssertEqual(made.trackCount, 7)
        try await store.reorderPlaylist(id: made.id, trackIDs: [b])
        let after: PlaylistRecord? = try await store.playlist(id: made.id)
        XCTAssertEqual(after?.collage, ["cover-B.jpg", "cover-E.jpg", "cover-D.jpg", "cover-A.jpg"])
    }

    func testTheLastEditedPlaylistIsFirst() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 2)
        let one: Int64 = try await store.createPlaylist(name: "One", trackIDs: [t[0]]).id
        let two: Int64 = try await store.createPlaylist(name: "Two", trackIDs: []).id
        var all: [PlaylistRecord] = try await store.playlists()
        XCTAssertEqual(all.map { (record: PlaylistRecord) -> Int64 in record.id }, [two, one])
        XCTAssertEqual(all.map { (record: PlaylistRecord) -> Int in record.trackCount }, [0, 1])
        _ = try await store.addToPlaylist(id: one, trackIDs: [t[1]])
        all = try await store.playlists()
        XCTAssertEqual(all.map { (record: PlaylistRecord) -> Int64 in record.id }, [one, two])
    }

    // MARK: - Tracks

    func testAddingCountsOnlyWhatIsNew() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 4)
        let id: Int64 = try await store.createPlaylist(name: "Mix", trackIDs: [t[0], t[1]]).id
        let added: Int = try await store.addToPlaylist(id: id, trackIDs: [t[1], t[3], 999, t[3], t[2]])
        XCTAssertEqual(added, 2)
        var found: [Int64] = try await order(store, id)
        XCTAssertEqual(found, [t[0], t[1], t[3], t[2]])
        let before: Int64 = try await updatedAt(store, id)
        let again: Int = try await store.addToPlaylist(id: id, trackIDs: [t[0], 999])
        XCTAssertEqual(again, 0)
        let after: Int64 = try await updatedAt(store, id)
        XCTAssertEqual(after, before, "nothing new is no edit")
        found = try await order(store, id)
        XCTAssertEqual(found, [t[0], t[1], t[3], t[2]])
    }

    func testRemoveThenAddKeepsTheOrder() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 5)
        let id: Int64 = try await store.createPlaylist(name: "Mix", trackIDs: Array(t.prefix(4))).id
        let before: Int64 = try await updatedAt(store, id)
        try await store.removeFromPlaylist(id: id, trackIDs: [t[4], 999])
        let same: Int64 = try await updatedAt(store, id)
        XCTAssertEqual(same, before, "tracks that are not in it are skipped")
        try await store.removeFromPlaylist(id: id, trackIDs: [t[1], 999, t[3], t[1]])
        let after: Int64 = try await updatedAt(store, id)
        XCTAssertGreaterThan(after, before)
        _ = try await store.addToPlaylist(id: id, trackIDs: [t[4], t[1]])
        let found: [Int64] = try await order(store, id)
        XCTAssertEqual(found, [t[0], t[2], t[4], t[1]])
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 5, "the library keeps them")
    }

    func testReorderPutsTheListedTracksFirst() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 5)
        let id: Int64 = try await store.createPlaylist(name: "Mix", trackIDs: Array(t.prefix(4))).id
        try await store.reorderPlaylist(id: id, trackIDs: [t[3], t[2], t[1], t[0]])
        var found: [Int64] = try await order(store, id)
        XCTAssertEqual(found, [t[3], t[2], t[1], t[0]])
        // A stale list: a track that is gone, one that is not in the playlist, a repeat, two tracks missing.
        try await store.reorderPlaylist(id: id, trackIDs: [t[0], 999, t[4], t[2], t[0]])
        found = try await order(store, id)
        XCTAssertEqual(found, [t[0], t[2], t[3], t[1]])
        let before: Int64 = try await updatedAt(store, id)
        try await store.reorderPlaylist(id: id, trackIDs: found)
        let after: Int64 = try await updatedAt(store, id)
        XCTAssertEqual(after, before, "the same order is no edit")
        _ = try await store.addToPlaylist(id: id, trackIDs: [t[4]])
        found = try await order(store, id)
        XCTAssertEqual(found.last, t[4])
    }

    func testADeletedTrackLeavesItsPlaylists() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 3)
        let id: Int64 = try await store.createPlaylist(name: "Mix", trackIDs: t).id
        _ = try await store.deleteTrack(id: t[1])
        let found: [Int64] = try await order(store, id)
        XCTAssertEqual(found, [t[0], t[2]])
        let after: PlaylistRecord = try await playlistRecord(store, id)
        XCTAssertEqual(after.trackCount, 2)
    }

    // MARK: - Edits

    func testRenameCoverAndDelete() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 1)
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: t)
        try await store.renamePlaylist(id: made.id, name: " Night ")
        let renamed: PlaylistRecord = try await playlistRecord(store, made.id)
        XCTAssertEqual(renamed.name, "Night")
        XCTAssertGreaterThan(renamed.updatedAt, made.updatedAt)
        XCTAssertEqual(renamed.createdAt, made.createdAt)
        try await store.setPlaylistCover(id: made.id, fileName: "playlist-1.jpg")
        let covered: PlaylistRecord = try await playlistRecord(store, made.id)
        XCTAssertEqual(covered.coverFile, "playlist-1.jpg")
        XCTAssertGreaterThan(covered.updatedAt, renamed.updatedAt)
        try await store.setPlaylistCover(id: made.id, fileName: nil)
        let bare: PlaylistRecord = try await playlistRecord(store, made.id)
        XCTAssertNil(bare.coverFile)
        try await store.deletePlaylist(id: made.id)
        let all: [PlaylistRecord] = try await store.playlists()
        XCTAssertEqual(all, [])
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 1)
    }

    func testADuplicateIsIndependent() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 3)
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: [t[2], t[0], t[1]])
        try await store.removeFromPlaylist(id: made.id, trackIDs: [t[0]])
        let copy: PlaylistRecord = try await store.duplicatePlaylist(id: made.id, name: "Mix 2", coverFile: nil)
        XCTAssertNotEqual(copy.id, made.id)
        XCTAssertEqual(copy.name, "Mix 2")
        XCTAssertEqual(copy.trackCount, 2)
        _ = try await store.addToPlaylist(id: copy.id, trackIDs: [t[0]])
        try await store.deletePlaylist(id: made.id)
        let found: [Int64] = try await order(store, copy.id)
        XCTAssertEqual(found, [t[2], t[1], t[0]])
    }

    func testAnUnknownPlaylistThrowsNotFound() async throws {
        let store: LibraryStore = try openStore()
        let t: [Int64] = try await insertMany(store, 1)
        await assertThrows(.notFound, "tracks") { _ = try await store.playlistTracks(id: 5) }
        await assertThrows(.notFound, "rename") { try await store.renamePlaylist(id: 5, name: "Mix") }
        await assertThrows(.notFound, "duplicate") {
            _ = try await store.duplicatePlaylist(id: 5, name: "Mix", coverFile: nil)
        }
        await assertThrows(.notFound, "delete") { try await store.deletePlaylist(id: 5) }
        await assertThrows(.notFound, "add") { _ = try await store.addToPlaylist(id: 5, trackIDs: t) }
        await assertThrows(.notFound, "remove") { try await store.removeFromPlaylist(id: 5, trackIDs: t) }
        await assertThrows(.notFound, "reorder") { try await store.reorderPlaylist(id: 5, trackIDs: t) }
        await assertThrows(.notFound, "cover") { try await store.setPlaylistCover(id: 5, fileName: "playlist-1.jpg") }
        let all: [PlaylistRecord] = try await store.playlists()
        XCTAssertEqual(all, [], "a refused duplicate leaves nothing behind")
    }

    // MARK: - Covers and backup

    func testTheOwnCoversAreListedAndADuplicateKeepsItsOwn() async throws {
        let store: LibraryStore = try openStore()
        let none: [String] = try await store.playlistCoverFiles()
        XCTAssertEqual(none, [])
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: [])
        _ = try await store.createPlaylist(name: "No picture", trackIDs: [])
        try await store.setPlaylistCover(id: made.id, fileName: "playlist-2.jpg")
        let one: [String] = try await store.playlistCoverFiles()
        XCTAssertEqual(one, ["playlist-2.jpg"])
        let copy: PlaylistRecord = try await store.duplicatePlaylist(
            id: made.id, name: "Mix 2", coverFile: "playlist-1.jpg")
        XCTAssertEqual(copy.coverFile, "playlist-1.jpg")
        let both: [String] = try await store.playlistCoverFiles()
        XCTAssertEqual(both, ["playlist-1.jpg", "playlist-2.jpg"])
        try await store.deletePlaylist(id: made.id)
        let left: [String] = try await store.playlistCoverFiles()
        XCTAssertEqual(left, ["playlist-1.jpg"])
    }

    func testTheSnapshotCarriesThePlaylistsAndTheirCovers() async throws {
        let folder: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonanceplaylists-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store: LibraryStore = try openStore()
        let first: Int64 = try await insert(store, 1, album: "A")
        let second: Int64 = try await insert(store, 2)
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: [second, first])
        try await store.setPlaylistCover(id: made.id, fileName: "playlist-1.jpg")
        let target: URL = folder.appendingPathComponent("copy.sqlite")
        let info: LibrarySnapshotInfo = try await store.snapshot(to: target)
        XCTAssertEqual(info.coverFiles, ["cover-A.jpg", "playlist-1.jpg"])
        let copy: LibraryStore = try LibraryStore(databaseURL: target)
        let live: [PlaylistRecord] = try await store.playlists()
        let copied: [PlaylistRecord] = try await copy.playlists()
        XCTAssertEqual(copied, live)
        let found: [Int64] = try await order(copy, made.id)
        XCTAssertEqual(found, [second, first])
    }
}
