import SonanceCore
import SonanceData
import SwiftUI
import UIKit

/// Impostazioni → Spazio (slice 7.5): what Sonance takes, and the two things that can go without losing anything of the
/// library.
struct StorageView: View {
    @Environment(\.theme) private var theme
    @State private var report: StorageReport? = nil
    @State private var answers: Int = 0
    /// The temporary folder of "Scopri".
    @State private var guestBytes: Int64 = 0
    @State private var isWorking: Bool = false
    @State private var confirmsOrphans: Bool = false
    /// What the last clean-up did, in words.
    @State private var outcome: String? = nil

    var body: some View {
        Form {
            Section {
                if let report: StorageReport = report {
                    line("Brani", BackupText.bytes(report.audioBytes))
                    line("Copertine e foto", BackupText.bytes(report.pictureBytes))
                    line("Libreria e testi", BackupText.bytes(report.databaseBytes))
                    line("Totale", BackupText.bytes(report.totalBytes))
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("storage.total")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            Section {
                Button("Elimina i file senza brano", systemImage: "trash", role: .destructive) { confirmsOrphans = true }
                    .disabled(isWorking || (report?.orphanFiles ?? 0) == 0)
                    .accessibilityIdentifier("storage.orphans")
            } footer: {
                Text(verbatim: orphanText)
                    .secondaryText()
            }
            Section {
                Button("Dimentica le risposte online", systemImage: "arrow.counterclockwise") { clearAnswers() }
                    .disabled(isWorking || answers == 0)
                    .accessibilityIdentifier("storage.answers")
            } footer: {
                Text("Sonance conserva le risposte delle fonti online per non chiederle due volte (\(answers)). I tuoi brani e i loro dati non cambiano.")
                    .secondaryText()
            }
            Section {
                line("Brani di Scopri", BackupText.bytes(guestBytes))
                    .accessibilityIdentifier("storage.discover")
                Button("Svuota", systemImage: "trash") { emptyDiscover() }
                    .disabled(isWorking || guestBytes == 0)
                    .accessibilityIdentifier("storage.discover.empty")
            } footer: {
                Text("I brani ascoltati in Scopri restano per un po', fino a \(BackupText.bytes(GuestRules.folderLimit)), poi vanno via da soli. Non sono nella tua libreria.")
                    .secondaryText()
            }
            if let outcome: String = outcome {
                Section {
                    Label {
                        Text(verbatim: outcome)
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .accessibilityIdentifier("storage.outcome")
                }
            }
        }
        .miniVinylClearance()
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Spazio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .confirmationDialog("Eliminare i file senza brano?", isPresented: $confirmsOrphans, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { removeOrphans() }
        } message: {
            Text("Questi file audio non sono più nella tua libreria. Non si possono recuperare.")
        }
    }

    private func line(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) { Text(verbatim: value).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }

    private var orphanText: String {
        guard let report: StorageReport = report, report.orphanFiles > 0 else {
            return String(localized: "Nessun file audio senza brano.")
        }
        let size: String = BackupText.bytes(report.orphanBytes)
        return String(
            localized: "File audio che nessun brano usa più: \(report.orphanFiles) (\(size)). Restano dopo il ripristino di un backup più vecchio.")
    }

    // MARK: Work

    private func reload() async {
        guestBytes = await GuestShelf.shared.bytes()
        guard let layout: LibraryLayout = LibraryLayout.current, let store: LibraryStore = LibraryHost.shared.store,
            let inUse: Set<String> = try? await store.audioFileNames()
        else {
            report = StorageReport()
            return
        }
        answers = (try? await store.metadataCacheCount()) ?? 0
        report = await LibraryStorage.report(layout, inUse: inUse)
    }

    private func emptyDiscover() {
        isWorking = true
        Task {
            await GuestShelf.shared.empty()
            await reload()
            // What is on the disc stays.
            say(guestBytes == 0
                ? String(localized: "Brani di Scopri eliminati.")
                : String(localized: "Brani di Scopri eliminati, tranne quelli sul disco."))
            isWorking = false
        }
    }

    private func clearAnswers() {
        guard let store: LibraryStore = LibraryHost.shared.store else { return }
        isWorking = true
        Task {
            let removed: Int? = try? await store.clearMetadataCache()
            if let removed: Int = removed {
                DiagLog.log("storage: answers cleared=\(removed)")
                say(String(localized: "Risposte online dimenticate."))
            }
            await reload()
            isWorking = false
        }
    }

    private func removeOrphans() {
        // An import places its file a moment before its track: not at the same time.
        guard !ImportCoordinator.shared.progress.isRunning, !RestoreGate.isPending else {
            say(String(localized: "Aspetta la fine dell'importazione, poi riprova."))
            return
        }
        guard let layout: LibraryLayout = LibraryLayout.current, let store: LibraryStore = LibraryHost.shared.store
        else { return }
        isWorking = true
        Task {
            // The library cannot answer: nothing is deleted.
            if let inUse: Set<String> = try? await store.audioFileNames() {
                let removed: Int = await LibraryStorage.removeOrphans(layout, inUse: inUse) { (name: String) in
                    (try? await store.hasAudioFile(named: name)) ?? true
                }
                DiagLog.log("storage: orphans removed=\(removed)")
                say(String(localized: "File eliminati: \(removed)."))
            }
            await reload()
            isWorking = false
        }
    }

    private func say(_ text: String) {
        outcome = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}
