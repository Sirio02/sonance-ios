import Foundation
import SonanceCore
import XCTest
@testable import SonanceServices

/// The mailbox client on canned answers: no network, an invented token, invented chats and files.
final class MailboxClientTests: XCTestCase {
    private static let token: String = "123456:TEST-token_for-the-tests"
    private static let base: String = "https://api.telegram.org/bot" + token + "/"

    private var folder: URL = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonance-mailbox-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeClient(_ transport: FakeTransport, clock: TestClock = TestClock()) throws -> MailboxClient {
        let credentials: MailboxCredentials = try XCTUnwrap(MailboxCredentials(token: Self.token, chat: "42"))
        return MailboxClient(credentials: credentials, transport: transport, clock: clock)
    }

    private func answering(_ method: String, _ replies: [FakeReply]) async -> FakeTransport {
        let transport: FakeTransport = FakeTransport()
        await transport.stub(method, replies)
        return transport
    }

    private func bodyText(_ request: HTTPRequest?) -> String {
        return String(decoding: request?.body ?? Data(), as: UTF8.self)
    }

    private func failure<Value>(_ result: Result<Value, MailboxError>) -> MailboxError? {
        if case .failure(let error) = result { return error }
        return nil
    }

    private static let file: MailboxFile = MailboxFile(bytes: 4, fileID: "AbC-1_x", name: "Marea/Alta - Porto.m4a")

    // MARK: - The calls

    func testTheTokenIsCheckedWithGetMe() async throws {
        let transport: FakeTransport = await answering(
            "getMe", [.json(#"{"ok":true,"result":{"id":7,"is_bot":true,"first_name":"Postino","altro":[1]}}"#)])
        let failed: MailboxError? = try await makeClient(transport).checkToken()
        XCTAssertNil(failed)
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.url.absoluteString, Self.base + "getMe")
        XCTAssertEqual(sent.first?.headers["Content-Type"], "application/json")
        XCTAssertEqual(bodyText(sent.first), "{}")
    }

    func testOnlyAPrivateChatIsAccepted() async throws {
        let transport: FakeTransport = await answering(
            "getChat", [.json(#"{"ok":true,"result":{"id":42,"type":"private","first_name":"Nome","altro":{}}}"#)])
        let failed: MailboxError? = try await makeClient(transport).checkChat()
        XCTAssertNil(failed)
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(sent.first?.url.absoluteString, Self.base + "getChat")
        XCTAssertEqual(bodyText(sent.first), #"{"chat_id":42}"#)

        let cases: [(FakeReply, MailboxError)] = [
            (.json(#"{"ok":true,"result":{"id":42,"type":"group"}}"#), .wrongChat),
            (.json(#"{"ok":true,"result":{"id":42,"type":"channel"}}"#), .wrongChat),
            (.json(#"{"ok":true,"result":{"id":42}}"#), .badAnswer),
            (refusal(400, "Bad Request: chat not found"), .wrongChat),
            (refusal(401, "Unauthorized"), .wrongToken),
            (.failure(.offline), .network),
        ]
        for (reply, expected) in cases {
            let client: MailboxClient = try makeClient(await answering("getChat", [reply]))
            let found: MailboxError? = await client.checkChat()
            XCTAssertEqual(found, expected)
        }
    }

    func testTheRequestsBoxIsReadInItsOrderAndStrangersAreIgnored() async throws {
        let transport: FakeTransport = await answering("getMyCommands", [.json(
            #"{"ok":true,"result":[{"command":"rzzz999","description":"1 https://example.org/b"},"#
                + #"{"command":"start","description":"Inizio"},{"command":"rabc123","description":"1 https://example.org/a"}]}"#)])
        let read: [MailboxRequest] = try await makeClient(transport).requests().get()
        XCTAssertEqual(read, [
            MailboxRequest(id: "zzz999", address: "https://example.org/b"),
            MailboxRequest(id: "abc123", address: "https://example.org/a"),
        ])
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(bodyText(sent.first), #"{"language_code":"aa","scope":{"chat_id":42,"type":"chat"}}"#)
    }

    func testTheResultsBoxIsTheOtherLanguage() async throws {
        let transport: FakeTransport = await answering("getMyCommands", [.json(
            #"{"ok":true,"result":[{"command":"rabc123","description":"w 2"},{"command":"rabc124","description":"e live"}]}"#)])
        let read: [MailboxResult] = try await makeClient(transport).results().get()
        XCTAssertEqual(read, [
            MailboxResult(id: "abc123", answer: .working(step: 2)), MailboxResult(id: "abc124", answer: .failed(.live)),
        ])
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(bodyText(sent.first), #"{"language_code":"ab","scope":{"chat_id":42,"type":"chat"}}"#)
    }

    func testTheWholeListIsWrittenAndAnEmptyOneIsDeleted() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("setMyCommands", [.json(#"{"ok":true,"result":true}"#)])
        await transport.stub("deleteMyCommands", [.json(#"{"ok":true,"result":true}"#)])
        let client: MailboxClient = try makeClient(transport)
        let first: MailboxError? = await client.write([MailboxRequest(id: "abc123", address: "https://example.org/a")])
        let second: MailboxError? = await client.write([])
        XCTAssertNil(first)
        XCTAssertNil(second)
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(sent.map { (request: HTTPRequest) -> String in request.url.lastPathComponent }, ["setMyCommands", "deleteMyCommands"])
        XCTAssertEqual(
            bodyText(sent.first),
            #"{"commands":[{"command":"rabc123","description":"1 https://example.org/a"}],"language_code":"aa","#
                + #""scope":{"chat_id":42,"type":"chat"}}"#)
        XCTAssertEqual(bodyText(sent.last), #"{"language_code":"aa","scope":{"chat_id":42,"type":"chat"}}"#)
    }

    func testAListTheBoxCannotHoldIsNeverSent() async throws {
        let transport: FakeTransport = FakeTransport()
        let client: MailboxClient = try makeClient(transport)
        let nine: [MailboxRequest] = (0..<9).map { (index: Int) -> MailboxRequest in
            MailboxRequest(id: "abcde\(index)", address: "https://example.org/a")
        }
        let tooMany: MailboxError? = await client.write(nine)
        XCTAssertEqual(tooMany, .refused)
        let badID: MailboxError? = await client.write([MailboxRequest(id: "NO", address: "https://example.org/a")])
        XCTAssertEqual(badID, .refused)
        let count: Int = await transport.requestCount()
        XCTAssertEqual(count, 0)
    }

    // MARK: - Files

    func testAFileLandsInItsFolderUnderASafeName() async throws {
        let transport: FakeTransport = FakeTransport()
        await transport.stub("getFile", [.json(
            #"{"ok":true,"result":{"file_id":"AbC-1_x","file_unique_id":"u","file_size":4,"file_path":"music/file 1.m4a"}}"#)])
        await transport.stub("/file/bot", [.status(200, headers: [:], body: "demo")])
        let client: MailboxClient = try makeClient(transport)
        let failed: MailboxError? = await client.fetch(Self.file, into: folder)
        XCTAssertNil(failed)
        let place: URL = folder.appendingPathComponent("Marea-Alta - Porto.m4a", isDirectory: false)
        XCTAssertEqual(try Data(contentsOf: place), Data("demo".utf8))
        let sent: [HTTPRequest] = await transport.requests
        XCTAssertEqual(bodyText(sent.first), #"{"file_id":"AbC-1_x"}"#)
        XCTAssertEqual(sent.last?.url.absoluteString, "https://api.telegram.org/file/bot" + Self.token + "/music/file%201.m4a")
        XCTAssertNil(sent.last?.body, "a file is a GET")
    }

    func testAFileThatCannotBeFetchedSaysWhy() async throws {
        func outcome(_ answer: String, file: FakeReply = .status(200, headers: [:], body: "demo")) async throws -> MailboxError? {
            let transport: FakeTransport = FakeTransport()
            await transport.stub("getFile", [.json(answer)])
            await transport.stub("/file/bot", [file])
            let client: MailboxClient = try makeClient(transport)
            let target: URL = folder
            return await client.fetch(Self.file, into: target)
        }
        let big: MailboxError? = try await outcome(#"{"ok":false,"error_code":400,"description":"Bad Request: file is too big"}"#)
        XCTAssertEqual(big, .tooLarge)
        let bigger: MailboxError? = try await outcome(#"{"ok":true,"result":{"file_size":20000001,"file_path":"a.m4a"}}"#)
        XCTAssertEqual(bigger, .tooLarge)
        let unknown: MailboxError? = try await outcome(#"{"ok":false,"error_code":400,"description":"Bad Request: wrong file_id"}"#)
        XCTAssertEqual(unknown, .fileGone)
        let noPath: MailboxError? = try await outcome(#"{"ok":true,"result":{"file_size":4}}"#)
        XCTAssertEqual(noPath, .fileGone)
        let elsewhere: MailboxError? = try await outcome(#"{"ok":true,"result":{"file_size":4,"file_path":"../../a.m4a"}}"#)
        XCTAssertEqual(elsewhere, .fileGone)
        let short: MailboxError? = try await outcome(#"{"ok":true,"result":{"file_size":5,"file_path":"a.m4a"}}"#)
        XCTAssertEqual(short, .badAnswer)
        let good: String = #"{"ok":true,"result":{"file_path":"a.m4a"}}"#
        let announced: MailboxError? = try await outcome(
            good, file: .status(200, headers: ["Content-Length": "20000001"], body: "demo"))
        XCTAssertEqual(announced, .tooLarge)
        let received: MailboxError? = try await outcome(
            good, file: .status(200, headers: [:], body: String(repeating: "x", count: 20_000_001)))
        XCTAssertEqual(received, .tooLarge)
        let empty: MailboxError? = try await outcome(good, file: .status(200, headers: [:], body: ""))
        XCTAssertEqual(empty, .badAnswer)
        let gone: MailboxError? = try await outcome(
            good, file: .status(404, headers: [:], body: #"{"ok":false,"error_code":404,"description":"Not Found"}"#))
        XCTAssertEqual(gone, .fileGone)
        let offline: MailboxError? = try await outcome(good, file: .failure(.offline))
        XCTAssertEqual(offline, .network)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "nothing is written on a failure")
    }

    func testAFolderThatCannotBeMadeIsAStorageFailure() async throws {
        try Data("x".utf8).write(to: folder)  // a file where the folder should be
        let transport: FakeTransport = FakeTransport()
        await transport.stub("getFile", [.json(#"{"ok":true,"result":{"file_size":4,"file_path":"a.m4a"}}"#)])
        await transport.stub("/file/bot", [.status(200, headers: [:], body: "demo")])
        let client: MailboxClient = try makeClient(transport)
        let target: URL = folder.appendingPathComponent("abc123", isDirectory: true)
        let found: MailboxError? = await client.fetch(Self.file, into: target)
        XCTAssertEqual(found, .storage)
    }

    // MARK: - Failures

    private func outcome(of reply: FakeReply) async throws -> MailboxError? {
        let client: MailboxClient = try makeClient(await answering("getMyCommands", [reply]))
        return failure(await client.results())
    }

    private func refusal(_ code: Int, _ words: String) -> FakeReply {
        return .status(code, headers: [:], body: #"{"ok":false,"error_code":\#(code),"description":"\#(words)"}"#)
    }

    func testEveryRefusalHasItsKind() async throws {
        let cases: [(FakeReply, MailboxError)] = [
            (refusal(401, "Unauthorized"), .wrongToken),
            (refusal(404, "Not Found"), .wrongToken),
            (refusal(400, "Bad Request: chat not found"), .wrongChat),
            (refusal(403, "Forbidden: bot was blocked by the user"), .wrongChat),
            (refusal(400, "Bad Request: something else"), .refused),
            (refusal(502, "Bad Gateway"), .busy(seconds: nil)),
            (.code(503), .busy(seconds: nil)),
            (.code(404), .badAnswer),
            (.status(200, headers: [:], body: "<html>Benvenuto</html>"), .badAnswer),
            (.status(200, headers: [:], body: ""), .badAnswer),
            (.json(#"{"ok":true,"result":"boh"}"#), .badAnswer),
            (.failure(.offline), .network),
            (.failure(.timeout), .network),
            (.failure(.other), .network),
        ]
        for (reply, expected) in cases {
            let found: MailboxError? = try await outcome(of: reply)
            XCTAssertEqual(found, expected)
        }
    }

    func testNoErrorCarriesTheToken() async throws {
        let replies: [FakeReply] = [
            refusal(400, "Bad Request: \(Self.token)"), refusal(401, Self.token), .failure(.other),
            .status(200, headers: [:], body: Self.token),
        ]
        for reply: FakeReply in replies {
            let found: MailboxError? = try await outcome(of: reply)
            let error: MailboxError = try XCTUnwrap(found)
            XCTAssertFalse("\(error) \(String(reflecting: error)) \(error.localizedDescription)".contains("TEST"))
        }
    }

    // MARK: - Waiting

    private func tooMany(_ seconds: Int) -> FakeReply {
        return .status(
            429, headers: [:],
            body: #"{"ok":false,"error_code":429,"description":"Too Many Requests","parameters":{"retry_after":\#(seconds)}}"#)
    }

    func testAShortWaitIsWaitedOutOnce() async throws {
        let clock: TestClock = TestClock()
        let transport: FakeTransport = await answering("getMyCommands", [tooMany(3), .json(#"{"ok":true,"result":[]}"#)])
        let read: [MailboxResult] = try await makeClient(transport, clock: clock).results().get()
        XCTAssertEqual(read, [])
        let sleeps: [Double] = await clock.sleeps
        XCTAssertEqual(sleeps, [3])
        let count: Int = await transport.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testALongWaitAnswersBusyAndNothingIsAskedMeanwhile() async throws {
        let clock: TestClock = TestClock()
        let transport: FakeTransport = await answering("getMyCommands", [tooMany(30), .json(#"{"ok":true,"result":[]}"#)])
        let client: MailboxClient = try makeClient(transport, clock: clock)
        let first: MailboxError? = failure(await client.results())
        XCTAssertEqual(first, .busy(seconds: 30))
        try await clock.sleep(seconds: 10)
        let second: MailboxError? = failure(await client.requests())
        XCTAssertEqual(second, .busy(seconds: 20))
        var count: Int = await transport.requestCount()
        XCTAssertEqual(count, 1)
        try await clock.sleep(seconds: 20)
        let read: [MailboxResult] = try await client.results().get()
        XCTAssertEqual(read, [])
        count = await transport.requestCount()
        XCTAssertEqual(count, 2)
    }
}
