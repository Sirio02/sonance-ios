import SonanceCore

/// What the player tells the disc about a track (slice 5.1): enough to choose the pressing
/// (`PressingResolver`), decode the cover and write the label. Equal values give the same texture.
struct DiscTrack: Equatable, Sendable {
    let trackID: Int64
    let albumID: Int64?
    let title: String
    let artist: String?
    /// File name in `Covers/` (or a `DemoCover` name), nil without a cover.
    let coverFile: String?
    /// The album palette, nil without album or while it is not computed yet.
    let palette: PressingPalette?
    /// The user's cut: the groove shows the part that plays.
    let trim: TrackTrim

    init(
        trackID: Int64, albumID: Int64?, title: String, artist: String?, coverFile: String?, palette: PressingPalette?,
        trim: TrackTrim = .whole
    ) {
        self.trackID = trackID
        self.albumID = albumID
        self.title = title
        self.artist = artist
        self.coverFile = coverFile
        self.palette = palette
        self.trim = trim
    }

    init(_ row: TrackRow) {
        self.init(
            trackID: row.id, albumID: row.albumID, title: row.title, artist: row.mainArtists ?? row.artist,
            coverFile: row.coverFile, palette: row.palette, trim: row.trim)
    }

    /// The pressing's input: what the resolver needs of this track.
    var pressingInput: PressingTrackInput {
        PressingTrackInput(hasCover: coverFile != nil, palette: palette)
    }
}
