import Foundation
import SonanceServices

/// An invented search for UI tests and screenshots: no network, no Keychain, no real video. `-videosearch.demo`:
/// - `noKey`: no key yet. One that starts with "wrong" is refused, any other works. Also with the demo library alone.
/// - `results` (and any other value): 87 searches left; "niente" finds nothing, "offline" does not leave the phone.
/// - `last`: one search left.
/// - `over`: none.
enum VideoSearchDemo {
    enum Mode: String, Sendable {
        case noKey
        case results
        case last
        case over
    }

    static let key: String = "videosearch.demo"

    static let mode: Mode? = {
        if let raw: String = UserDefaults.standard.string(forKey: VideoSearchDemo.key) { return Mode(rawValue: raw) ?? .results }
        return LibraryDemo.mode != nil ? .noKey : nil
    }()

    /// nil outside the demo.
    @MainActor static var environment: VideoSearchEnvironment? {
        guard let mode: Mode = VideoSearchDemo.mode else { return nil }
        let suite: String = "videosearch.demo.state"
        guard let defaults: UserDefaults = UserDefaults(suiteName: suite) else { return nil }
        defaults.removePersistentDomain(forName: suite)
        var ledger: VideoSearchLedger = VideoSearchLedger()
        let now: Date = Date.now
        let spent: Int
        switch mode {
        case .noKey: spent = 0
        case .results: spent = 13
        case .last: spent = 99
        case .over: spent = 100
        }
        for _: Int in 0..<spent { ledger.spend(at: now) }
        defaults.set(try? JSONEncoder().encode(ledger), forKey: VideoSearchStore.ledgerKey)
        return VideoSearchEnvironment(
            vault: VideoSearchDemoVault(hasKey: mode != .noKey), service: VideoSearchDemoService(), defaults: defaults,
            now: { () -> Date in Date.now })
    }
}

private actor VideoSearchDemoVault: VideoSearchVault {
    private var key: VideoSearchKey?

    init(hasKey: Bool) {
        key = hasKey ? VideoSearchKey("invented-for-the-demo-0123456789") : nil
    }

    func read() async -> VideoSearchVaultAnswer {
        return key.map(VideoSearchVaultAnswer.found) ?? .empty
    }

    func write(_ new: VideoSearchKey) async -> Bool {
        key = new
        return true
    }

    func clear() async -> Bool {
        key = nil
        return true
    }
}

private struct VideoSearchDemoService: VideoSearchService {
    func check(_ key: VideoSearchKey) async -> VideoSearchError? {
        try? await Task.sleep(for: .milliseconds(300))
        return key.value.hasPrefix("wrong") ? .wrongKey : nil
    }

    func search(_ words: String, key: VideoSearchKey) async -> Result<[VideoHit], VideoSearchError> {
        try? await Task.sleep(for: .milliseconds(300))
        if words == "offline" { return .failure(.offline) }
        if words == "niente" { return .success([]) }
        let videos: [(String, String, VideoHit.Length?)] = [
            ("Aurora boreale, una notte intera", "Cielo del Nord", .seconds(238)),
            ("Aurora (dal vivo in teatro)", "Le Stanze Alte", .seconds(321)),
            ("Aurora · versione acustica", "Marea Alta", .seconds(246)),
            ("Aurora, prove in studio con tutta l'orchestra e un titolo che non finisce più", "Vento Largo", .seconds(4_044)),
            ("Aurora sul porto", "Orsa Minore", .live),
            ("Prima dell'aurora", "Piccolo Faro", nil),
        ]
        return .success(videos.enumerated().compactMap { (item: (offset: Int, element: (String, String, VideoHit.Length?))) -> VideoHit? in
            VideoHit(
                id: "demo-video\(item.offset)", title: item.element.0, channel: item.element.1, thumbnail: nil,
                length: item.element.2)
        })
    }
}
