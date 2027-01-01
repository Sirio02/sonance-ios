import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// MusicBrainz recording search (ADR 0021, ADR 0031 #4), a port of the probe's `Get-MbCandidates` and `Get-MbPrior`.
///
/// Two strategies, both through `ProviderQueue`:
/// - split-free: every name token on both fields, restricted to the file's duration window (limit 50);
/// - fielded: one "artist - title" split pair, no duration filter (limit 25).
/// Plus the identifier searches of the enrichment (ADR 0034 #5): `rid:` (recording ID, limit 5) and `isrc:` (limit 25).
/// Queries carry only folded name tokens and the duration window, never a path or a raw file name.
public struct MusicBrainzProvider: Sendable {
    public static let searchBase: String = "https://musicbrainz.org/ws/2/recording"
    /// Provider name in the response cache.
    public static let cacheName: String = "musicbrainz"

    private let queue: ProviderQueue
    private let config: RecognitionConfig
    private let cache: (any ResponseCache)?

    /// `cache`: looked up before the queue (a hit or miss costs no request and no spacing); every 200 that decodes
    /// is saved, as a miss when it holds no recording. Busy and failed answers are never cached.
    public init(
        queue: ProviderQueue,
        config: RecognitionConfig = RecognitionConfig(),
        cache: (any ResponseCache)? = nil
    ) {
        self.queue = queue
        self.config = config
        self.cache = cache
    }

    /// Probe strategy S: `recording:(tq) AND artist:(tq) AND dur:[lo TO hi]`. `.notFound` without a request when the
    /// duration is unknown or no token qualifies.
    public func splitFree(
        name: ParsedName,
        durationMs: Int,
        window: Int,
        priority: ProviderQueue.Priority
    ) async -> ProviderOutcome {
        guard let query: String = MusicBrainzProvider.splitFreeQuery(
            tokens: name.tokens,
            durationMs: durationMs,
            window: window
        ) else {
            return .notFound
        }
        return await search(
            query: query,
            limit: 50,
            source: .musicBrainzSplitFree,
            fileIsLive: name.isLive,
            priority: priority
        )
    }

    /// Probe strategy F: `recording:(t) AND artist:(a)` for one split pair. `.notFound` without a request when either
    /// side has no token. `fileIsLive` is `ParsedName.isLive` (the release prior needs it).
    public func fielded(
        split: NameSplit,
        fileIsLive: Bool,
        priority: ProviderQueue.Priority
    ) async -> ProviderOutcome {
        guard let query: String = MusicBrainzProvider.fieldedQuery(split: split, noiseTokens: config.noiseTokens) else {
            return .notFound
        }
        return await search(
            query: query,
            limit: 25,
            source: .musicBrainzFielded,
            fileIsLive: fileIsLive,
            priority: priority
        )
    }

    /// The recording with this MusicBrainz ID (`rid:"<id>"`). `.notFound` without a request for a malformed ID.
    public func byRecordingID(_ id: String, priority: ProviderQueue.Priority) async -> ProviderOutcome {
        guard let query: String = MusicBrainzProvider.recordingIDQuery(id) else { return .notFound }
        return await search(
            query: query, limit: 5, source: .musicBrainzIdentifier, fileIsLive: false, priority: priority)
    }

    /// The recordings with this ISRC (`isrc:<code>`). `.notFound` without a request for a malformed code.
    public func byISRC(_ isrc: String, priority: ProviderQueue.Priority) async -> ProviderOutcome {
        guard let query: String = MusicBrainzProvider.isrcQuery(isrc) else { return .notFound }
        return await search(
            query: query, limit: 25, source: .musicBrainzIdentifier, fileIsLive: false, priority: priority)
    }

    // MARK: - Queries

    static func recordingIDQuery(_ id: String) -> String? {
        guard let valid: String = MusicIdentifiers.mbid(id) else { return nil }
        return "rid:\"\(valid)\""
    }

    static func isrcQuery(_ isrc: String) -> String? {
        guard let valid: String = MusicIdentifiers.isrc(isrc) else { return nil }
        return "isrc:\(valid)"
    }

    /// Tokens of 2+ characters or with a digit (the probe's `tq`), Lucene-escaped.
    static func splitFreeQuery(tokens: [String], durationMs: Int, window: Int) -> String? {
        guard durationMs > 0 else {
            return nil
        }
        let kept: [String] = tokens.filter { (token: String) -> Bool in
            return token.count >= 2 || token.contains(where: { (character: Character) -> Bool in character.isNumber })
        }
        guard !kept.isEmpty else {
            return nil
        }
        let joined: String = kept.map(QueryEncoding.luceneEscaped).joined(separator: " ")
        let low: Int = max(0, durationMs - max(0, window))
        let high: Int = durationMs + max(0, window)
        return "recording:(\(joined)) AND artist:(\(joined)) AND dur:[\(low) TO \(high)]"
    }

    static func fieldedQuery(split: NameSplit, noiseTokens: Set<String>) -> String? {
        let artist: [String] = NameFold.tokens(split.artist).filter { (token: String) -> Bool in
            return !noiseTokens.contains(token)
        }
        let title: [String] = NameFold.tokens(split.title).filter { (token: String) -> Bool in
            return !noiseTokens.contains(token)
        }
        guard !artist.isEmpty, !title.isEmpty else {
            return nil
        }
        let artistText: String = artist.map(QueryEncoding.luceneEscaped).joined(separator: " ")
        let titleText: String = title.map(QueryEncoding.luceneEscaped).joined(separator: " ")
        return "recording:(\(titleText)) AND artist:(\(artistText))"
    }

    static func searchURL(query: String, limit: Int) -> URL? {
        return URL(string: searchBase + "?fmt=json&limit=\(limit)&query=" + QueryEncoding.component(query))
    }

    private func search(
        query: String,
        limit: Int,
        source: CatalogSource,
        fileIsLive: Bool,
        priority: ProviderQueue.Priority
    ) async -> ProviderOutcome {
        guard let url: URL = MusicBrainzProvider.searchURL(query: query, limit: limit) else {
            return .failed
        }
        if let cache: any ResponseCache = cache,
           let cached: CachedBody = await cache.cachedBody(provider: MusicBrainzProvider.cacheName, url: url) {
            switch cached {
            case .miss:
                return .notFound
            case .hit(let body):
                return MusicBrainzProvider.outcome(decoding: body, source: source, fileIsLive: fileIsLive)
            }
        }
        let request: HTTPRequest = HTTPRequest(url: url, headers: ["Accept": "application/json"])
        let result: QueueResult = await queue.perform(request, priority: priority)
        switch result {
        case .busy(let retryAfter):
            return .busy(retryAfterSeconds: retryAfter)
        case .failed:
            return .failed
        case .response(let response):
            if response.status == 404 {
                return .notFound
            }
            let outcome: ProviderOutcome = MusicBrainzProvider.outcome(
                decoding: response.body,
                source: source,
                fileIsLive: fileIsLive
            )
            // Only a 200 that decoded is cached (decoding yields matches, notFound or failed).
            if response.status == 200, outcome != .failed, let cache: any ResponseCache = cache {
                let isMiss: Bool = outcome == .notFound
                await cache.save(provider: MusicBrainzProvider.cacheName, url: url, body: response.body, isMiss: isMiss)
            }
            return outcome
        }
    }

    // MARK: - Decoding

    /// The search body → entries. A body that does not decode is `.failed`; no recordings is `.notFound`.
    static func outcome(decoding body: Data, source: CatalogSource, fileIsLive: Bool) -> ProviderOutcome {
        let decoded: MBRecordingSearch
        do {
            decoded = try JSONDecoder().decode(MBRecordingSearch.self, from: body)
        } catch {
            return .failed
        }
        let entries: [CatalogEntry] = (decoded.recordings ?? []).compactMap { (recording: MBRecording) -> CatalogEntry? in
            return MusicBrainzProvider.entry(from: recording, source: source, fileIsLive: fileIsLive)
        }
        return entries.isEmpty ? .notFound : .matches(entries)
    }

    static func entry(from recording: MBRecording, source: CatalogSource, fileIsLive: Bool) -> CatalogEntry? {
        guard let title: String = recording.title, !title.isEmpty else {
            return nil
        }
        let credits: [MBArtistCredit] = recording.artistCredit ?? []
        var names: [String] = []
        var guests: [String] = []
        var guestsFollow: Bool = false
        for credit: MBArtistCredit in credits {
            if let name: String = credit.name, !name.isEmpty {
                names.append(name)
                if guestsFollow { guests.append(name) }
            }
            // Everybody after the first "feat." is a guest, whatever joins them.
            if GuestBracket.isMarked(credit.joinphrase ?? "") { guestsFollow = true }
        }
        let primary: String = names.first ?? ""
        var variants: [String] = []
        if let first: MBArtistCredit = credits.first {
            var spellings: [String] = [primary]
            if let artistName: String = first.artist?.name {
                spellings.append(artistName)
            }
            for alias in first.artist?.aliases ?? [] {
                if let aliasName: String = alias.name {
                    spellings.append(aliasName)
                }
            }
            variants = uniqueNonEmpty(spellings)
        }
        let rated: (prior: Double, release: MBRelease?) = prior(of: recording, fileIsLive: fileIsLive)
        let release: MBRelease? = rated.release
        let releases: [CatalogRelease] = (recording.releases ?? []).compactMap { (each: MBRelease) -> CatalogRelease? in
            guard let releaseTitle: String = nonEmpty(each.title) else { return nil }
            return CatalogRelease(
                title: releaseTitle, releaseGroupID: nonEmpty(each.releaseGroup?.id),
                albumArtist: albumArtist(of: each, primary: primary), year: year(of: each.date))
        }
        var lengthMs: Int? = nil
        if let length: Double = recording.length, length.isFinite, length > 0 {
            lengthMs = Int(length.rounded())
        }
        return CatalogEntry(
            source: source,
            title: title,
            primaryArtist: primary,
            artistVariants: variants,
            allArtists: names,
            lengthMs: lengthMs,
            prior: rated.prior,
            albumTitle: nonEmpty(release?.title),
            recordingID: nonEmpty(recording.id),
            releaseGroupID: nonEmpty(release?.releaseGroup?.id),
            albumArtist: albumArtist(of: release, primary: primary),
            year: year(of: release?.date),
            releases: releases,
            guests: guests
        )
    }

    /// Port of `Get-MbPrior`: the best release-type prior over the recording's releases (official album/single/EP
    /// 1.0, compilation/soundtrack/DJ-mix 0.85, live 0.7, anything else 0.8; not official ×0.9), 0.8 without
    /// releases; then a live file and a live recording → 1.0, a live mismatch either way ×0.8. Also returns the
    /// release that gave the best prior (album, release group, year). Comparisons are case-insensitive like
    /// PowerShell's `-contains` / `-ne`.
    static func prior(of recording: MBRecording, fileIsLive: Bool) -> (prior: Double, release: MBRelease?) {
        var best: Double = 0
        var bestRelease: MBRelease? = nil
        let ownText: String = (recording.title ?? "") + " " + (recording.disambiguation ?? "")
        var recordingIsLive: Bool = NameFold.tokens(ownText).contains("live")
        for release in recording.releases ?? [] {
            let group: MBReleaseGroup? = release.releaseGroup
            let primaryType: String = (group?.primaryType ?? "").lowercased()
            let secondary: [String] = (group?.secondaryTypes ?? [])
                .map { (type: String) -> String in type.lowercased() }
                .filter { (type: String) -> Bool in !type.isEmpty }
            var value: Double = 0.8
            if secondary.contains("live") {
                recordingIsLive = true
                value = 0.7
            } else if secondary.contains("compilation") || secondary.contains("soundtrack")
                || secondary.contains("dj-mix") {
                value = 0.85
            } else if secondary.isEmpty, ["album", "single", "ep"].contains(primaryType) {
                value = 1.0
            }
            if let status: String = release.status, !status.isEmpty, status.lowercased() != "official" {
                value *= 0.9
            }
            if value > best {
                best = value
                bestRelease = release
            }
        }
        if best == 0 {
            best = 0.8
        }
        if fileIsLive && recordingIsLive {
            best = 1.0
        } else if fileIsLive != recordingIsLive {
            best *= 0.8
        }
        return (best, bestRelease)
    }

    /// The release's credited artist ("Various Artists", "A & B") when it differs from the primary artist.
    static func albumArtist(of release: MBRelease?, primary: String) -> String? {
        guard let credits: [MBArtistCredit] = release?.artistCredit, !credits.isEmpty else {
            return nil
        }
        var text: String = ""
        for credit in credits {
            text += (credit.name ?? credit.artist?.name ?? "") + (credit.joinphrase ?? "")
        }
        let trimmed: String = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, NameFold.fold(trimmed) != NameFold.fold(primary) else {
            return nil
        }
        return trimmed
    }

    /// "2004-03-15" / "2004" → 2004.
    static func year(of date: String?) -> Int? {
        guard let date: String = date, date.count >= 4, let value: Int = Int(date.prefix(4)), value > 0 else {
            return nil
        }
        return value
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text: String = text, !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func uniqueNonEmpty(_ texts: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for text in texts where !text.isEmpty && !seen.contains(text) {
            seen.insert(text)
            result.append(text)
        }
        return result
    }
}

// MARK: - JSON (only the fields recognition uses; every field optional so one odd record never fails the page)

struct MBRecordingSearch: Decodable {
    let recordings: [MBRecording]?
}

struct MBRecording: Decodable {
    let id: String?
    let title: String?
    /// Milliseconds (an integer in practice; decoded as a number to be lenient).
    let length: Double?
    let disambiguation: String?
    let artistCredit: [MBArtistCredit]?
    let releases: [MBRelease]?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case length
        case disambiguation
        case artistCredit = "artist-credit"
        case releases
    }
}

struct MBArtistCredit: Decodable {
    let name: String?
    let joinphrase: String?
    let artist: MBArtist?
}

struct MBArtist: Decodable {
    let name: String?
    let aliases: [MBAlias]?
}

struct MBAlias: Decodable {
    let name: String?
}

struct MBRelease: Decodable {
    let title: String?
    let status: String?
    let date: String?
    let releaseGroup: MBReleaseGroup?
    let artistCredit: [MBArtistCredit]?

    enum CodingKeys: String, CodingKey {
        case title
        case status
        case date
        case releaseGroup = "release-group"
        case artistCredit = "artist-credit"
    }
}

struct MBReleaseGroup: Decodable {
    let id: String?
    let primaryType: String?
    let secondaryTypes: [String]?

    enum CodingKeys: String, CodingKey {
        case id
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
    }
}
