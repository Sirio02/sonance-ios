import SwiftUI

/// The Libreria tab (SPEC 6, ADR 0032): Brani | Album | Artisti | Playlist, with the global search field.
struct LibraryTab: View {
    enum Section: String, CaseIterable, Identifiable {
        case tracks
        case albums
        case artists
        case playlists

        var id: String { return rawValue }
    }

    let shell: ShellModel
    @Environment(\.theme) private var theme
    /// Every push of this stack is a `LibraryDestination`, so the player's menu can replace it.
    @State private var path: [LibraryDestination] = []
    /// Persisted (`-library.section albums` also selects one in UI tests).
    @AppStorage("library.section") private var sectionRaw: String = Section.tracks.rawValue
    @State private var albums: BrowseModel<AlbumTile> = BrowseModel<AlbumTile>(loader: {
        try await LibraryData.albums()
    })
    @State private var artists: BrowseModel<ArtistRow> = BrowseModel<ArtistRow>(loader: {
        try await LibraryData.artists()
    })

    private var section: Section {
        return Section(rawValue: sectionRaw) ?? .tracks
    }

    private var selection: Binding<Section> {
        return Binding<Section>(get: { section }, set: { (value: Section) in sectionRaw = value.rawValue })
    }

    var body: some View {
        NavigationStack(path: $path) {
            SearchScope {
                // A plain stack, not `safeAreaInset(edge: .top)`: on iOS 26 the top inset hid the large title
                // (CI screenshots 59-63, run 48372405575).
                VStack(spacing: 0) {
                    picker
                    content
                }
            }
            .navigationTitle("Libreria")
        }
        .onChange(of: shell.requestedDestination) { _, requested in
            guard let requested else { return }
            // The player still covers the tab: no push to see.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { path = [requested] }
            shell.requestedDestination = nil
        }
    }

    private var picker: some View {
        Picker("Sezione", selection: selection) {
            Text("Brani").tag(Section.tracks)
            Text("Album").tag(Section.albums)
            Text("Artisti").tag(Section.artists)
            Text("Playlist").tag(Section.playlists)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(theme.background)
        .accessibilityIdentifier("library.picker")
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .tracks:
            TrackListScaffold(
                model: TrackListModel.shared,
                emptyDescription: "Usa Importa nella Home per aggiungere i tuoi brani."
            ) {
                EmptyView()
            }
        case .albums:
            AlbumsGridView(model: albums)
        case .artists:
            ArtistsListView(model: artists)
        case .playlists:
            ContentUnavailableView(
                "Le playlist arriveranno più avanti", systemImage: "music.note.list",
                description: Text("Qui troverai le tue playlist.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background)
            .accessibilityIdentifier("library.playlists")
        }
    }
}
