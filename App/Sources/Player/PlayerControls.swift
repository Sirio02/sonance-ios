import QuartzCore
import SonanceCore
import SwiftUI
import UIKit

/// Title band under the disc (SPEC 7.3): "Aggiungi a playlist", title and artist of the current track (links to their pages),
/// the heart. A horizontal swipe here, outside the disc, changes track (left = next, right = previous;
/// `TrackSwipeClassifier`: never while a hand is on the disc or right after it lifted, SPEC 19 #1); it wins over the buttons
/// under the finger. The change itself (and the disc's slide) is `onTrackSwipe`'s. With an empty queue: "Niente in
/// riproduzione" and the library shuffle. Reads the player in its own body, so a track change re-renders only this band.
struct PlayerTitleBand: View {
    let player: PlayerModel
    let lab: VinylLab
    let discModel: DiscModel
    let actions: PlayerTrackActions
    let hooks: VinylScreenHooks
    let onTrackSwipe: @MainActor (TrackSwipe) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    /// The two targets of title and artist with their gap.
    private static let height: CGFloat = 2 * PlayerLinkStyle.target + 2
    /// The top of the band is room for the title's target only: a swipe that starts there is a hand that missed the disc.
    static let quietTop: CGFloat = 12

    var body: some View {
        Group {
            if let row: TrackRow = player.nowPlaying {
                trackRow(row)
            } else if player.hasQueue {
                ProgressView()
                    .tint(.white)
            } else {
                VStack(spacing: 8) {
                    Text("Niente in riproduzione")
                        .font(.headline)
                    Button("Riproduci in shuffle", glyph: .shuffle) {
                        Task { await player.shuffleLibrary() }
                    }
                    .buttonStyle(LibraryButtonStyle(prominent: false, fillsWidth: false))
                    .accessibilityIdentifier("player.shuffleLibrary")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 12).onEnded { (value: DragGesture.Value) in swiped(value) }
        )
    }

    private func trackRow(_ row: TrackRow) -> some View {
        HStack(spacing: 4) {
            if row.isGuest {
                emptyPlace
            } else {
                GlyphButton(.addToList, label: "Aggiungi a playlist") {
                    guard tapCounts() else { return }
                    actions.addToPlaylist(row)
                }
                    .foregroundStyle(theme.accent)
                    .accessibilityIdentifier("player.addToPlaylist")
            }
            VStack(spacing: 2) {
                PlayerTitleLink(player: player, row: row, actions: actions, hooks: hooks, counts: tapCounts)
                PlayerArtistLink(player: player, row: row, actions: actions, hooks: hooks, counts: tapCounts)
            }
            .frame(maxWidth: .infinity)
            if row.isGuest {
                emptyPlace
            } else {
                LikeButton(trackID: row.id)
                    .id(row.id)  // another track: another heart, nothing to animate
            }
        }
        .padding(.horizontal, 12)
    }

    /// A guest has no playlists and no heart: their places keep the title in the middle, but the largest texts need the width.
    @ViewBuilder
    private var emptyPlace: some View {
        if !typeSize.isAccessibilitySize {
            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
    }

    /// A hand that scratches may rest on the band under the disc and lift without moving. A tap that leaves the player or
    /// covers it counts only as a swipe does: no hand on the disc, none lifted just now, no 60 s test running (SPEC 19 #1).
    private func tapCounts() -> Bool {
        return !discModel.isHandNear && !lab.isTestRunning
    }

    private func swiped(_ value: DragGesture.Value) {
        guard value.startLocation.y >= Self.quietTop else { return }
        let lifted: Double? = discModel.lastGestureEndedAt.map { (end: Double) -> Double in
            CACurrentMediaTime() - end
        }
        let swipe: TrackSwipe? = TrackSwipeClassifier.classify(
            translationX: Double(value.translation.width), translationY: Double(value.translation.height),
            velocityX: Double(value.velocity.width), handOnDisc: discModel.isGestureActive,
            secondsSinceHandLifted: lifted)
        guard let swipe else { return }
        let testRunning: Bool = lab.isTestRunning
        lab.register(.trackChange, fromButton: false)
        // During the 60 s test a track-change gesture is a false positive: counted only.
        guard !testRunning else { return }
        onTrackSwipe(swipe)
    }
}

/// The heart beside the title: filled when the track is liked.
private struct LikeButton: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        let liked: Bool = TrackRatings.shared.isLiked(trackID)
        Button {
            Haptics.like()
            TrackRatings.shared.toggleLike(trackID)
        } label: {
            HeartMark(liked: liked, size: 26, emptyColor: theme.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Mi piace"))
        .accessibilityValue(liked ? Text("attivo") : Text("spento"))
        .accessibilityIdentifier("player.like")
    }
}

/// Progress bar with scrub (SPEC 7.3): drag anywhere on the track, a time bubble follows the finger, a haptic tick
/// every 10 s crossed; the seek happens on release. Elapsed and remaining time below. VoiceOver: one adjustable
/// element (±10 s). Refreshed twice a second while the player is the active screen only. A scrub that does not end with a
/// release (a call takes the touch, the player closes) or that finds another track on the disc is called off: no seek.
struct PlayerProgress: View {
    let player: PlayerModel
    let active: Bool

    /// A finger on the bar: the entry that was on the disc when it landed, and where it is now.
    private struct Scrub {
        let entryID: UInt64?
        let fraction: Double
    }

    /// Kept until the finger lifts, also when its entry has left the disc: that finger does not scrub the next track.
    @State private var scrub: Scrub? = nil
    /// Goes back to false by itself when the system takes the touch, which never ends the gesture.
    @GestureState private var fingerDown = false

    private static let tickSeconds: Double = 10

    var body: some View {
        // A real container, which stays when its content changes: `onChange` on a bare `if` would start again with it.
        VStack(spacing: 0) {
            if active {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    content(time: player.currentTime, duration: player.currentDuration)
                }
            } else {
                content(time: 0, duration: 0)
            }
        }
        .onChange(of: fingerDown) { (_: Bool, isDown: Bool) in
            // After a release `onEnded` has already taken it.
            if !isDown { scrub = nil }
        }
        .onChange(of: active) { (_: Bool, isActive: Bool) in
            if !isActive { scrub = nil }
        }
    }

    /// Where the finger is, as long as the track it landed on is on the disc.
    private var scrubFraction: Double? {
        guard let scrub, scrub.entryID == player.queue.current?.entryID else { return nil }
        return scrub.fraction
    }

    private func content(time: Double, duration: Double) -> some View {
        let scrubbed: Double? = scrubFraction
        let fraction: Double = scrubbed ?? (duration > 0 ? min(max(time / duration, 0), 1) : 0)
        let shown: Double = scrubbed.map { (f: Double) -> Double in f * duration } ?? time
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                let width: CGFloat = geometry.size.width
                ZStack(alignment: .leading) {
                    PlayerProgressLine(fraction: fraction, width: width, isScrubbing: scrubbed != nil)
                    if scrubbed != nil {
                        Text(PlayerTime.text(shown))
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white, in: Capsule())
                            .fixedSize()
                            .offset(x: min(max(width * CGFloat(fraction) - 24, 0), max(width - 56, 0)), y: -28)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(scrubGesture(width: width, duration: duration))
            }
            .frame(height: 32)
            HStack {
                Text(PlayerTime.text(shown))
                Spacer()
                Text("-" + PlayerTime.text(max(duration - shown, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.7))
        }
        .padding(.horizontal, 24)
        .accessibilityElement()
        .accessibilityLabel(Text("Posizione nel brano"))
        .accessibilityValue(Text("\(PlayerTime.spoken(time)) di \(PlayerTime.spoken(duration))"))
        .accessibilityAdjustableAction { direction in
            if direction == .increment {
                player.skip(by: 10)
            } else if direction == .decrement {
                player.skip(by: -10)
            }
        }
        .accessibilityIdentifier("player.progress")
    }

    private func scrubGesture(width: CGFloat, duration: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($fingerDown) { (_: DragGesture.Value, down: inout Bool, _: inout Transaction) in down = true }
            .onChanged { (value: DragGesture.Value) in
                guard width > 0, duration > 0 else { return }
                let fraction: Double = Double(min(max(value.location.x / width, 0), 1))
                guard let current: Scrub = scrub else {
                    scrub = Scrub(entryID: player.queue.current?.entryID, fraction: fraction)
                    return
                }
                guard let old: Double = scrubFraction else { return }  // another track: called off
                if Int(old * duration / Self.tickSeconds) != Int(fraction * duration / Self.tickSeconds) {
                    Haptics.tick()
                }
                scrub = Scrub(entryID: current.entryID, fraction: fraction)
            }
            .onEnded { (_: DragGesture.Value) in
                if let fraction: Double = scrubFraction, duration > 0 { player.seek(to: fraction * duration) }
                scrub = nil
            }
    }
}

/// Transport (SPEC 7.3): previous · play/pause · next, then shuffle · repeat · sleep timer · output
/// (AirPlay, also with an empty queue) · lyrics · queue. Every target is at least 44 pt; the active modes are marked by a filled
/// circle and by their VoiceOver value. Every sign is in the colour of the record on the disc (ADR 0068 #7); on a filled
/// circle it is the ink.
struct PlayerTransport: View {
    let player: PlayerModel
    let showsLyrics: Bool
    let onLyrics: @MainActor () -> Void
    let onSleep: @MainActor () -> Void
    let onQueue: @MainActor () -> Void
    @Environment(\.theme) private var theme
    /// Six pills and their gaps fit a 375 pt wide screen.
    private static let pillWidth: CGFloat = 48

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 28) {
                transportButton(.previous, label: "Brano precedente", id: "player.previous") {
                    player.previous()
                }
                playButton
                transportButton(.next, label: "Brano successivo", id: "player.next") {
                    player.next()
                }
            }
            .disabled(!player.hasQueue)
            HStack(spacing: 10) {
                modeButton(
                    .shuffle, circle: 1, label: "Casuale", on: player.queue.isShuffled,
                    value: player.queue.isShuffled ? String(localized: "attivo") : String(localized: "spento"), id: "player.shuffle"
                ) {
                    player.setShuffle(!player.queue.isShuffled)
                }
                modeButton(
                    player.queue.repeatMode == .one ? .repeatOne : .repeatAll, circle: 2, label: "Ripeti",
                    on: player.queue.repeatMode != .off, value: repeatValue, id: "player.repeat"
                ) {
                    player.cycleRepeat()
                }
                modeButton(
                    player.sleep.isActive ? .timerRunning : .timer, circle: 0, label: "Timer di spegnimento",
                    on: player.sleep.isActive,
                    value: player.sleep.isActive ? String(localized: "attivo") : String(localized: "spento"),
                    id: "player.sleep"
                ) {
                    onSleep()
                }
                OutputPill(player: player, circle: 1, width: Self.pillWidth)
                // No text for a guest or with an empty queue; open lyrics can always be closed.
                modeButton(
                    .lyrics, circle: 2, label: "Testo", on: showsLyrics,
                    value: showsLyrics ? String(localized: "attivo") : String(localized: "spento"), id: "player.lyrics",
                    worksWithoutQueue: showsLyrics
                ) {
                    onLyrics()
                }
                .disabled(!showsLyrics && player.nowPlaying?.isGuest == true)
                .opacity(!showsLyrics && player.nowPlaying?.isGuest == true ? 0.4 : 1)
                modeButton(.queue, circle: 0, label: "Coda", on: false, value: nil, id: "player.queue") {
                    onQueue()
                }
            }
        }
        .foregroundStyle(theme.accent)
    }

    private var repeatValue: String {
        switch player.queue.repeatMode {
        case .off: return String(localized: "spento")
        case .all: return String(localized: "tutti")
        case .one: return String(localized: "uno")
        }
    }

    private var playButton: some View {
        Button {
            player.toggle()
        } label: {
            GlyphView(player.wantsSound ? .pause : .play, size: 40)
                .foregroundStyle(theme.onAccent)
                .frame(width: 68, height: 68)
                .background(theme.accent, in: HandCircle(variant: 0, points: 68))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.wantsSound ? Text("Pausa") : Text("Play"))
        .accessibilityIdentifier("player.playPause")
    }

    private func transportButton(
        _ glyph: Glyph, label: LocalizedStringKey, id: String, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            GlyphView(glyph, size: 36)
                .frame(width: 68, height: 68)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }

    private func modeButton(
        _ glyph: Glyph, circle: Int, label: LocalizedStringKey, on: Bool, value: String?, id: String,
        worksWithoutQueue: Bool = false, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            GlyphView(glyph)
                .foregroundStyle(on ? theme.onAccent : theme.accent)
                .frame(width: Self.pillWidth, height: 44)
                .background(on ? theme.accent : Color.white.opacity(0.12), in: HandCircle(variant: circle, points: 44))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!player.hasQueue && !worksWithoutQueue)
        .accessibilityLabel(Text(label))
        .accessibilityValue(value.map { (text: String) -> Text in Text(text) } ?? Text(""))
        .accessibilityIdentifier(id)
    }
}

/// Times of the player: "3:07", "1:02:03"; spoken as "3 minuti 7 secondi" by the system formatter.
enum PlayerTime {
    static func text(_ seconds: Double) -> String {
        let total: Int = max(0, Int(seconds.isFinite ? seconds : 0))
        let hours: Int = total / 3600
        let minutes: Int = (total % 3600) / 60
        let rest: Int = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", minutes, rest)
    }

    static func spoken(_ seconds: Double) -> String {
        let total: Int = max(0, Int(seconds.isFinite ? seconds : 0))
        let formatter: DateComponentsFormatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = total >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        return formatter.string(from: TimeInterval(total)) ?? text(seconds)
    }
}
