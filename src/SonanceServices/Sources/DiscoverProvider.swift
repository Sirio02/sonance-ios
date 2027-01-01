import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// What the catalogue answered.
public enum DiscoverOutcome<Value: Sendable & Equatable>: Sendable, Equatable {
    case found(Value)
    /// Nothing there, or nothing that `DiscoverRules` lets through.
    case notFound
    /// Busy, offline, cancelled or an odd answer: try again later.
    case retryLater
}

/// One page of a search.
public struct DiscoverResults: Sendable, Equatable {
    public var records: [DiscoverSummary]
    /// nil on the last page.
    public var nextPage: Int?

    public init(records: [DiscoverSummary], nextPage: Int?) {
        self.records = records
        self.nextPage = nextPage
    }
}

/// Free records from the Internet Archive's netlabels (slice 8.0, ADR 0051), through the one queue. Only the words the
/// user typed, a genre, a year or an item ID leave the device. The item's answer carries the uploader's email and the
/// reviews: they are not decoded, and the cache keeps the finished `DiscoverRecord`, never the answer.
public struct DiscoverProvider: Sendable {
    public static let name: String = "archive.org"
    static let searchBase: String = "https://archive.org/advancedsearch.php"
    static let itemBase: String = "https://archive.org/metadata/"
    static let fileBase: String = "https://archive.org/download/"
    static let imageBase: String = "https://archive.org/services/img/"
    static let pageBase: String = "https://archive.org/details/"
    static let maximumWords: Int = 8

    /// "MP3" alone would match the 64 kbps previews too.
    private static let formats: [String] = ["VBR", "320Kbps", "256Kbps", "224Kbps", "192Kbps", "160Kbps", "128Kbps"]
        .map { (rate: String) -> String in "\"\(rate) MP3\"" }

    /// Netlabel records with a Creative Commons licence and an MP3, not huge. `DiscoverRules` checks each one again.
    static let baseQuery: String = "mediatype:audio AND collection:netlabels AND licenseurl:*creativecommons.org*"
        + " AND format:(\(formats.joined(separator: " OR ")))"
        + " AND item_size:[1 TO \(DiscoverRules.maximumItemBytes)]"
    static let fields: [String] = [
        "identifier", "title", "creator", "licenseurl", "date", "subject", "collection", "item_size",
    ]

    private let queue: ProviderQueue
    private let cache: (any ResponseCache)?

    public init(queue: ProviderQueue, cache: (any ResponseCache)? = nil) {
        self.queue = queue
        self.cache = cache
    }

    // MARK: - Draw

    /// Up to `limit` records at random: one request, two the first time a genre or a year comes out (its size is cached).
    /// - Parameter seen: IDs not to show again.
    public func draw<Generator: RandomNumberGenerator & Sendable>(
        genre: DiscoverGenre?, limit: Int, seen: Set<String> = [], currentYear: Int,
        priority: ProviderQueue.Priority = .visible,
        generator: Generator = SystemRandomNumberGenerator()
    ) async -> DiscoverOutcome<[DiscoverSummary]> {
        var random: Generator = generator
        // A year with nothing, or a page of records already seen or refused: another try, not an empty shelf.
        for _ in 0..<3 {
            let scope: DiscoverScope = DiscoverDraw.scope(genre: genre, currentYear: currentYear, using: &random)
            let isGrowing: Bool = (scope.year ?? 0) >= currentYear
            guard let count: Int = await self.count(of: scope, isGrowing: isGrowing, priority: priority) else {
                return .retryLater
            }
            guard let slice: DiscoverSlice = DiscoverDraw.slice(of: scope, count: count, using: &random) else { continue }
            let query: String = DiscoverProvider.query(scope: scope)
            guard let url: URL = DiscoverProvider.searchURL(
                query: query, sort: slice.newestFirst ? "publicdate desc" : "publicdate asc", page: slice.page,
                rows: DiscoverDraw.pageSize),
                let answer: SearchAnswer = await search(url, priority: priority) else { return .retryLater }
            let picked: [DiscoverSummary] = DiscoverDraw.pick(limit, from: answer.records, seen: seen, using: &random)
            if !picked.isEmpty { return .found(picked) }
        }
        return .notFound
    }

    /// - Parameter isGrowing: the current year: asked again every time. A zero is not kept either: it may be a fault.
    private func count(
        of scope: DiscoverScope, isGrowing: Bool, priority: ProviderQueue.Priority
    ) async -> Int? {
        guard let url: URL = DiscoverProvider.searchURL(
            query: DiscoverProvider.query(scope: scope), sort: nil, page: 1, rows: 0) else { return nil }
        if let cached: CachedBody = await cache?.cachedBody(provider: DiscoverProvider.name, url: url),
           case .hit(let body) = cached, let answer: SearchAnswer = DiscoverProvider.decodeSearch(body) {
            return answer.total
        }
        guard case .response(let response) = await queue.perform(HTTPRequest(url: url), priority: priority),
              response.status == 200, let answer: SearchAnswer = DiscoverProvider.decodeSearch(response.body) else {
            return nil
        }
        if answer.total > 0, !isGrowing {
            await cache?.save(provider: DiscoverProvider.name, url: url, body: response.body, isMiss: false)
        }
        return answer.total
    }

    // MARK: - Search

    /// Records whose title, author or subjects hold every word, the site's best matches first. With a genre the text may be
    /// empty: every record of the genre.
    /// - Parameter page: 1-based, from `DiscoverResults.nextPage`.
    public func search(
        text: String, genre: DiscoverGenre? = nil, page: Int = 1, priority: ProviderQueue.Priority = .visible
    ) async -> DiscoverOutcome<DiscoverResults> {
        let words: String? = DiscoverProvider.wordsQuery(text)
        if words == nil && genre == nil { return .notFound }
        let size: Int = DiscoverDraw.pageSize
        guard page >= 1, page * size <= DiscoverDraw.reachable else { return .notFound }
        let query: String = DiscoverProvider.query(scope: DiscoverScope(genre: genre)) + (words ?? "")
        guard let url: URL = DiscoverProvider.searchURL(query: query, sort: nil, page: page, rows: size),
              let answer: SearchAnswer = await search(url, priority: priority) else { return .retryLater }
        let hasMore: Bool = page * size < answer.total && (page + 1) * size <= DiscoverDraw.reachable
        if answer.records.isEmpty && !hasMore { return .notFound }
        return .found(DiscoverResults(records: answer.records, nextPage: hasMore ? page + 1 : nil))
    }

    // MARK: - Record

    /// The record with its tracks. `.notFound` when the item is gone, locked, or not one `DiscoverRules` accepts.
    public func record(
        id: String, priority: ProviderQueue.Priority = .visible
    ) async -> DiscoverOutcome<DiscoverRecord> {
        guard let url: URL = DiscoverProvider.itemURL(id: id) else { return .notFound }
        if let cached: CachedBody = await cache?.cachedBody(provider: DiscoverProvider.name, url: url) {
            switch cached {
            case .miss:
                return .notFound
            case .hit(let body):
                if let record: DiscoverRecord = try? JSONDecoder().decode(DiscoverRecord.self, from: body) {
                    return .found(record)
                }
            }
        }
        guard case .response(let response) = await queue.perform(HTTPRequest(url: url), priority: priority) else {
            return .retryLater
        }
        var found: DiscoverRecord? = nil
        if response.status != 404 {
            guard response.status == 200,
                  let item: ItemBody = try? JSONDecoder().decode(ItemBody.self, from: response.body) else {
                return .retryLater
            }
            // A missing item is `{}`; an error, or an answer without its main part, is a fault of the moment.
            if item.error != nil { return .retryLater }
            if item.metadata == nil, item.isDark != true, response.body.count > 4 { return .retryLater }
            found = DiscoverProvider.record(id: id, item: item)
        }
        guard let record: DiscoverRecord = found else {
            await cache?.save(provider: DiscoverProvider.name, url: url, body: Data(), isMiss: true)
            return .notFound
        }
        if let body: Data = try? JSONEncoder().encode(record) {
            await cache?.save(provider: DiscoverProvider.name, url: url, body: body, isMiss: false)
        }
        return .found(record)
    }

    // MARK: - Addresses

    /// The page of the item on the site, always shown with the record.
    public static func pageURL(id: String) -> URL? {
        return address(pageBase, id: id)
    }

    /// A small picture of the item (about 180 px), for the shelves.
    public static func thumbnailURL(id: String) -> URL? {
        return address(imageBase, id: id)
    }

    /// A track or the cover. The site redirects to the server that holds it.
    public static func fileURL(id: String, fileName: String) -> URL? {
        let parts: [Substring] = fileName.split(separator: "/")
        guard DiscoverRules.isValidID(id), !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        let path: String = parts.map { (part: Substring) -> String in QueryEncoding.component(String(part)) }
            .joined(separator: "/")
        return URL(string: fileBase + id + "/" + path)
    }

    static func itemURL(id: String) -> URL? {
        return address(itemBase, id: id)
    }

    private static func address(_ base: String, id: String) -> URL? {
        return DiscoverRules.isValidID(id) ? URL(string: base + id) : nil
    }

    static func searchURL(query: String, sort: String?, page: Int, rows: Int) -> URL? {
        var items: [String] = ["q=" + QueryEncoding.component(query)]
        items += fields.map { (field: String) -> String in "fl%5B%5D=" + field }
        if let sort: String = sort { items.append("sort%5B%5D=" + QueryEncoding.component(sort)) }
        items += ["rows=\(rows)", "page=\(page)", "output=json"]
        return URL(string: searchBase + "?" + items.joined(separator: "&"))
    }

    // MARK: - Query

    static func query(scope: DiscoverScope) -> String {
        var query: String = baseQuery
        if let genre: DiscoverGenre = scope.genre {
            let names: [String] = genre.subjects.map { (subject: String) -> String in "\"\(subject)\"" }
            query += " AND subject:(\(names.joined(separator: " OR ")))"
        }
        if let year: Int = scope.year {
            query += " AND publicdate:[\(year)-01-01 TO \(year)-12-31]"
        }
        return query
    }

    /// Every word in the title, the author or the subjects. nil when no word is left.
    static func wordsQuery(_ text: String) -> String? {
        let words: ArraySlice<String> = searchWords(text).prefix(maximumWords)
        guard !words.isEmpty else { return nil }
        return words.map { (word: String) -> String in
            " AND (title:(\(word)) OR creator:(\(word)) OR subject:(\(word)))"
        }.joined()
    }

    /// Letters and digits in small letters, with the apostrophe inside a word ("l'amore" is one word for the site): no
    /// sign and no "NOT" of the query language gets through. The marks stay: the site ignores Latin accents, but a
    /// Cyrillic or Japanese letter with its mark is another letter.
    static func searchWords(_ text: String) -> [String] {
        let plain: String = text.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
        return plain.split(whereSeparator: { (character: Character) -> Bool in
            !character.isLetter && !character.isNumber && character != "'"
        }).map { (word: Substring) -> String in
            word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        }.filter { (word: String) -> Bool in !word.isEmpty }
    }

    // MARK: - Answers

    struct SearchAnswer {
        var total: Int
        var records: [DiscoverSummary]
    }

    private func search(_ url: URL, priority: ProviderQueue.Priority) async -> SearchAnswer? {
        guard case .response(let response) = await queue.perform(HTTPRequest(url: url), priority: priority),
              response.status == 200 else { return nil }
        return DiscoverProvider.decodeSearch(response.body)
    }

    /// nil for anything but a search answer (the site reports its errors with status 200).
    static func decodeSearch(_ body: Data) -> SearchAnswer? {
        guard let decoded: SearchBody = try? JSONDecoder().decode(SearchBody.self, from: body) else { return nil }
        let records: [DiscoverSummary] = decoded.response.docs.compactMap { (doc: ItemFields) -> DiscoverSummary? in
            try? DiscoverRules.summary(of: doc.entry(id: doc.identifier?.first ?? "")).get()
        }
        return SearchAnswer(total: decoded.response.numFound, records: records)
    }

    private static func record(id: String, item: ItemBody) -> DiscoverRecord? {
        guard let metadata: ItemFields = item.metadata, item.isDark != true,
              metadata.restricted?.first?.lowercased() != "true" else { return nil }
        let files: [DiscoverSourceFile] = (item.files ?? []).compactMap { (file: FileFields) -> DiscoverSourceFile? in
            guard let name: String = file.name?.first, file.isPrivate?.first?.lowercased() != "true" else { return nil }
            return DiscoverSourceFile(
                name: name, format: file.format?.first ?? "", isOriginal: file.source?.first == "original",
                madeFrom: file.original?.first, title: file.title?.first, artist: file.artist?.first ?? file.creator?.first,
                track: file.track?.first, length: file.length?.first, bytes: file.size?.first.flatMap(Int64.init))
        }
        return try? DiscoverRules.record(of: metadata.entry(id: id), files: files).get()
    }

    private struct SearchBody: Decodable {
        struct Response: Decodable {
            var numFound: Int
            var docs: [ItemFields]
        }

        var response: Response
    }

    private struct ItemBody: Decodable {
        /// Missing when the item does not exist (the answer is `{}`).
        var metadata: ItemFields?
        var files: [FileFields]?
        var isDark: Bool?
        var error: LooseText?

        enum CodingKeys: String, CodingKey {
            case metadata, files, error
            case isDark = "is_dark"
        }
    }

    private struct ItemFields: Decodable {
        var identifier: LooseText?
        var title: LooseText?
        var creator: LooseText?
        var licenseurl: LooseText?
        var date: LooseText?
        var subject: LooseText?
        var collection: LooseText?
        var size: LooseText?
        var restricted: LooseText?

        enum CodingKeys: String, CodingKey {
            case identifier, title, creator, licenseurl, date, subject, collection
            case size = "item_size"
            case restricted = "access-restricted-item"
        }

        func entry(id: String) -> DiscoverEntry {
            return DiscoverEntry(
                id: id, title: title?.first, creators: creator?.values ?? [], licenseURL: licenseurl?.first,
                date: date?.first, subjects: subject?.values ?? [], collections: collection?.values ?? [],
                totalBytes: size?.first.flatMap(Int64.init))
        }
    }

    private struct FileFields: Decodable {
        var name: LooseText?
        var format: LooseText?
        var source: LooseText?
        var original: LooseText?
        var title: LooseText?
        var artist: LooseText?
        var creator: LooseText?
        var track: LooseText?
        var length: LooseText?
        var size: LooseText?
        var isPrivate: LooseText?

        enum CodingKeys: String, CodingKey {
            case name, format, source, original, title, artist, creator, track, length, size
            case isPrivate = "private"
        }
    }

    /// The site writes a field as a string, a number or a list of them, as it likes; anything else reads as empty.
    private struct LooseText: Decodable {
        var values: [String]
        var first: String? { return values.first }

        init(from decoder: any Decoder) throws {
            let container: any SingleValueDecodingContainer = try decoder.singleValueContainer()
            if let text: String = try? container.decode(String.self) {
                values = text.isEmpty ? [] : [text]
            } else if let number: Int64 = try? container.decode(Int64.self) {
                values = [String(number)]
            } else if let number: Double = try? container.decode(Double.self) {
                values = [String(number)]
            } else if let list: [LooseText] = try? container.decode([LooseText].self) {
                values = list.flatMap { (each: LooseText) -> [String] in each.values }
            } else {
                values = []
            }
        }
    }
}
