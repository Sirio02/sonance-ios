import SonanceCore
import SwiftUI
import UIKit

/// The player (slice 5.0, SPEC 7.3): handle zone and top bar (drag down = reduce; "Riduci", queue position, menu
/// with the queue and the measurement tools), the disc (hand and scratch only), the title band (horizontal swipe =
/// change track), the progress bar and the transport. The measurement tools of S0.3a (HUD, "Taratura", 60 s
/// false-positive test, status lines) are in the menu: the 5.4 measurements still need them.
///
/// Also the player of the shell, through `hooks` (nil = the stand-alone full-screen cover of the Labs, always
/// active). The shell keeps this screen mounted while collapsed, so its inputs are references only (SwiftUI skips
/// its body when they are the same) and the shell's and player's state is read in small observed places:
/// `hooks.isActive` (engine attach + dials, HUD, progress timer, status, system chrome: changes at the END of
/// transitions), `ScratchDiscSlot` (`hooks.scratchDiscHidden`, the only thing that changes when a transition
/// starts), and the player's own subviews (`PlayerTitleBand`, `PlayerProgress`, `PlayerTransport`). With
/// `hooks.onReduce` set, the handle drag and "Riduci" collapse the player (a reduction GESTURE during the 60 s test
/// is only counted, it does not collapse); `hooks.onDiscSquare` receives the disc's touch square in global
/// coordinates (landing rect of the flying disc).
struct VinylScreen: View {
    let player: PlayerModel
    let lab: VinylLab
    /// The shared disc (texture + angle); a laboratory pressing picked in "Taratura" overrides the track's.
    let discModel: DiscModel
    let hooks: VinylScreenHooks?
    /// The words of the track (slice 6.4): while they are open the disc is small, on top, and takes no scratch.
    private let lyrics: LyricsModel = LyricsModel.shared

    @Environment(\.dismiss) private var dismiss
    @AppStorage("vinyl.handLead") private var handLead = -0.5
    @AppStorage("vinyl.flickThreshold") private var flickThreshold = 2.5
    @AppStorage("vinyl.flickDeceleration") private var flickDeceleration = 4.0
    @AppStorage("vinyl.releaseTime") private var releaseTime = 0.2
    @AppStorage("vinyl.predicted") private var predicted = false
    @AppStorage("vinyl.tapStrategy") private var tapStrategy: TapClassifier.Strategy = .deferred
    @AppStorage("vinyl.ioBuffer") private var ioBuffer: IOBufferChoice = .ms2_5
    @AppStorage("vinyl.discFollows") private var discFollows: DiscFollow = .audio
    /// Measurement tools (menu "Strumenti di misura"): off by default in the product player.
    @AppStorage("player.hud") private var showHUD = false
    @AppStorage("player.tools") private var showTools = false
    @State private var showTuning = false
    @State private var showQueue = false
    @State private var showSleep = false
    @State private var showEqualizer = false
    /// Info, share and "go to" of the menu (slice 5.5).
    @State private var trackActions = PlayerTrackActions()
    /// The disc's horizontal slide on a track swipe (read by `ScratchDiscSlot` only).
    @State private var slide = DiscSlide()

    init(player: PlayerModel, lab: VinylLab, discModel: DiscModel, hooks: VinylScreenHooks? = nil) {
        self.player = player
        self.lab = lab
        self.discModel = discModel
        self.hooks = hooks
    }

    private var showsSheet: Bool { showTuning || showQueue || showSleep || showEqualizer }

    /// The player is the active screen (stand-alone: always).
    private var isActive: Bool { hooks?.isActive ?? true }

    private var dials: VinylDials {
        VinylDials(
            handLead: handLead, flickThreshold: flickThreshold, flickDeceleration: flickDeceleration,
            releaseTime: releaseTime, predicted: predicted, tapStrategy: tapStrategy, ioBuffer: ioBuffer,
            discFollows: discFollows)
    }

    /// The laboratory pressing of "Taratura" (nil = the track): an override in `DiscModel`, never persisted.
    private var labFixture: Binding<PressingChoice?> {
        Binding<PressingChoice?>(
            get: { discModel.labFixture },
            set: { (choice: PressingChoice?) in discModel.setLabFixture(choice) })
    }

    /// Neutral gap between the disc's touchable square (rim + 10% of the radius) and the title band:
    /// a scratch that slips off the bottom edge is a horizontal motion and must not reach the band.
    private static let bandGap: CGFloat = 28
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
            PlayerTitleBand(player: player, lab: lab, discModel: discModel) { (swipe: TrackSwipe) in
                changeTrack(swipe)
            }
            PlayerProgress(player: player, active: isActive)
                .padding(.top, 8)
            PlayerTransport(
                player: player, showsLyrics: words, onLyrics: toggleLyrics, onSleep: { showSleep = true },
                onQueue: { showQueue = true })
                .padding(.top, 8)
                .padding(.bottom, 12)
            if showTools { status }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .background(Color.black.ignoresSafeArea())
        .background { LyricsDriver(player: player, disc: discModel, lyrics: lyrics, active: isActive) }
        .overlay { flash }
        .overlay {
            if words && lyrics.isImmersive {
                ImmersiveLyrics(player: player, disc: discModel, lyrics: lyrics)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showTuning) { tuning }
        .sheet(isPresented: $showQueue) { QueueSheet(player: player) }
        .sheet(isPresented: $showSleep) { SleepTimerSheet(player: player) }
        .sheet(isPresented: $showEqualizer) { EqualizerView(equalizer: player.equalizer, inSheet: true) }
        .modifier(PlayerTrackSheets(actions: trackActions))
        .onChange(of: showsSheet || !isActive) { _, left in
            if left { trackActions.cancelOpen() }
        }
        // Engine attach + dials (2.5 ms IO buffer) only once the player is the active screen:
        // in the shell, after the open transition completed (never during the flight).
        .onChange(of: isActive, initial: true) { _, active in
            guard active else { return }
            lab.attach(player: player)
            lab.apply(dials)
        }
        .onChange(of: dials) { _, newDials in
            if isActive { lab.apply(newDials) }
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

    /// Top zone, outside the disc: the handle and the top bar. Drag down anywhere here = reduce (SPEC 7.3).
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
                    if !testRunning { reduce() }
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

    private func reduce() {
        if let onReduce = hooks?.onReduce { onReduce() } else { dismiss() }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                lab.register(.reduction, fromButton: true)
                reduce()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())  // without it only the chevron (17x10 pt) took the touch
            }
            .accessibilityLabel(Text("Riduci"))
            .accessibilityIdentifier("player.reduce")
            Spacer()
            PlayerQueuePosition(player: player)
            Spacer()
            menu
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        // At times "Riduci" got the frame of the whole bar (seen in CI): its own container keeps the elements apart.
        .accessibilityElement(children: .contain)
    }

    private var menu: some View {
        Menu {
            Button("Coda", systemImage: "list.bullet") { showQueue = true }
            Button("Timer di spegnimento", systemImage: "moon") { showSleep = true }
            Button("Equalizzatore", systemImage: "slider.vertical.3") { showEqualizer = true }
            PlayerTrackMenu(player: player, actions: trackActions, onShowInLibrary: hooks?.onShowInLibrary,
                onShowRecord: hooks?.onShowRecord)
            PlayerRatingMenu(player: player)
            PlayerDeleteMenu(player: player, actions: trackActions, isOffered: hooks?.onShowInLibrary != nil)
            Section("Strumenti di misura") {
                Toggle("HUD", isOn: $showHUD)
                Toggle("Righe di stato", isOn: $showTools)
                Button("Taratura", systemImage: "slider.horizontal.3") { showTuning = true }
                Button(lab.isTestRunning ? "Test in corso" : "Test 60 s", systemImage: "timer") { lab.startTest() }
                    .disabled(lab.isTestRunning)
                Button("Reset misure", systemImage: "arrow.counterclockwise") { lab.resetMeasurements() }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 22, weight: .regular))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Altro"))
        .accessibilityIdentifier("player.menu")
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
                    hooks?.onDiscSquare?(square)
                }
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .accessibilityElement()
                .accessibilityLabel(Text("Vinile"))
                .accessibilityIdentifier("playerDisc")  // UI tests (not shown to the user)
                .accessibilityValue(playbackValue)
                .accessibilityHint(hint)
                .accessibilityAction(named: Text("Play o pausa")) { player.toggle() }
                .accessibilityAction(named: Text("Avanti 10 secondi")) { player.skip(by: 10) }
                .accessibilityAction(named: Text("Indietro 10 secondi")) { player.skip(by: -10) }
                // VoiceOver swipe up / down on the disc: +10 / -10 s.
                .accessibilityAdjustableAction { direction in
                    if direction == .increment {
                        player.skip(by: 10)
                    } else if direction == .decrement {
                        player.skip(by: -10)
                    }
                }
        }
        .overlay(alignment: .topLeading) {
            // Not built while the player is mounted but collapsed (no route reads, no 4 Hz timer).
            if showHUD && isActive {
                hud.padding(.leading, 8)
            }
        }
    }

    /// Measurement status ("Righe di stato"), fixed height (5 lines reserved): the disc's GeometryReader takes the
    /// leftover height, so a reflowing status (e.g. the 60 s result appearing mid-scratch) must not move the disc.
    /// While collapsed (mounted, inactive) the same reserved height without the 2 Hz timer.
    @ViewBuilder
    private var status: some View {
        if isActive {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                statusText(lab.statusText)
            }
        } else {
            statusText("")
        }
    }

    private func statusText(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(Color.white.opacity(0.8))
            .multilineTextAlignment(.center)
            .lineLimit(5, reservesSpace: true)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    /// Live measurements, polled at 4 Hz (not per frame).
    private var hud: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(lab.hudText)
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundStyle(Color.green)
                .padding(6)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
        }
        .allowsHitTesting(false)
    }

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

    // MARK: Dials

    private var tuning: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("handLead", selection: $handLead) {
                        Text("-0,5 (morbido)").tag(-0.5)
                        Text("-0,25").tag(-0.25)
                        Text("0 (più pronto)").tag(0.0)
                    }
                    Picker("Soglia flick", selection: $flickThreshold) {
                        Text("2,0x").tag(2.0)
                        Text("2,5x").tag(2.5)
                        Text("3,5x").tag(3.5)
                    }
                    Picker("Decelerazione flick", selection: $flickDeceleration) {
                        Text("2 /s").tag(2.0)
                        Text("4 /s").tag(4.0)
                        Text("8 /s").tag(8.0)
                    }
                    Picker("Rilascio", selection: $releaseTime) {
                        Text("0,1 s").tag(0.1)
                        Text("0,2 s").tag(0.2)
                        Text("0,3 s").tag(0.3)
                    }
                } header: {
                    Text("Mano sul disco")
                }
                Section {
                    Toggle("Tocchi previsti (predicted)", isOn: $predicted)
                    Picker("Tap sul disco", selection: $tapStrategy) {
                        Text("differito (proposta SPEC)").tag(TapClassifier.Strategy.deferred)
                        Text("immediato").tag(TapClassifier.Strategy.immediate)
                    }
                } header: {
                    Text("Tocco")
                }
                Section {
                    Picker("IO buffer", selection: $ioBuffer) {
                        ForEach(IOBufferChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                } header: {
                    Text("Audio")
                }
                Section {
                    Picker("Il disco segue", selection: $discFollows) {
                        ForEach(DiscFollow.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    Picker("Pressing di laboratorio", selection: labFixture) {
                        Text("brano (come il prodotto)").tag(PressingChoice?.none)
                        ForEach(PressingChoice.allCases) { choice in
                            Text(choice.label).tag(PressingChoice?.some(choice))
                        }
                    }
                } header: {
                    Text("Disco")
                } footer: {
                    Text("Solo per le misure, non salvato: le copertine sono generate dal codice (nessuna cover reale).")
                }
            }
            .navigationTitle("Taratura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { showTuning = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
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
    /// "Vai all'album / all'artista" of the menu (nil: the stand-alone player of the Labs has no library under it).
    @ObservationIgnored var onShowInLibrary: (@MainActor (LibraryDestination) -> Void)?
    /// "Vai al disco" of a track of "Scopri".
    @ObservationIgnored var onShowRecord: (@MainActor (DiscoverSummary) -> Void)?
    @ObservationIgnored var onDiscSquare: (@MainActor (CGRect) -> Void)?

    init() {}
}

/// The scratch disc with its visibility: the only view that reads `scratchDiscHidden`, so hiding
/// / showing it at a transition start does not re-evaluate `VinylScreen`'s body.
private struct ScratchDiscSlot: View {
    let lab: VinylLab
    let model: DiscModel
    let hooks: VinylScreenHooks?
    let slide: DiscSlide
    /// Width the slide travels per unit of `slide.position` (the player's width: the disc leaves the screen).
    let travel: CGFloat
    /// The lyrics are open: the hand does not reach the record.
    let locked: Bool
    /// Full-screen lyrics lie over the disc: nothing to draw.
    let covered: Bool

    var body: some View {
        let hidden = hooks?.scratchDiscHidden ?? false
        // The link stops only when the player is not the active screen (end of a close, or during
        // an open): it runs through the whole close, so a deferred hand `end` is flushed.
        let linkPaused = !(hooks?.isActive ?? true) || covered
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
