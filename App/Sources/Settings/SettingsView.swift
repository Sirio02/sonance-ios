import SonanceCore
import SonanceDiagnostics
import SwiftUI
import UIKit

/// The pages Impostazioni pushes by value. The statistics go on to album and artist pages (`LibraryDestination`), so their
/// stack must not mix the two kinds of link.
enum SettingsPage: Hashable {
    case statistics
}

/// The Impostazioni tab: the statistics, signing countdown and reminder, app info, and Avanzate (diagnostics, spike labs).
struct SettingsView: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let discModel: DiscModel
    let shell: ShellModel
    private let diagnostics = DiagnosticsCenter.shared
    private let themeStore = ThemeStore.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink(value: SettingsPage.statistics) {
                        Label("Statistiche", systemImage: "chart.bar.fill")
                    }
                    .accessibilityIdentifier("settings.statistics")
                }
                Section {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        SigningRow(countdown: diagnostics.countdown(now: context.date))
                    }
                    Button("Ricordamelo un giorno prima", systemImage: "bell") {
                        Task { await diagnostics.requestReminder() }
                    }
                    Text(diagnostics.reminderStatus)
                        .font(.footnote)
                        .secondaryText()
                } header: {
                    Text("Firma").secondaryText()
                }
                Section {
                    Picker("Tema", selection: Bindable(themeStore).name) {
                        ForEach(ThemeName.allCases, id: \.self) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    Text("Aura prende il colore dalla copertina del disco.")
                        .font(.footnote)
                        .secondaryText()
                } header: {
                    Text("Aspetto").secondaryText()
                }
                LanguageSection()
                TurntableSection(discModel: discModel, player: player)
                MiniPlayerSection(shell: shell)
                SoundSection(
                    equalizer: player.equalizer, onCrossfadeChange: { player.applyCrossfade() },
                    onEvenVolumeChange: { player.applyEvenVolume() })
                LockScreenSection(player: player)
                MetadataSection()
                BackupSettingsSection()
                Section {
                    NavigationLink("Spazio") { StorageView() }
                        .accessibilityIdentifier("settings.storage")
                }
                Section {
                    LabeledContent("Versione", value: "\(DiagnosticsCenter.version) (\(DiagnosticsCenter.build))")
                    NavigationLink("Fonti e licenze") { CreditsView() }
                        .accessibilityIdentifier("settings.credits")
                } header: {
                    Text("Informazioni").secondaryText()
                }
                Section {
                    NavigationLink("Avanzate") {
                        AdvancedView(player: player, vinyl: vinyl, discModel: discModel, shell: shell)
                    }
                    .accessibilityIdentifier("settings.advanced")
                }
            }
            .miniVinylClearance()
            .scrollContentBackground(.hidden)
            .background(themeStore.colors.background)
            .navigationTitle("Impostazioni")
            .navigationDestination(for: SettingsPage.self) { (page: SettingsPage) in
                switch page {
                case .statistics: StatisticsView()
                }
            }
            .libraryDestinations()
        }
    }
}

/// "Lingua" (slice 7.5): iOS keeps the language of each app in its own settings; the app restarts when it changes.
private struct LanguageSection: View {
    @Environment(\.openURL) private var openURL

    private var current: String {
        let code: String = Bundle.main.preferredLocalizations.first ?? "it"
        return (Locale.current.localizedString(forLanguageCode: code) ?? code).localizedCapitalized
    }

    var body: some View {
        Section {
            Button {
                if let url: URL = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                LabeledContent("Lingua", value: current)
            }
            .accessibilityHint(Text("Apre le impostazioni di iOS"))
            .accessibilityIdentifier("settings.language")
        } footer: {
            Text("Si sceglie nelle impostazioni di iOS, alla voce Lingua di Sonance.")
                .secondaryText()
        }
    }
}

/// "Schermata di blocco" (slice 5.3a): previous / next or ±10 s beside the play button.
private struct LockScreenSection: View {
    let player: PlayerModel
    @AppStorage(LockScreenButtons.key) private var buttons: LockScreenButtons = .tracks

    var body: some View {
        Section {
            Picker("Pulsanti", selection: $buttons) {
                Text("Brani").tag(LockScreenButtons.tracks)
                Text("±10 secondi").tag(LockScreenButtons.seconds)
            }
            .accessibilityIdentifier("lockscreen.buttons")
        } header: {
            Text("Schermata di blocco")
                .secondaryText()
        } footer: {
            Text("I pulsanti accanto a Play, anche nel Centro di Controllo.")
                .secondaryText()
        }
        .onChange(of: buttons) { player.applyLockScreenButtons() }
    }
}

/// "Giradischi" (slice 5.1): where the disc takes its pressing from: the album cover (default), classic black, or one
/// fixed colour. Writes go through `DiscModel.setMode`, which persists the choice. Then the motor (slice 7.4, ADR 0050):
/// how long the platter takes to start and to stop, and the slip mode.
private struct TurntableSection: View {
    let discModel: DiscModel
    let player: PlayerModel
    @AppStorage(TurntableSettings.startKey) private var startSeconds: Double = TurntableSettings.defaultStart
    @AppStorage(TurntableSettings.brakeKey) private var brakeSeconds: Double = TurntableSettings.defaultBrake
    @AppStorage(TurntableSettings.slipKey) private var slip: Bool = false
    @AppStorage(LockedGroove.key) private var lockedGroove: Bool = true
    @AppStorage(PatinaSource.key) private var patina: Bool = true
    /// A finger is on one of the two sliders: the engine hears about it when it lifts.
    @State private var isDragging: Bool = false
    /// The colour offered when the user switches to "Colore fisso" (and kept while another mode is on).
    @State private var lastTint: PressingTint = .terracotta
    private let themeStore = ThemeStore.shared

    /// The mode without its colour: what the picker shows.
    private enum Choice: Hashable {
        case cover
        case classicBlack
        case fixed
    }

    /// Pressing of each tint, computed once (the extractor runs per tint, not per render).
    private struct Swatch: Identifiable, Sendable {
        let tint: PressingTint
        let disc: OKLCH
        var id: String { tint.rawValue }
    }

    private static let swatches: [Swatch] = PressingTint.allCases.map { (tint: PressingTint) -> Swatch in
        Swatch(tint: tint, disc: tint.palette.disc)
    }

    private var choice: Binding<Choice> {
        Binding<Choice>(
            get: { () -> Choice in
                switch discModel.mode {
                case .cover: return .cover
                case .classicBlack: return .classicBlack
                case .fixed: return .fixed
                }
            },
            set: { (value: Choice) in
                switch value {
                case .cover: discModel.setMode(.cover)
                case .classicBlack: discModel.setMode(.classicBlack)
                case .fixed: discModel.setMode(.fixed(lastTint))
                }
            })
    }

    private var selectedTint: PressingTint? {
        if case .fixed(let tint) = discModel.mode { return tint }
        return nil
    }

    var body: some View {
        Section {
            Picker("Pressing", selection: choice) {
                Text("Dalla copertina").tag(Choice.cover)
                Text("Nero classico").tag(Choice.classicBlack)
                Text("Colore fisso").tag(Choice.fixed)
            }
            .accessibilityIdentifier("disc.pressing.mode")
            if let current: PressingTint = selectedTint {
                // Four columns (4 + 3): the same layout on every phone width, no 5 + 2 wrap.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: 4),
                          alignment: .leading, spacing: 8) {
                    ForEach(Self.swatches) { (item: Swatch) in
                        swatch(item.tint, disc: item.disc, selected: item.tint == current)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("disc.pressing.tint")
                Text(Self.name(current))
                    .font(.footnote)
                    .foregroundStyle(themeStore.colors.textSecondary)
            }
        } header: {
            Text("Giradischi")
                .secondaryText()
        } footer: {
            Text("Dalla copertina: il disco prende il colore dell'album; senza colore usabile, nero classico.")
                .secondaryText()
        }
        motor
    }

    private var hasDefaultTimes: Bool {
        return abs(startSeconds - TurntableSettings.defaultStart) < 0.05
            && abs(brakeSeconds - TurntableSettings.defaultBrake) < 0.05
    }

    private var motor: some View {
        Section {
            timeSlider("Avvio", seconds: $startSeconds, identifier: "turntable.start")
            timeSlider("Freno", seconds: $brakeSeconds, identifier: "turntable.brake")
            Button("Ripristina") {
                startSeconds = TurntableSettings.defaultStart
                brakeSeconds = TurntableSettings.defaultBrake
            }
            .disabled(hasDefaultTimes)
            .accessibilityHint(Text("Riporta avvio e freno ai tempi iniziali"))
            .accessibilityIdentifier("turntable.reset")
            Toggle(isOn: $slip) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Slip mode")
                    Text("Mentre muovi il disco il brano va avanti in silenzio: quando lo lasci, riprende da dove sarebbe arrivato.")
                        .font(.footnote)
                        .secondaryText()
                }
            }
            .accessibilityIdentifier("turntable.slip")
            Toggle(isOn: $lockedGroove) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Solco finale")
                    Text("Finita la coda, il disco continua a girare per un minuto con il tocco leggero della puntina a ogni giro.")
                        .font(.footnote)
                        .secondaryText()
                }
            }
            .accessibilityIdentifier("turntable.lockedGroove")
            Toggle(isOn: $patina) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Segni del tempo")
                    Text("Più ascolti un brano, più il suo disco prende piccoli segni. Si vedono da 10 ascolti in poi.")
                        .font(.footnote)
                        .secondaryText()
                }
            }
            .accessibilityIdentifier("turntable.patina")
        } footer: {
            Text("Avvio e freno: quanto impiega il piatto a prendere velocità e a fermarsi.")
                .secondaryText()
        }
        // Not during a drag. A VoiceOver swipe and "Ripristina" move the value without one.
        .onChange(of: startSeconds) { if !isDragging { player.applyTurntable() } }
        .onChange(of: brakeSeconds) { if !isDragging { player.applyTurntable() } }
        .onChange(of: slip) { player.applyTurntable() }
        .onChange(of: patina) { discModel.patinaSettingChanged() }
    }

    private func timeSlider(_ title: LocalizedStringKey, seconds: Binding<Double>, identifier: String) -> some View {
        let amount: String = seconds.wrappedValue.formatted(.number.precision(.fractionLength(1)))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(amount) s")
                    .monospacedDigit()
                    .foregroundStyle(themeStore.colors.textSecondary)
            }
            .accessibilityHidden(true)
            Slider(
                value: seconds, in: 0.0...TurntableSettings.maximumSeconds, step: 0.1,
                onEditingChanged: { (editing: Bool) in
                    isDragging = editing
                    if !editing { player.applyTurntable() }
                })
                .tint(themeStore.colors.accent)
                .frame(minHeight: 44)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text("\(amount) secondi"))
                .accessibilityIdentifier(identifier)
        }
    }

    private func swatch(_ tint: PressingTint, disc: OKLCH, selected: Bool) -> some View {
        Button {
            lastTint = tint
            discModel.setMode(.fixed(tint))
        } label: {
            ZStack {
                Circle().fill(Color(disc))
                Circle().strokeBorder(themeStore.colors.textSecondary.opacity(0.6), lineWidth: 1)
                if selected {
                    Circle()
                        .strokeBorder(themeStore.colors.accent, lineWidth: 3)
                        .padding(-4)
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color.white)
                }
            }
            .frame(width: 36, height: 36)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.name(tint))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("disc.pressing.tint." + tint.rawValue)
    }

    private static func name(_ tint: PressingTint) -> LocalizedStringKey {
        switch tint {
        case .terracotta: "Terracotta"
        case .amber: "Ambra"
        case .bordeaux: "Bordeaux"
        case .sage: "Salvia"
        case .petrol: "Ottanio"
        case .night: "Blu notte"
        case .plum: "Prugna"
        }
    }
}

/// "Mini-player" (slice 5.2, SPEC 7.6): the style (floating mini-vinyl or "Barra classica") and the disc size.
/// Both go through the shell's setters, which persist them.
private struct MiniPlayerSection: View {
    let shell: ShellModel

    private var style: Binding<MiniPlayerStyle> {
        Binding<MiniPlayerStyle>(
            get: { () -> MiniPlayerStyle in shell.miniStyle },
            set: { (value: MiniPlayerStyle) in shell.setMiniStyle(value) })
    }

    private var size: Binding<MiniVinylSize> {
        Binding<MiniVinylSize>(
            get: { () -> MiniVinylSize in shell.miniSize },
            set: { (value: MiniVinylSize) in shell.setMiniSize(value) })
    }

    private static func sizeLabel(_ size: MiniVinylSize) -> LocalizedStringKey {
        switch size {
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        }
    }

    var body: some View {
        Section {
            Picker("Stile", selection: style) {
                Text("Mini-vinile").tag(MiniPlayerStyle.vinyl)
                Text("Barra classica").tag(MiniPlayerStyle.classicBar)
            }
            .accessibilityIdentifier("mini.style")
            Picker("Dimensione", selection: size) {
                ForEach(MiniVinylSize.allCases, id: \.self) { (item: MiniVinylSize) in
                    Text(Self.sizeLabel(item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .disabled(shell.usesClassicBar)
            .accessibilityIdentifier("mini.size")
        } header: {
            Text("Mini-player")
                .secondaryText()
        } footer: {
            Text("La barra classica è consigliata con VoiceOver o Controllo interruttori.")
                .secondaryText()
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
    @AppStorage(RecognitionSettings.wikimediaKey) private var wikimedia: Bool = true
    @AppStorage(RecognitionSettings.lyricsKey) private var lyrics: Bool = true
    @AppStorage(RecognitionSettings.archiveKey) private var archive: Bool = true

    var body: some View {
        Section {
            Toggle("Cerca online", isOn: $online)
                .accessibilityIdentifier("metadata.online")
            Toggle("MusicBrainz (riconoscimento, elenchi dei brani)", isOn: $musicBrainz)
                .disabled(!online)
                .accessibilityIdentifier("metadata.musicbrainz")
            Toggle("iTunes (verifica)", isOn: $iTunes)
                .disabled(!online)
                .accessibilityIdentifier("metadata.itunes")
            Toggle("Cover Art Archive (copertine)", isOn: $coverArt)
                .disabled(!online)
                .accessibilityIdentifier("metadata.coverart")
            Toggle("Wikimedia (foto degli artisti)", isOn: $wikimedia)
                .disabled(!online || !musicBrainz)
                .accessibilityIdentifier("metadata.wikimedia")
            Toggle("LRCLIB (testi dei brani)", isOn: $lyrics)
                .disabled(!online)
                .accessibilityIdentifier("metadata.lrclib")
            Toggle("Internet Archive (dischi di Scopri)", isOn: $archive)
                .disabled(!online)
                .accessibilityIdentifier("metadata.archive")
        } header: {
            Text("Metadati online")
                .secondaryText()
        } footer: {
            Text("""
                Sonance invia solo artista, titolo e durata, mai nomi di file o dati tuoi. A Internet Archive \
                arrivano solo le parole che cerchi, il genere e il disco che apri.
                """)
                .secondaryText()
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
                    .secondaryText()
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
    let player: PlayerModel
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
                NavigationLink("Autotest") { SelfTestView(shell: shell) }
                    .accessibilityIdentifier("selftest.link")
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
        .miniVinylClearance()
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
