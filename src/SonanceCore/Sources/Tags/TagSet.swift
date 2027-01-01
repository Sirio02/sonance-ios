// Tag value types shared by every tag reader (import pipeline, ADR 0019 and 0030; SPEC 9.2; origin: spike S0.5). Pure, no Foundation.

/// Embedded picture (cover art).
public struct TagArtwork: Sendable, Equatable {
    public var bytes: [UInt8]
    /// "image/png", "image/jpeg", ...
    public var mimeType: String
    /// ID3v2 / FLAC picture type (3 = front cover) when the container carries one.
    public var pictureType: Int?

    public init(bytes: [UInt8], mimeType: String, pictureType: Int? = nil) {
        self.bytes = bytes
        self.mimeType = mimeType
        self.pictureType = pictureType
    }
}

/// ReplayGain values (gain in dB, peak as linear sample value, 1.0 = full scale).
public struct ReplayGainValues: Sendable, Equatable {
    public var trackGainDB: Double?
    public var trackPeak: Double?
    public var albumGainDB: Double?
    public var albumPeak: Double?

    public init(
        trackGainDB: Double? = nil,
        trackPeak: Double? = nil,
        albumGainDB: Double? = nil,
        albumPeak: Double? = nil
    ) {
        self.trackGainDB = trackGainDB
        self.trackPeak = trackPeak
        self.albumGainDB = albumGainDB
        self.albumPeak = albumPeak
    }

    public var isEmpty: Bool {
        trackGainDB == nil && trackPeak == nil && albumGainDB == nil && albumPeak == nil
    }
}

/// The tags Sonance cares about, independent of the container they were read from.
/// Multi-value fields (several artists) are joined with "; " in `artist`.
public struct TagSet: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var trackTotal: Int?
    public var discNumber: Int?
    public var discTotal: Int?
    public var year: Int?
    public var genre: String?
    public var artwork: TagArtwork?
    public var replayGain: ReplayGainValues
    /// Gain derived from an iTunNORM (Sound Check) string, see `ReplayGain.parseITunNorm`.
    public var iTunNormGainDB: Double?
    /// MusicBrainz recording ID (lower-case UUID), as a tagger such as Picard writes it (ADR 0034 #3).
    public var recordingMBID: String?
    /// MusicBrainz release-group ID (lower-case UUID).
    public var releaseGroupMBID: String?
    /// ISRC, upper case without separators.
    public var isrc: String?

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        trackTotal: Int? = nil,
        discNumber: Int? = nil,
        discTotal: Int? = nil,
        year: Int? = nil,
        genre: String? = nil,
        artwork: TagArtwork? = nil,
        replayGain: ReplayGainValues = ReplayGainValues(),
        iTunNormGainDB: Double? = nil,
        recordingMBID: String? = nil,
        releaseGroupMBID: String? = nil,
        isrc: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.trackTotal = trackTotal
        self.discNumber = discNumber
        self.discTotal = discTotal
        self.year = year
        self.genre = genre
        self.artwork = artwork
        self.replayGain = replayGain
        self.iTunNormGainDB = iTunNormGainDB
        self.recordingMBID = recordingMBID
        self.releaseGroupMBID = releaseGroupMBID
        self.isrc = isrc
    }

    public var isEmpty: Bool { self == TagSet() }

    /// This set with every missing field taken from `lower` (this set wins on conflicts).
    public func filling(from lower: TagSet) -> TagSet {
        var result = self
        if result.title == nil { result.title = lower.title }
        if result.artist == nil { result.artist = lower.artist }
        if result.album == nil { result.album = lower.album }
        if result.albumArtist == nil { result.albumArtist = lower.albumArtist }
        if result.trackNumber == nil { result.trackNumber = lower.trackNumber }
        if result.trackTotal == nil { result.trackTotal = lower.trackTotal }
        if result.discNumber == nil { result.discNumber = lower.discNumber }
        if result.discTotal == nil { result.discTotal = lower.discTotal }
        if result.year == nil { result.year = lower.year }
        if result.genre == nil { result.genre = lower.genre }
        if result.artwork == nil { result.artwork = lower.artwork }
        if result.replayGain.trackGainDB == nil { result.replayGain.trackGainDB = lower.replayGain.trackGainDB }
        if result.replayGain.trackPeak == nil { result.replayGain.trackPeak = lower.replayGain.trackPeak }
        if result.replayGain.albumGainDB == nil { result.replayGain.albumGainDB = lower.replayGain.albumGainDB }
        if result.replayGain.albumPeak == nil { result.replayGain.albumPeak = lower.replayGain.albumPeak }
        if result.iTunNormGainDB == nil { result.iTunNormGainDB = lower.iTunNormGainDB }
        if result.recordingMBID == nil { result.recordingMBID = lower.recordingMBID }
        if result.releaseGroupMBID == nil { result.releaseGroupMBID = lower.releaseGroupMBID }
        if result.isrc == nil { result.isrc = lower.isrc }
        return result
    }
}
