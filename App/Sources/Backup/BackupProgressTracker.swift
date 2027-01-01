import Foundation

/// Counts the files and bytes of one export or staging and hands coalesced snapshots to a sink (at most about six a
/// second, plus every phase change). Deliberately not `Sendable`: it lives inside one engine call and is only used by
/// the task that runs it.
final class BackupProgressTracker {
    private(set) var current: BackupProgress
    private let sink: @Sendable (BackupProgress) -> Void
    private var lastSent: ContinuousClock.Instant? = nil

    init(filesTotal: Int, bytesTotal: Int64, sink: @escaping @Sendable (BackupProgress) -> Void) {
        var start: BackupProgress = BackupProgress()
        start.filesTotal = filesTotal
        start.bytesTotal = bytesTotal
        self.current = start
        self.sink = sink
        publish(force: true)
    }

    func enter(_ phase: BackupPhase) {
        current.phase = phase
        publish(force: true)
    }

    /// Updates the totals once they are known (after the snapshot and the file listing).
    func setTotals(files: Int, bytes: Int64) {
        current.filesTotal = files
        current.bytesTotal = bytes
        publish(force: true)
    }

    func addBytes(_ count: Int64) {
        let added: (partialValue: Int64, overflow: Bool) = current.bytesDone.addingReportingOverflow(max(0, count))
        current.bytesDone = added.overflow ? Int64.max : added.partialValue
        publish()
    }

    func fileDone() {
        current.filesDone += 1
        publish()
    }

    /// A file that needed no copy (already in the library): its bytes count as done at once.
    func skipFile(bytes: Int64) {
        addBytes(bytes)
        fileDone()
    }

    func finish() {
        publish(force: true)
    }

    private func publish(force: Bool = false) {
        let now: ContinuousClock.Instant = ContinuousClock.now
        if !force, let last: ContinuousClock.Instant = lastSent, last.duration(to: now) < .milliseconds(160) { return }
        lastSent = now
        sink(current)
    }
}
