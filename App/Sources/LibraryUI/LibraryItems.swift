import Foundation
import SonanceCore
import SonanceData

/// An artist credited on a track: the player's artist name opens their page.
struct TrackCredit: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
}

/// The light values the library screens hold (ADR 0032 #2): a 10,000-track list is ~5 MB of these, never the full
/// `TrackRecord`s. Demo mode builds them directly with invented names.
struct TrackRow: Identifiable, Sendable, Equatable {
    let id: Int64
    let title: String
    /// "Remix", "Live": shown after the title. Nil without one, or when the title already says it.
    let version: String?
    /// Credited artists joined for display ("A, B feat. C"), nil when the track has none.
    let artist: String?
    /// `artist` without the guests, for the record's label, which has room for little; nil when there is no guest.
    let mainArtists: String?
    let albumID: Int64?
    let albumTitle: String?
    /// Length of the audio file, whole.
    let fileMs: Int?
    /// The user's cut (ADR 0064); `.whole` without one.
    let trim: TrackTrim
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
    /// Who performs it, in display order, each once.
    let credits: [TrackCredit]
    /// Who produced it: only the player says so (ADR 0066).
    let producers: [TrackCredit]

    /// How long the track plays: the file without what was cut.
    var durationMs: Int? { fileMs.map { (ms: Int) -> Int in trim.playedMs(fileMs: ms) } }

    /// `durationMs`: the file's length.
    init(
        id: Int64, title: String, artist: String?, albumID: Int64? = nil, albumTitle: String? = nil,
        durationMs: Int? = nil, trackNumber: Int? = nil, discNumber: Int? = nil, coverFile: String? = nil,
        sortKey: String, needsReview: Bool = false, contentHash: String = "", fileExtension: String = "",
        artistKey: String? = nil, palette: PressingPalette? = nil, credits: [TrackCredit] = [],
        trim: TrackTrim = .whole, version: String? = nil, producers: [TrackCredit] = [],
        mainArtists: String? = nil
    ) {
        self.id = id
        self.title = title
        self.version = version
        self.artist = artist
        self.mainArtists = mainArtists
        self.albumID = albumID
        self.albumTitle = albumTitle
        self.fileMs = durationMs
        self.trim = trim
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
        self.producers = producers
    }

    init(_ record: TrackRecord, sort: TrackSort = .title) {
        let sorted: [TrackArtist] = record.artists.sorted { (a: TrackArtist, b: TrackArtist) -> Bool in
            a.position < b.position
        }
        let names: [ArtistCredit] = sorted.map { (credit: TrackArtist) -> ArtistCredit in
            ArtistCredit(name: credit.name, role: credit.role)
        }
        let shown: String? = CreditLine.artists(names)
        let main: String? = CreditLine.artists(names.filter { (credit: ArtistCredit) -> Bool in credit.role == .primary })
        func each(_ isWanted: (ArtistRole) -> Bool) -> [TrackCredit] {
            var credits: [TrackCredit] = []
            for artist: TrackArtist in sorted
            where isWanted(artist.role) && !credits.contains(where: { (known: TrackCredit) -> Bool in known.id == artist.artistID }) {
                credits.append(TrackCredit(id: artist.artistID, name: artist.name))
            }
            return credits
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
            id: record.id, title: record.title, artist: shown,
            albumID: record.albumID, albumTitle: record.albumTitle, durationMs: record.durationMs,
            trackNumber: record.trackNumber, discNumber: record.discNumber, coverFile: record.coverFile,
            sortKey: key, needsReview: review, contentHash: record.contentHash, fileExtension: record.fileExtension,
            artistKey: record.artistKey.isEmpty ? nil : record.artistKey, palette: record.albumPalette,
            credits: each { (role: ArtistRole) -> Bool in role != .producer }, trim: record.trim,
            version: VersionLabel.shown(title: record.title, version: record.version),
            producers: each { (role: ArtistRole) -> Bool in role == .producer }, mainArtists: main == shown ? nil : main)
    }

    /// "Titolo · Remix", for the places that take one string.
    var fullTitle: String { return version.map { (version: String) -> String in "\(title) · \(version)" } ?? title }

    /// A track of "Scopri", not of the library (`GuestTrack`).
    var isGuest: Bool { return GuestTrack.isGuest(id) }

    /// The same row with the album palette set (computed at the first play of an album that had none).
    func with(palette: PressingPalette?) -> TrackRow { copy(palette: palette, trim: trim) }

    /// The same row with another cut.
    func with(trim: TrackTrim) -> TrackRow { copy(palette: palette, trim: trim) }

    private func copy(palette: PressingPalette?, trim: TrackTrim) -> TrackRow {
        TrackRow(
            id: id, title: title, artist: artist, albumID: albumID, albumTitle: albumTitle, durationMs: fileMs,
            trackNumber: trackNumber, discNumber: discNumber, coverFile: coverFile, sortKey: sortKey,
            needsReview: needsReview, contentHash: contentHash, fileExtension: fileExtension, artistKey: artistKey,
            palette: palette, credits: credits, trim: trim, version: version, producers: producers,
            mainArtists: mainArtists)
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
