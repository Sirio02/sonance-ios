import Foundation
import SonanceServices
import XCTest
@testable import Sonance

/// Answers when the test says so.
private actor FakeVideoSearch: VideoSearchService {
    private(set) var searches: [String] = []
    private var answers: [String: Result<[VideoHit], VideoSearchError>] = [:]
    private var checkFailure: VideoSearchError? = nil
    private var isHeld: Bool = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func answer(_ words: String, _ answer: Result<[VideoHit], VideoSearchError>) { answers[words] = answer }
    func failCheck(_ failure: VideoSearchError?) { checkFailure = failure }
    func hold() { isHeld = true }

    func release() {
        isHeld = false
        let waiting: [CheckedContinuation<Void, Never>] = held
        held = []
        for each: CheckedContinuation<Void, Never> in waiting { each.resume() }
    }

    func check(_ key: VideoSearchKey) async -> VideoSearchError? { return checkFailure }

    func search(_ words: String, key: VideoSearchKey) async -> Result<[VideoHit], VideoSearchError> {
        searches.append(words)
        if isHeld {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in held.append(continuation) }
        }
        return answers[words] ?? .success([])
    }
}

private actor FakeVideoVault: VideoSearchVault {
    private var kept: VideoSearchVaultAnswer
    private let refuses: Bool

    init(_ kept: VideoSearchVaultAnswer, refuses: Bool = false) {
        self.kept = kept
        self.refuses = refuses
    }

    func set(_ answer: VideoSearchVaultAnswer) { kept = answer }
    func read() async -> VideoSearchVaultAnswer { return kept }

    func write(_ key: VideoSearchKey) async -> Bool {
        if !refuses { kept = .found(key) }
        return !refuses
    }

    func clear() async -> Bool {
        if !refuses { kept = .empty }
        return !refuses
    }
}

@MainActor
private final class FakeDay {
    var now: Date = Date(timeIntervalSince1970: 1_798_750_000)  // 2026-12-31, 20:46 UTC
}

/// The count, the key and the page of the search on YouTube (ADR 0065).
@MainActor
final class VideoSearchModelTests: XCTestCase {
    private let suite: String = "sonance.tests.videosearch"
    private let day: FakeDay = FakeDay()
    private let service: FakeVideoSearch = FakeVideoSearch()

    override func setUp() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func aKey() throws -> VideoSearchKey { return try XCTUnwrap(VideoSearchKey("invented-for-the-tests-0123")) }

    private func makeStore(_ vault: FakeVideoVault) throws -> VideoSearchStore {
        let day: FakeDay = self.day
        return VideoSearchStore(environment: VideoSearchEnvironment(
            vault: vault, service: service, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
            now: { () -> Date in day.now }))
    }

    private func readyStore() async throws -> VideoSearchStore {
        let store: VideoSearchStore = try makeStore(FakeVideoVault(.found(try aKey())))
        await store.start()
        XCTAssertEqual(store.keyState, .present)
        return store
    }

    private func hits(_ ids: [String]) -> [VideoHit] {
        return ids.compactMap { (id: String) -> VideoHit? in VideoHit(id: id, title: id, channel: "Canale", thumbnail: nil) }
    }

    private func until(_ condition: () -> Bool) async {
        for _: Int in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testASearchCountsOnceAndIsKeptForTheDay() async throws {
        let store: VideoSearchStore = try await readyStore()
        let found: [VideoHit] = hits(["abcdefghij1", "abcdefghij2"])
        await service.answer("aurora", .success(found))
        let first: Result<[VideoHit], VideoSearchError> = await store.search("aurora")
        XCTAssertEqual(first, .success(found))
        XCTAssertEqual(store.left, 99)
        let again: Result<[VideoHit], VideoSearchError> = await store.search("Aurora")
        XCTAssertEqual(again, .success(found))
        XCTAssertEqual(store.left, 99)

        // The next launch still knows.
        let next: VideoSearchStore = try await readyStore()
        XCTAssertEqual(next.left, 99)
        XCTAssertEqual(next.hits(for: "aurora"), found)
        let asked: [String] = await service.searches
        XCTAssertEqual(asked, ["aurora"])

        day.now.addTimeInterval(86_400)
        XCTAssertEqual(next.left, 100)
        XCTAssertNil(next.hits(for: "aurora"))
        let later: VideoSearchStore = try await readyStore()
        XCTAssertEqual(later.ledger.recents.count, 1)
        XCTAssertEqual(later.ledger.recents.first?.hits, [])
    }

    func testTheHundredthSearchIsTheLast() async throws {
        let store: VideoSearchStore = try await readyStore()
        for index: Int in 0..<100 { _ = await store.search("parole \(index)") }
        XCTAssertEqual(store.left, 0)
        let refused: Result<[VideoHit], VideoSearchError> = await store.search("ancora")
        XCTAssertEqual(refused, .failure(.dayIsOver))
        let count: Int = await service.searches.count
        XCTAssertEqual(count, 100, "nothing leaves the phone")
        XCTAssertFalse(store.canOpen("ancora"))
        XCTAssertTrue(store.canOpen("parole 99"), "today's results open for free")
        day.now = store.nextDay
        XCTAssertEqual(store.left, 100)
        XCTAssertTrue(store.canOpen("ancora"))
    }

    func testWhatIsCountedWhenASearchFails() async throws {
        let store: VideoSearchStore = try await readyStore()
        await service.answer("a", .failure(.offline))
        _ = await store.search("a")
        XCTAssertEqual(store.left, 100, "it never left")
        await service.answer("b", .failure(.busy))
        _ = await store.search("b")
        XCTAssertEqual(store.left, 99)
        await service.answer("c", .failure(.dayIsOver))
        _ = await store.search("c")
        XCTAssertEqual(store.left, 0, "Google's count wins")
        XCTAssertTrue(store.ledger.recents.isEmpty)
    }

    func testTheKeyIsCheckedBeforeItIsKept() async throws {
        let vault: FakeVideoVault = FakeVideoVault(.empty)
        let store: VideoSearchStore = try makeStore(vault)
        await store.start()
        XCTAssertEqual(store.keyState, .missing)
        XCTAssertTrue(store.canOpen("aurora"), "the page asks for the key")
        let short: VideoSearchStore.KeyOutcome = await store.save(key: "corta")
        XCTAssertEqual(short, .wrongKey)
        let cases: [(VideoSearchError, VideoSearchStore.KeyOutcome)] = [
            (.wrongKey, .wrongKey), (.notAllowed, .notAllowed), (.offline, .noAnswer), (.busy, .noAnswer),
        ]
        for (failure, expected) in cases {
            await service.failCheck(failure)
            let outcome: VideoSearchStore.KeyOutcome = await store.save(key: "invented-for-the-tests-0123")
            XCTAssertEqual(outcome, expected)
            XCTAssertEqual(store.keyState, .missing)
        }
        await service.failCheck(nil)
        let saved: VideoSearchStore.KeyOutcome = await store.save(key: " invented-for-the-tests-0123\n")
        XCTAssertEqual(saved, .saved)
        XCTAssertEqual(store.keyState, .present)
        XCTAssertEqual(store.left, 100, "the check is not a search")
        let kept: VideoSearchVaultAnswer = await vault.read()
        XCTAssertEqual(kept, .found(try aKey()))

        _ = await store.search("aurora")
        let forgotten: Bool = await store.forgetKey()
        XCTAssertTrue(forgotten)
        XCTAssertEqual(store.keyState, .missing)
        XCTAssertTrue(store.ledger.recents.isEmpty)
        XCTAssertEqual(store.left, 99, "the count stays")
    }

    func testALockedKeychainIsAskedAgainAndARefusalKeepsNothing() async throws {
        let vault: FakeVideoVault = FakeVideoVault(.unreadable)
        let store: VideoSearchStore = try makeStore(vault)
        await store.start()
        XCTAssertEqual(store.keyState, .unreadable)
        await vault.set(.found(try aKey()))
        await store.start()
        XCTAssertEqual(store.keyState, .present)

        let refusing: VideoSearchStore = try makeStore(FakeVideoVault(.empty, refuses: true))
        await refusing.start()
        let outcome: VideoSearchStore.KeyOutcome = await refusing.save(key: "invented-for-the-tests-0123")
        XCTAssertEqual(outcome, .notSaved)
        XCTAssertEqual(refusing.keyState, .missing)
    }

    /// The key is in no preference: only the count and the searches are.
    func testTheKeyIsNotAmongThePreferences() async throws {
        let store: VideoSearchStore = try makeStore(FakeVideoVault(.empty))
        await store.start()
        _ = await store.save(key: "invented-for-the-tests-0123")
        _ = await store.search("aurora")
        let kept: [String: Any] = UserDefaults(suiteName: suite)?.persistentDomain(forName: suite) ?? [:]
        XCTAssertEqual(Array(kept.keys), [VideoSearchStore.ledgerKey])
        let data: Data = try XCTUnwrap(kept[VideoSearchStore.ledgerKey] as? Data)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("invented"))
    }

    func testTheNewestSearchWinsAndTheOldOneIsKept() async throws {
        let store: VideoSearchStore = try await readyStore()
        await service.answer("prima", .success(hits(["abcdefghij1"])))
        await service.answer("seconda", .success(hits(["abcdefghij2"])))
        await service.hold()
        let model: VideoSearchModel = VideoSearchModel(store: store)
        model.search("  ")
        XCTAssertEqual(model.phase, .idle)
        model.search("prima")
        model.search("prima")
        model.search("seconda")
        XCTAssertEqual(model.phase, .searching)
        await until { store.left == 98 }
        await service.release()
        await until { model.phase == .done }
        XCTAssertEqual(model.hits.map { (hit: VideoHit) -> String in hit.id }, ["abcdefghij2"])
        await until { store.hits(for: "prima") != nil }
        XCTAssertEqual(store.left, 98)
    }

    /// Two pages, or the same one opened again before the answer: one search.
    func testTheSameWordsOnTheirWayAreAskedOnce() async throws {
        let store: VideoSearchStore = try await readyStore()
        await service.answer("aurora", .success(hits(["abcdefghij1"])))
        await service.hold()
        let first: VideoSearchModel = VideoSearchModel(store: store)
        let second: VideoSearchModel = VideoSearchModel(store: store)
        first.search("aurora")
        await until { store.left == 99 }
        second.search("Aurora")
        first.search("mare")
        first.search("aurora")
        await until { store.left == 98 }
        await service.release()
        await until { first.phase == .done && second.phase == .done }
        XCTAssertEqual(first.hits.count, 1)
        XCTAssertEqual(second.hits, first.hits)
        XCTAssertEqual(store.left, 98)
        let asked: [String] = await service.searches
        XCTAssertEqual(Set(asked), ["aurora", "mare"])
        XCTAssertEqual(asked.count, 2)
    }

    /// Asked before nine, refused after: the new day is whole.
    func testARefusalOfYesterdayLeavesTodayWhole() async throws {
        let store: VideoSearchStore = try await readyStore()
        await service.answer("aurora", .failure(.dayIsOver))
        await service.hold()
        let model: VideoSearchModel = VideoSearchModel(store: store)
        model.search("aurora")
        await until { store.left == 99 }
        day.now = store.nextDay
        await service.release()
        await until { model.phase == .failed(.dayIsOver) }
        XCTAssertEqual(store.left, 100)
    }

    func testAFailureKeepsTheResultsOnScreen() async throws {
        let store: VideoSearchStore = try await readyStore()
        await service.answer("aurora", .success(hits(["abcdefghij1"])))
        await service.answer("mare", .failure(.offline))
        let model: VideoSearchModel = VideoSearchModel(store: store)
        model.search("aurora")
        await until { model.phase == .done }
        model.search("mare")
        await until { model.phase == .failed(.offline) }
        XCTAssertEqual(model.hits.count, 1)
        XCTAssertEqual(model.words, "mare")
        XCTAssertEqual(model.hitsWords, "aurora")
    }

    func testWords() throws {
        XCTAssertEqual(VideoSearchWords.left(1), "1 ricerca rimasta oggi")
        XCTAssertEqual(VideoSearchWords.left(0), "0 ricerche rimaste oggi")
        var rome: Calendar = Calendar(identifier: .gregorian)
        rome.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        let next: Date = VideoSearchDay.end(of: day.now)  // 1 January, 9:00 in Rome
        XCTAssertEqual(VideoSearchWords.comeBack(next, now: day.now, calendar: rome), "domani alle 9:00")
        XCTAssertEqual(
            VideoSearchWords.comeBack(next, now: next.addingTimeInterval(-3_600), calendar: rome), "oggi alle 9:00")
        func detail(_ length: VideoHit.Length?) -> String {
            return VideoHit(id: "abcdefghij1", title: "", channel: "Canale", thumbnail: nil, length: length)
                .map(VideoSearchWords.detail) ?? ""
        }
        XCTAssertEqual(detail(.seconds(238)), "Canale · 3:58")
        XCTAssertEqual(detail(.seconds(3_723)), "Canale · 1:02:03")
        XCTAssertEqual(detail(.live), "Canale · in diretta")
        XCTAssertEqual(detail(nil), "Canale")
    }
}
