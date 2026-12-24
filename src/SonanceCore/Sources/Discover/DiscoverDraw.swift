// "Pesca un disco" and the shelves (slice 8.0, ADR 0051): which part of the catalogue to ask for, and which of its records
// to show. The number of downloads is never asked for, so it cannot count. Pure; the random numbers come from outside.

/// The shelves. The raw values may be stored: never rename.
public enum DiscoverGenre: String, Sendable, Codable, CaseIterable {
    case hipHop, jazz, funkSoul, reggaeDub, ambient, electronic, techno, house, rock, indie, punk, folk, loFi, world
    case classical, experimental

    /// The site's subjects are words the labels chose: the spellings that mean the genre.
    public var subjects: [String] {
        switch self {
        case .hipHop: return ["hip hop", "hip-hop", "hiphop", "rap"]
        case .jazz: return ["jazz"]
        case .funkSoul: return ["funk", "soul"]
        case .reggaeDub: return ["reggae", "dub"]
        case .ambient: return ["ambient"]
        case .electronic: return ["electronic", "electronica"]
        case .techno: return ["techno"]
        case .house: return ["house"]
        case .rock: return ["rock"]
        case .indie: return ["indie"]
        case .punk: return ["punk"]
        case .folk: return ["folk"]
        case .loFi: return ["lo-fi", "lofi"]
        case .world: return ["world", "ethnic"]
        case .classical: return ["classical", "piano"]
        case .experimental: return ["experimental"]
        }
    }
}

/// The part of the catalogue a draw starts from: a genre, or one year of the whole catalogue.
public struct DiscoverScope: Sendable, Equatable, Hashable {
    public var genre: DiscoverGenre?
    /// The year the record was put on the site.
    public var year: Int?

    public init(genre: DiscoverGenre? = nil, year: Int? = nil) {
        self.genre = genre
        self.year = year
    }
}

/// One page of a scope, ordered by the day the records were put on the site.
public struct DiscoverSlice: Sendable, Equatable {
    public var scope: DiscoverScope
    public var newestFirst: Bool
    /// 1-based.
    public var page: Int

    public init(scope: DiscoverScope, newestFirst: Bool, page: Int) {
        self.scope = scope
        self.newestFirst = newestFirst
        self.page = page
    }
}

public enum DiscoverDraw {
    public static let pageSize: Int = 50
    /// The site answers no sorted search past this place (tried on 2026-12-24: error 507).
    public static let reachable: Int = 10_000
    /// The first year with hundreds of records.
    static let firstYear: Int = 2003

    /// Without a genre, one year at random: no year has more than `reachable` records, so every record can come out, and
    /// the years with few records count as much as the crowded ones.
    public static func scope(
        genre: DiscoverGenre?, currentYear: Int, using generator: inout some RandomNumberGenerator
    ) -> DiscoverScope {
        guard genre == nil else { return DiscoverScope(genre: genre) }
        let last: Int = max(firstYear, currentYear)
        return DiscoverScope(year: Int.random(in: firstYear...last, using: &generator))
    }

    /// A page at random among the `count` records of the scope; the ones past `reachable` are taken from the other end.
    /// nil when there is nothing.
    public static func slice(
        of scope: DiscoverScope, count: Int, using generator: inout some RandomNumberGenerator
    ) -> DiscoverSlice? {
        guard count > 0 else { return nil }
        let total: Int = min(count, reachable * 2)
        let place: Int = Int.random(in: 0..<total, using: &generator)
        let newestFirst: Bool = place >= reachable
        let distance: Int = newestFirst ? total - 1 - place : place
        return DiscoverSlice(scope: scope, newestFirst: newestFirst, page: distance / pageSize + 1)
    }

    /// Up to `limit` records in random order, without those already seen. A page holds neighbours, often one label's
    /// whole month: one record per artist and two per label first, the others only to fill the places left.
    public static func pick(
        _ limit: Int, from records: [DiscoverSummary], seen: Set<String>,
        using generator: inout some RandomNumberGenerator
    ) -> [DiscoverSummary] {
        var ids: Set<String> = seen
        let fresh: [DiscoverSummary] = records.shuffled(using: &generator).filter { (record: DiscoverSummary) -> Bool in
            ids.insert(record.id).inserted
        }
        var artists: Set<String> = []
        var labels: [String: Int] = [:]
        var chosen: [DiscoverSummary] = []
        var others: [DiscoverSummary] = []
        for record: DiscoverSummary in fresh {
            let artist: String = NameFold.fold(record.artist)
            let ofLabel: Int = record.label.map { (label: String) -> Int in labels[label] ?? 0 } ?? 0
            if artists.contains(artist) || ofLabel >= 2 {
                others.append(record)
                continue
            }
            artists.insert(artist)
            if let label: String = record.label { labels[label] = ofLabel + 1 }
            chosen.append(record)
        }
        return Array((chosen + others).prefix(max(0, limit)))
    }
}
