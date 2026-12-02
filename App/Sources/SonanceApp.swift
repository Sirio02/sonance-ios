import SwiftUI
import UIKit

/// Spikes S0.1b (background audio, lock screen, capability probes, minimal Diagnostics) and S0.2
/// (playback through the scratch engine, EQ, soak counters).
@main
struct SonanceApp: App {
    @State private var player = SpikePlayer()
    @Environment(\.scenePhase) private var scenePhase

    init() {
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
            SpikeView(player: player)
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

struct SpikeView: View {
    let player: SpikePlayer
    @State private var report = ""
    @State private var bgSummary = MaintenanceTask.summary

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Hello Sonance", systemImage: "opticaldisc")
                        .font(.title2.bold())
                    Text("Spike S0.1b · S0.2")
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
        }
    }

    private func refresh() {
        report = DiagnosticsReport.make(player: player)
        bgSummary = MaintenanceTask.summary
    }
}
