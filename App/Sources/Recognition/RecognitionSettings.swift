import Foundation

/// The "Metadati online" switches (ADR 0031 #7, `docs/DATA_SOURCES.md` kill-switch): one global switch and one per
/// source, all on by default. Stored in `UserDefaults`; Settings binds them with `@AppStorage` under the same keys.
enum RecognitionSettings {
    static let onlineKey: String = "metadata.online"
    static let musicBrainzKey: String = "metadata.musicbrainz"
    static let iTunesKey: String = "metadata.itunes"
    static let coverArtKey: String = "metadata.coverart"
    static let wikimediaKey: String = "metadata.wikimedia"
    static let lyricsKey: String = "metadata.lrclib"
    /// Internet Archive, the records of "Scopri" (ADR 0051).
    static let archiveKey: String = "metadata.archive"

    /// The switches at one moment (the recognizer reads them before every track).
    struct Snapshot: Sendable, Equatable {
        var online: Bool
        var musicBrainz: Bool
        var iTunes: Bool
        var coverArt: Bool
        var wikimedia: Bool
        var lyrics: Bool
        var archive: Bool

        /// Recognition needs MusicBrainz (iTunes is only a witness).
        var canRecognize: Bool { return online && musicBrainz }
        var useITunes: Bool { return online && iTunes }
        var useCoverArt: Bool { return online && coverArt }
        /// MusicBrainz says who the artist is, Wikimedia has the photo.
        var useArtistImages: Bool { return canRecognize && wikimedia }
        var useLyrics: Bool { return online && lyrics }
        var useDiscover: Bool { return online && archive }
    }

    static func current(_ defaults: UserDefaults = .standard) -> Snapshot {
        return Snapshot(
            online: isOn(onlineKey, defaults), musicBrainz: isOn(musicBrainzKey, defaults),
            iTunes: isOn(iTunesKey, defaults), coverArt: isOn(coverArtKey, defaults),
            wikimedia: isOn(wikimediaKey, defaults), lyrics: isOn(lyricsKey, defaults),
            archive: isOn(archiveKey, defaults))
    }

    /// A switch never set is on.
    private static func isOn(_ key: String, _ defaults: UserDefaults) -> Bool {
        return (defaults.object(forKey: key) as? Bool) ?? true
    }
}
