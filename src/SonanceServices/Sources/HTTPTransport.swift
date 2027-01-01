import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The one door to the network (ADR 0031 #4). Providers never talk to URLSession: they build an `HTTPRequest` and hand
// it to `ProviderQueue`, which spaces, retries and sends it through an `HTTPTransport`. Tests inject a fake transport
// with synthetic responses; CI never calls a real web service.

/// A GET request, or a POST when it has a body (the mailbox only). The queue adds the User-Agent; providers add only what
/// the source needs (Accept).
public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// A response with its header names lowercased (`retry-after`, `content-type`).
public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        var lowered: [String: String] = [:]
        for (name, value) in headers {
            lowered[name.lowercased()] = value
        }
        self.headers = lowered
        self.body = body
    }
}

/// Transport failures. `offline`, `lost` and `timeout` make the queue answer busy (never "not found").
public enum HTTPError: Error, Sendable, Equatable {
    /// The request did not leave.
    case offline
    /// The connection broke off: the request may have arrived.
    case lost
    case timeout
    case other
}

/// Sends one request and returns the response, whatever its status. Throws `HTTPError` or `CancellationError`.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// Production transport: an ephemeral URLSession (no cookies, no URL cache, no credentials on disk), 20 s timeout.
/// Redirects are followed by URLSession (Cover Art Archive answers with a redirect to the image host).
public struct URLSessionTransport: HTTPTransport {
    private let box: SessionBox

    public init(timeoutSeconds: Double = 20) {
        let configuration: URLSessionConfiguration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds * 3
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.box = SessionBox(session: URLSession(configuration: configuration))
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest: URLRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.body == nil ? "GET" : "POST"
        urlRequest.httpBody = request.body
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let result: (Data, URLResponse)
        do {
            result = try await box.session.data(for: urlRequest)
        } catch let error as URLError {
            throw URLSessionTransport.map(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw HTTPError.other
        }
        guard let http: HTTPURLResponse = result.1 as? HTTPURLResponse else {
            throw HTTPError.other
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let name: String = key as? String, let text: String = value as? String {
                headers[name.lowercased()] = text
            }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: result.0)
    }

    /// Connectivity problems are `offline` (the queue answers busy); a cancelled task stays a cancellation.
    static func map(_ error: URLError) -> Error {
        switch error.code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed:
            return HTTPError.offline
        case .networkConnectionLost:
            return HTTPError.lost
        case .timedOut:
            return HTTPError.timeout
        case .cancelled:
            return CancellationError()
        default:
            return HTTPError.other
        }
    }
}

/// Holds the session. `@unchecked Sendable`: URLSession is documented thread-safe, but swift-corelibs-foundation
/// releases differ on whether they mark it `Sendable`; the box keeps the conformance explicit on every platform. The
/// only stored property is immutable.
private final class SessionBox: @unchecked Sendable {
    let session: URLSession

    init(session: URLSession) {
        self.session = session
    }
}
