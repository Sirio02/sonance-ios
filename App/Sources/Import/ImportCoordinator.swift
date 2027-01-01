import Foundation
import Observation
import SonanceData
import UIKit

/// The UI's door to the import (slice 4.2, ADR 0030): requests from the folder picker, the file picker, "Apri con"
/// and the Documents inbox go in; a coalesced `progress` snapshot and the Inbox list come out. Everything heavy runs
/// in the `Importer` actor, never here.
///
/// Requests that arrive before the library database is open (a file opened at a cold launch) wait and run as soon as
/// `storeOpened` is called by `LibraryHost`.
@MainActor
@Observable
final class ImportCoordinator {
    static let shared: ImportCoordinator = ImportCoordinator()

    /// Latest progress. After a batch ends the phase is `.idle` and the counts of that batch stay until the next one.
    private(set) var progress: ImportProgress = ImportProgress()
    /// The Diagnostics line: "Import: N importati · D doppioni · I in Inbox · X file/min".
    private(set) var importSummary: String = ImportSessionStats().summaryText
    /// Files in the Inbox "Da rivedere" that failed to import, refreshed whenever the importer goes idle.
    private(set) var failedInboxCount: Int = 0
    /// A folder, files or "Apri con" request was refused because a restore is staged (`RestoreGate`): nothing was
    /// queued, the Importa card says so until closed. Cleared when the gate opens again (a failed staging, a
    /// discarded restore, a relaunch that applied it) or a later chosen import is accepted.
    private(set) var blockedByRestore: Bool = false

    private enum PendingRequest {
        case folder(URL)
        case files([URL])
        case opened(URL)
        case scanInbox
    }

    private var importer: Importer? = nil
    private var observing: Task<Void, Never>? = nil
    private var pending: [PendingRequest] = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {}

    // MARK: - Wiring

    /// Called once by `LibraryHost` when the database is open: creates the importer, starts it (staging cleanup,
    /// resume, Documents scan) and runs the requests that were waiting.
    func storeOpened(_ store: LibraryStore) {
        if importer != nil { return }
        let layout: LibraryLayout
        do {
            layout = try LibraryLayout.standard()
        } catch {
            DiagLog.log("import: library folder not available")
            return
        }
        let created: Importer = Importer(layout: layout, store: store)
        importer = created
        observing = Task { [weak self] in
            for await update: ImportProgress in created.progressUpdates {
                self?.apply(update)
            }
        }
        let waiting: [PendingRequest] = pending
        pending = []
        Task { [weak self] in
            await created.start()
            for request: PendingRequest in waiting {
                await self?.run(request, on: created)
            }
            self?.refreshInboxCount()
        }
    }

    // MARK: - Requests from the UI

    /// A folder chosen in the folder picker (security-scoped URL, recursive).
    func importFolder(_ url: URL) {
        submit(.folder(url))
    }

    /// Files chosen in the multi-file picker.
    func importFiles(_ urls: [URL]) {
        if urls.isEmpty { return }
        submit(.files(urls))
    }

    /// A file handed over by "Apri con" or Share (`onOpenURL`), opened in place.
    func handleOpenedURL(_ url: URL) {
        submit(.opened(url))
    }

    /// A record of "Scopri" downloaded whole: returns when the importer is idle again. The folder is gone when the
    /// record is in the library, and there when the work is only suspended.
    /// Returns the files that are no good, as the import calls them (`KeptRecord.place(ofImportPath:)`).
    func importRecord(folder: URL) async -> Set<String> {
        guard let importer: Importer = importer else { return [] }
        return await importer.importRecord(folder: folder).refusedPaths
    }

    /// Whether a file of the mailbox would be taken now: the library is open and no restore is staged.
    var takesDeliveries: Bool { return importer != nil && !RestoreGate.isPending }

    /// A file of the mailbox (slice 10.6): returns when the importer is idle again.
    func importDelivered(id: String, name: String, root: URL) async -> MailboxImportOutcome {
        guard let importer: Importer = importer else { return .suspended }
        return await importer.importDelivered(MailboxImportSource(root: root, id: id, name: name))
    }

    /// Looks for new files in `Documents/` (iTunes File Sharing, Files).
    func scanInbox() {
        submit(.scanInbox)
    }

    func dismissBlockedByRestore() {
        blockedByRestore = false
    }

    /// Stops the import and cancels the unfinished batches (what is imported stays).
    func cancel() {
        guard let importer: Importer = importer else { return }
        Task {
            await importer.cancelAll()
        }
    }

    /// The failed files, newest first.
    func inboxEntries() async -> [InboxEntry] {
        guard let importer: Importer = importer else { return [] }
        return await importer.inboxEntries()
    }

    /// Removes a failed file from the Inbox (and from `Documents/` when it came from there).
    func dismissInboxEntry(id: Int64) async {
        guard let importer: Importer = importer else { return }
        _ = await importer.dismissInboxEntry(id: id)
        failedInboxCount = await importer.failedInboxCount()
    }

    /// A restore is about to be staged (ADR 0033 #3): stops the running import after its current file and keeps the
    /// queue. Nothing starts again while `RestoreGate` is closed; `sceneDidBecomeActive` continues once it opens.
    func suspendForRestore() async {
        guard let importer: Importer = importer else { return }
        await importer.pause()
    }

    // MARK: - Scene

    func sceneDidBecomeActive() {
        endBackgroundTask()
        if blockedByRestore && !RestoreGate.isPending { blockedByRestore = false }
        guard let importer: Importer = importer else { return }
        Task {
            await importer.resumeUnfinished()
            _ = await importer.scanDocumentsInbox()
        }
    }

    /// A short grace while a batch runs and the app leaves the foreground (ADR 0030 #8). When it runs out the batch
    /// pauses (`.paused`); it resumes at the next foreground.
    func sceneDidEnterBackground() {
        if let importer: Importer = importer {
            Task { await importer.enteredBackground() }
        }
        guard progress.isRunning, backgroundTask == .invalid else { return }
        // The system calls the expiration handler on the main thread: assert it, request the pause and release the
        // task before returning (the grace period ends when the handler returns).
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "sonance-import") { [weak self] in
            MainActor.assumeIsolated {
                self?.backgroundTimeExpired()
            }
        }
    }

    // MARK: - Internals

    private func submit(_ request: PendingRequest) {
        guard let importer: Importer = importer else {
            pending.append(request)
            return
        }
        Task { [weak self] in
            await self?.run(request, on: importer)
        }
    }

    private func run(_ request: PendingRequest, on importer: Importer) async {
        let result: ImportEnqueueResult
        switch request {
        case .folder(let url): result = await importer.importFolder(url)
        case .files(let urls): result = await importer.importFiles(urls)
        case .opened(let url): result = await importer.importOpenedURL(url)
        case .scanInbox:
            _ = await importer.scanDocumentsInbox()
            return
        }
        // The gate may have reopened while the importer answered (a staging that failed or was cancelled).
        if result.blockedByRestore && RestoreGate.isPending {
            blockedByRestore = true
            DiagLog.log("import: refused, a restore is staged")
        } else {
            blockedByRestore = false
        }
    }

    private func apply(_ update: ImportProgress) {
        let wasRunning: Bool = progress.isRunning
        progress = update
        importSummary = update.session.summaryText
        if wasRunning && !update.isRunning {
            refreshInboxCount()
            LoudnessCoordinator.shared.kick()
            RecognitionCoordinator.shared.kick()  // the batch's untagged tracks are pending now
            LibraryHost.shared.noteChange()
        }
        if !update.isRunning && backgroundTask != .invalid {
            endBackgroundTask()
        }
    }

    private func refreshInboxCount() {
        guard let importer: Importer = importer else { return }
        Task { [weak self] in
            let count: Int = await importer.failedInboxCount()
            self?.failedInboxCount = count
        }
    }

    private func backgroundTimeExpired() {
        if let importer: Importer = importer {
            Task {
                // Ignored when the app is already back in the foreground by the time this runs.
                await importer.backgroundTimeExpired()
            }
        }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
