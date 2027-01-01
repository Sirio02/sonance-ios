import SonanceCore
import SwiftUI
import UniformTypeIdentifiers

/// The "Backup" section of Ascolti → Archivio (slice 4.5, ADR 0033): one row into `BackupView`, plus a visible line
/// when a restore was applied at this launch or is waiting for the app to be reopened.
struct BackupSettingsSection: View {
    private let coordinator: BackupCoordinator = BackupCoordinator.shared
    private let themeStore: ThemeStore = ThemeStore.shared

    var body: some View {
        Section {
            NavigationLink {
                BackupView()
            } label: {
                DisclosureRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Backup e ripristino")
                        Text(BackupText.lastBackup(coordinator.lastBackupDate))
                            .font(.footnote)
                            .foregroundStyle(themeStore.colors.textSecondary)
                    }
                }
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .houseDisclosure()
            .accessibilityIdentifier("backup.link")
            switch coordinator.state {
            case .finished(let summary) where summary.kind == .applied:
                Label("Ripristino completato", glyph: .done)
                    .accessibilityIdentifier("backup.applied")
            case .readyToRestart:
                Label("Ripristino pronto: riapri Sonance", glyph: .refresh)
            default:
                EmptyView()
            }
        }
    }
}

/// Text helpers shared by the Backup screens.
enum BackupText {
    /// "Ultimo backup: 11 dic 2026, 14:30" or "Ultimo backup: mai".
    static func lastBackup(_ date: Date?) -> String {
        guard let date: Date = date else { return String(localized: "Ultimo backup: mai") }
        let when: String = date.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Ultimo backup: \(when)")
    }

    /// "1 brano" / "12 brani" (plural variants in the String Catalog).
    static func tracks(_ count: Int) -> String {
        return String(localized: "\(count) brani")
    }

    /// "1 album" / "12 album".
    static func albums(_ count: Int) -> String {
        return String(localized: "\(count) album")
    }

    static func bytes(_ value: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func phase(_ phase: BackupPhase) -> String {
        switch phase {
        case .preparing: return String(localized: "Preparazione")
        case .checking: return String(localized: "Controllo del backup")
        case .database: return String(localized: "Copia del database")
        case .covers: return String(localized: "Copia delle copertine")
        case .audio: return String(localized: "Copia dell'audio")
        case .settings: return String(localized: "Copia delle impostazioni")
        case .finishing: return String(localized: "Ultimi controlli")
        }
    }
}

/// What the user must confirm before a restore is staged.
private struct PendingRestore: Identifiable {
    let id: UUID = UUID()
    let folder: URL
    let inspection: BackupInspection
}

/// Ascolti → Archivio → Backup e ripristino: export, restore, progress and the result of the last operation.
struct BackupView: View {
    private enum PickerPurpose {
        case export
        case restore
    }

    private let coordinator: BackupCoordinator = BackupCoordinator.shared
    private let themeStore: ThemeStore = ThemeStore.shared
    /// The picker sheet. Its purpose is a separate state: SwiftUI may write `isPresented = false` before it calls
    /// the completion, so the purpose must survive the dismissal.
    @State private var showPicker: Bool = false
    @State private var pickerPurpose: PickerPurpose = .export
    @State private var pending: PendingRestore? = nil
    @State private var refusal: String? = nil
    @State private var inspecting: Bool = false
    @State private var discardFailed: Bool = false

    var body: some View {
        Form {
            Group {
                sections
            }
            .cardRows()
        }
        .cardForm()
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("backup.view")
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: [UTType.folder],
            allowsMultipleSelection: false
        ) { (result: Result<[URL], Error>) in
            handlePicked(result)
        }
        .alert(
            "Ripristinare da questo backup?",
            isPresented: Binding<Bool>(
                get: { pending != nil },
                set: { (shown: Bool) in if !shown { pending = nil } }),
            presenting: pending
        ) { (item: PendingRestore) in
            Button("Annulla", role: .cancel) {}
            Button("Ripristina", role: .destructive) {
                coordinator.startRestore(from: item.folder)
            }
        } message: { (item: PendingRestore) in
            Text(confirmationMessage(item.inspection))
        }
        .alert(
            "Backup non utilizzabile",
            isPresented: Binding<Bool>(
                get: { refusal != nil },
                set: { (shown: Bool) in if !shown { refusal = nil } })
        ) {
            Button("Chiudi", role: .cancel) {}
        } message: {
            Text(refusal ?? "")
        }
        .alert("Non sono riuscito ad annullare il ripristino. Riprova.", isPresented: $discardFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder private var sections: some View {
        stateSection
        Section {
            LabeledContent("Ultimo backup") {
                Text(coordinator.lastBackupDate.map { (date: Date) -> String in
                    date.formatted(date: .abbreviated, time: .shortened)
                } ?? String(localized: "Mai"))
            }
            .accessibilityElement(children: .combine)
            Toggle("Includi l'audio", isOn: Bindable(coordinator).includeAudio)
                .disabled(coordinator.isBusy)
                .accessibilityIdentifier("backup.includeAudio")
            Button("Esegui backup…", glyph: .share) {
                pickerPurpose = .export
                showPicker = true
            }
            .disabled(coordinator.isBusy || isReadyToRestart)
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("backup.export")
        } header: {
            Text("Backup")
                .secondaryText()
        } footer: {
            Text("Con l'audio il backup occupa quanto la libreria: scegli una condivisione del PC o un disco con abbastanza spazio.")
                .secondaryText()
        }
        Section {
            Button("Ripristina da backup…", glyph: .restore) {
                pickerPurpose = .restore
                showPicker = true
            }
            .disabled(coordinator.isBusy || inspecting || isReadyToRestart)
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("backup.restore")
        } header: {
            Text("Ripristino")
                .secondaryText()
        } footer: {
            Text("Sostituisce la libreria attuale. Serve spazio libero quanto il backup.")
                .secondaryText()
        }
    }

    private var isReadyToRestart: Bool {
        if case .readyToRestart = coordinator.state { return true }
        return false
    }

    // MARK: - State card

    @ViewBuilder
    private var stateSection: some View {
        switch coordinator.state {
        case .idle:
            EmptyView()
        case .exporting(let progress):
            Section {
                BackupProgressCard(progress: progress, title: String(localized: "Backup in corso")) { coordinator.cancel() }
            }
        case .staging(let progress):
            Section {
                BackupProgressCard(progress: progress, title: String(localized: "Copia del backup in corso")) {
                    coordinator.cancel()
                }
            }
        case .readyToRestart(let summary):
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Ripristino pronto", glyph: .done, isFirm: true)
                        .font(.headline)
                    Text("Ripristino pronto: chiudi Sonance dalla schermata delle app recenti e riaprila.")
                    Text(verbatim: "\(BackupText.tracks(summary.tracks)) · \(BackupText.bytes(summary.bytes))")
                        .font(.footnote)
                        .foregroundStyle(themeStore.colors.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("backup.ready")
                // No confirmation: the library and the backup are as they were, only the copy goes.
                Button("Annulla il ripristino") {
                    discardFailed = !coordinator.discardStagedRestore()
                }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("backup.discard")
            }
        case .finished(let summary):
            Section {
                finishedCard(summary)
            }
        case .failed(let message):
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Operazione non riuscita", glyph: .warning, isFirm: true)
                        .font(.headline)
                        .foregroundStyle(.red)
                    Text(message)
                    Button("Chiudi") { coordinator.dismiss() }
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("backup.failed")
            }
        }
    }

    private func finishedCard(_ summary: BackupSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if summary.kind == .applied {
                Label("Ripristino completato", glyph: .done, isFirm: true)
                    .font(.headline)
                Text("\(summary.tracks) brani ripristinati.")
            } else {
                Label("Backup completato", glyph: .done, isFirm: true)
                    .font(.headline)
                Text(verbatim: [BackupText.tracks(summary.tracks), BackupText.albums(summary.albums),
                                BackupText.bytes(summary.bytes)].joined(separator: " · "))
                Text(summary.includesAudio ? LocalizedStringKey("Con audio") : LocalizedStringKey("Senza audio"))
                    .font(.footnote)
                    .foregroundStyle(themeStore.colors.textSecondary)
                if summary.tracksWithoutFile > 0 {
                    Text("\(summary.tracksWithoutFile) brani senza file sul telefono: non sono nel backup.")
                        .font(.footnote)
                }
            }
            Button("Chiudi") { coordinator.dismiss() }
                .frame(minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier("backup.finished")
    }

    // MARK: - Actions

    private func handlePicked(_ result: Result<[URL], Error>) {
        let purpose: PickerPurpose = pickerPurpose
        guard case .success(let urls) = result, let folder: URL = urls.first else { return }
        switch purpose {
        case .export:
            coordinator.startExport(to: folder)
        case .restore:
            inspecting = true
            Task {
                let answer: BackupInspectionResult = await coordinator.inspect(folder)
                inspecting = false
                switch answer {
                case .ok(let inspection):
                    pending = PendingRestore(folder: folder, inspection: inspection)
                case .refused(let failure):
                    refusal = failure.message
                }
            }
        }
    }

    private func confirmationMessage(_ inspection: BackupInspection) -> String {
        let when: String = inspection.createdAt.formatted(date: .abbreviated, time: .shortened)
        let counts: String = BackupText.tracks(inspection.tracks) + ", " + BackupText.albums(inspection.albums)
        let audio: String = inspection.includesAudio ? String(localized: "con audio") : String(localized: "senza audio")
        let size: String = BackupText.bytes(inspection.totalBytes)
        let warning: String = String(localized: "Sostituisce la libreria attuale. Serve spazio libero quanto il backup.")
        return "\(when)\n\(counts) · \(audio) · \(size)\n\(warning)"
    }
}

/// Phase, progress bar, files and bytes, the "keep open" note and Annulla.
private struct BackupProgressCard: View {
    let progress: BackupProgress
    let title: String
    let onCancel: () -> Void

    var body: some View {
        let percent: Int = Int((progress.fraction * 100).rounded())
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(BackupText.phase(progress.phase))
            ProgressView(value: progress.fraction)
                .accessibilityLabel(BackupText.phase(progress.phase))
                .accessibilityValue("\(percent) %")
            if progress.filesTotal > 0 {
                Text("\(progress.filesDone) di \(progress.filesTotal) file")
                    .font(.footnote)
            }
            if progress.bytesTotal > 0 {
                Text("\(BackupText.bytes(progress.bytesDone)) di \(BackupText.bytes(progress.bytesTotal))")
                    .font(.footnote)
            }
            Text("Tieni Sonance aperta fino alla fine")
                .font(.footnote)
                .secondaryText()
            Button("Annulla", role: .cancel, action: onCancel)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("backup.cancel")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("backup.progress")
    }
}
