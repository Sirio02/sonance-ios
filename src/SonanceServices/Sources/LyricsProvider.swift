import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// What LRCLIB knows about a track (slice 6.3).
public enum LyricsLookupOutcome: Sendable, Equatable {
    /// Timed lyrics in LRC form, with the untimed text when there is one.
    case synced(lrc: String, plain: String?)
    /// Untimed lyrics only. Not `isFinal`: the search for a timed text could not be done, try again later.
    case plain(String, isFinal: Bool)
    /// The track has no words: not a miss.
    case instrumental
    case notFound
    /// Busy, offline, cancelled or an odd answer: nothing to remember, try again later.
    case retryLater
}

/// Lyrics from LRCLIB, through the one queue (`docs/API_NOTES.md`). One request by exact signature when the album and
/// duration are known, then one search: LRCLIB answers the first with its oldest record, which may be empty or untimed
/// while another one has the timed text. When neither has a word, one more search under another name. Nothing is logged (URLs carry titles).
public struct LyricsProvider: Sendable {
    static let getBase: String = "https://lrclib.net/api/get"
    static let searchBase: String = "https://lrclib.net/api/search"
    /// Longer texts are not lyrics.
    static let maxTextBytes: Int = 200 * 1024
    static let durationToleranceSeconds: Double = 3
    /// `/api/get` answers 400 above an hour (live 12-22): longer tracks go straight to the search.
    static let maxExactSeconds: Int = 3600
    /// A duration outside half a second to a day is treated as unknown.
    static let durationRangeMs: ClosedRange<Int> = 500...86_400_000

    private let queue: ProviderQueue

    public init(queue: ProviderQueue) {
        self.queue = queue
    }

    /// - Parameters:
    ///   - title: as shown in the library.
    ///   - version: the library keeps it apart from the title. A live, an acoustic version or a remix takes the timed
    ///     text of that same version only: the original's times belong to another recording.
    ///   - artists: the credited artists in order. The first one names the track; the others help only in the last search.
    ///   - album: nil or blank skips the exact request.
    ///   - durationMs: nil skips the exact request, and a search answers only when its results agree on the length.
    public func lookup(
        title: String, version: String? = nil, artists: [String], album: String?, durationMs: Int?,
        priority: ProviderQueue.Priority
    ) async -> LyricsLookupOutcome {
        let trackName: String = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let names: [String] = artists.map { (name: String) -> String in name.trimmingCharacters(in: .whitespacesAndNewlines) }
        let artistName: String = names.first ?? ""
        if trackName.isEmpty || artistName.isEmpty { return .notFound }
        let albumName: String = (album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var knownMs: Int? = nil
        if let given: Int = durationMs, LyricsProvider.durationRangeMs.contains(given) { knownMs = given }

        let wanted: Wanted = Wanted(title: trackName, version: version ?? "", artist: artistName, durationMs: knownMs)

        /// What the exact record holds, when it is not the last word: untimed words, or nothing.
        var fallback: LyricsLookupOutcome = .notFound
        let seconds: Int? = knownMs.map { (milliseconds: Int) -> Int in (milliseconds + 500) / 1000 }
        if !albumName.isEmpty, let seconds: Int = seconds, seconds <= LyricsProvider.maxExactSeconds,
            let url: URL = LyricsProvider.getURL(
                title: wanted.exactTitle, artist: artistName, album: albumName, seconds: seconds)
        {
            switch await get(url, priority: priority) {
            case .retryLater:
                return .retryLater
            case .body(let data):
                guard let record: LRCLIBRecord = try? JSONDecoder().decode(LRCLIBRecord.self, from: data) else {
                    return .retryLater
                }
                let exact: LyricsLookupOutcome = LyricsProvider.outcome(of: record)
                switch exact {
                case .plain, .notFound: fallback = exact
                default: return exact
                }
            case .missing:
                break
            }
        }

        // Without the version and the guests: the search finds longer titles too, not shorter ones.
        let searched: LyricsLookupOutcome = await search(
            LyricsProvider.searchURL(title: wanted.baseTitle, artist: wanted.artist), wanted: wanted, priority: priority)
        if case .synced = searched { return searched }
        if case .plain(let words, _) = fallback { return .plain(words, isFinal: searched != .retryLater) }
        guard searched == .notFound, let last = LyricsProvider.lastSearch(wanted, others: Array(names.dropFirst())) else {
            return searched
        }
        return await search(last.url, wanted: wanted, others: last.others, priority: priority)
    }

    /// Where to look when the names of the track lead nowhere. A version said in the title: the original, for its words.
    /// Otherwise the first artist may go by another name there ("Banda" for "Banda Uno"): the title with the second
    /// artist, or alone. Only our length can then tell that it is the same recording: nil without it.
    static func lastSearch(_ wanted: Wanted, others: [String]) -> (url: URL?, others: [String]?)? {
        if wanted.kinds.contains("instrumental") { return nil }
        let bare: String = RecordingKind.withoutVersions(wanted.baseTitle)
        let main: String = GuestBracket.split(bare)?.title ?? bare
        if key(main) != key(wanted.baseTitle) {
            return (url: searchURL(title: main, artist: wanted.artist), others: nil)
        }
        if wanted.durationMs == nil { return nil }
        let known: [String] = others.filter { (name: String) -> Bool in !["", wanted.artistKey].contains(key(name)) }
        return (
            url: searchURL(title: wanted.baseTitle, artist: known.first),
            others: known.map { (name: String) -> String in key(name) })
    }

    /// `others`: the keys of the other artists, for a search that is not by the first one (`choice`).
    private func search(
        _ url: URL?, wanted: Wanted, others: [String]? = nil, priority: ProviderQueue.Priority
    ) async -> LyricsLookupOutcome {
        guard let url: URL = url else { return .notFound }
        switch await get(url, priority: priority) {
        // A search with no result answers an empty list: a 404 here is an odd answer.
        case .retryLater, .missing:
            return .retryLater
        case .body(let data):
            guard let records: [LRCLIBRecord] = try? JSONDecoder().decode([LRCLIBRecord].self, from: data) else {
                return .retryLater
            }
            return LyricsProvider.choice(among: records, wanted: wanted, others: others)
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

    static func searchURL(title: String, artist: String?) -> URL? {
        let titlePart: String = "\(searchBase)?track_name=\(QueryEncoding.component(title))"
        guard let artist: String = artist else { return URL(string: titlePart) }
        return URL(string: titlePart + "&artist_name=\(QueryEncoding.component(artist))")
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
        if let text: String = plain { return .plain(text, isFinal: true) }
        return .notFound
    }

    /// The track the lyrics are for.
    struct Wanted {
        /// Without a trailing guest bracket or version.
        let baseTitle: String
        /// The title to ask the exact record with: it says the version when that is another recording.
        let exactTitle: String
        let artist: String
        let durationMs: Int?
        let artistKey: String
        /// The title as other sources may write it: plain, or with the version. For another recording also the title of
        /// the original, which lends its words (`choice` compares the kinds).
        let titleKeys: Set<String>
        /// The words of the title proper ("Live Forever"), without brackets.
        let mainTokens: [String]
        /// "live", "acoustic", ... said beside the title proper: empty for the original and for a remaster.
        let kinds: Set<String>

        init(title: String, version: String, artist: String, durationMs: Int?) {
            let parts: (title: String, version: String) = LyricsProvider.splitVersion(
                GuestBracket.split(title)?.title ?? title, version: version)
            baseTitle = parts.title
            self.artist = artist
            self.durationMs = durationMs
            artistKey = LyricsProvider.key(artist)
            mainTokens = NameFold.tokens(NameFold.mainTitle(parts.title))
            kinds = RecordingKind.kinds(title + " " + version, beside: mainTokens)
            titleKeys = Set([
                LyricsProvider.key(title), LyricsProvider.key(parts.title),
                LyricsProvider.key(parts.title + " " + parts.version),
                LyricsProvider.key(RecordingKind.withoutVersions(parts.title)),
            ]).subtracting([""])
            exactTitle = kinds == RecordingKind.kinds(title, beside: mainTokens)
                ? title : baseTitle + " (" + version + ")"
        }
    }

    /// The best search result with this title and artist (folded). First the records whose length is known to fit, then
    /// those that hold no length; among them timed, then untimed, then "instrumental" (a backing track has the song's name
    /// and length); then the closest length, then the lowest id. Last the words, never the times, of the same title and
    /// artist at another length: another cut of the song, not another "Intro" (`isAnotherCut`, `haveSameWords`). Records
    /// with nothing to show are passed over.
    ///
    /// With `others` (keys) the first artist may be there under a shorter or longer name, or only another artist of ours:
    /// the length must fit.
    static func choice(
        among records: [LRCLIBRecord], wanted: Wanted, others: [String]? = nil
    ) -> LyricsLookupOutcome {
        // A name of punctuation only would equal any other such name.
        if wanted.titleKeys.isEmpty || wanted.artistKey.isEmpty { return .notFound }
        var asked: Double? = nil
        if let milliseconds: Int = wanted.durationMs { asked = Double(milliseconds) / 1000 }
        var usable: [(record: LRCLIBRecord, outcome: LyricsLookupOutcome, shared: Int)] = []
        for record: LRCLIBRecord in records {
            let name: String = record.trackName ?? record.name ?? ""
            guard wanted.titleKeys.contains(key(name)) else { continue }
            let credited: String = record.artistName ?? ""
            let isWhole: Bool = key(credited) == wanted.artistKey
            // "Ada & Banda Uno": ours among others, and only the length can tell it is the same recording.
            let among: Bool = asked != nil && length(record.duration) != nil
                && (credit(credited, names: wanted.artistKey)
                    || others.map { (keys: [String]) -> Bool in
                        isRelated(credited, artist: wanted.artistKey, others: keys)
                    } ?? false)
            guard isWhole || among else { continue }
            var read: LyricsLookupOutcome = outcome(of: record)
            if RecordingKind.kinds(name, beside: wanted.mainTokens) != wanted.kinds { read = wordsOnly(of: read, record: record, for: wanted) }
            if read != .notFound { usable.append((record: record, outcome: read, shared: isWhole ? 0 : 1)) }
        }
        if asked == nil {
            // Without our length, different lengths are different recordings and there is no telling which is ours.
            let lengths: [Double] = usable.compactMap { (item) -> Double? in length(item.record.duration) }
            if let shortest: Double = lengths.min(), let longest: Double = lengths.max(),
                longest - shortest > durationToleranceSeconds
            {
                return .notFound
            }
        }
        /// The words lent by records of another length.
        var lent: [String] = []
        var best: (outcome: LyricsLookupOutcome, tier: Int, shared: Int, distance: Double, id: Int)? = nil
        for item in usable {
            var distance: Double = Double.infinity
            var tier: Int = 0
            var read: LyricsLookupOutcome = item.outcome
            if let ours: Double = asked {
                if let found: Double = length(item.record.duration) {
                    distance = abs(found - ours)
                    if distance > durationToleranceSeconds {
                        // A version named as such is the same song at any length.
                        if item.shared > 0 || (wanted.kinds.isEmpty && !isAnotherCut(found, of: ours)) { continue }
                        read = wordsOnly(of: item.outcome, record: item.record, for: wanted)
                        guard case .plain(let words, _) = read else { continue }
                        lent.append(words)
                        tier = lentTier - 1  // `.plain` adds one below
                    }
                } else {
                    tier = 3
                }
            }
            switch read {
            case .synced: break
            case .plain: tier += 1
            default: tier += 2
            }
            let id: Int = item.record.id ?? Int.max
            if let current = best,
                (current.tier, current.shared, current.distance, current.id) <= (tier, item.shared, distance, id)
            {
                continue
            }
            best = (outcome: read, tier: tier, shared: item.shared, distance: distance, id: id)
        }
        guard let chosen = best else { return .notFound }
        if chosen.tier == lentTier, let first: String = lent.first, !lent.allSatisfy({ (words: String) -> Bool in
            haveSameWords(words, first)
        }) { return .notFound }
        return chosen.outcome
    }

    private static let lentTier: Int = 7

    /// A radio edit or a longer fade is about as long as the original; twice the length is another piece.
    private static func isAnotherCut(_ seconds: Double, of ours: Double) -> Bool {
        return abs(seconds - ours) <= 0.15 * max(seconds, ours)
    }

    /// Two transcriptions of one song share most of their words; two songs of the same name do not.
    private static func haveSameWords(_ first: String, _ second: String) -> Bool {
        let a: Set<String> = Set(NameFold.tokens(first))
        let b: Set<String> = Set(NameFold.tokens(second))
        return Double(a.intersection(b).count) >= 0.5 * Double(min(a.count, b.count))
    }

    /// A credit that can be our track's under other names: one of its other artists, or the first one with fewer words
    /// ("Banda" for "Banda Uno") or more.
    private static func isRelated(_ credited: String, artist: String, others: [String]) -> Bool {
        if others.contains(where: { (name: String) -> Bool in credit(credited, names: name) }) { return true }
        if key(credited).hasPrefix(artist + " ") { return true }
        let words: [Substring] = artist.split(separator: " ")
        return (1..<max(words.count, 1)).contains { (count: Int) -> Bool in
            credit(credited, names: words.prefix(count).joined(separator: " "))
        }
    }

    /// Another version of the song lends its words, never its times; to an instrumental, nothing.
    private static func wordsOnly(
        of outcome: LyricsLookupOutcome, record: LRCLIBRecord, for wanted: Wanted
    ) -> LyricsLookupOutcome {
        guard !wanted.kinds.contains("instrumental"), outcome != .instrumental,
            let words: String = usable(record.plainLyrics)
        else { return .notFound }
        return .plain(words, isFinal: true)
    }

    /// The words that join two artists in a credit.
    private static let joiningWords: Set<String> = [
        "feat", "ft", "featuring", "with", "con", "and", "e", "x", "vs", "versus",
    ]

    /// `artist` (a `key`) is one of the artists of a credit: "banda uno" in "Ada & Banda Uno (feat. Orsa)". Whole names,
    /// so "Queen" is not in "Queen Latifah"; a name may hold a separator or a joining word itself ("Tyler, The Creator",
    /// "Florence and the Machine").
    static func credit(_ credit: String, names artist: String) -> Bool {
        let wanted: String = GuestBracket.matchKey(artist)
        if wanted.isEmpty { return false }
        var words: [String] = []
        var starts: [Int] = []
        var ends: Set<Int> = []
        for part: Substring in credit.split(whereSeparator: { (c: Character) -> Bool in ",&;/+()[]".contains(c) }) {
            starts.append(words.count)
            for word: Substring in key(String(part)).split(separator: " ") {
                if joiningWords.contains(String(word)) {
                    ends.insert(words.count)
                    starts.append(words.count + 1)
                }
                words.append(String(word))
            }
            ends.insert(words.count)
        }
        // An "and" may be missing on one side: at most one between two words.
        let longest: Int = wanted.split(separator: " ").count * 2
        for start: Int in starts {
            for end: Int in ends where end > start && end - start <= longest {
                if GuestBracket.matchKey(words[start..<end].joined(separator: " ")) == wanted { return true }
            }
        }
        return false
    }

    /// "Lanterna - Live" whose version is "Live": the title proper, and the version as the title says it. Only after a
    /// dash: in "Live Lanterna" the word belongs to the title.
    static func splitVersion(_ title: String, version: String) -> (title: String, version: String) {
        let words: Set<String> = Set(NameFold.tokens(version))
        for dash: String in [" - ", " \u{2013} "] {
            guard !words.isEmpty, let cut: Range<String.Index> = title.range(of: dash, options: .backwards) else { continue }
            let head: String = String(title[..<cut.lowerBound])
            let tail: String = String(title[cut.upperBound...])
            if !NameFold.fold(head).isEmpty && words.isSubset(of: NameFold.tokens(tail)) { return (head, tail) }
        }
        return (title, version)
    }

    /// Folded, with a trailing guest bracket dropped (as `AlbumTracklist` compares titles) and without apostrophes:
    /// LRCLIB holds "Dont Stop" and "Don't Stop" as one title.
    static func key(_ name: String) -> String {
        let title: String = GuestBracket.split(name)?.title ?? name
        return NameFold.fold(title.filter { (c: Character) -> Bool in !["'", "\u{2019}", "\u{02BC}", "`"].contains(c) })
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
