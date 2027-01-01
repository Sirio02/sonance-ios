import Foundation
import SonanceCore
import SonanceFixtures
import SonanceServices
import XCTest
@testable import Sonance

/// The two boxes and the files of the invented bot, moved by the test.
private actor FakeMailbox: MailboxService {
    private(set) var box: [MailboxRequest] = []
    private(set) var writes: [[MailboxRequest]] = []
    private(set) var fetches: Int = 0
    private(set) var resultReadings: Int = 0
    private(set) var writeAttempts: Int = 0
    /// What the box becomes right after the next reading.
    private var nextBox: [MailboxRequest]? = nil
    private var answers: [String: MailboxAnswer] = [:]
    private var content: Data = Data("demo".utf8)
    private var tokenFailure: MailboxError? = nil
    private var chatFailure: MailboxError? = nil
    private var boxFailure: MailboxError? = nil
    private var resultsFailure: MailboxError? = nil
    private var writeFailure: MailboxError? = nil
    /// The list arrives, the answer does not.
    private var losesAnswers: Bool = false
    private var fetchFailures: [MailboxError] = []
    private var isFetchSlow: Bool = false

    func put(box: [MailboxRequest]) { self.box = box }
    func changeAfterNextReading(to box: [MailboxRequest]) { nextBox = box }
    func say(_ id: String, _ answer: MailboxAnswer?) { answers[id] = answer }
    func put(content: Data) { self.content = content }
    func failToken(_ failure: MailboxError?) { tokenFailure = failure }
    func failChat(_ failure: MailboxError?) { chatFailure = failure }
    func failBox(_ failure: MailboxError?) { boxFailure = failure }
    func failResults(_ failure: MailboxError?) { resultsFailure = failure }
    func failWrites(_ failure: MailboxError?, losingAnswers: Bool = false) {
        writeFailure = failure
        losesAnswers = losingAnswers
    }
    func failFetches(_ failures: [MailboxError]) { fetchFailures = failures }
    func slowFetches(_ isSlow: Bool) { isFetchSlow = isSlow }

    func checkToken() async -> MailboxError? {
        return tokenFailure
    }

    func checkChat() async -> MailboxError? {
        return chatFailure
    }

    func requests() async -> Result<[MailboxRequest], MailboxError> {
        if let failure: MailboxError = boxFailure { return .failure(failure) }
        let read: [MailboxRequest] = box
        if let next: [MailboxRequest] = nextBox { box = next }
        nextBox = nil
        return .success(read)
    }

    func results() async -> Result<[MailboxResult], MailboxError> {
        resultReadings += 1
        if let failure: MailboxError = resultsFailure { return .failure(failure) }
        return .success(answers.map { (id: String, answer: MailboxAnswer) -> MailboxResult in
            MailboxResult(id: id, answer: answer)
        })
    }

    func write(_ requests: [MailboxRequest]) async -> MailboxError? {
        writeAttempts += 1
        if let failure: MailboxError = writeFailure {
            if losesAnswers { box = requests }
            return failure
        }
        box = requests
        writes.append(requests)
        return nil
    }

    func fetch(_ file: MailboxFile, into folder: URL) async -> MailboxError? {
        fetches += 1
        while isFetchSlow {
            if Task.isCancelled { return .cancelled }
            try? await Task.sleep(for: .milliseconds(2))
        }
        if !fetchFailures.isEmpty { return fetchFailures.removeFirst() }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try content.write(to: folder.appending(path: MailboxFileName.safe(file.name), directoryHint: .notDirectory))
            return nil
        } catch {
            return .storage
        }
    }
}

private actor FakeVault: MailboxVault {
    private(set) var kept: MailboxCredentials?
    private let refuses: Bool

    init(_ kept: MailboxCredentials? = nil, refuses: Bool = false) {
        self.kept = kept
        self.refuses = refuses
    }

    func read() async -> MailboxVaultAnswer {
        guard let kept: MailboxCredentials = kept else { return .empty }
        return .found(kept)
    }

    func write(_ credentials: MailboxCredentials) async -> Bool {
        if refuses { return false }
        kept = credentials
        return true
    }

    func clear() async -> Bool {
        if refuses { return false }
        kept = nil
        return true
    }
}

/// "Aggiungi da link" (slice 10.6): the model against an invented bot. Every address, name and token is invented.
@MainActor
final class MailboxModelTests: XCTestCase {
    private static let token: String = "123456:TEST-token_for-the-tests"

    private var base: URL = URL.temporaryDirectory
    private var root: URL { return base.appending(path: "library/Mailbox", directoryHint: .isDirectory) }
    private var now: Double = 1_000
    private var canImport: Bool = true
    private var imports: [String] = []
    private var importOutcome: MailboxImportOutcome = .settled(isInLibrary: true)
    /// Every model made: they must stop reading when the test ends.
    private var models: [MailboxModel] = []

    override func setUp() async throws {
        base = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        for model: MailboxModel in models { model.sceneDidEnterBackground() }
        models = []
        try? FileManager.default.removeItem(at: base)
    }

    private func makeModel(_ mailbox: FakeMailbox, vault: FakeVault, importer: Importer? = nil) -> MailboxModel {
        let model: MailboxModel = MailboxModel(environment: MailboxEnvironment(
            vault: vault,
            makeService: { (_: MailboxCredentials) -> any MailboxService in mailbox },
            root: root,
            canImport: { () -> Bool in self.canImport },
            importFile: { (id: String, name: String, root: URL) async -> MailboxImportOutcome in
                self.imports.append(name)
                if let importer: Importer = importer {
                    return await importer.importDelivered(MailboxImportSource(root: root, id: id, name: name))
                }
                return self.importOutcome
            },
            now: { () -> Double in self.now },
            sleep: { (_: Double) async -> Void in try? await Task.sleep(for: .milliseconds(2)) }))
        models.append(model)
        return model
    }

    /// A model that found its link in the Keychain and is in front.
    private func linkedModel(_ mailbox: FakeMailbox, importer: Importer? = nil) async throws -> MailboxModel {
        let credentials: MailboxCredentials = try XCTUnwrap(MailboxCredentials(token: Self.token, chat: "42"))
        let model: MailboxModel = makeModel(mailbox, vault: FakeVault(credentials), importer: importer)
        model.start()
        await until("linked") { model.isLinked }
        model.sceneDidBecomeActive()
        return model
    }

    private func until(
        _ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) async {
        for _ in 0..<2_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never: \(what)", file: file, line: line)
    }

    /// The same for what an actor knows; the clock goes on by `step` seconds at each look.
    private func untilLater(
        _ what: String, step: Double = 0, file: StaticString = #filePath, line: UInt = #line,
        _ condition: @MainActor () async -> Bool
    ) async {
        for _ in 0..<2_000 {
            if await condition() { return }
            now += step
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never: \(what)", file: file, line: line)
    }

    private func request(_ id: String) -> MailboxRequest {
        return MailboxRequest(id: id, address: "https://example.org/\(id)")
    }

    private func done(_ name: String = "Marea Alta - Porto.m4a", bytes: Int64 = 4) -> MailboxAnswer {
        return .done(MailboxFile(bytes: bytes, fileID: "abc", name: name))
    }

    private func state(_ id: String, in model: MailboxModel) -> MailboxModel.State? {
        return model.requests.first { (item: MailboxModel.Item) -> Bool in item.id == id }?.state
    }

    private func exists(_ url: URL) -> Bool {
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: - Link

    func testAWrongTokenAWrongChatAndNoNetworkAreToldApart() async {
        let mailbox: FakeMailbox = FakeMailbox()
        let vault: FakeVault = FakeVault()
        let model: MailboxModel = makeModel(mailbox, vault: vault)
        var outcome: MailboxModel.LinkOutcome = await model.link(token: "niente", chat: "42")
        XCTAssertEqual(outcome, .wrongToken)
        outcome = await model.link(token: Self.token, chat: "nome")
        XCTAssertEqual(outcome, .wrongChat)
        await mailbox.failToken(.wrongToken)
        outcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .wrongToken)
        await mailbox.failToken(.network)
        outcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .noNetwork)
        await mailbox.failToken(nil)
        await mailbox.failChat(.wrongChat)  // the box itself would answer
        outcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .wrongChat)
        await mailbox.failChat(nil)
        await mailbox.failBox(.network)
        outcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .noNetwork)
        XCTAssertFalse(model.isLinked)
        var isKept: Bool = await vault.kept != nil
        XCTAssertFalse(isKept, "nothing wrong is kept")

        await mailbox.failBox(nil)
        await mailbox.put(box: [request("abc123")])
        outcome = await model.link(token: " \(Self.token) ", chat: " 42 ")
        XCTAssertEqual(outcome, .linked)
        XCTAssertTrue(model.isLinked)
        XCTAssertEqual(model.requests.map(\.id), ["abc123"], "what the box holds is there at once")
        isKept = await vault.kept != nil
        XCTAssertTrue(isKept)
    }

    func testAKeychainThatRefusesLeavesNoLink() async {
        let model: MailboxModel = makeModel(FakeMailbox(), vault: FakeVault(refuses: true))
        let outcome: MailboxModel.LinkOutcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .notSaved)
        XCTAssertFalse(model.isLinked)
    }

    func testUnlinkForgetsEverythingAndLeavesTheBoxes() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("the box is read") { model.requests.count == 1 }
        let isDone: Bool = await model.unlink()
        XCTAssertTrue(isDone)
        XCTAssertFalse(model.isLinked)
        XCTAssertEqual(model.requests, [])
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.count, 1)
        let outcome: MailboxModel.AddOutcome = await model.add(address: "https://example.org/a")
        XCTAssertEqual(outcome, .notLinked)
    }

    func testNothingIsAskedInTheBackgroundOrWithAnEmptyBox() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        try await Task.sleep(for: .milliseconds(50))
        var readings: Int = await mailbox.resultReadings
        XCTAssertEqual(readings, 0, "no request is open")
        _ = await model.add(address: "https://example.org/a")
        model.sceneDidEnterBackground()
        try await Task.sleep(for: .milliseconds(50))
        readings = await mailbox.resultReadings
        try await Task.sleep(for: .milliseconds(50))
        let later: Int = await mailbox.resultReadings
        XCTAssertEqual(readings, later)
    }

    // MARK: - Requests

    func testAnAddressIsCheckedBeforeItLeaves() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        var outcome: MailboxModel.AddOutcome = await model.add(address: "due parole")
        XCTAssertEqual(outcome, .invalidAddress)
        outcome = await model.add(address: " example.org/a ")
        XCTAssertEqual(outcome, .added)
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.map(\.address), ["https://example.org/a"])
        XCTAssertEqual(model.requests.map(\.address), ["https://example.org/a"])
        XCTAssertTrue(MailboxID.isValid(box.first?.id ?? ""))
    }

    func testANinthRequestIsRefused() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        for number: Int in 1...8 {
            let outcome: MailboxModel.AddOutcome = await model.add(address: "https://example.org/\(number)")
            XCTAssertEqual(outcome, .added)
        }
        let ninth: MailboxModel.AddOutcome = await model.add(address: "https://example.org/9")
        XCTAssertEqual(ninth, .tooMany)
        XCTAssertEqual(model.requests.map(\.address), (1...8).map { (number: Int) -> String in "https://example.org/\(number)" })
    }

    func testTwoAddsAtOnceBothEnterTheBox() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        async let first: MailboxModel.AddOutcome = model.add(address: "https://example.org/1")
        async let second: MailboxModel.AddOutcome = model.add(address: "https://example.org/2")
        let outcomes: [MailboxModel.AddOutcome] = await [first, second]
        XCTAssertEqual(outcomes, [.added, .added])
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.count, 2)
    }

    func testAnAddWhoseAnswerIsLostIsFoundInTheBox() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        await mailbox.failWrites(.network, losingAnswers: true)
        let outcome: MailboxModel.AddOutcome = await model.add(address: "https://example.org/a")
        XCTAssertEqual(outcome, .noNetwork)
        await mailbox.failWrites(nil)
        await until("the box is read again") { model.requests.count == 1 }
    }

    func testAddingAgainAfterALostAnswerMakesNoSecondRequest() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        let model: MailboxModel = try await linkedModel(mailbox)
        await mailbox.failWrites(.network, losingAnswers: true)
        var outcome: MailboxModel.AddOutcome = await model.add(address: "https://example.org/a")
        XCTAssertEqual(outcome, .noNetwork)
        await mailbox.failWrites(nil)
        outcome = await model.add(address: "https://example.org/a")
        XCTAssertEqual(outcome, .added)
        var box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(model.requests.map(\.id), box.map(\.id))

        // A list that never arrived: the second tap writes it.
        await mailbox.failWrites(.network)
        outcome = await model.add(address: "https://example.org/b")
        XCTAssertEqual(outcome, .noNetwork)
        await mailbox.failWrites(nil)
        outcome = await model.add(address: "https://example.org/b")
        XCTAssertEqual(outcome, .added)
        box = await mailbox.box
        XCTAssertEqual(box.map(\.address), ["https://example.org/a", "https://example.org/b"])
    }

    func testLinkingAnewTakesTheBoxAsItIsAfterTheCheck() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("the box is read") { model.requests.count == 1 }
        await mailbox.changeAfterNextReading(to: [request("abc124")])
        let outcome: MailboxModel.LinkOutcome = await model.link(token: Self.token, chat: "42")
        XCTAssertEqual(outcome, .linked)
        XCTAssertEqual(model.requests.map(\.id), ["abc124"])
        _ = await model.add(address: "https://example.org/a")
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.count, 2)
        XCTAssertEqual(box.first?.id, "abc124", "a removed request does not come back")
    }

    func testOnlyFailedRequestsAreNotReadForEver() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", .failed(.live))
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("failed") { self.state("abc123", in: model) == .failed(.live) }
        let readings: Int = await mailbox.resultReadings
        try await Task.sleep(for: .milliseconds(50))
        let later: Int = await mailbox.resultReadings
        XCTAssertEqual(readings, later)
        _ = await model.add(address: "https://example.org/a")
        await untilLater("read again") { await mailbox.resultReadings > later }
    }

    func testTheStatesFollowTheResults() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123"), request("abc124")])
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("waiting") { self.state("abc123", in: model) == .waiting }
        now += 14
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(state("abc123", in: model), .waiting, "the count starts when the box is read")
        now += 2
        await until("computer off") { self.state("abc123", in: model) == .computerOff }
        await mailbox.say("abc123", .queued)
        await until("queued") { self.state("abc123", in: model) == .queued }
        await mailbox.say("abc123", .working(step: 3))
        await until("working") { self.state("abc123", in: model) == .working(step: 3) }
        await mailbox.say("abc123", .failed(.tooLong))
        await until("failed") { self.state("abc123", in: model) == .failed(.tooLong) }
        XCTAssertEqual(model.requests.map(\.id), ["abc123", "abc124"])
        let isDone: Bool = await model.dismiss(id: "abc123")
        XCTAssertTrue(isDone)
        XCTAssertEqual(model.requests.map(\.id), ["abc124"])
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box.map(\.id), ["abc124"])
    }

    func testARequestThatCannotBeRemovedStays() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("the box is read") { model.requests.count == 1 }
        await mailbox.failWrites(.network)
        let isDone: Bool = await model.dismiss(id: "abc123")
        XCTAssertFalse(isDone)
        XCTAssertEqual(model.requests.map(\.id), ["abc123"])
    }

    func testARefusedLinkStopsTheReadingsUntilTheAppIsOpenedAgain() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.failResults(.wrongToken)
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("refused") { model.connection == .refused }
        let readings: Int = await mailbox.resultReadings
        try await Task.sleep(for: .milliseconds(50))
        let later: Int = await mailbox.resultReadings
        XCTAssertEqual(readings, later)
        await mailbox.failResults(nil)
        model.sceneDidEnterBackground()
        model.sceneDidBecomeActive()
        await until("read again") { model.connection == .fine }
        XCTAssertTrue(model.isLinked)
    }

    // MARK: - Delivery

    func testAFileIsImportedAndItsRequestRemoved() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("delivered") { model.lastArrival != nil && model.requests.isEmpty }
        XCTAssertEqual(imports, ["Marea Alta - Porto.m4a"])
        XCTAssertEqual(model.lastArrival?.isInLibrary, true)
        let box: [MailboxRequest] = await mailbox.box
        XCTAssertEqual(box, [])
        XCTAssertFalse(exists(root.appending(path: "abc123", directoryHint: .isDirectory)))
    }

    func testAnImportedFileIsNotImportedAgainWhileItsRequestCannotBeRemoved() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        await mailbox.failWrites(.network)
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("imported") { model.lastArrival != nil }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(imports.count, 1)
        XCTAssertEqual(state("abc123", in: model), .importing)
        await mailbox.failWrites(nil)
        await untilLater("removed", step: 1) { model.requests.isEmpty }
        XCTAssertEqual(imports.count, 1)
    }

    func testARemovalThatFailsWaitsAndTheOthersGoOn() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123"), request("abc124")])
        await mailbox.say("abc123", done())
        await mailbox.failWrites(.network)
        let model: MailboxModel = try await linkedModel(mailbox)
        await untilLater("tried once") { await mailbox.writeAttempts == 1 }
        await mailbox.say("abc124", .working(step: 2))
        await until("the other goes on") { self.state("abc124", in: model) == .working(step: 2) }
        XCTAssertEqual(state("abc123", in: model), .importing)
        try await Task.sleep(for: .milliseconds(50))
        let attempts: Int = await mailbox.writeAttempts
        XCTAssertEqual(attempts, 1, "two seconds have not passed")
        await until("the page says nothing of it") { model.connection == .fine }
        await mailbox.failWrites(nil)
        await untilLater("removed", step: 1) { model.requests.map(\.id) == ["abc124"] }
    }

    /// The import judged the file, the request could not be removed, the app was closed.
    func testAJudgedFileIsNotImportedAgainAfterARelaunch() async throws {
        for outcome: MailboxImportOutcome in [.settled(isInLibrary: false), .cancelled] {
            imports = []
            importOutcome = outcome
            let first: FakeMailbox = FakeMailbox()
            await first.put(box: [request("abc123")])
            await first.say("abc123", done())
            await first.failWrites(.network)
            let closed: MailboxModel = try await linkedModel(first)
            await untilLater("tried to remove") { await first.writeAttempts == 1 }
            closed.sceneDidEnterBackground()
            XCTAssertEqual(imports.count, 1)

            let second: FakeMailbox = FakeMailbox()
            await second.put(box: [request("abc123")])
            await second.say("abc123", done())
            let model: MailboxModel = try await linkedModel(second)
            await untilLater("removed") { await second.box.isEmpty }
            await until("off the page") { model.requests.isEmpty }
            XCTAssertEqual(imports.count, 1)
            let fetches: Int = await second.fetches
            XCTAssertEqual(fetches, 0)
            XCTAssertFalse(exists(root.appending(path: "abc123", directoryHint: .isDirectory)))
        }
    }

    func testAPausedImportGoesOnWithTheSameFile() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        importOutcome = .suspended
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("paused") { self.state("abc123", in: model) == .importPaused }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(imports.count, 1, "not tried again by itself")
        importOutcome = .settled(isInLibrary: true)
        model.sceneDidEnterBackground()
        model.sceneDidBecomeActive()
        await until("delivered") { model.requests.isEmpty }
        let fetches: Int = await mailbox.fetches
        XCTAssertEqual(fetches, 1, "the file was here")
    }

    func testAFetchThatFailsIsTriedAgainLater() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        await mailbox.failFetches([.network])
        let model: MailboxModel = try await linkedModel(mailbox)
        await untilLater("fetched once") { await mailbox.fetches == 1 }
        try await Task.sleep(for: .milliseconds(50))
        var fetches: Int = await mailbox.fetches
        XCTAssertEqual(fetches, 1, "two seconds have not passed")
        await untilLater("delivered", step: 1) { model.requests.isEmpty }
        fetches = await mailbox.fetches
        XCTAssertEqual(fetches, 2)
    }

    func testAMissingFileIsAskedForThreeTimesMoreAndOnceAtEachOpening() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        await mailbox.failFetches([.fileGone, .fileGone, .fileGone, .fileGone, .fileGone])
        let model: MailboxModel = try await linkedModel(mailbox)
        await untilLater("refused", step: 1) { self.state("abc123", in: model) == .failed(.failed) }
        var fetches: Int = await mailbox.fetches
        XCTAssertEqual(fetches, 4)
        model.sceneDidEnterBackground()
        model.sceneDidBecomeActive()
        await untilLater("refused again") {
            let count: Int = await mailbox.fetches
            return count == 5 && self.state("abc123", in: model) == .failed(.failed)
        }
        model.sceneDidEnterBackground()
        model.sceneDidBecomeActive()
        await until("delivered") { model.requests.isEmpty }
        fetches = await mailbox.fetches
        XCTAssertEqual(fetches, 6)
        XCTAssertEqual(imports.count, 1)
    }

    func testFilesTheAppCannotTakeFail() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123"), request("abc124"), request("abc125")])
        await mailbox.say("abc123", done("Note.txt"))
        await mailbox.say("abc124", done())
        await mailbox.say("abc125", done())
        await mailbox.failFetches([.tooLarge, .fileGone, .fileGone, .fileGone, .fileGone])
        let model: MailboxModel = try await linkedModel(mailbox)
        await untilLater("all judged", step: 1) { self.state("abc125", in: model) == .failed(.failed) }
        XCTAssertEqual(state("abc123", in: model), .failed(.unsupported))
        XCTAssertEqual(state("abc124", in: model), .failed(.tooLarge))
        XCTAssertEqual(imports, [])
    }

    func testARequestGivenUpWhileItsFileComesIsNotImported() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        await mailbox.slowFetches(true)
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("arriving") { self.state("abc123", in: model) == .arriving }
        let isDone: Bool = await model.dismiss(id: "abc123")
        XCTAssertTrue(isDone)
        await mailbox.slowFetches(false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.requests, [])
        XCTAssertEqual(imports, [])
        XCTAssertFalse(exists(root.appending(path: "abc123", directoryHint: .isDirectory)))
    }

    func testNothingIsFetchedWhileTheLibraryTakesNoFiles() async throws {
        let mailbox: FakeMailbox = FakeMailbox()
        await mailbox.put(box: [request("abc123")])
        await mailbox.say("abc123", done())
        canImport = false
        let model: MailboxModel = try await linkedModel(mailbox)
        await until("arriving") { self.state("abc123", in: model) == .arriving }
        try await Task.sleep(for: .milliseconds(50))
        let fetches: Int = await mailbox.fetches
        XCTAssertEqual(fetches, 0)
        canImport = true
        await until("delivered") { model.requests.isEmpty }
    }

    // MARK: - With the real importer

    private func makeImporter() throws -> Importer {
        return try Importer.standalone(
            root: base.appending(path: "library", directoryHint: .isDirectory),
            documentsRoot: base.appending(path: "documents", directoryHint: .isDirectory), documentsMinimumAge: 0)
    }

    /// Untagged: the file name is all the recognition will have.
    private func song() throws -> Data {
        let spec: FixtureSpec = try XCTUnwrap(FixtureCatalog.spec(id: "wav-untagged"))
        return Data(try XCTUnwrap(FixtureCatalog.bytes(for: spec)))
    }

    /// The app is closed after the import and before the request is removed: at the next launch the bot still says "done",
    /// and the same bytes come again.
    func testAFileDeliveredTwiceEntersTheLibraryOnce() async throws {
        let importer: Importer = try makeImporter()
        let bytes: Data = try song()
        let answer: MailboxAnswer = done("Marea Alta - Porto.wav", bytes: Int64(bytes.count))
        for _ in 0..<2 {
            let mailbox: FakeMailbox = FakeMailbox()
            await mailbox.put(content: bytes)
            await mailbox.put(box: [request("abc123")])
            await mailbox.say("abc123", answer)
            let model: MailboxModel = try await linkedModel(mailbox, importer: importer)
            await until("delivered") { model.requests.isEmpty && model.lastArrival != nil }
            XCTAssertEqual(model.lastArrival?.isInLibrary, true)
            let fetches: Int = await mailbox.fetches
            XCTAssertEqual(fetches, 1)
        }
        XCTAssertEqual(imports.count, 2)
        let tracks: [ImportedTrackInfo] = await importer.libraryTracks()
        XCTAssertEqual(tracks.map(\.title), ["Marea Alta - Porto"])
        XCTAssertEqual(tracks.map(\.sourceName), ["Marea Alta - Porto.wav"])
        let failed: Int = await importer.failedInboxCount()
        XCTAssertEqual(failed, 0)
    }

    /// The app is closed with the file queued: the batch is found again by the next launch, not queued twice.
    func testABatchCutShortIsFoundAgain() async throws {
        let first: Importer = try makeImporter()
        let source: MailboxImportSource = MailboxImportSource(root: root, id: "abc123", name: "Marea Alta - Porto.wav")
        try FileManager.default.createDirectory(
            at: source.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try song().write(to: source.url)
        // A file where `Staging/` should be: the storage is not ready, the batch stays queued.
        let staging: URL = base.appending(path: "library/Staging", directoryHint: .notDirectory)
        try FileManager.default.removeItem(at: staging)
        try Data([0]).write(to: staging)
        let stopped: MailboxImportOutcome = await first.importDelivered(source)
        XCTAssertEqual(stopped, .suspended)
        try FileManager.default.removeItem(at: staging)

        let second: Importer = try makeImporter()
        let outcome: MailboxImportOutcome = await second.importDelivered(source)
        XCTAssertEqual(outcome, .settled(isInLibrary: true))
        let tracks: [ImportedTrackInfo] = await second.libraryTracks()
        XCTAssertEqual(tracks.count, 1)
        let stats: ImportSessionStats = await second.sessionStats()
        XCTAssertEqual(stats.batches, 1)
        XCTAssertEqual(stats.duplicates, 0)
    }

    func testAFileThatIsNoMusicGoesToTheInboxAndARequestGivenUpDoesNot() async throws {
        let importer: Importer = try makeImporter()
        let source: MailboxImportSource = MailboxImportSource(root: root, id: "abc123", name: "Rotto.wav")
        let missing: MailboxImportOutcome = await importer.importDelivered(source)
        XCTAssertEqual(missing, .suspended, "no file, no batch")
        var failed: Int = await importer.failedInboxCount()
        XCTAssertEqual(failed, 0)
        try FileManager.default.createDirectory(
            at: source.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not audio at all".utf8).write(to: source.url)
        let outcome: MailboxImportOutcome = await importer.importDelivered(source)
        XCTAssertEqual(outcome, .settled(isInLibrary: false))
        failed = await importer.failedInboxCount()
        XCTAssertEqual(failed, 1)
    }

    func testABookmarkNeverLeadsOutOfTheFolder() throws {
        let source: MailboxImportSource = MailboxImportSource(root: root, id: "abc123", name: "Porto.m4a")
        let bookmark: Data = try XCTUnwrap(source.makeBookmark())
        XCTAssertEqual(MailboxImportSource.resume(bookmark: bookmark, root: root)?.url, source.url)
        for bad: String in ["mailbox/../a.m4a", "mailbox/abc123/..", "mailbox/abc123/a/b.m4a", "altro/abc123/a.m4a", "mailbox/abc123/", ""] {
            XCTAssertNil(MailboxImportSource.resume(bookmark: Data(bad.utf8), root: root), bad)
        }
    }

    // MARK: - The demo, and what must stay out of the preferences

    func testTheDemoShowsEveryState() async throws {
        let model: MailboxModel = MailboxModel(environment: MailboxDemo.makeEnvironment(.states))
        models.append(model)
        model.start()
        await until("linked") { model.isLinked }
        model.sceneDidBecomeActive()
        let expected: [MailboxModel.State] = [
            .importing, .arriving, .working(step: 2), .queued, .waiting, .computerOff, .failed(.unavailable), .failed(.tooLarge),
        ]
        await until("every state") { model.requests.map(\.state) == expected }
        let outcome: MailboxModel.AddOutcome = await model.add(address: "https://example.org/a")
        XCTAssertEqual(outcome, .tooMany)
        await model.unlink()  // ends the import that never ends

        let troubles: MailboxModel = MailboxModel(environment: MailboxDemo.makeEnvironment(.troubles))
        models.append(troubles)
        troubles.start()
        await until("linked") { troubles.isLinked }
        troubles.sceneDidBecomeActive()
        await until("paused") { troubles.requests.first?.state == .importPaused }
        XCTAssertEqual(troubles.requests.count, 10)
    }

    func testABackupKnowsNothingOfTheMailbox() {
        let keys: Set<String> = BackupSettings.boolKeys.union(BackupSettings.stringKeys).union(BackupSettings.numberListKeys)
        XCTAssertTrue(keys.filter { (key: String) -> Bool in key.lowercased().contains("mailbox") }.isEmpty)
    }
}
