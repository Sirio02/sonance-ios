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
    @ObservationIgnored private var shownSort: TrackSortChoice? = nil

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
            // Still opening, or it could not be opened: `revision` changes when that does.
            state = LibraryHost.shared.openFailed ? .error : .loading
            return
        }
        var collected: [TrackRow] = []
        var cursor: TrackPageCursor? = nil
        var limit: Int = TrackListModel.firstPageSize
        var isFirstPage: Bool = true
        do {
            while true {
                let page: TrackLoader.Page = try await TrackLoader.page(
                    store: store, sort: choice, after: cursor, limit: limit)
                if Task.isCancelled { return }
                collected.append(contentsOf: page.rows)
                cursor = page.next
                // Only the first page is applied while loading (rows appear fast); the full list lands once, at the end,
                // so the rows and sections are not rebuilt over a growing array after every page.
                if progressive && isFirstPage && cursor != nil {
                    apply(collected, sort: choice)
                }
                isFirstPage = false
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
        let layout: ListLayout = TrackListModel.layout(of: newRows, indexed: choice.hasIndex)
        sections = layout.sections
        stripTargets = layout.stripTargets
        state = newRows.isEmpty ? .empty : .loaded
    }
}

extension TrackListModel {
    /// The sections and strip targets of a loaded list (pure: no state).
    struct ListLayout: Equatable {
        let sections: [ListSection]
        let stripTargets: [StripTarget]
    }

    /// `indexed` lists get one section per letter (`AlphaIndex`, rows already in sort-key order) and a strip target
    /// per distinct letter; the others one section without a letter and no strip.
    static func layout(of rows: [TrackRow], indexed: Bool) -> ListLayout {
        guard !rows.isEmpty else { return ListLayout(sections: [], stripTargets: []) }
        guard indexed else {
            return ListLayout(sections: [ListSection(id: rows[0].id, letter: "", range: 0..<rows.count)], stripTargets: [])
        }
        let built: [AlphaSection] = AlphaIndex.sections(forKeys: rows.map { (row: TrackRow) -> String in row.sortKey })
        let sections: [ListSection] = built.map { (section: AlphaSection) -> ListSection in
            ListSection(id: rows[section.start].id, letter: section.letter, range: section.range)
        }
        // Each letter once, pointing at the first row of its first section.
        let targets: [StripTarget] = AlphaIndex.stripLetters(built).compactMap { (letter: String) -> StripTarget? in
            guard let first: AlphaSection = built.first(where: { (section: AlphaSection) -> Bool in section.letter == letter })
            else { return nil }
            return StripTarget(letter: letter, rowID: rows[first.start].id)
        }
        return ListLayout(sections: sections, stripTargets: targets)
    }
}
