import SonanceCore
import SwiftUI

/// The tracks of one disc (`id` is the disc number).
struct DiscGroup: Identifiable, Equatable {
    let id: Int
    var rows: [TrackRow]
}

/// Album page: big cover, title, artist, year, "N brani · duration", Riproduci / Casuale, numbered tracks (with a
/// header per disc when there is more than one).
struct AlbumDetailView: View {
    let album: AlbumTile
    @Environment(\.theme) private var theme
    @State private var tracks: [TrackRow] = []
    @State private var discs: [DiscGroup] = []
    @State private var loaded: Bool = false
    @State private var failed: Bool = false

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            header
            PlayButtonsRow(rows: tracks, identifier: "album")
                .listRowBackground(theme.background)
            if failed {
                Text("Non riesco a leggere la libreria")
                    .foregroundStyle(theme.textSecondary)
                    .listRowBackground(theme.background)
            }
            ForEach(discs) { (group: DiscGroup) in
                Section {
                    ForEach(group.rows) { (row: TrackRow) in
                        AlbumTrackButton(row: row, albumArtist: album.artist, tracks: tracks)
                    }
                } header: {
                    if discs.count > 1 {
                        SectionTitle(text: "Disco \(group.id)")
                    }
                }
            }
        }
        .libraryList(identifier: "album.detail")
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: revision) { await load() }
    }

    private var header: some View {
        VStack(spacing: 8) {
            CoverThumbnail(file: album.coverFile, palette: album.palette, points: 300, flexible: true)
                .frame(maxWidth: 300)
                .padding(.bottom, 8)
            Text(album.title)
                .brandFont(.playerTitle)
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let artist: String = album.artist {
                Text(artist)
                    .font(.headline)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Text(verbatim: summaryText)
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    /// "1998 · 10 brani · 38 min".
    private var summaryText: String {
        var parts: [String] = []
        if let year: Int = album.year { parts.append(String(year)) }
        parts.append(LibraryText.trackCount(loaded ? tracks.count : album.trackCount))
        let totalMs: Int = tracks.reduce(0) { (sum: Int, row: TrackRow) -> Int in sum + (row.durationMs ?? 0) }
        if loaded && totalMs > 0 { parts.append(LibraryText.total(ms: totalMs)) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        do {
            let loadedRows: [TrackRow] = try await LibraryData.tracks(albumID: album.id)
            let order: [Int] = AlbumOrder.order(
                discs: loadedRows.map { (row: TrackRow) -> Int? in row.discNumber },
                numbers: loadedRows.map { (row: TrackRow) -> Int? in row.trackNumber })
            let sorted: [TrackRow] = order.map { (index: Int) -> TrackRow in loadedRows[index] }
            var groups: [DiscGroup] = []
            for row: TrackRow in sorted {
                let disc: Int = row.discNumber ?? 1
                if let last: DiscGroup = groups.last, last.id == disc {
                    groups[groups.count - 1].rows.append(row)
                } else {
                    groups.append(DiscGroup(id: disc, rows: [row]))
                }
            }
            tracks = sorted
            discs = groups
            failed = false
            loaded = true
        } catch LibraryDataError.notReady {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// A numbered track of an album page; a tap plays the album from it.
private struct AlbumTrackButton: View {
    let row: TrackRow
    let albumArtist: String?
    let tracks: [TrackRow]
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            if let index: Int = tracks.firstIndex(where: { (c: TrackRow) -> Bool in c.id == row.id }) {
                LibraryPlayback.shared.play(tracks, startAt: index)
            }
        } label: {
            HStack(spacing: 12) {
                Text(row.trackNumber.map { (n: Int) -> String in String(n) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
                    .frame(minWidth: 26, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.body)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(2)
                    if let artist: String = row.artist, artist != albumArtist {
                        Text(artist)
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if row.needsReview {
                    Image(systemName: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
                if let ms: Int = row.durationMs {
                    Text(LibraryText.duration(ms: ms))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LibraryText.spoken(row))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("album.track.\(row.id)")
    }
}

/// Artist page: the albums in a horizontal strip, then the tracks.
struct ArtistDetailView: View {
    static let trackLimit: Int = 500

    let artist: ArtistRow
    @Environment(\.theme) private var theme
    @State private var albums: [AlbumTile] = []
    @State private var tracks: [TrackRow] = []
    @State private var failed: Bool = false

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            VStack(spacing: 8) {
                MonogramAvatar(name: artist.name, size: 88)
                Text(artist.name)
                    .brandFont(.playerTitle)
                    .foregroundStyle(theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                TrackCountText(count: artist.trackCount)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)

            PlayButtonsRow(rows: tracks, identifier: "artist")
                .listRowBackground(theme.background)
            if failed {
                Text("Non riesco a leggere la libreria")
                    .foregroundStyle(theme.textSecondary)
                    .listRowBackground(theme.background)
            }
            if !albums.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { (album: AlbumTile) in
                                NavigationLink {
                                    AlbumDetailView(album: album)
                                } label: {
                                    StripCard(
                                        file: album.coverFile, palette: album.palette, title: album.title,
                                        subtitle: album.year.map { (year: Int) -> String in String(year) }, size: 120)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("artist.album.\(album.id)")
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
                } header: {
                    SectionTitle(text: "Album")
                }
            }
            if !tracks.isEmpty {
                Section {
                    ForEach(tracks) { (row: TrackRow) in
                        Button {
                            if let index: Int = tracks.firstIndex(where: { (c: TrackRow) -> Bool in c.id == row.id }) {
                                LibraryPlayback.shared.play(tracks, startAt: index)
                            }
                        } label: {
                            TrackRowView(row: row)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(theme.background)
                        .listRowSeparatorTint(theme.separator)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(LibraryText.spoken(row))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("artist.track.\(row.id)")
                    }
                } header: {
                    SectionTitle(text: "Brani")
                }
            }
        }
        .libraryList(identifier: "artist.detail")
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: revision) { await load() }
    }

    private func load() async {
        do {
            let loadedAlbums: [AlbumTile] = try await LibraryData.albums(artistID: artist.id)
            let loadedTracks: [TrackRow] = try await LibraryData.tracks(
                artistID: artist.id, limit: ArtistDetailView.trackLimit)
            albums = loadedAlbums
            tracks = loadedTracks
            failed = false
        } catch LibraryDataError.notReady {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
