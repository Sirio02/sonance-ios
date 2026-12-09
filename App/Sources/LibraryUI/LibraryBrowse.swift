import Observation
import SonanceCore
import SwiftUI

extension View {
    /// The look of every library list: plain, theme background, room for the mini-vinyl at the end.
    func libraryList(identifier: String) -> some View {
        modifier(LibraryListStyle(identifier: identifier))
    }
}

private struct LibraryListStyle: ViewModifier {
    let identifier: String
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

/// A small list loaded once per library revision (albums, artists).
@MainActor
@Observable
final class BrowseModel<Item: Sendable & Equatable> {
    enum State: Equatable {
        case loading
        case loaded
        case error
    }

    private(set) var items: [Item] = []
    private(set) var state: State = .loading
    private let loader: @MainActor () async throws -> [Item]
    @ObservationIgnored private var loadedRevision: Int? = nil
    @ObservationIgnored private var task: Task<Void, Never>? = nil

    init(loader: @escaping @MainActor () async throws -> [Item]) {
        self.loader = loader
    }

    func load(revision: Int) {
        if loadedRevision == revision { return }
        loadedRevision = revision
        task?.cancel()
        task = Task { [weak self] in
            await self?.run()
        }
    }

    func retry() {
        loadedRevision = nil
        load(revision: LibraryHost.shared.revision)
    }

    private func run() async {
        do {
            let loaded: [Item] = try await loader()
            if Task.isCancelled { return }
            if loaded != items { items = loaded }
            state = .loaded
        } catch LibraryDataError.notReady {
            // The database is still opening: `revision` changes when it is ready.
        } catch {
            if Task.isCancelled { return }
            if items.isEmpty { state = .error }
            loadedRevision = nil
        }
    }
}

// MARK: - Small views

/// "Brani": the localized "%lld brani" with plural forms.
struct TrackCountText: View {
    let count: Int

    var body: some View {
        Text("\(count) brani")
    }
}

/// A cover with two text lines under it (strips of Home and the artist page).
struct StripCard: View {
    let file: String?
    let palette: PressingPalette?
    let title: String
    let subtitle: String?
    let size: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverThumbnail(file: file, palette: palette, points: size)
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let subtitle: String = subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(width: size, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// An album in a list (search results): cover 44 pt, title, artist.
struct AlbumRowView: View {
    let album: AlbumTile
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(file: album.coverFile, palette: album.palette, points: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                if let artist: String = album.artist {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// A round monogram on the theme's surface (no artist images before Phase 6).
struct MonogramAvatar: View {
    let name: String
    let size: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        Text(LibraryText.initials(name))
            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(theme.textPrimary)
            .frame(width: size, height: size)
            .background(theme.surface, in: Circle())
            .overlay(Circle().stroke(theme.separator, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct ArtistRowView: View {
    let artist: ArtistRow
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            MonogramAvatar(name: artist.name, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                TrackCountText(count: artist.trackCount)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Album grid

struct AlbumsGridView: View {
    let model: BrowseModel<AlbumTile>
    @Environment(\.theme) private var theme
    private let columns: [GridItem] = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        Group {
            switch model.state {
            case .loading:
                ProgressView().tint(theme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .error:
                LibraryErrorView(retry: { model.retry() }, fillsHeight: true)
            case .loaded:
                if model.items.isEmpty {
                    ContentUnavailableView(
                        "Nessun album", systemImage: "square.stack", description: Text("Importa dei brani dalla Home."))
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(model.items) { (album: AlbumTile) in
                                NavigationLink {
                                    AlbumDetailView(album: album)
                                } label: {
                                    AlbumTileView(album: album)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("library.album.\(album.id)")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }
                    .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("library.albums")
                }
            }
        }
        .background(theme.background)
        .task(id: revision) { model.load(revision: revision) }
    }
}

struct AlbumTileView: View {
    let album: AlbumTile
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverThumbnail(file: album.coverFile, palette: album.palette, points: 180, flexible: true)
            Text(album.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let artist: String = album.artist {
                Text(artist)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            if let year: Int = album.year {
                Text(String(year))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Artists

struct ArtistsListView: View {
    let model: BrowseModel<ArtistRow>
    @Environment(\.theme) private var theme

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        Group {
            switch model.state {
            case .loading:
                ProgressView().tint(theme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .error:
                LibraryErrorView(retry: { model.retry() }, fillsHeight: true)
            case .loaded:
                if model.items.isEmpty {
                    ContentUnavailableView(
                        "Nessun artista", systemImage: "music.mic", description: Text("Importa dei brani dalla Home."))
                } else {
                    List {
                        ForEach(model.items) { (artist: ArtistRow) in
                            NavigationLink {
                                ArtistDetailView(artist: artist)
                            } label: {
                                ArtistRowView(artist: artist)
                            }
                            .listRowBackground(theme.background)
                            .listRowSeparatorTint(theme.separator)
                            .accessibilityIdentifier("library.artist.\(artist.id)")
                        }
                    }
                    .libraryList(identifier: "library.artists")
                }
            }
        }
        .background(theme.background)
        .task(id: revision) { model.load(revision: revision) }
    }
}

/// "Non riesco a leggere la libreria" with a retry button, shared by every library screen. Callers add their own
/// list-row modifiers when it sits in a list.
struct LibraryErrorView: View {
    let retry: @MainActor () -> Void
    var fillsHeight: Bool = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Text("Non riesco a leggere la libreria")
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
            Button(action: retry) {
                Text("Riprova")
            }
            .buttonStyle(LibraryButtonStyle(prominent: false))
            .frame(maxWidth: 240)
            .accessibilityIdentifier("library.retry")
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? CGFloat.infinity : nil)
    }
}
