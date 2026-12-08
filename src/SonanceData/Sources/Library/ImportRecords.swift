import Foundation
import SonanceCore

// Sendable value types of the import queue (slice 4.2, ADR 0030 #7, migration 2). Relative paths live here, in the
// local database, and nowhere else: never in logs, reports or error values.

/// State of one file of a batch.
public enum ImportItemState: String, Sendable, Equatable, CaseIterable {
    /// Not processed yet (the only state that resumes).
    case queued
    /// Copied into the library and inserted.
    case done
    /// Already in the library (counted, not inserted).
    case duplicate
    /// Rejected, with an `InboxReason` (Inbox "Da rivedere").
    case failed
}

/// State of a batch.
public enum ImportBatchState: String, Sendable, Equatable, CaseIterable {
    case running
    case finished
    case cancelled
}

/// One file to enqueue. `failure` set means the file is already known to be unimportable (an unsupported format):
/// it is stored as a failed item and never processed.
public struct NewImportItem: Sendable, Equatable {
    /// "/" separated, relative to the source root; unique within a batch (a repeat is ignored).
    public var relativePath: String
    public var byteSize: Int64
    public var failure: InboxReason?

    public init(relativePath: String, byteSize: Int64, failure: InboxReason? = nil) {
        self.relativePath = relativePath
        self.byteSize = byteSize
        self.failure = failure
    }
}

public struct ImportBatchRecord: Sendable, Equatable {
    public let id: Int64
    public let sourceKind: ImportSourceKind
    /// What the source needs to be re-opened after a relaunch (nil for the Documents inbox).
    public let bookmark: Data?
    public let state: ImportBatchState
    public let createdAt: Int64
    public let updatedAt: Int64
}

public struct ImportItemRecord: Sendable, Equatable {
    public let id: Int64
    public let batchID: Int64
    /// Nil only for a damaged row whose batch has an unknown source kind.
    public let sourceKind: ImportSourceKind?
    public let relativePath: String
    public let byteSize: Int64
    public let state: ImportItemState
    /// Set for a failed item; an unknown stored reason reads as `.unreadable`.
    public let reason: InboxReason?
    public let trackID: Int64?
    public let albumArtistTagged: Bool
    public let updatedAt: Int64
}

/// Items of one batch by state.
public struct ImportCounts: Sendable, Equatable {
    public var queued: Int
    public var done: Int
    public var duplicate: Int
    public var failed: Int
    /// The failed items by reason (sums to `failed`).
    public var failedByReason: [InboxReason: Int]

    public init(
        queued: Int = 0,
        done: Int = 0,
        duplicate: Int = 0,
        failed: Int = 0,
        failedByReason: [InboxReason: Int] = [:]
    ) {
        self.queued = queued
        self.done = done
        self.duplicate = duplicate
        self.failed = failed
        self.failedByReason = failedByReason
    }

    public var total: Int { return queued + done + duplicate + failed }

    /// Items that no longer wait.
    public var processed: Int { return done + duplicate + failed }
}

/// What `LibraryStore.createImportBatchSkippingActive` did.
public struct ImportBatchCreation: Sendable, Equatable {
    /// Nil when every file was already waiting in a running batch and nothing was created.
    public let batchID: Int64?
    /// Files left out because they were already queued.
    public let skipped: Int

    public init(batchID: Int64?, skipped: Int) {
        self.batchID = batchID
        self.skipped = skipped
    }
}
