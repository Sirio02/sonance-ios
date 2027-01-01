import SonanceCore

// Sendable value types of the library (slice 4.1). Output records are built by `LibraryStore`; inputs have public
// initializers. Times are milliseconds since 1970.

/// Role of an artist on a track (ADR 0066). The credit at position 0 is always `primary`: the store sees to it.
public enum ArtistRole: String, Sendable, Equatable {
    case primary
    /// "feat."
    case featured
    /// "prod.": who made the track without performing on it. The same artist may be a performer of it too, once each.
    case producer
}

/// The user's opinion of a track. The raw value is what the database column holds. `disliked` ("Non mi piace") is gone from
/// the app since slice 10.5: older databases and backups still hold it, and it counts as no opinion.
/// Ratings are not part of `TrackRecord`: the app keeps them as ID sets (`LibraryStore.ratings()`).
public enum TrackRating: Int, Sendable, Equatable {
    case disliked = -1
    case none = 0
    case liked = 1
}

/// One credit on input: the artist's display name and role. The position is the index in the array.
public struct ArtistCredit: Sendable, Equatable {
    public var name: String
    public var role: ArtistRole

    public init(name: String, role: ArtistRole = .primary) {
        self.name = name
        self.role = role
    }
}

/// The credits of a track as they are shown (ADR 0066 #4).
public enum CreditLine {
    /// "A, B feat. C, D", without the producers; nil when nobody performs.
    public static func artists(_ credits: [ArtistCredit]) -> String? {
        let main: String = names(credits, .primary).joined(separator: ", ")
        let guests: String = names(credits, .featured).joined(separator: ", ")
        if main.isEmpty { return guests.isEmpty ? nil : guests }
        return guests.isEmpty ? main : main + " feat. " + guests
    }

    /// The names of the producers, in order.
    public static func producers(_ credits: [ArtistCredit]) -> [String] {
        return names(credits, .producer)
    }

    private static func names(_ credits: [ArtistCredit], _ role: ArtistRole) -> [String] {
        return credits.filter { (credit: ArtistCredit) -> Bool in
            credit.role == role && !credit.name.allSatisfy { (character: Character) -> Bool in character.isWhitespace }
        }.map { (credit: ArtistCredit) -> String in credit.name }
    }
}

/// The album a track belongs to, on input. Albums are matched by `SearchKey` of the title plus the album artist.
public struct AlbumRef: Sendable, Equatable {
    public var title: String
    /// Album artist. When nil the store uses the track's first artist (none: an album without an artist),
    /// so an untagged compilation splits per track artist until the import (4.2) supplies the album artist.
    public var artist: String?

    public init(title: String, artist: String? = nil) {
        self.title = title
        self.artist = artist
    }
}

/// One credit on output.
public struct TrackArtist: Sendable, Equatable {
    public let artistID: Int64
    public let name: String
    public let role: ArtistRole
    /// 0-based display position.
    public let position: Int
}

/// Input of `LibraryStore.insertTrack`.
public struct NewTrack: Sendable, Equatable {
    public var contentHash: String
    public var fileExtension: String
    public var byteSize: Int64
    public var durationMs: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var codec: String?
    public var title: String
    public var version: String?
    public var artists: [ArtistCredit]
    public var album: AlbumRef?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var genre: String?
    /// Original file name: local only, for the Inbox and re-recognition. Never logged.
    public var sourceName: String?
    public var recognition: RecognitionState
    public var recordingMBID: String?
    /// MusicBrainz release-group ID from the tags: stored as `album.mbid` when the album has none (ADR 0034 #4).
    public var releaseGroupMBID: String?
    /// ISRC from the tags (upper case, no separators).
    public var isrc: String?
    public var replayGain: ReplayGainValues
    public var itunnormGainDB: Double?
    /// Nil: the store's clock.
    public var addedAt: Int64?
    /// Cheap dedup key of the file (ADR 0030 #4); nil for a track that did not come through the import pipeline.
    public var partialKey: PartialKey?
    /// "<batch id>/" + `ImportPath.folder` of the import path, kept for "applica alla cartella" (the batch id keeps two
    /// imports that both hold an "Album/" folder apart). Nil for a track that did not come from a scanned source
    /// (picked or opened files). Local only, never logged.
    public var sourceFolder: String?
    /// Set for a track added from "Scopri" (ADR 0053): stored with it, and nothing is looked up online for its album.
    public var origin: TrackOrigin?

    public init(
        contentHash: String,
        fileExtension: String,
        byteSize: Int64,
        title: String,
        version: String? = nil,
        artists: [ArtistCredit] = [],
        album: AlbumRef? = nil,
        durationMs: Int? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        codec: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        genre: String? = nil,
        sourceName: String? = nil,
        recognition: RecognitionState = .pending,
        recordingMBID: String? = nil,
        releaseGroupMBID: String? = nil,
        isrc: String? = nil,
        replayGain: ReplayGainValues = ReplayGainValues(),
        itunnormGainDB: Double? = nil,
        addedAt: Int64? = nil,
        partialKey: PartialKey? = nil,
        sourceFolder: String? = nil,
        origin: TrackOrigin? = nil
    ) {
        self.contentHash = contentHash
        self.fileExtension = fileExtension
        self.byteSize = byteSize
        self.durationMs = durationMs
        self.sampleRate = sampleRate
        self.channels = channels
        self.codec = codec
        self.title = title
        self.version = version
        self.artists = artists
        self.album = album
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.genre = genre
        self.sourceName = sourceName
        self.recognition = recognition
        self.recordingMBID = recordingMBID
        self.releaseGroupMBID = releaseGroupMBID
        self.isrc = isrc
        self.replayGain = replayGain
        self.itunnormGainDB = itunnormGainDB
        self.addedAt = addedAt
        self.partialKey = partialKey
        self.sourceFolder = sourceFolder
        self.origin = origin
    }
}

/// A track as stored. `envelope` is not loaded (a later slice owns it).
public struct TrackRecord: Sendable, Equatable {
    public let id: Int64
    public let contentHash: String
    public let fileExtension: String
    public let byteSize: Int64
    /// Length of the audio FILE, whatever the cut; nil when unknown. For what compares the file with the catalogues
    /// (recognition, tracklists, lyrics). What the user sees and hears is `playedMs`.
    public let durationMs: Int?
    /// The part of the file that plays (ADR 0064).
    public let trim: TrackTrim
    public let sampleRate: Int?
    public let channels: Int?
    public let codec: String?
    public let title: String
    /// `SearchKey` of the title (sort key).
    public let titleKey: String
    public let version: String?
    public internal(set) var artists: [TrackArtist]
    public let albumID: Int64?
    public let albumTitle: String?
    public let trackNumber: Int?
    public let discNumber: Int?
    public let year: Int?
    public let genre: String?
    public let sourceName: String?
    public let recognition: RecognitionState
    public let recordingMBID: String?
    public let replayGain: ReplayGainValues
    public let itunnormGainDB: Double?
    public let addedAt: Int64
    public let updatedAt: Int64
    /// Folder of the import path ("" top level), nil when unknown.
    public let sourceFolder: String?
    /// MusicBrainz release-group id of the track's album (`album.mbid`).
    public let releaseGroupMBID: String?
    /// File name in Library/Covers of the track's album, nil until a cover was stored.
    public let coverFile: String?
    /// `SearchKey` of the name of the credit at position 0 ("" for a track without credits). The artist sort key.
    public let artistKey: String
    /// Pressing palette of the track's album (`album.palette`): nil without an album, when never computed, or when the
    /// stored text is not a valid `PaletteCodec` string. The player's disc reads it (slice 5.1).
    public let albumPalette: PressingPalette?

    /// How long the track plays: the file without what was cut. Nil when the file's length is unknown.
    public var playedMs: Int? {
        return durationMs.map { (fileMs: Int) -> Int in trim.playedMs(fileMs: fileMs) }
    }
}

public struct ArtistRecord: Sendable, Equatable {
    public let id: Int64
    public let name: String
    public let mbid: String?
    /// Distinct tracks with this artist credited (in any role) or as the album artist of their album.
    public let trackCount: Int
    public let createdAt: Int64
    /// The photo's file name, nil without one: the user's (Library/Covers, migration 11) or the automatic one
    /// (Library/Artists, migration 9).
    public let imageFile: String?
}

public struct AlbumRecord: Sendable, Equatable {
    public let id: Int64
    public let title: String
    public let albumArtistID: Int64?
    public let albumArtistName: String?
    public let year: Int?
    public let mbid: String?
    /// Nil when never set or when the stored text is not a valid `PaletteCodec` string.
    public let palette: PressingPalette?
    /// Opaque text written by the import slices (ADR 0012 `Album.sideBreaks`).
    public let sideBreaks: String?
    public let trackCount: Int
    public let createdAt: Int64
    /// File name in Library/Covers, nil until a cover was stored (migration 3).
    public let coverFile: String?
}

/// Sort orders of the paged track list.
public enum TrackSort: Sendable, Equatable {
    /// `title_key`, then id.
    case title
    /// Newest first ("Appena aggiunti"): `added_at` descending, then id descending.
    case recentlyAdded
    /// `artist_key`, then `title_key`, then id; tracks without an artist come after all the others (by title).
    case artist
}

/// Position in a keyset-paged list. Opaque: obtain it from `TrackPage.next`, pass it back unchanged.
public struct TrackPageCursor: Sendable, Equatable {
    let sort: TrackSort
    /// Title key (`.title`) or artist key (`.artist`; "" while inside the no-artist group).
    let textKey: String
    let number: Int64
    let id: Int64
    /// Title key of the last row for `.artist`; unused by the other sorts.
    var secondaryKey: String = ""
}

/// One page of tracks. `next` is nil on the last page.
public struct TrackPage: Sendable, Equatable {
    public let rows: [TrackRecord]
    public let next: TrackPageCursor?
}
