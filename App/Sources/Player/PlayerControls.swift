import QuartzCore
import SonanceCore
import SwiftUI
import UIKit

/// Title band under the disc (SPEC 7.3): title and artist of the current track; a horizontal swipe here, outside the
/// disc, changes track (left = next, right = previous; `TrackSwipeClassifier`: never while a hand is on the disc or
/// right after it lifted, SPEC 19 #1). The change itself (and the disc's slide) is `onTrackSwipe`'s. With an empty
/// queue: "Niente in riproduzione" and the library shuffle. Reads the player in its own body, so a track change
/// re-renders only this band.
struct PlayerTitleBand: View {
    let player: PlayerModel
    let lab: VinylLab
    let discModel: DiscModel
    let onTrackSwipe: @MainActor (TrackSwipe) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let row: TrackRow = player.nowPlaying {
                HStack(spacing: 4) {
                    PlayerSpeedBadge(player: player)
                    titles(row)
                    if row.isGuest {
                        // The heart's place, as `PlayerSpeedBadge`: the title stays in the middle.
                        if !typeSize.isAccessibilitySize { Color.clear.frame(width: 44, height: 44) }
                    } else {
                        LikeButton(trackID: row.id)
                    }
                }
                .padding(.horizontal, 12)
            } else if player.hasQueue {
                ProgressView()
                    .tint(.white)
            } else {
                VStack(spacing: 8) {
                    Text("Niente in riproduzione")
                        .font(.headline)
                    Button("Riproduci in shuffle", systemImage: "shuffle") {
                        Task { await player.shuffleLibrary() }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .accessibilityIdentifier("player.shuffleLibrary")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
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
        )
    }

    private func titles(_ row: TrackRow) -> some View {
        VStack(spacing: 2) {
            Text(row.title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            PlayerArtistLine(player: player, row: row)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.title")
    }
}

/// The heart beside the title: filled when the track is liked.
private struct LikeButton: View {
    let trackID: Int64
    /// Taps only: a track change must not tick.
    @State private var taps: Int = 0

    var body: some View {
        let liked: Bool = TrackRatings.shared.isLiked(trackID)
        Button {
            taps &+= 1
            TrackRatings.shared.toggleLike(trackID)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: taps)
        .accessibilityLabel(Text("Mi piace"))
        .accessibilityValue(liked ? Text("attivo") : Text("spento"))
        .accessibilityIdentifier("player.like")
    }
}

/// Progress bar with scrub (SPEC 7.3): drag anywhere on the track, a time bubble follows the finger, a haptic tick
/// every 10 s crossed; the seek happens on release. Elapsed and remaining time below. VoiceOver: one adjustable
/// element (±10 s). Refreshed twice a second while the player is the active screen only.
struct PlayerProgress: View {
    let player: PlayerModel
    let active: Bool

    @State private var scrubFraction: Double?
    @State private var tick: Int = 0

    private static let trackHeight: CGFloat = 4
    private static let tickSeconds: Double = 10

    var body: some View {
        if active {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                content(time: player.currentTime, duration: player.currentDuration)
            }
        } else {
            content(time: 0, duration: 0)
        }
    }

    private func content(time: Double, duration: Double) -> some View {
        let fraction: Double = scrubFraction ?? (duration > 0 ? min(max(time / duration, 0), 1) : 0)
        let shown: Double = scrubFraction.map { (f: Double) -> Double in f * duration } ?? time
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                let width: CGFloat = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.25))
                        .frame(height: Self.trackHeight)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(width * CGFloat(fraction), Self.trackHeight), height: Self.trackHeight)
                    Circle()
                        .fill(Color.white)
                        .frame(width: scrubFraction == nil ? 12 : 20, height: scrubFraction == nil ? 12 : 20)
                        .offset(x: width * CGFloat(fraction) - (scrubFraction == nil ? 6 : 10))
                    if scrubFraction != nil {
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
                .gesture(scrub(width: width, duration: duration))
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
        .sensoryFeedback(.selection, trigger: tick)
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

    private func scrub(width: CGFloat, duration: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0, duration > 0 else { return }
                let fraction: Double = Double(min(max(value.location.x / width, 0), 1))
                let newTick: Int = Int(fraction * duration / Self.tickSeconds)
                if let old: Double = scrubFraction, Int(old * duration / Self.tickSeconds) != newTick { tick &+= 1 }
                scrubFraction = fraction
            }
            .onEnded { _ in
                if let fraction: Double = scrubFraction, duration > 0 { player.seek(to: fraction * duration) }
                scrubFraction = nil
            }
    }
}

/// Transport (SPEC 7.3): −10 s · previous · play/pause · next · +10 s, then shuffle · repeat · sleep timer · output
/// (AirPlay, also with an empty queue) · lyrics · queue. Every target is at least 44 pt; the active modes are marked by a filled
/// pill and by their VoiceOver value.
struct PlayerTransport: View {
    let player: PlayerModel
    let showsLyrics: Bool
    let onLyrics: @MainActor () -> Void
    let onSleep: @MainActor () -> Void
    let onQueue: @MainActor () -> Void
    /// Six pills and their gaps fit a 375 pt wide screen.
    private static let pillWidth: CGFloat = 48
    /// Marks an active AirPlay output. The player is black in every theme, so always the accent made for a dark page.
    private static let activeOutput: Color = ThemeColors(Themes.notte).accent

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                symbolButton("gobackward.10", label: "Indietro 10 secondi", size: 22, id: "player.back10") {
                    player.skip(by: -10)
                }
                symbolButton("backward.fill", label: "Brano precedente", size: 26, id: "player.previous") {
                    player.previous()
                }
                playButton
                symbolButton("forward.fill", label: "Brano successivo", size: 26, id: "player.next") {
                    player.next()
                }
                symbolButton("goforward.10", label: "Avanti 10 secondi", size: 22, id: "player.forward10") {
                    player.skip(by: 10)
                }
            }
            .disabled(!player.hasQueue)
            HStack(spacing: 10) {
                modeButton(
                    "shuffle", label: "Shuffle", on: player.queue.isShuffled,
                    value: player.queue.isShuffled ? String(localized: "attivo") : String(localized: "spento"), id: "player.shuffle"
                ) {
                    player.setShuffle(!player.queue.isShuffled)
                }
                modeButton(
                    player.queue.repeatMode == .one ? "repeat.1" : "repeat", label: "Ripeti",
                    on: player.queue.repeatMode != .off, value: repeatValue, id: "player.repeat"
                ) {
                    player.cycleRepeat()
                }
                modeButton(
                    player.sleep.isActive ? "moon.fill" : "moon", label: "Timer di spegnimento",
                    on: player.sleep.isActive,
                    value: player.sleep.isActive ? String(localized: "attivo") : String(localized: "spento"),
                    id: "player.sleep"
                ) {
                    onSleep()
                }
                RoutePickerButton(active: Self.activeOutput)
                    .frame(width: Self.pillWidth, height: 44)
                    .background(Color.white.opacity(0.12), in: Capsule())
                modeButton(
                    "quote.bubble", label: "Testo", on: showsLyrics,
                    value: showsLyrics ? String(localized: "attivo") : String(localized: "spento"), id: "player.lyrics"
                ) {
                    onLyrics()
                }
                // No text for a guest; open lyrics can always be closed.
                .disabled(!showsLyrics && player.nowPlaying?.isGuest == true)
                .opacity(!showsLyrics && player.nowPlaying?.isGuest == true ? 0.4 : 1)
                modeButton("list.bullet", label: "Coda", on: false, value: nil, id: "player.queue") {
                    onQueue()
                }
            }
        }
        .foregroundStyle(Color.white)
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
            Image(systemName: player.wantsSound ? "pause.fill" : "play.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(width: 68, height: 68)
                .background(Color.white, in: Circle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(player.wantsSound ? Text("Pausa") : Text("Play"))
        .accessibilityIdentifier("player.playPause")
    }

    private func symbolButton(
        _ symbol: String, label: LocalizedStringKey, size: CGFloat, id: String, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }

    private func modeButton(
        _ symbol: String, label: LocalizedStringKey, on: Bool, value: String?, id: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: Self.pillWidth, height: 44)
                .background(on ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!player.hasQueue)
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
