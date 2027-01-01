import Foundation

/// Why a search failed. No case carries a text of the server.
public enum VideoSearchError: Error, Sendable, Equatable {
    /// The request did not leave: no network.
    case offline
    /// No answer in time, or a server with a problem of its own.
    case busy
    /// The searches of the day are over.
    case dayIsOver
    /// Google does not know the key.
    case wrongKey
    /// The key is right, its project may not use the service, or the key is kept for something else.
    case notAllowed
    case badAnswer
    case cancelled
}

/// The search as the app's model sees it: the demo and the tests answer without a network. Failures are values, as in
/// `MailboxService`.
public protocol VideoSearchService: Sendable {
    /// nil when the key works. It is not a search: the day's count does not move.
    func check(_ key: VideoSearchKey) async -> VideoSearchError?
    /// One search, in the order of YouTube.
    func search(_ words: String, key: VideoSearchKey) async -> Result<[VideoHit], VideoSearchError>
}

/// The YouTube Data API v3 (docs/API_NOTES.md): `search.list` for the videos, `videos.list` for their lengths. The key goes in
/// a header, so no address holds it. Not through `ProviderQueue`: it would repeat a refused request by itself, and here every
/// one counts.
public struct VideoSearchClient: VideoSearchService {
    static let base: String = "https://www.googleapis.com/youtube/v3/"
    /// The most a page may hold is 50; one page is one search.
    static let pageSize: Int = 25

    private let transport: any HTTPTransport
    private let userAgent: String?

    public init(transport: any HTTPTransport, userAgent: String? = nil) {
        self.transport = transport
        self.userAgent = userAgent
    }

    public func check(_ key: VideoSearchKey) async -> VideoSearchError? {
        switch await get("i18nLanguages", ["part": "snippet", "hl": "it", "fields": "kind"], key) {
        case .success: return nil
        case .failure(let failure): return failure
        }
    }

    public func search(_ words: String, key: VideoSearchKey) async -> Result<[VideoHit], VideoSearchError> {
        let answer: Result<Data, VideoSearchError> = await get(
            "search",
            [
                "part": "snippet", "type": "video", "maxResults": String(Self.pageSize), "q": words, "regionCode": "IT",
                "relevanceLanguage": "it",
                "fields": "items(id/videoId,snippet(title,channelTitle,thumbnails/medium/url))",
            ], key)
        let data: Data
        switch answer {
        case .success(let body): data = body
        case .failure(let failure): return .failure(failure)
        }
        guard let page: SearchPage = try? JSONDecoder().decode(SearchPage.self, from: data) else {
            return .failure(.badAnswer)
        }
        var seen: Set<String> = []
        var hits: [VideoHit] = (page.items ?? []).compactMap { (item: SearchPage.Item) -> VideoHit? in
            guard let id: String = item.id?.videoId, let snippet: SearchPage.Snippet = item.snippet, seen.insert(id).inserted
            else { return nil }
            return VideoHit(
                id: id, title: VideoSearchText.plain(snippet.title ?? ""),
                channel: VideoSearchText.plain(snippet.channelTitle ?? ""),
                thumbnail: snippet.thumbnails?.medium?.url.flatMap(Self.pictureAddress))
        }
        guard !hits.isEmpty, !Task.isCancelled else { return .success(hits) }
        // Without the lengths the results are still good.
        let lengths: [String: VideoHit.Length] = await lengths(of: hits.map { (hit: VideoHit) -> String in hit.id }, key)
        for index: Int in hits.indices { hits[index].length = lengths[hits[index].id] }
        return .success(hits)
    }

    private func lengths(of ids: [String], _ key: VideoSearchKey) async -> [String: VideoHit.Length] {
        let answer: Result<Data, VideoSearchError> = await get(
            "videos",
            ["part": "contentDetails", "id": ids.joined(separator: ","), "fields": "items(id,contentDetails/duration)"], key)
        guard case .success(let data) = answer, let page: LengthPage = try? JSONDecoder().decode(LengthPage.self, from: data)
        else { return [:] }
        var found: [String: VideoHit.Length] = [:]
        for item: LengthPage.Item in page.items ?? [] {
            if let id: String = item.id, let text: String = item.contentDetails?.duration {
                found[id] = VideoSearchText.length(text)
            }
        }
        return found
    }

    /// Only a picture over https.
    private static func pictureAddress(_ text: String) -> URL? {
        guard let url: URL = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }

    private func get(
        _ method: String, _ query: [String: String], _ key: VideoSearchKey
    ) async -> Result<Data, VideoSearchError> {
        let text: String = query.sorted { (a: (key: String, value: String), b: (key: String, value: String)) -> Bool in
            a.key < b.key
        }.map { (item: (key: String, value: String)) -> String in
            "\(item.key)=\(QueryEncoding.component(item.value))"
        }.joined(separator: "&")
        guard let url: URL = URL(string: "\(Self.base)\(method)?\(text)") else { return .failure(.badAnswer) }
        var headers: [String: String] = ["Accept": "application/json", "X-Goog-Api-Key": key.value]
        if let userAgent: String = userAgent { headers["User-Agent"] = userAgent }
        do {
            let response: HTTPResponse = try await transport.send(HTTPRequest(url: url, headers: headers))
            if response.status == 200 { return .success(response.body) }
            return .failure(Self.failure(of: response))
        } catch let error as HTTPError {
            return .failure(error == .offline ? .offline : .busy)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.busy)
        }
    }

    /// The machine words of the refusal, old and new forms together; the sentence for people is not read.
    static func failure(of response: HTTPResponse) -> VideoSearchError {
        guard let refusal: Refusal = try? JSONDecoder().decode(Refusal.self, from: response.body) else {
            return response.status >= 500 || response.status == 429 ? .busy : .badAnswer
        }
        let reasons: Set<String> = Set(
            ((refusal.error.errors ?? []) + (refusal.error.details ?? [])).compactMap { (each: Refusal.Reason) -> String? in
                each.reason
            })
        if !reasons.isDisjoint(with: ["quotaExceeded", "dailyLimitExceeded"]) { return .dayIsOver }
        if !reasons.isDisjoint(with: ["API_KEY_INVALID", "keyInvalid", "keyExpired"]) { return .wrongKey }
        // The same word for the allowance of a minute and for the one of a day: only the name or the unit tells them apart.
        let isAboutDay: Bool = (refusal.error.details ?? []).contains { (each: Refusal.Reason) -> Bool in
            let limit: String = (each.metadata?.quota_limit ?? "").lowercased()
            return limit.contains("perday") || (each.metadata?.quota_unit ?? "").contains("/d/")
        }
        if isAboutDay { return .dayIsOver }
        if !reasons.isDisjoint(with: ["rateLimitExceeded", "userRateLimitExceeded", "RATE_LIMIT_EXCEEDED"]) { return .busy }
        switch response.status {
        case 401: return .wrongKey
        case 403: return .notAllowed
        case 429: return .busy
        case 500...: return .busy
        default: return .badAnswer
        }
    }
}

// MARK: - Shapes of the API. Everything is optional: one odd item must not lose the page.

private struct SearchPage: Decodable {
    struct Item: Decodable {
        let id: ID?
        let snippet: Snippet?
    }

    struct ID: Decodable {
        let videoId: String?
    }

    struct Snippet: Decodable {
        let title: String?
        let channelTitle: String?
        let thumbnails: Thumbnails?
    }

    struct Thumbnails: Decodable {
        let medium: Picture?
    }

    struct Picture: Decodable {
        let url: String?
    }

    let items: [Item]?
}

private struct LengthPage: Decodable {
    struct Item: Decodable {
        let id: String?
        let contentDetails: Details?
    }

    struct Details: Decodable {
        let duration: String?
    }

    let items: [Item]?
}

private struct Refusal: Decodable {
    struct Metadata: Decodable {
        let quota_limit: String?
        let quota_unit: String?
    }

    struct Reason: Decodable {
        let reason: String?
        let metadata: Metadata?
    }

    struct Body: Decodable {
        let errors: [Reason]?
        let details: [Reason]?
    }

    let error: Body
}
