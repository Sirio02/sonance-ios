import Foundation
import SonanceCore
import SonanceData

/// An artist credited on a track: the player's menu opens their page.
struct TrackCredit: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
}

/// The light values the library screens hold (ADR 0032 #2): a 10,000-track list is ~5 MB of these, never the full
/// `TrackRecord`s. Demo mode builds them directly with invented names.
struct TrackRow: Identifiable, Sendable, Equatable {
    let id: Int64
    let title: String
    /// Credited artists joined for display ("A, B"), nil when the track has none.
    let artist: String?
    let albumID: Int64?
    let albumTitle: String?
    let durationMs: Int?
    let trackNumber: Int?
    let discNumber: Int?
    /// File name in `Covers/`, nil when the album has no cover.
    let coverFile: String?
    /// Key of the current sort (title key or artist key): the A–Z index reads its first character.
    let sortKey: String
    /// Inbox or "da verificare": the row shows a small marker.
    let needsReview: Bool
    let contentHash: String
    let fileExtension: String
    /// `SearchKey` of the first credited artist (nil: none): the queue's shuffle keeps equal artists apart.
    let artistKey: String?
    /// Pressing palette of the album (nil: no album, or not computed yet): the player's disc (slice 5.1).
    let palette: PressingPalette?
    /// The credited artists in display order, each once.
    let credits: [TrackCredit]

    init(
        id: Int64, title: String, artist: String?, albumID: Int64? = nil, albumTitle: String? = nil,
        durationMs: Int? = nil, trackNumber: Int? = nil, discNumber: Int? = nil, coverFile: String? = nil,
        sortKey: String, needsReview: Bool = false, contentHash: String = "", fileExtension: String = "",
        artistKey: String? = nil, palette: PressingPalette? = nil, credits: [TrackCredit] = []
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.albumID = albumID
        self.albumTitle = albumTitle
        self.durationMs = durationMs
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.coverFile = coverFile
        self.sortKey = sortKey
        self.needsReview = needsReview
        self.contentHash = contentHash
        self.fileExtension = fileExtension
        self.artistKey = artistKey
        self.palette = palette
        self.credits = credits
    }

    init(_ record: TrackRecord, sort: TrackSort = .title) {
        let sorted: [TrackArtist] = record.artists.sorted { (a: TrackArtist, b: TrackArtist) -> Bool in
            a.position < b.position
        }
        let names: [String] = sorted.map { (credit: TrackArtist) -> String in credit.name }
        var credits: [TrackCredit] = []
        for artist: TrackArtist in sorted
        where !credits.contains(where: { (known: TrackCredit) -> Bool in known.id == artist.artistID }) {
            credits.append(TrackCredit(id: artist.artistID, name: artist.name))
        }
        let key: String
        switch sort {
        case .artist: key = record.artistKey
        case .title, .recentlyAdded: key = record.titleKey
        }
        var review: Bool = false
        switch record.recognition {
        case .inbox, .toVerify: review = true
        default: review = false
        }
        self.init(
            id: record.id, title: record.title, artist: names.isEmpty ? nil : names.joined(separator: ", "),
            albumID: record.albumID, albumTitle: record.albumTitle, durationMs: record.durationMs,
            trackNumber: record.trackNumber, discNumber: record.discNumber, coverFile: record.coverFile,
            sortKey: key, needsReview: review, contentHash: record.contentHash, fileExtension: record.fileExtension,
            artistKey: record.artistKey.isEmpty ? nil : record.artistKey, palette: record.albumPalette,
            credits: credits)
    }

    /// A track of "Scopri", not of the library (`GuestTrack`).
    var isGuest: Bool { return GuestTrack.isGuest(id) }

    /// The same row with the album palette set (computed at the first play of an album that had none).
    func with(palette: PressingPalette?) -> TrackRow {
        TrackRow(
            id: id, title: title, artist: artist, albumID: albumID, albumTitle: albumTitle, durationMs: durationMs,
            trackNumber: trackNumber, discNumber: discNumber, coverFile: coverFile, sortKey: sortKey,
            needsReview: needsReview, contentHash: contentHash, fileExtension: fileExtension, artistKey: artistKey,
            palette: palette, credits: credits)
    }
}

struct AlbumTile: Identifiable, Sendable, Equatable {
    let id: Int64
    let title: String
    let artist: String?
    let year: Int?
    let trackCount: Int
    let coverFile: String?
    /// The pressing palette: the fallback disc is drawn in it when there is no cover.
    let palette: PressingPalette?

    init(
        id: Int64, title: String, artist: String?, year: Int? = nil, trackCount: Int, coverFile: String? = nil,
        palette: PressingPalette? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.trackCount = trackCount
        self.coverFile = coverFile
        self.palette = palette
    }

    init(_ record: AlbumRecord) {
        self.init(
            id: record.id, title: record.title, artist: record.albumArtistName, year: record.year,
            trackCount: record.trackCount, coverFile: record.coverFile, palette: record.palette)
    }
}

struct ArtistRow: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
    let trackCount: Int
    /// The photo's file name in `Artists/`, nil without one: the monogram shows.
    let imageFile: String?

    init(id: Int64, name: String, trackCount: Int, imageFile: String? = nil) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.imageFile = imageFile
    }

    init(_ record: ArtistRecord) {
        self.init(
            id: record.id, name: record.name, trackCount: record.trackCount, imageFile: record.imageFile)
    }
}
