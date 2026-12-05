import SwiftUI
import UIKit

/// Spikes S0.1b (background audio, lock screen, capability probes, minimal Diagnostics), S0.2
/// (playback through the scratch engine, EQ, soak counters), S0.3a (vinyl screen: touches, latency)
/// and S0.3b (shell: own tab bar, mini-vinyl, shared transition, two overlay variants).
@main
struct SonanceApp: App {
    @State private var player: SpikePlayer
    @State private var vinyl: VinylLab
    /// The one disc (S0.3b): texture and angle shared by every disc surface.
    @State private var disc: DiscModel
    @State private var shell: ShellModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let spikePlayer = SpikePlayer()
        let lab = VinylLab()
        let discModel = DiscModel(lab: lab)
        _player = State(initialValue: spikePlayer)
        _vinyl = State(initialValue: lab)
        _disc = State(initialValue: discModel)
        _shell = State(initialValue: ShellModel(player: spikePlayer, vinyl: lab, disc: discModel))
        MaintenanceTask.register()
        MetricsSubscriber.shared.start()
        DiagLog.log("launch state=\(Self.launchState)")
    }

    /// "background" here means the system launched the app without the user, e.g. for a BGProcessingTask.
    private static var launchState: String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }

    var body: some Scene {
        WindowGroup {
            ShellRoot(player: player, vinyl: vinyl, discModel: disc, shell: shell)
                .onOpenURL { url in
                    player.received(SpikeStorage.receive(url))
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: player.scenePhaseChanged(toBackground: true)
            case .active: player.scenePhaseChanged(toBackground: false)
            default: break
            }
        }
    }
}

/// The Impostazioni tab: the spike form (playback, soak, vinyl, Live Activity, background task,
/// Diagnostics) plus the S0.3b shell controls.
struct SpikeView: View {
    let player: SpikePlayer
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    @AppStorage("shell.overlay") private var overlayVariant: OverlayVariant = .swiftUI
    @AppStorage("shell.hud") private var showShellHUD = false
    @State private var report = ""
    @State private var showVinyl = false
    @State private var bgSummary = MaintenanceTask.summary

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Hello Sonance", systemImage: "opticaldisc")
                        .font(.title2.bold())
                    Text("Spike S0.1b · S0.2 · S0.3a · S0.3b")
                        .foregroundStyle(.secondary)
                }
                Section("Riproduzione (motore S0.2)") {
                    Text("Fonte: \(player.sourceLabel)")
                    Button(
                        player.isPlaying ? "Pausa (freno)" : "Riproduci (avvio)",
                        systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                    ) { player.toggle() }
                    Toggle(
                        "EQ bass boost",
                        isOn: Binding(get: { player.bassBoost }, set: { player.setBassBoost($0) })
                    )
                    Button("Avvia soak 10 minuti", systemImage: "timer") { player.startSoak() }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(player.soakSummary)
                            .font(.caption.monospaced())
                    }
                }
                Section("Shell S0.3b") {
                    Picker("Overlay", selection: $overlayVariant) {
                        ForEach(OverlayVariant.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    Toggle("HUD shell", isOn: $showShellHUD)
                    Button("Reset misure shell", systemImage: "arrow.counterclockwise") {
                        shell.lab.reset()
                        refresh()
                    }
                    Text(
                        "Mini-vinile: trascina o lancia verso un angolo, tocca per aprire il player"
                            + " (play o pausa: nel player o con VoiceOver)."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Vinile S0.3a") {
                    Button("Apri il vinile", systemImage: "opticaldisc") { showVinyl = true }
                    Text("Tocchi, latenza, gesti, pressing. Le misure finiscono nel report.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Live Activity") {
                    Text(player.liveActivityResult)
                    Button("Avvia Live Activity", systemImage: "livephoto") { player.startLiveActivity() }
                    Button("Termina Live Activity", systemImage: "xmark.circle", role: .destructive) {
                        player.endLiveActivity()
                    }
                }
                Section("Background task") {
                    Text(bgSummary)
                        .font(.footnote)
                    Button("Pianifica BGProcessingTask", systemImage: "clock.arrow.circlepath") {
                        MaintenanceTask.submit()
                        bgSummary = MaintenanceTask.summary
                    }
                }
                if let file = player.lastReceived {
                    Section("Ultimo file ricevuto") {
                        Text(file.summary)
                    }
                }
                Section("Diagnostica") {
                    Button("Aggiorna report", systemImage: "arrow.clockwise") { refresh() }
                    ShareLink("Condividi report", item: report)
                    Text(report)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Sonance")
            .onAppear { refresh() }
            .fullScreenCover(isPresented: $showVinyl, onDismiss: { refresh() }) {
                VinylScreen(player: player, lab: vinyl, discModel: discModel)
            }
        }
    }

    private func refresh() {
        report = DiagnosticsReport.make(player: player, vinyl: vinyl, shell: shell)
        bgSummary = MaintenanceTask.summary
    }
}
