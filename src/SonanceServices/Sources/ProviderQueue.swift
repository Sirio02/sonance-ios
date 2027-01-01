import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Monotonic time for the queue, in seconds. Production uses `ContinuousQueueClock`; tests inject a virtual clock
/// whose `sleep` advances time at once, so spacing and back-off are checked without waiting.
public protocol QueueClock: Sendable {
    /// Seconds since an arbitrary fixed origin.
    func now() async -> Double
    /// Waits `seconds` (or returns at once when <= 0). Throws `CancellationError` when the task is cancelled.
    func sleep(seconds: Double) async throws
}

/// `ContinuousClock` (keeps counting while the device sleeps, so a spacing never shrinks after a suspension).
public struct ContinuousQueueClock: QueueClock {
    private let origin: ContinuousClock.Instant

    public init() {
        self.origin = ContinuousClock.now
    }

    public func now() async -> Double {
        let elapsed: Duration = ContinuousClock.now - origin
        return elapsed.totalSeconds
    }

    public func sleep(seconds: Double) async throws {
        guard seconds > 0 else {
            try Task.checkCancellation()
            return
        }
        let nanoseconds: Double = min(seconds, 3600) * 1e9
        try await Task.sleep(nanoseconds: UInt64(nanoseconds))
    }
}

/// What the queue answers for one request.
public enum QueueResult: Sendable, Equatable {
    /// 2xx or 404 (the provider decides what a 404 means).
    case response(HTTPResponse)
    /// 429/503 after the retries, a fault of the server (500, 502, 504), offline, timeout or cancelled. Never "not found"
    /// (DATA_SOURCES "busy").
    case busy(retryAfterSeconds: Double?)
    /// Any other status (403 too) or transport failure: not retried now.
    case failed
}

/// The single scheduler for every web source (ADR 0012, ADR 0031 #4, `docs/DATA_SOURCES.md`).
///
/// - One request in flight per host, a minimum spacing between the starts of two requests to the same host
///   (MusicBrainz 1.1 s, iTunes 3.1 s, Cover Art Archive 1.0 s, any other host 1.0 s). Different hosts run in parallel.
/// - Waiting requests are served `visible` first, then `background`, each in arrival order.
/// - 429 and 503 are retried with exponential back-off (at least the `Retry-After` seconds, each step capped); the
///   queue's own waits stay inside a time budget per request, a longer `Retry-After` is honoured, and all the waits of
///   one request stay within the cap (60 s): MusicBrainz sheds load with `503 + Retry-After: 1` on about half of the requests when
///   busy (12-12 device trial, ADR 0034 #7), and a few short retries get through. A `Retry-After` above the cap, the
///   last retry, or a wait past the budget answers `.busy` with that value so the caller can schedule a later attempt.
/// - 500, 502 and 504 answer `.busy` at once, without a retry: a broken server says nothing about the song. 403 answers
///   `.failed`: a service that keeps refusing must not hold up what the others know. After any of the four the host rests, for
///   its `Retry-After` or a moment (iTunes says 403 when it is asked too often).
/// - Offline, timeout and task cancellation answer `.busy(nil)` promptly.
/// - Every request carries `User-Agent: Sonance/<version> ( https://github.com/Sirio02/sonance-ios )`, never an email.
/// The queue never logs URLs (they carry name tokens).
public actor ProviderQueue {
    public enum Priority: Sendable, Equatable {
        /// The user is looking at the result (review screen, a track on screen).
        case visible
        /// Library work (recognition of pending tracks, covers).
        case background
    }

    /// Spacing, retries and back-off. `standard` holds the values of `docs/DATA_SOURCES.md` and the probe.
    public struct Policy: Sendable, Equatable {
        /// Minimum seconds between two request starts, by host (exact host or any subdomain of it).
        public var spacingSeconds: [String: Double]
        /// Spacing for a host not in `spacingSeconds`.
        public var fallbackSpacingSeconds: Double
        /// Retries after the first 429/503 (so at most `maxRetries + 1` requests).
        public var maxRetries: Int
        /// First back-off delay; doubled at every retry.
        public var backoffBaseSeconds: Double
        /// No single wait is longer than this; a longer `Retry-After` answers busy at once.
        public var backoffCapSeconds: Double
        /// The doubling stops here (a larger `Retry-After`, up to `backoffCapSeconds`, is still honoured).
        public var backoffStepCapSeconds: Double
        /// Total back-off one request may spend; a retry whose wait would pass it answers busy instead.
        public var retryBudgetSeconds: Double

        public init(
            spacingSeconds: [String: Double],
            fallbackSpacingSeconds: Double,
            maxRetries: Int,
            backoffBaseSeconds: Double,
            backoffCapSeconds: Double,
            backoffStepCapSeconds: Double = .infinity,
            retryBudgetSeconds: Double = .infinity
        ) {
            self.spacingSeconds = spacingSeconds
            self.fallbackSpacingSeconds = fallbackSpacingSeconds
            self.maxRetries = maxRetries
            self.backoffBaseSeconds = backoffBaseSeconds
            self.backoffCapSeconds = backoffCapSeconds
            self.backoffStepCapSeconds = backoffStepCapSeconds
            self.retryBudgetSeconds = retryBudgetSeconds
        }

        /// MusicBrainz sheds search load with `503 + Retry-After: 1`: waits 1, 2, 4, 8, 8 s (23 s in all, within the
        /// 30 s budget), so a request gets 6 tries before the track is deferred (ADR 0034 #7).
        public static let standard: Policy = Policy(
            spacingSeconds: [
                "musicbrainz.org": 1.1,
                "itunes.apple.com": 3.1,
                "coverartarchive.org": 1.0,
            ],
            fallbackSpacingSeconds: 1.0,
            maxRetries: 6,
            backoffBaseSeconds: 1,
            backoffCapSeconds: 60,
            backoffStepCapSeconds: 8,
            retryBudgetSeconds: 30
        )

        func spacing(forHost host: String) -> Double {
            if let exact: Double = spacingSeconds[host] {
                return exact
            }
            for (domain, seconds) in spacingSeconds where host.hasSuffix("." + domain) {
                return seconds
            }
            return fallbackSpacingSeconds
        }

        /// Wait before retry number `attempt` (0-based): base × 2^attempt up to the step cap, at least `retryAfter`, at
        /// most the cap. Same doubling idea as `RecognitionRules.retryDelaySeconds`, for another purpose: this one is
        /// per request.
        func backoff(attempt: Int, retryAfter: Double?) -> Double {
            let doubling: Double = Double(1 << min(max(attempt, 0), 20))
            let exponential: Double = min(backoffBaseSeconds * doubling, backoffStepCapSeconds)
            return min(backoffCapSeconds, max(retryAfter ?? 0, exponential))
        }
    }

    private struct Waiter {
        let id: UInt64
        let priority: Priority
        let continuation: CheckedContinuation<Bool, Never>
    }

    public nonisolated let userAgent: String
    private let transport: any HTTPTransport
    private let clock: any QueueClock
    private let policy: Policy

    /// Hosts with a request in flight (or handed over to the next waiter).
    private var activeHosts: Set<String> = []
    /// Requests waiting for their host, visible first.
    private var waiters: [String: [Waiter]] = [:]
    /// Start time of the last request, by host.
    private var lastStart: [String: Double] = [:]
    /// Until when a host asked to be left alone, for a wait no request sat out: nothing is sent to it before, whoever
    /// asks (an open page tries again every few seconds).
    private var heldUntil: [String: Double] = [:]
    /// A server that asks for more than this is not believed.
    static let longestHoldSeconds: Double = 6 * 3600
    /// A wait this short is sat out by the next request.
    static let shortHoldSeconds: Double = 10
    /// The rest of a host that refused or broke without a `Retry-After`.
    static let refusalHoldSeconds: Double = 5
    private var nextWaiterID: UInt64 = 0
    /// True when the latest request failed because the device is offline (not a timeout, not a busy provider); any
    /// answer from a server resets it. The recognition status line tells "offline" from "service busy" with it.
    public private(set) var lastFailureWasOffline: Bool = false
    /// Counts by host since launch, for the Diagnostics log (counts only, no URLs).
    public private(set) var stats: [String: HostStats] = [:]

    /// What one host answered since launch.
    public struct HostStats: Sendable, Equatable {
        /// Requests sent (retries included).
        public var sent: Int = 0
        /// 429 or 503 answers, the refusals (403) and the faults (500, 502, 504).
        public var shed: Int = 0
        /// Timeouts.
        public var timeouts: Int = 0
        /// Offline failures.
        public var offline: Int = 0
        /// Requests that ended busy after their retries (the caller defers), the refusals and the faults.
        public var gaveUp: Int = 0

        public init() {}
    }

    /// "musicbrainz.org sent 120 shed 40 timeout 0 offline 0 busy 3; ..." by host name, empty when nothing was sent.
    public func statsLine() -> String {
        return stats.keys.sorted().compactMap { (host: String) -> String? in
            guard let each: HostStats = stats[host] else { return nil }
            return "\(host) sent \(each.sent) shed \(each.shed) timeout \(each.timeouts) offline \(each.offline)"
                + " busy \(each.gaveUp)"
        }.joined(separator: "; ")
    }

    /// `version` is the app's marketing version (CFBundleShortVersionString).
    public init(
        version: String,
        transport: any HTTPTransport = URLSessionTransport(),
        clock: any QueueClock = ContinuousQueueClock(),
        policy: Policy = .standard
    ) {
        self.userAgent = ProviderQueue.userAgent(version: version)
        self.transport = transport
        self.clock = clock
        self.policy = policy
    }

    /// The identifying User-Agent of `docs/DATA_SOURCES.md`: a URL, never an email.
    public static func userAgent(version: String) -> String {
        return "Sonance/\(version) ( https://github.com/Sirio02/sonance-ios )"
    }

    /// Sends `request` when its host is free and spaced, retrying 429/503. Cancellation-aware.
    public func perform(_ request: HTTPRequest, priority: Priority) async -> QueueResult {
        let host: String = ProviderQueue.hostKey(of: request.url)
        var outgoing: HTTPRequest = request
        for name in outgoing.headers.keys where name.lowercased() == "user-agent" {
            outgoing.headers[name] = nil
        }
        outgoing.headers["User-Agent"] = userAgent
        let acquired: Bool = await acquire(host: host, priority: priority)
        guard acquired else {
            return .busy(retryAfterSeconds: nil)
        }
        let result: QueueResult = await sendHoldingHost(outgoing, host: host)
        release(host: host)
        return result
    }

    /// Requests waiting for `host` (tests).
    func waitingCount(host: String) -> Int {
        return waiters[host]?.count ?? 0
    }

    // MARK: - Sending

    private func sendHoldingHost(_ request: HTTPRequest, host: String) async -> QueueResult {
        var attempt: Int = 0
        var waited: Double = 0
        var totalWaited: Double = 0
        if let until: Double = heldUntil[host] {
            let left: Double = until - (await clock.now())
            if left > ProviderQueue.shortHoldSeconds { return .busy(retryAfterSeconds: left) }
            if left > 0 {
                // MusicBrainz sheds load with 1 s: the requests in line wait it out instead of failing one after the other.
                do {
                    try await clock.sleep(seconds: left)
                } catch {
                    return .busy(retryAfterSeconds: nil)
                }
            }
            heldUntil[host] = nil
        }
        while true {
            if let last: Double = lastStart[host] {
                let now: Double = await clock.now()
                let wait: Double = last + policy.spacing(forHost: host) - now
                if wait > 0 {
                    do {
                        try await clock.sleep(seconds: wait)
                    } catch {
                        return .busy(retryAfterSeconds: nil)
                    }
                }
            }
            if Task.isCancelled {
                return .busy(retryAfterSeconds: nil)
            }
            lastStart[host] = await clock.now()
            stats[host, default: HostStats()].sent += 1

            let response: HTTPResponse
            do {
                response = try await transport.send(request)
                lastFailureWasOffline = false
            } catch {
                if Task.isCancelled || error is CancellationError {
                    return .busy(retryAfterSeconds: nil)
                }
                if let transportError: HTTPError = error as? HTTPError,
                   transportError != .other {
                    let isOffline: Bool = transportError == .offline || transportError == .lost
                    lastFailureWasOffline = isOffline
                    if isOffline {
                        stats[host, default: HostStats()].offline += 1
                    } else {
                        stats[host, default: HostStats()].timeouts += 1
                    }
                    stats[host, default: HostStats()].gaveUp += 1
                    return .busy(retryAfterSeconds: nil)
                }
                return .failed
            }

            switch response.status {
            case 200..<300, 404:
                return .response(response)
            case 429, 503:
                stats[host, default: HostStats()].shed += 1
                let retryAfter: Double? = ProviderQueue.retryAfterSeconds(response.headers["retry-after"])
                if attempt >= policy.maxRetries {
                    stats[host, default: HostStats()].gaveUp += 1
                    await hold(host, seconds: retryAfter)
                    return .busy(retryAfterSeconds: retryAfter)
                }
                if let requested: Double = retryAfter, requested > policy.backoffCapSeconds {
                    stats[host, default: HostStats()].gaveUp += 1
                    await hold(host, seconds: requested)
                    return .busy(retryAfterSeconds: requested)
                }
                let delay: Double = policy.backoff(attempt: attempt, retryAfter: retryAfter)
                // The budget limits the waits the queue chooses; a longer wait the server asked for is honoured, but
                // all the waits of one request stay within the cap, so one request never holds its host for minutes.
                let own: Double = policy.backoff(attempt: attempt, retryAfter: nil)
                let serverAsked: Bool = (retryAfter ?? 0) > own
                if (!serverAsked && waited + delay > policy.retryBudgetSeconds)
                    || totalWaited + delay > policy.backoffCapSeconds {
                    stats[host, default: HostStats()].gaveUp += 1
                    await hold(host, seconds: retryAfter)
                    return .busy(retryAfterSeconds: retryAfter)
                }
                do {
                    try await clock.sleep(seconds: delay)
                } catch {
                    return .busy(retryAfterSeconds: nil)
                }
                if !serverAsked { waited += delay }
                totalWaited += delay
                attempt += 1
            case 403, 500, 502, 504:
                stats[host, default: HostStats()].shed += 1
                stats[host, default: HostStats()].gaveUp += 1
                let asked: Double? = ProviderQueue.retryAfterSeconds(response.headers["retry-after"])
                await hold(host, seconds: asked ?? ProviderQueue.refusalHoldSeconds)
                return response.status == 403 ? .failed : .busy(retryAfterSeconds: asked)
            default:
                return .failed
            }
        }
    }

    private func hold(_ host: String, seconds: Double?) async {
        guard let seconds: Double = seconds else { return }
        heldUntil[host] = await clock.now() + min(seconds, ProviderQueue.longestHoldSeconds)
    }

    /// `Retry-After` in seconds (the delta form; the HTTP-date form is ignored).
    static func retryAfterSeconds(_ header: String?) -> Double? {
        guard let text: String = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
            return nil
        }
        guard let seconds: Double = Double(text), seconds.isFinite, seconds >= 0 else {
            return nil
        }
        return seconds
    }

    static func hostKey(of url: URL) -> String {
        return (url.host ?? "").lowercased()
    }

    // MARK: - Host slots

    /// Takes the host slot, waiting behind earlier requests (visible ones first). False when cancelled.
    private func acquire(host: String, priority: Priority) async -> Bool {
        if Task.isCancelled {
            return false
        }
        if !activeHosts.contains(host) {
            activeHosts.insert(host)
            return true
        }
        nextWaiterID &+= 1
        let id: UInt64 = nextWaiterID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                enqueue(Waiter(id: id, priority: priority, continuation: continuation), host: host)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id, host: host) }
        }
    }

    private func enqueue(_ waiter: Waiter, host: String) {
        if Task.isCancelled {
            waiter.continuation.resume(returning: false)
            return
        }
        if !activeHosts.contains(host) {
            activeHosts.insert(host)
            waiter.continuation.resume(returning: true)
            return
        }
        var queue: [Waiter] = waiters[host] ?? []
        if waiter.priority == .visible,
           let firstBackground: Int = queue.firstIndex(where: { (other: Waiter) -> Bool in other.priority == .background }) {
            queue.insert(waiter, at: firstBackground)
        } else {
            queue.append(waiter)
        }
        waiters[host] = queue
    }

    private func cancelWaiter(id: UInt64, host: String) {
        guard var queue: [Waiter] = waiters[host],
              let index: Int = queue.firstIndex(where: { (other: Waiter) -> Bool in other.id == id }) else {
            return
        }
        let waiter: Waiter = queue.remove(at: index)
        waiters[host] = queue.isEmpty ? nil : queue
        waiter.continuation.resume(returning: false)
    }

    /// Hands the slot to the next waiter, or frees the host.
    private func release(host: String) {
        if var queue: [Waiter] = waiters[host], !queue.isEmpty {
            let next: Waiter = queue.removeFirst()
            waiters[host] = queue.isEmpty ? nil : queue
            next.continuation.resume(returning: true)
        } else {
            waiters[host] = nil
            activeHosts.remove(host)
        }
    }
}
