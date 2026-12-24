import Foundation
import SonanceCore
import SonanceServices
import XCTest
@testable import Sonance

/// The models of "Scopri" (slice 8.1) against a source whose answers arrive when the test says. Every record is invented.
@MainActor
final class DiscoverModelTests: XCTestCase {
    // Set in `setUp`: a main-actor value cannot be the default of a property of `XCTestCase`.
    private var source: FakeDiscoverSource!
    private var availability: DiscoverAvailability = .ready
    private var suite: String = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        source = FakeDiscoverSource()
        availability = .ready
        suite = "discover-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private var environment: DiscoverEnvironment {
        return DiscoverEnvironment(
            source: source, availability: { () -> DiscoverAvailability in self.availability }, turnOn: {},
            defaults: defaults)
    }

    private func records(_ ids: [String]) throws -> [DiscoverSummary] {
        let license: CreativeCommonsLicense = try XCTUnwrap(
            CreativeCommonsLicense(url: "https://creativecommons.org/licenses/by/4.0/"))
        return ids.map { (id: String) -> DiscoverSummary in
            DiscoverSummary(id: id, title: "Disco \(id)", artist: "Faro \(id)", license: license)
        }
    }

    /// Lets the model's tasks run: everything here is on the main actor.
    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }

    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        var turns: Int = 0
        while !condition() && turns < 100_000 {
            await Task.yield()
            turns += 1
        }
        XCTAssertTrue(condition(), "the model never got there", file: file, line: line)
    }

    // MARK: - Draw

    func testNothingIsAskedBeforeATap() async {
        let draw: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        let search: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
        search.text = "faro"
        search.loadMore()
        await settle()
        XCTAssertNil(draw.shown)
        XCTAssertEqual(source.requests, 0)
    }

    func testPreparedRecordsShowAtOnceAndTheNextOnesArePrepared() async throws {
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        XCTAssertTrue(model.isDrawing)
        await until { source.draws.count == 1 }
        XCTAssertEqual(source.draws[0].limit, 3)
        source.answerDraw(0, .found(try records(["a", "b", "c"])))
        await until { model.shown != nil }
        XCTAssertEqual(model.shown?.id, "a")
        XCTAssertFalse(model.isDrawing)
        XCTAssertEqual(model.seen, ["a"], "a prepared record is not seen yet")

        model.draw()
        XCTAssertEqual(model.shown?.id, "b")
        await settle()
        XCTAssertEqual(source.draws.count, 1)

        model.draw()
        XCTAssertEqual(model.shown?.id, "c")
        await until { source.draws.count == 2 }
        XCTAssertEqual(source.draws[1].seen, Set(["a", "b", "c"]))
        XCTAssertFalse(model.isDrawing, "prepared in the background")
        source.answerDraw(1, .found(try records(["d", "e"])))
        await settle()
        XCTAssertEqual(model.shown?.id, "c")
        XCTAssertEqual(model.seen, ["a", "b", "c"])
        model.draw()
        XCTAssertEqual(model.shown?.id, "d")
    }

    func testATapDuringThePreparationWaitsForIt() async throws {
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        await until { source.draws.count == 1 }
        source.answerDraw(0, .found(try records(["a"])))
        await until { source.draws.count == 2 }
        model.draw()
        XCTAssertTrue(model.isDrawing)
        await settle()
        XCTAssertEqual(source.draws.count, 2)
        source.answerDraw(1, .found(try records(["b", "c"])))
        await until { model.shown?.id == "b" }
        XCTAssertFalse(model.isDrawing)
    }

    /// Opening a record stops the preparation; a tap that was waiting for it draws again instead of failing.
    func testAStoppedPreparationBecomesADraw() async throws {
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        await until { source.draws.count == 1 }
        XCTAssertFalse(source.draws[0].isPreparation)
        source.answerDraw(0, .found(try records(["a"])))
        await until { source.draws.count == 2 }
        XCTAssertTrue(source.draws[1].isPreparation)
        model.draw()
        source.answerDraw(1, .retryLater)
        await until { source.draws.count == 3 }
        XCTAssertFalse(source.draws[2].isPreparation)
        XCTAssertTrue(model.isDrawing)
        XCTAssertNil(model.problem)
        source.answerDraw(2, .retryLater)
        await until { model.problem == .busy }
        XCTAssertEqual(source.draws.count, 3, "a real failure is said, not repeated")
    }

    func testAnotherGenreDropsThePreparedRecordsAndALateAnswer() async throws {
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        await until { source.draws.count == 1 }
        source.answerDraw(0, .found(try records(["a", "b"])))
        await until { model.shown != nil }
        model.choose(.jazz)
        model.draw()
        XCTAssertEqual(model.shown?.id, "a", "b was of the other genre")
        await until { source.draws.count == 2 }
        XCTAssertEqual(source.draws[1].genre, .jazz)

        model.choose(.folk)
        XCTAssertFalse(model.isDrawing)
        source.answerDraw(1, .found(try records(["late"])))
        await settle()
        XCTAssertEqual(model.shown?.id, "a")
        model.draw()
        await until { source.draws.count == 3 }
        XCTAssertEqual(source.draws[2].genre, .folk)
        XCTAssertEqual(DiscoverDrawModel(environment: environment).genre, .folk, "remembered")
        source.answerDraw(2, .notFound)
        await until { model.problem == .nothing }
    }

    func testABusySiteSaysSo() async {
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        await until { source.draws.count == 1 }
        source.answerDraw(0, .retryLater)
        await until { model.problem == .busy }
        XCTAssertFalse(model.isDrawing)
    }

    func testOnlyTheLastFiveHundredSeenAreKept() async throws {
        defaults.set((0..<500).map { (number: Int) -> String in "old\(number)" }, forKey: DiscoverDrawModel.seenKey)
        let model: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
        model.draw()
        await until { source.draws.count == 1 }
        XCTAssertEqual(source.draws[0].seen.count, 500)
        source.answerDraw(0, .found(try records(["new", "next"])))
        await until { model.shown != nil }
        XCTAssertEqual(model.seen.count, 500)
        XCTAssertEqual(model.seen.last, "new")
        XCTAssertEqual(model.seen.first, "old1")
    }

    // MARK: - Switched off, offline

    func testSwitchedOffOrOfflineAsksNothing() async {
        for state: DiscoverAvailability in [.off(onlineToo: false), .off(onlineToo: true), .offline] {
            availability = state
            let draw: DiscoverDrawModel = DiscoverDrawModel(environment: environment)
            draw.draw()
            let search: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
            search.text = "faro"
            search.submit()
            XCTAssertEqual(search.isShowing, state == .offline, "switched off: no empty list of results")
            let shelf: DiscoverShelfModel = DiscoverShelfModel(genre: .jazz, environment: environment)
            shelf.appear()
            shelf.more()
            let record: DiscoverRecordModel = DiscoverRecordModel(id: "a", environment: environment)
            let answer: PageAnswer = await record.ask()
            XCTAssertEqual(answer, state == .offline ? .later : .nothing)
            await settle()
            XCTAssertFalse(draw.isDrawing)
        }
        XCTAssertEqual(source.requests, 0)
    }

    // MARK: - Search

    func testSearchPagesKeepNoDuplicatesAndSurviveAnError() async throws {
        let model: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
        model.text = "faro"
        model.submit()
        await until { source.searches.count == 1 }
        source.answerSearch(0, .found(DiscoverResults(records: try records(["a", "b"]), nextPage: 2)))
        await until { !model.isLoading }
        model.loadMore()
        await until { source.searches.count == 2 }
        XCTAssertEqual(source.searches[1].page, 2)
        source.answerSearch(1, .retryLater)
        await until { model.problem == .busy }
        XCTAssertEqual(model.records.map(\.id), ["a", "b"])
        model.loadMore()
        await settle()
        XCTAssertEqual(source.searches.count, 2, "after an error only Riprova asks again")
        model.resume()
        await until { source.searches.count == 3 }
        XCTAssertEqual(source.searches[2].page, 2)
        source.answerSearch(2, .found(DiscoverResults(records: try records(["b", "c"]), nextPage: nil)))
        await until { !model.isLoading }
        XCTAssertEqual(model.records.map(\.id), ["a", "b", "c"])
        XCTAssertNil(model.nextPage)
        XCTAssertNil(model.problem)
    }

    func testThreeEmptyPagesStopTheSearchUntilAsked() async throws {
        let model: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
        model.text = "faro"
        model.submit()
        for page: Int in 1...3 {
            await until { source.searches.count == page }
            XCTAssertEqual(source.searches[page - 1].page, page)
            source.answerSearch(page - 1, .found(DiscoverResults(records: [], nextPage: page + 1)))
        }
        await until { model.isPaused }
        await settle()
        XCTAssertEqual(source.searches.count, 3)
        model.resume()
        await until { source.searches.count == 4 }
        XCTAssertEqual(source.searches[3].page, 4)
        source.answerSearch(3, .found(DiscoverResults(records: try records(["a"]), nextPage: nil)))
        await until { model.records.count == 1 }
        XCTAssertFalse(model.isPaused)
    }

    func testAnOldSearchNeverOverwritesANewOne() async throws {
        let model: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
        model.text = "uno"
        model.submit()
        await until { source.searches.count == 1 }
        model.text = "due"
        model.submit()
        await until { source.searches.count == 2 }
        source.answerSearch(1, .found(DiscoverResults(records: try records(["new"]), nextPage: nil)))
        await until { !model.isLoading }
        source.answerSearch(0, .found(DiscoverResults(records: try records(["old"]), nextPage: 2)))
        await settle()
        XCTAssertEqual(model.records.map(\.id), ["new"])
        XCTAssertNil(model.nextPage)
        model.text = ""
        XCTAssertFalse(model.isShowing)
        XCTAssertTrue(model.records.isEmpty)
    }

    func testASearchLeftWhileLoadingGoesOnWhenThePageComesBack() async throws {
        let model: DiscoverSearchModel = DiscoverSearchModel(environment: environment)
        model.text = "faro"
        model.submit()
        await until { source.searches.count == 1 }
        source.answerSearch(0, .found(DiscoverResults(records: try records(["a"]), nextPage: 2)))
        await until { !model.isLoading }
        model.leave()
        model.comeBack()
        await settle()
        XCTAssertEqual(source.searches.count, 1, "nothing was loading")
        model.loadMore()
        await until { source.searches.count == 2 }
        model.leave()
        XCTAssertFalse(model.isLoading)
        source.answerSearch(1, .retryLater)
        await settle()
        XCTAssertNil(model.problem)
        model.comeBack()
        await until { source.searches.count == 3 }
        XCTAssertEqual(source.searches[2].page, 2)
        source.answerSearch(2, .found(DiscoverResults(records: try records(["b"]), nextPage: nil)))
        await until { model.records.count == 2 }
    }

    // MARK: - Shelf

    func testTheShelfAddsWithoutRepeating() async throws {
        let model: DiscoverShelfModel = DiscoverShelfModel(genre: .ambient, environment: environment)
        model.appear()
        await until { source.draws.count == 1 }
        XCTAssertEqual(source.draws[0].limit, 24)
        XCTAssertEqual(source.draws[0].genre, .ambient)
        source.answerDraw(0, .found(try records(["a", "b"])))
        await until { !model.isLoading }
        model.appear()
        await settle()
        XCTAssertEqual(source.draws.count, 1, "coming back draws nothing")
        model.more()
        await until { source.draws.count == 2 }
        XCTAssertEqual(source.draws[1].seen, Set(["a", "b"]))
        source.answerDraw(1, .found(try records(["b", "c"])))
        await until { !model.isLoading }
        XCTAssertEqual(model.records.map(\.id), ["a", "b", "c"])
    }

    func testRiprovaAfterAFailedRefreshDrawsANewShelf() async throws {
        let model: DiscoverShelfModel = DiscoverShelfModel(genre: .ambient, environment: environment)
        model.appear()
        await until { source.draws.count == 1 }
        source.answerDraw(0, .found(try records(["a", "b"])))
        await until { !model.isLoading }
        let refresh: Task<Void, Never> = Task { await model.refresh() }
        await until { source.draws.count == 2 }
        source.answerDraw(1, .retryLater)
        await refresh.value
        XCTAssertEqual(model.problem, .busy)
        XCTAssertEqual(model.records.map(\.id), ["a", "b"], "the old shelf stays meanwhile")
        model.retry()
        await until { source.draws.count == 3 }
        source.answerDraw(2, .found(try records(["c"])))
        await until { !model.isLoading }
        XCTAssertEqual(model.records.map(\.id), ["c"])
    }

    // MARK: - Switch and pictures

    /// The tests run in Italian or English: the names come from the app.
    func testAShelfNameTypedInTheSearchIsAGenre() {
        XCTAssertEqual(DiscoverText.genre(named: DiscoverText.genre(.reggaeDub).uppercased()), .reggaeDub)
        XCTAssertEqual(DiscoverText.genre(named: " " + DiscoverText.genre(.funkSoul)), .funkSoul)
        XCTAssertNil(DiscoverText.genre(named: DiscoverText.genre(.jazz)), "the site's own word: titles and authors too")
        XCTAssertNil(DiscoverText.genre(named: "faro"))
        XCTAssertNil(DiscoverText.genre(named: " "))
    }

    func testWhichPicturesAreAskedAgain() {
        for status: Int? in [nil, 200, 429, 500, 503] {
            XCTAssertTrue(DiscoverPictureLoader.isWorthAnotherTry(status: status, isTooBig: false))
        }
        XCTAssertFalse(DiscoverPictureLoader.isWorthAnotherTry(status: 404, isTooBig: false))
        XCTAssertFalse(DiscoverPictureLoader.isWorthAnotherTry(status: 200, isTooBig: true))
    }

    func testTheArchiveSwitchNeedsTheOnlineOne() {
        XCTAssertTrue(RecognitionSettings.current(defaults).useDiscover, "on by default")
        defaults.set(false, forKey: RecognitionSettings.archiveKey)
        XCTAssertFalse(RecognitionSettings.current(defaults).useDiscover)
        defaults.set(true, forKey: RecognitionSettings.archiveKey)
        defaults.set(false, forKey: RecognitionSettings.onlineKey)
        XCTAssertFalse(RecognitionSettings.current(defaults).useDiscover)
        XCTAssertTrue(BackupSettings.boolKeys.contains(RecognitionSettings.archiveKey))
    }

    func testAPicturePastItsLimitIsDropped() {
        var buffer: DiscoverByteBuffer = DiscoverByteBuffer(limit: 10)
        XCTAssertTrue(buffer.append(Data(count: 6)))
        XCTAssertTrue(buffer.append(Data(count: 4)), "exactly the limit")
        XCTAssertEqual(buffer.data.count, 10)
        XCTAssertFalse(buffer.append(Data(count: 1)))
        XCTAssertTrue(buffer.isOver)
        XCTAssertTrue(buffer.data.isEmpty)
        XCTAssertFalse(buffer.append(Data()), "stays refused")
    }
}

/// Holds every request until the test answers it.
@MainActor
private final class FakeDiscoverSource: DiscoverSource {
    struct Draw {
        let genre: DiscoverGenre?
        let limit: Int
        let seen: Set<String>
        let isPreparation: Bool
        let continuation: CheckedContinuation<DiscoverOutcome<[DiscoverSummary]>, Never>
    }

    struct Search {
        let page: Int
        let continuation: CheckedContinuation<DiscoverOutcome<DiscoverResults>, Never>
    }

    private(set) var draws: [Draw] = []
    private(set) var searches: [Search] = []
    private(set) var recordRequests: Int = 0

    var requests: Int { return draws.count + searches.count + recordRequests }

    func draw(
        genre: DiscoverGenre?, limit: Int, seen: Set<String>, isPreparation: Bool
    ) async -> DiscoverOutcome<[DiscoverSummary]> {
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<DiscoverOutcome<[DiscoverSummary]>, Never>) in
            draws.append(Draw(
                genre: genre, limit: limit, seen: seen, isPreparation: isPreparation, continuation: continuation))
        }
    }

    func search(text: String, page: Int) async -> DiscoverOutcome<DiscoverResults> {
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<DiscoverOutcome<DiscoverResults>, Never>) in
            searches.append(Search(page: page, continuation: continuation))
        }
    }

    func record(id: String) async -> DiscoverOutcome<DiscoverRecord> {
        recordRequests += 1
        return .retryLater
    }

    func answerDraw(_ index: Int, _ outcome: DiscoverOutcome<[DiscoverSummary]>) {
        draws[index].continuation.resume(returning: outcome)
    }

    func answerSearch(_ index: Int, _ outcome: DiscoverOutcome<DiscoverResults>) {
        searches[index].continuation.resume(returning: outcome)
    }
}
