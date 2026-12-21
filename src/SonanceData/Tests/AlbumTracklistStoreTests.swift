import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Migration 8 and the stored tracklists of the albums (slice 6.1). Every name is invented.
final class AlbumTracklistStoreTests: XCTestCase {
    private let edition: CatalogEdition = CatalogEdition(
        releaseID: "release-1", date: "1999",
        tracks: [
            CatalogTrack(disc: 1, number: 1, title: "Lanterna", artist: "Banda Uno", lengthMs: 200_000, recordingID: "rec-1"),
            CatalogTrack(disc: 2, number: 1, title: "Scogliera"),
        ])

    /// A track in album "Porto" and the album's ID.
    private func insert(_ store: LibraryStore, group: String? = nil) async throws -> (track: Int64, album: Int64) {
        let track: TrackRecord = try await store.insertTrack(
            NewTrack(
                contentHash: "list-1", fileExtension: "m4a", byteSize: 10, title: "Lanterna",
                artists: [ArtistCredit(name: "Banda Uno")], album: AlbumRef(title: "Porto"), releaseGroupMBID: group))
        return (track.id, try XCTUnwrap(track.albumID))
    }

    func testAFoundEditionIsReadBackAndLeavesTheAlbumAlone() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let ids: (track: Int64, album: Int64) = try await insert(store)
        let before: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertNil(before)
        let stored: Bool = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        XCTAssertTrue(stored)
        let read: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertEqual(read, AlbumTracklistRecord(releaseMBID: "release-1", tracks: edition.tracks, fetchedAt: 777))
        let album: AlbumRecord? = try await store.album(id: ids.album)
        XCTAssertNil(album?.mbid, "a group found by name decides nothing else")
        // The catalog's tracks are not library tracks.
        let found: [TrackRecord] = try await store.search("Scogliera", limit: 10)
        XCTAssertTrue(found.isEmpty)
        XCTAssertEqual(album?.trackCount, 1)
    }

    func testASecondAnswerReplacesTheFirst() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let ids: (track: Int64, album: Int64) = try await insert(store, group: "rg-1")
        _ = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        let shorter: CatalogEdition = CatalogEdition(
            releaseID: "release-2", date: nil, tracks: [CatalogTrack(disc: 1, number: 1, title: "Lanterna")])
        _ = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: shorter, askedAt: 778)
        let read: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertEqual(read?.releaseMBID, "release-2")
        XCTAssertEqual(read?.tracks, shorter.tracks)
    }

    func testAnAnswerForAnotherGroupIsRefused() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let ids: (track: Int64, album: Int64) = try await insert(store, group: "rg-1")
        let stored: Bool = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-2", edition: edition, askedAt: 777)
        XCTAssertFalse(stored)
        let missed: Bool = try await store.storeTracklistMiss(albumID: ids.album, releaseGroupMBID: nil, askedAt: 900)
        XCTAssertFalse(missed, "it was searched by name, and meanwhile the album got its group")
        let gone: Bool = try await store.storeTracklist(albumID: 999, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        XCTAssertFalse(gone)
        let read: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertNil(read)
    }

    func testAMissIsRememberedButNeverTakesATracklistAway() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let ids: (track: Int64, album: Int64) = try await insert(store)
        _ = try await store.storeTracklistMiss(albumID: ids.album, releaseGroupMBID: nil, askedAt: 900)
        let miss: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertNotNil(miss)
        XCTAssertNil(miss?.releaseMBID)
        XCTAssertEqual(miss?.tracks, [])

        _ = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        let kept: Bool = try await store.storeTracklistMiss(albumID: ids.album, releaseGroupMBID: nil, askedAt: 900)
        XCTAssertTrue(kept)
        let read: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertEqual(read?.tracks, edition.tracks)
        XCTAssertEqual(read?.fetchedAt, 900)
    }

    func testAnAnswerIsIgnoredOnceTheAlbumHasAnotherGroup() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let ids: (track: Int64, album: Int64) = try await insert(store)
        _ = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        let match: AppliedMatch = AppliedMatch(title: "Lanterna", releaseGroupMBID: "rg-2")
        _ = try await store.applyRecognition(trackID: ids.track, state: .userConfirmed, match: match, candidates: [])
        let read: AlbumTracklistRecord? = try await store.albumTracklist(albumID: ids.album)
        XCTAssertNil(read)
    }

    func testTheTracklistGoesAwayWithTheAlbum() async throws {
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let ids: (track: Int64, album: Int64) = try await insert(store)
        _ = try await store.storeTracklist(albumID: ids.album, releaseGroupMBID: "rg-1", edition: edition, askedAt: 777)
        _ = try await store.deleteTrack(id: ids.track)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        for table: String in ["album", "album_tracklist", "album_catalog_track"] {
            let statement: SQLiteStatement = try check.prepare("SELECT count(*) FROM \(table)")
            XCTAssertTrue(try statement.step())
            XCTAssertEqual(statement.columnInt64(at: 0), 0, table)
        }
    }
}
