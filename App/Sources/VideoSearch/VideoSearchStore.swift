import Foundation
import Observation
import SonanceServices

/// What the store of the key says.
enum VideoSearchVaultAnswer: Sendable, Equatable {
    case found(VideoSearchKey)
    case empty
    /// The Keychain did not answer (locked): nothing is known.
    case unreadable
}

/// Where the key is kept. A protocol so that the demo and the tests leave the Keychain alone.
protocol VideoSearchVault: Sendable {
    func read() async -> VideoSearchVaultAnswer
    func write(_ key: VideoSearchKey) async -> Bool
    func clear() async -> Bool
}

struct VideoSearchKeychain: VideoSearchVault {
    private static let item: KeychainItem = KeychainItem(service: "io.github.sirio02.sonance.videosearch", account: "key")

    @concurrent func read() async -> VideoSearchVaultAnswer {
        switch VideoSearchKeychain.item.read() {
        case .empty: return .empty
        case .unreadable: return .unreadable
        case .found(let data):
            return VideoSearchKey(String(decoding: data, as: UTF8.self)).map(VideoSearchVaultAnswer.found) ?? .empty
        }
    }

    @concurrent func write(_ key: VideoSearchKey) async -> Bool {
        return VideoSearchKeychain.item.write(Data(key.value.utf8))
    }

    @concurrent func clear() async -> Bool {
        return VideoSearchKeychain.item.clear()
    }
}

/// What the search needs from outside: live, demo and tests differ only here.
struct VideoSearchEnvironment {
    let vault: any VideoSearchVault
    let service: any VideoSearchService
    let defaults: UserDefaults
    let now: @MainActor () -> Date
}

extension VideoSearchEnvironment {
    @MainActor static var live: VideoSearchEnvironment {
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        return VideoSearchEnvironment(
            vault: VideoSearchKeychain(),
            service: VideoSearchClient(
                transport: URLSessionTransport(), userAgent: ProviderQueue.userAgent(version: version)),
            defaults: UserDefaults.standard, now: { () -> Date in Date.now })
    }
}

/// The search on YouTube (slice 10.6c, ADR 0065): the user's key, the searches left today and the last things searched, one
/// for the whole app. Logs carry counts and outcomes only: never the words, a title or the key.
@MainActor
@Observable
final class VideoSearchStore {
    static let shared: VideoSearchStore = VideoSearchStore(environment: VideoSearchDemo.environment ?? VideoSearchEnvironment.live)
    /// Not among the preferences of a backup (`BackupSettings` lists what goes there).
    static let ledgerKey: String = "videosearch.ledger"

    enum KeyState: Equatable, Sendable {
        /// Not read yet.
        case unknown
        /// The Keychain did not answer: asked again by `start`.
        case unreadable
        case missing
        case present
    }

    enum KeyOutcome: Equatable, Sendable {
        case saved
        /// Not even the shape of a key, or Google does not know it.
        case wrongKey
        case notAllowed
        case noAnswer
        /// The Keychain refused: nothing is kept.
        case notSaved
    }

    private(set) var keyState: KeyState = .unknown
    private(set) var ledger: VideoSearchLedger

    private var readings: Int = 0
    @ObservationIgnored private let environment: VideoSearchEnvironment
    @ObservationIgnored private var key: VideoSearchKey? = nil
    /// Searches on their way, by their words: whoever asks for the same ones waits for the same answer.
    @ObservationIgnored private var running: [String: Task<Result<[VideoHit], VideoSearchError>, Never>] = [:]

    init(environment: VideoSearchEnvironment) {
        self.environment = environment
        var kept: VideoSearchLedger = environment.defaults.data(forKey: VideoSearchStore.ledgerKey)
            .flatMap { (data: Data) -> VideoSearchLedger? in
                try? JSONDecoder().decode(VideoSearchLedger.self, from: data)
            } ?? VideoSearchLedger()
        kept.forgetOldHits(at: environment.now())
        ledger = kept
    }

    private var needsReading: Bool { return keyState == .unknown || keyState == .unreadable }

    /// Reads the key once; again while the Keychain has not answered.
    func start() async {
        guard needsReading else { return }
        let answer: VideoSearchVaultAnswer = await environment.vault.read()
        guard needsReading else { return }
        switch answer {
        case .found(let found):
            key = found
            keyState = .present
        case .empty: keyState = .missing
        case .unreadable:
            if keyState == .unknown { DiagLog.log("videosearch: the Keychain did not answer") }
            keyState = .unreadable
        }
    }

    var left: Int {
        _ = readings
        return ledger.left(at: environment.now())
    }

    /// The count depends on the clock, which no view observes: `VideoSearchClock` calls this when the day may have changed.
    func readClock() { readings &+= 1 }

    /// When the searches come back.
    var nextDay: Date { return VideoSearchDay.end(of: environment.now()) }

    /// Whether `words` can open the page: a search is left, or today's results are here. Without a key the page asks for it.
    func canOpen(_ words: String) -> Bool {
        return keyState != .present || left > 0 || hits(for: words) != nil
    }

    func hits(for words: String) -> [VideoHit]? {
        return ledger.hits(for: words, at: environment.now())
    }

    // MARK: - The key

    func save(key typed: String) async -> KeyOutcome {
        guard let new: VideoSearchKey = VideoSearchKey(typed) else { return .wrongKey }
        if let failure: VideoSearchError = await environment.service.check(new) {
            DiagLog.log("videosearch: key not accepted (\(failure))")
            switch failure {
            case .wrongKey: return .wrongKey
            case .notAllowed: return .notAllowed
            // It is right: its day is over, which the first search will say.
            case .dayIsOver: break
            case .offline, .busy, .badAnswer, .cancelled: return .noAnswer
            }
        }
        guard await environment.vault.write(new) else { return .notSaved }
        key = new
        keyState = .present
        DiagLog.log("videosearch: key saved")
        return .saved
    }

    /// The key and the last things searched go; the count of the day stays. False: the Keychain refused.
    func forgetKey() async -> Bool {
        guard await environment.vault.clear() else { return false }
        key = nil
        keyState = .missing
        ledger.forgetRecents()
        keep()
        DiagLog.log("videosearch: key removed")
        return true
    }

    // MARK: - Searching

    /// Today's results of the same words, or one search. It goes on to the end even when nobody waits for it any more: it is
    /// counted, so its results are kept.
    func search(_ words: String) async -> Result<[VideoHit], VideoSearchError> {
        if let known: [VideoHit] = hits(for: words) {
            ledger.remember(words, hits: known, at: environment.now())
            keep()
            return .success(known)
        }
        guard let key: VideoSearchKey = key else { return .failure(.wrongKey) }
        let name: String = words.lowercased()
        if let same: Task<Result<[VideoHit], VideoSearchError>, Never> = running[name] { return await same.value }
        guard left > 0 else { return .failure(.dayIsOver) }
        let task: Task<Result<[VideoHit], VideoSearchError>, Never> = Task { await self.ask(words, key: key) }
        running[name] = task
        let answer: Result<[VideoHit], VideoSearchError> = await task.value
        running[name] = nil
        return answer
    }

    private func ask(_ words: String, key: VideoSearchKey) async -> Result<[VideoHit], VideoSearchError> {
        let asked: Date = environment.now()
        ledger.spend(at: asked)
        keep()
        let answer: Result<[VideoHit], VideoSearchError> = await environment.service.search(words, key: key)
        switch answer {
        case .success(let hits):
            // Not when the key was taken away meanwhile: what was searched goes with it.
            if keyState == .present { ledger.remember(words, hits: hits, at: asked) }
            DiagLog.log("videosearch: \(hits.count) results, \(left) left")
        case .failure(let failure):
            if failure == .offline { ledger.giveBack(at: asked) }
            if failure == .dayIsOver { ledger.exhaust(at: asked) }
            DiagLog.log("videosearch: failed (\(failure)), \(left) left")
        }
        keep()
        return answer
    }

    private func keep() {
        guard let data: Data = try? JSONEncoder().encode(ledger) else { return }
        environment.defaults.set(data, forKey: VideoSearchStore.ledgerKey)
    }
}

/// One page of results.
@MainActor
@Observable
final class VideoSearchModel {
    enum Phase: Equatable {
        case idle
        case searching
        case done
        case failed(VideoSearchError)
    }

    private(set) var phase: Phase = .idle
    /// The words the page last asked for.
    private(set) var words: String = ""
    /// They stay while another search runs, or when it fails.
    private(set) var hits: [VideoHit] = []
    /// The words `hits` answer: not `words` after a search that failed.
    private(set) var hitsWords: String = ""

    @ObservationIgnored private let store: VideoSearchStore
    @ObservationIgnored private var generation: Int = 0

    init(store: VideoSearchStore) {
        self.store = store
    }

    /// Only when the user asks for it, never while typing. The same words in flight are not asked twice.
    func search(_ typed: String) {
        let asked: String = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty, !(phase == .searching && asked == words) else { return }
        words = asked
        phase = .searching
        generation += 1
        let mine: Int = generation
        let store: VideoSearchStore = self.store
        Task { [weak self] in
            let answer: Result<[VideoHit], VideoSearchError> = await store.search(asked)
            guard let self, self.generation == mine else { return }
            switch answer {
            case .success(let found):
                self.hits = found
                self.hitsWords = asked
                self.phase = .done
            case .failure(let failure):
                self.phase = .failed(failure)
            }
        }
    }
}
