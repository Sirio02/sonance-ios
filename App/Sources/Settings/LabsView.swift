import SwiftUI

/// Impostazioni → Avanzate → Laboratori: the Phase 1 spike labs (playback, shell, vinyl,
/// Live Activity, background task). Their measurements go into the Diagnostics report.
struct LabsView: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    @AppStorage("shell.hud") private var showShellHUD = false
    @AppStorage(TiltSheenSource.enabledKey) private var tiltSheen = true
    @State private var showVinyl = false
    @State private var bgSummary = MaintenanceTask.summary

    var body: some View {
        Form {
            Section("Riproduzione (motore S0.2)") {
                Text("Coda: \(player.queueSummary)")
                Button(
                    player.isPlaying ? "Pausa (freno)" : "Riproduci (avvio)",
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                ) { player.toggle() }
                Toggle(
                    "EQ bass boost",
                    isOn: Binding(get: { player.probes.bassBoost }, set: { player.probes.setBassBoost($0) })
                )
                Button("Avvia soak 10 minuti", systemImage: "timer") { player.probes.startSoak() }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(player.probes.soakSummary)
                        .font(.caption.monospaced())
                }
            }
            Section("Shell S0.3b") {
                Toggle("HUD shell", isOn: $showShellHUD)
                Button("Reset misure shell", systemImage: "arrow.counterclockwise") {
                    shell.lab.reset()
                }
                Text(
                    "Mini-vinile: trascina o lancia verso un angolo, tocca per aprire il player,"
                        + " doppio tocco per play o pausa."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Disco 3.3") {
                Toggle("Luce radente (I-08)", isOn: $tiltSheen)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(TiltSheenSource.shared.summary)
                        .font(.caption.monospaced())
                }
                Text("Il riflesso segue l'inclinazione solo col player aperto; spegnila per misurare il costo del sensore.")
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
                Text(player.probes.liveActivityResult)
                Button("Avvia Live Activity", systemImage: "livephoto") { player.probes.startLiveActivity() }
                Button("Termina Live Activity", systemImage: "xmark.circle", role: .destructive) {
                    player.probes.endLiveActivity()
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
        }
        .miniVinylClearance()
        .navigationTitle("Laboratori")
        .onAppear { bgSummary = MaintenanceTask.summary }
        .fullScreenCover(isPresented: $showVinyl, onDismiss: vinylClosed) {
            VinylScreen(player: player, lab: vinyl, discModel: discModel)
                // A full-screen cover sits above the root overlay: mount the HUD here too.
                .overlay(alignment: .top) { DiagnosticsHUDHost(player: player) }
        }
    }

    /// C3: the scratch, latency and frame measurements live in memory; log them when the vinyl closes.
    private func vinylClosed() {
        bgSummary = MaintenanceTask.summary
        let keys = ["SCRATCH", "LAT", "FPS", "IO "]
        let lines = vinyl.reportLines.filter { line in keys.contains { line.contains($0) } }
        for line in lines { DiagLog.log("vinyl: close · \(line.trimmingCharacters(in: .whitespaces))") }
    }
}
