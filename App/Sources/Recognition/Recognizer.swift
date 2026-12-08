import Foundation
import SonanceCore
import SonanceData
import SonanceServices

/// The recognition worker (ADR 0021, ADR 0031 #6): takes `pending` tracks oldest first, parses the original file
/// name, checks the aliases ("ricorda questa scelta"), asks MusicBrainz (+ iTunes as witness) through the one
/// `ProviderQueue`, and stores the verdict with its candidates in one transaction. An accepted MusicBrainz match also
/// fetches the album cover from Cover Art Archive when the album has none, then the pressing palette.
///
/// Serial, off the main actor, background priority. A busy or offline provider leaves the track `pending` with a
/// retry time; leaving the foreground stops after the current request without writing anything for it.
/// Logs carry counts only, never a name.
actor Recognizer {
    /// Counts of this launch, for the Diagnostics line.
    struct Session: Sendable, Equatable {
        var accepted: Int = 0
        var toVerify: Int = 0
        var review: Int = 0
        var fromAlias: Int = 0
        var deferred: Int = 0
        var covers: Int = 0
        var writeFailures: Int = 0
    }

    private let store: LibraryStore
    private let layout: LibraryLayout
    private let queue: ProviderQueue
    private let cache: StoreResponseCache
    private let parser: NameParser
    private let config: RecognitionConfig
    private var drainTask: Task<Void, Never>? = nil
    private var rerunRequested: Bool = false
    private var inForeground: Bool = true
    private var session: Session = Session()
    private let continuation: AsyncStream<Session>.Continuation
    /// Latest session counts, coalesced. One consumer.
    nonisolated let updates: AsyncStream<Session>

    init(store: LibraryStore, layout: LibraryLayout, version: String, transport: any HTTPTransport = URLSessionTransport()) {
        self.store = store
        self.layout = layout
        self.queue = ProviderQueue(version: version, transport: transport)
        self.cache = StoreResponseCache(store: store)
        let config: RecognitionConfig = RecognitionConfig()
        self.config = config
        self.parser = NameParser(config: config)
        let pair: (stream: AsyncStream<Session>, continuation: AsyncStream<Session>.Continuation) =
            AsyncStream<Session>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.updates = pair.stream
        self.continuation = pair.continuation
    }

    // MARK: - Control

    /// Runs the pending tracks that are due (after an import batch, at launch, at foreground, when a switch turns on).
    func kick() {
        if drainTask != nil {
            rerunRequested = true
            return
        }
        drainTask = Task(priority: .background) { await self.drain() }
    }

    func becameActive() {
        inForeground = true
        kick()
    }

    /// Leaving the foreground: the request in flight is cancelled and nothing is written for its track.
    func enteredBackground() {
        inForeground = false
        drainTask?.cancel()
    }

    func waitUntilIdle() async {
        while let task: Task<Void, Never> = drainTask {
            await task.value
        }
    }

    func currentSession() -> Session {
        return session
    }

    // MARK: - Drain

    private func drain() async {
        defer { drainTask = nil }
        layout.prepareCoversDirectory()
        _ = try? await store.pruneMetadataCache(now: StoreResponseCache.nowMs())
        repeat {
            rerunRequested = false
            while !Task.isCancelled && inForeground {
                let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
                guard settings.canRecognize else { break }
                let items: [RecognitionWorkItem]
                do {
                    items = try await store.pendingRecognition(now: StoreResponseCache.nowMs(), limit: 16)
                } catch {
                    DiagLog.log("recognition: store read failed")
                    break
                }
                if items.isEmpty { break }
                var changed: Int = 0
                for item: RecognitionWorkItem in items {
                    if Task.isCancelled || !inForeground { break }
                    if await recognize(item, settings: settings) { changed += 1 }
                }
                continuation.yield(session)
                // Every write of the page failed: stop instead of looping on the same rows.
                if changed == 0 { break }
            }
        } while rerunRequested && !Task.isCancelled && inForeground
        DiagLog.log(
            "recognition idle accepted=\(session.accepted) verify=\(session.toVerify) review=\(session.review)"
                + " alias=\(session.fromAlias) deferred=\(session.deferred) covers=\(session.covers)"
                + " writeFailures=\(session.writeFailures)")
        continuation.yield(session)
    }

    /// One track. Returns true when its row changed (verdict stored or retry time set).
    private func recognize(_ item: RecognitionWorkItem, settings: RecognitionSettings.Snapshot) async -> Bool {
        guard let sourceName: String = item.sourceName, !sourceName.isEmpty else {
            return await save(item, state: .inbox(reason: .noMatch), match: nil, candidates: [])
        }
        let name: ParsedName = parser.parse(ImportTagText.baseName(ofFileName: sourceName))
        let nameKey: String = SearchKey.make(name.cleaned)
        if !nameKey.isEmpty, let alias: NameAlias = try? await store.alias(nameKey: nameKey) {
            session.fromAlias += 1
            return await save(item, state: .userConfirmed, match: AppliedMatch(alias), candidates: [])
        }
        let engine: RecognitionEngine = RecognitionEngine(
            queue: queue, config: config, useITunes: settings.useITunes, cache: cache)
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine.recognize(name: name, durationMs: item.durationMs ?? 0, priority: .background)
        // Cancelled by the background: the answer may be a cancellation, not a verdict. Write nothing.
        if Task.isCancelled || !inForeground { return false }
        let version: String? = Recognizer.versionText(name.versions)
        switch result.decision {
        case .accepted(let best, let alternatives):
            session.accepted += 1
            let stored: Bool = await save(
                item, state: .autoAccepted(score: best.score, source: best.entry.source.rawValue),
                match: Recognizer.match(best, version: version), candidates: [best] + alternatives)
            if stored { await fetchCoverIfNeeded(trackID: item.trackID, candidate: best, settings: settings) }
            return stored
        case .toVerify(let best, let alternatives):
            session.toVerify += 1
            let stored: Bool = await save(
                item, state: .toVerify(score: best.score, source: best.entry.source.rawValue),
                match: Recognizer.match(best, version: version), candidates: [best] + alternatives)
            if stored { await fetchCoverIfNeeded(trackID: item.trackID, candidate: best, settings: settings) }
            return stored
        case .review(let reason, let candidates):
            session.review += 1
            return await save(item, state: .inbox(reason: reason), match: nil, candidates: candidates)
        case .retryLater(let after):
            session.deferred += 1
            let delay: Double = Recognizer.retryDelaySeconds(attempts: item.attempts, retryAfter: after)
            let until: Int64 = StoreResponseCache.nowMs() + Int64(delay * 1000)
            do {
                try await store.deferRecognition(trackID: item.trackID, until: until)
                return true
            } catch {
                session.writeFailures += 1
                return false
            }
        }
    }

    private func save(
        _ item: RecognitionWorkItem,
        state: RecognitionState,
        match: AppliedMatch?,
        candidates: [ScoredCandidate]
    ) async -> Bool {
        let ranked: [StoredCandidate] = candidates.prefix(config.keptCandidates).enumerated().map {
            (pair: (offset: Int, element: ScoredCandidate)) -> StoredCandidate in
            return StoredCandidate(pair.element, rank: pair.offset)
        }
        do {
            try await store.applyRecognition(trackID: item.trackID, state: state, match: match, candidates: ranked)
            return true
        } catch {
            session.writeFailures += 1
            return false
        }
    }

    // MARK: - Cover

    /// Cover Art Archive front image (500 px) for an accepted MusicBrainz match whose album has no cover and no
    /// palette yet (an embedded cover already gave the palette). Busy or missing: no cover, nothing retried now.
    private func fetchCoverIfNeeded(trackID: Int64, candidate: ScoredCandidate, settings: RecognitionSettings.Snapshot) async {
        guard settings.useCoverArt, candidate.entry.source.isMusicBrainz,
            let releaseGroup: String = candidate.entry.releaseGroupID,
            let track: TrackRecord = try? await store.track(id: trackID),
            let albumID: Int64 = track.albumID,
            let info: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: albumID),
            info.coverFile == nil, !info.hasPalette
        else { return }
        let outcome: CoverOutcome = await CoverArtProvider(queue: queue).frontCover(
            releaseGroupID: releaseGroup, priority: .background)
        guard case .image(let data) = outcome, !data.isEmpty, !Task.isCancelled else { return }
        let fileName: String = "\(releaseGroup.lowercased()).jpg"
        let url: URL = layout.coverURL(fileName: fileName)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
        LibraryLayout.excludeFromBackup(url)
        try? await store.setAlbumCover(albumID: albumID, fileName: fileName)
        if let palette: PressingPalette = await ImportWorker.palette(fromCover: [UInt8](data)) {
            try? await store.setPalette(albumID: albumID, palette)
        }
        session.covers += 1
    }

    // MARK: - Helpers

    /// The match to apply. An iTunes-only acceptance gives title and artists only (iTunes terms: matching only).
    static func match(_ candidate: ScoredCandidate, version: String?) -> AppliedMatch {
        var applied: AppliedMatch = AppliedMatch(StoredCandidate(candidate, rank: 0), version: version)
        if !candidate.entry.source.isMusicBrainz {
            applied.albumTitle = nil
            applied.albumArtist = nil
            applied.year = nil
            applied.recordingMBID = nil
            applied.releaseGroupMBID = nil
        }
        return applied
    }

    /// "live" → "Live", "remastered" → "Remastered"; nil when the name carries no version word.
    static func versionText(_ versions: [String]) -> String? {
        if versions.isEmpty { return nil }
        return versions.map { (word: String) -> String in word.prefix(1).uppercased() + word.dropFirst() }
            .joined(separator: " ")
    }

    /// Exponential: 1, 2, 4 ... minutes, at most 6 hours, never less than the provider's Retry-After.
    static func retryDelaySeconds(attempts: Int, retryAfter: Double?) -> Double {
        let exponent: Int = min(max(attempts, 0), 9)
        let backoff: Double = min(60 * Double(1 << exponent), 6 * 3600)
        return max(backoff, retryAfter ?? 0)
    }
}
