import Foundation
import SonanceCore

/// Why a call to the mailbox failed. No case carries a text of the server or an address: the token is part of every
/// address of the Bot API, so nothing that comes from there may reach a log.
public enum MailboxError: Error, Sendable, Equatable {
    /// No network, or no answer in time.
    case network
    /// The server asks to wait (`seconds`, when it says how long) or has a problem of its own.
    case busy(seconds: Double?)
    case wrongToken
    case wrongChat
    /// Over what the server gives a bot.
    case tooLarge
    /// The file is no longer there.
    case fileGone
    /// The server said no for another reason.
    case refused
    /// Not an answer of the Bot API (the login page of a public network, a file cut short).
    case badAnswer
    /// The file could not be written.
    case storage
    /// The task that asked was cancelled.
    case cancelled
}

/// The two boxes and the files, as the app's model sees them. A protocol so that the demo and the tests answer without a
/// network. Failures are values, not thrown errors: a type of this package that crosses the test bundle of the app cannot be
/// cast there (it links its own copy).
public protocol MailboxService: Sendable {
    /// nil when the token is one of a bot.
    func checkToken() async -> MailboxError?
    /// nil when the chat is the private one of a person with this bot; `wrongChat` for any other.
    func checkChat() async -> MailboxError?
    /// The app's own box, in the order of adding.
    func requests() async -> Result<[MailboxRequest], MailboxError>
    /// The bot's box.
    func results() async -> Result<[MailboxResult], MailboxError>
    /// Replaces the whole requests box; nil when it did.
    func write(_ requests: [MailboxRequest]) async -> MailboxError?
    /// Brings a file into `folder` (made when missing) under its safe name; nil when it is there.
    func fetch(_ file: MailboxFile, into folder: URL) async -> MailboxError?
}

/// The mailbox over the Telegram Bot API (slice 10.6): `getMe`, `getChat`, `getMyCommands`, `setMyCommands`,
/// `deleteMyCommands`, `getFile`, always a POST with a JSON body, and the address of a file. A `retry_after` is honoured for every later call:
/// a short one is waited out, a long one answers busy without asking.
public actor MailboxClient: MailboxService {
    private static let host: String = "https://api.telegram.org"
    private static let requestsBox: String = "aa"
    private static let resultsBox: String = "ab"
    /// A longer wait is the caller's business.
    static let longestWait: Double = 5

    private let credentials: MailboxCredentials
    private let transport: any HTTPTransport
    private let fileTransport: any HTTPTransport
    private let clock: any QueueClock
    private let userAgent: String?
    /// On `clock`: no call before this moment.
    private var notBefore: Double = 0

    /// - Parameter fileTransport: for the files, which need more time than a call; nil: the same as `transport`.
    public init(
        credentials: MailboxCredentials, transport: any HTTPTransport, fileTransport: (any HTTPTransport)? = nil,
        clock: any QueueClock = ContinuousQueueClock(), userAgent: String? = nil
    ) {
        self.credentials = credentials
        self.transport = transport
        self.fileTransport = fileTransport ?? transport
        self.clock = clock
        self.userAgent = userAgent
    }

    // MARK: - Calls

    public func checkToken() async -> MailboxError? {
        do {
            let _: BotUser = try await call("getMe", Data("{}".utf8))
            return nil
        } catch {
            return MailboxClient.known(error)
        }
    }

    public func checkChat() async -> MailboxError? {
        do {
            let chat: BotChat = try await call("getChat", try MailboxClient.encoded(ChatQuery(chatID: credentials.chat)))
            return chat.type == "private" ? nil : .wrongChat
        } catch {
            return MailboxClient.known(error)
        }
    }

    public func requests() async -> Result<[MailboxRequest], MailboxError> {
        do {
            let read: [MailboxEntry] = try await entries(MailboxClient.requestsBox)
            return .success(read.compactMap { (entry: MailboxEntry) -> MailboxRequest? in MailboxRequest(entry: entry) })
        } catch {
            return .failure(MailboxClient.known(error))
        }
    }

    public func results() async -> Result<[MailboxResult], MailboxError> {
        do {
            let read: [MailboxEntry] = try await entries(MailboxClient.resultsBox)
            return .success(read.compactMap { (entry: MailboxEntry) -> MailboxResult? in MailboxResult(entry: entry) })
        } catch {
            return .failure(MailboxClient.known(error))
        }
    }

    public func write(_ requests: [MailboxRequest]) async -> MailboxError? {
        do {
            try await replaceBox(with: requests)
            return nil
        } catch {
            return MailboxClient.known(error)
        }
    }

    public func fetch(_ file: MailboxFile, into folder: URL) async -> MailboxError? {
        do {
            try await bring(file, into: folder)
            return nil
        } catch {
            return MailboxClient.known(error)
        }
    }

    // MARK: - Internals

    private static func known(_ error: any Error) -> MailboxError {
        if let known: MailboxError = error as? MailboxError { return known }
        return error is CancellationError ? .cancelled : .network
    }

    private func replaceBox(with requests: [MailboxRequest]) async throws {
        let allValid: Bool = requests.allSatisfy { (request: MailboxRequest) -> Bool in MailboxID.isValid(request.id) }
        guard allValid, MailboxRules.fits(requests) else { throw MailboxError.refused }
        if requests.isEmpty {
            let _: Bool = try await call("deleteMyCommands", try box(MailboxClient.requestsBox))
            return
        }
        let commands: [BotCommand] = requests.map { (request: MailboxRequest) -> BotCommand in
            let entry: MailboxEntry = request.entry
            return BotCommand(command: entry.command, description: entry.text)
        }
        let _: Bool = try await call("setMyCommands", try box(MailboxClient.requestsBox, commands: commands))
    }

    private func bring(_ file: MailboxFile, into folder: URL) async throws {
        let found: BotFile = try await call("getFile", try MailboxClient.encoded(FileQuery(fileID: file.fileID)))
        if let size: Int64 = found.size, size > MailboxRules.maximumFileBytes { throw MailboxError.tooLarge }
        guard let address: URL = fileAddress(found.path) else { throw MailboxError.fileGone }
        try await waitForTurn()
        let response: HTTPResponse = try await send(address, body: nil, through: fileTransport)
        guard response.status == 200 else {
            throw await noted(MailboxClient.failure(of: response, isFile: true))
        }
        // `getFile` may not say the size. A body over the limit is not written, whatever its header said.
        let announced: Int64 = response.headers["content-length"].flatMap { (text: String) -> Int64? in Int64(text) } ?? 0
        if max(announced, Int64(response.body.count)) > MailboxRules.maximumFileBytes { throw MailboxError.tooLarge }
        if response.body.isEmpty { throw MailboxError.badAnswer }
        if let size: Int64 = found.size, size != Int64(response.body.count) { throw MailboxError.badAnswer }
        let place: URL = folder.appendingPathComponent(MailboxFileName.safe(file.name), isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try response.body.write(to: place, options: .atomic)
        } catch {
            throw MailboxError.storage
        }
    }

    private func entries(_ language: String) async throws -> [MailboxEntry] {
        let commands: [BotCommand] = try await call("getMyCommands", try box(language))
        return commands.map { (each: BotCommand) -> MailboxEntry in
            MailboxEntry(command: each.command, text: each.description)
        }
    }

    private func box(_ language: String, commands: [BotCommand]? = nil) throws -> Data {
        let query: BoxQuery = BoxQuery(
            scope: BoxScope(type: "chat", chatID: credentials.chat), languageCode: language, commands: commands)
        return try MailboxClient.encoded(query)
    }

    private static func encoded<Body: Encodable>(_ body: Body) throws -> Data {
        let encoder: JSONEncoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data: Data = try? encoder.encode(body) else { throw MailboxError.refused }
        return data
    }

    private func call<Payload: Decodable & Sendable>(_ method: String, _ body: Data) async throws -> Payload {
        guard let address: URL = URL(string: "\(MailboxClient.host)/bot\(credentials.token)/\(method)") else {
            throw MailboxError.wrongToken
        }
        for isLast: Bool in [false, true] {
            try await waitForTurn()
            let response: HTTPResponse = try await send(address, body: body, through: transport)
            if response.status == 200,
                let answer: BotAnswer<Payload> = try? JSONDecoder().decode(BotAnswer<Payload>.self, from: response.body),
                answer.ok
            {
                return answer.result
            }
            let failure: MailboxError = await noted(MailboxClient.failure(of: response, isFile: method == "getFile"))
            guard case .busy(let seconds) = failure, let wait: Double = seconds, wait <= MailboxClient.longestWait, !isLast
            else { throw failure }
        }
        throw MailboxError.busy(seconds: nil)
    }

    /// Waits out what the server asked for, or answers busy when it is long.
    private func waitForTurn() async throws {
        let left: Double = notBefore - (await clock.now())
        guard left > 0 else { return }
        if left > MailboxClient.longestWait { throw MailboxError.busy(seconds: left) }
        try await clock.sleep(seconds: left)
    }

    /// Remembers the wait a failure asks for.
    private func noted(_ failure: MailboxError) async -> MailboxError {
        if case .busy(let seconds) = failure, let wait: Double = seconds {
            let end: Double = await clock.now() + wait
            notBefore = max(notBefore, end)
        }
        return failure
    }

    private func send(_ address: URL, body: Data?, through door: any HTTPTransport) async throws -> HTTPResponse {
        var headers: [String: String] = [:]
        if body != nil { headers["Content-Type"] = "application/json" }
        if let userAgent: String = userAgent { headers["User-Agent"] = userAgent }
        do {
            return try await door.send(HTTPRequest(url: address, headers: headers, body: body))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Whatever it was, it may name the address: only the kind goes on.
            throw MailboxError.network
        }
    }

    /// nil for a path that could lead elsewhere.
    private func fileAddress(_ path: String?) -> URL? {
        guard let path: String = path, !path.isEmpty, !path.hasPrefix("/"), !path.contains(".."), !path.contains("://"),
            let encoded: String = path.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed)
        else { return nil }
        return URL(string: "\(MailboxClient.host)/file/bot\(credentials.token)/\(encoded)")
    }

    /// The server's own words are read here and go no further.
    static func failure(of response: HTTPResponse, isFile: Bool) -> MailboxError {
        let refusal: BotRefusal? = try? JSONDecoder().decode(BotRefusal.self, from: response.body)
        let code: Int = refusal?.code ?? response.status
        if code == 429 {
            let seconds: Double = Double(refusal?.parameters?.retryAfter ?? 1)
            return .busy(seconds: min(max(seconds, 1), 3_600))
        }
        if code >= 500 { return .busy(seconds: nil) }
        // Without the Bot API's JSON the answer comes from something else on the way.
        guard let said: BotRefusal = refusal, !said.ok else { return .badAnswer }
        let words: String = (said.text ?? "").lowercased()
        switch code {
        case 401:
            return .wrongToken
        case 404:
            return isFile ? .fileGone : .wrongToken
        case 403:
            return .wrongChat
        case 400:
            if words.contains("too big") { return .tooLarge }
            if isFile { return .fileGone }
            return words.contains("chat") || words.contains("peer") ? .wrongChat : .refused
        default:
            return .refused
        }
    }
}

// MARK: - Shapes of the Bot API (from memory: `docs/API_NOTES.md`). Unknown fields are ignored.

private struct BotAnswer<Payload: Decodable>: Decodable {
    let ok: Bool
    let result: Payload
}

private struct BotRefusal: Decodable {
    struct Parameters: Decodable {
        let retryAfter: Int?

        enum CodingKeys: String, CodingKey {
            case retryAfter = "retry_after"
        }
    }

    let ok: Bool
    let code: Int?
    let text: String?
    let parameters: Parameters?

    enum CodingKeys: String, CodingKey {
        case ok
        case code = "error_code"
        case text = "description"
        case parameters
    }
}

private struct BotUser: Decodable, Sendable {
    let id: Int64
}

private struct BotChat: Decodable, Sendable {
    let type: String
}

private struct ChatQuery: Encodable {
    let chatID: Int64

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
    }
}

private struct BotCommand: Codable, Sendable {
    let command: String
    let description: String
}

private struct BotFile: Decodable, Sendable {
    let size: Int64?
    let path: String?

    enum CodingKeys: String, CodingKey {
        case size = "file_size"
        case path = "file_path"
    }
}

private struct FileQuery: Encodable {
    let fileID: String

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
    }
}

private struct BoxScope: Encodable {
    let type: String
    let chatID: Int64

    enum CodingKeys: String, CodingKey {
        case type
        case chatID = "chat_id"
    }
}

private struct BoxQuery: Encodable {
    let scope: BoxScope
    let languageCode: String
    let commands: [BotCommand]?

    enum CodingKeys: String, CodingKey {
        case scope
        case languageCode = "language_code"
        case commands
    }
}
