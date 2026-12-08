import Foundation
import Observation
import SonanceCore
import SonanceData

/// The full track list of the library (ADR 0032 #2), shared by Home and Libreria > Brani: 10,000 rows are ~5 MB of
/// `TrackRow`s, loaded through paging (first page 200, then 2,000-row pages, converted off the main actor) and
/// reloaded when `LibraryHost.revision` changes. A reload of a list that is already on screen swaps the rows once,
/// when complete, so the scroll position (stable ids) does not jump.
@MainActor
@Observable
final class TrackListModel {
    enum State: Equatable {
        case loading
        case empty
        case error
        case loaded
    }

    static let shared: TrackListModel = TrackListModel()
    static let sortKey: String = "library.sort"
    static let firstPageSize: Int = 200
    static let pageSize: Int = 2_000

    private(set) var rows: [TrackRow] = []
    private(set) var sections: [ListSection] = []
    /// Each strip letter once with the id of the first row of its first section (the scroll target).
    private(set) var stripTargets: [StripTarget] = []
    private(set) var state: State = .loading

    /// Persisted under `library.sort`; changing it reloads the list.
    var sort: TrackSortChoice {
        didSet {
            guard sort != oldValue else { return }
            UserDefaults.standard.set(sort.rawValue, forKey: TrackListModel.sortKey)
            reload()
        }
    }

    /// A run of rows under one letter; `id` is the first row's id (stable across reloads).
    struct ListSection: Identifiable, Equatable {
        let id: Int64
        let letter: String
        let range: Range<Int>
    }

    struct StripTarget: Identifiable, Equatable {
        let letter: String
        let rowID: Int64
        var id: String { return letter }
    }

    @ObservationIgnored private var loadedRevision: Int? = nil
    @ObservationIgnored private var loadedSort: TrackSortChoice? = nil
    @ObservationIgnored private var task: Task<Void, Never>? = nil

    private init() {
        let stored: String? = UserDefaults.standard.string(forKey: TrackListModel.sortKey)
        sort = stored.flatMap { (raw: String) -> TrackSortChoice? in TrackSortChoice(rawValue: raw) } ?? .title
    }

    /// Called by the screens (`.task(id: revision)` / `onChange`): loads when the revision or the sort is new.
    func load(revision: Int) {
        if loadedRevision == revision && loadedSort == sort { return }
        reload(revision: revision)
    }

    func retry() {
        reload()
    }

    /// Sort of the rows currently on screen (`loadedSort` is the one requested).
    private var shownSort: TrackSortChoice? = nil

    private func reload(revision: Int? = nil) {
        task?.cancel()
        let wanted: Int = revision ?? LibraryHost.shared.revision
        loadedRevision = wanted
        loadedSort = sort
        let choice: TrackSortChoice = sort
        let previousSort: TrackSortChoice? = shownSort
        shownSort = choice
        // A reload of the same list on screen swaps rows once at the end; a new sort starts from empty.
        let visible: Bool = !rows.isEmpty && state == .loaded && previousSort == choice
        task = Task { [weak self] in
            await self?.run(sort: choice, progressive: !visible)
        }
    }

    private func run(sort choice: TrackSortChoice, progressive: Bool) async {
        if progressive {
            // A different sort or the first load: the old rows do not belong to this list.
            rows = []
            sections = []
            stripTargets = []
            state = .loading
        }
        if LibraryDemo.mode != nil {
            apply(LibraryDemo.rows(sort: choice), sort: choice)
            return
        }
        guard let store: LibraryStore = LibraryHost.shared.store else {
            state = .loading  // the database is still opening: `revision` changes when it is ready
            return
        }
        var collected: [TrackRow] = []
        var cursor: TrackPageCursor? = nil
        var limit: Int = TrackListModel.firstPageSize
        do {
            while true {
                let page: TrackLoader.Page = try await TrackLoader.page(
                    store: store, sort: choice, after: cursor, limit: limit)
                if Task.isCancelled { return }
                collected.append(contentsOf: page.rows)
                cursor = page.next
                if progressive { apply(collected, sort: choice) }
                guard cursor != nil, !page.rows.isEmpty else { break }
                limit = TrackListModel.pageSize
            }
        } catch {
            if Task.isCancelled { return }
            if progressive || rows.isEmpty { state = .error }
            loadedRevision = nil  // let the next call try again
            return
        }
        if Task.isCancelled { return }
        apply(collected, sort: choice)
    }

    private func apply(_ newRows: [TrackRow], sort choice: TrackSortChoice) {
        rows = newRows
        if choice.hasIndex {
            let built: [AlphaSection] = AlphaIndex.sections(
                forKeys: newRows.map { (row: TrackRow) -> String in row.sortKey })
            sections = built.map { (section: AlphaSection) -> ListSection in
                ListSection(id: newRows[section.start].id, letter: section.letter, range: section.range)
            }
            var seen: Set<String> = []
            var targets: [StripTarget] = []
            for section: AlphaSection in built where seen.insert(section.letter).inserted {
                targets.append(StripTarget(letter: section.letter, rowID: newRows[section.start].id))
            }
            stripTargets = targets
        } else {
            sections = newRows.isEmpty ? [] : [ListSection(id: newRows[0].id, letter: "", range: 0..<newRows.count)]
            stripTargets = []
        }
        state = newRows.isEmpty ? .empty : .loaded
    }
}
