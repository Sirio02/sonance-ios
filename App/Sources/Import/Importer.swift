import Foundation
import SonanceCore
import SonanceData

/// A failure of the app's own storage (disk full, directory gone) or of the database: not the file's fault, so the
/// file is not rejected and the batch stops where it is (its queued items resume at the next launch or foreground).
enum ImportPipelineError: Error, Sendable {
    case storage(StorageFault)
}

/// The one import pipeline (ADR 0030 #8): serial, off the main actor, resumable. A source is listed into an
/// `import_batch` of `import_item`s in the database; one drain task then takes the queued items in order and, per
/// file, probes (size + partial key), dedups, stages a hashed copy, validates it with the decoder, reads tags and
/// cover, moves it to `Audio/<sha256>.<ext>` and inserts the track. Failures go to the Inbox with a reason.
///
/// Progress goes out through `progressUpdates` (a coalescing stream, at most about four updates a second).
/// Logs and the progress snapshot carry counts only, never a file name, a folder name or a path.
actor Importer {
    enum StopMode {
        case none
        case pause
        case cancel
    }

    enum RunResult {
        case finished
        case stopped
        case failed
    }

    enum ItemOutcome {
        /// Track stored and item marked done in one transaction already.
        case imported(bytes: Int64)
        /// The file was still changing: its item is removed and the next scan picks the file up.
        case deferred
        case duplicate(trackID: Int64?)
        /// The file is already a track of the library whose audio file was missing (a backup restored without audio,
        /// ADR 0033 #4): its bytes are back under the track's name. Counted as imported, stored as a duplicate item
        /// (the track itself is untouched, so no recognition and no compilation regrouping).
        case relinked(trackID: Int64, bytes: Int64)
        case failed(InboxReason)
        case cancelled
    }

    let layout: LibraryLayout
    let store: LibraryStore
    let documentsRoot: URL
    let documentsMinimumAge: TimeInterval
    private let rescanDelay: Duration
    var sources: [Int64: any ImportSource] = [:]
    var drainTask: Task<Void, Never>? = nil
    var rerunRequested: Bool = false
    /// The Documents scan in flight: a second request while one runs waits for it and shares its result.
    private var documentsScan: Task<ImportEnqueueResult, Never>? = nil
    private var rescanTask: Task<Void, Never>? = nil
    /// Rescans scheduled since the last foreground (a file whose date never settles must not keep the app scanning).
    private var rescansSinceForeground: Int = 0
    private var inForeground: Bool = true
    /// Why the last batch stopped on an error, shown with `.failed`.
    var failure: ImportFailure? = nil
    /// Batches that stopped on an error since the last foreground: the drain skips them, so a batch is tried at most
    /// once per foreground and a new batch does not wait behind a failed one.
    var failedBatchesThisForeground: Set<Int64> = []
    /// Failures since launch (`ImportProgress.failureSerial`).
    var failureSerial: Int = 0
    /// Covers whose palette could not be stored in the current batch (counted, never thrown).
    var paletteFailures: Int = 0
    var stopMode: StopMode = .none
    private var started: Bool = false
    var progress: ImportProgress = ImportProgress()
    var session: ImportSessionStats = ImportSessionStats()
    private var lastPublish: ContinuousClock.Instant? = nil
    /// Albums whose palette was already set in the current batch (a cover is decoded once per album).
    var paletteDone: Set<Int64> = []
    /// Albums whose cover file was handled in the current batch (saved, or already present).
    var coverDone: Set<Int64> = []
    /// Originals whose outcome is stored, deleted together after the next checkpoint (`discardOriginals`).
    var originalsToDiscard: [JudgedOriginal] = []
    /// Path to size of the Documents files in the hands of the drain: being read, waiting to be deleted, or deleted since
    /// the last Documents scan began. A scan never queues them again: it may have listed them while they were there.
    var takenOriginals: [String: Int64] = [:]
    /// Those of `takenOriginals` that are deleted: forgotten when the next Documents scan begins.
    var deletedOriginals: [String] = []
    private let continuation: AsyncStream<ImportProgress>.Continuation
    /// Latest progress, coalesced (only the newest value is kept). One consumer.
    nonisolated let progressUpdates: AsyncStream<ImportProgress>

    init(
        layout: LibraryLayout,
        store: LibraryStore,
        documentsRoot: URL = URL.documentsDirectory,
        documentsMinimumAge: TimeInterval = 10,
        rescanDelay: Duration = .seconds(15)
    ) {
        self.layout = layout
        self.store = store
        self.documentsRoot = documentsRoot
        self.documentsMinimumAge = documentsMinimumAge
        self.rescanDelay = rescanDelay
        let pair: (stream: AsyncStream<ImportProgress>, continuation: AsyncStream<ImportProgress>.Continuation) =
            AsyncStream<ImportProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.progressUpdates = pair.stream
        self.continuation = pair.continuation
    }

    /// An importer with its own library under `root` and its own database: for tests, which must not touch the real
    /// library. `documentsRoot` plays the role of `Documents/` for the inbox source.
    static func standalone(
        root: URL,
        documentsRoot: URL,
        documentsMinimumAge: TimeInterval = 10,
        rescanDelay: Duration = .seconds(15)
    ) throws -> Importer {
        let layout: LibraryLayout = LibraryLayout(root: root)
        try layout.prepareDirectories()
        let store: LibraryStore = try LibraryStore(databaseURL: layout.databaseURL)
        return Importer(
            layout: layout, store: store, documentsRoot: documentsRoot, documentsMinimumAge: documentsMinimumAge,
            rescanDelay: rescanDelay)
    }

    // MARK: - Launch and control

    /// At launch (once): deletes staging leftovers, drops old bookkeeping, resumes unfinished batches and scans the
    /// Documents inbox.
    func start() async {
        if started { return }
        started = true
        inForeground = true
        try? layout.prepareDirectories()
        layout.removeStagingLeftovers()
        _ = try? await store.pruneImportHistory()
        kick()
        _ = await scanDocumentsInbox()
    }

    /// The scene became active: continues unfinished batches. Only after a real stay in the background
    /// (`enteredBackground`, `pause`) does it retry batches that failed and allow the delayed rescans again, so
    /// pulling down Control Center or answering a system alert never retries a failed batch.
    func resumeUnfinished() {
        let fromBackground: Bool = !inForeground
        inForeground = true
        if fromBackground {
            rescansSinceForeground = 0
            failedBatchesThisForeground.removeAll()
        }
        kick()
    }

    /// The app went to the background (whether or not an import runs): no more delayed rescans until it is back.
    func enteredBackground() {
        inForeground = false
        rescanTask?.cancel()
        rescanTask = nil
    }

    /// The background grace ran out: pauses, unless the app is already back in the foreground (a pause request that
    /// arrives late must not stop the drain `resumeUnfinished` just started).
    func backgroundTimeExpired() async {
        if inForeground { return }
        await pause()
    }

    /// Stops after the current file without losing anything; the queue stays and `resumeUnfinished` continues it.
    func pause() async {
        inForeground = false
        rescanTask?.cancel()
        rescanTask = nil
        stopMode = .pause
        drainTask?.cancel()
        await drainTask?.value
        if progress.phase == .importing || progress.phase == .scanning {
            progress.phase = .paused
            publish(force: true)
        }
    }

    /// Stops and marks every unfinished batch cancelled (what is already imported stays). The queued files of a
    /// cancelled Documents batch are remembered (path and size): a later scan does not queue them again until the
    /// file changes or disappears.
    func cancelAll() async {
        // A Documents scan in flight would store its batch after the cancel: let it finish, then cancel that too.
        if let scan: Task<ImportEnqueueResult, Never> = documentsScan {
            _ = await scan.value
        }
        stopMode = .cancel
        rescanTask?.cancel()
        rescanTask = nil
        drainTask?.cancel()
        await drainTask?.value
        if let batches: [ImportBatchRecord] = try? await store.unfinishedImportBatches() {
            for batch: ImportBatchRecord in batches {
                await cancel(batch)
            }
        }
        progress.phase = .idle
        progress.failure = nil
        progress.queued = 0
        publish(force: true)
    }

    /// Returns when no drain is running (tests, and "wait for the import to finish").
    func waitUntilIdle() async {
        while let task: Task<Void, Never> = drainTask {
            await task.value
        }
    }

    /// Test support.
    func currentProgress() -> ImportProgress {
        return progress
    }

    // MARK: - Sources

    func importFolder(_ url: URL) async -> ImportEnqueueResult {
        return await enqueue(FolderImportSource(root: url), announce: true)
    }

    func importFiles(_ urls: [URL]) async -> ImportEnqueueResult {
        return await enqueue(PickedFilesImportSource(kind: .files, urls: urls), announce: true)
    }

    /// A file handed over by "Apri con" or Share, opened in place. A copy iOS made in `Documents/Inbox/` is deleted
    /// once the file left the queue, whatever the outcome.
    func importOpenedURL(_ url: URL) async -> ImportEnqueueResult {
        return await enqueue(PickedFilesImportSource(kind: .openedURL, urls: [url]), announce: true)
    }

    /// A record of "Scopri" downloaded whole (ADR 0053). Returns when the importer has nothing more to do. A batch that is
    /// already queued for this folder goes on: it is never queued twice.
    func importRecord(folder: URL) async -> ImportEnqueueResult {
        guard let source: DiscoverImportSource = DiscoverImportSource(folder: folder) else {
            var missing: ImportEnqueueResult = ImportEnqueueResult()
            missing.listingFailed = true
            return missing
        }
        let waiting: [ImportBatchRecord] = (try? await store.unfinishedImportBatches()) ?? []
        var result: ImportEnqueueResult = ImportEnqueueResult()
        if let queued: ImportBatchRecord = waiting.first(where: { (batch: ImportBatchRecord) -> Bool in
            batch.sourceKind == .discover && batch.bookmark == source.makeBookmark()
        }) {
            result.batchID = queued.id
            kick()
        } else {
            result = await enqueue(source, announce: false)
        }
        await waitUntilIdle()
        // Only what was judged: the files of a cancelled batch are still queued.
        if let batchID: Int64 = result.batchID,
            let failed: [ImportItemRecord] = try? await store.importItems(batchID: batchID, state: .failed)
        {
            result.refusedPaths = Set(failed.map { (item: ImportItemRecord) -> String in item.relativePath })
        }
        return result
    }

    /// Files dropped in `Documents/` (iTunes File Sharing, Files). Files that wait in a running batch, were left by a
    /// cancelled one or sit in the Inbox as failed are not queued again. Only one scan runs at a time: a request
    /// during a scan gets that scan's result. A rescan that finds nothing leaves the published progress alone.
    func scanDocumentsInbox() async -> ImportEnqueueResult {
        if let running: Task<ImportEnqueueResult, Never> = documentsScan {
            return await running.value
        }
        let source: DocumentsInboxImportSource = DocumentsInboxImportSource(
            root: documentsRoot, minimumAge: documentsMinimumAge)
        let task: Task<ImportEnqueueResult, Never> = Task { await self.enqueue(source, announce: false) }
        documentsScan = task
        let result: ImportEnqueueResult = await task.value
        documentsScan = nil
        // A scan that queued files means a copy is still arriving: it earns a fresh rescan budget, so a long cable
        // copy is followed to its end while the app stays open.
        if result.queued > 0 { rescansSinceForeground = 0 }
        if result.deferred > 0 {
            scheduleRescan()
        }
        return result
    }

    /// One more Documents scan about `rescanDelay` from now, while the app is in the foreground (files that were
    /// still being copied are picked up). Bounded per foreground.
    func scheduleRescan() {
        if rescanTask != nil || !inForeground || rescansSinceForeground >= 8 { return }
        rescansSinceForeground += 1
        let delay: Duration = rescanDelay
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
            await self?.runRescan()
        }
    }

    private func runRescan() async {
        rescanTask = nil
        if !inForeground { return }
        _ = await scanDocumentsInbox()
    }

    /// Lists `source`, stores a batch (one transaction) and starts the drain. Hidden files, AppleDouble files, the
    /// app's own folders and side files are skipped silently; other formats go to the Inbox as unsupported.
    /// `announce` shows the scanning phase while a user-chosen source is listed (never for the Documents rescans);
    /// the published progress changes only when a batch is created, or back to what it was when nothing is found.
    func enqueue(_ source: any ImportSource, announce: Bool = true) async -> ImportEnqueueResult {
        var result: ImportEnqueueResult = ImportEnqueueResult()
        if RestoreGate.isPending(layout) {
            result.blockedByRestore = true
            return result
        }
        var restore: ImportProgress? = nil
        if announce && progress.phase == .idle {
            restore = progress
            progress.phase = .scanning
            progress.sourceKind = source.kind
            publish(force: true)
        }
        if source.kind == .documentsInbox {
            for path: String in deletedOriginals { takenOriginals[path] = nil }
            deletedOriginals.removeAll()
        }
        let listed: StepResult<ImportListing> = await ImportWorker.list(source)
        guard case .value(let listing) = listed else {
            result.listingFailed = true
            DiagLog.log("import: listing failed kind=\(source.kind.rawValue)")
            settleScanning(restoring: restore)
            return result
        }
        result.deferred = listing.deferred
        var known: [String: Int64] = [:]
        if source.kind == .documentsInbox {
            await forgetChangedCancelledFiles(listing: listing)
            known = (try? await store.pendingOrFailedImportPaths(sourceKind: .documentsInbox)) ?? [:]
        }
        // No await from here to the end of the loop: nothing changes hands meanwhile.
        let taken: [String: Int64] = source.kind == .documentsInbox ? takenOriginals : [:]
        var items: [NewImportItem] = []
        for file: ImportListedFile in listing.files {
            if known[file.relativePath] == file.byteSize || taken[file.relativePath] == file.byteSize {
                result.skipped += 1
                continue
            }
            let kind: ImportCandidateKind = ImportCandidate.classify(
                relativePath: file.relativePath, excludedTopLevelFolders: source.excludedTopLevelFolders,
                excludedTopLevelFolderPrefixes: source.excludedTopLevelFolderPrefixes)
            switch kind {
            case .audio:
                items.append(NewImportItem(relativePath: file.relativePath, byteSize: file.byteSize))
                result.queued += 1
            case .unsupported:
                items.append(NewImportItem(relativePath: file.relativePath, byteSize: file.byteSize, failure: .unsupported))
                result.unsupported += 1
            case .skip:
                result.skipped += 1
            }
        }
        if items.isEmpty {
            settleScanning(restoring: restore)
            return result
        }
        do {
            let created: ImportBatchCreation
            if source.kind == .documentsInbox {
                created = try await store.createImportBatchSkippingActive(
                    sourceKind: source.kind, bookmark: listing.bookmark, items: items)
            } else {
                let id: Int64 = try await store.createImportBatch(
                    sourceKind: source.kind, bookmark: listing.bookmark, items: items)
                created = ImportBatchCreation(batchID: id, skipped: 0)
            }
            result.skipped += created.skipped
            result.queued = max(0, result.queued - created.skipped)
            guard let batchID: Int64 = created.batchID else {
                result.queued = 0
                result.unsupported = 0
                settleScanning(restoring: restore)
                return result
            }
            result.batchID = batchID
            sources[batchID] = source
            // Unsupported files are stored as failed right here and never reach the drain: count them now.
            // (Only queued paths are skipped as busy, so every unsupported item was stored.)
            if result.unsupported > 0 {
                session.failed += result.unsupported
                session.failedByReason[InboxReason.unsupported.rawValue, default: 0] += result.unsupported
                // A copy iOS made in `Documents/Inbox/` for "Apri con" goes away whatever the outcome.
                for item: NewImportItem in items where item.failure != nil {
                    if let url: URL = source.fileURL(forRelativePath: item.relativePath),
                        source.shouldDiscardOriginal(at: url, failed: true)
                    {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
            }
        } catch {
            DiagLog.log("import: batch not stored (\(Importer.errorCode(error)))")
            result.listingFailed = true
            result.queued = 0
            result.unsupported = 0
            settleScanning(restoring: restore)
            return result
        }
        kick()
        return result
    }

    /// The Documents files a cancelled batch left queued are remembered so a rescan skips them. A remembered file
    /// that is gone from the listing or has another size is forgotten: it is a new file now.
    private func forgetChangedCancelledFiles(listing: ImportListing) async {
        guard let remembered: [ImportItemRecord] = try? await store.cancelledQueuedImportItems(sourceKind: .documentsInbox),
            !remembered.isEmpty
        else { return }
        var sizes: [String: Int64] = [:]
        for file: ImportListedFile in listing.files {
            sizes[file.relativePath] = file.byteSize
        }
        for item: ImportItemRecord in remembered {
            if sizes[item.relativePath] != item.byteSize {
                _ = try? await store.deleteImportItem(id: item.id)
            }
        }
    }

    // MARK: - Inbox and readouts

    /// Failed files, newest first.
    func inboxEntries(limit: Int = 1000) async -> [InboxEntry] {
        guard let items: [ImportItemRecord] = try? await store.failedImportItems(limit: limit) else { return [] }
        return items.map { (item: ImportItemRecord) -> InboxEntry in
            return InboxEntry(
                id: item.id, fileName: ImportPath.fileName(of: item.relativePath),
                reason: item.reason ?? InboxReason.unreadable, byteSize: item.byteSize, failedAt: item.updatedAt,
                sourceKind: item.sourceKind)
        }
    }

    /// Number of failed files in the Inbox (a count in the database, not the length of a capped list).
    func failedInboxCount() async -> Int {
        return (try? await store.failedImportItemCount()) ?? 0
    }

    /// Removes a failed file from the Inbox. A failed file that came from `Documents/` is deleted too (otherwise the
    /// next scan would queue it again). Returns false when there was no such entry.
    func dismissInboxEntry(id: Int64) async -> Bool {
        guard let item: ImportItemRecord = try? await store.importItem(id: id) else { return false }
        if item.sourceKind == .documentsInbox {
            let source: DocumentsInboxImportSource = DocumentsInboxImportSource(root: documentsRoot)
            if let url: URL = source.fileURL(forRelativePath: item.relativePath) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return (try? await store.deleteImportItem(id: id)) ?? false
    }

    /// Test support.
    func sessionStats() -> ImportSessionStats {
        return session
    }

    /// Title to "item|file|author|licence" of the tracks added from "Scopri". Test support.
    func libraryOrigins() async -> [String: String] {
        guard let page: TrackPage = try? await store.tracks(sort: .title, after: nil, limit: 5000) else { return [:] }
        var found: [String: String] = [:]
        for track: TrackRecord in page.rows {
            guard let origin: TrackOrigin = try? await store.origin(trackID: track.id) else { continue }
            found[track.title] = [origin.itemID, origin.fileName, origin.author, origin.licenseURL].joined(separator: "|")
        }
        return found
    }

    /// Every stored track as plain strings. Test support.
    func libraryTracks() async -> [ImportedTrackInfo] {
        guard let page: TrackPage = try? await store.tracks(sort: .title, after: nil, limit: 5000) else { return [] }
        return page.rows.map { (row: TrackRecord) -> ImportedTrackInfo in
            return ImportedTrackInfo(
                title: row.title,
                artists: row.artists.map { (artist: TrackArtist) -> String in artist.name },
                albumTitle: row.albumTitle, contentHash: row.contentHash, fileExtension: row.fileExtension,
                recognition: row.recognition.kind.rawValue, sourceName: row.sourceName, durationMs: row.durationMs,
                sampleRate: row.sampleRate, channels: row.channels)
        }
    }

    /// Every stored album as plain values. Test support.
    func libraryAlbums() async -> [ImportedAlbumInfo] {
        guard let albums: [AlbumRecord] = try? await store.albums() else { return [] }
        return albums.map { (album: AlbumRecord) -> ImportedAlbumInfo in
            return ImportedAlbumInfo(
                title: album.title, albumArtist: album.albumArtistName, trackCount: album.trackCount,
                hasPalette: album.palette != nil, coverFile: album.coverFile)
        }
    }

    /// The file a cover name stands for (tests).
    func coverURL(fileName: String) -> URL {
        return layout.coverURL(fileName: fileName)
    }

    /// Number of files in `Staging/` (must be 0 when idle).
    func stagingFileCount() -> Int {
        let names: [String] = (try? FileManager.default.contentsOfDirectory(
            atPath: layout.stagingDirectory.path(percentEncoded: false))) ?? []
        return names.count
    }

    // MARK: - Progress

    func beginProgress(batch: ImportBatchRecord, counts: ImportCounts) {
        var next: ImportProgress = ImportProgress()
        next.phase = .importing
        next.sourceKind = batch.sourceKind
        next.batchID = batch.id
        next.total = counts.total
        next.imported = counts.done
        next.duplicates = counts.duplicate
        next.failed = counts.failed
        next.queued = counts.queued
        next.failedByReason = Importer.reasonStrings(counts.failedByReason)
        next.session = session
        progress = next
        publish(force: true)
    }

    /// An enqueue that found nothing to do puts back what was published before it announced the scan (the previous
    /// summary included), unless another phase took over meanwhile.
    private func settleScanning(restoring previous: ImportProgress?) {
        guard let previous: ImportProgress = previous, progress.phase == .scanning else { return }
        progress = previous
        publish(force: true)
    }

    func publish(force: Bool = false) {
        let now: ContinuousClock.Instant = ContinuousClock.now
        if !force, let last: ContinuousClock.Instant = lastPublish, last.duration(to: now) < .milliseconds(250) {
            return
        }
        lastPublish = now
        continuation.yield(progress)
    }

    static func reasonStrings(_ reasons: [InboxReason: Int]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (reason, count) in reasons {
            result[reason.rawValue] = count
        }
        return result
    }

    /// Codes only: SQLite and library errors never carry values, anything else is reduced to domain and code
    /// (`CocoaError` descriptions include file paths).
    static func errorCode(_ error: Error) -> String {
        if let sqlite = error as? SQLiteError { return sqlite.description }
        if let library = error as? LibraryError { return String(describing: library) }
        if case ImportPipelineError.storage(let fault) = error { return "storage \(fault.step) \(fault.domain) \(fault.code)" }
        let bridged: NSError = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }

    /// Why the `.failed` phase stopped, as a code the UI turns into localized text. "Out of space" only when the
    /// error says so or the volume really is nearly full: a failed copy or move has other causes too.
    func failure(for error: Error) -> ImportFailure {
        if let sqlite = error as? SQLiteError, sqlite.code == 13 { return .outOfSpace }  // SQLITE_FULL
        if error is SQLiteError || error is LibraryError { return .database }
        if case ImportPipelineError.storage(let fault) = error, fault.isFull { return .outOfSpace }
        if StorageFault.saysFull(error) { return .outOfSpace }
        return Importer.volumeNearlyFull(at: layout.root) ? .outOfSpace : .storage
    }

    /// Less than 200 MB left for important use on the library's volume (unknown counts as not full).
    private static func volumeNearlyFull(at url: URL) -> Bool {
        let values: URLResourceValues? = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available: Int64 = values?.volumeAvailableCapacityForImportantUsage else { return false }
        return available < 200_000_000
    }
}
