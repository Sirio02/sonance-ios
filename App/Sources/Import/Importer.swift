import CryptoKit
import Foundation
import SonanceCore
import SonanceData

/// A failure of the app's own storage (disk full, directory gone) or of the database: not the file's fault, so the
/// file is not rejected and the batch stops where it is (its queued items resume at the next launch or foreground).
enum ImportPipelineError: Error, Sendable {
    case storage
}

/// The one import pipeline (ADR 0030 #8): serial, off the main actor, resumable. A source is listed into an
/// `import_batch` of `import_item`s in the database; one drain task then takes the queued items in order and, per
/// file, probes (size + partial key), dedups, stages a hashed copy, validates it with the decoder, reads tags and
/// cover, moves it to `Audio/<sha256>.<ext>` and inserts the track. Failures go to the Inbox with a reason.
///
/// Progress goes out through `progressUpdates` (a coalescing stream, at most about four updates a second).
/// Logs and the progress snapshot carry counts only, never a file name, a folder name or a path.
actor Importer {
    private enum StopMode {
        case none
        case pause
        case cancel
    }

    private enum RunResult {
        case finished
        case stopped
        case failed
    }

    private enum ItemOutcome {
        /// Track stored and item marked done in one transaction already.
        case imported(bytes: Int64)
        /// The file was still changing: its item is removed and the next scan picks the file up.
        case deferred
        case duplicate(trackID: Int64?)
        case failed(InboxReason)
        case cancelled
    }

    private let layout: LibraryLayout
    private let store: LibraryStore
    private let documentsRoot: URL
    private let documentsMinimumAge: TimeInterval
    private let rescanDelay: Duration
    private var sources: [Int64: any ImportSource] = [:]
    private var drainTask: Task<Void, Never>? = nil
    private var rerunRequested: Bool = false
    /// The Documents scan in flight: a second request while one runs waits for it and shares its result.
    private var documentsScan: Task<ImportEnqueueResult, Never>? = nil
    private var rescanTask: Task<Void, Never>? = nil
    /// Rescans scheduled since the last foreground (a file whose date never settles must not keep the app scanning).
    private var rescansSinceForeground: Int = 0
    private var inForeground: Bool = true
    /// Why the last batch stopped on an error, shown with `.failed`.
    private var failure: ImportFailure? = nil
    /// Batches that stopped on an error since the last foreground: the drain skips them, so a batch is tried at most
    /// once per foreground and a new batch does not wait behind a failed one.
    private var failedBatchesThisForeground: Set<Int64> = []
    /// Failures since launch (`ImportProgress.failureSerial`).
    private var failureSerial: Int = 0
    /// Covers whose palette could not be stored in the current batch (counted, never thrown).
    private var paletteFailures: Int = 0
    private var stopMode: StopMode = .none
    private var started: Bool = false
    private var progress: ImportProgress = ImportProgress()
    private var session: ImportSessionStats = ImportSessionStats()
    private var lastPublish: ContinuousClock.Instant? = nil
    /// Albums whose palette was already set in the current batch (a cover is decoded once per album).
    private var paletteDone: Set<Int64> = []
    /// Albums whose cover file was handled in the current batch (saved, or already present).
    private var coverDone: Set<Int64> = []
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
                try? await store.setImportBatchState(batchID: batch.id, .cancelled)
                sources[batch.id] = nil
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
    private func scheduleRescan() {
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
        var restore: ImportProgress? = nil
        if announce && progress.phase == .idle {
            restore = progress
            progress.phase = .scanning
            progress.sourceKind = source.kind
            publish(force: true)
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
        var items: [NewImportItem] = []
        for file: ImportListedFile in listing.files {
            if let size: Int64 = known[file.relativePath], size == file.byteSize {
                result.skipped += 1
                continue
            }
            let kind: ImportCandidateKind = ImportCandidate.classify(
                relativePath: file.relativePath, excludedTopLevelFolders: source.excludedTopLevelFolders)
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

    func sessionStats() -> ImportSessionStats {
        return session
    }

    /// Every stored track as plain strings (tests, diagnostics).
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

    /// Every stored album as plain values (tests, diagnostics).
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

    // MARK: - Drain

    private func kick() {
        if drainTask != nil {
            rerunRequested = true
            return
        }
        stopMode = .none
        drainTask = Task(priority: .utility) { await self.drain() }
    }

    private func drain() async {
        defer { drainTask = nil }
        // The result of the last batch that ran decides what is shown. A failed batch does not end the drain: the
        // batches behind it still run (each failed one is skipped until the next foreground).
        var outcome: RunResult = .finished
        var halted: Bool = false
        repeat {
            rerunRequested = false
            while !Task.isCancelled {
                let batches: [ImportBatchRecord]
                do {
                    batches = try await store.unfinishedImportBatches()
                } catch {
                    DiagLog.log("import: store read failed (\(Importer.errorCode(error)))")
                    failure = failure(for: error)
                    outcome = .failed
                    halted = true
                    break
                }
                let skipped: Set<Int64> = failedBatchesThisForeground
                guard let batch: ImportBatchRecord = batches.first(where: { (record: ImportBatchRecord) -> Bool in
                    !skipped.contains(record.id)
                }) else { break }
                outcome = await run(batch)
                if outcome == .failed { failedBatchesThisForeground.insert(batch.id) }
                if outcome == .stopped {
                    halted = true
                    break
                }
            }
        } while rerunRequested && !Task.isCancelled && !halted
        switch outcome {
        case .finished:
            // A drain that found only batches already failed in this foreground leaves the failure on screen.
            if progress.phase != .idle && progress.phase != .failed {
                progress.phase = .idle
                progress.currentIndex = 0
                publish(force: true)
            }
        case .stopped:
            progress.phase = (stopMode == .pause) ? .paused : .idle
            progress.currentIndex = 0
            publish(force: true)
        case .failed:
            // What was imported stays and the queue is kept. There is no retry loop: the queue is tried again at the
            // next foreground (`resumeUnfinished`), at most once per batch and foreground.
            progress.phase = .failed
            progress.failure = failure ?? .storage
            failureSerial += 1
            progress.failureSerial = failureSerial
            progress.currentIndex = 0
            publish(force: true)
        }
    }

    /// Processes one batch to its end. Finished: every item left the queue and the batch is marked finished.
    private func run(_ batch: ImportBatchRecord) async -> RunResult {
        var counts: ImportCounts
        do {
            counts = try await store.importCounts(batchID: batch.id)
        } catch {
            DiagLog.log("import: store read failed (\(Importer.errorCode(error)))")
            failure = failure(for: error)
            return .failed
        }
        // The progress names this batch before anything can fail, so a `.failed` snapshot shows its counts.
        beginProgress(batch: batch, counts: counts)
        do {
            try layout.prepareDirectories()
        } catch {
            DiagLog.log("import: storage not ready")
            failure = .storageUnavailable
            return .failed
        }
        let resolved: (any ImportSource)? = sources[batch.id]
            ?? ImportSourceFactory.resume(
                kind: batch.sourceKind, bookmark: batch.bookmark, documentsRoot: documentsRoot,
                documentsMinimumAge: documentsMinimumAge)
        guard let source: any ImportSource = resolved else {
            // The folder or the share cannot be re-opened (the bookmark no longer resolves): what is left fails.
            return await failRemaining(batch: batch, counts: counts)
        }
        sources[batch.id] = source
        let access: ImportAccess = source.openAccess()
        defer { access.end() }

        paletteDone.removeAll()
        coverDone.removeAll()
        let clock: ContinuousClock = ContinuousClock()
        let startedAt: ContinuousClock.Instant = clock.now
        var lastTick: ContinuousClock.Instant = startedAt
        var processedThisRun: Int = 0
        var bytesThisRun: Int64 = 0
        var deferredThisRun: Int = 0
        paletteFailures = 0

        while true {
            if Task.isCancelled { return await stop(batch) }
            let items: [ImportItemRecord]
            do {
                items = try await store.nextQueuedImportItems(batchID: batch.id, limit: 32)
            } catch {
                DiagLog.log("import: store read failed (\(Importer.errorCode(error)))")
                failure = failure(for: error)
                return .failed
            }
            if items.isEmpty { break }
            for item: ImportItemRecord in items {
                if Task.isCancelled { return await stop(batch) }
                progress.currentIndex = min(counts.total, counts.processed + 1)
                publish()
                let outcome: ItemOutcome
                do {
                    outcome = try await process(item, source: source)
                } catch {
                    DiagLog.log("import: stopped, storage or database error (\(Importer.errorCode(error)))")
                    failure = failure(for: error)
                    return .failed
                }
                do {
                    switch outcome {
                    case .cancelled:
                        return await stop(batch)
                    case .imported(let bytes):
                        counts.done += 1
                        session.imported += 1
                        session.bytesImported += bytes
                        bytesThisRun += bytes
                    case .deferred:
                        // The item is gone from the batch; the file comes back with the next scan.
                        _ = try await store.deleteImportItem(id: item.id)
                        deferredThisRun += 1
                    case .duplicate(let trackID):
                        try await store.markImportItemDuplicate(itemID: item.id, trackID: trackID)
                        counts.duplicate += 1
                        session.duplicates += 1
                    case .failed(let reason):
                        try await store.markImportItemFailed(itemID: item.id, reason: reason)
                        counts.failed += 1
                        counts.failedByReason[reason, default: 0] += 1
                        session.failed += 1
                        session.failedByReason[reason.rawValue, default: 0] += 1
                    }
                    counts.queued = max(0, counts.queued - 1)
                } catch {
                    DiagLog.log("import: store write failed (\(Importer.errorCode(error)))")
                    failure = failure(for: error)
                    return .failed
                }
                var failureFlag: Bool? = nil
                switch outcome {
                case .imported, .duplicate: failureFlag = false
                case .failed: failureFlag = true
                case .deferred, .cancelled: failureFlag = nil
                }
                if let wasFailure: Bool = failureFlag, let url: URL = source.fileURL(forRelativePath: item.relativePath),
                    source.shouldDiscardOriginal(at: url, failed: wasFailure)
                {
                    try? FileManager.default.removeItem(at: url)
                }
                if case .deferred = outcome {
                    scheduleRescan()
                    progress.total = counts.total
                    progress.queued = counts.queued
                    publish()
                    continue
                }
                processedThisRun += 1
                let now: ContinuousClock.Instant = clock.now
                session.processed += 1
                session.activeSeconds += Importer.seconds(lastTick.duration(to: now))
                lastTick = now
                let elapsed: Double = Importer.seconds(startedAt.duration(to: now))
                progress.imported = counts.done
                progress.duplicates = counts.duplicate
                progress.failed = counts.failed
                progress.queued = counts.queued
                progress.failedByReason = Importer.reasonStrings(counts.failedByReason)
                progress.filesPerMinute = (elapsed >= 1) ? Int((Double(processedThisRun) / elapsed * 60).rounded()) : 0
                progress.session = session
                publish()
            }
        }

        // End of the batch: compilations, then the batch is finished.
        var regrouped: Int = 0
        if batch.sourceKind == .folder || batch.sourceKind == .documentsInbox {
            regrouped = (try? await store.consolidateCompilations(batchID: batch.id)) ?? 0
        }
        do {
            try await store.setImportBatchState(batchID: batch.id, .finished)
        } catch {
            DiagLog.log("import: store write failed (\(Importer.errorCode(error)))")
            failure = failure(for: error)
            return .failed
        }
        sources[batch.id] = nil
        session.batches += 1
        let totalSeconds: Double = Importer.seconds(startedAt.duration(to: clock.now))
        let perMinute: Int = (totalSeconds >= 1) ? Int((Double(processedThisRun) / totalSeconds * 60).rounded()) : 0
        progress.filesPerMinute = perMinute
        progress.queued = 0
        progress.currentIndex = 0
        progress.session = session
        DiagLog.log(
            "import batch end kind=\(batch.sourceKind.rawValue) files=\(counts.total) imported=\(counts.done)"
                + " duplicates=\(counts.duplicate) failed=\(counts.failed)"
                + " reasons=\(ImportSessionStats.reasonText(Importer.reasonStrings(counts.failedByReason)))"
                + " regrouped=\(regrouped)"
                + " bytes=\(bytesThisRun) fpm=\(perMinute) deferred=\(deferredThisRun)"
                + " paletteFailures=\(paletteFailures)")
        publish(force: true)
        return .finished
    }

    /// A batch whose source cannot be re-opened: its queued files are rejected as unreadable, then it ends.
    private func failRemaining(batch: ImportBatchRecord, counts: ImportCounts) async -> RunResult {
        do {
            var failedNow: Int = 0
            while true {
                let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch.id, limit: 200)
                if items.isEmpty { break }
                for item: ImportItemRecord in items {
                    try await store.markImportItemFailed(itemID: item.id, reason: .unreadable)
                    failedNow += 1
                }
            }
            try await store.setImportBatchState(batchID: batch.id, .finished)
            session.batches += 1
            session.failed += failedNow
            if failedNow > 0 { session.failedByReason[InboxReason.unreadable.rawValue, default: 0] += failedNow }
            DiagLog.log(
                "import batch end kind=\(batch.sourceKind.rawValue) files=\(counts.total) source unavailable"
                    + " failed=\(counts.failed + failedNow)")
            return .finished
        } catch {
            DiagLog.log("import: store write failed (\(Importer.errorCode(error)))")
            failure = failure(for: error)
            return .failed
        }
    }

    private func stop(_ batch: ImportBatchRecord) async -> RunResult {
        if stopMode == .cancel {
            try? await store.setImportBatchState(batchID: batch.id, .cancelled)
            sources[batch.id] = nil
        }
        return .stopped
    }

    // MARK: - One file

    private func process(_ item: ImportItemRecord, source: any ImportSource) async throws -> ItemOutcome {
        guard let url: URL = source.fileURL(forRelativePath: item.relativePath) else {
            return ItemOutcome.failed(.unreadable)
        }
        let fileName: String = ImportPath.fileName(of: item.relativePath)
        let ext: String = ImportIO.safeExtension(ImportCandidate.fileExtension(of: fileName))

        // 1. Size, emptiness and the partial key: 2 MiB of reading at most.
        let probed: StepResult<PartialKey> = await ImportWorker.probe(url)
        let key: PartialKey
        switch probed {
        case .value(let found): key = found
        case .failed(let reason): return ItemOutcome.failed(reason)
        case .cancelled: return ItemOutcome.cancelled
        case .storage: throw ImportPipelineError.storage
        }
        // A Documents file whose size is not the one listed is still being copied (iTunes): leave it for the next scan.
        let watchesGrowth: Bool = source.kind == .documentsInbox
        if watchesGrowth && key.size != item.byteSize { return ItemOutcome.deferred }

        // 2. A partial match is confirmed by the full hash before the file counts as a duplicate.
        let candidates: [TrackRecord] = try await store.tracks(partialKey: key)
        if !candidates.isEmpty {
            let hashed: StepResult<String> = await ImportWorker.fullDigest(url)
            switch hashed {
            case .value(let digest):
                if let match: TrackRecord = candidates.first(where: { (track: TrackRecord) -> Bool in track.contentHash == digest }) {
                    return ItemOutcome.duplicate(trackID: match.id)
                }
            case .failed(let reason): return ItemOutcome.failed(reason)
            case .cancelled: return ItemOutcome.cancelled
            case .storage: throw ImportPipelineError.storage
            }
        }

        // 3. Copy to Staging, hashing in the same pass.
        let stagingURL: URL = layout.stagingDirectory.appending(path: "\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: stagingURL) }  // gone already after a successful move
        let staged: StepResult<StagedFile> = await ImportWorker.stage(from: url, to: stagingURL)
        let file: StagedFile
        switch staged {
        case .value(let copied): file = copied
        case .failed(let reason): return ItemOutcome.failed(reason)
        case .cancelled: return ItemOutcome.cancelled
        case .storage: throw ImportPipelineError.storage
        }
        if file.byteSize == 0 { return ItemOutcome.failed(.empty) }
        if watchesGrowth && file.byteSize != key.size { return ItemOutcome.deferred }
        if let existing: TrackRecord = try await store.track(contentHash: file.digest) {
            return ItemOutcome.duplicate(trackID: existing.id)
        }

        // 4. The decoder must open it, it must not be protected, and its tail must decode.
        let validation: ValidationOutcome = await ImportWorker.validate(stagingURL)
        let facts: AudioFacts
        switch validation {
        case .valid(let found): facts = found
        case .invalid(let reason): return ItemOutcome.failed(reason)
        }

        // 5. Tags and cover.
        let tags: TagSet = await ImportWorker.readTags(stagingURL)
        if Task.isCancelled { return ItemOutcome.cancelled }

        // 6. Into the library under its hash. A file of that name that is already there is an earlier, interrupted
        //    import of the same bytes: it is kept.
        let manager: FileManager = FileManager.default
        let destination: URL = layout.audioURL(contentHash: file.digest, fileExtension: ext)
        var placed: Bool = false
        if !manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            do {
                try manager.moveItem(at: stagingURL, to: destination)
                placed = true
            } catch {
                throw ImportPipelineError.storage
            }
        }
        LibraryLayout.excludeFromBackup(destination)

        // 7. The track and its item, in one transaction: a crash can never leave a stored track with a queued item.
        // "Modifica per cartella" (ADR 0031 #8): the folder inside its batch, so two imports that both hold an
        // "Album/" folder stay apart. Picked and opened files have no meaningful folder.
        var sourceFolder: String? = nil
        if source.kind == .folder || source.kind == .documentsInbox {
            sourceFolder = "\(item.batchID)/" + ImportPath.folder(of: item.relativePath)
        }
        let new: NewTrack = Importer.makeTrack(
            tags: tags, facts: facts, file: file, extension: ext, fileName: fileName, partialKey: key,
            sourceFolder: sourceFolder)
        let tagged: Bool = ImportTagText.clean(tags.albumArtist) != nil
        let record: TrackRecord
        do {
            record = try await store.importTrack(new, itemID: item.id, albumArtistTagged: tagged)
        } catch LibraryError.duplicate(let existingID) {
            if placed { try? manager.removeItem(at: destination) }
            return ItemOutcome.duplicate(trackID: existingID)
        } catch {
            if placed { try? manager.removeItem(at: destination) }
            throw error
        }

        // 8. The pressing palette of the album, once per album and batch. A failure only costs the palette (the disc
        //    falls back to the default pressing): it is counted, never thrown, and never stops the import.
        if let albumID: Int64 = record.albumID, !paletteDone.contains(albumID), let cover: TagArtwork = tags.artwork {
            if let palette: PressingPalette = await ImportWorker.palette(fromCover: cover.bytes) {
                do {
                    try await store.setPalette(albumID: albumID, palette)
                    paletteDone.insert(albumID)
                } catch {
                    paletteFailures += 1
                }
            }
        }
        // 9. The album cover file (ADR 0032 #5), once per album: only when the album has none yet. A failure only
        //    costs the thumbnail (the lists draw the blank pressing).
        if let albumID: Int64 = record.albumID, !coverDone.contains(albumID), let cover: TagArtwork = tags.artwork {
            // Done once the album has a cover; a bad image lets the album's next track try its own.
            if await saveCover(cover.bytes, albumID: albumID) { coverDone.insert(albumID) }
        }
        return ItemOutcome.imported(bytes: file.byteSize)
    }

    /// True when the album has a cover afterwards (saved now or already there).
    private func saveCover(_ bytes: [UInt8], albumID: Int64) async -> Bool {
        guard let info: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: albumID) else { return false }
        if info.coverFile != nil { return true }
        guard let jpeg: Data = await ImportWorker.coverJPEG(fromCover: bytes) else { return false }
        layout.prepareCoversDirectory()
        // The image's own hash in the name: an album id SQLite reuses never shows a deleted album's cached cover.
        let digest: String = SHA256.hash(data: jpeg).prefix(6).map { (byte: UInt8) -> String in
            String(format: "%02x", byte)
        }.joined()
        let fileName: String = "\(albumID)-\(digest)-e.jpg"
        let url: URL = layout.coverURL(fileName: fileName)
        do {
            try jpeg.write(to: url, options: .atomic)
            LibraryLayout.excludeFromBackup(url)
            try await store.setAlbumCover(albumID: albumID, fileName: fileName)
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    /// The `NewTrack` of an imported file: `tagged` when title and artist came from tags, otherwise `pending`
    /// (slice 4.3 recognizes it) with the file name as the provisional title.
    private static func makeTrack(
        tags: TagSet,
        facts: AudioFacts,
        file: StagedFile,
        extension ext: String,
        fileName: String,
        partialKey: PartialKey,
        sourceFolder: String?
    ) -> NewTrack {
        var credits: [ArtistCredit] = []
        for (index, name) in ImportTagText.artistNames(from: tags.artist).enumerated() {
            credits.append(ArtistCredit(name: name, role: index == 0 ? ArtistRole.primary : ArtistRole.featured))
        }
        let tagTitle: String? = ImportTagText.clean(tags.title)
        var title: String = tagTitle ?? ImportTagText.baseName(ofFileName: fileName)
        if ImportTagText.clean(title) == nil { title = "Senza titolo" }
        var album: AlbumRef? = nil
        if let albumTitle: String = ImportTagText.clean(tags.album) {
            album = AlbumRef(title: albumTitle, artist: ImportTagText.clean(tags.albumArtist))
        }
        let recognition: RecognitionState = (tagTitle != nil && !credits.isEmpty) ? RecognitionState.tagged : RecognitionState.pending
        return NewTrack(
            contentHash: file.digest,
            fileExtension: ext,
            byteSize: file.byteSize,
            title: title,
            artists: credits,
            album: album,
            durationMs: facts.durationMs,
            sampleRate: facts.sampleRate,
            channels: facts.channels,
            codec: facts.codec,
            trackNumber: tags.trackNumber,
            discNumber: tags.discNumber,
            year: tags.year,
            genre: ImportTagText.clean(tags.genre),
            sourceName: fileName,
            recognition: recognition,
            replayGain: tags.replayGain,
            itunnormGainDB: tags.iTunNormGainDB,
            partialKey: partialKey,
            sourceFolder: sourceFolder)
    }

    // MARK: - Progress

    private func beginProgress(batch: ImportBatchRecord, counts: ImportCounts) {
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

    private func publish(force: Bool = false) {
        let now: ContinuousClock.Instant = ContinuousClock.now
        if !force, let last: ContinuousClock.Instant = lastPublish, last.duration(to: now) < .milliseconds(250) {
            return
        }
        lastPublish = now
        continuation.yield(progress)
    }

    private static func reasonStrings(_ reasons: [InboxReason: Int]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (reason, count) in reasons {
            result[reason.rawValue] = count
        }
        return result
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts: (seconds: Int64, attoseconds: Int64) = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1_000_000_000_000_000_000
    }

    /// Codes only: SQLite and library errors never carry values, anything else is reduced to domain and code
    /// (`CocoaError` descriptions include file paths).
    private static func errorCode(_ error: Error) -> String {
        if let sqlite = error as? SQLiteError { return sqlite.description }
        if let library = error as? LibraryError { return String(describing: library) }
        if error is ImportPipelineError { return "storage" }
        let bridged: NSError = error as NSError
        return "\(bridged.domain) \(bridged.code)"
    }

    /// Why the `.failed` phase stopped, as a code the UI turns into localized text. "Out of space" only when the
    /// error says so or the volume really is nearly full: a failed copy or move has other causes too.
    private func failure(for error: Error) -> ImportFailure {
        if error is SQLiteError || error is LibraryError { return .database }
        let bridged: NSError = error as NSError
        if bridged.domain == NSCocoaErrorDomain && bridged.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
            return .outOfSpace
        }
        return Importer.volumeNearlyFull(at: layout.root) ? .outOfSpace : .storage
    }

    /// Less than 200 MB left for important use on the library's volume (unknown counts as not full).
    private static func volumeNearlyFull(at url: URL) -> Bool {
        let values: URLResourceValues? = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available: Int64 = values?.volumeAvailableCapacityForImportantUsage else { return false }
        return available < 200_000_000
    }
}
