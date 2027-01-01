import Observation
import SonanceCore
import SwiftUI

/// What Libreria → Playlist shows. Kept by the tab: changing section and back does not start from an empty page.
@MainActor
@Observable
final class PlaylistsModel {
    enum State: Equatable {
        case loading
        case loaded
        case error
    }

    private(set) var automatic: [AutoPlaylistTile] = []
    private(set) var manual: [PlaylistTile] = []
    private(set) var state: State = .loading
    /// Bumped by "Riprova".
    private(set) var attempt: Int = 0
    @ObservationIgnored private var loadedKey: String? = nil

    func retry() { attempt += 1 }

    /// `key`: the revisions the page was drawn with; nothing is read again for the same ones.
    func load(key: String) async {
        guard loadedKey != key else { return }
        // Recognition changes the library about once a second: a burst of changes is one read.
        if state == .loaded {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
        do {
            let lists: [AutoPlaylistTile] = try await LibraryData.autoPlaylists()
            let own: [PlaylistTile] = try await LibraryData.playlists()
            await PlaylistEmblemPaths.prepare()
            if Task.isCancelled { return }
            if automatic != lists { automatic = lists }
            if manual != own { manual = own }
            loadedKey = key
            state = .loaded
        } catch LibraryDataError.notReady {
            if state == .error { state = .loading }  // opening again after a failure
            return
        } catch {
            if !Task.isCancelled && state != .loaded { state = .error }
        }
    }
}

/// Libreria → Playlist (SPEC 10, ADR 0048): the seven automatic lists as compact cards, then the user's playlists.
struct PlaylistsSectionView: View {
    let model: PlaylistsModel
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var naming: Bool = false

    private var columns: [GridItem] {
        let column: GridItem = GridItem(.flexible(), spacing: 10, alignment: .top)
        return dynamicTypeSize >= .xxLarge ? [column] : [column, column]
    }

    var body: some View {
        let key: String = "\(LibraryHost.shared.revision).\(PlaylistLibrary.shared.revision).\(model.attempt)"
        ZStack {
            // Under the search field and the tab bar too, where the list scrolls: else a black band shows.
            theme.background.ignoresSafeArea()
            switch model.state {
            case .loading:
                ProgressView().tint(theme.accent)
            case .error:
                LibraryErrorView(retry: { model.retry() }, fillsHeight: true)
            case .loaded:
                lists
            }
        }
        .task(id: "\(key).\(isTabVisible)") {
            if isTabVisible { await model.load(key: key) }
        }
        .sheet(isPresented: $naming) {
            PlaylistNameSheet(title: "Nuova playlist", initial: "") { (name: String) in
                await PlaylistLibrary.shared.create(name: name) != nil
            }
        }
    }

    private var lists: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(model.automatic) { (tile: AutoPlaylistTile) in
                        NavigationLink(value: LibraryDestination.autoPlaylist(tile.playlist)) {
                            AutoPlaylistCard(tile: tile)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.auto.\(tile.playlist.rawValue)")
                    }
                }
                Text("Le tue playlist")
                    .brandFont(.sectionHeader)
                    .foregroundStyle(theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 12)
                Button {
                    naming = true
                } label: {
                    Label("Nuova playlist", glyph: .add, isFirm: true)
                }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("playlist.new")
                if model.manual.isEmpty {
                    Text("Raccogli i brani che vuoi, nell'ordine che vuoi.")
                        .font(.footnote)
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LazyVStack(spacing: 0) {
                    ForEach(model.manual) { (tile: PlaylistTile) in
                        NavigationLink(value: LibraryDestination.playlist(tile)) {
                            HStack(spacing: 8) {
                                PlaylistRowView(playlist: tile)
                                GlyphView(.chevronForward, size: 16)
                                    .foregroundStyle(theme.textSecondary)
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) { theme.separator.frame(height: 0.5) }
                        .accessibilityIdentifier("library.playlist.\(tile.id)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .reportsScrollToShell()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.playlists")
    }
}

private struct AutoPlaylistCard: View {
    let tile: AutoPlaylistTile
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 10) {
            PlaylistEmblemCover(playlist: tile.playlist, points: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: tile.playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                TrackCountText(count: tile.trackCount)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A playlist of the user: cover, name, count and duration.
struct PlaylistRowView: View {
    let playlist: PlaylistTile
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            PlaylistCoverView(coverFile: playlist.coverFile, collage: playlist.collage, points: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: playlist.name)
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                summary
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    /// As `PlaylistText.summary`, but on two lines without the "·" where one is not enough.
    @ViewBuilder private var summary: some View {
        if playlist.durationMs > 0 {
            DotPair(
                first: LibraryText.trackCount(playlist.trackCount), second: LibraryText.total(ms: playlist.durationMs))
        } else {
            Text(verbatim: LibraryText.trackCount(playlist.trackCount))
        }
    }
}

@MainActor
enum PlaylistText {
    /// "12 brani · 45 min".
    static func summary(count: Int, durationMs: Int, spoken: Bool = false) -> String {
        var parts: [String] = [LibraryText.trackCount(count)]
        if durationMs > 0 { parts.append(LibraryText.total(ms: durationMs)) }
        return parts.joined(separator: spoken ? ", " : " · ")
    }
}
