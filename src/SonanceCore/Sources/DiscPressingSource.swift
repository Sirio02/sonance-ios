// Where the player's disc takes its pressing from (slice 5.1, SPEC 7.2, ADR 0037). Pure: the app decides with this
// and only then decodes the cover and renders the texture off the main thread.

/// What the disc shows, for the Diagnostics line (no titles, no file names).
public enum PressingSource: String, Sendable {
    /// The album cover's palette: a coloured record or a white one.
    case cover
    /// A black or grey cover (or one whose palette is not computed yet): the black record, the cover still on the label.
    case coverLowChroma
    /// No cover: the black record, the brand mark at the centre of the label, the track's title around it.
    case noCover
    /// Empty queue: the brand disc ("Sonance · Let it spin.").
    case brand
}

/// The track the disc is for, as far as the pressing is concerned.
public struct PressingTrackInput: Equatable, Sendable {
    /// The album has a stored cover file.
    public var hasCover: Bool
    /// The album's palette (nil: no album, or not computed yet).
    public var palette: PressingPalette?

    public init(hasCover: Bool, palette: PressingPalette?) {
        self.hasCover = hasCover
        self.palette = palette
    }
}

/// The decision: vinyl palette, whether the cover goes on the label, whether the label is the brand one.
public struct PressingDecision: Equatable, Sendable {
    public var source: PressingSource
    /// The record on the disc, the label colours (`DiscLabelColors.make`) and the app's accent.
    public var palette: PressingPalette
    /// The cover is drawn at the centre of the label (else the brand mark).
    public var showsCover: Bool
    /// The label text is the brand one (wordmark and motto) instead of the track's title and artist.
    public var brandLabel: Bool

    public init(source: PressingSource, palette: PressingPalette, showsCover: Bool, brandLabel: Bool) {
        self.source = source
        self.palette = palette
        self.showsCover = showsCover
        self.brandLabel = brandLabel
    }
}

public enum PressingResolver {
    /// - `track == nil` (empty queue): the brand disc, on the black record.
    /// - A track: the record of its album's palette; the black one while there is none. The cover goes on the label when
    ///   there is one.
    public static func resolve(track: PressingTrackInput?) -> PressingDecision {
        guard let track else {
            return PressingDecision(source: .brand, palette: .classicBlack(), showsCover: false, brandLabel: true)
        }
        var palette: PressingPalette = track.palette ?? .classicBlack()
        palette.isOutdated = false  // where it comes from does not change what is drawn
        let source: PressingSource
        if !track.hasCover {
            source = .noCover
        } else {
            source = palette.kind == .classicBlack ? .coverLowChroma : .cover
        }
        return PressingDecision(source: source, palette: palette, showsCover: track.hasCover, brandLabel: false)
    }
}
