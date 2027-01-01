import SonanceCore
import SwiftUI

/// The page of a playlist, automatic or of the user (ADR 0048): cover, name, count and duration, Riproduci / Casuale,
/// the tracks. It reads again by itself after a listen, a rating or an edit, while somebody can see it.
struct PlaylistDetailView: View {
    enum Source: Sendable, Equatable {
        case automatic(AutoPlaylist)
        case manual(PlaylistTile)
    }

    let source: Source
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    /// The user's playlist as last read.
    @State private var current: PlaylistTile? = nil
    @State private var tracks: [TrackRow] = []
    @State private var loaded: Bool = false
    @State private var failed: Bool = false
    /// Bumped by "Riprova" and by an edit that failed: part of the load task's id.
    @State private var attempt: Int = 0
    /// The revisions the tracks were read at.
    @State private var loadedKey: String? = nil
    @State private var closing: Bool = false
    @State private var editMode: EditMode = .inactive
    /// Edits made here, and those still being written: a read that crossed one of them is out of date.
    @State private var edits: Int = 0
    @State private var pendingEdits: Int = 0
    @State private var lastWrite: Task<Void, Never>? = nil
    @State private var editFailed: Bool = false

    init(source: Source) { self.source = source }

    private var playlist: PlaylistTile? {
        switch source {
        case .automatic: return nil
        case .manual(let opened): return current ?? opened
        }
    }

    private var title: String {
        switch source {
        case .automatic(let list): return list.title
        case .manual(let opened): return (current ?? opened).name
        }
    }

    var body: some View {
        let key: String = "\(LibraryHost.shared.revision).\(PlaylistLibrary.shared.revision).\(attempt)"
        List {
            header
            PlayButtonsRow(rows: tracks, identifier: "playlist")
                .listRowBackground(theme.background)
            if failed {
                LibraryErrorView(retry: { attempt += 1 })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            } else if loaded && tracks.isEmpty {
                emptyNotice
            }
            ForEach(tracks) { (row: TrackRow) in
                PlayableTrackButton(row: row, identifier: "playlist.track.\(row.id)", rows: { tracks }) {
                    TrackRowView(row: row)
                }
            }
            .onMove(perform: moveAction)
            .onDelete(perform: deleteAction)
        }
        .libraryList(identifier: "playlist.detail")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PlaylistPageMenu(
            playlist: playlist, hasTracks: !tracks.isEmpty, editMode: $editMode, onDeleted: { close() }))
        .environment(\.editMode, $editMode)
        .alert("Salvataggio non riuscito. Riprova.", isPresented: $editFailed) {
            Button("OK", role: .cancel) {}
        }
        .task(id: "\(key).\(isTabVisible)") { await load(key: key) }
    }

    private var header: some View {
        VStack(spacing: 8) {
            cover
                .frame(maxWidth: 240)
                .padding(.bottom, 8)
            Text(verbatim: title)
                .brandFont(.playerTitle)
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: summary(spoken: false))
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityLabel(Text(verbatim: summary(spoken: true)))
            if case .automatic(let list) = source {
                Text(verbatim: list.criterion)
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playlist.header")
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    @ViewBuilder private var cover: some View {
        switch source {
        case .automatic(let list):
            PlaylistEmblemCover(playlist: list, points: 240, flexible: true)
        case .manual:
            PlaylistCoverView(coverFile: playlist?.coverFile, collage: collage, points: 240, flexible: true)
        }
    }

    private var emptyNotice: some View {
        Text(verbatim: emptyText)
            .font(.subheadline)
            .foregroundStyle(theme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
            .accessibilityIdentifier("playlist.empty")
    }

    private var emptyText: String {
        switch source {
        case .automatic(let list): return list.emptyHint
        case .manual: return String(localized: "Tieni premuto un brano e scegli «Aggiungi a playlist»: comparirà qui.")
        }
    }

    /// From the tracks themselves once they are read: it follows an edit at once.
    private var collage: [String] {
        if !loaded { return playlist?.collage ?? [] }
        return PlaylistCollage.covers(of: tracks.map { (row: TrackRow) -> String? in row.coverFile })
    }

    private func summary(spoken: Bool) -> String {
        if !loaded {
            guard let playlist: PlaylistTile = playlist else { return "" }
            return PlaylistText.summary(count: playlist.trackCount, durationMs: playlist.durationMs, spoken: spoken)
        }
        let totalMs: Int = tracks.reduce(0) { (sum: Int, row: TrackRow) -> Int in sum + (row.durationMs ?? 0) }
        return PlaylistText.summary(count: tracks.count, durationMs: totalMs, spoken: spoken)
    }

    // MARK: Reading

    private func load(key: String) async {
        guard isTabVisible, !closing, loadedKey != key else { return }
        // Recognition changes the library about once a second: a burst of changes is one read.
        if loaded {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
        let editsBefore: Int = edits
        do {
            var tile: PlaylistTile? = nil
            let read: [TrackRow]
            switch source {
            case .automatic(let list):
                read = try await LibraryData.autoPlaylistTracks(list)
            case .manual(let opened):
                tile = try await LibraryData.playlist(id: opened.id)
                if Task.isCancelled { return }
                if tile == nil {
                    close()
                    return
                }
                read = try await LibraryData.playlistTracks(id: opened.id)
            }
            // The write of an edit changes the revision: the page is read again then.
            if Task.isCancelled || closing || edits != editsBefore || pendingEdits > 0 { return }
            if current != tile { current = tile }
            if tracks != read { tracks = read }
            if read.isEmpty && editMode.isEditing { editMode = .inactive }
            failed = false
            loaded = true
            loadedKey = key
        } catch LibraryDataError.notReady {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    /// Once: the deletion and the read that finds nothing may both ask for it.
    private func close() {
        guard !closing else { return }
        closing = true
        dismiss()
    }

    // MARK: Editing

    /// Only in edit mode: elsewhere the long press opens the track's menu.
    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard let id: Int64 = playlist?.id, editMode.isEditing else { return nil }
        return { (offsets: IndexSet, destination: Int) in
            var next: [TrackRow] = tracks
            next.move(fromOffsets: offsets, toOffset: destination)
            let order: [Int64] = next.map { (row: TrackRow) -> Int64 in row.id }
            change(to: next) { await PlaylistLibrary.shared.reorder(id: id, trackIDs: order) }
        }
    }

    private var deleteAction: ((IndexSet) -> Void)? {
        guard let id: Int64 = playlist?.id else { return nil }
        return { (offsets: IndexSet) in
            let removed: [Int64] = offsets.map { (index: Int) -> Int64 in tracks[index].id }
            var next: [TrackRow] = tracks
            next.remove(atOffsets: offsets)
            change(to: next) { await PlaylistLibrary.shared.remove(trackIDs: removed, from: id) }
        }
    }

    /// Shown at once, then written, one edit after the other.
    private func change(to next: [TrackRow], _ write: @escaping @MainActor () async -> Bool) {
        tracks = next
        if next.isEmpty { editMode = .inactive }
        edits += 1
        pendingEdits += 1
        let before: Task<Void, Never>? = lastWrite
        lastWrite = Task {
            await before?.value
            let done: Bool = await write()
            pendingEdits -= 1
            if !done {
                editFailed = true
                attempt += 1  // back to what is stored
            }
        }
    }
}
