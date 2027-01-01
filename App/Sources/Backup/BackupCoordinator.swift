import Foundation
import Observation
import SonanceData
import UIKit

/// The UI's door to backup and restore (slice 4.5, ADR 0033). Requests go in (`startExport`, `inspect`, `startRestore`,
/// `cancel`); `state` comes out. The work itself runs off the main actor in `BackupEngine`; this class only holds the
/// state, the two persisted preferences, a short background grace and the screen-awake flag while a copy runs.
///
/// The folder URLs come straight from the system folder picker (security-scoped): the engine opens and closes the
/// access itself.
@MainActor
@Observable
final class BackupCoordinator {
    static let shared: BackupCoordinator = BackupCoordinator()

    enum State: Equatable {
        case idle
        case exporting(BackupProgress)
        /// Copying a backup into `Library/Restore/` (the live library is untouched).
        case staging(BackupProgress)
        /// The restore is staged: it is applied the next time Sonance starts (the user closes it from the app
        /// switcher and reopens it).
        case readyToRestart(BackupSummary)
        /// An export finished (`.exported`) or a restore was applied at launch (`.applied`).
        case finished(BackupSummary)
        /// `message` is Italian, without paths or names.
        case failed(message: String)
    }

    private(set) var state: State = .idle
    /// Said once over the whole app (`RestoreToast`); nil when closed or nothing was restored at this launch.
    var launchNotice: RestoreNotice? = nil
    /// When the last export finished on this iPhone (nil: never). Persisted.
    private(set) var lastBackupDate: Date? = nil
    /// "Includi l'audio" (default on). Persisted.
    var includeAudio: Bool {
        didSet {
            if includeAudio != oldValue { UserDefaults.standard.set(includeAudio, forKey: BackupCoordinator.includeAudioKey) }
        }
    }

    // Per-device preferences: not in the backup whitelist (`BackupSettings`).
    static let lastBackupKey: String = "backup.last"
    static let includeAudioKey: String = "backup.includeAudio"

    private var task: Task<Void, Never>? = nil
    private var run: Int = 0
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
        let stored: Double = UserDefaults.standard.double(forKey: BackupCoordinator.lastBackupKey)
        lastBackupDate = stored > 0 ? Date(timeIntervalSince1970: stored) : nil
        includeAudio = (UserDefaults.standard.object(forKey: BackupCoordinator.includeAudioKey) as? Bool) ?? true
    }

    /// An export or a staging is running.
    var isBusy: Bool {
        switch state {
        case .exporting, .staging: return true
        default: return false
        }
    }

    /// One line for the Diagnostics report: "Backup: ultimo 11 dic 2026, 14:30" or "Backup: mai". No names or paths.
    var reportLine: String {
        guard let date: Date = lastBackupDate else { return "Backup: mai" }
        return "Backup: ultimo \(date.formatted(date: .abbreviated, time: .shortened)) · audio \(includeAudio ? "sì" : "no")"
    }

    // MARK: - Export

    /// Writes a backup folder inside `folder` (a folder the user picked). Ignored while another operation runs, and
    /// while a restore waits for the restart: its state must stay on screen.
    func startExport(to folder: URL) {
        guard !isBusy else { return }
        if case .readyToRestart = state { return }
        guard let store: LibraryStore = LibraryHost.shared.store, let layout: LibraryLayout = LibraryLayout.current else {
            state = .failed(message: BackupFailure.libraryNotReady.message)
            return
        }
        let request: BackupExportRequest = BackupExportRequest(
            destination: folder, includeAudio: includeAudio, appVersion: DiagnosticsCenter.version,
            build: DiagnosticsCenter.build, now: Date())
        let id: Int = beginRun()
        state = .exporting(BackupProgress())
        task = Task { [weak self] in
            do {
                let summary: BackupSummary = try await BackupEngine.export(
                    request, layout: layout, store: store,
                    progress: { (update: BackupProgress) -> Void in
                        Task { @MainActor in self?.apply(update, run: id, staging: false) }
                    })
                self?.exportFinished(summary, run: id)
            } catch {
                self?.operationFailed(error, run: id, what: "export")
            }
        }
    }

    // MARK: - Restore

    /// Reads and validates a backup folder (no copy): the answer feeds the confirmation ("sostituisce la libreria
    /// attuale"). Does not change `state`.
    func inspect(_ folder: URL) async -> BackupInspectionResult {
        return await BackupEngine.inspect(backup: folder, latestSchema: LibrarySchema.latestVersion)
    }

    /// Copies a validated backup into `Library/Restore/`. Call after the user confirmed. The restore takes effect the
    /// next time Sonance starts. Ignored while another operation runs.
    func startRestore(from folder: URL) {
        guard !isBusy else { return }
        guard let layout: LibraryLayout = LibraryLayout.current else {
            state = .failed(message: BackupFailure.storage.message)
            return
        }
        RestoreGate.begin(layout)  // from here on the import and the recognition leave the database alone
        let id: Int = beginRun()
        state = .staging(BackupProgress())
        task = Task { [weak self] in
            do {
                await ImportCoordinator.shared.suspendForRestore()
                await RecognitionCoordinator.shared.suspendForRestore()
                let summary: BackupSummary = try await BackupEngine.stage(
                    from: folder, layout: layout, latestSchema: LibrarySchema.latestVersion,
                    progress: { (update: BackupProgress) -> Void in
                        Task { @MainActor in self?.apply(update, run: id, staging: true) }
                    })
                self?.stagingFinished(summary, run: id)
            } catch {
                self?.operationFailed(error, run: id, what: "restore")
            }
        }
    }

    /// Stops the running export or staging (an export removes the folder it started). Back to `.idle`.
    func cancel() {
        guard isBusy else { return }
        task?.cancel()
    }

    /// Throws away a staged restore that has not been applied yet (the library stays as it is) and lets the import and
    /// the recognition work again. False when it could not be thrown away: it still waits for the next launch.
    func discardStagedRestore() -> Bool {
        guard case .readyToRestart = state, let layout: LibraryLayout = LibraryLayout.current else { return false }
        // `ready` goes first: a folder only half removed is then dropped at launch, never applied.
        try? FileManager.default.removeItem(at: layout.restoreReadyURL)
        if FileManager.default.fileExists(atPath: layout.restoreReadyURL.path(percentEncoded: false)) { return false }
        reopenGate(discardReady: true)
        state = .idle
        DiagLog.log("restore discarded before the restart")
        return true
    }

    /// Clears a finished or failed state (not `.readyToRestart`, which stays until the app is reopened).
    func dismiss() {
        switch state {
        case .finished, .failed: state = .idle
        default: break
        }
    }

    /// Called by `LibraryHost` once the library opened after a restore was applied at launch.
    func restoreApplied(_ result: RestoreApplyResult, tracks: Int) {
        switch result {
        case .applied(let audioMoved, _, let databaseReplaced, _):
            guard databaseReplaced else { return }
            state = .finished(BackupSummary(kind: .applied, tracks: tracks, files: audioMoved))
            launchNotice = .applied(tracks: tracks)
        case .failed:
            state = .failed(message: BackupFailure.storage.message)
            launchNotice = .failed
        case .nothingPending, .discardedIncomplete:
            break
        }
    }

    // MARK: - Internals

    /// Opens `RestoreGate` again (a failed staging, or a staged restore the user discards) and continues the import
    /// and the recognition that were suspended.
    private func reopenGate(discardReady: Bool) {
        if let layout: LibraryLayout = LibraryLayout.current {
            if discardReady { try? FileManager.default.removeItem(at: layout.restoreDirectory) } else { RestoreGate.endUnlessReady(layout) }
        }
        ImportCoordinator.shared.sceneDidBecomeActive()
        RecognitionCoordinator.shared.sceneDidBecomeActive()
        DiscoverKeeper.shared.sceneDidBecomeActive()
        MailboxModel.shared.resumeDeliveries()
        LoudnessCoordinator.shared.kick()
    }

    private func beginRun() -> Int {
        run &+= 1
        KeepAwake.shared.set(true, for: .backup)  // a long copy must not be cut by the screen lock
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "sonance-backup") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        }
        return run
    }

    private func endRun() {
        KeepAwake.shared.set(false, for: .backup)
        endBackgroundTask()
        task = nil
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func apply(_ update: BackupProgress, run id: Int, staging: Bool) {
        guard id == run else { return }
        switch state {
        case .exporting where !staging: state = .exporting(update)
        case .staging where staging: state = .staging(update)
        default: break
        }
    }

    private func exportFinished(_ summary: BackupSummary, run id: Int) {
        guard id == run else { return }
        endRun()
        let now: Date = Date()
        lastBackupDate = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: BackupCoordinator.lastBackupKey)
        state = .finished(summary)
        DiagLog.log(
            "backup exported tracks=\(summary.tracks) files=\(summary.files) bytes=\(summary.bytes)"
                + " audio=\(summary.includesAudio) withoutFile=\(summary.tracksWithoutFile)")
    }

    private func stagingFinished(_ summary: BackupSummary, run id: Int) {
        guard id == run else { return }
        endRun()
        state = .readyToRestart(summary)
        DiagLog.log("restore staged tracks=\(summary.tracks) files=\(summary.files) bytes=\(summary.bytes)")
    }

    private func operationFailed(_ error: Error, run id: Int, what: String) {
        guard id == run else { return }
        endRun()
        if what == "restore" { reopenGate(discardReady: false) }
        if let failure: BackupFailure = BackupErrorMapping.failure(for: error), !Task.isCancelled {
            state = .failed(message: failure.message)
            DiagLog.log("backup \(what) failed: \(failure.rawValue)")
        } else {
            state = .idle
            DiagLog.log("backup \(what) cancelled")
        }
    }
}
