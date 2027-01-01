import Foundation
import SonanceCore
import SonanceData

/// How the import took a file of the mailbox.
enum MailboxImportOutcome: Sendable, Equatable {
    /// Judged. `isInLibrary` false: it is in "Da rivedere" with its reason.
    case settled(isInLibrary: Bool)
    /// Still queued, or not taken at all (background, full disk, a restore): to be handed over again later.
    case suspended
    /// The user stopped the import.
    case cancelled
}

/// One file of the mailbox, in `Library/Mailbox/<request ID>/<name>` (slice 10.6). It enters like a file opened from another
/// app. The bookmark is the place inside the folder, not a system bookmark: a batch cut short is found again after a
/// relaunch, and the same file is not queued twice. The file is the model's: it stays until the request is closed.
struct MailboxImportSource: ImportSource {
    private static let mark: String = "mailbox"

    let root: URL
    let id: String
    let name: String

    init(root: URL, id: String, name: String) {
        self.root = root
        self.id = id
        self.name = name
    }

    /// nil for the bookmark of any other opened file.
    static func resume(bookmark: Data, root: URL) -> MailboxImportSource? {
        guard let text: String = String(data: bookmark, encoding: .utf8) else { return nil }
        let parts: [Substring] = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, String(parts[0]) == mark, MailboxID.isValid(String(parts[1])) else { return nil }
        let name: String = String(parts[2])
        guard MailboxFileName.safe(name) == name else { return nil }
        return MailboxImportSource(root: root, id: String(parts[1]), name: name)
    }

    static func folder(of id: String, in root: URL) -> URL {
        return root.appending(path: id, directoryHint: .isDirectory)
    }

    /// In the folder of a request the import has judged: whatever becomes of the app, only the request is left to remove.
    /// No delivered file can have this name (`MailboxFileName.safe`).
    static func settledMark(of id: String, in root: URL) -> URL {
        return folder(of: id, in: root).appending(path: ".settled", directoryHint: .notDirectory)
    }

    var url: URL {
        return MailboxImportSource.folder(of: id, in: root).appending(path: name, directoryHint: .notDirectory)
    }

    private var relativePath: String { return "0/" + name }

    var kind: ImportSourceKind { return .openedURL }
    var excludedTopLevelFolders: [String] { return [] }
    /// The request was given up, or the batch comes from a backup: nothing goes to "Da rivedere".
    var isGone: Bool { return !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool { return false }
    func openAccess() -> ImportAccess { return ImportAccess(startedURLs: []) }
    func makeBookmark() -> Data? { return Data([MailboxImportSource.mark, id, name].joined(separator: "/").utf8) }

    func listFiles() throws -> ImportFileList {
        guard let size: Int = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return ImportFileList(files: [], deferred: 0)
        }
        return ImportFileList(files: [ImportListedFile(relativePath: relativePath, byteSize: Int64(size))], deferred: 0)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        return relativePath == self.relativePath ? url : nil
    }
}

extension Importer {
    /// A file of the mailbox. Returns when the importer has nothing more to do. A batch already queued for this file goes
    /// on, also after a relaunch: it is never queued twice. A file that entered the library before (the app was closed
    /// before the request was removed) has the same bytes, so the import counts it as a duplicate.
    func importDelivered(_ source: MailboxImportSource) async -> MailboxImportOutcome {
        let waiting: [ImportBatchRecord] = (try? await store.unfinishedImportBatches()) ?? []
        let bookmark: Data? = source.makeBookmark()
        let queued: ImportBatchRecord? = waiting.first { (batch: ImportBatchRecord) -> Bool in
            batch.sourceKind == .openedURL && batch.bookmark == bookmark
        }
        let batchID: Int64
        if let queued: ImportBatchRecord = queued {
            batchID = queued.id
            kick()
        } else {
            guard let created: Int64 = await enqueue(source, announce: false).batchID else { return .suspended }
            batchID = created
        }
        await waitUntilIdle()
        guard let left: [ImportBatchRecord] = try? await store.unfinishedImportBatches(),
            let counts: ImportCounts = try? await store.importCounts(batchID: batchID)
        else { return .suspended }
        if left.contains(where: { (batch: ImportBatchRecord) -> Bool in batch.id == batchID }) { return .suspended }
        if counts.queued > 0 { return .cancelled }
        return .settled(isInLibrary: counts.done + counts.duplicate > 0)
    }
}
