import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// One canned answer of `FakeTransport`.
enum FakeReply: Sendable {
    case status(Int, headers: [String: String], body: String)
    case failure(HTTPError)

    static func json(_ body: String) -> FakeReply {
        return .status(200, headers: ["Content-Type": "application/json"], body: body)
    }

    static func code(_ status: Int, retryAfter: String? = nil) -> FakeReply {
        var headers: [String: String] = [:]
        if let retryAfter: String = retryAfter {
            headers["Retry-After"] = retryAfter
        }
        return .status(status, headers: headers, body: "")
    }
}

/// A transport with canned answers keyed by URL substring (first matching stub wins; its replies are consumed in
/// order and the last one repeats). Records every request. A gate can hold requests whose URL contains a substring
/// until the test opens it. Unknown URLs answer 404. Never touches the network.
actor FakeTransport: HTTPTransport {
    private struct Stub {
        let substring: String
        var replies: [FakeReply]
    }

    private var stubs: [Stub] = []
    private(set) var requests: [HTTPRequest] = []
    private var gateSubstring: String? = nil
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []

    func stub(_ substring: String, _ replies: [FakeReply]) {
        stubs.append(Stub(substring: substring, replies: replies))
    }

    func closeGate(for substring: String) {
        gateSubstring = substring
    }

    func openGate() {
        gateSubstring = nil
        let waiting: [CheckedContinuation<Void, Never>] = gateWaiters
        gateWaiters = []
        for continuation in waiting {
            continuation.resume()
        }
    }

    func requestCount() -> Int {
        return requests.count
    }

    func urls() -> [String] {
        return requests.map { (request: HTTPRequest) -> String in request.url.absoluteString }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        let url: String = request.url.absoluteString
        if let gate: String = gateSubstring, url.contains(gate) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gateWaiters.append(continuation)
            }
        }
        guard let index: Int = stubs.firstIndex(where: { (stub: Stub) -> Bool in url.contains(stub.substring) }) else {
            return HTTPResponse(status: 404)
        }
        var stub: Stub = stubs[index]
        guard let first: FakeReply = stub.replies.first else {
            return HTTPResponse(status: 404)
        }
        if stub.replies.count > 1 {
            stub.replies.removeFirst()
            stubs[index] = stub
        }
        switch first {
        case .status(let status, let headers, let body):
            return HTTPResponse(status: status, headers: headers, body: Data(body.utf8))
        case .failure(let error):
            throw error
        }
    }
}

/// Virtual time: `sleep` records the wait and advances the clock at once.
actor TestClock: QueueClock {
    private(set) var time: Double = 0
    private(set) var sleeps: [Double] = []

    func now() -> Double {
        return time
    }

    func sleep(seconds: Double) async throws {
        try Task.checkCancellation()
        guard seconds > 0 else {
            return
        }
        sleeps.append(seconds)
        time += seconds
    }
}

enum TestSupport {
    /// No spacing, no retries: the queue sends at once (provider and engine tests).
    static let unspaced: ProviderQueue.Policy = ProviderQueue.Policy(
        spacingSeconds: [:],
        fallbackSpacingSeconds: 0,
        maxRetries: 0,
        backoffBaseSeconds: 0,
        backoffCapSeconds: 60
    )

    static func url(_ text: String) -> URL {
        guard let url: URL = URL(string: text) else {
            preconditionFailure("bad test URL")
        }
        return url
    }

    /// The decoded value of one query item of a recorded URL.
    static func queryValue(_ name: String, in urlText: String) -> String? {
        guard let components: URLComponents = URLComponents(string: urlText) else {
            return nil
        }
        return components.queryItems?.first(where: { (item: URLQueryItem) -> Bool in item.name == name })?.value
    }

    /// Polls `condition` for up to ~2 s of real time (actor hand-offs in the ordering tests).
    static func waitUntil(_ condition: @Sendable () async -> Bool) async {
        for _ in 0..<2000 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    static func parsedName(
        tokens: [String],
        isLive: Bool = false,
        splitPairs: [NameSplit] = [],
        cleaned: String = ""
    ) -> ParsedName {
        let provisional: NameSplit = splitPairs.first ?? NameSplit(artist: "", title: cleaned)
        return ParsedName(
            cleaned: cleaned,
            tokens: tokens,
            isLive: isLive,
            versions: tokens.filter { (token: String) -> Bool in RecognitionConfig.defaultVersionTokens.contains(token) },
            splitPairs: splitPairs,
            provisional: provisional
        )
    }
}
