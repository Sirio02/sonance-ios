import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// What LRCLIB knows about a track (slice 6.3).
public enum LyricsLookupOutcome: Sendable, Equatable {
    /// Timed lyrics in LRC form, with the untimed text when there is one.
    case synced(lrc: String, plain: String?)
    /// Untimed lyrics only.
    case plain(String)
    /// The track has no words: not a miss.
    case instrumental
    case notFound
    /// Busy, offline, cancelled or an odd answer: nothing to remember, try again later.
    case retryLater
}

/// Lyrics from LRCLIB, through the one queue (`docs/API_NOTES.md`). One request by exact signature when the album and
/// duration are known, then at most one search. Nothing is logged (URLs carry titles).
public struct LyricsProvider: Sendable {
    static let getBase: String = "https://lrclib.net/api/get"
    static let searchBase: String = "https://lrclib.net/api/search"
    /// Longer texts are not lyrics.
    static let maxTextBytes: Int = 200 * 1024
    static let durationToleranceSeconds: Double = 3
    /// A duration outside half a second to a day is treated as unknown.
    static let durationRangeMs: ClosedRange<Int> = 500...86_400_000

    private let queue: ProviderQueue

    public init(queue: ProviderQueue) {
        self.queue = queue
    }

    /// - Parameters:
    ///   - title: as shown in the library (a version is asked for only when the title says it).
    ///   - artist: the first credited artist.
    ///   - album: nil or blank skips the exact request.
    ///   - durationMs: nil skips the exact request, and a search answers only when its results agree on the length.
    public func lookup(
        title: String, artist: String, album: String?, durationMs: Int?, priority: ProviderQueue.Priority
    ) async -> LyricsLookupOutcome {
        let trackName: String = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artistName: String = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if trackName.isEmpty || artistName.isEmpty { return .notFound }
        let albumName: String = (album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var knownMs: Int? = nil
        if let given: Int = durationMs, LyricsProvider.durationRangeMs.contains(given) { knownMs = given }

        if !albumName.isEmpty, let milliseconds: Int = knownMs,
            let url: URL = LyricsProvider.getURL(
                title: trackName, artist: artistName, album: albumName, seconds: (milliseconds + 500) / 1000)
        {
            switch await get(url, priority: priority) {
            case .retryLater:
                return .retryLater
            case .body(let data):
                guard let record: LRCLIBRecord = try? JSONDecoder().decode(LRCLIBRecord.self, from: data) else {
                    return .retryLater
                }
                return LyricsProvider.outcome(of: record)
            case .missing:
                break
            }
        }

        guard let url: URL = LyricsProvider.searchURL(title: trackName, artist: artistName) else { return .notFound }
        switch await get(url, priority: priority) {
        // A search with no result answers an empty list: a 404 here is an odd answer.
        case .retryLater, .missing:
            return .retryLater
        case .body(let data):
            guard let records: [LRCLIBRecord] = try? JSONDecoder().decode([LRCLIBRecord].self, from: data) else {
                return .retryLater
            }
            return LyricsProvider.choice(among: records, title: trackName, artist: artistName, durationMs: knownMs)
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

    static func getURL(title: String, artist: String, album: String, seconds: Int) -> URL? {
        let artistValue: String = QueryEncoding.component(artist)
        let titleValue: String = QueryEncoding.component(title)
        let albumValue: String = QueryEncoding.component(album)
        return URL(
            string: "\(getBase)?artist_name=\(artistValue)&track_name=\(titleValue)&album_name=\(albumValue)"
                + "&duration=\(seconds)")
    }

    static func searchURL(title: String, artist: String) -> URL? {
        let titleValue: String = QueryEncoding.component(title)
        let artistValue: String = QueryEncoding.component(artist)
        return URL(string: "\(searchBase)?track_name=\(titleValue)&artist_name=\(artistValue)")
    }

    // MARK: - Reading

    /// What one record holds. A synced text without a single line of words counts as not synced.
    static func outcome(of record: LRCLIBRecord) -> LyricsLookupOutcome {
        if record.instrumental == true { return .instrumental }
        let plain: String? = usable(record.plainLyrics)
        if let synced: String = usable(record.syncedLyrics),
            LRCParser.parse(synced).contains(where: { (line: LyricLine) -> Bool in !line.text.isEmpty })
        {
            return .synced(lrc: synced, plain: plain)
        }
        if let text: String = plain { return .plain(text) }
        return .notFound
    }

    /// The best search result with exactly this title and artist (folded) and a compatible length: synced first, then
    /// the closest duration, then the lowest id. Records with nothing to show are passed over.
    static func choice(
        among records: [LRCLIBRecord], title: String, artist: String, durationMs: Int?
    ) -> LyricsLookupOutcome {
        let titleKey: String = key(title)
        let artistKey: String = key(artist)
        // A name of punctuation only would equal any other such name.
        if titleKey.isEmpty || artistKey.isEmpty { return .notFound }
        let named: [LRCLIBRecord] = records.filter { (record: LRCLIBRecord) -> Bool in
            guard key(record.trackName ?? record.name ?? "") == titleKey else { return false }
            let credited: String = key(record.artistName ?? "")
            // "Banda Uno & Ada": more artists after ours, and only the length can tell it is the same recording.
            return credited == artistKey
                || (durationMs != nil && length(record.duration) != nil && credited.hasPrefix(artistKey + " "))
        }
        var asked: Double? = nil
        if let milliseconds: Int = durationMs { asked = Double(milliseconds) / 1000 }
        if asked == nil {
            // Without our length, different lengths are different recordings and there is no telling which is ours.
            let lengths: [Double] = named.compactMap { (record: LRCLIBRecord) -> Double? in length(record.duration) }
            if let shortest: Double = lengths.min(), let longest: Double = lengths.max(),
                longest - shortest > durationToleranceSeconds
            {
                return .notFound
            }
        }
        var best: (outcome: LyricsLookupOutcome, tier: Int, distance: Double, id: Int)? = nil
        for record: LRCLIBRecord in named {
            var distance: Double = Double.infinity
            if let wanted: Double = asked, let found: Double = length(record.duration) {
                distance = abs(found - wanted)
                if distance > durationToleranceSeconds { continue }
            }
            let read: LyricsLookupOutcome = outcome(of: record)
            if read == .notFound { continue }
            var tier: Int = 1
            if case .synced = read { tier = 0 }
            let id: Int = record.id ?? Int.max
            if let current = best, (current.tier, current.distance, current.id) <= (tier, distance, id) { continue }
            best = (outcome: read, tier: tier, distance: distance, id: id)
        }
        guard let chosen = best else { return .notFound }
        return chosen.outcome
    }

    /// Folded, with a trailing guest bracket dropped (as `AlbumTracklist` compares titles).
    static func key(_ name: String) -> String {
        return NameFold.fold(GuestBracket.split(name)?.title ?? name)
    }

    private static func length(_ seconds: Double?) -> Double? {
        guard let value: Double = seconds, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// Nil for a missing, blank or oversized text.
    private static func usable(_ text: String?) -> String? {
        guard let value: String = text, value.utf8.count <= maxTextBytes,
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }
}

// MARK: - JSON (only the fields used; every field optional)

struct LRCLIBRecord: Decodable {
    let id: Int?
    let name: String?
    let trackName: String?
    let artistName: String?
    /// Seconds.
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
}
