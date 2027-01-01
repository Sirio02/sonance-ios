import Observation
import SonanceCore
import SwiftUI

/// Global search state (ADR 0032 #4): typed queries are debounced 150 ms and a newer query cancels the older one.
@MainActor
@Observable
final class SearchModel {
    enum Phase: Equatable {
        case idle
        case searching
        case done
        case failed
    }

    var query: String = "" {
        didSet {
            if query != oldValue { schedule() }
        }
    }

    private(set) var results: SearchResults = SearchResults()
    private(set) var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>? = nil

    var trimmed: String { return query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasQuery: Bool { return !trimmed.isEmpty }

    /// Runs the current query again (the library changed under an open search).
    func refresh() {
        if hasQuery { schedule(debounce: false) }
    }

    private func schedule(debounce: Bool = true) {
        task?.cancel()
        let text: String = trimmed
        guard !text.isEmpty else {
            results = SearchResults()
            phase = .idle
            return
        }
        phase = .searching
        task = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(150))
            }
            if Task.isCancelled { return }
            do {
                let found: SearchResults = try await LibraryData.search(text)
                if Task.isCancelled { return }
                self?.results = found
                self?.phase = .done
            } catch LibraryDataError.notReady {
                return  // the database is still opening: `refresh` runs the query again when it is ready
            } catch {
                if Task.isCancelled { return }
                self?.results = SearchResults()
                self?.phase = .failed
            }
        }
    }
}

/// Wraps a screen with the search field (`.searchable`, "Brani, album, artisti"). The screen stays alive underneath
/// (its scroll position survives) while the results cover it.
struct SearchScope<Content: View>: View {
    let content: Content
    @State private var model: SearchModel = SearchModel()

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .opacity(model.hasQuery ? 0 : 1)
                .allowsHitTesting(!model.hasQuery)
                .accessibilityHidden(model.hasQuery)
            if model.hasQuery {
                SearchResultsView(model: model)
            }
        }
        .libraryDestinations()
        // Under the title, always in sight: the bottom field of iOS 26 does not move for the floating tab bar and would
        // lie under it (seen in CI run 52799016776).
        .searchable(text: Binding<String>(get: { model.query }, set: { (value: String) in model.query = value }),
                    placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Brani, album, artisti"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        // One setting for the list under the field (Home, Libreria) and the results: a swipe down dismisses at once.
        .scrollDismissesKeyboard(.immediately)
        .task(id: LibraryHost.shared.revision) {
            model.refresh()
        }
    }
}

struct SearchResultsView: View {
    let model: SearchModel
    @Environment(\.theme) private var theme

    var body: some View {
        let results: SearchResults = model.results
        List {
            if model.phase == .done && results.isEmpty {
                // Not the system's `search(text:)`: it draws its own lens.
                EmptyNotice(
                    "Nessun risultato", glyph: .search, detail: "Niente nella libreria per «\(model.trimmed)».")
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
                    .accessibilityIdentifier("search.empty")
            } else if model.phase == .failed {
                if LibraryHost.shared.openFailed {
                    LibraryErrorView(retry: { model.refresh() })
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.background)
                } else {
                    Text("Non riesco a cercare nella libreria")
                        .foregroundStyle(theme.textSecondary)
                        .listRowBackground(theme.background)
                }
            }
            if !results.tracks.isEmpty {
                SectionTitle(text: "Brani")
                ForEach(results.tracks) { (row: TrackRow) in
                    PlayableTrackButton(row: row, identifier: "search.track.\(row.id)", rows: { results.tracks }) {
                        TrackRowView(row: row)
                    }
                }
            }
            if !results.albums.isEmpty {
                SectionTitle(text: "Album")
                ForEach(results.albums) { (album: AlbumTile) in
                    NavigationLink(value: LibraryDestination.album(album)) {
                        DisclosureRow { AlbumRowView(album: album) }
                    }
                    .houseDisclosure()
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                    .accessibilityIdentifier("search.album.\(album.id)")
                }
            }
            if !results.artists.isEmpty {
                SectionTitle(text: "Artisti")
                ForEach(results.artists) { (artist: ArtistRow) in
                    NavigationLink(value: LibraryDestination.artist(artist)) {
                        DisclosureRow { ArtistRowView(artist: artist) }
                    }
                    .houseDisclosure()
                    .listRowBackground(theme.background)
                    .listRowSeparatorTint(theme.separator)
                    .accessibilityIdentifier("search.artist.\(artist.id)")
                }
            }
            VideoSearchRow(words: model.trimmed)
        }
        .libraryList(identifier: "search.results")
    }
}

/// The quiet title of a part of a list: an ordinary row that scrolls away with the others. Never a `Section`'s header, which
/// a plain list pins at the top (docs/DESIGN.md "Lists").
struct SectionTitle: View {
    private let title: Text
    private let minHeight: CGFloat
    @Environment(\.theme) private var theme

    init(text: LocalizedStringKey) {
        title = Text(text)
        minHeight = 40
    }

    /// `minHeight`: less for a title that comes right under a heading.
    init(verbatim: String, minHeight: CGFloat = 40) {
        title = Text(verbatim)
        self.minHeight = minHeight
    }

    var body: some View {
        title
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            // With the inset, the least height of a list row: the title stands near what it names.
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(EdgeInsets(
                top: 0, leading: CGFloat(PageMetrics.margin), bottom: 4, trailing: CGFloat(PageMetrics.margin)))
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
    }
}
