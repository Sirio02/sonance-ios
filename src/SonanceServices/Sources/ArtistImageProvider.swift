import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SonanceCore

/// A photo of an artist from Wikimedia Commons, with what its licence asks to show next to it.
public struct ArtistImage: Sendable, Equatable {
    /// The MusicBrainz artist it belongs to.
    public let artistID: String
    /// The image bytes as served (the caller decodes and stores them).
    public let data: Data
    /// Plain text, nil when the page names nobody.
    public let author: String?
    /// "CC BY-SA 4.0", "Public domain"; nil when the page does not say.
    public let license: String?
    public let pageURL: String

    public init(artistID: String, data: Data, author: String?, license: String?, pageURL: String) {
        self.artistID = artistID
        self.data = data
        self.author = author
        self.license = license
        self.pageURL = pageURL
    }
}

public enum ArtistImageOutcome: Sendable, Equatable {
    case found(ArtistImage)
    /// The artist is known and has no photo.
    case noImage(artistID: String)
    /// Still the artist the caller already has an answer about: nothing more was asked.
    case same
    /// None of the recognized tracks and albums names this artist: no photo rather than a namesake's.
    case unidentified
    /// Busy, offline, cancelled or an odd answer: nothing to remember, try at another opening.
    case retryLater
}

/// Artist photos (slice 6.2, ADR 0045), through the one queue: MusicBrainz (the artist of a recognized recording or
/// album, with its Wikidata link) -> Wikidata (P18, one free image) -> Commons (thumbnail, author, licence) -> the image.
public struct ArtistImageProvider: Sendable {
    static let artistBase: String = "https://musicbrainz.org/ws/2/artist"
    static let wikidataBase: String = "https://www.wikidata.org/w/api.php"
    static let commonsBase: String = "https://commons.wikimedia.org/w/api.php"
    static let thumbnailWidth: Int = 960
    /// A thumbnail of that width weighs 50-200 KB; more than this is not one.
    static let maximumBytes: Int = 8 * 1024 * 1024
    /// "Various Artists": an entry of MusicBrainz, not somebody.
    static let variousArtists: String = "89ad4ac3-39f7-470e-963a-56509c546377"

    private let queue: ProviderQueue

    public init(queue: ProviderQueue) {
        self.queue = queue
    }

    /// - Parameters:
    ///   - name: the artist as the library writes it: the catalog's artist must have this name or alias.
    ///   - recordings, releaseGroups: MusicBrainz IDs of tracks and albums of this artist, best evidence first.
    ///   - known: the artist whose answer is still good; the lookup stops there when it is this one.
    public func lookup(
        name: String, recordings: [String], releaseGroups: [String], known: String? = nil,
        priority: ProviderQueue.Priority
    ) async -> ArtistImageOutcome {
        let queries: [String] = recordings.compactMap(MusicIdentifiers.mbid).map { (id: String) -> String in "recording=" + id }
            + releaseGroups.compactMap(MusicIdentifiers.mbid).map { (id: String) -> String in "release-group=" + id }
        for query: String in queries {
            guard let url: URL = ArtistImageProvider.artistURL(query) else { continue }
            switch await get(url, accept: "application/json", priority: priority) {
            case .retryLater: return .retryLater
            case .missing: continue  // the recording or album was merged away
            case .body(let data):
                guard let artists: [MBArtistEntry] = ArtistImageProvider.artists(decoding: data) else { return .retryLater }
                guard let artist: IdentifiedArtist = ArtistImageProvider.artist(named: name, among: artists) else { continue }
                if artist.id == known { return .same }
                return await image(of: artist, priority: priority)
            }
        }
        return .unidentified
    }

    private func image(of artist: IdentifiedArtist, priority: ProviderQueue.Priority) async -> ArtistImageOutcome {
        guard let item: String = artist.wikidataItem, let claimsURL: URL = ArtistImageProvider.claimsURL(item: item) else {
            return .noImage(artistID: artist.id)
        }
        let fileName: String
        switch await get(claimsURL, accept: "application/json", priority: priority) {
        case .retryLater: return .retryLater
        case .missing: return .noImage(artistID: artist.id)
        case .body(let data):
            guard let claims: [WDClaim] = ArtistImageProvider.claims(decoding: data) else { return .retryLater }
            guard let best: String = ArtistImageProvider.bestFile(claims) else { return .noImage(artistID: artist.id) }
            fileName = best
        }
        guard let infoURL: URL = ArtistImageProvider.imageInfoURL(fileName: fileName) else {
            return .noImage(artistID: artist.id)
        }
        let info: CommonsImage
        switch await get(infoURL, accept: "application/json", priority: priority) {
        case .retryLater: return .retryLater
        case .missing: return .noImage(artistID: artist.id)
        case .body(let data):
            guard let page: CMPage = ArtistImageProvider.commonsPage(decoding: data) else { return .retryLater }
            guard let read: CommonsImage = ArtistImageProvider.commonsImage(page) else { return .noImage(artistID: artist.id) }
            info = read
        }
        switch await get(info.thumbnail, accept: "image/*", priority: priority) {
        case .retryLater: return .retryLater
        case .missing: return .noImage(artistID: artist.id)
        case .body(let data):
            // Asked again next month, not at every opening of the page.
            if data.isEmpty || data.count > ArtistImageProvider.maximumBytes { return .noImage(artistID: artist.id) }
            return .found(
                ArtistImage(
                    artistID: artist.id, data: data, author: info.author, license: info.license, pageURL: info.pageURL))
        }
    }

    private enum Fetched {
        case body(Data)
        case missing
        case retryLater
    }

    private func get(_ url: URL, accept: String, priority: ProviderQueue.Priority) async -> Fetched {
        switch await queue.perform(HTTPRequest(url: url, headers: ["Accept": accept]), priority: priority) {
        case .busy, .failed: return .retryLater
        case .response(let response): return response.status == 404 ? .missing : .body(response.body)
        }
    }

    // MARK: - URLs

    static func artistURL(_ query: String) -> URL? {
        return URL(string: artistBase + "?" + query + "&inc=aliases+url-rels&fmt=json&limit=25")
    }

    static func claimsURL(item: String) -> URL? {
        return URL(string: wikidataBase + "?action=wbgetclaims&entity=" + item + "&property=P18&format=json")
    }

    static func imageInfoURL(fileName: String) -> URL? {
        let filter: String = QueryEncoding.component("Artist|Attribution|LicenseShortName")
        return URL(
            string: commonsBase + "?action=query&format=json&formatversion=2&prop=imageinfo&titles="
                + QueryEncoding.component("File:" + fileName) + "&iiprop=" + QueryEncoding.component("url|mime|extmetadata")
                + "&iiurlwidth=\(thumbnailWidth)&iiextmetadatafilter=" + filter)
    }

    // MARK: - Who it is

    struct IdentifiedArtist: Equatable {
        let id: String
        /// "Q123", nil when MusicBrainz links no item.
        let wikidataItem: String?
    }

    static func artists(decoding data: Data) -> [MBArtistEntry]? {
        return (try? JSONDecoder().decode(MBArtistPage.self, from: data))?.artists
    }

    /// The one artist called `name` (folded): by its own name first, else by an alias. Two of them, or none: nil.
    static func artist(named name: String, among artists: [MBArtistEntry]) -> IdentifiedArtist? {
        let key: String = NameFold.fold(name)
        if key.isEmpty { return nil }
        let named: [MBArtistEntry] = artists.filter { (artist: MBArtistEntry) -> Bool in NameFold.fold(artist.name ?? "") == key }
        let candidates: [MBArtistEntry] = !named.isEmpty ? named : artists.filter { (artist: MBArtistEntry) -> Bool in
            (artist.aliases ?? []).contains { (alias: MBAlias) -> Bool in NameFold.fold(alias.name ?? "") == key }
        }
        guard candidates.count == 1, let id: String = MusicIdentifiers.mbid(candidates[0].id), id != variousArtists else {
            return nil
        }
        let links: [String] = (candidates[0].relations ?? []).compactMap { (relation: MBRelation) -> String? in
            relation.type == "wikidata" && relation.ended != true ? wikidataItem(relation.url?.resource) : nil
        }
        return IdentifiedArtist(id: id, wikidataItem: links.first)
    }

    /// The item at the end of `https://www.wikidata.org/wiki/Q123`.
    static func wikidataItem(_ resource: String?) -> String? {
        guard let last: Substring = resource?.split(separator: "/").last, last.first == "Q" else { return nil }
        let digits: Substring = last.dropFirst()
        guard !digits.isEmpty, digits.count <= 12, digits.allSatisfy({ (c: Character) -> Bool in c.isASCII && c.isNumber })
        else { return nil }
        return String(last)
    }

    // MARK: - Which image

    static func claims(decoding data: Data) -> [WDClaim]? {
        // `claims` is `{}` (or, in older answers, `[]`) without the property. A deleted item answers 200 with an
        // `error` that says so: no photo. Any other error (busy, read only) is not an answer.
        guard let answer: WDClaimsAnswer = try? JSONDecoder().decode(WDClaimsAnswer.self, from: data) else {
            if (try? JSONDecoder().decode(WDEmptyClaims.self, from: data)) != nil { return [] }
            let failure: WDFailure? = try? JSONDecoder().decode(WDFailure.self, from: data)
            return failure?.error.code == "no-such-entity" ? [] : nil
        }
        return answer.claims.p18 ?? []
    }

    /// The preferred image, else the first normal one (deprecated ones never).
    static func bestFile(_ claims: [WDClaim]) -> String? {
        for rank: String in ["preferred", "normal"] {
            for claim: WDClaim in claims where claim.rank == rank {
                if let name: String = claim.mainsnak?.datavalue?.value, !name.isEmpty { return name }
            }
        }
        return nil
    }

    struct CommonsImage: Equatable {
        let thumbnail: URL
        let author: String?
        let license: String?
        let pageURL: String
    }

    static func commonsPage(decoding data: Data) -> CMPage? {
        return (try? JSONDecoder().decode(CMAnswer.self, from: data))?.query?.pages?.first
    }

    /// Nil when the page holds no picture (deleted, a video, an address outside Wikimedia).
    static func commonsImage(_ page: CMPage) -> CommonsImage? {
        guard let info: CMImageInfo = page.imageinfo?.first, (info.mime ?? "").hasPrefix("image/"),
            let thumbnail: URL = wikimediaURL(info.thumburl), let pageURL: URL = wikimediaURL(info.descriptionurl)
        else { return nil }
        let meta: CMMetadata? = info.extmetadata
        return CommonsImage(
            thumbnail: thumbnail, author: plainText(meta?.attribution?.value) ?? plainText(meta?.artist?.value),
            license: plainText(meta?.licenseShortName?.value), pageURL: pageURL.absoluteString)
    }

    private static func wikimediaURL(_ text: String?) -> URL? {
        guard let text: String = text, let url: URL = URL(string: text), url.scheme == "https",
            let host: String = url.host, host.hasSuffix(".wikimedia.org")
        else { return nil }
        return url
    }

    /// Text of a short HTML fragment: tags dropped, the usual entities decoded, spaces collapsed, at most 120
    /// characters. Nil when nothing is left.
    static func plainText(_ html: String?) -> String? {
        guard let html: String = html else { return nil }
        var text: String = ""
        var insideTag: Bool = false
        for character: Character in html.prefix(8_000) {
            if character == "<" {
                insideTag = true
                text.append(" ")
            } else if character == ">" && insideTag {
                insideTag = false
            } else if !insideTag {
                text.append(character)
            }
        }
        // `&amp;` last: "&amp;lt;" is the text "&lt;".
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&#160;", " "), ("&quot;", "\""), ("&#34;", "\""), ("&#39;", "'"), ("&#039;", "'"),
            ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"),
        ]
        for (entity, plain) in entities { text = text.replacingOccurrences(of: entity, with: plain) }
        let words: String = text.split(whereSeparator: { (c: Character) -> Bool in c.isWhitespace }).joined(separator: " ")
        if words.isEmpty { return nil }
        return words.count > 120 ? String(words.prefix(119)) + "…" : words
    }
}

// MARK: - JSON (only the fields used, every one optional)

struct MBArtistPage: Decodable {
    let artists: [MBArtistEntry]
}

struct MBArtistEntry: Decodable {
    let id: String?
    let name: String?
    let aliases: [MBAlias]?
    let relations: [MBRelation]?
}

struct MBRelation: Decodable {
    struct Target: Decodable {
        let resource: String?
    }

    let type: String?
    let ended: Bool?
    let url: Target?
}

struct WDClaimsAnswer: Decodable {
    struct Claims: Decodable {
        let p18: [WDClaim]?

        enum CodingKeys: String, CodingKey {
            case p18 = "P18"
        }
    }

    let claims: Claims
}

struct WDFailure: Decodable {
    struct Reason: Decodable {
        let code: String?
    }

    let error: Reason
}

struct WDEmptyClaims: Decodable {
    let claims: [String]
}

struct WDClaim: Decodable {
    struct Snak: Decodable {
        let datavalue: Value?
    }

    struct Value: Decodable {
        let value: String?
    }

    let rank: String?
    let mainsnak: Snak?
}

struct CMAnswer: Decodable {
    struct Query: Decodable {
        let pages: [CMPage]?
    }

    let query: Query?
}

struct CMPage: Decodable {
    let imageinfo: [CMImageInfo]?
}

struct CMImageInfo: Decodable {
    let thumburl: String?
    let descriptionurl: String?
    let mime: String?
    let extmetadata: CMMetadata?
}

struct CMMetadata: Decodable {
    struct Field: Decodable {
        let value: String?
    }

    let artist: Field?
    let attribution: Field?
    let licenseShortName: Field?

    enum CodingKeys: String, CodingKey {
        case artist = "Artist"
        case attribution = "Attribution"
        case licenseShortName = "LicenseShortName"
    }

    /// An empty `extmetadata` comes as `[]`, and a value may be a number: neither is worth losing the photo for.
    init(from decoder: Decoder) throws {
        let container: KeyedDecodingContainer<CodingKeys>? = try? decoder.container(keyedBy: CodingKeys.self)
        func field(_ key: CodingKeys) -> Field? {
            guard let container: KeyedDecodingContainer<CodingKeys> = container else { return nil }
            return try? container.decode(Field.self, forKey: key)
        }
        artist = field(.artist)
        attribution = field(.attribution)
        licenseShortName = field(.licenseShortName)
    }
}
