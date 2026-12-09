// One field of the tag "read yes/no" table per format and reader (ADR 0019; origin: spike S0.5). Pure, no Foundation.

public enum TagField: String, Sendable, CaseIterable {
    case title
    case artist
    case album
    case albumArtist
    case track
    case disc
    case year
    case genre
    case artwork
    case replayGainTrack
    case replayGainAlbum
    case iTunNorm

    /// Largest accepted difference between two gains (dB).
    public static let gainTolerance: Double = 0.01
    /// Largest accepted difference between two peaks (linear).
    public static let peakTolerance: Double = 0.001

    /// The field carries a value in `tags`.
    public func isPresent(in tags: TagSet) -> Bool {
        switch self {
        case .title: return Self.hasText(tags.title)
        case .artist: return Self.hasText(tags.artist)
        case .album: return Self.hasText(tags.album)
        case .albumArtist: return Self.hasText(tags.albumArtist)
        case .track: return tags.trackNumber != nil
        case .disc: return tags.discNumber != nil
        case .year: return tags.year != nil
        case .genre: return Self.hasText(tags.genre)
        case .artwork:
            guard let artwork = tags.artwork else { return false }
            return !artwork.bytes.isEmpty
        case .replayGainTrack: return tags.replayGain.trackGainDB != nil
        case .replayGainAlbum: return tags.replayGain.albumGainDB != nil
        case .iTunNorm: return tags.iTunNormGainDB != nil
        }
    }

    /// The field read in `actual` equals the one in `expected`. Both absent counts as a match.
    /// Gains compare with `gainTolerance`, peaks with `peakTolerance`, artwork by bytes only.
    public func matches(_ actual: TagSet, expected: TagSet) -> Bool {
        switch self {
        case .title: return Self.normalized(actual.title) == Self.normalized(expected.title)
        case .artist: return Self.normalized(actual.artist) == Self.normalized(expected.artist)
        case .album: return Self.normalized(actual.album) == Self.normalized(expected.album)
        case .albumArtist: return Self.normalized(actual.albumArtist) == Self.normalized(expected.albumArtist)
        case .track:
            return actual.trackNumber == expected.trackNumber && actual.trackTotal == expected.trackTotal
        case .disc:
            return actual.discNumber == expected.discNumber && actual.discTotal == expected.discTotal
        case .year: return actual.year == expected.year
        case .genre: return Self.normalized(actual.genre) == Self.normalized(expected.genre)
        case .artwork:
            let actualBytes: [UInt8]? = Self.artworkBytes(actual)
            let expectedBytes: [UInt8]? = Self.artworkBytes(expected)
            return actualBytes == expectedBytes
        case .replayGainTrack:
            return Self.close(actual.replayGain.trackGainDB, expected.replayGain.trackGainDB, Self.gainTolerance)
                && Self.close(actual.replayGain.trackPeak, expected.replayGain.trackPeak, Self.peakTolerance)
        case .replayGainAlbum:
            return Self.close(actual.replayGain.albumGainDB, expected.replayGain.albumGainDB, Self.gainTolerance)
                && Self.close(actual.replayGain.albumPeak, expected.replayGain.albumPeak, Self.peakTolerance)
        case .iTunNorm:
            return Self.close(actual.iTunNormGainDB, expected.iTunNormGainDB, Self.gainTolerance)
        }
    }

    private static func hasText(_ text: String?) -> Bool {
        guard let text = text else { return false }
        return !text.isEmpty
    }

    private static func normalized(_ text: String?) -> String? {
        guard let text = text, !text.isEmpty else { return nil }
        return text
    }

    private static func artworkBytes(_ tags: TagSet) -> [UInt8]? {
        guard let artwork = tags.artwork, !artwork.bytes.isEmpty else { return nil }
        return artwork.bytes
    }

    private static func close(_ a: Double?, _ b: Double?, _ tolerance: Double) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x - y) <= tolerance
        default: return false
        }
    }
}
