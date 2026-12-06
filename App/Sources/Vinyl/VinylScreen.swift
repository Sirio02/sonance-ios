import SonanceCore
import SwiftUI

/// Spike S0.3a screen: handle zone (drag down = reduction), the disc (hand and scratch only),
/// title band (horizontal swipe = track change), buttons for every gesture, the 60 s
/// false-positive test, a live HUD and the dials ("Taratura").
///
/// S0.3b: also the player of the shell, through `hooks` (nil = the stand-alone full-screen
/// cover, always active). The shell keeps this screen mounted while collapsed, so its inputs are
/// references only (SwiftUI skips its body when they are the same) and the shell's state is read
/// in small observed places: `hooks.isActive` (engine attach + dials, HUD, status, system chrome:
/// changes at the END of transitions) and `ScratchDiscSlot` (`hooks.scratchDiscHidden`, the only
/// thing that changes when a transition starts). With `hooks.onReduce` set, the handle drag,
/// "Riduci" and "Chiudi" collapse the player (a reduction GESTURE during the 60 s test is only
/// counted, it does not collapse); `hooks.onDiscSquare` receives the disc's touch square in
/// global coordinates (landing rect of the flying disc).
struct VinylScreen: View {
    let player: SpikePlayer
    let lab: VinylLab
    /// The shared disc (texture + angle); the pressing picked in "Taratura" is pushed into it.
    let discModel: DiscModel
    let hooks: VinylScreenHooks?

    @Environment(\.dismiss) private var dismiss
    @AppStorage("vinyl.handLead") private var handLead = -0.5
    @AppStorage("vinyl.flickThreshold") private var flickThreshold = 2.5
    @AppStorage("vinyl.flickDeceleration") private var flickDeceleration = 4.0
    @AppStorage("vinyl.releaseTime") private var releaseTime = 0.2
    @AppStorage("vinyl.predicted") private var predicted = false
    @AppStorage("vinyl.tapStrategy") private var tapStrategy: TapClassifier.Strategy = .deferred
    @AppStorage("vinyl.ioBuffer") private var ioBuffer: IOBufferChoice = .ms2_5
    @AppStorage("vinyl.discFollows") private var discFollows: DiscFollow = .audio
    @AppStorage("vinyl.pressing") private var pressing: PressingChoice = .vivid
    @AppStorage("vinyl.hud") private var showHUD = true
    @State private var showTuning = false

    init(player: SpikePlayer, lab: VinylLab, discModel: DiscModel, hooks: VinylScreenHooks? = nil) {
        self.player = player
        self.lab = lab
        self.discModel = discModel
        self.hooks = hooks
    }

    /// The player is the active screen (stand-alone: always).
    private var isActive: Bool { hooks?.isActive ?? true }

    private var dials: VinylDials {
        VinylDials(
            handLead: handLead, flickThreshold: flickThreshold, flickDeceleration: flickDeceleration,
            releaseTime: releaseTime, predicted: predicted, tapStrategy: tapStrategy, ioBuffer: ioBuffer,
            discFollows: discFollows, pressing: pressing)
    }

    /// Neutral gap between the disc's touchable square (rim + 10% of the radius) and the title band:
    /// a scratch that slips off the bottom edge is a horizontal motion and must not reach the band.
    private static let bandGap: CGFloat = 28
    /// Gap between the top bar and the disc's square: with the rim margin (~16 pt) the rim sits
    /// about 28 pt below the buttons.
    private static let topGap: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            handleZone
            topBar
            neutralGap(Self.topGap)
            disc
            neutralGap(Self.bandGap)
            titleBand
            controls
            status
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .overlay { flash }
        .sheet(isPresented: $showTuning) { tuning }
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
        .onChange(of: pressing, initial: true) { _, newPressing in
            discModel.setPressing(newPressing)
        }
        .defersSystemGestures(on: isActive ? .vertical : [])
        .persistentSystemOverlays(isActive ? .hidden : .automatic)
        .statusBarHidden(isActive)
    }

    // MARK: Zones

    /// Top handle, outside the disc: drag down = "riduzione" (spike: counter + flash only).
    private var handleZone: some View {
        VStack(spacing: 6) {
            Capsule()
                .fill(Color.white.opacity(0.5))
                .frame(width: 44, height: 5)
            Text("Trascina giù qui per ridurre")
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let translation = value.translation
                if translation.height > 50 && translation.height > abs(translation.width) {
                    let testRunning = lab.isTestRunning
                    lab.register(.reduction, fromButton: false)
                    // During the 60 s test a reduction gesture is a false positive: counted only.
                    if !testRunning { hooks?.onReduce?() }
                }
            }
        )
        .accessibilityHidden(true)  // the "Riduci" button is the accessible alternative
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button("Chiudi", systemImage: "xmark") {
                if let reduce = hooks?.onReduce { reduce() } else { dismiss() }
            }
            Spacer()
            Button(showHUD ? "Nascondi HUD" : "Mostra HUD", systemImage: "gauge.with.dots.needle.33percent") {
                showHUD.toggle()
            }
            Button("Taratura", systemImage: "slider.horizontal.3") { showTuning = true }
        }
        .labelStyle(.titleAndIcon)
        .font(.footnote)
        .buttonStyle(.bordered)
        .tint(.white)
        .controlSize(.large)
        .frame(minHeight: 44)
        .padding(.horizontal, 12)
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
    private var disc: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // Out of the modifier chain: keeps the type checker fast.
            let playbackValue: Text = player.isPlaying ? Text("in riproduzione") : Text("in pausa")
            ScratchDiscSlot(lab: lab, model: discModel, hooks: hooks)
                .frame(width: side, height: side)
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
                .accessibilityHint(Text("Trascina in cerchio per lo scratch, tocca per play o pausa"))
                .accessibilityAction(named: Text("Play o pausa")) { lab.togglePlayback() }
                .accessibilityAction(named: Text("Avanti 10 secondi")) { lab.skip(by: 10) }
                .accessibilityAction(named: Text("Indietro 10 secondi")) { lab.skip(by: -10) }
                // VoiceOver swipe up / down on the disc: +10 / -10 s.
                .accessibilityAdjustableAction { direction in
                    if direction == .increment {
                        lab.skip(by: 10)
                    } else if direction == .decrement {
                        lab.skip(by: -10)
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

    /// Title band, outside the disc: horizontal swipe = "cambio brano" (spike: counter + flash only).
    private var titleBand: some View {
        VStack(spacing: 2) {
            Text("Brano di prova · Sonance")
                .font(.headline)
            Text("Scorri qui in orizzontale per cambiare brano")
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Color.white.opacity(0.06))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let translation = value.translation
                if abs(translation.width) > 60 && abs(translation.width) > 1.5 * abs(translation.height) {
                    lab.register(.trackChange, fromButton: false)
                }
            }
        )
        .accessibilityHidden(true)  // the "Brano successivo" button is the accessible alternative
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(
                    player.isPlaying ? "Pausa" : "Play",
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                ) { player.toggle() }
                Button(lab.isTestRunning ? "Test in corso" : "Test 60 s", systemImage: "timer") {
                    lab.startTest()
                }
                .disabled(lab.isTestRunning)
                Button("Reset misure", systemImage: "arrow.counterclockwise") { lab.resetMeasurements() }
            }
            HStack(spacing: 8) {
                Button("Riduci", systemImage: "chevron.down") {
                    lab.register(.reduction, fromButton: true)
                    hooks?.onReduce?()
                }
                Button("Brano successivo", systemImage: "forward.fill") {
                    lab.register(.trackChange, fromButton: true)
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.footnote)
        .buttonStyle(.bordered)
        .tint(.white)
        .controlSize(.large)
        .padding(.top, 8)
    }

    /// Fixed height (5 lines reserved): the disc's GeometryReader takes the leftover height, so a
    /// reflowing status (e.g. the 60 s result appearing mid-scratch) must not move the disc.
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
                    Picker("Pressing", selection: $pressing) {
                        ForEach(PressingChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                } header: {
                    Text("Disco")
                } footer: {
                    Text("Le copertine sono generate dal codice (nessuna cover reale).")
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
    @ObservationIgnored var onDiscSquare: (@MainActor (CGRect) -> Void)?

    init() {}
}

/// The scratch disc with its visibility: the only view that reads `scratchDiscHidden`, so hiding
/// / showing it at a transition start does not re-evaluate `VinylScreen`'s body.
private struct ScratchDiscSlot: View {
    let lab: VinylLab
    let model: DiscModel
    let hooks: VinylScreenHooks?

    var body: some View {
        let hidden = hooks?.scratchDiscHidden ?? false
        // The link stops only when the player is not the active screen (end of a close, or during
        // an open): it runs through the whole close, so a deferred hand `end` is flushed.
        let linkPaused = !(hooks?.isActive ?? true)
        ScratchDiscView(lab: lab, model: model, suspended: hidden, linkPaused: linkPaused)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
    }
}
