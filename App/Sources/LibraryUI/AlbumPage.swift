import SonanceCore
import SonanceData

/// One row of an album page: a track of the library, or one of the album's tracks the user does not have.
enum AlbumEntry: Identifiable, Sendable, Equatable {
    /// `number` is the album's track number: the catalog's, else the one in the tags.
    case owned(TrackRow, number: Int?)
    case missing(CatalogTrack)

    var id: String {
        switch self {
        case .owned(let row, _): return "track.\(row.id)"
        case .missing(let track): return "missing.\(track.disc).\(track.number)"
        }
    }
}

/// A disc of the album, or the owned tracks that are not on the catalog's edition.
struct AlbumSection: Identifiable, Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case disc(Int)
        case others
    }

    let kind: Kind
    var entries: [AlbumEntry]

    var id: Int {
        switch kind {
        case .disc(let number): return number
        case .others: return -1
        }
    }
}

/// What the album page shows (slice 6.1, ADR 0045): the owned tracks in album order and, when the catalog's tracklist
/// is known, the missing ones in their place.
struct AlbumPage: Sendable, Equatable {
    var sections: [AlbumSection] = []
    /// The owned tracks in page order: what "Riproduci" and a tap on a track play. Missing tracks are never here.
    var tracks: [TrackRow] = []
    /// Catalog tracks in the library and in all ("7/12"); nil without a tracklist.
    var counter: Counter? = nil
    /// The catalog should be asked now (never asked, too old, or a new track is not on the list).
    var needsLookup: Bool = false
    /// The catalog answered and has no tracklist for these tracks: the page says so.
    var notInCatalog: Bool = false
    /// The records of "Scopri" the tracks come from (ADR 0053).
    var origins: [OriginCredit] = []

    struct Counter: Sendable, Equatable {
        let owned: Int
        let total: Int
    }

    /// A header per disc is worth it only when there are several.
    var showsDiscHeaders: Bool {
        return sections.filter { (section: AlbumSection) -> Bool in section.kind != .others }.count > 1
    }

    /// Without a tracklist: the owned tracks by disc and number.
    init(rows: [TrackRow], needsLookup: Bool = false) {
        self.needsLookup = needsLookup
        tracks = AlbumPage.inAlbumOrder(rows)
        for row: TrackRow in tracks {
            append(.owned(row, number: row.trackNumber), disc: row.discNumber ?? 1)
        }
    }

    /// With a tracklist and the owned tracks placed on it.
    init(rows: [TrackRow], catalog: [CatalogTrack], match: AlbumTracklistMatch, needsLookup: Bool = false) {
        self.needsLookup = needsLookup
        var byID: [Int64: TrackRow] = [:]
        for row: TrackRow in rows { byID[row.id] = row }
        for (track, ownedID) in zip(catalog, match.ownedIDs) {
            if let id: Int64 = ownedID, let row: TrackRow = byID[id] {
                tracks.append(row)
                append(.owned(row, number: track.number), disc: track.disc)
            } else {
                append(.missing(track), disc: track.disc)
            }
        }
        let extras: [TrackRow] = AlbumPage.inAlbumOrder(
            match.extraIDs.compactMap { (id: Int64) -> TrackRow? in byID[id] })
        if !extras.isEmpty {
            tracks += extras
            sections.append(
                AlbumSection(
                    kind: .others,
                    entries: extras.map { (row: TrackRow) -> AlbumEntry in .owned(row, number: row.trackNumber) }))
        }
        counter = Counter(owned: match.ownedCount, total: catalog.count)
    }

    private mutating func append(_ entry: AlbumEntry, disc: Int) {
        if let last: AlbumSection = sections.last, last.kind == .disc(disc) {
            sections[sections.count - 1].entries.append(entry)
        } else {
            sections.append(AlbumSection(kind: .disc(disc), entries: [entry]))
        }
    }

    private static func inAlbumOrder(_ rows: [TrackRow]) -> [TrackRow] {
        let order: [Int] = AlbumOrder.order(
            discs: rows.map { (row: TrackRow) -> Int? in row.discNumber },
            numbers: rows.map { (row: TrackRow) -> Int? in row.trackNumber })
        return order.map { (index: Int) -> TrackRow in rows[index] }
    }
}
