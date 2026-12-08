import Foundation

/// A cached provider answer: a hit carries the body to decode again, a miss means the catalog had nothing.
public enum CachedBody: Sendable, Equatable {
    case hit(Data)
    case miss
}

/// The metadata cache of ADR 0031 #5, seen from the providers. The app implements it over its SQLite store (TTL,
/// key = SHA-256 of the URL); SonanceServices never depends on the store. Busy and failed answers are never saved.
public protocol ResponseCache: Sendable {
    /// The live (not expired) entry for `url`, nil when there is none.
    func cachedBody(provider: String, url: URL) async -> CachedBody?
    /// Stores a 200 body that decoded; `isMiss` when it held no recording / result.
    func save(provider: String, url: URL, body: Data, isMiss: Bool) async
}
