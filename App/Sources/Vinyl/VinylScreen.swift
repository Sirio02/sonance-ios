import SonanceCore
import SwiftUI
import UIKit

/// The player (slice 5.0, SPEC 7.3): handle zone and top bar (drag down = reduce; "Riduci", queue position), the disc (hand
/// and scratch only), the title band (links to album and artist, horizontal swipe = change track), the progress bar and
/// the transport. No menu since slice 10.5: every action has its own place.
///
/// It is the player of the shell through `hooks`. The shell keeps this screen mounted
/// while collapsed, so its inputs are references only (SwiftUI skips its body when they are the same) and the shell's
/// and player's state is read in small observed places: `hooks.isActive` (engine attach, progress timer, system
/// chrome: changes at the END of transitions), `ScratchDiscSlot` (`hooks.scratchDiscHidden`, the only thing that changes when a transition
/// starts), and the player's own subviews (`PlayerTitleBand`, `PlayerProgress`, `PlayerTransport`).
/// The handle drag and "Riduci" collapse the player through `hooks.onReduce` (a reduction GESTURE during the 60 s test
/// is only counted, it does not collapse); `hooks.onDiscSquare` receives the disc's touch square in global
/// coordinates (landing rect of the flying disc).
struct VinylScreen: View {
    let player: PlayerModel
    let lab: VinylLab
    /// The shared disc (texture + angle).
    let discModel: DiscModel
    let hooks: VinylScreenHooks
    /// The words of the track (slice 6.4): while they are open the disc is small, on top, and takes no scratch.
    private let lyrics: LyricsModel = LyricsModel.shared

    @State private var showQueue = false
    @State private var showSleep = false
    /// The four signs of the sound are out of their door (ADR 0068).
    @State private var soundOpen = false
    /// Where title, artist and "Aggiungi a playlist" lead.
    @State private var trackActions = PlayerTrackActions()
    /// The disc's horizontal slide on a track swipe (read by `ScratchDiscSlot` only).
    @State private var slide = DiscSlide()

    init(player: PlayerModel, lab: VinylLab, discModel: DiscModel, hooks: VinylScreenHooks) {
        self.player = player
        self.lab = lab
        self.discModel = discModel
        self.hooks = hooks
    }

    private var showsSheet: Bool { showQueue || showSleep }

    /// The player is the active screen.
    private var isActive: Bool { hooks.isActive }

    /// Neutral gap between the disc's touchable square (rim + 10% of the radius) and the title band:
    /// a scratch that slips off the bottom edge is a horizontal motion and must not reach the band. 28 pt with the band's own
    /// quiet top.
    private static let bandGap: CGFloat = 28 - PlayerTitleBand.quietTop
    /// Gap between the top bar and the disc's square: with the rim margin (~16 pt) the rim sits
    /// about 28 pt below the buttons.
    private static let topGap: CGFloat = 12
    /// The disc's square above the open lyrics.
    private static let lyricsDiscSide: CGFloat = 132

    var body: some View {
        let words: Bool = lyrics.isOpen
        VStack(spacing: 0) {
            handleZone
            neutralGap(words ? 0 : Self.topGap)
            disc(small: words)
                .frame(height: words ? Self.lyricsDiscSide : nil)
                .overlay {
                    if words { LyricsTools(player: player, lyrics: lyrics) }
                }
            if words {
                LyricsPane(player: player, disc: discModel, lyrics: lyrics, immersive: false)
                    .transition(.opacity)
            }
            neutralGap(words ? 4 : Self.bandGap)
            PlayerTitleBand(
                player: player, lab: lab, discModel: discModel, actions: trackActions, hooks: hooks
            ) { (swipe: TrackSwipe) in
                changeTrack(swipe)
            }
            PlayerProgress(player: player, active: isActive)
            PlayerTransport(
                player: player, showsLyrics: words, onLyrics: toggleLyrics, onSleep: { showSleep = true },
                onQueue: { showQueue = true })
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .coordinateSpace(.named(PlayerSound.space))
        // Under the flash and the full-screen words, over everything else: a touch outside the signs lets them back in.
        .overlayPreferenceValue(SoundSignsFrameKey.self) { (signs: CGRect) in
            PlayerSoundScrim(isOpen: soundOpen, hole: signs) { closeSound() }
        }
        .background { PlayerBackdrop() }
        .background { LyricsDriver(player: player, disc: discModel, lyrics: lyrics, active: isActive) }
        .overlay { flash }
        .overlay {
            if words && lyrics.isImmersive {
                ImmersiveLyrics(player: player, disc: discModel, lyrics: lyrics)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showQueue) { QueueSheet(player: player) }
        .sheet(isPresented: $showSleep) { SleepTimerSheet(player: player) }
        .modifier(PlayerTrackSheets(actions: trackActions))
        .onChange(of: showsSheet || !isActive) { _, left in
            if left {
                trackActions.cancelOpen()
                soundOpen = false
            }
        }
        // Engine attach only once the player is the active screen: in the shell, after the open transition completed
        // (never during the flight).
        .onChange(of: isActive, initial: true) { _, active in
            guard active else { return }
            lab.attach(player: player)
        }
        .defersSystemGestures(on: isActive ? .vertical : [])
        .persistentSystemOverlays(isActive ? .hidden : .automatic)
        .statusBarHidden(isActive)
    }

    /// The disc shrinks to the top and the words take its place; with Reduce Motion the two just change.
    private func toggleLyrics() {
        if UIAccessibility.isReduceMotionEnabled {
            lyrics.toggle()
        } else {
            withAnimation(.smooth(duration: 0.35)) { lyrics.toggle() }
        }
    }

    // MARK: Zones

    /// Top zone, outside the disc: the handle and the top bar. Drag down anywhere here = reduce (SPEC 7.3), but not with a
    /// hand on the disc nor right after it lifted: a second finger must not close the player in the middle of a scratch.
    private var handleZone: some View {
        VStack(spacing: 4) {
            Capsule()
                .fill(Color.white.opacity(0.5))
                .frame(width: 44, height: 5)
                .padding(.top, 6)
                .accessibilityHidden(true)  // "Riduci" is the accessible alternative
            topBar
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let translation = value.translation
                if translation.height > 50 && translation.height > abs(translation.width) {
                    let testRunning = lab.isTestRunning
                    lab.register(.reduction, fromButton: false)
                    // During the 60 s test a reduction gesture is a false positive: counted only.
                    if !testRunning && !discModel.isHandNear { reduce() }
                }
            }
        )
    }

    /// Track swipe (SPEC 7.3, slice 5.2): the audio changes at once; the disc slides out on the swipe's side with its
    /// pressing (the new texture is held back meanwhile), jumps to the other side off screen, takes the new pressing
    /// without a fade and slides in. Reduce Motion, or a swipe during a slide: no slide (the pressing changes as with
    /// the buttons: `DiscModel`'s fade, immediate with Reduce Motion).
    private func changeTrack(_ swipe: TrackSwipe) {
        let perform: @MainActor () -> Bool = {
            swipe == .next ? player.next() : player.previous()
        }
        guard !UIAccessibility.isReduceMotionEnabled, !slide.isSliding else {
            _ = perform()
            return
        }
        // Held BEFORE the change: a prepared texture may be applied synchronously from the cache.
        discModel.holdTextureChanges()
        // No slide when the entry stays (end of the queue, a restart from 0): it would look like a change.
        guard perform() else {
            discModel.releaseTextureChanges()
            return
        }
        // Next: the disc leaves to the left, with the finger.
        slide.run(toward: swipe == .next ? -1 : 1, releasing: discModel)
    }

    private func closeSound() {
        withAnimation(PlayerSound.motion(reduced: UIAccessibility.isReduceMotionEnabled)) { soundOpen = false }
    }

    private func reduce() {
        soundOpen = false
        hooks.onReduce?()
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                lab.register(.reduction, fromButton: true)
                reduce()
            } label: {
                PlayerAccentGlyph(glyph: .chevronDown, size: 28)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())  // without it only the chevron (17x10 pt) took the touch
            }
            .accessibilityLabel(Text("Riduci"))
            .accessibilityIdentifier("player.reduce")
            Spacer()
            // It gives its place to the signs of the sound while they are out.
            PlayerQueuePosition(player: player)
                .opacity(soundOpen ? 0 : 1)
                .accessibilityHidden(soundOpen)
            Spacer()
            // As wide as "Riduci": the position stays in the middle. "Suono" stands here.
            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .trailing) { PlayerSoundCorner(player: player, lab: lab, discModel: discModel, isOpen: $soundOpen) }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        // At times "Riduci" got the frame of the whole bar (seen in CI): its own container keeps the elements apart.
        .accessibilityElement(children: .contain)
    }

    /// No gestures, not hit-testable: touches here reach neither the disc nor the zones around it.
    private func neutralGap(_ height: CGFloat) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The disc: only the hand and the scratch (a short tap = play/pause, SPEC 7.3). The square is
    /// the touchable area: the drawn disc is `1 / (1 + rimHitTolerance)` of it, centred, so the
    /// rim margin is inside the view (no padding: on a 393 pt wide screen the square may span the
    /// full width, the drawn disc keeps ~18 pt side margins).
    /// `small` (lyrics open): no hand on the record, a tap is still play/pause.
    private func disc(small: Bool) -> some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // Out of the modifier chain: keeps the type checker fast.
            let playbackValue: Text = player.playbackValue
            let hint: Text = small
                ? Text("Tocca per play o pausa") : Text("Trascina in cerchio per lo scratch, tocca per play o pausa")
            ScratchDiscSlot(
                lab: lab, model: discModel, hooks: hooks, slide: slide, travel: geometry.size.width, locked: small,
                covered: lyrics.isImmersive
            )
                .frame(width: side, height: side)
                .overlay {
                    // Just outside the rim, in the margin of the touch square.
                    GuestWaitRing(player: player)
                        .frame(width: ScratchTouchView.drawnDiscDiameter(forSide: side) + 12)
                        .allowsHitTesting(false)
                }
                .overlay {
                    if small {
                        Color.clear
                            .contentShape(Circle())
                            .onTapGesture { player.toggle() }
                    }
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { square in
                    hooks.onDiscSquare?(square)
                }
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .accessibilityElement()
                .accessibilityLabel(Text("Vinile"))
                .accessibilityIdentifier("playerDisc")  // UI tests (not shown to the user)
                .accessibilityValue(playbackValue)
                .accessibilityHint(hint)
                .accessibilityAction(named: Text("Play o pausa")) { player.toggle() }
                // VoiceOver swipe up / down on the disc: +10 / -10 s.
                .accessibilityAdjustableAction { direction in
                    if direction == .increment {
                        player.skip(by: 10)
                    } else if direction == .decrement {
                        player.skip(by: -10)
                    }
                }
        }
    }

    /// What the 60 s scratch of the self-test takes for a reduction or a track change.
    @ViewBuilder
    private var flash: some View {
        if let message = lab.flashMessage {
            Text(message)
                .font(.title2.bold())
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color.orange.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
                .allowsHitTesting(false)
        }
    }
}

/// The app's ink behind the player. Its own view: the screen does not read the theme, so a new record does not re-render it.
private struct PlayerBackdrop: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.background
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// What the shell gives the player screen (S0.3b). Observed fields are read in small places only,
/// so a change re-renders those, not the whole screen.
@MainActor
@Observable
final class VinylScreenHooks {
    /// The player is the active screen: from the end of an open to the end of a close.
    var isActive = false
    /// The scratch disc is hidden and suspended (the flying disc stands in for it).
    var scratchDiscHidden = true
    @ObservationIgnored var onReduce: (@MainActor () -> Void)?
    /// A tap on the title or on the artist (nil: no library under the player).
    @ObservationIgnored var onShowInLibrary: (@MainActor (LibraryDestination) -> Void)?
    /// A tap on the title of a track of "Scopri".
    @ObservationIgnored var onShowRecord: (@MainActor (DiscoverSummary) -> Void)?
    @ObservationIgnored var onDiscSquare: (@MainActor (CGRect) -> Void)?

    init() {}
}

/// The scratch disc with its visibility: the only view that reads `scratchDiscHidden`, so hiding
/// / showing it at a transition start does not re-evaluate `VinylScreen`'s body.
private struct ScratchDiscSlot: View {
    let lab: VinylLab
    let model: DiscModel
    let hooks: VinylScreenHooks
    let slide: DiscSlide
    /// Width the slide travels per unit of `slide.position` (the player's width: the disc leaves the screen).
    let travel: CGFloat
    /// The lyrics are open: the hand does not reach the record.
    let locked: Bool
    /// Full-screen lyrics lie over the disc: nothing to draw.
    let covered: Bool

    var body: some View {
        let hidden = hooks.scratchDiscHidden
        // The link stops only when the player is not the active screen (end of a close, or during
        // an open): it runs through the whole close, so a deferred hand `end` is flushed.
        let linkPaused = !hooks.isActive || covered
        // A render-time offset only: the square reported to the shell (landing rect) never moves with the slide.
        ScratchDiscView(lab: lab, model: model, suspended: hidden || locked, linkPaused: linkPaused)
            .opacity(hidden ? 0 : 1)
            .offset(x: slide.position * travel)
            .allowsHitTesting(!hidden && !locked && !slide.isSliding)
    }
}

/// The disc's slide on a track swipe (slice 5.2): `position` in player widths (-1 = off to the left), animated by
/// `VinylScreen.changeTrack`; no touches on the disc while it slides.
@MainActor
@Observable
final class DiscSlide {
    var position: CGFloat = 0
    var isSliding = false

    /// Out: accelerating, short (the audio has already changed). In: a soft spring, so the whole slide stays
    /// under half a second.
    static let outDuration: Double = 0.16
    static let inDuration: Double = 0.3
    static let inBounce: Double = 0.12
    /// Delay between the off-screen jump and the slide in (one 60 Hz frame).
    static let jumpFrame: Double = 0.017

    init() {}

    /// Slides the disc out toward `side` (-1 left, 1 right), then in from the other side; `model`'s texture changes
    /// (held by the caller) are released while the disc is off screen.
    func run(toward side: CGFloat, releasing model: DiscModel) {
        isSliding = true
        withAnimation(.easeIn(duration: Self.outDuration), completionCriteria: .logicallyComplete) {
            position = side
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.slideIn(from: -side, model: model) }
        }
    }

    /// Off screen: jump to the other side, show the held texture (no fade), and one frame later slide in.
    private func slideIn(from side: CGFloat, model: DiscModel) {
        var jump = Transaction()
        jump.disablesAnimations = true
        withTransaction(jump) { position = side }
        model.releaseTextureChanges()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.jumpFrame))
            guard let self else { return }
            withAnimation(
                .spring(duration: Self.inDuration, bounce: Self.inBounce), completionCriteria: .logicallyComplete
            ) {
                self.position = 0
            } completion: { [weak self] in
                MainActor.assumeIsolated { self?.isSliding = false }
            }
        }
    }
}

/// "Brano 3 di 40" in the top bar (its own view: reads the queue position).
private struct PlayerQueuePosition: View {
    let player: PlayerModel

    var body: some View {
        Group {
            if let position = player.queuePosition {
                Text("Brano \(position.index) di \(position.count)")
                    .font(.footnote.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text("Sonance")
                    .font(.footnote)
            }
        }
        .foregroundStyle(Color.white.opacity(0.7))
        // Secondary line between two icon buttons: at the accessibility sizes it would crowd them (QA, screenshot 72).
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
