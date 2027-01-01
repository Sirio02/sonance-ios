import Observation
import SonanceCore
import SwiftUI

/// Where the player's title row leads (slice 10.5): the album or artist page and the playlist sheet. The track is the one
/// shown at the tap: a track change meanwhile does not move it.
@MainActor
@Observable
final class PlayerTrackActions {
    var playlistRequest: PlaylistPicker.Request?
    var failed: Bool = false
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

    func addToPlaylist(_ row: TrackRow) {
        cancelOpen()
        playlistRequest = PlaylistPicker.Request(trackIDs: [row.id])
    }
}

/// The title: a tap opens the album, or for a guest the page of its record. Plain text when there is nowhere to go (no
/// album).
struct PlayerTitleLink: View {
    let player: PlayerModel
    let row: TrackRow
    let actions: PlayerTrackActions
    let hooks: VinylScreenHooks
    /// False while a hand is on the disc or has just left it: the tap is a hand that missed, not a wish to leave.
    let counts: @MainActor () -> Bool

    var body: some View {
        if row.isGuest, let show = hooks.onShowRecord,
            let record: DiscoverSummary = player.guests.summary(of: row.id) {
            link(Text("\(row.fullTitle), vai al disco")) { show(record) }
        } else if !row.isGuest, let show = hooks.onShowInLibrary, let albumID: Int64 = row.albumID {
            link(albumLabel) {
                actions.open({ try await LibraryData.album(id: albumID).map(LibraryDestination.album) }, show: show)
            }
        } else {
            title
                .accessibilityIdentifier("player.title")
        }
    }

    private var albumLabel: Text {
        guard let album: String = row.albumTitle else { return Text("\(row.fullTitle), vai all'album") }
        return Text("\(row.fullTitle), vai all'album \(album)")
    }

    /// At the bottom of its target, against the artist.
    private var title: some View {
        VersionedTitle.text(row.title, version: row.version, tone: Color.white.opacity(0.7))
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minWidth: 44, minHeight: PlayerLinkStyle.target, alignment: .bottom)
            .contentShape(Rectangle())
    }

    private func link(_ label: Text, action: @escaping @MainActor () -> Void) -> some View {
        Button {
            guard counts() else { return }
            action()
        } label: {
            title
        }
        .buttonStyle(PlayerLinkStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("player.title")
    }
}

/// The artist, and under it the producer if there is one: a tap opens their page; with more than one name it asks which. Plain text for a guest, whose line
/// also says why it does not play yet.
struct PlayerArtistLink: View {
    let player: PlayerModel
    let row: TrackRow
    let actions: PlayerTrackActions
    let hooks: VinylScreenHooks
    /// As for the title.
    let counts: @MainActor () -> Bool
    /// The artists to choose from: those of the track at the tap.
    @State private var choices: [TrackCredit] = []
    @State private var isChoosing: Bool = false

    var body: some View {
        if !row.isGuest, let show = hooks.onShowInLibrary, let first: TrackCredit = names.first {
            Button {
                guard counts() else { return }
                if names.count > 1 {
                    choices = names
                    isChoosing = true
                } else {
                    open(first, show: show)
                }
            } label: {
                line
            }
            .buttonStyle(PlayerLinkStyle())
            .accessibilityLabel(label(first))
            .accessibilityIdentifier("player.artist")
            .confirmationDialog("Vai all'artista", isPresented: $isChoosing, titleVisibility: .visible) {
                ForEach(choices) { (artist: TrackCredit) in
                    Button {
                        open(artist, show: show)
                    } label: {
                        Text(verbatim: artist.name)
                    }
                }
            }
        } else {
            line
                .accessibilityIdentifier("player.artist")
        }
    }

    /// Performers, then producers, each once.
    private var names: [TrackCredit] {
        return row.credits + row.producers.filter { (producer: TrackCredit) -> Bool in
            !row.credits.contains { (artist: TrackCredit) -> Bool in artist.id == producer.id }
        }
    }

    private func label(_ first: TrackCredit) -> Text {
        guard names.count > 1 || !row.producers.isEmpty else { return Text("Vai all'artista \(first.name)") }
        let spoken: String = [row.artist, PlayerArtistLine.produced(row)]
            .compactMap { (part: String?) -> String? in part }.joined(separator: ", ")
        return Text("Vai a uno degli artisti: \(spoken)")
    }

    /// At the top of its target, against the title.
    private var line: some View {
        PlayerArtistLine(player: player, row: row)
            .frame(minWidth: 44, minHeight: PlayerLinkStyle.target, alignment: .top)
            .contentShape(Rectangle())
    }

    private func open(_ artist: TrackCredit, show: @escaping @MainActor (LibraryDestination) -> Void) {
        actions.open({ try await LibraryData.artist(id: artist.id).map(LibraryDestination.artist) }, show: show)
    }
}

/// Title and artist look like text: only the press shows.
struct PlayerLinkStyle: ButtonStyle {
    /// Height of each of the two targets, points.
    static let target: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
            .animation(.easeOut(duration: MotionToken.quick), value: configuration.isPressed)
    }
}

/// The sheet and the alert of `PlayerTrackActions`.
struct PlayerTrackSheets: ViewModifier {
    @Bindable var actions: PlayerTrackActions

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.playlistRequest) { (request: PlaylistPicker.Request) in
                AddToPlaylistSheet(trackIDs: request.trackIDs)
            }
            .alert("Non riesco ad aprire questa pagina", isPresented: $actions.failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("L'album o l'artista non è disponibile adesso. Riprova.")
            }
    }
}
