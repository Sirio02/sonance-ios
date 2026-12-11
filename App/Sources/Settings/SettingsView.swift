import SonanceCore
import SonanceDiagnostics
import SwiftUI

/// The Impostazioni tab: signing countdown and reminder, app info, and Avanzate (diagnostics, spike labs).
struct SettingsView: View {
    let player: SpikePlayer
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    private let diagnostics = DiagnosticsCenter.shared
    private let themeStore = ThemeStore.shared

    var body: some View {
        NavigationStack {
            Form {
                Section("Firma") {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        SigningRow(countdown: diagnostics.countdown(now: context.date))
                    }
                    Button("Ricordamelo un giorno prima", systemImage: "bell") {
                        Task { await diagnostics.requestReminder() }
                    }
                    Text(diagnostics.reminderStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Aspetto") {
                    Picker("Tema", selection: Bindable(themeStore).name) {
                        ForEach(ThemeName.allCases, id: \.self) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    Text("Aura prende il colore dalla copertina del disco.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                MetadataSection()
                BackupSettingsSection()
                Section("Informazioni") {
                    LabeledContent("Versione", value: "\(DiagnosticsCenter.version) (\(DiagnosticsCenter.build))")
                    Text("Metadati: MusicBrainz, iTunes Search · Copertine: Cover Art Archive")
                        .font(.footnote)
                        .foregroundStyle(themeStore.colors.textSecondary)
                }
                Section {
                    NavigationLink("Avanzate") {
                        AdvancedView(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
                    }
                    .accessibilityIdentifier("settings.advanced")
                }
            }
            .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(themeStore.colors.background)
            .navigationTitle("Impostazioni")
        }
    }
}

/// "Metadati online" (ADR 0031 #7): the global switch and one per source, all on by default. Turning one on asks the
/// recognizer to look at waiting tracks again.
private struct MetadataSection: View {
    @AppStorage(RecognitionSettings.onlineKey) private var online: Bool = true
    @AppStorage(RecognitionSettings.musicBrainzKey) private var musicBrainz: Bool = true
    @AppStorage(RecognitionSettings.iTunesKey) private var iTunes: Bool = true
    @AppStorage(RecognitionSettings.coverArtKey) private var coverArt: Bool = true

    var body: some View {
        Section {
            Toggle("Cerca online", isOn: $online)
                .accessibilityIdentifier("metadata.online")
            Toggle("MusicBrainz (riconoscimento)", isOn: $musicBrainz)
                .disabled(!online)
                .accessibilityIdentifier("metadata.musicbrainz")
            Toggle("iTunes (verifica)", isOn: $iTunes)
                .disabled(!online)
                .accessibilityIdentifier("metadata.itunes")
            Toggle("Cover Art Archive (copertine)", isOn: $coverArt)
                .disabled(!online)
                .accessibilityIdentifier("metadata.coverart")
        } header: {
            Text("Metadati online")
        } footer: {
            Text("Sonance invia solo artista, titolo e durata, mai nomi di file o dati tuoi.")
        }
        .onChange(of: online) { (_: Bool, isOn: Bool) in if isOn { RecognitionCoordinator.shared.kick() } }
        .onChange(of: musicBrainz) { (_: Bool, isOn: Bool) in if isOn { RecognitionCoordinator.shared.kick() } }
        .onChange(of: iTunes) { (_: Bool, isOn: Bool) in if isOn { RecognitionCoordinator.shared.kick() } }
        .onChange(of: coverArt) { (_: Bool, isOn: Bool) in if isOn { RecognitionCoordinator.shared.kick() } }
    }
}

/// Days and hours left on the free signature; orange in the last 3 days, red in the last 24 hours.
/// The theme has no warning tokens, so the system orange/red stay (they adapt to light and dark).
private struct SigningRow: View {
    let countdown: SigningCountdown

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .foregroundStyle(color)
                .font(.headline)
            if let expiration = countdown.expiration {
                Text("Scade \(expiration.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if countdown.level == .soon || countdown.level == .urgent || countdown.level == .expired {
                Text("Collega l'iPhone al PC e reinstalla con Sideloadly (guida: docs/SIDELOAD_WINDOWS.md).")
                    .font(.footnote)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: LocalizedStringKey {
        guard let parts = countdown.daysAndHours else { return "Scadenza della firma sconosciuta" }
        switch countdown.level {
        case .expired: return "Firma scaduta"
        case .urgent: return "La firma scade tra \(parts.hours) h"
        default: return "Firma valida ancora \(parts.days) g \(parts.hours) h"
        }
    }

    private var symbol: String {
        switch countdown.level {
        case .ok: "checkmark.seal"
        case .soon: "clock.badge.exclamationmark"
        case .urgent, .expired: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch countdown.level {
        case .ok, .unknown: .primary
        case .soon: .orange
        case .urgent, .expired: .red
        }
    }
}

/// Impostazioni → Avanzate (SPEC 16.1): the HUD switch, the shareable report and log, the spike labs.
struct AdvancedView: View {
    let player: SpikePlayer
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    @Bindable private var diagnostics = DiagnosticsCenter.shared
    @State private var report = ""
    @State private var confirmCrash = false

    var body: some View {
        Form {
            Section("Diagnostica") {
                Toggle("HUD prestazioni", isOn: $diagnostics.hudEnabled)
                Text("Frame, memoria, buffer audio e callback in sovrimpressione. Spento non misura nulla.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                NavigationLink("Corpus reale (SPEC 19 #5)") { RealCorpusView() }
                    .accessibilityIdentifier("corpus.link")
                Button("Aggiorna report", systemImage: "arrow.clockwise") { refresh() }
                ShareLink("Condividi report", item: report)
                ShareLink("Condividi file di log", item: DiagLog.fileURL)
                Text(report)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            Section("Prova uscita anomala") {
                Button(
                    "Chiudi l'app come un crash", systemImage: "bolt.trianglebadge.exclamationmark", role: .destructive
                ) {
                    confirmCrash = true
                }
                Text("Serve a verificare il marcatore (al prossimo avvio il report dice «ANOMALA») e se MetricKit consegna il report del crash. Riapri l'app subito dopo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Laboratori") {
                NavigationLink("Laboratori degli spike") {
                    LabsView(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
                }
                Text("Prove della Fase 1: riproduzione, shell, vinile, Live Activity, background.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Avanzate")
        .onAppear { refresh() }
        .confirmationDialog("Chiudere l'app come un crash?", isPresented: $confirmCrash, titleVisibility: .visible) {
            Button("Chiudi ora", role: .destructive) {
                DiagLog.log("diag: deliberate crash test")
                DiagLog.flush()
                fatalError("Deliberate crash test (Impostazioni → Avanzate)")
            }
        }
    }

    private func refresh() {
        DiagLog.flush()
        report = DiagnosticsReport.make(player: player, vinyl: vinyl, shell: shell)
    }
}
