import Observation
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
            } catch {
                if Task.isCancelled { return }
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
        .searchable(text: Binding<String>(get: { model.query }, set: { (value: String) in model.query = value }),
                    prompt: Text("Brani, album, artisti"))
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
                ContentUnavailableView.search(text: model.trimmed)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
                    .accessibilityIdentifier("search.empty")
            } else if model.phase == .failed {
                Text("Non riesco a cercare nella libreria")
                    .foregroundStyle(theme.textSecondary)
                    .listRowBackground(theme.background)
            }
            if !results.tracks.isEmpty {
                Section {
                    ForEach(results.tracks) { (row: TrackRow) in
                        PlayableTrackButton(row: row, identifier: "search.track.\(row.id)", rows: { results.tracks }) {
                            TrackRowView(row: row)
                        }
                    }
                } header: {
                    SectionTitle(text: "Brani")
                }
            }
            if !results.albums.isEmpty {
                Section {
                    ForEach(results.albums) { (album: AlbumTile) in
                        NavigationLink {
                            AlbumDetailView(album: album)
                        } label: {
                            AlbumRowView(album: album)
                        }
                        .listRowBackground(theme.background)
                        .listRowSeparatorTint(theme.separator)
                        .accessibilityIdentifier("search.album.\(album.id)")
                    }
                } header: {
                    SectionTitle(text: "Album")
                }
            }
            if !results.artists.isEmpty {
                Section {
                    ForEach(results.artists) { (artist: ArtistRow) in
                        NavigationLink {
                            ArtistDetailView(artist: artist)
                        } label: {
                            ArtistRowView(artist: artist)
                        }
                        .listRowBackground(theme.background)
                        .listRowSeparatorTint(theme.separator)
                        .accessibilityIdentifier("search.artist.\(artist.id)")
                    }
                } header: {
                    SectionTitle(text: "Artisti")
                }
            }
        }
        .libraryList(identifier: "search.results")
    }
}

/// A section header with an opaque theme background (a pinned header must not show the rows under it).
struct SectionTitle: View {
    private let title: Text
    @Environment(\.theme) private var theme

    init(text: LocalizedStringKey) {
        title = Text(text)
    }

    init(verbatim: String) {
        title = Text(verbatim)
    }

    var body: some View {
        title
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.background)
            .accessibilityAddTraits(.isHeader)
    }
}
