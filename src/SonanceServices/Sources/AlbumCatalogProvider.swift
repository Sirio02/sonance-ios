import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// What the catalog knows about an album (slice 6.1, ADR 0045).
public enum AlbumLookupOutcome: Sendable, Equatable {
    /// The edition closest to the owned tracks, and its release group.
    case found(releaseGroupID: String, edition: CatalogEdition)
    /// No such album, or no edition holds an owned track.
    case notFound
    /// Busy, offline, cancelled or an odd answer: nothing to remember, try at another opening.
    case retryLater
}

/// Album tracklists from MusicBrainz, through the one queue. One request for an album whose release group is known
/// (its official editions with their recordings), at most four when it must be found by title and artist first.
/// Answers are not put in the response cache: they are large, and the store keeps the chosen edition.
public struct AlbumCatalogProvider: Sendable {
    static let releaseBase: String = "https://musicbrainz.org/ws/2/release"
    static let groupBase: String = "https://musicbrainz.org/ws/2/release-group"
    /// Equal title and artist can still be an album and its single, or several self-titled albums: this many are
    /// compared, best first.
    static let maxGroupsTried: Int = 3

    private let queue: ProviderQueue

    public init(queue: ProviderQueue) {
        self.queue = queue
    }

    /// - Parameters:
    ///   - releaseGroupID: the album's known group; nil (or malformed) looks it up by `title` and `artist`.
    ///   - owned: the album's tracks in the library: they choose the edition and prove the album is the right one.
    public func lookup(
        releaseGroupID: String?, title: String, artist: String?, owned: [OwnedTrack], priority: ProviderQueue.Priority
    ) async -> AlbumLookupOutcome {
        if owned.isEmpty { return .notFound }
        if let known: String = MusicIdentifiers.mbid(releaseGroupID) {
            return await editions(of: known, owned: owned, priority: priority)
        }
        guard let artist: String = artist,
            let url: URL = AlbumCatalogProvider.groupSearchURL(title: title, artist: artist)
        else { return .notFound }
        let groups: [String]
        switch await get(url, priority: priority) {
        case .retryLater: return .retryLater
        case .missing: return .notFound
        case .body(let data):
            guard let found: [String] = AlbumCatalogProvider.groups(decoding: data, title: title, artist: artist) else {
                return .retryLater
            }
            groups = found
        }
        // A name is weaker than an ID: the group with the most owned tracks wins, and one of them must be there by its
        // title or recording (the same position and length happen by chance).
        var best: (group: String, edition: CatalogEdition, owned: Int)? = nil
        for group: String in groups.prefix(AlbumCatalogProvider.maxGroupsTried) {
            switch await editions(of: group, owned: owned, priority: priority) {
            case .retryLater: return .retryLater
            case .notFound: continue
            case .found(_, let edition):
                let match: AlbumTracklistMatch = AlbumTracklist.match(owned: owned, catalog: edition.tracks)
                if match.namedCount == 0 { continue }
                if match.ownedCount > (best?.owned ?? 0) {
                    best = (group: group, edition: edition, owned: match.ownedCount)
                }
            }
            if best?.owned == owned.count { break }  // every owned track is there: no better group
        }
        guard let chosen = best else { return .notFound }
        return .found(releaseGroupID: chosen.group, edition: chosen.edition)
    }

    private func editions(
        of group: String, owned: [OwnedTrack], priority: ProviderQueue.Priority
    ) async -> AlbumLookupOutcome {
        guard let url: URL = AlbumCatalogProvider.editionsURL(releaseGroupID: group) else { return .notFound }
        switch await get(url, priority: priority) {
        case .retryLater: return .retryLater
        case .missing: return .notFound
        case .body(let data):
            guard let editions: [CatalogEdition] = AlbumCatalogProvider.editions(decoding: data) else {
                return .retryLater
            }
            guard let best: CatalogEdition = AlbumTracklist.bestEdition(editions, owned: owned) else { return .notFound }
            return .found(releaseGroupID: group, edition: best)
        }
    }

    private enum Fetched {
        case body(Data)
        case missing
        case retryLater
    }

    private func get(_ url: URL, priority: ProviderQueue.Priority) async -> Fetched {
        let request: HTTPRequest = HTTPRequest(url: url, headers: ["Accept": "application/json"])
        switch await queue.perform(request, priority: priority) {
        case .busy, .failed: return .retryLater
        case .response(let response): return response.status == 404 ? .missing : .body(response.body)
        }
    }

    // MARK: - URLs

    static func editionsURL(releaseGroupID: String) -> URL? {
        return URL(
            string: releaseBase + "?release-group=" + releaseGroupID
                + "&inc=recordings+media+artist-credits&status=official&fmt=json&limit=100")
    }

    /// Folded tokens only, like every other search (`docs/DATA_SOURCES.md`). Nil when either side has none.
    static func groupSearchURL(title: String, artist: String) -> URL? {
        let titleTokens: [String] = NameFold.tokens(title)
        let artistTokens: [String] = NameFold.tokens(artist)
        if titleTokens.isEmpty || artistTokens.isEmpty { return nil }
        let query: String = "releasegroup:(" + titleTokens.map(QueryEncoding.luceneEscaped).joined(separator: " ")
            + ") AND artist:(" + artistTokens.map(QueryEncoding.luceneEscaped).joined(separator: " ") + ")"
        return URL(string: groupBase + "?fmt=json&limit=25&query=" + QueryEncoding.component(query))
    }

    // MARK: - Decoding

    /// IDs of the groups with exactly this title and artist (folded): plain albums first, then EPs, singles, the
    /// rest, and those with a secondary type (live, compilation) after the plain ones. Nil when it does not decode.
    static func groups(decoding data: Data, title: String, artist: String) -> [String]? {
        guard let decoded: MBGroupSearch = try? JSONDecoder().decode(MBGroupSearch.self, from: data) else { return nil }
        let titleKey: String = NameFold.fold(title)
        let artistKey: String = NameFold.fold(artist)
        var kept: [(id: String, rank: Int)] = []
        for group: MBGroup in decoded.releaseGroups ?? [] {
            guard let id: String = MusicIdentifiers.mbid(group.id), NameFold.fold(group.title ?? "") == titleKey,
                isCredited(artistKey, in: group.artistCredit ?? [])
            else { continue }
            let types: [String] = ["album", "ep", "single"]
            let base: Int = types.firstIndex(of: (group.primaryType ?? "").lowercased()) ?? types.count
            kept.append((id: id, rank: base + ((group.secondaryTypes ?? []).isEmpty ? 0 : 10)))
        }
        // Stable: equal ranks keep the search order (best score first).
        return kept.enumerated().sorted { (a, b) -> Bool in
            (a.element.rank, a.offset) < (b.element.rank, b.offset)
        }.map { (item) -> String in item.element.id }
    }

    /// The whole credit ("A & B"), or its first artist under the credited or the catalog name.
    private static func isCredited(_ key: String, in credits: [MBArtistCredit]) -> Bool {
        let names: [String?] = [creditText(credits), credits.first?.name, credits.first?.artist?.name]
        return names.contains { (name: String?) -> Bool in NameFold.fold(name ?? "") == key }
    }

    private static func creditText(_ credits: [MBArtistCredit]) -> String? {
        var text: String = ""
        for credit: MBArtistCredit in credits {
            text += (credit.name ?? credit.artist?.name ?? "") + (credit.joinphrase ?? "")
        }
        let trimmed: String = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static let videoFormats: [String] = ["dvd", "blu-ray", "vhs", "laserdisc", "umd", "vcd"]

    /// The editions of the answer with their audio tracks (video media and video tracks left out, discs renumbered
    /// from 1). Nil when it does not decode.
    static func editions(decoding data: Data) -> [CatalogEdition]? {
        guard let decoded: MBEditionPage = try? JSONDecoder().decode(MBEditionPage.self, from: data) else { return nil }
        var result: [CatalogEdition] = []
        for release: MBEdition in decoded.releases ?? [] {
            guard let id: String = release.id else { continue }
            var tracks: [CatalogTrack] = []
            var disc: Int = 0
            for medium: MBMedium in release.media ?? [] {
                let format: String = (medium.format ?? "").lowercased()
                if videoFormats.contains(where: { (name: String) -> Bool in format.contains(name) }) { continue }
                let audio: [CatalogTrack] = (medium.tracks ?? []).enumerated().compactMap { (index, track) -> CatalogTrack? in
                    if track.recording?.video == true { return nil }
                    guard let title: String = track.title ?? track.recording?.title, !title.isEmpty else { return nil }
                    return CatalogTrack(
                        disc: disc + 1, number: track.position ?? index + 1, title: title,
                        artist: creditText(track.artistCredit ?? track.recording?.artistCredit ?? []),
                        lengthMs: milliseconds(track.length ?? track.recording?.length),
                        recordingID: MusicIdentifiers.mbid(track.recording?.id))
                }
                if audio.isEmpty { continue }
                disc += 1
                tracks += audio
            }
            if !tracks.isEmpty { result.append(CatalogEdition(releaseID: id, date: release.date, tracks: tracks)) }
        }
        return result
    }

    private static func milliseconds(_ value: Double?) -> Int? {
        guard let value: Double = value, value.isFinite, value > 0, value < 1e9 else { return nil }
        return Int(value.rounded())
    }
}

// MARK: - JSON (only the fields used; every field optional, like the recording search)

struct MBGroupSearch: Decodable {
    let releaseGroups: [MBGroup]?

    enum CodingKeys: String, CodingKey {
        case releaseGroups = "release-groups"
    }
}

struct MBGroup: Decodable {
    let id: String?
    let title: String?
    let primaryType: String?
    let secondaryTypes: [String]?
    let artistCredit: [MBArtistCredit]?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
        case artistCredit = "artist-credit"
    }
}

struct MBEditionPage: Decodable {
    let releases: [MBEdition]?
}

struct MBEdition: Decodable {
    let id: String?
    let date: String?
    let media: [MBMedium]?
}

struct MBMedium: Decodable {
    let format: String?
    let tracks: [MBTrack]?
}

struct MBTrack: Decodable {
    let position: Int?
    let title: String?
    let length: Double?
    let recording: MBTrackRecording?
    let artistCredit: [MBArtistCredit]?

    enum CodingKeys: String, CodingKey {
        case position
        case title
        case length
        case recording
        case artistCredit = "artist-credit"
    }
}

struct MBTrackRecording: Decodable {
    let id: String?
    let title: String?
    let length: Double?
    let video: Bool?
    let artistCredit: [MBArtistCredit]?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case length
        case video
        case artistCredit = "artist-credit"
    }
}
