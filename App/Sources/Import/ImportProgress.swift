import Foundation
import SonanceCore

// Sendable values the importer publishes (ADR 0030 #8, #9). Counts and fractions only: never a file name, a folder
// name or a path (the repository and the shared report are public).

/// Totals since the app started (Diagnostics, "Import: N importati · ...").
struct ImportSessionStats: Sendable, Equatable {
    var batches: Int = 0
    var imported: Int = 0
    var duplicates: Int = 0
    var failed: Int = 0
    var bytesImported: Int64 = 0
    /// Files that left the queue (imported + duplicates + failed) while the importer was working.
    var processed: Int = 0
    /// Seconds the importer spent on those files.
    var activeSeconds: Double = 0
    /// Failed files by `InboxReason.rawValue`.
    var failedByReason: [String: Int] = [:]

    var filesPerMinute: Int {
        if activeSeconds < 1 || processed == 0 { return 0 }
        return Int((Double(processed) / activeSeconds * 60).rounded())
    }

    /// One line for the Diagnostics report (Italian, like the rest of the report).
    var summaryText: String {
        if batches == 0 { return "Import: nessuno in questa sessione" }
        return "Import: \(imported) importati · \(duplicates) doppioni · \(failed) in Inbox · \(filesPerMinute) file/min"
    }

    /// "reason=count" pairs sorted by reason, for the one log line of a batch ("none" when empty).
    static func reasonText(_ reasons: [String: Int]) -> String {
        if reasons.isEmpty { return "none" }
        let keys: [String] = reasons.keys.sorted()
        return keys.map { (key: String) -> String in "\(key)=\(reasons[key] ?? 0)" }.joined(separator: ",")
    }
}

/// Why a batch stopped on an error (`ImportProgress.Phase.failed`). Not the file's fault: nothing goes to the Inbox.
enum ImportFailure: String, Sendable {
    /// The library folders cannot be created (`Audio/`, `Staging/`).
    case storageUnavailable
    /// The device is full.
    case outOfSpace
    /// The library database refused a read or a write.
    case database
    /// Any other file-system error.
    case storage
}

/// What the importer is doing now. The UI shows `currentIndex` of `total`, the counters and the speed.
struct ImportProgress: Sendable, Equatable {
    enum Phase: String, Sendable {
        case idle
        /// Listing a source (a large folder or an SMB share can take a while).
        case scanning
        case importing
        /// Stopped on purpose because the app left the foreground, with files still queued. It continues at the next
        /// foreground (`ImportCoordinator.sceneDidBecomeActive`).
        case paused
        /// The batch stopped on a storage or database error (disk full, ...): `failure` says why. What was
        /// imported stays; the queued files are tried again at the next foreground, once per foreground.
        case failed
    }

    var phase: Phase = .idle
    var sourceKind: ImportSourceKind? = nil
    var batchID: Int64? = nil
    /// Files of the current batch.
    var total: Int = 0
    var imported: Int = 0
    var duplicates: Int = 0
    var failed: Int = 0
    var queued: Int = 0
    /// 1-based position of the file being processed (0 when idle).
    var currentIndex: Int = 0
    var filesPerMinute: Int = 0
    /// Failed files of the current batch by `InboxReason.rawValue`.
    var failedByReason: [String: Int] = [:]
    var session: ImportSessionStats = ImportSessionStats()
    /// Why the batch stopped, with `.failed`; nil otherwise. A code: the UI shows localized text.
    var failure: ImportFailure? = nil
    /// Counts the failures since launch (set with `.failed`): the UI closes one failure, not a batch for good.
    var failureSerial: Int = 0

    /// Scanning or importing (not paused, not idle).
    var isRunning: Bool { return phase == .scanning || phase == .importing }

    /// 0...1 over the current batch (0 while scanning).
    var fraction: Double {
        if total <= 0 { return 0 }
        return min(1, max(0, Double(total - queued) / Double(total)))
    }
}

/// What `Importer.enqueue` found in a source.
struct ImportEnqueueResult: Sendable, Equatable {
    /// Nil when nothing was queued (no new file, or the source could not be read).
    var batchID: Int64? = nil
    /// Audio files queued.
    var queued: Int = 0
    /// Files of another format, stored in the Inbox as unsupported.
    var unsupported: Int = 0
    /// Hidden, system, side files and files that are already known.
    var skipped: Int = 0
    /// Files left out because they changed a moment ago (a copy in progress); a rescan follows.
    var deferred: Int = 0
    /// The source could not be listed.
    var listingFailed: Bool = false
    /// A restore is staged or waiting for the next launch (`RestoreGate`): nothing was listed, queued or touched.
    var blockedByRestore: Bool = false
    /// `importRecord` only: the files that were judged no good.
    var refusedPaths: Set<String> = []
}

/// A file in the Inbox "Da rivedere" (a failed import). The name is shown on screen only, never logged.
struct InboxEntry: Sendable, Equatable, Identifiable {
    let id: Int64
    let fileName: String
    let reason: InboxReason
    let byteSize: Int64
    /// Milliseconds since 1970.
    let failedAt: Int64
    let sourceKind: ImportSourceKind?
}

/// Plain read-out of a stored track, for the tests of the import and for Diagnostics-style summaries. Strings only,
/// so test code never touches `SonanceData` types (the test bundle links its own copy of that module).
struct ImportedTrackInfo: Sendable, Equatable {
    let title: String
    let artists: [String]
    let albumTitle: String?
    let contentHash: String
    let fileExtension: String
    /// `RecognitionKind.rawValue`.
    let recognition: String
    let sourceName: String?
    let durationMs: Int?
    let sampleRate: Int?
    let channels: Int?
}

/// Plain read-out of a stored album (same reason as `ImportedTrackInfo`).
struct ImportedAlbumInfo: Sendable, Equatable {
    let title: String
    let albumArtist: String?
    let trackCount: Int
    let hasPalette: Bool
    /// Cover file name in `Covers/` (ADR 0032 #5), nil when none was saved.
    var coverFile: String? = nil
}
