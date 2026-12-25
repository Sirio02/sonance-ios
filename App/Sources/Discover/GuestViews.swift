import Observation
import SonanceCore
import SwiftUI

/// Where "Scopri" must go, asked from outside its pages: the player's menu, "Pesca un altro disco".
@MainActor
@Observable
final class DiscoverRouter {
    static let shared: DiscoverRouter = DiscoverRouter()

    /// The page of a record: `DiscoverTab` opens it and clears the request.
    var requestedRecord: DiscoverSummary?
    /// Grows at every request: back to the first page, and another record.
    private(set) var draws: Int = 0

    func drawAnother() { draws &+= 1 }

    /// The album a record became: `ShellRoot` shows it in Libreria and clears the request.
    var requestedAlbum: AlbumTile?

    func openAlbum(_ id: Int64) {
        Task { requestedAlbum = try? await LibraryData.album(id: id) }
    }
}

/// The words about a guest that is not here yet.
@MainActor
enum GuestText {
    /// nil when there is nothing to say. `hasRetry`: a "Riprova" button is next to it; in the player that is "Play".
    static func status(_ state: GuestState, hasRetry: Bool = false) -> String? {
        switch state {
        case .ready: return nil
        case .gone: return String(localized: "Questo brano non è più nell'archivio.")
        case .refused where hasRetry: return String(localized: "L'archivio non risponde.")
        case .refused: return String(localized: "L'archivio non risponde. Tocca play per riprovare.")
        case .absent: return String(localized: "Scarico il brano…")
        case .arriving(let fraction, let isLate):
            if !Connectivity.shared.isOnline { return String(localized: "Sei offline: il brano parte quando torna la rete.") }
            if isLate { return String(localized: "L'archivio è lento: il brano non è ancora partito.") }
            guard let fraction: Double = fraction else { return String(localized: "Scarico il brano…") }
            return String(localized: "Scarico il brano… \(percent(fraction))")
        }
    }

    static func percent(_ fraction: Double) -> String {
        return fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// How much of a track is here: an arc that grows, or a short one that turns while nothing is known (still with Reduce
/// Motion). Decorative: the words next to it say the same.
struct GuestProgressRing: View {
    let fraction: Double?
    let color: Color
    let lineWidth: CGFloat
    @State private var isTurning: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.25), lineWidth: lineWidth)
            if let fraction: Double = fraction {
                Circle()
                    .trim(from: 0, to: min(max(fraction, 0.02), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.2), value: fraction)
            } else {
                Circle()
                    .trim(from: 0, to: 0.2)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(isTurning ? 270 : -90))
                    .animation(
                        reduceMotion ? nil : .linear(duration: 1.4).repeatForever(autoreverses: false), value: isTurning)
                    .onAppear { isTurning = !reduceMotion }
                    .onDisappear { isTurning = false }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The ring around the disc of the player while it waits for its track. It reads the player by itself: a step of the
/// download draws only this.
struct GuestWaitRing: View {
    let player: PlayerModel
    /// The player is black in every theme: the accent made for a dark page.
    private static let color: Color = ThemeColors(Themes.notte).accent

    var body: some View {
        if let id: Int64 = player.awaitedGuestID, case .arriving(let fraction, _) = player.guests.state(of: id) {
            GuestProgressRing(fraction: fraction, color: GuestWaitRing.color, lineWidth: 5)
        }
    }
}

/// Under the title, in the artist's place: the artist, or why the guest does not play yet.
struct PlayerArtistLine: View {
    let player: PlayerModel
    let row: TrackRow
    @Environment(\.dynamicTypeSize) private var typeSize

    private var status: String? {
        guard let id: Int64 = player.awaitedGuestID, id == row.id else { return nil }
        return GuestText.status(player.guests.state(of: id))
    }

    var body: some View {
        let waiting: String? = status
        Text(verbatim: waiting ?? row.artist ?? String(localized: "Artista sconosciuto"))
            .font(.subheadline)
            .foregroundStyle(Color.white.opacity(0.7))
            .lineLimit(waiting == nil ? 1 : typeSize.isAccessibilitySize ? 4 : 2)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
    }
}

/// "in riproduzione", "in pausa", or that the track is on its way: the value VoiceOver reads on every disc.
extension PlayerModel {
    var playbackValue: Text {
        if let id: Int64 = awaitedGuestID { return Text(verbatim: GuestText.status(guests.state(of: id)) ?? "") }
        return isPlaying ? Text("in riproduzione") : Text("in pausa")
    }
}

// MARK: - The page of a record

/// What a tap on the page of a record does.
@MainActor
enum GuestListening {
    /// The track on the disc: play or pause. The one asked for: give it up. Any other: the record from there.
    static func tap(_ record: DiscoverRecord, at index: Int) {
        let player: PlayerModel = PlayerModel.shared
        let rows: [TrackRow] = player.guests.rows(of: record)
        guard rows.indices.contains(index) else { return }
        // A record that is in the library plays from there, with its listens and likes; what is already on the disc goes on.
        let own: [TrackRow] = libraryRows(of: record)
        if !own.isEmpty, !isOnDisc(rows[index].id) {
            if player.nowPlaying?.id == own[index].id { player.toggle() } else { player.play(own, startAt: index) }
            return
        }
        player.guests.prepareLook(of: record)  // the folder may have been emptied since the page opened
        if player.guestRequest?.trackID != rows[index].id, player.nowPlaying?.id == rows[index].id {
            player.toggle()
        } else {
            player.playGuests(rows, startAt: index)
        }
    }

    /// The library's tracks of a record, when it has them all; empty otherwise.
    static func libraryRows(of record: DiscoverRecord) -> [TrackRow] {
        let rows: [TrackRow] = DiscoverKeeper.shared.libraryRows(of: record).compactMap { (row: TrackRow?) -> TrackRow? in row }
        return rows.count == record.tracks.count ? rows : []
    }

    /// The IDs the page goes by, a place each: the library's track, or the guest while it is the one on the disc.
    static func shownIDs(_ record: DiscoverRecord, guests: [Int64]) -> [Int64] {
        let own: [TrackRow] = libraryRows(of: record)
        guard own.count == guests.count else { return guests }
        return zip(guests, own).map { (guest: Int64, row: TrackRow) -> Int64 in isOnDisc(guest) ? guest : row.id }
    }

    private static func isOnDisc(_ id: Int64) -> Bool {
        let player: PlayerModel = PlayerModel.shared
        return player.guestRequest?.trackID == id || player.nowPlaying?.id == id
    }

    /// The track of this record the user waits for, on the disc or behind the music that plays.
    static func awaited(among trackIDs: [Int64]) -> Int64? {
        let player: PlayerModel = PlayerModel.shared
        if let request: PlayerModel.GuestRequest = player.guestRequest {
            return trackIDs.contains(request.trackID) ? request.trackID : nil
        }
        guard let id: Int64 = player.awaitedGuestID, trackIDs.contains(id) else { return nil }
        return id
    }
}

/// "Ascolta", and why the music has not started yet.
struct GuestListenCard: View {
    let record: DiscoverRecord
    let trackIDs: [Int64]
    @Environment(\.theme) private var theme

    var body: some View {
        let awaited: Int64? = GuestListening.awaited(among: trackIDs)
        VStack(spacing: 10) {
            button(awaited)
            if let id: Int64 = awaited { waiting(id) }
        }
        .frame(maxWidth: .infinity)
    }

    /// The place of the record the button plays: the track on the disc, else the first.
    private var index: Int {
        let player: PlayerModel = PlayerModel.shared
        let candidates: [Int64] = [player.guestRequest?.trackID, player.nowPlaying?.id].compactMap { (id: Int64?) -> Int64? in id }
        for id: Int64 in candidates {
            if let index: Int = trackIDs.firstIndex(of: id) { return index }
        }
        return 0
    }

    private var isRequested: Bool {
        guard let request: PlayerModel.GuestRequest = PlayerModel.shared.guestRequest else { return false }
        return trackIDs.contains(request.trackID)
    }

    private var isSounding: Bool {
        let player: PlayerModel = PlayerModel.shared
        guard let id: Int64 = player.nowPlaying?.id else { return false }
        return player.wantsSound && trackIDs.contains(id)
    }

    private func button(_ awaited: Int64?) -> some View {
        let title: LocalizedStringKey = isRequested ? "Annulla" : isSounding ? "Pausa" : "Ascolta"
        let symbol: String = isRequested ? "xmark" : isSounding ? "pause.fill" : "play.fill"
        return Button {
            GuestListening.tap(record, at: index)
        } label: {
            HStack(spacing: 10) {
                if let id: Int64 = awaited, case .arriving(let fraction, _) = GuestShelf.shared.state(of: id) {
                    GuestProgressRing(fraction: fraction, color: theme.accent, lineWidth: 3)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: symbol)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(theme.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(theme.accent)
        .disabled(trackIDs.allSatisfy { (id: Int64) -> Bool in GuestShelf.shared.isGone(id) })
        .accessibilityIdentifier("discover.listen")
    }

    @ViewBuilder
    private func waiting(_ id: Int64) -> some View {
        let state: GuestState = GuestShelf.shared.state(of: id)
        if let text: String = GuestText.status(state, hasRetry: true) {
            Text(verbatim: text)
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("discover.listen.status")
        }
        if isRequested, state != .refused {
            Text("Intanto la tua musica continua.")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        if state == .refused {
            CardButton(title: "Riprova") { PlayerModel.shared.retryGuest(id) }
                .accessibilityIdentifier("discover.listen.retry")
        }
        if isSlow(state) {
            CardButton(title: "Pesca un altro disco") {
                PlayerModel.shared.holdGuests()
                DiscoverRouter.shared.drawAnother()
            }
            .accessibilityIdentifier("discover.listen.another")
        }
    }

    private func isSlow(_ state: GuestState) -> Bool {
        switch state {
        case .refused: return true
        case .arriving(_, let isLate): return isLate
        case .absent, .ready, .gone: return false
        }
    }
}

/// The number of a track; the loudspeaker of the one on the disc; the ring of the one on its way.
struct GuestNumber: View {
    let trackID: Int64
    let number: Int
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if GuestListening.awaited(among: [trackID]) != nil,
                case .arriving(let fraction, _) = GuestShelf.shared.state(of: trackID) {
                GuestProgressRing(fraction: fraction, color: theme.accent, lineWidth: 2)
                    .frame(width: 16, height: 16)
            } else if PlayingMark.isCurrent(trackID) {
                Image(systemName: PlayingMark.symbol)
                    .font(.footnote)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
            } else {
                Text(verbatim: String(number))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(minWidth: 24, alignment: .leading)
    }
}
