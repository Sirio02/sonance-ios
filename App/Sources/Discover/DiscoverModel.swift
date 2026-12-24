import Foundation
import Observation
import SonanceCore
import SonanceServices

/// Why a part of "Scopri" has nothing to show.
enum DiscoverProblem: Equatable, Sendable {
    case nothing
    /// A busy or slow site.
    case busy
    case offline
}

/// "Pesca un disco": one request brings `batch` records, shown one tap at a time; when the last one is shown the next
/// ones are prepared. Nothing is asked before the first tap.
@MainActor
@Observable
final class DiscoverDrawModel {
    static let batch: Int = 3
    static let seenLimit: Int = 500
    static let seenKey: String = "discover.seen"
    static let genreKey: String = "discover.genre"

    private(set) var shown: DiscoverSummary? = nil
    /// The user is waiting for a record.
    private(set) var isDrawing: Bool = false
    private(set) var problem: DiscoverProblem? = nil
    private(set) var genre: DiscoverGenre? = nil
    /// Grows at every record shown.
    private(set) var draws: Int = 0

    @ObservationIgnored private let environment: DiscoverEnvironment
    @ObservationIgnored private var prepared: [DiscoverSummary] = []
    /// Grows when the genre changes: an answer asked before is dropped.
    @ObservationIgnored private var generation: Int = 0
    @ObservationIgnored private var task: Task<Void, Never>? = nil
    /// The request in flight was made for the next taps.
    @ObservationIgnored private var isPreparing: Bool = false

    init(environment: DiscoverEnvironment) {
        self.environment = environment
        genre = environment.defaults.string(forKey: DiscoverDrawModel.genreKey)
            .flatMap { (raw: String) -> DiscoverGenre? in DiscoverGenre(rawValue: raw) }
    }

    var seen: [String] {
        return environment.defaults.stringArray(forKey: DiscoverDrawModel.seenKey) ?? []
    }

    func draw() {
        guard !isDrawing else { return }
        switch environment.availability() {
        case .ready: break
        case .offline:
            problem = .offline
            return
        case .off: return
        }
        problem = nil
        if !prepared.isEmpty {
            show(prepared.removeFirst())
            if prepared.isEmpty { request(isPreparation: true) }
            return
        }
        isDrawing = true
        request(isPreparation: false)
    }

    func choose(_ chosen: DiscoverGenre?) {
        guard chosen != genre else { return }
        genre = chosen
        if let chosen: DiscoverGenre = chosen {
            environment.defaults.set(chosen.rawValue, forKey: DiscoverDrawModel.genreKey)
        } else {
            environment.defaults.removeObject(forKey: DiscoverDrawModel.genreKey)
        }
        generation += 1
        task?.cancel()
        task = nil
        prepared = []
        isDrawing = false
        problem = nil
    }

    private func request(isPreparation: Bool) {
        guard task == nil else { return }
        isPreparing = isPreparation
        let wanted: Int = generation
        let asked: DiscoverGenre? = genre
        var excluded: Set<String> = Set(seen)
        if let id: String = shown?.id { excluded.insert(id) }
        let source: any DiscoverSource = environment.source
        task = Task { [weak self] in
            let outcome: DiscoverOutcome<[DiscoverSummary]> = await source.draw(
                genre: asked, limit: DiscoverDrawModel.batch, seen: excluded, isPreparation: isPreparation)
            self?.answered(outcome, generation: wanted)
        }
    }

    private func answered(_ outcome: DiscoverOutcome<[DiscoverSummary]>, generation wanted: Int) {
        guard wanted == generation else { return }
        task = nil
        let waiting: Bool = isDrawing
        isDrawing = false
        switch outcome {
        case .found(let records):
            var fresh: [DiscoverSummary] = records.filter { (record: DiscoverSummary) -> Bool in record.id != shown?.id }
            guard waiting else {
                prepared = fresh
                return
            }
            if fresh.isEmpty {
                problem = .nothing
                return
            }
            let first: DiscoverSummary = fresh.removeFirst()
            prepared = fresh
            show(first)
            if prepared.isEmpty { request(isPreparation: true) }
        case .notFound:
            if waiting { problem = .nothing }
        case .retryLater:
            guard waiting else { return }
            let availability: DiscoverAvailability = environment.availability()
            if isPreparing, availability == .ready {
                // Another page stopped the preparation this tap was waiting for: now it is a draw like the others.
                isDrawing = true
                request(isPreparation: false)
            } else {
                problem = availability == .offline ? .offline : .busy
            }
        }
    }

    private func show(_ record: DiscoverSummary) {
        shown = record
        draws += 1
        var ids: [String] = seen.filter { (id: String) -> Bool in id != record.id }
        ids.append(record.id)
        environment.defaults.set(Array(ids.suffix(DiscoverDrawModel.seenLimit)), forKey: DiscoverDrawModel.seenKey)
    }
}

/// The results of one search, page by page.
@MainActor
@Observable
final class DiscoverSearchModel {
    /// Empty pages in a row before the search stops and asks to go on.
    static let emptyPages: Int = 3

    /// The search field. Emptied (or cancelled), the results go.
    var text: String = "" {
        didSet {
            if text.isEmpty && query != nil { clear() }
        }
    }

    private(set) var query: String? = nil
    private(set) var records: [DiscoverSummary] = []
    /// nil after the last page.
    private(set) var nextPage: Int? = nil
    private(set) var isLoading: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var problem: DiscoverProblem? = nil

    @ObservationIgnored private let environment: DiscoverEnvironment
    @ObservationIgnored private var generation: Int = 0
    @ObservationIgnored private var task: Task<Void, Never>? = nil
    /// The page was left while it was loading.
    @ObservationIgnored private var isInterrupted: Bool = false

    init(environment: DiscoverEnvironment) {
        self.environment = environment
    }

    var isShowing: Bool { return query != nil }

    func submit() {
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if case .off = environment.availability() { return }
        clear()
        query = trimmed
        nextPage = 1
        load()
    }

    /// The last row is on screen.
    func loadMore() {
        guard problem == nil, !isPaused else { return }
        load()
    }

    /// "Riprova" and "Continua a cercare".
    func resume() {
        load()
    }

    /// A record was opened: its page must not wait behind the next page of results.
    func leave() {
        guard task != nil else { return }
        generation += 1
        task?.cancel()
        finish()
        isInterrupted = true
    }

    func comeBack() {
        guard isInterrupted else { return }
        load()
    }

    private func clear() {
        generation += 1
        task?.cancel()
        task = nil
        query = nil
        records = []
        nextPage = nil
        isLoading = false
        isPaused = false
        isInterrupted = false
        problem = nil
    }

    private func load() {
        guard task == nil, let query: String = query, let page: Int = nextPage else { return }
        isInterrupted = false
        switch environment.availability() {
        case .ready: break
        case .offline:
            problem = .offline
            return
        case .off:
            // Not seen while it is off; once on again, the list offers "Riprova".
            problem = .busy
            return
        }
        problem = nil
        isPaused = false
        isLoading = true
        let wanted: Int = generation
        task = Task { [weak self] in
            await self?.fetch(query, from: page, generation: wanted)
        }
    }

    private func fetch(_ query: String, from first: Int, generation wanted: Int) async {
        var page: Int = first
        var empties: Int = 0
        while wanted == generation {
            let outcome: DiscoverOutcome<DiscoverResults> = await environment.source.search(text: query, page: page)
            guard wanted == generation else { return }
            switch outcome {
            case .found(let results):
                nextPage = results.nextPage
                let added: Int = append(results.records)
                guard added == 0, let next: Int = results.nextPage else {
                    finish()
                    return
                }
                empties += 1
                if empties >= DiscoverSearchModel.emptyPages {
                    isPaused = true
                    finish()
                    return
                }
                page = next
            case .notFound:
                nextPage = nil
                finish()
                return
            case .retryLater:
                problem = environment.availability() == .offline ? .offline : .busy
                finish()
                return
            }
        }
    }

    private func finish() {
        task = nil
        isLoading = false
    }

    private func append(_ more: [DiscoverSummary]) -> Int {
        var ids: Set<String> = Set(records.map { (record: DiscoverSummary) -> String in record.id })
        let fresh: [DiscoverSummary] = more.filter { (record: DiscoverSummary) -> Bool in ids.insert(record.id).inserted }
        records += fresh
        return fresh.count
    }
}

/// One shelf: records of a genre drawn at random, more on request, never one already on the page.
@MainActor
@Observable
final class DiscoverShelfModel {
    static let count: Int = 24

    let genre: DiscoverGenre
    private(set) var records: [DiscoverSummary] = []
    private(set) var isLoading: Bool = false
    private(set) var problem: DiscoverProblem? = nil

    @ObservationIgnored private let environment: DiscoverEnvironment
    @ObservationIgnored private var generation: Int = 0
    @ObservationIgnored private var task: Task<Void, Never>? = nil
    /// The last request was for a new shelf, not for more records: "Riprova" repeats it.
    @ObservationIgnored private var isReplacing: Bool = true

    init(genre: DiscoverGenre, environment: DiscoverEnvironment) {
        self.genre = genre
        self.environment = environment
    }

    /// The page is on screen: draws only when it has nothing (coming back from a record draws nothing).
    func appear() {
        // The offline sentence follows the network by itself: only a shelf still empty asks again.
        if problem == .offline { problem = nil }
        guard records.isEmpty, !isLoading, problem == nil else { return }
        start(replacing: true)
    }

    func more() {
        guard !isLoading else { return }
        start(replacing: false)
    }

    /// The page is covered or closed: the page opened now must not wait behind this shelf.
    func disappear() {
        guard isLoading else { return }
        generation += 1
        task?.cancel()
        task = nil
        isLoading = false
    }

    func retry() {
        guard !isLoading else { return }
        start(replacing: records.isEmpty || isReplacing)
    }

    /// Pull to refresh. The request is a task of its own: the gesture's cancellation does not cut it.
    func refresh() async {
        start(replacing: true)
        await task?.value
    }

    private func start(replacing: Bool) {
        isReplacing = replacing
        switch environment.availability() {
        case .ready: break
        case .offline:
            problem = .offline
            return
        case .off: return
        }
        generation += 1
        task?.cancel()
        isLoading = true
        problem = nil
        let wanted: Int = generation
        let asked: DiscoverGenre = genre
        let excluded: Set<String> = replacing
            ? [] : Set(records.map { (record: DiscoverSummary) -> String in record.id })
        let source: any DiscoverSource = environment.source
        task = Task { [weak self] in
            let outcome: DiscoverOutcome<[DiscoverSummary]> = await source.draw(
                genre: asked, limit: DiscoverShelfModel.count, seen: excluded, isPreparation: false)
            self?.answered(outcome, replacing: replacing, generation: wanted)
        }
    }

    private func answered(_ outcome: DiscoverOutcome<[DiscoverSummary]>, replacing: Bool, generation wanted: Int) {
        guard wanted == generation else { return }
        task = nil
        isLoading = false
        switch outcome {
        case .found(let found):
            var ids: Set<String> = replacing ? [] : Set(records.map { (record: DiscoverSummary) -> String in record.id })
            let fresh: [DiscoverSummary] = found.filter { (record: DiscoverSummary) -> Bool in
                ids.insert(record.id).inserted
            }
            if fresh.isEmpty {
                problem = .nothing
            } else {
                records = replacing ? fresh : records + fresh
            }
        case .notFound:
            problem = .nothing
        case .retryLater:
            problem = environment.availability() == .offline ? .offline : .busy
        }
    }
}

/// The tracks of one record, asked for while its page is open.
@MainActor
@Observable
final class DiscoverRecordModel {
    private(set) var record: DiscoverRecord? = nil
    private(set) var isGone: Bool = false
    /// The site did not answer: the page tries again by itself.
    private(set) var isWaiting: Bool = false

    @ObservationIgnored private let id: String
    @ObservationIgnored private let environment: DiscoverEnvironment

    init(id: String, environment: DiscoverEnvironment) {
        self.id = id
        self.environment = environment
    }

    func load() async {
        guard record == nil, !isGone else { return }
        isWaiting = false
        _ = await PageLookup.run(waiting: { (on: Bool) in self.isWaiting = on }) {
            await self.ask()
        }
    }

    func ask() async -> PageAnswer {
        switch environment.availability() {
        case .ready: break
        case .offline: return .later
        case .off: return .nothing
        }
        let outcome: DiscoverOutcome<DiscoverRecord> = await environment.source.record(id: id)
        if Task.isCancelled { return .nothing }
        switch outcome {
        case .found(let found):
            record = found
            return .stored
        case .notFound:
            isGone = true
            return .stored
        case .retryLater:
            return .later
        }
    }
}
