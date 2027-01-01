// The tracklist of an album beside the tracks the user owns (slice 6.1, ADR 0045, SPEC 19 #7). Pure logic: which
// edition of the album to show, which catalog track each owned track is, and the page that mixes the two.

/// One track of a catalog edition.
public struct CatalogTrack: Sendable, Equatable {
    /// 1-based disc.
    public var disc: Int
    /// 1-based position on the disc.
    public var number: Int
    public var title: String
    /// The credited artist, nil when unknown.
    public var artist: String?
    public var lengthMs: Int?
    /// MusicBrainz recording ID.
    public var recordingID: String?

    public init(
        disc: Int, number: Int, title: String, artist: String? = nil, lengthMs: Int? = nil, recordingID: String? = nil
    ) {
        self.disc = disc
        self.number = number
        self.title = title
        self.artist = artist
        self.lengthMs = lengthMs
        self.recordingID = recordingID
    }
}

/// One edition (MusicBrainz release) of an album.
public struct CatalogEdition: Sendable, Equatable {
    public var releaseID: String
    /// "1975-11-21", "1975" or nil: compared as text, an unknown date is the newest.
    public var date: String?
    /// In disc and track order.
    public var tracks: [CatalogTrack]

    public init(releaseID: String, date: String?, tracks: [CatalogTrack]) {
        self.releaseID = releaseID
        self.date = date
        self.tracks = tracks
    }
}

/// What the matching needs of a track in the library.
public struct OwnedTrack: Sendable, Equatable {
    public var id: Int64
    public var title: String
    public var version: String?
    public var durationMs: Int?
    /// From the tags, nil when unknown.
    public var disc: Int?
    public var number: Int?
    public var recordingID: String?

    public init(
        id: Int64, title: String, version: String? = nil, durationMs: Int? = nil, disc: Int? = nil,
        number: Int? = nil, recordingID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.version = version
        self.durationMs = durationMs
        self.disc = disc
        self.number = number
        self.recordingID = recordingID
    }
}

/// The owned tracks placed on an edition.
public struct AlbumTracklistMatch: Sendable, Equatable {
    /// One entry per catalog track: the owned track it is, nil when it is missing.
    public var ownedIDs: [Int64?]
    /// Owned tracks that are on no catalog track, in input order.
    public var extraIDs: [Int64]
    /// How many were placed by recording ID or title, not by position alone: what proves the album is this one.
    public var namedCount: Int

    public init(ownedIDs: [Int64?], extraIDs: [Int64], namedCount: Int) {
        self.ownedIDs = ownedIDs
        self.extraIDs = extraIDs
        self.namedCount = namedCount
    }

    /// The "7" of "7/12 in libreria".
    public var ownedCount: Int {
        return ownedIDs.reduce(0) { (sum: Int, id: Int64?) -> Int in id == nil ? sum : sum + 1 }
    }
}

public enum AlbumTracklist {
    /// Two readings of one recording: catalogs and files round and trim differently.
    static let sameTitleToleranceMs: Int = 15_000
    /// A weaker reason (another version of the title, or only the position): the lengths must be very close.
    static let closeLengthToleranceMs: Int = 3_000

    /// Places the owned tracks on `catalog`. Every track is used once, on both sides; the strongest reason goes first:
    /// 1. the same recording ID;
    /// 2. the same title (folded, guests apart, version included), and lengths within 15 s when both are
    ///    known; among several the one at the same position, then the closest length;
    /// 3. the same title without versions and brackets ("Song" and "Song (Dedicated to…)", or a live file on a live
    ///    album that does not say "live"), only with both lengths known and within 3 s, and never between recordings
    ///    that differ by nature (an instrumental, an acoustic version, a remix has the original's length);
    /// 4. the same disc and number from the tags, and lengths within 3 s.
    /// - Parameter albumTitle: tells a stray "Unplugged" track, which is not the studio one, from an Unplugged album whose
    ///   titles do not repeat the word; nil: every such track may be of an Unplugged album.
    public static func match(
        owned: [OwnedTrack], catalog: [CatalogTrack], albumTitle: String? = nil
    ) -> AlbumTracklistMatch {
        var ownedIDs: [Int64?] = Array(repeating: nil, count: catalog.count)
        var placed: [Bool] = Array(repeating: false, count: owned.count)

        for (index, track) in owned.enumerated() {
            guard let recording: String = nonEmpty(track.recordingID) else { continue }
            let found: Int? = catalog.indices.first { (slot: Int) -> Bool in
                ownedIDs[slot] == nil && catalog[slot].recordingID == recording
            }
            if let slot: Int = found {
                ownedIDs[slot] = track.id
                placed[index] = true
            }
        }

        let exact: [String] = catalog.map { (track: CatalogTrack) -> String in titleKey(track.title) }
        for (index, track) in owned.enumerated() where !placed[index] {
            if let slot: Int = sameTitle(track, key: ownedKey(track), catalog: catalog, keys: exact, taken: ownedIDs, strict: false) {
                ownedIDs[slot] = track.id
                placed[index] = true
            }
        }

        let unpluggedIsStray: Bool = isUnpluggedStray(owned: owned, albumTitle: albumTitle)
        let plain: [String] = catalog.map { (track: CatalogTrack) -> String in plainKey(track.title) }
        for (index, track) in owned.enumerated() where !placed[index] {
            if let slot: Int = sameTitle(
                track, key: plainKey(track.title), catalog: catalog, keys: plain, taken: ownedIDs, strict: true,
                unpluggedIsStray: unpluggedIsStray)
            {
                ownedIDs[slot] = track.id
                placed[index] = true
            }
        }

        let named: Int = placed.filter { (isPlaced: Bool) -> Bool in isPlaced }.count

        for (index, track) in owned.enumerated() where !placed[index] {
            let found: Int? = catalog.indices.first { (slot: Int) -> Bool in
                guard ownedIDs[slot] == nil, isSamePlace(track, catalog[slot]),
                    let difference: Int = lengthDifference(track.durationMs, catalog[slot].lengthMs)
                else { return false }
                return difference <= closeLengthToleranceMs
            }
            if let slot: Int = found {
                ownedIDs[slot] = track.id
                placed[index] = true
            }
        }

        let extras: [Int64] = owned.indices.filter { (index: Int) -> Bool in !placed[index] }
            .map { (index: Int) -> Int64 in owned[index].id }
        return AlbumTracklistMatch(ownedIDs: ownedIDs, extraIDs: extras, namedCount: named)
    }

    /// The edition to show: most owned tracks on it, then the fewest tracks, then the most owned tracks at the disc
    /// and number of their tags, then the fewest discs (a CD before the same album on two records), then the oldest
    /// date, then the ID (so the choice never depends on the order of the answer). Nil when no edition holds an owned
    /// track.
    public static func bestEdition(_ editions: [CatalogEdition], owned: [OwnedTrack]) -> CatalogEdition? {
        var byID: [Int64: OwnedTrack] = [:]
        for track: OwnedTrack in owned { byID[track.id] = track }
        var best: (edition: CatalogEdition, order: EditionOrder)? = nil
        for edition: CatalogEdition in editions {
            let placed: AlbumTracklistMatch = match(owned: owned, catalog: edition.tracks)
            if placed.ownedCount == 0 { continue }
            var inPlace: Int = 0
            for (track, id) in zip(edition.tracks, placed.ownedIDs) {
                if let id: Int64 = id, let own: OwnedTrack = byID[id], isSamePlace(own, track) { inPlace += 1 }
            }
            let order: EditionOrder = EditionOrder(
                numbers: [
                    -placed.ownedCount, edition.tracks.count, -inPlace,
                    Set(edition.tracks.map { (track: CatalogTrack) -> Int in track.disc }).count,
                ],
                texts: [nonEmpty(edition.date) ?? "~", edition.releaseID])
            if let current = best, !order.precedes(current.order) { continue }
            best = (edition: edition, order: order)
        }
        return best?.edition
    }

    /// The preferences of `bestEdition`, most important first; the smaller value wins.
    private struct EditionOrder {
        let numbers: [Int]
        let texts: [String]

        func precedes(_ other: EditionOrder) -> Bool {
            if numbers != other.numbers { return numbers.lexicographicallyPrecedes(other.numbers) }
            return texts.lexicographicallyPrecedes(other.texts)
        }
    }

    // MARK: - Refresh rule

    static let dayMs: Int64 = 24 * 3_600_000
    public static let foundLifetimeMs: Int64 = 90 * dayMs
    public static let missLifetimeMs: Int64 = 7 * dayMs

    /// Whether to ask the catalog again (ADR 0045 #5).
    /// - Parameters:
    ///   - fetchedAt: time of the last answer, nil when there was none.
    ///   - found: that answer holds at least one owned track.
    ///   - newestExtraChangedAt: when the owned tracks outside the tracklist last changed (imported, recognized, moved to
    ///     this album, corrected); nil when there is none.
    public static func needsLookup(fetchedAt: Int64?, found: Bool, newestExtraChangedAt: Int64?, now: Int64) -> Bool {
        guard let fetchedAt: Int64 = fetchedAt else { return true }
        // A clock set back must not freeze the answer for good.
        if fetchedAt > now + dayMs { return true }
        if let changed: Int64 = newestExtraChangedAt, changed >= fetchedAt { return true }
        return now - fetchedAt >= (found ? foundLifetimeMs : missLifetimeMs)
    }

    // MARK: - Private

    static func titleKey(_ title: String) -> String {
        return NameFold.fold(GuestBracket.split(title)?.title ?? title)
    }

    /// The title with its version: a "Live" file is "Song (Live)", not the plain "Song". A title taken from the catalog
    /// may already say it.
    private static func ownedKey(_ track: OwnedTrack) -> String {
        let title: String = GuestBracket.split(track.title)?.title ?? track.title
        let version: String = track.version ?? ""
        let known: Set<String> = Set(NameFold.tokens(title))
        if known.isSuperset(of: NameFold.tokens(version)) { return NameFold.fold(title) }
        return NameFold.fold(title + " " + version)
    }

    /// Words of a version that is another recording even when it is as long as the original, by their meaning. "Live"
    /// is not here: live albums rarely repeat it in their titles.
    private static let otherRecordingWords: [String: String] = [
        "instrumental": "instrumental", "strumentale": "instrumental", "karaoke": "instrumental",
        "acoustic": "acoustic", "acustica": "acoustic", "remix": "remix", "rmx": "remix", "demo": "demo",
        "cover": "cover",
    ]

    /// Which of those words `text` holds.
    public static func otherRecording(_ text: String) -> Set<String> {
        return Set(NameFold.tokens(text).compactMap { (word: String) -> String? in otherRecordingWords[word] })
    }

    private static func saysUnplugged(_ text: String) -> Bool {
        return NameFold.tokens(text).contains("unplugged")
    }

    /// Whether an "Unplugged" track among `owned` is a guest on a studio album. Only when the album's title is known and
    /// speaks of no concert and no acoustic set, and the user has other tracks of it that are not "Unplugged": in doubt it
    /// keeps its place, as on an Unplugged album.
    private static func isUnpluggedStray(owned: [OwnedTrack], albumTitle: String?) -> Bool {
        guard let title: String = nonEmpty(albumTitle) else { return false }
        if !RecordingKind.kinds(title).isDisjoint(with: ["live", "acoustic"]) { return false }
        return owned.contains { (track: OwnedTrack) -> Bool in !saysUnplugged(ownText(track)) }
    }

    private static func ownText(_ track: OwnedTrack) -> String {
        return track.title + " " + (track.version ?? "")
    }

    private static func plainKey(_ title: String) -> String {
        return NameFold.fold(NameFold.mainTitle(title))
    }

    /// The free slot whose key is `key`: the one at the track's own position, then the closest length (an unknown one
    /// comes last). `strict` asks for two known lengths within the small tolerance and the same kind of recording;
    /// with `unpluggedIsStray` an "Unplugged" track is an acoustic one.
    private static func sameTitle(
        _ track: OwnedTrack, key: String, catalog: [CatalogTrack], keys: [String], taken: [Int64?], strict: Bool,
        unpluggedIsStray: Bool = false
    ) -> Int? {
        if key.isEmpty { return nil }
        let isUnplugged: Bool = unpluggedIsStray && saysUnplugged(ownText(track))
        var kind: Set<String> = strict ? otherRecording(ownText(track)) : []
        if isUnplugged { kind.insert("acoustic") }
        var best: (slot: Int, elsewhere: Int, difference: Int)? = nil
        for slot: Int in catalog.indices where taken[slot] == nil && keys[slot] == key {
            let known: Int? = lengthDifference(track.durationMs, catalog[slot].lengthMs)
            if strict {
                if known == nil { continue }
                var theirs: Set<String> = otherRecording(catalog[slot].title)
                if isUnplugged && saysUnplugged(catalog[slot].title) { theirs.insert("acoustic") }
                if kind != theirs { continue }
            }
            if let known: Int = known, known > (strict ? closeLengthToleranceMs : sameTitleToleranceMs) { continue }
            let difference: Int = known ?? Int.max
            let elsewhere: Int = isSamePlace(track, catalog[slot]) ? 0 : 1
            if let current = best, (current.elsewhere, current.difference) <= (elsewhere, difference) { continue }
            best = (slot: slot, elsewhere: elsewhere, difference: difference)
        }
        return best?.slot
    }

    private static func isSamePlace(_ owned: OwnedTrack, _ catalog: CatalogTrack) -> Bool {
        guard let number: Int = owned.number else { return false }
        return number == catalog.number && (owned.disc ?? 1) == catalog.disc
    }

    private static func lengthDifference(_ a: Int?, _ b: Int?) -> Int? {
        guard let a: Int = a, let b: Int = b, a > 0, b > 0 else { return nil }
        return a > b ? a - b : b - a
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text: String = text, !text.isEmpty else { return nil }
        return text
    }
}
