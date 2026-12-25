import Foundation
import SonanceCore
import SonanceData

enum LibraryDataError: Error {
    /// The database is still opening: callers stay in their loading state until `LibraryHost.revision` changes.
    case notReady
}

struct SearchResults: Sendable, Equatable {
    var tracks: [TrackRow] = []
    var albums: [AlbumTile] = []
    var artists: [ArtistRow] = []

    var isEmpty: Bool { return tracks.isEmpty && albums.isEmpty && artists.isEmpty }
}

/// The sort choices of the track list (persisted as the raw value under `library.sort`).
enum TrackSortChoice: String, CaseIterable, Identifiable, Sendable {
    case title
    case artist
    case recent

    var id: String { return rawValue }

    var storeSort: TrackSort {
        switch self {
        case .title: return .title
        case .artist: return .artist
        case .recent: return .recentlyAdded
        }
    }

    /// The A-Z index only makes sense for the text sorts.
    var hasIndex: Bool { return self != .recent }
}

/// What the library screens read: the store, or the invented demo library (`-library.demo`). Small queries are
/// converted on the main actor (hundreds of rows at most); the full track list pages off it (`TrackLoader`).
@MainActor
enum LibraryData {
    private static func openStore() throws -> LibraryStore {
        guard let store: LibraryStore = LibraryHost.shared.store else { throw LibraryDataError.notReady }
        return store
    }

    static func albums() async throws -> [AlbumTile] {
        if LibraryDemo.mode != nil { return LibraryDemo.albumTiles() }
        let records: [AlbumRecord] = try await openStore().albums()
        return records.map { (record: AlbumRecord) -> AlbumTile in AlbumTile(record) }
    }

    static func artists() async throws -> [ArtistRow] {
        if LibraryDemo.mode != nil { return LibraryDemo.artistRows() }
        let records: [ArtistRecord] = try await openStore().artists()
        return records.map { (record: ArtistRecord) -> ArtistRow in ArtistRow(record) }
    }

    static func tracks(albumID: Int64) async throws -> [TrackRow] {
        if LibraryDemo.mode != nil { return LibraryDemo.tracks(albumID: albumID) }
        let records: [TrackRecord] = try await openStore().tracks(albumID: albumID)
        return records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
    }

    /// The album page: owned tracks and, when known, the missing ones (ADR 0045).
    static func albumPage(albumID: Int64) async throws -> AlbumPage {
        if LibraryDemo.mode != nil { return LibraryDemo.albumPage(albumID: albumID) }
        let store: LibraryStore = try openStore()
        let records: [TrackRecord] = try await store.tracks(albumID: albumID)
        let answer: AlbumTracklistRecord? = try await store.albumTracklist(albumID: albumID)
        let rows: [TrackRow] = records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
        let found: [AlbumOrigin] = try await store.origins(albumID: albumID)
        let origins: [OriginCredit] = found.map { (origin: AlbumOrigin) -> OriginCredit in
            OriginCredit(itemID: origin.itemID, author: origin.author, licenseURL: origin.licenseURL)
        }
        let owned: [OwnedTrack] = records.map { (record: TrackRecord) -> OwnedTrack in OwnedTrack(record) }
        let catalog: [CatalogTrack] = answer?.tracks ?? []
        let match: AlbumTracklistMatch = AlbumTracklist.match(owned: owned, catalog: catalog)
        // After a miss every owned track is "extra": one that joined or changed later is a reason to ask again.
        let extras: Set<Int64> = Set(match.extraIDs)
        let newestExtra: Int64? = records.filter { (record: TrackRecord) -> Bool in extras.contains(record.id) }
            .map { (record: TrackRecord) -> Int64 in record.updatedAt }.max()
        // A free record is not in the catalog, and a namesake would list tracks it never had. An album of the user's that
        // only gained a few tracks from "Scopri" is looked up as before; a record of "Scopri" with one track of theirs is not.
        let free: Int = found.reduce(0) { (sum: Int, origin: AlbumOrigin) -> Int in sum + origin.trackCount }
        let isFree: Bool = free > 0 && free * 2 >= records.count
        let stale: Bool = !isFree && !records.isEmpty && AlbumTracklist.needsLookup(
            fetchedAt: answer?.fetchedAt, found: match.ownedCount > 0, newestExtraChangedAt: newestExtra,
            now: LibraryClock.nowMilliseconds())
        // A tracklist that no longer holds any owned track (they were corrected or removed) says nothing useful.
        if match.ownedCount == 0 {
            var page: AlbumPage = AlbumPage(rows: rows, needsLookup: stale)
            page.notInCatalog = !isFree && answer != nil && !stale
            page.origins = origins
            return page
        }
        var page: AlbumPage = AlbumPage(rows: rows, catalog: catalog, match: match, needsLookup: stale)
        page.origins = origins
        return page
    }

    static func tracks(artistID: Int64, limit: Int) async throws -> [TrackRow] {
        if LibraryDemo.mode != nil { return Array(LibraryDemo.tracks(artistID: artistID).prefix(limit)) }
        let records: [TrackRecord] = try await openStore().tracks(artistID: artistID, limit: limit)
        return records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
    }

    static func albums(artistID: Int64) async throws -> [AlbumTile] {
        if LibraryDemo.mode != nil { return LibraryDemo.albums(artistID: artistID) }
        let records: [AlbumRecord] = try await openStore().albums(artistID: artistID)
        return records.map { (record: AlbumRecord) -> AlbumTile in AlbumTile(record) }
    }

    /// One album or artist for its page; nil when the library no longer has it.
    static func album(id: Int64) async throws -> AlbumTile? {
        if LibraryDemo.mode != nil {
            return LibraryDemo.albumTiles().first { (tile: AlbumTile) -> Bool in tile.id == id }
        }
        return try await openStore().album(id: id).map { (record: AlbumRecord) -> AlbumTile in AlbumTile(record) }
    }

    static func artist(id: Int64) async throws -> ArtistRow? {
        if LibraryDemo.mode != nil {
            return LibraryDemo.artistRows().first { (row: ArtistRow) -> Bool in row.id == id }
        }
        return try await openStore().artist(id: id).map { (record: ArtistRecord) -> ArtistRow in ArtistRow(record) }
    }

    /// The artist's photo with its credits, nil without one (or when its file is gone, after a restore).
    static func artistPhoto(artistID: Int64) async throws -> ArtistPhoto? {
        if LibraryDemo.mode != nil { return LibraryDemo.artistPhoto(artistID: artistID) }
        let store: LibraryStore = try await openStore()
        if let choice: ArtistPhotoChoice = try await store.artistPhotoChoice(artistID: artistID) {
            guard case .own(let fileName) = choice, ArtistCatalog.fileExists(fileName) else { return nil }
            return ArtistPhoto(fileName: fileName, author: nil, license: nil, page: nil, isOwn: true)
        }
        guard let record: ArtistImageRecord = try await store.artistImage(artistID: artistID),
            let fileName: String = record.fileName, ArtistCatalog.fileExists(fileName)
        else { return nil }
        return ArtistPhoto(
            fileName: fileName, author: record.author, license: record.license,
            page: record.pageURL.flatMap { (text: String) -> URL? in URL(string: text) })
    }

    /// What the user decided about the artist's photo; nil for the automatic one.
    static func artistPhotoChoice(artistID: Int64) async throws -> ArtistPhotoChoice? {
        if LibraryDemo.mode != nil { return nil }
        return try await openStore().artistPhotoChoice(artistID: artistID)
    }

    /// Everything the info sheet shows about a track; nil when the library no longer has it.
    static func info(of row: TrackRow) async throws -> TrackInfo? {
        if LibraryDemo.mode != nil { return TrackInfo(demo: row) }
        let store: LibraryStore = try openStore()
        guard let record: TrackRecord = try await store.track(id: row.id) else { return nil }
        var info: TrackInfo = TrackInfo(record)
        info.origin = try await store.origin(trackID: row.id).map { (origin: TrackOrigin) -> OriginCredit in
            OriginCredit(itemID: origin.itemID, author: origin.author, licenseURL: origin.licenseURL)
        }
        return info
    }

    /// What "Modifica dati" starts from; nil when the library no longer has the track.
    static func draft(of row: TrackRow) async throws -> TrackDraft? {
        if LibraryDemo.mode != nil {
            return TrackDraft(
                title: row.title, artists: row.credits.isEmpty
                    ? [row.artist ?? ""] : row.credits.map { (artist: TrackCredit) -> String in artist.name },
                album: row.albumTitle)
        }
        return try await openStore().track(id: row.id).map { (record: TrackRecord) -> TrackDraft in TrackDraft(record) }
    }

    /// False when it could not be saved. The demo library changes nothing.
    static func correct(trackID: Int64, _ correction: TrackCorrection, opened: TrackCorrection) async -> Bool {
        if LibraryDemo.mode != nil { return true }
        return await RecognitionCoordinator.shared.correct(trackID: trackID, correction, opened: opened)
    }

    /// "Appena aggiunti": the newest tracks.
    static func recent(limit: Int) async throws -> [TrackRow] {
        if LibraryDemo.mode != nil { return Array(LibraryDemo.rows(sort: .recent).prefix(limit)) }
        let page: TrackPage = try await openStore().tracks(sort: .recentlyAdded, after: nil, limit: limit)
        return page.rows.map { (record: TrackRecord) -> TrackRow in TrackRow(record, sort: .recentlyAdded) }
    }

    // MARK: Playlists (ADR 0048)

    /// The seven automatic lists, always all of them.
    static func autoPlaylists() async throws -> [AutoPlaylistTile] {
        if LibraryDemo.mode != nil {
            return AutoPlaylist.allCases.map { (playlist: AutoPlaylist) -> AutoPlaylistTile in
                let rows: [TrackRow] = PlaylistDemo.shared.rows(of: playlist)
                return AutoPlaylistTile(
                    playlist: playlist, trackCount: rows.count,
                    collage: PlaylistCollage.covers(of: rows.map { (row: TrackRow) -> String? in row.coverFile }))
            }
        }
        let now: Int64 = LibraryClock.nowMilliseconds()
        let summaries: [AutoPlaylistSummary] = try await openStore().autoPlaylistSummaries(
            now: now, yearStart: PlaylistClock.yearStart(now: now))
        return summaries.map { (summary: AutoPlaylistSummary) -> AutoPlaylistTile in
            AutoPlaylistTile(playlist: summary.playlist, trackCount: summary.trackCount, collage: summary.coverFiles)
        }
    }

    static func autoPlaylistTracks(_ playlist: AutoPlaylist) async throws -> [TrackRow] {
        if LibraryDemo.mode != nil { return PlaylistDemo.shared.rows(of: playlist) }
        let now: Int64 = LibraryClock.nowMilliseconds()
        let records: [TrackRecord] = try await openStore().autoPlaylistTracks(
            playlist, now: now, yearStart: PlaylistClock.yearStart(now: now))
        return records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
    }

    /// The user's playlists, newest change first.
    static func playlists() async throws -> [PlaylistTile] {
        if LibraryDemo.mode != nil {
            return PlaylistDemo.shared.entries.map { (entry: PlaylistDemo.Entry) -> PlaylistTile in
                PlaylistDemo.shared.tile(entry)
            }
        }
        let records: [PlaylistRecord] = try await openStore().playlists()
        return await PlaylistLoader.tiles(records)
    }

    /// Nil when it was deleted.
    static func playlist(id: Int64) async throws -> PlaylistTile? {
        if LibraryDemo.mode != nil {
            return PlaylistDemo.shared.entry(id: id).map { (entry: PlaylistDemo.Entry) -> PlaylistTile in
                PlaylistDemo.shared.tile(entry)
            }
        }
        guard let record: PlaylistRecord = try await openStore().playlist(id: id) else { return nil }
        return await PlaylistLoader.tiles([record]).first
    }

    static func playlistTracks(id: Int64) async throws -> [TrackRow] {
        if LibraryDemo.mode != nil {
            return LibraryDemo.rows(ids: PlaylistDemo.shared.entry(id: id)?.trackIDs ?? [])
        }
        let records: [TrackRecord] = try await openStore().playlistTracks(id: id)
        return records.map { (record: TrackRecord) -> TrackRow in TrackRow(record) }
    }

    static func search(_ query: String) async throws -> SearchResults {
        if LibraryDemo.mode != nil { return demoSearch(query) }
        let store: LibraryStore = try openStore()
        let tracks: [TrackRecord] = try await store.search(query, limit: 50)
        let albums: [AlbumRecord] = try await store.searchAlbums(query, limit: 20)
        let artists: [ArtistRecord] = try await store.searchArtists(query, limit: 20)
        return SearchResults(
            tracks: tracks.map { (record: TrackRecord) -> TrackRow in TrackRow(record) },
            albums: albums.map { (record: AlbumRecord) -> AlbumTile in AlbumTile(record) },
            artists: artists.map { (record: ArtistRecord) -> ArtistRow in ArtistRow(record) })
    }

    private static func demoSearch(_ query: String) -> SearchResults {
        let folded: String = SearchKey.make(query)
        guard !folded.isEmpty else { return SearchResults() }
        let tracks: [TrackRow] = LibraryDemo.rows(sort: .title).filter { (row: TrackRow) -> Bool in
            SearchKey.make(row.title).contains(folded) || SearchKey.make(row.artist ?? "").contains(folded)
        }
        let albums: [AlbumTile] = LibraryDemo.albumTiles().filter { (tile: AlbumTile) -> Bool in
            SearchKey.make(tile.title).contains(folded)
        }
        let artists: [ArtistRow] = LibraryDemo.artistRows().filter { (row: ArtistRow) -> Bool in
            SearchKey.make(row.name).contains(folded)
        }
        return SearchResults(tracks: Array(tracks.prefix(50)), albums: albums, artists: artists)
    }
}

/// Looks for the playlists' pictures off the main actor.
enum PlaylistLoader {
    @concurrent
    static func tiles(_ records: [PlaylistRecord]) async -> [PlaylistTile] {
        return records.map { (record: PlaylistRecord) -> PlaylistTile in
            PlaylistTile(record, coverExists: record.coverFile.map(ArtistCatalog.fileExists) ?? false)
        }
    }
}

/// Pages the track list off the main actor and converts records to light rows there.
enum TrackLoader {
    struct Page: Sendable {
        let rows: [TrackRow]
        let next: TrackPageCursor?
    }

    @concurrent
    static func page(store: LibraryStore, sort: TrackSortChoice, after cursor: TrackPageCursor?, limit: Int) async throws
        -> Page
    {
        let page: TrackPage = try await store.tracks(sort: sort.storeSort, after: cursor, limit: limit)
        let rows: [TrackRow] = page.rows.map { (record: TrackRecord) -> TrackRow in
            TrackRow(record, sort: sort.storeSort)
        }
        return Page(rows: rows, next: page.next)
    }
}
