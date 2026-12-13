import SwiftUI
import UniformTypeIdentifiers

/// The import entry of Home: the "Importa" menu, the progress or summary card and the Inbox row. It is the first
/// section of Home's list.
struct ImportSectionView: View {
    let model: ImportSectionModel
    @Environment(\.theme) private var theme
    private let review: ReviewModel = ReviewModel.shared
    private let recognition: RecognitionCoordinator = RecognitionCoordinator.shared

    private enum PickerKind {
        case folder
        case files
    }

    @State private var picker: PickerKind? = nil
    /// The kind requested for the open picker; the binding setter never clears it (SwiftUI may reset `picker` before
    /// the completion runs).
    @State private var requested: PickerKind = .files

    var body: some View {
        Section {
            importMenu
            if model.progress.phase == .failed {
                if let failed: ImportProgress = model.failure {
                    ImportFailedCard(progress: failed, onClose: { model.dismissFailure() })
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.background)
                }
            } else if model.progress.phase != .idle {
                ImportProgressCard(progress: model.progress, onCancel: { model.cancel() })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            } else if let summary: ImportProgress = model.summary {
                ImportSummaryCard(progress: summary, onClose: { model.dismissSummary() })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
            if let block: ImportSectionModel.RestoreBlock = model.restoreBlock {
                blockedByRestoreNotice(block)
            }
            recognitionCard
            if model.failedInboxCount > 0 {
                NavigationLink {
                    InboxView(model: model)
                } label: {
                    HStack {
                        Label("Inbox", systemImage: "tray")
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text("\(model.failedInboxCount)")
                            .foregroundStyle(theme.textSecondary)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("import.inbox")
                .listRowBackground(theme.background)
                .listRowSeparatorTint(theme.separator)
            }
            // Tracks recognition could not settle (distinct from the Inbox above: files that failed to import).
            if review.reviewCount > 0 {
                NavigationLink {
                    ReviewListView(model: review)
                } label: {
                    HStack {
                        Label("Da rivedere", systemImage: "questionmark.circle")
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text("\(review.reviewCount)")
                            .foregroundStyle(theme.textSecondary)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("review.row")
                .listRowBackground(theme.background)
                .listRowSeparatorTint(theme.separator)
            }
        }
        .fileImporter(
            isPresented: Binding<Bool>(
                get: { picker != nil },
                set: { (shown: Bool) in if !shown { picker = nil } }),
            allowedContentTypes: requested == .folder ? [UTType.folder] : [UTType.audio],
            allowsMultipleSelection: requested == .files
        ) { (result: Result<[URL], Error>) in
            guard case .success(let urls) = result else { return }
            let folders: [URL] = urls.filter { (url: URL) -> Bool in url.hasDirectoryPath }
            let files: [URL] = urls.filter { (url: URL) -> Bool in !url.hasDirectoryPath }
            if requested == .folder && folders.isEmpty {
                if let first: URL = urls.first { model.importFolder(first) }
                return
            }
            for folder: URL in folders { model.importFolder(folder) }
            model.importFiles(files)
        }
    }

    /// The recognition status: the coordinator's values, or the invented demo ones (`-recognition.demo`). Not a link:
    /// the "Da rivedere" row below opens the review list (a List link would draw its chevron outside the card).
    @ViewBuilder private var recognitionCard: some View {
        let demo: RecognitionSnapshot? = RecognitionDemo.snapshot
        let snapshot: RecognitionSnapshot = demo ?? RecognitionSnapshot(
            activity: recognition.activity, pendingCount: recognition.pendingCount,
            averageSecondsPerTrack: recognition.averageSecondsPerTrack,
            canRetryNow: recognition.canRetryNow)
        if snapshot.isVisible {
            let isDemo: Bool = demo != nil
            RecognitionStatusCard(snapshot: snapshot, onRetry: { if !isDemo { recognition.retryNow() } })
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        }
    }

    /// A chosen folder or file was not imported because a restore holds the library; the advice follows its state.
    private func blockedByRestoreNotice(_ block: ImportSectionModel.RestoreBlock) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Import non avviato", systemImage: "clock.arrow.circlepath")
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
            switch block {
            case .preparing:
                Text("Si sta preparando un ripristino: lascia Sonance aperta finché finisce, poi importa di nuovo.")
                    .foregroundStyle(theme.textSecondary)
            case .waitingForRelaunch:
                Text("C'è un ripristino in attesa. Chiudi e riapri Sonance, poi importa di nuovo.")
                    .foregroundStyle(theme.textSecondary)
            case .stuck:
                Text("Un ripristino non è stato applicato e blocca l'import. Puoi scartarlo: il backup sul PC resta.")
                    .foregroundStyle(theme.textSecondary)
                Button("Scarta il ripristino", role: .destructive) { model.discardRestore() }
                    .frame(minHeight: 44, alignment: .leading)
            }
            Button("Chiudi") { model.dismissBlockedByRestore() }
                .frame(minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier("import.blockedByRestore")
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    private var importMenu: some View {
        Menu {
            Button {
                requested = .folder
                picker = .folder
            } label: {
                Label("Cartella…", systemImage: "folder")
            }
            Button {
                requested = .files
                picker = .files
            } label: {
                Label("File…", systemImage: "music.note")
            }
        } label: {
            Label("Importa", systemImage: "square.and.arrow.down")
                .foregroundStyle(theme.accent)
                .frame(minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier("import.menu")
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
    }
}

/// The three counters and the speed, on one line or stacked when the text is large.
private struct ImportCounts: View {
    let progress: ImportProgress
    let showSpeed: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.subheadline)
        .foregroundStyle(theme.textSecondary)
    }

    @ViewBuilder private var items: some View {
        Text("\(progress.imported) importati")
        Text("\(progress.duplicates) doppioni")
        Text("\(progress.failed) in Inbox")
        if showSpeed {
            Text("\(progress.filesPerMinute) file/min")
        }
    }
}

/// Non-blocking progress while a batch runs. Updates arrive a few times a second: nothing here animates.
private struct ImportProgressCard: View {
    let progress: ImportProgress
    let onCancel: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                title
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                if progress.phase == .paused {
                    Text("In pausa: riprende quando torni nell'app")
                        .font(.subheadline)
                        .foregroundStyle(theme.textSecondary)
                } else if progress.phase == .scanning || progress.total <= 0 {
                    ProgressView()
                        .tint(theme.accent)
                } else {
                    ProgressView(value: progress.fraction)
                        .tint(theme.accent)
                }
                ImportCounts(progress: progress, showSpeed: progress.phase == .importing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Importazione"))
            .accessibilityValue(Text(spokenValue))

            CardButton(title: "Annulla", action: onCancel)
                .accessibilityIdentifier("import.cancel")
        }
        .cardContainer()
        .transaction { (transaction: inout Transaction) in transaction.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.progress")
    }

    @ViewBuilder private var title: some View {
        if progress.phase == .scanning || progress.total <= 0 {
            Text("Cerco i file…")
        } else {
            Text("Importazione: \(progress.currentIndex) di \(progress.total)")
        }
    }

    private var spokenValue: String {
        if progress.phase == .paused {
            return String(localized: "In pausa: riprende quando torni nell'app")
        }
        if progress.phase == .scanning || progress.total <= 0 {
            return String(localized: "Cerco i file…")
        }
        let percent: Int = Int((progress.fraction * 100).rounded())
        let head: String = String(localized: "Importazione: \(progress.currentIndex) di \(progress.total), \(percent) per cento")
        let counts: String = String(
            localized: "\(progress.imported) importati, \(progress.duplicates) doppioni, \(progress.failed) in Inbox")
        return head + ". " + counts
    }
}

/// A batch that stopped on a storage or database error: what it did so far and why it stopped. No retry button: the
/// queued files resume by themselves at the next foreground.
private struct ImportFailedCard: View {
    let progress: ImportProgress
    let onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.accent)
                    Text("Importazione interrotta")
                        .foregroundStyle(theme.textPrimary)
                }
                .font(.headline)
                Text(reasonText)
                    .font(.subheadline)
                    .foregroundStyle(theme.textPrimary)
                Text(hintText)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                ImportCounts(progress: progress, showSpeed: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Importazione interrotta"))
            .accessibilityValue(Text(spokenValue))

            CardButton(title: "Chiudi", action: onClose)
                .accessibilityIdentifier("import.failed.close")
        }
        .cardContainer()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.failed")
    }

    private var reasonText: String {
        switch progress.failure {
        case .storageUnavailable: return String(localized: "Archivio dell'app non disponibile")
        case .outOfSpace: return String(localized: "Spazio esaurito sull'iPhone")
        case .database: return String(localized: "Errore del database della libreria")
        case .storage, .none: return String(localized: "Errore di archiviazione")
        }
    }

    /// What the user can do: free space when the device is full; otherwise just come back later.
    private var hintText: String {
        if progress.failure == .outOfSpace {
            return String(localized: "Libera spazio: i file in coda riprenderanno quando torni nell'app")
        }
        return String(localized: "I file in coda riprendono quando torni nell'app")
    }

    private var spokenValue: String {
        let counts: String = String(
            localized: "\(progress.imported) importati, \(progress.duplicates) doppioni, \(progress.failed) in Inbox")
        return reasonText + ". " + hintText + ". " + counts
    }
}

/// What a finished batch did, until the user closes it.
private struct ImportSummaryCard: View {
    let progress: ImportProgress
    let onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Importazione conclusa")
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                ImportCounts(progress: progress, showSpeed: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Importazione conclusa"))
            .accessibilityValue(Text(spokenValue))

            CardButton(title: "Chiudi", action: onClose)
                .accessibilityIdentifier("import.summary.close")
        }
        .cardContainer()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import.summary")
    }

    private var spokenValue: String {
        String(localized: "\(progress.imported) importati, \(progress.duplicates) doppioni, \(progress.failed) in Inbox")
    }
}
