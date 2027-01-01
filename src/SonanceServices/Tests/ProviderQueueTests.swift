import Foundation
import XCTest
@testable import SonanceServices

/// The single scheduler (ADR 0031 #4, `docs/DATA_SOURCES.md`): User-Agent, per-host spacing, Retry-After and
/// back-off, busy vs failed, visible before background, cancellation. Virtual clock, fake transport, no network.
final class ProviderQueueTests: XCTestCase {
    private let musicBrainzURL: String = "https://musicbrainz.org/ws/2/recording?fmt=json&limit=1&query=invented"
    private let iTunesURL: String = "https://itunes.apple.com/search?media=music&entity=song&limit=1&term=invented"
    private let coverURL: String = "https://coverartarchive.org/release-group/b0000000-0000-4000-8000-000000000001/front-500"

    private func get(_ text: String) -> HTTPRequest {
        return HTTPRequest(url: TestSupport.url(text))
    }

    func testEveryRequestCarriesTheIdentifyingUserAgentAndNoEmail() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json("{}")])
        let queue: ProviderQueue = ProviderQueue(version: "1.4", transport: fake, clock: TestClock())
        let spoofed: HTTPRequest = HTTPRequest(url: TestSupport.url(musicBrainzURL), headers: ["user-agent": "other"])
        _ = await queue.perform(spoofed, priority: .visible)

        let sent: [HTTPRequest] = await fake.requests
        XCTAssertEqual(sent.count, 1)
        let agent: String? = sent.first?.headers["User-Agent"]
        XCTAssertEqual(agent, "Sonance/1.4 ( https://github.com/Sirio02/sonance-ios )")
        XCTAssertFalse(agent?.contains("@") ?? true)
        XCTAssertNil(sent.first?.headers["user-agent"])
        XCTAssertEqual(queue.userAgent, ProviderQueue.userAgent(version: "1.4"))
    }

    func testSpacingIsEnforcedPerHost() async {
        let fake: FakeTransport = FakeTransport()
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        _ = await queue.perform(get(musicBrainzURL), priority: .background)
        _ = await queue.perform(get(musicBrainzURL), priority: .background)
        _ = await queue.perform(get(iTunesURL), priority: .background)
        _ = await queue.perform(get(iTunesURL), priority: .background)
        _ = await queue.perform(get(coverURL), priority: .background)
        // Long after its last start: no wait.
        _ = await queue.perform(get(musicBrainzURL), priority: .background)

        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps.count, 2)
        XCTAssertEqual(sleeps.first ?? 0, 1.1, accuracy: 0.0001)
        XCTAssertEqual(sleeps.last ?? 0, 3.1, accuracy: 0.0001)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 6)
    }

    func testRetryAfterIsHonouredThenSuccess() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.code(503, retryAfter: "7"), .json("{\"recordings\":[]}")])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(musicBrainzURL), priority: .background)

        guard case .response(let response) = result else {
            return XCTFail("expected a response, got \(result)")
        }
        XCTAssertEqual(response.status, 200)
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [7])
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testRepeated503AnswersBusyAfterExponentialBackoff() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.code(503, retryAfter: "1")])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(musicBrainzURL), priority: .background)

        // Waits 1, 2, 4, 8, 8 s (23 s); the next 8 s would pass the 30 s budget: busy after 6 requests.
        XCTAssertEqual(result, .busy(retryAfterSeconds: 1))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 6)
        // After the 1 s back-off the 1.1 s spacing adds 0.1 s; the back-off waits themselves:
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps.filter { (each: Double) -> Bool in each >= 1 }, [1, 2, 4, 8, 8])
        XCTAssertEqual(sleeps.count, 6)
        let stats: ProviderQueue.HostStats? = await queue.stats["musicbrainz.org"]
        XCTAssertEqual(stats?.sent, 6)
        XCTAssertEqual(stats?.shed, 6)
        XCTAssertEqual(stats?.gaveUp, 1)
        let line: String = await queue.statsLine()
        XCTAssertEqual(line, "musicbrainz.org sent 6 shed 6 timeout 0 offline 0 busy 1")
    }

    func testSheddingThatStopsGetsThroughWithinTheBudget() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [
            .code(503, retryAfter: "1"), .code(503, retryAfter: "1"), .code(503, retryAfter: "1"),
            .code(503, retryAfter: "1"), .code(200),
        ])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(musicBrainzURL), priority: .background)

        guard case .response(let response) = result else {
            return XCTFail("expected a response, got \(result)")
        }
        XCTAssertEqual(response.status, 200)
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps.filter { (each: Double) -> Bool in each >= 1 }, [1, 2, 4, 8])
    }

    func testALongRetryAfterIsWaitedOutDespiteTheBudget() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.code(429, retryAfter: "45"), .code(200)])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(iTunesURL), priority: .background)

        guard case .response(let response) = result else {
            return XCTFail("expected a response, got \(result)")
        }
        XCTAssertEqual(response.status, 200)
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [45])
    }

    func testRepeatedLongRetryAfterIsWaitedOutOnceThenBusy() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.code(429, retryAfter: "45")])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(iTunesURL), priority: .visible)

        // 45 s waited once; a second 45 s would pass 60 s in all: busy, the host is free again.
        XCTAssertEqual(result, .busy(retryAfterSeconds: 45))
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [45])
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testBackoffIsCapped() {
        let policy: ProviderQueue.Policy = .standard
        XCTAssertEqual(policy.backoff(attempt: 0, retryAfter: nil), 1)
        XCTAssertEqual(policy.backoff(attempt: 3, retryAfter: 5), 8)
        XCTAssertEqual(policy.backoff(attempt: 10, retryAfter: nil), 8, "the doubling stops at the step cap")
        XCTAssertEqual(policy.backoff(attempt: 0, retryAfter: 45), 45, "a longer Retry-After is honoured")
    }

    func testRetryAfterAboveTheCapAnswersBusyAtOnce() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.code(429, retryAfter: "120")])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let result: QueueResult = await queue.perform(get(iTunesURL), priority: .visible)

        XCTAssertEqual(result, .busy(retryAfterSeconds: 120))
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1)
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [])
    }

    /// An open page asks again after seconds: the host is left alone for as long as it asked.
    func testAHostThatAskedForALongWaitIsNotAskedBefore() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.code(429, retryAfter: "120"), .code(200)])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: clock, policy: .standard)
        let request: HTTPRequest = get(iTunesURL)
        _ = await queue.perform(request, priority: .visible)
        try? await clock.sleep(seconds: 20)
        let early: QueueResult = await queue.perform(request, priority: .visible)
        XCTAssertEqual(early, .busy(retryAfterSeconds: 100))
        let sent: Int = await fake.requestCount()
        XCTAssertEqual(sent, 1)
        try? await clock.sleep(seconds: 100)
        let late: QueueResult = await queue.perform(request, priority: .visible)
        guard case .response = late else { return XCTFail("the wait is over") }
    }

    /// One request that gives up on a shedding server does not make the next one fail unsent.
    func testAShortWaitIsSatOutByTheNextRequest() async {
        let fake: FakeTransport = FakeTransport()
        let shed: FakeReply = .code(503, retryAfter: "5")
        await fake.stub("itunes.apple.com", [shed, .code(200)])
        let clock: TestClock = TestClock()
        let queue: ProviderQueue = ProviderQueue(
            version: "1.0", transport: fake, clock: clock, policy: TestSupport.unspaced)
        let first: QueueResult = await queue.perform(get(iTunesURL), priority: .visible)
        XCTAssertEqual(first, .busy(retryAfterSeconds: 5))
        let second: QueueResult = await queue.perform(get(iTunesURL), priority: .background)
        guard case .response = second else { return XCTFail("it was sent after the wait") }
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [5])
    }

    func testOfflineAndTimeoutAreBusyNeverFailed() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.failure(.offline)])
        await fake.stub("itunes.apple.com", [.failure(.timeout)])
        await fake.stub("coverartarchive.org", [.failure(.other)])
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: TestClock())

        let offline: QueueResult = await queue.perform(get(musicBrainzURL), priority: .background)
        let timeout: QueueResult = await queue.perform(get(iTunesURL), priority: .background)
        let other: QueueResult = await queue.perform(get(coverURL), priority: .background)
        XCTAssertEqual(offline, .busy(retryAfterSeconds: nil))
        XCTAssertEqual(timeout, .busy(retryAfterSeconds: nil))
        XCTAssertEqual(other, .failed)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 3)
    }

    func testStatusMapping() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("limit=1&query=missing", [.code(404)])
        await fake.stub("limit=1&query=broken", [.code(501)])
        await fake.stub("limit=1&query=refused", [.code(403)])
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: TestClock())
        let base: String = "https://musicbrainz.org/ws/2/recording?fmt=json&limit=1&query="

        let missing: QueueResult = await queue.perform(get(base + "missing"), priority: .background)
        let broken: QueueResult = await queue.perform(get(base + "broken"), priority: .background)
        let refused: QueueResult = await queue.perform(get(base + "refused"), priority: .background)
        guard case .response(let response) = missing else {
            return XCTFail("404 must reach the provider")
        }
        XCTAssertEqual(response.status, 404)
        XCTAssertEqual(broken, .failed)
        XCTAssertEqual(refused, .failed)
        // 403 and 501 are never retried.
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 3)
    }

    /// A broken server says nothing about the song: "later". A refusal is a failure, as any other status.
    /// Both let the host rest.
    func testAServerFaultIsBusyAndARefusalFailsWithoutARetry() async {
        for status: Int in [403, 500, 502, 504] {
            let expected: QueueResult = status == 403 ? .failed : .busy(retryAfterSeconds: nil)
            let fake: FakeTransport = FakeTransport()
            await fake.stub("itunes.apple.com", [.code(status), .code(200)])
            let clock: TestClock = TestClock()
            let queue: ProviderQueue = ProviderQueue(
                version: "1.0", transport: fake, clock: clock, policy: TestSupport.unspaced)
            let first: QueueResult = await queue.perform(get(iTunesURL), priority: .background)
            XCTAssertEqual(first, expected, "\(status)")
            let sent: Int = await fake.requestCount()
            XCTAssertEqual(sent, 1, "\(status): asked once")
            let stats: ProviderQueue.HostStats? = await queue.stats["itunes.apple.com"]
            XCTAssertEqual(stats?.shed, 1)
            XCTAssertEqual(stats?.gaveUp, 1)
            // The host rests for a moment, then it is asked again.
            let second: QueueResult = await queue.perform(get(iTunesURL), priority: .visible)
            guard case .response = second else { return XCTFail("\(status): got \(second)") }
            let sleeps: [Double] = await clock.sleeps
            XCTAssertEqual(sleeps, [ProviderQueue.refusalHoldSeconds], "\(status)")
        }
    }

    func testARefusalThatSaysHowLongIsBelieved() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.code(403, retryAfter: "90"), .code(200)])
        let queue: ProviderQueue = ProviderQueue(version: "1.0", transport: fake, clock: TestClock())
        let first: QueueResult = await queue.perform(get(iTunesURL), priority: .background)
        XCTAssertEqual(first, .failed)
        let early: QueueResult = await queue.perform(get(iTunesURL), priority: .background)
        XCTAssertEqual(early, .busy(retryAfterSeconds: 90), "not asked before")
        let sent: Int = await fake.requestCount()
        XCTAssertEqual(sent, 1)
    }

    func testRetryAfterParsing() {
        XCTAssertEqual(ProviderQueue.retryAfterSeconds("3"), 3)
        XCTAssertEqual(ProviderQueue.retryAfterSeconds(" 1.5 "), 1.5)
        XCTAssertNil(ProviderQueue.retryAfterSeconds("Wed, 21 Oct 2026 07:28:00 GMT"))
        XCTAssertNil(ProviderQueue.retryAfterSeconds("-2"))
        XCTAssertNil(ProviderQueue.retryAfterSeconds(nil))
    }

    func testVisibleRequestsGoBeforeWaitingBackgroundOnes() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json("{}")])
        await fake.closeGate(for: "query=first")
        let queue: ProviderQueue = ProviderQueue(
            version: "1.0",
            transport: fake,
            clock: TestClock(),
            policy: TestSupport.unspaced
        )
        let base: String = "https://musicbrainz.org/ws/2/recording?fmt=json&limit=1&query="

        let first: Task<QueueResult, Never> = Task {
            await queue.perform(HTTPRequest(url: TestSupport.url(base + "first")), priority: .background)
        }
        await TestSupport.waitUntil { await fake.requestCount() == 1 }
        let background: Task<QueueResult, Never> = Task {
            await queue.perform(HTTPRequest(url: TestSupport.url(base + "background")), priority: .background)
        }
        await TestSupport.waitUntil { await queue.waitingCount(host: "musicbrainz.org") == 1 }
        let visible: Task<QueueResult, Never> = Task {
            await queue.perform(HTTPRequest(url: TestSupport.url(base + "visible")), priority: .visible)
        }
        await TestSupport.waitUntil { await queue.waitingCount(host: "musicbrainz.org") == 2 }
        let waiting: Int = await queue.waitingCount(host: "musicbrainz.org")
        XCTAssertEqual(waiting, 2)

        await fake.openGate()
        _ = await first.value
        _ = await background.value
        _ = await visible.value

        let order: [String] = await fake.urls()
        XCTAssertEqual(order, [base + "first", base + "visible", base + "background"])
    }

    func testCancelledWaiterAnswersBusyPromptly() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json("{}")])
        await fake.closeGate(for: "query=holder")
        let queue: ProviderQueue = ProviderQueue(
            version: "1.0",
            transport: fake,
            clock: TestClock(),
            policy: TestSupport.unspaced
        )
        let base: String = "https://musicbrainz.org/ws/2/recording?fmt=json&limit=1&query="

        let holder: Task<QueueResult, Never> = Task {
            await queue.perform(HTTPRequest(url: TestSupport.url(base + "holder")), priority: .background)
        }
        await TestSupport.waitUntil { await fake.requestCount() == 1 }
        let waiter: Task<QueueResult, Never> = Task {
            await queue.perform(HTTPRequest(url: TestSupport.url(base + "waiter")), priority: .visible)
        }
        await TestSupport.waitUntil { await queue.waitingCount(host: "musicbrainz.org") == 1 }
        waiter.cancel()
        let cancelled: QueueResult = await waiter.value
        XCTAssertEqual(cancelled, .busy(retryAfterSeconds: nil))
        let waiting: Int = await queue.waitingCount(host: "musicbrainz.org")
        XCTAssertEqual(waiting, 0)

        await fake.openGate()
        let held: QueueResult = await holder.value
        guard case .response = held else {
            return XCTFail("the holder must complete")
        }
        let order: [String] = await fake.urls()
        XCTAssertEqual(order, [base + "holder"])
    }
}
