import Foundation
import Observation
import SonanceCore

/// What the Home import UI reads (slice 4.2): the live `ImportCoordinator`, or a fixed demo snapshot when the launch
/// argument `-import.demo <progress|summary|inbox|failed>` is present (UI tests only; no real import runs, names invented).
@MainActor
@Observable
final class ImportSectionModel {
    enum Demo: String {
        case progress
        case summary
        case inbox
        case failed
    }

    static let demoKey: String = "import.demo"

    private let coordinator: ImportCoordinator = ImportCoordinator.shared
    private let demo: Demo?
    /// The batch whose summary the user closed.
    private var dismissedBatchID: Int64? = nil
    /// Demo snapshots have no batch ID: remember the close separately.
    private var summaryClosedWithoutID: Bool = false
    /// The failure (`ImportProgress.failureSerial`) whose card the user closed.
    private var dismissedFailureSerial: Int? = nil

    init() {
        let raw: String? = UserDefaults.standard.string(forKey: ImportSectionModel.demoKey)
        demo = raw.flatMap { (value: String) -> Demo? in Demo(rawValue: value) }
    }

    var progress: ImportProgress {
        guard let demo: Demo = demo else { return coordinator.progress }
        var snapshot: ImportProgress = ImportProgress()
        switch demo {
        case .progress:
            snapshot.phase = .importing
            snapshot.total = 1200
            snapshot.currentIndex = 123
            snapshot.imported = 98
            snapshot.duplicates = 11
            snapshot.failed = 13
            snapshot.queued = 1078
            snapshot.filesPerMinute = 420
        case .summary:
            snapshot.phase = .idle
            snapshot.batchID = 1
            snapshot.total = 1200
            snapshot.imported = 1090
            snapshot.duplicates = 96
            snapshot.failed = 14
            snapshot.filesPerMinute = 410
        case .inbox:
            break
        case .failed:
            snapshot.phase = .failed
            snapshot.failure = .outOfSpace
            snapshot.total = 465
            snapshot.imported = 120
            snapshot.duplicates = 3
            snapshot.failed = 2
            snapshot.queued = 340
        }
        return snapshot
    }

    var failedInboxCount: Int {
        if demo != nil { return Self.demoEntries.count }
        return coordinator.failedInboxCount
    }

    /// A finished batch whose summary has not been closed yet.
    var summary: ImportProgress? {
        let current: ImportProgress = progress
        if current.phase != .idle || current.total <= 0 { return nil }
        // The page of the record says it.
        if current.sourceKind == .discover { return nil }
        if let id: Int64 = current.batchID, id == dismissedBatchID { return nil }
        if current.batchID == nil && summaryClosedWithoutID { return nil }
        return current
    }

    /// A batch that stopped on a storage or database error and whose card has not been closed yet. Closing it hides
    /// that failure only: any later failure (another batch, or the same batch failing again at a later foreground)
    /// has a new `failureSerial` and shows again.
    var failure: ImportProgress? {
        let current: ImportProgress = progress
        if current.phase != .failed { return nil }
        if current.failureSerial == dismissedFailureSerial { return nil }
        return current
    }

    func dismissFailure() {
        dismissedFailureSerial = progress.failureSerial
    }

    func dismissSummary() {
        let current: ImportProgress = progress
        dismissedBatchID = current.batchID
        summaryClosedWithoutID = current.batchID == nil
    }

    func cancel() {
        if demo == nil { coordinator.cancel() }
    }

    /// Why a chosen import was refused (`RestoreGate` closed). No discard is offered here: a restore whose apply
    /// failed part way is retried at launch, and throwing it away could leave a mixed library.
    enum RestoreBlock {
        /// The restore is still being copied: closing the app now would throw the copy away.
        case preparing
        /// Anything else: the next launch applies the restore (or retries it, or drops an incomplete staging).
        case relaunch
    }

    var restoreBlock: RestoreBlock? {
        guard demo == nil, coordinator.blockedByRestore else { return nil }
        return Self.restoreStage
    }

    private static var restoreStage: RestoreBlock {
        if case .staging = BackupCoordinator.shared.state { return .preparing }
        return .relaunch
    }

    func dismissBlockedByRestore() {
        coordinator.dismissBlockedByRestore()
    }

    func importFolder(_ url: URL) {
        coordinator.importFolder(url)
    }

    func importFiles(_ urls: [URL]) {
        coordinator.importFiles(urls)
    }

    /// What the system picker returned (`importPicker`): folders are scanned, files imported as they are. A folder
    /// that was asked for is taken as one even if its URL does not say so.
    func importPicked(_ urls: [URL], askedFolder: Bool) {
        let folders: [URL] = urls.filter { (url: URL) -> Bool in url.hasDirectoryPath }
        let files: [URL] = urls.filter { (url: URL) -> Bool in !url.hasDirectoryPath }
        if askedFolder && folders.isEmpty {
            if let first: URL = urls.first { importFolder(first) }
            return
        }
        for folder: URL in folders { importFolder(folder) }
        importFiles(files)
    }

    func loadEntries() async -> [InboxEntry] {
        if demo != nil { return Self.demoEntries }
        return await coordinator.inboxEntries()
    }

    func dismiss(entry: InboxEntry) async {
        if demo != nil { return }
        await coordinator.dismissInboxEntry(id: entry.id)
    }

    /// Invented names and sizes for the UI-test states.
    private static let demoEntries: [InboxEntry] = [
        InboxEntry(id: 1, fileName: "traccia-prova-01.m4a", reason: .unreadable, byteSize: 4_812_345,
                   failedAt: 1_765_000_000_000, sourceKind: nil),
        InboxEntry(id: 2, fileName: "registrazione-vuota.mp3", reason: .empty, byteSize: 0,
                   failedAt: 1_765_000_100_000, sourceKind: nil),
        InboxEntry(id: 3, fileName: "demo-troncata.flac", reason: .truncated, byteSize: 12_300_000,
                   failedAt: 1_765_000_200_000, sourceKind: nil),
        InboxEntry(id: 4, fileName: "esempio-protetto.m4p", reason: .drm, byteSize: 7_654_321,
                   failedAt: 1_765_000_300_000, sourceKind: nil),
        InboxEntry(id: 5, fileName: "documento-di-prova.pdf", reason: .unsupported, byteSize: 250_000,
                   failedAt: 1_765_000_400_000, sourceKind: nil),
        InboxEntry(id: 6, fileName: "nome-con-un-titolo-molto-lungo-inventato-per-provare-il-ritorno-a-capo.wav",
                   reason: .noMatch, byteSize: 30_100_000, failedAt: 1_765_000_500_000, sourceKind: nil),
    ]
}
