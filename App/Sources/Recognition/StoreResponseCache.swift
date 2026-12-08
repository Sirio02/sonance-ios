import CryptoKit
import Foundation
import SonanceData
import SonanceServices

/// The metadata cache of `docs/DATA_SOURCES.md` over the library database (ADR 0031 #5): key = SHA-256 of the URL,
/// hits kept 90 days, misses 7 days. The URL itself (which holds name tokens) is never stored.
struct StoreResponseCache: ResponseCache {
    static let hitTTLMs: Int64 = 90 * 24 * 3_600_000
    static let missTTLMs: Int64 = 7 * 24 * 3_600_000

    let store: LibraryStore

    func cachedBody(provider: String, url: URL) async -> CachedBody? {
        let found: CachedResponse? = try? await store.cachedResponse(
            provider: provider, requestKey: StoreResponseCache.key(url), now: StoreResponseCache.nowMs())
        guard let cached: CachedResponse = found else { return nil }
        switch cached.status {
        case .hit:
            guard let body: Data = cached.body else { return nil }
            return CachedBody.hit(body)
        case .miss:
            return CachedBody.miss
        }
    }

    func save(provider: String, url: URL, body: Data, isMiss: Bool) async {
        _ = try? await store.storeResponse(
            provider: provider, requestKey: StoreResponseCache.key(url), status: isMiss ? .miss : .hit,
            body: isMiss ? nil : body, now: StoreResponseCache.nowMs(),
            ttlMs: isMiss ? StoreResponseCache.missTTLMs : StoreResponseCache.hitTTLMs)
    }

    static func key(_ url: URL) -> String {
        let digest: SHA256.Digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
    }

    static func nowMs() -> Int64 {
        return Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }
}
