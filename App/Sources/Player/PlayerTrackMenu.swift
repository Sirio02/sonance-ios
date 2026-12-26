import Observation
import SonanceCore
import SwiftUI
import UIKit

/// What the player's menu does with the current track (slice 5.5, SPEC 7.3): its album or artist page, its info, its
/// file. The track is the one shown when the item was tapped: a track change meanwhile does not move it.
@MainActor
@Observable
final class PlayerTrackActions {
    var info: TrackRow?
    var edited: TrackRow?
    var playlistRequest: PlaylistPicker.Request?
    var sharedFile: SharedTrackFile?
    var postcard: DiscPostcardContent?
    var failed: Bool = false
    @ObservationIgnored private var isPreparing: Bool = false
    /// The read before a page opens: it may wait behind an import.
    @ObservationIgnored private var openTask: Task<Void, Never>?

    func open(
        _ load: @escaping @MainActor () async throws -> LibraryDestination?,
        show: @escaping @MainActor (LibraryDestination) -> Void
    ) {
        openTask?.cancel()
        openTask = Task {
            let destination: LibraryDestination? = try? await load()
            guard !Task.isCancelled else { return }
            if let destination {
                show(destination)
            } else {
                failed = true
            }
        }
    }

    /// The user went somewhere else meanwhile (closed the player, opened a sheet): the page no longer opens by itself.
    func cancelOpen() {
        openTask?.cancel()
        openTask = nil
    }

    func share(_ row: TrackRow) {
        cancelOpen()
        guard !isPreparing else { return }
        guard let source: URL = PlayerModel.fileURL(of: row) else {
            failed = true
            return
        }
        isPreparing = true
        let name: String = TrackFileText.sharedName(artist: row.artist, title: row.title)
        Task {
            defer { isPreparing = false }
            do {
                sharedFile = try await SharedTrackFile.prepare(source, name: name)
            } catch {
                DiagLog.log("share: copy FAILED (\((error as NSError).code))")  // never the name: the log is shared too
                failed = true
            }
        }
    }
}

/// "Elimina dalla libreria", after the ratings as in the menu of a row. Not in the test bench (`isOffered` false), which
/// covers the question asked at the root.
struct PlayerDeleteMenu: View {
    let player: PlayerModel
    let actions: PlayerTrackActions
    let isOffered: Bool

    var body: some View {
        if isOffered, let row: TrackRow = player.nowPlaying, !row.isGuest {
            Section {
                Button("Elimina dalla libreria", systemImage: "trash", role: .destructive) {
                    actions.cancelOpen()
                    TrackDeletion.shared.ask([row.id], name: row.title)
                }
                .accessibilityIdentifier("player.menu.delete")
            }
        }
    }
}

/// The speed and the track's items of the player's menu. Its own view: a track change re-renders only the menu.
struct PlayerTrackMenu: View {
    let player: PlayerModel
    let actions: PlayerTrackActions
    let onShowInLibrary: (@MainActor (LibraryDestination) -> Void)?
    /// "Vai al disco" of a guest: its page has the author and the licence.
    let onShowRecord: (@MainActor (DiscoverSummary) -> Void)?

    var body: some View {
        PlayerSpeedPicker(player: player)
        if let row: TrackRow = player.nowPlaying, row.isGuest {
            if let onShowRecord, let record: DiscoverSummary = player.guests.summary(of: row.id) {
                Section {
                    Button("Vai al disco", systemImage: "opticaldisc") { onShowRecord(record) }
                        .accessibilityIdentifier("player.menu.record")
                }
            }
        } else if let row: TrackRow = player.nowPlaying {
            Section {
                if let onShowInLibrary {
                    if let albumID: Int64 = row.albumID {
                        Button("Vai all'album", systemImage: "square.stack") {
                            actions.open({
                                try await LibraryData.album(id: albumID).map(LibraryDestination.album)
                            }, show: onShowInLibrary)
                        }
                        .accessibilityIdentifier("player.menu.album")
                    }
                    artistItem(row.credits, show: onShowInLibrary)
                }
                Button("Info sul brano", systemImage: "info.circle") {
                    actions.cancelOpen()
                    actions.info = row
                }
                    .accessibilityIdentifier("player.menu.info")
                Button("Modifica dati", systemImage: "pencil") {
                    actions.cancelOpen()
                    actions.edited = row
                }
                    .accessibilityIdentifier("player.menu.edit")
                Button("Aggiungi a playlist", systemImage: "text.badge.plus") {
                    actions.cancelOpen()
                    actions.playlistRequest = PlaylistPicker.Request(trackIDs: [row.id])
                }
                    .accessibilityIdentifier("player.menu.playlist")
                Button("Condividi il file", systemImage: "square.and.arrow.up") { actions.share(row) }
                    .accessibilityIdentifier("player.menu.share")
                Button("Cartolina del disco", systemImage: "photo.artframe") {
                    actions.cancelOpen()
                    // The pressing chosen in the settings: the picture is the disc on the screen.
                    let stored: String? = UserDefaults.standard.string(forKey: DiscModel.modeKey)
                    let mode: PressingMode? = stored.flatMap { (raw: String) -> PressingMode? in
                        PressingMode(rawValue: raw)
                    }
                    actions.postcard = DiscPostcardContent.track(DiscTrack(row), mode: mode ?? PressingMode.default)
                }
                    .accessibilityIdentifier("player.menu.postcard")
            }
        }
    }

    @ViewBuilder
    private func artistItem(
        _ credits: [TrackCredit], show: @escaping @MainActor (LibraryDestination) -> Void
    ) -> some View {
        if credits.count == 1, let artist: TrackCredit = credits.first {
            Button("Vai all'artista", systemImage: "music.mic") { open(artist, show: show) }
                .accessibilityIdentifier("player.menu.artist")
        } else if !credits.isEmpty {
            Menu("Vai all'artista", systemImage: "music.mic") {
                ForEach(credits) { (artist: TrackCredit) in
                    Button {
                        open(artist, show: show)
                    } label: {
                        Text(verbatim: artist.name)
                    }
                }
            }
            .accessibilityIdentifier("player.menu.artist")
        }
    }

    private func open(_ artist: TrackCredit, show: @escaping @MainActor (LibraryDestination) -> Void) {
        actions.open({ try await LibraryData.artist(id: artist.id).map(LibraryDestination.artist) }, show: show)
    }
}

/// The sheets and the alert of `PlayerTrackActions`.
struct PlayerTrackSheets: ViewModifier {
    @Bindable var actions: PlayerTrackActions

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.info) { (row: TrackRow) in TrackInfoSheet(row: row) }
            .sheet(item: $actions.edited) { (row: TrackRow) in TrackEditSheet(row: row) }
            .sheet(item: $actions.playlistRequest) { (request: PlaylistPicker.Request) in
                AddToPlaylistSheet(trackIDs: request.trackIDs)
            }
            .sheet(item: $actions.postcard) { (content: DiscPostcardContent) in DiscPostcardSheet(content: content) }
            .sheet(item: $actions.sharedFile) { (file: SharedTrackFile) in
                ShareSheet(file: file) { actions.sharedFile = nil }
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }
            .alert("Non riesco ad aprire questo brano", isPresented: $actions.failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Il brano o il suo file non è disponibile adesso. Riprova.")
            }
    }
}

/// A copy of an audio file under a readable name: in the library the name is the hash of the content.
struct SharedTrackFile: Identifiable, Sendable {
    let id: UUID
    let url: URL

    static var root: URL {
        URL.temporaryDirectory.appending(path: "Condivisi", directoryHint: .isDirectory)
    }

    /// Off the main actor. The copy costs no space or time on APFS (a clone). Copies left by a share that never ended
    /// (the app was killed) go after a day.
    @concurrent
    static func prepare(_ source: URL, name: String, root: URL = SharedTrackFile.root) async throws -> SharedTrackFile {
        let manager: FileManager = FileManager.default
        let old: [URL] = (try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder: URL in old {
            let created: Date? = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            if let created, created.timeIntervalSinceNow < -86_400 { try? manager.removeItem(at: folder) }
        }
        let id: UUID = UUID()
        let folder: URL = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url: URL = folder.appending(path: "\(name).\(source.pathExtension)", directoryHint: .notDirectory)
        do {
            try manager.copyItem(at: source, to: url)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        return SharedTrackFile(id: id, url: url)
    }

    func delete() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

/// The system's share sheet. The copy goes away when the share ended or was given up. If the sheet goes away first, the copy
/// stays (AirDrop may still be reading it) until `SharedTrackFile.prepare` cleans up.
struct ShareSheet: UIViewControllerRepresentable {
    let file: SharedTrackFile
    let onEnd: @MainActor () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        let file: SharedTrackFile = file
        let onEnd: @MainActor () -> Void = onEnd
        controller.completionWithItemsHandler = {
            (activity: UIActivity.ActivityType?, completed: Bool, _: [Any]?, _: (any Error)?) in
            let ended: Bool = completed || activity == nil  // an activity that was cancelled leaves the sheet open
            // UIKit calls it on the main thread.
            MainActor.assumeIsolated {
                guard ended else { return }
                file.delete()
                onEnd()
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
