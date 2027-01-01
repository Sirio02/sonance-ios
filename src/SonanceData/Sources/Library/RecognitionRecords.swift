import Foundation
import SonanceCore

// Sendable value types of the recognition store (slice 4.3b, ADR 0031 #5, migration 3). Titles, artists and file
// names live in the local database only: nothing here is logged or put in an error.

/// Separator of the `all_artists`, `roles` and `guests` columns: U+001F (unit separator), which no artist name contains.
enum ArtistListCodec {
    static let separator: Character = "\u{1F}"

    /// Joins names for storage; a name that holds the separator has it replaced by a space, empty names are dropped.
    static func join(_ names: [String]) -> String {
        var cleaned: [String] = []
        for name: String in names {
            let safe: String = name.replacingOccurrences(of: String(separator), with: " ")
            let trimmed: String = safe.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { cleaned.append(trimmed) }
        }
        return cleaned.joined(separator: String(separator))
    }

    static func split(_ text: String) -> [String] {
        return text.split(separator: separator, omittingEmptySubsequences: true).map { (part: Substring) -> String in
            return String(part)
        }
    }
}

/// A track that waits for its lookup (`LibraryStore.pendingRecognition`).
public struct RecognitionWorkItem: Sendable, Equatable {
    public let trackID: Int64
    /// The original file name (local only, never logged).
    public let sourceName: String?
    public let durationMs: Int?
    /// Folder of the import path ("" top level, nil when unknown).
    public let sourceFolder: String?
    /// Times the lookup was deferred because a provider was busy.
    public let attempts: Int

    public init(trackID: Int64, sourceName: String?, durationMs: Int?, sourceFolder: String?, attempts: Int) {
        self.trackID = trackID
        self.sourceName = sourceName
        self.durationMs = durationMs
        self.sourceFolder = sourceFolder
        self.attempts = attempts
    }
}

/// A `tagged` track to look up for its album and cover (ADR 0034 #5). Local only, never logged.
public struct EnrichmentWorkItem: Sendable, Equatable {
    public let trackID: Int64
    /// Title and first credited artist from the tags.
    public let title: String
    public let artist: String
    /// The track's album title, nil when it has none.
    public let albumTitle: String?
    /// `album.mbid` of that album: known means only the cover is missing.
    public let albumReleaseGroupMBID: String?
    public let durationMs: Int?
    public let recordingMBID: String?
    public let isrc: String?
    /// Times the lookup was deferred because a provider was busy.
    public let attempts: Int

    public init(
        trackID: Int64, title: String, artist: String, albumTitle: String?, albumReleaseGroupMBID: String?,
        durationMs: Int?, recordingMBID: String?, isrc: String?, attempts: Int
    ) {
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.albumReleaseGroupMBID = albumReleaseGroupMBID
        self.durationMs = durationMs
        self.recordingMBID = recordingMBID
        self.isrc = isrc
        self.attempts = attempts
    }
}

/// What an enrichment found (ADR 0034 #5). The store only fills what the track lacks.
public struct EnrichmentFill: Sendable, Equatable {
    public var recordingMBID: String?
    /// Album for a track without one (ignored when the track has an album).
    public var albumTitle: String?
    public var albumArtist: String?
    /// Stored as `album.mbid` when the album has none.
    public var releaseGroupMBID: String?
    public var year: Int?

    public init(
        recordingMBID: String? = nil, albumTitle: String? = nil, albumArtist: String? = nil,
        releaseGroupMBID: String? = nil, year: Int? = nil
    ) {
        self.recordingMBID = recordingMBID
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.releaseGroupMBID = releaseGroupMBID
        self.year = year
    }
}

/// The metadata `LibraryStore.applyRecognition` writes to a track. `artists` are in credit order, the main artist first;
/// the album artist is `albumArtist`, or the main artist when nil.
public struct AppliedMatch: Sendable, Equatable {
    public var title: String
    public var version: String?
    public var artists: [ArtistCredit]
    /// Nil keeps the track's current album.
    public var albumTitle: String?
    public var albumArtist: String?
    public var year: Int?
    public var recordingMBID: String?
    /// MusicBrainz release-group id: stored as `album.mbid` when the album has none.
    public var releaseGroupMBID: String?

    public init(
        title: String,
        version: String? = nil,
        artists: [ArtistCredit] = [],
        albumTitle: String? = nil,
        albumArtist: String? = nil,
        year: Int? = nil,
        recordingMBID: String? = nil,
        releaseGroupMBID: String? = nil
    ) {
        self.title = title
        self.version = version
        self.artists = artists
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.year = year
        self.recordingMBID = recordingMBID
        self.releaseGroupMBID = releaseGroupMBID
    }

    /// The match a stored candidate stands for (one tap in the review list). Credits: `allArtists` in order, primary
    /// except the `guests`; `artist` alone when `allArtists` is empty. Guests carried in the title ("Song (feat. A & B)")
    /// move to the featured credits (`GuestBracket`, ADR 0034 #8).
    public init(_ candidate: StoredCandidate, version: String? = nil) {
        var names: [String] = candidate.allArtists
        if names.isEmpty { names = [candidate.artist] }
        let (title, credits): (String, [ArtistCredit]) = AppliedMatch.credits(
            title: candidate.title, names: names, guests: candidate.guests)
        self.init(
            title: title, version: version, artists: credits, albumTitle: candidate.album,
            albumArtist: candidate.albumArtist, year: candidate.year, recordingMBID: candidate.recordingMBID,
            releaseGroupMBID: candidate.releaseGroupMBID)
    }

    /// The title to store and the credits of a catalog candidate (ADR 0066 #3): the names primary, except `guests` and
    /// those of the title's bracket, which are featured; the first name is primary whatever it is. With no named artist
    /// the title stays as it is (its guests alone would replace the track's credits).
    static func credits(title: String, names: [String], guests: [String] = []) -> (String, [ArtistCredit]) {
        let named: [String] = names.filter { (name: String) -> Bool in
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !named.isEmpty, let split: (title: String, guests: [String]) = GuestBracket.split(title) else {
            return (title, credits(names, featuring: guests))
        }
        let text: String = split.guests.first ?? ""
        let all: [String] = GuestBracket.merge(named, guestText: text)
        let added: Int = all.count - named.count
        var featured: [String] = guests + all.suffix(added)
        // A credited name the bracket says too: without it among the credits, the bracket would add more.
        for index: Int in named.indices.dropFirst() {
            var others: [String] = named
            others.remove(at: index)
            if GuestBracket.merge(others, guestText: text).count - others.count > added { featured.append(named[index]) }
        }
        return (split.title, credits(all, featuring: featured))
    }

    private static func credits(_ names: [String], featuring guests: [String]) -> [ArtistCredit] {
        let keys: Set<String> = Set(guests.map { (name: String) -> String in SearchKey.make(name) })
        var credits: [ArtistCredit] = []
        for (index, name) in names.enumerated() {
            let isGuest: Bool = index > 0 && keys.contains(SearchKey.make(name))
            credits.append(ArtistCredit(name: name, role: isGuest ? ArtistRole.featured : ArtistRole.primary))
        }
        return credits
    }

    /// The match to apply for a scored catalog entry (rank 0 candidate rules). An iTunes-only acceptance gives title
    /// and artists only (iTunes terms: matching only), so album, year and MusicBrainz ids are dropped.
    public init(matching candidate: ScoredCandidate, version: String?) {
        self.init(StoredCandidate(candidate, rank: 0), version: version)
        if !candidate.entry.source.isMusicBrainz {
            self.albumTitle = nil
            self.albumArtist = nil
            self.year = nil
            self.recordingMBID = nil
            self.releaseGroupMBID = nil
        }
    }

    /// Credits from a name alias, with the roles it remembers.
    public init(_ alias: NameAlias) {
        var names: [String] = alias.allArtists
        if names.isEmpty { names = [alias.artist] }
        // An alias holds what was applied (guests already moved, or a title the user typed): replayed as is.
        var credits: [ArtistCredit] = []
        for (index, name) in names.enumerated() {
            let known: Bool = index > 0 && alias.roles.indices.contains(index)
            credits.append(ArtistCredit(name: name, role: known ? alias.roles[index] : ArtistRole.primary))
        }
        self.init(
            title: alias.title, version: alias.version, artists: credits, albumTitle: alias.album,
            albumArtist: alias.albumArtist, year: nil, recordingMBID: alias.recordingMBID,
            releaseGroupMBID: alias.releaseGroupMBID)
    }
}

/// One stored candidate of a track (`recognition_candidate`), rank 0 = best.
public struct StoredCandidate: Sendable, Equatable {
    public var rank: Int
    /// `CatalogSource` raw value as stored (an unknown value from a newer app reads as `catalogSource == nil`).
    public var source: String
    public var title: String
    public var artist: String
    public var allArtists: [String]
    public var album: String?
    public var albumArtist: String?
    public var year: Int?
    public var recordingMBID: String?
    public var releaseGroupMBID: String?
    public var lengthMs: Int?
    public var score: Double
    /// Those of `allArtists` credited after a "feat." (empty on the rows of before migration 19).
    public var guests: [String]

    public init(
        rank: Int,
        source: String,
        title: String,
        artist: String,
        allArtists: [String],
        album: String? = nil,
        albumArtist: String? = nil,
        year: Int? = nil,
        recordingMBID: String? = nil,
        releaseGroupMBID: String? = nil,
        lengthMs: Int? = nil,
        score: Double,
        guests: [String] = []
    ) {
        self.rank = rank
        self.source = source
        self.title = title
        self.artist = artist
        self.allArtists = allArtists
        self.album = album
        self.albumArtist = albumArtist
        self.year = year
        self.recordingMBID = recordingMBID
        self.releaseGroupMBID = releaseGroupMBID
        self.lengthMs = lengthMs
        self.score = score
        self.guests = guests
    }

    /// From a scored catalog entry of the Core scorer.
    public init(_ scored: ScoredCandidate, rank: Int) {
        let entry: CatalogEntry = scored.entry
        self.init(
            rank: rank, source: entry.source.rawValue, title: entry.title, artist: entry.primaryArtist,
            allArtists: entry.allArtists, album: entry.albumTitle, albumArtist: entry.albumArtist, year: entry.year,
            recordingMBID: entry.recordingID, releaseGroupMBID: entry.releaseGroupID, lengthMs: entry.lengthMs,
            score: scored.score, guests: entry.guests)
    }

    public var catalogSource: CatalogSource? {
        return CatalogSource(rawValue: source)
    }
}

/// "Ricorda questa scelta": what a cleaned file name (by `SearchKey`) stands for. Checked before any network call.
public struct NameAlias: Sendable, Equatable {
    /// `SearchKey.make` of the cleaned file name.
    public var nameKey: String
    public var artist: String
    public var allArtists: [String]
    /// The role of each of `allArtists`. One that is missing is `primary`, and the first is `primary` anyway.
    public var roles: [ArtistRole]
    public var title: String
    public var version: String?
    public var album: String?
    public var albumArtist: String?
    public var recordingMBID: String?
    public var releaseGroupMBID: String?
    /// Set by the store on save (the value passed in is ignored).
    public var createdAt: Int64

    public init(
        nameKey: String,
        artist: String,
        allArtists: [String] = [],
        title: String,
        version: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        recordingMBID: String? = nil,
        releaseGroupMBID: String? = nil,
        createdAt: Int64 = 0,
        roles: [ArtistRole] = []
    ) {
        self.nameKey = nameKey
        self.artist = artist
        self.allArtists = allArtists
        self.roles = roles
        self.title = title
        self.version = version
        self.album = album
        self.albumArtist = albumArtist
        self.recordingMBID = recordingMBID
        self.releaseGroupMBID = releaseGroupMBID
        self.createdAt = createdAt
    }
}

/// Whether a cached provider answer found something.
public enum MetadataCacheStatus: String, Sendable, Equatable {
    case hit
    case miss
}

/// A non-expired row of `metadata_cache`.
public struct CachedResponse: Sendable, Equatable {
    public let status: MetadataCacheStatus
    /// The response body of a hit (nil for a miss).
    public let body: Data?
    public let expiresAt: Int64
}

/// Cover-art bookkeeping of an album.
public struct AlbumCoverInfo: Sendable, Equatable {
    /// MusicBrainz release-group id (`album.mbid`).
    public let releaseGroupMBID: String?
    /// File name in Library/Covers, nil until a cover was stored.
    public let coverFile: String?
    public let hasPalette: Bool
}

/// Tracks by recognition state, for Diagnostics ("Riconoscimento: ..."). Counts only.
public struct RecognitionCounts: Sendable, Equatable {
    /// Pending and due now (no back-off, or the back-off has passed).
    public var pendingReady: Int
    /// Pending but waiting for a busy provider (`rec_next_at` in the future).
    public var pendingWaiting: Int
    public var tagged: Int
    public var autoAccepted: Int
    public var toVerify: Int
    public var inbox: Int
    public var userConfirmed: Int
    /// `userConfirmed` split by how it was confirmed; the confirmations with no record are in no entry.
    public var confirmedBy: [RecognitionConfirmation: Int]

    public init(
        pendingReady: Int = 0,
        pendingWaiting: Int = 0,
        tagged: Int = 0,
        autoAccepted: Int = 0,
        toVerify: Int = 0,
        inbox: Int = 0,
        userConfirmed: Int = 0,
        confirmedBy: [RecognitionConfirmation: Int] = [:]
    ) {
        self.pendingReady = pendingReady
        self.pendingWaiting = pendingWaiting
        self.tagged = tagged
        self.autoAccepted = autoAccepted
        self.toVerify = toVerify
        self.inbox = inbox
        self.userConfirmed = userConfirmed
        self.confirmedBy = confirmedBy
    }

    public var pending: Int { return pendingReady + pendingWaiting }
    public var total: Int { return pending + tagged + autoAccepted + toVerify + inbox + userConfirmed }
}
