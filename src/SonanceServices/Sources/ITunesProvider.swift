import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// iTunes Search as a matching witness only (ADR 0021, `docs/DATA_SOURCES.md`): one free-text query per track, a port
/// of the probe's `Get-ITunesCandidates`. Its terms allow no artwork, no previews and no caching for display, so only
/// title, artist, length and the live hint of the collection name are read; no ID, album or artwork leaves this file.
public struct ITunesProvider: Sendable {
    public static let searchBase: String = "https://itunes.apple.com/search"
    /// Provider name in the response cache.
    public static let cacheName: String = "itunes"

    private let queue: ProviderQueue
    private let config: RecognitionConfig
    private let cache: (any ResponseCache)?

    /// `cache`: looked up before the queue; every 200 that decodes is saved (a miss when it has no result). Cached
    /// for matching only, never shown (iTunes terms). Busy and failed answers are never cached.
    public init(
        queue: ProviderQueue,
        config: RecognitionConfig = RecognitionConfig(),
        cache: (any ResponseCache)? = nil
    ) {
        self.queue = queue
        self.config = config
        self.cache = cache
    }

    /// `.notFound` without a request when the name has no token left after the version words.
    public func search(name: ParsedName, priority: ProviderQueue.Priority) async -> ProviderOutcome {
        let term: String = ITunesProvider.term(tokens: name.tokens, versionTokens: config.versionTokens)
        guard !term.isEmpty, let url: URL = ITunesProvider.searchURL(term: term) else {
            return .notFound
        }
        if let cache: any ResponseCache = cache,
           let cached: CachedBody = await cache.cachedBody(provider: ITunesProvider.cacheName, url: url) {
            switch cached {
            case .miss:
                return .notFound
            case .hit(let body):
                return ITunesProvider.outcome(decoding: body, fileIsLive: name.isLive)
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
            let outcome: ProviderOutcome = ITunesProvider.outcome(decoding: response.body, fileIsLive: name.isLive)
            // Only a 200 that decoded is cached (decoding yields matches, notFound or failed).
            if response.status == 200, outcome != .failed, let cache: any ResponseCache = cache {
                let isMiss: Bool = outcome == .notFound
                await cache.save(provider: ITunesProvider.cacheName, url: url, body: response.body, isMiss: isMiss)
            }
            return outcome
        }
    }

    /// The name tokens without version words, space-separated (the probe's `$term`).
    static func term(tokens: [String], versionTokens: Set<String>) -> String {
        return tokens.filter { (token: String) -> Bool in !versionTokens.contains(token) }.joined(separator: " ")
    }

    static func searchURL(term: String) -> URL? {
        return URL(string: searchBase + "?media=music&entity=song&limit=25&term=" + QueryEncoding.component(term))
    }

    /// The search body → entries (prior 1.0, 0.8 when the track/collection says live and the file does not, or the
    /// reverse). A body that does not decode is `.failed`; no results is `.notFound`.
    static func outcome(decoding body: Data, fileIsLive: Bool) -> ProviderOutcome {
        let decoded: ITunesSearch
        do {
            decoded = try JSONDecoder().decode(ITunesSearch.self, from: body)
        } catch {
            return .failed
        }
        var entries: [CatalogEntry] = []
        for track in decoded.results ?? [] {
            guard let title: String = track.trackName, !title.isEmpty else {
                continue
            }
            let artistName: String = track.artistName ?? ""
            let primary: String = primaryArtist(of: artistName)
            let liveText: String = title + " " + (track.collectionName ?? "")
            let isLive: Bool = NameFold.tokens(liveText).contains("live")
            var lengthMs: Int? = nil
            if let millis: Double = track.trackTimeMillis, millis.isFinite, millis > 0 {
                lengthMs = Int(millis.rounded())
            }
            entries.append(
                CatalogEntry(
                    source: .iTunes,
                    title: title,
                    primaryArtist: primary,
                    artistVariants: primary.isEmpty ? [] : [primary],
                    allArtists: artistName.isEmpty ? [] : NameParser.splitArtists(artistName),
                    lengthMs: lengthMs,
                    prior: isLive == fileIsLive ? 1.0 : 0.8
                )
            )
        }
        return entries.isEmpty ? .notFound : .matches(entries)
    }

    /// The first artist of an iTunes artist string: cut at "&", "," or the word "feat" (probe split
    /// `\s*(&|,|\bfeat\.?\b)\s*`). The whole string when the cut would leave nothing.
    static func primaryArtist(of artistName: String) -> String {
        var cut: String.Index = artistName.endIndex
        if let separator: String.Index = artistName.firstIndex(where: { (character: Character) -> Bool in
            character == "&" || character == ","
        }) {
            cut = separator
        }
        var searchStart: String.Index = artistName.startIndex
        while searchStart < artistName.endIndex,
              let found: Range<String.Index> = artistName.range(
                  of: "feat",
                  options: [.caseInsensitive],
                  range: searchStart..<artistName.endIndex
              ) {
            let startsWord: Bool = found.lowerBound == artistName.startIndex
                || !isWordCharacter(artistName[artistName.index(before: found.lowerBound)])
            let endsWord: Bool = found.upperBound == artistName.endIndex
                || !isWordCharacter(artistName[found.upperBound])
            if startsWord && endsWord {
                if found.lowerBound < cut {
                    cut = found.lowerBound
                }
                break
            }
            searchStart = found.upperBound
        }
        let head: String = String(artistName[..<cut]).trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? artistName.trimmingCharacters(in: .whitespaces) : head
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        return character.isLetter || character.isNumber || character == "_"
    }
}

// MARK: - JSON (matching fields only: artwork, preview and store URLs are deliberately not decoded)

struct ITunesSearch: Decodable {
    let results: [ITunesTrack]?
}

struct ITunesTrack: Decodable {
    let trackName: String?
    let artistName: String?
    /// Milliseconds (an integer in practice; decoded as a number to be lenient).
    let trackTimeMillis: Double?
    /// Read only for the live hint, never stored or shown.
    let collectionName: String?
}
