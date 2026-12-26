import Foundation
import SonanceCore
import SonanceData

/// The drain of the import queue (ADR 0030 #8): batches in order, items in order, progress and stop handling.
/// Split from `Importer.swift`; the state lives in the actor.
extension Importer {
    // MARK: - Drain

    func kick() {
        if RestoreGate.isPending(layout) { return }  // the database is about to be replaced (ADR 0033 #3)
        if drainTask != nil {
            rerunRequested = true
            return
        }
        stopMode = .none
        drainTask = Task(priority: .utility) { await self.drain() }
    }

    func drain() async {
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
    func run(_ batch: ImportBatchRecord) async -> RunResult {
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
        guard let source: any ImportSource = self.source(of: batch) else {
            // A record of "Scopri" whose folder is gone (a backup made half way): nothing of the user's is lost, so
            // nothing goes to the Inbox.
            if batch.sourceKind == .discover { return await drop(batch) }
            // The folder or the share cannot be re-opened (the bookmark no longer resolves): what is left fails.
            return await failRemaining(batch: batch, counts: counts)
        }
        if source.isGone { return await drop(batch) }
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
        var relinkedThisRun: Int = 0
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
                var outcome: ItemOutcome
                do {
                    outcome = try await process(item, source: source)
                    // The track this file is a copy of was deleted while the file was read (ADR 0056): it is a new one.
                    if let known: Int64 = outcome.knownTrackID, try await store.track(id: known) == nil {
                        outcome = try await process(item, source: source)
                    }
                } catch {
                    DiagLog.log("import: stopped, storage or database error (\(Importer.errorCode(error)))")
                    failure = failure(for: error)
                    return .failed
                }
                // Given up while this file was being read.
                if case .failed = outcome, source.isGone { return await drop(batch) }
                do {
                    switch outcome {
                    case .cancelled:
                        return await stop(batch)
                    case .imported(let bytes):
                        counts.done += 1
                        session.imported += 1
                        session.bytesImported += bytes
                        bytesThisRun += bytes
                    case .relinked(let trackID, let bytes):
                        try await addOrigin(of: item, source: source, trackID: trackID)
                        // The track was already in the library; only its audio file came back (ADR 0033 #4).
                        try await store.markImportItemDuplicate(itemID: item.id, trackID: trackID)
                        counts.done += 1
                        session.imported += 1
                        session.bytesImported += bytes
                        bytesThisRun += bytes
                        relinkedThisRun += 1
                    case .deferred:
                        // The item is gone from the batch; the file comes back with the next scan.
                        _ = try await store.deleteImportItem(id: item.id)
                        deferredThisRun += 1
                    case .duplicate(let trackID):
                        if let trackID: Int64 = trackID {
                            try await addOrigin(of: item, source: source, trackID: trackID)
                        }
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
                case .imported, .duplicate, .relinked: failureFlag = false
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
                session.activeSeconds += lastTick.duration(to: now).totalSeconds
                lastTick = now
                let elapsed: Double = startedAt.duration(to: now).totalSeconds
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
        source.finish()
        session.batches += 1
        let totalSeconds: Double = startedAt.duration(to: clock.now).totalSeconds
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
                + " bytes=\(bytesThisRun) fpm=\(perMinute) deferred=\(deferredThisRun) relinked=\(relinkedThisRun)"
                + " paletteFailures=\(paletteFailures)")
        publish(force: true)
        return .finished
    }

    /// A batch whose source cannot be re-opened: its queued files are rejected as unreadable, then it ends.
    func failRemaining(batch: ImportBatchRecord, counts: ImportCounts) async -> RunResult {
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

    func stop(_ batch: ImportBatchRecord) async -> RunResult {
        if stopMode == .cancel { await cancel(batch) }
        return .stopped
    }

    func cancel(_ batch: ImportBatchRecord) async {
        try? await store.setImportBatchState(batchID: batch.id, .cancelled)
        source(of: batch)?.finish()
        sources[batch.id] = nil
    }

    /// The source of a batch: the one it was queued with, or rebuilt after a relaunch.
    private func source(of batch: ImportBatchRecord) -> (any ImportSource)? {
        return sources[batch.id]
            ?? ImportSourceFactory.resume(
                kind: batch.sourceKind, bookmark: batch.bookmark, documentsRoot: documentsRoot,
                documentsMinimumAge: documentsMinimumAge, discoverRoot: layout.discoverDirectory)
    }

    private func drop(_ batch: ImportBatchRecord) async -> RunResult {
        do {
            try await store.setImportBatchState(batchID: batch.id, .cancelled)
            sources[batch.id] = nil
            DiagLog.log("import batch dropped kind=\(batch.sourceKind.rawValue) source unavailable")
            return .finished
        } catch {
            DiagLog.log("import: store write failed (\(Importer.errorCode(error)))")
            failure = failure(for: error)
            return .failed
        }
    }

    /// The library had the file already: the track stays as it is and learns where the file is from (ADR 0053).
    private func addOrigin(of item: ImportItemRecord, source: any ImportSource, trackID: Int64) async throws {
        guard let origin: TrackOrigin = source.recordFacts(forRelativePath: item.relativePath)?.origin else { return }
        do {
            try await store.addOrigin(trackID: trackID, origin)
        } catch LibraryError.notFound {
            // Deleted a moment ago: nobody needs to know where it came from.
        }
    }
}
