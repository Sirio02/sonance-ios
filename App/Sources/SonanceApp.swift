import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Spikes S0.1b (background audio, lock screen, capability probes, minimal Diagnostics), S0.2
/// (playback through the scratch engine, EQ, soak counters), S0.3a (vinyl screen: touches, latency),
/// S0.3b (shell: own tab bar, mini-vinyl, shared transition, SwiftUI overlay) and S0.5 (tag readers).
@main
struct SonanceApp: App {
    @State private var player: SpikePlayer
    @State private var vinyl: VinylLab
    @State private var tagLab: TagLab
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
        _tagLab = State(initialValue: TagLab())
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
            ShellRoot(player: player, vinyl: vinyl, discModel: disc, shell: shell, tagLab: tagLab)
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
    let tagLab: TagLab
    @AppStorage("shell.hud") private var showShellHUD = false
    @State private var report = ""
    @State private var showVinyl = false
    @State private var pickAudio = false
    private let shazamLab = ShazamLab.shared
    @State private var bgSummary = MaintenanceTask.summary

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Hello Sonance", systemImage: "opticaldisc")
                        .font(.title2.bold())
                    Text("Spike S0.1b · S0.2 · S0.3a · S0.3b · S0.5")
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
                    Toggle("HUD shell", isOn: $showShellHUD)
                    Button("Reset misure shell", systemImage: "arrow.counterclockwise") {
                        shell.lab.reset()
                        refresh()
                    }
                    Text(
                        "Mini-vinile: trascina o lancia verso un angolo, tocca per aprire il player,"
                            + " doppio tocco per play o pausa."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Tag S0.5") {
                    Button("Esegui prova tag", systemImage: "tag") { tagLab.runProbe() }
                        .disabled(tagLab.isBusy)
                    Button("Analizza ultimo file ricevuto", systemImage: "doc.text.magnifyingglass") {
                        tagLab.analyzeReceived()
                    }
                    .disabled(tagLab.isBusy)
                    Text(
                        "La prova usa file sintetici. L'analisi mostra solo sì/no per campo, mai valori né nomi."
                            + " Condividi un file, premi Analizza, poi il successivo: si tengono gli ultimi 6."
                            + " Il testo finisce anche nel report."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(tagLab.displayText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Section("Riconoscimento S0.6") {
                    Button("Scegli file audio e riconosci", systemImage: "shazam.logo") { pickAudio = true }
                        .disabled(shazamLab.isBusy)
                    Text(
                        "Scegli più file (anche una cartella intera). Si fanno almeno \(ShazamLab.minimumRequests)"
                            + " richieste, ripetendo i file a punti diversi se sono meno. I nomi restano qui;"
                            + " nel report vanno solo i conteggi."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(shazamLab.displayText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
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
            .fileImporter(isPresented: $pickAudio, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { shazamLab.run(urls: urls) }
            }
            .fullScreenCover(isPresented: $showVinyl, onDismiss: { refresh() }) {
                VinylScreen(player: player, lab: vinyl, discModel: discModel)
            }
        }
    }

    private func refresh() {
        report = DiagnosticsReport.make(player: player, vinyl: vinyl, shell: shell, tagLab: tagLab)
        bgSummary = MaintenanceTask.summary
    }
}
