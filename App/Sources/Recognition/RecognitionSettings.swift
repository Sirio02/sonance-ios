/// Which online sources Sonance asks (ADR 0031 #7). There are no switches any more: every source is always on, and
/// nothing is read from the defaults. The shape stays, so that one source can be shut off here if it ever has to be.
enum RecognitionSettings {
    struct Snapshot: Sendable, Equatable {
        var online: Bool = true
        var musicBrainz: Bool = true
        var iTunes: Bool = true
        var coverArt: Bool = true
        var wikimedia: Bool = true
        var lyrics: Bool = true
        /// Internet Archive, the records of "Scopri" (ADR 0051).
        var archive: Bool = true

        /// Recognition needs MusicBrainz (iTunes is only a witness).
        var canRecognize: Bool { return online && musicBrainz }
        var useITunes: Bool { return online && iTunes }
        var useCoverArt: Bool { return online && coverArt }
        /// MusicBrainz says who the artist is, Wikimedia has the photo.
        var useArtistImages: Bool { return canRecognize && wikimedia }
        var useLyrics: Bool { return online && lyrics }
        var useDiscover: Bool { return online && archive }
    }

    static func current() -> Snapshot { return Snapshot() }
}
