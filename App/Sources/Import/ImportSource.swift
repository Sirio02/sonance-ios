import Foundation
import SonanceCore

/// One file a source found: its path relative to the source root ("/" separated) and its size.
struct ImportListedFile: Sendable, Equatable {
    let relativePath: String
    let byteSize: Int64
}

/// What `ImportSource.listFiles` found.
struct ImportFileList: Sendable {
    let files: [ImportListedFile]
    /// Files left out on purpose because they changed a moment ago.
    let deferred: Int
}

/// What `ImportSource.listFiles` and `makeBookmark` produced, in one piece.
struct ImportListing: Sendable {
    let files: [ImportListedFile]
    /// What the source needs to be re-opened after a relaunch (stored in `import_batch.bookmark`).
    let bookmark: Data?
    /// Files left out on purpose because they changed a moment ago (an iTunes copy still in progress); a later scan
    /// picks them up.
    let deferred: Int
}

/// Open security-scoped access to a source's URLs. `end()` balances `openAccess()`.
struct ImportAccess: Sendable {
    private let startedURLs: [URL]

    init(startedURLs: [URL]) {
        self.startedURLs = startedURLs
    }

    func end() {
        for url: URL in startedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

/// Where files come from (ADR 0012 `ImportSource`, ADR 0030 #1). A source yields candidate files into the one
/// import queue; the pipeline does not know more about it than its kind. Implementations are value types, so they
/// can be handed to the importer actor.
protocol ImportSource: Sendable {
    var kind: ImportSourceKind { get }
    /// Top-level folders `ImportCandidate.classify` skips for this source.
    var excludedTopLevelFolders: [String] { get }
    /// Top-level folders whose name starts with one of these are skipped too (a backup folder in `Documents/`,
    /// ADR 0033 #5). Empty by default.
    var excludedTopLevelFolderPrefixes: [String] { get }
    /// Whether the original at `url` is removed once its file left the queue: after a successful ingest or a confirmed
    /// duplicate (`failed` false) for the Documents inbox; after any outcome for a file iOS copied into
    /// `Documents/Inbox/` when it was opened in another app; never for a folder or in-place files.
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool
    /// Starts security-scoped access (a no-op for URLs that are not scoped). Balance it with `ImportAccess.end()`.
    func openAccess() -> ImportAccess
    /// A bookmark that lets a later launch re-open this source; nil when there is nothing to restore.
    /// Call it while access is open.
    func makeBookmark() -> Data?
    /// Every regular file below the source, relative paths, hidden files skipped. Blocking: call off the main actor.
    func listFiles() throws -> ImportFileList
    /// The file URL of a relative path produced by `listFiles`; nil for a path that does not belong to the source.
    func fileURL(forRelativePath relativePath: String) -> URL?
    /// What is known about a file from elsewhere; nil: its tags say everything. Reads the disk.
    func recordFacts(forRelativePath relativePath: String) -> ImportRecordFacts?
    /// The files were thrown away on purpose: what is left of the batch is dropped, nothing goes to the Inbox.
    var isGone: Bool { get }
    /// The batch ended or was cancelled: what the source kept only for it can go.
    func finish()
}

extension ImportSource {
    func recordFacts(forRelativePath relativePath: String) -> ImportRecordFacts? { return nil }
    func finish() {}
    var isGone: Bool { return false }
    var excludedTopLevelFolderPrefixes: [String] { return [] }
}

enum ImportSourceError: Error, Sendable {
    case cannotEnumerate
}

// MARK: - Directory scan shared by the folder and the Documents sources

enum DirectoryScanner {
    /// Upper bound on files of one scan, so a pathological tree cannot exhaust memory.
    static let maximumFiles: Int = 200_000

    /// Recursive listing of regular files. Top-level folders named in `excludedTopLevelFolders` or starting with one
    /// of `excludedTopLevelFolderPrefixes`, hidden items, packages and system junk folders are not entered (so a
    /// backup folder with thousands of audio files is never even walked).
    /// With `minimumAge` set, files modified less than that many seconds ago are left out and counted in
    /// `deferred`: a copy in progress must not be read half written. A date in the future (a PC clock ahead) counts
    /// as settled, or the file would be deferred forever; the size check before import still catches a growing file.
    static func list(
        root: URL,
        excludedTopLevelFolders: [String],
        excludedTopLevelFolderPrefixes: [String] = [],
        minimumAge: TimeInterval? = nil
    ) throws -> ImportFileList {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let enumerator: FileManager.DirectoryEnumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: options,
            errorHandler: { (_: URL, _: Error) -> Bool in return true }
        ) else {
            throw ImportSourceError.cannotEnumerate
        }
        let rootComponents: [String] = root.standardizedFileURL.pathComponents
        var files: [ImportListedFile] = []
        var deferred: Int = 0
        let now: Date = Date()
        var visited: Int = 0
        while let object: Any = enumerator.nextObject() {
            visited += 1
            if visited % 256 == 0 && Task.isCancelled { throw CancellationError() }
            guard let url: URL = object as? URL else { continue }
            let components: [String] = url.standardizedFileURL.pathComponents
            if components.count <= rootComponents.count || Array(components.prefix(rootComponents.count)) != rootComponents {
                continue
            }
            let relative: [String] = Array(components.dropFirst(rootComponents.count))
            guard let values: URLResourceValues = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                let name: String = (relative.last ?? "").lowercased()
                let isExcluded: Bool = relative.count == 1
                    && ImportCandidate.isExcludedTopLevelFolder(
                        name, folders: excludedTopLevelFolders, prefixes: excludedTopLevelFolderPrefixes)
                if isExcluded || ImportCandidate.ignoredNames.contains(name) || BackupNaming.isBackupFolderName(name) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true else { continue }
            if let minimumAge: TimeInterval = minimumAge {
                let modified: Date = values.contentModificationDate ?? now
                let age: TimeInterval = now.timeIntervalSince(modified)
                if age >= 0 && age < minimumAge {
                    deferred += 1
                    continue
                }
            }
            let size: Int64 = Int64(values.fileSize ?? 0)
            files.append(ImportListedFile(relativePath: relative.joined(separator: "/"), byteSize: size))
            if files.count >= maximumFiles { break }
        }
        return ImportFileList(files: files, deferred: deferred)
    }

    /// `root` plus a relative path, refusing "." and ".." components.
    static func resolve(root: URL, relativePath: String) -> URL? {
        let parts: [Substring] = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        if parts.isEmpty { return nil }
        var url: URL = root
        for part: Substring in parts {
            if part == "." || part == ".." { return nil }
            url = url.appending(path: String(part), directoryHint: .notDirectory)
        }
        return url
    }
}

// MARK: - Folder picked by the user

/// A folder from the picker (also a PC share over SMB, mounted in Files). Scanned recursively. The bookmark lets a
/// batch resume after a relaunch (on iOS a bookmark made from a scoped URL carries the scope: `.withSecurityScope`
/// is macOS only).
struct FolderImportSource: ImportSource {
    let root: URL

    var kind: ImportSourceKind { return .folder }
    var excludedTopLevelFolders: [String] { return [] }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool { return false }

    func openAccess() -> ImportAccess {
        let started: Bool = root.startAccessingSecurityScopedResource()
        return ImportAccess(startedURLs: started ? [root] : [])
    }

    func makeBookmark() -> Data? {
        return try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func listFiles() throws -> ImportFileList {
        return try DirectoryScanner.list(root: root, excludedTopLevelFolders: excludedTopLevelFolders)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        return DirectoryScanner.resolve(root: root, relativePath: relativePath)
    }

    /// The source of a stored bookmark; nil when it no longer resolves (the folder was removed or the share is gone).
    static func resume(bookmark: Data) -> FolderImportSource? {
        var stale: Bool = false
        guard let url: URL = try? URL(
            resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale
        ) else { return nil }
        return FolderImportSource(root: url)
    }
}

// MARK: - Documents inbox

/// `Documents/`, filled by iTunes File Sharing or Files (ADR 0022 #4, ADR 0030 #1). The app's own `Logs`,
/// `Diagnostics` and `Inbox` folders are never entered. Originals are deleted after ingest.
struct DocumentsInboxImportSource: ImportSource {
    let root: URL
    /// Seconds a file must have been untouched before it is imported (iTunes File Sharing copies in place).
    let minimumAge: TimeInterval

    init(root: URL = URL.documentsDirectory, minimumAge: TimeInterval = 10) {
        self.root = root
        self.minimumAge = minimumAge
    }

    var kind: ImportSourceKind { return .documentsInbox }
    var excludedTopLevelFolders: [String] { return ImportCandidate.documentsSystemFolders }
    var excludedTopLevelFolderPrefixes: [String] { return ImportCandidate.documentsSystemFolderPrefixes }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool { return !failed }

    func openAccess() -> ImportAccess {
        return ImportAccess(startedURLs: [])
    }

    func makeBookmark() -> Data? {
        return nil
    }

    func listFiles() throws -> ImportFileList {
        return try DirectoryScanner.list(
            root: root, excludedTopLevelFolders: excludedTopLevelFolders,
            excludedTopLevelFolderPrefixes: excludedTopLevelFolderPrefixes, minimumAge: minimumAge)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        return DirectoryScanner.resolve(root: root, relativePath: relativePath)
    }
}

// MARK: - Picked files and an opened URL

/// Files from the multi-file picker (`.files`) or one URL handed over by "Apri con" / Share (`.openedURL`, opened
/// in place). The path of file `n` is "n/<file name>", so names that repeat in different folders stay unique and
/// no two picked files ever count as the same folder. An entry is nil after a resume when its bookmark is gone.
struct PickedFilesImportSource: ImportSource {
    let kind: ImportSourceKind
    let urls: [URL?]

    init(kind: ImportSourceKind, urls: [URL]) {
        self.kind = kind
        self.urls = urls.map { (url: URL) -> URL? in url }
    }

    private init(kind: ImportSourceKind, resolved: [URL?]) {
        self.kind = kind
        self.urls = resolved
    }

    var excludedTopLevelFolders: [String] { return [] }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool {
        return kind == .openedURL && ImportPath.isInSystemInbox(pathComponents: url.standardizedFileURL.pathComponents)
    }

    func openAccess() -> ImportAccess {
        var started: [URL] = []
        for entry: URL? in urls {
            if let url: URL = entry, url.startAccessingSecurityScopedResource() {
                started.append(url)
            }
        }
        return ImportAccess(startedURLs: started)
    }

    /// A property list of one bookmark per URL (empty data where a bookmark could not be made).
    func makeBookmark() -> Data? {
        var bookmarks: [Data] = []
        for entry: URL? in urls {
            var data: Data = Data()
            if let url: URL = entry, let made: Data = try? url.bookmarkData(
                options: [], includingResourceValuesForKeys: nil, relativeTo: nil
            ) {
                data = made
            }
            bookmarks.append(data)
        }
        return try? PropertyListEncoder().encode(bookmarks)
    }

    func listFiles() throws -> ImportFileList {
        var files: [ImportListedFile] = []
        for (index, entry) in urls.enumerated() {
            guard let url: URL = entry else { continue }
            let values: URLResourceValues? = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == false { continue }
            let size: Int64 = Int64(values?.fileSize ?? 0)
            files.append(ImportListedFile(relativePath: "\(index)/\(url.lastPathComponent)", byteSize: size))
        }
        return ImportFileList(files: files, deferred: 0)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        guard let first: Substring = relativePath.split(separator: "/", omittingEmptySubsequences: true).first,
              let index: Int = Int(first), index >= 0, index < urls.count
        else { return nil }
        return urls[index]
    }

    static func resume(kind: ImportSourceKind, bookmark: Data) -> PickedFilesImportSource? {
        guard let bookmarks: [Data] = try? PropertyListDecoder().decode([Data].self, from: bookmark) else { return nil }
        var resolved: [URL?] = []
        for data: Data in bookmarks {
            var stale: Bool = false
            if !data.isEmpty, let url: URL = try? URL(
                resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale
            ) {
                resolved.append(url)
            } else {
                resolved.append(nil)
            }
        }
        return PickedFilesImportSource(kind: kind, resolved: resolved)
    }
}

// MARK: - Resume

enum ImportSourceFactory {
    /// Rebuilds the source of an unfinished batch after a relaunch. Nil when it cannot be re-opened.
    static func resume(
        kind: ImportSourceKind,
        bookmark: Data?,
        documentsRoot: URL,
        documentsMinimumAge: TimeInterval = 10,
        discoverRoot: URL,
        mailboxRoot: URL
    ) -> (any ImportSource)? {
        switch kind {
        case .documentsInbox:
            return DocumentsInboxImportSource(root: documentsRoot, minimumAge: documentsMinimumAge)
        case .folder:
            guard let data: Data = bookmark else { return nil }
            return FolderImportSource.resume(bookmark: data)
        case .files, .openedURL:
            guard let data: Data = bookmark else { return nil }
            if let delivered: MailboxImportSource = MailboxImportSource.resume(bookmark: data, root: mailboxRoot) {
                return delivered
            }
            return PickedFilesImportSource.resume(kind: kind, bookmark: data)
        case .discover:
            return DiscoverImportSource.resume(bookmark: bookmark, root: discoverRoot)
        }
    }
}
