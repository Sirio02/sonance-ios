import Foundation
import SonanceCore
import SonanceData
import SonanceServices

/// The recognition worker (ADR 0021, ADR 0031 #6): takes `pending` tracks oldest first, parses the original file
/// name, checks the aliases ("ricorda questa scelta"), asks MusicBrainz (+ iTunes as witness) through the one
/// `ProviderQueue`, and stores the verdict with its candidates in one transaction. An accepted MusicBrainz match also
/// fetches the album cover from Cover Art Archive when the album has none, then the pressing palette; so does a
/// MusicBrainz match the user confirmed or an alias remembered with its release group (slice 4.5c).
///
/// Serial, off the main actor, background priority. A busy or offline provider leaves the track `pending` with a
/// retry time; leaving the foreground stops after the current request without writing anything for it. When a run
/// ends with tracks still waiting for their retry time, a wake-up runs them at the earliest one (slice 4.5c).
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
        /// Tagged tracks that got album data from an enrichment (ADR 0034 #5).
        var enriched: Int = 0
        var writeFailures: Int = 0
    }

    /// What the worker is doing and how long a track takes (slice 4.5b). `.disabled` is decided by the coordinator,
    /// which knows the switches and the pending count; here `.background` means only "not in the foreground".
    struct Status: Sendable, Equatable {
        var activity: RecognitionActivity
        /// Moving average of the wall seconds per recognized track over the last `averageWindow` tracks of this
        /// launch; nil until two tracks are done.
        var averageSecondsPerTrack: Double?
        /// A manual retry would do something now: a pause is on and no server deadline (Retry-After) is running.
        var canRetryNow: Bool = false
    }

    /// Tracks in the moving average.
    static let averageWindow: Int = 20

    private let store: LibraryStore
    private let layout: LibraryLayout
    /// The one scheduler of web requests (ADR 0012): the album page asks through it too.
    nonisolated let queue: ProviderQueue
    private let cache: StoreResponseCache
    private let parser: NameParser
    private let config: RecognitionConfig
    private var drainTask: Task<Void, Never>? = nil
    private var rerunRequested: Bool = false
    /// A provider answered busy (or the phone is offline): the whole drain waits until this time (ms), so one
    /// offline launch does not push every pending track back. `resumeTask` kicks the drain again then.
    private var pausedUntil: Int64 = 0
    private var resumeTask: Task<Void, Never>? = nil
    private var consecutiveBusy: Int = 0
    private var inForeground: Bool = true
    private var session: Session = Session()
    private let continuation: AsyncStream<Session>.Continuation
    /// Latest session counts, coalesced. One consumer.
    nonisolated let updates: AsyncStream<Session>
    /// Progress of the current run: tracks finished and tracks pending when it started plus new arrivals. They survive
    /// a pause or the background and restart from zero when a run ends with nothing left to do.
    private var runDone: Int = 0
    private var runTotal: Int = 0
    private var drainActive: Bool = false
    private var pauseOffline: Bool = false
    /// End of the part of the pause a provider asked for with Retry-After (ms); a manual retry never cuts it short.
    private var serverDeadline: Int64 = 0
    private var deadlineTask: Task<Void, Never>? = nil
    /// Wall seconds of the last `averageWindow` recognized tracks.
    private var recentSeconds: [Double] = []
    /// Earliest retry time (ms) of a deferred track the wake task waits for; 0 when none.
    private var wakeAt: Int64 = 0
    private var wakeTask: Task<Void, Never>? = nil
    private var lastStatusAt: ContinuousClock.Instant? = nil
    private let statusContinuation: AsyncStream<Status>.Continuation
    /// Latest status, coalesced (at most about two progress updates a second). One consumer.
    nonisolated let statusUpdates: AsyncStream<Status>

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
        let statusPair: (stream: AsyncStream<Status>, continuation: AsyncStream<Status>.Continuation) =
            AsyncStream<Status>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.statusUpdates = statusPair.stream
        self.statusContinuation = statusPair.continuation
    }

    // MARK: - Control

    /// A track whose lookups keep failing goes to the review list after this many deferrals (a permanent error, such
    /// as a query the provider rejects, would otherwise stay "in attesa" forever).
    static let maxAttempts: Int = 8

    /// Runs the pending tracks that are due (after an import batch, at launch, at foreground, when a switch turns on).
    /// While the providers are paused the resume task will run them.
    func kick() {
        if RestoreGate.isPending(layout) { return }  // the database is about to be replaced (ADR 0033 #3)
        if drainTask != nil {
            rerunRequested = true
            return
        }
        if pausedUntil > LibraryClock.nowMilliseconds() { return }
        drainTask = Task(priority: .background) { await self.drain() }
    }

    /// Back in the foreground: the network may be back, so the pause ends and the drain runs.
    func becameActive() {
        inForeground = true
        endPause()
        publishStatus(force: true)
        kick()
    }

    /// The user asked to try again now ("Riprova ora"): ends a pause that is only our own back-off (or offline) and
    /// runs. A provider's Retry-After deadline is kept, and the back-off steps are not reset.
    func retryNow() {
        if !canRetryNow() { return }
        endPause()
        publishStatus(force: true)
        kick()
    }

    private func canRetryNow() -> Bool {
        let now: Int64 = LibraryClock.nowMilliseconds()
        return inForeground && pausedUntil > now && serverDeadline <= now
    }

    /// Leaving the foreground: the request in flight is cancelled and nothing is written for its track.
    func enteredBackground() {
        inForeground = false
        drainTask?.cancel()
        endPause()
        cancelWake()
        publishStatus(force: true)
    }

    private func endPause() {
        pausedUntil = 0
        pauseOffline = false
        serverDeadline = 0
        deadlineTask?.cancel()
        deadlineTask = nil
        resumeTask?.cancel()
        resumeTask = nil
    }

    /// Pauses the drain after a busy answer: 1, 2, 4 ... minutes while answers stay busy, at most 30 minutes, never
    /// less than the provider's Retry-After. Reset by any real verdict.
    private func pause(retryAfter: Double?, offline: Bool) {
        let seconds: Double = RecognitionRules.drainPauseSeconds(
            consecutiveBusy: consecutiveBusy, offline: offline, retryAfter: retryAfter)
        consecutiveBusy += 1
        let now: Int64 = LibraryClock.nowMilliseconds()
        pausedUntil = now + Int64(seconds * 1000)
        pauseOffline = offline
        serverDeadline = 0
        deadlineTask?.cancel()
        deadlineTask = nil
        if let asked: Double = retryAfter, asked > 0 {
            serverDeadline = now + Int64(asked * 1000)
            // The card enables "Riprova ora" when the server's part of the wait is over.
            deadlineTask = Task(priority: .background) {
                try? await Task.sleep(for: .seconds(asked))
                if Task.isCancelled { return }
                await self.deadlineReached()
            }
        }
        resumeTask?.cancel()
        resumeTask = Task(priority: .background) {
            try? await Task.sleep(for: .seconds(seconds))
            if Task.isCancelled { return }
            await self.resume()
        }
    }

    // MARK: - Wake-up

    /// After a run: when pending tracks only wait for their own retry time, wakes up at the earliest one instead of
    /// waiting for the next foreground. Nothing while paused (the resume task runs then), in the background or with
    /// the online lookups off.
    private func scheduleWake() async {
        cancelWake()
        guard inForeground, !Task.isCancelled, pausedUntil == 0, RecognitionSettings.current().canRecognize else { return }
        let now: Int64 = LibraryClock.nowMilliseconds()
        guard let next: Int64 = try? await store.nextRecognitionDue(after: now), next > now else { return }
        wakeAt = next
        let seconds: Double = Double(next - now) / 1000
        wakeTask = Task(priority: .background) {
            try? await Task.sleep(for: .seconds(seconds))
            if Task.isCancelled { return }
            await self.wake()
        }
    }

    private func cancelWake() {
        wakeTask?.cancel()
        wakeTask = nil
        wakeAt = 0
    }

    private func wake() {
        wakeTask = nil
        wakeAt = 0
        publishStatus(force: true)
        if inForeground { kick() }
    }

    private func deadlineReached() {
        deadlineTask = nil
        publishStatus(force: true)
    }

    private func resume() {
        pausedUntil = 0
        pauseOffline = false
        serverDeadline = 0
        deadlineTask = nil
        resumeTask = nil
        publishStatus(force: true)
        if inForeground { kick() }
    }

    // MARK: - Status

    private func currentStatus() -> Status {
        let activity: RecognitionActivity
        if !inForeground {
            activity = .background
        } else if pausedUntil > LibraryClock.nowMilliseconds() {
            activity = .paused(until: Date(timeIntervalSince1970: Double(pausedUntil) / 1000), offline: pauseOffline)
        } else if drainActive && runTotal > 0 {
            activity = .running(done: runDone, total: max(runTotal, runDone))
        } else if wakeAt > LibraryClock.nowMilliseconds() {
            activity = .waiting(until: Date(timeIntervalSince1970: Double(wakeAt) / 1000))
        } else {
            activity = .idle
        }
        var average: Double? = nil
        if recentSeconds.count >= 2 {
            var sum: Double = 0
            for seconds: Double in recentSeconds { sum += seconds }
            average = sum / Double(recentSeconds.count)
        }
        return Status(activity: activity, averageSecondsPerTrack: average, canRetryNow: canRetryNow())
    }

    /// Publishes the status; unforced updates (one more track done) are dropped when the last one is under half a
    /// second old, so a fast alias run does not flood the main actor.
    private func publishStatus(force: Bool) {
        let now: ContinuousClock.Instant = ContinuousClock.now
        if !force, let last: ContinuousClock.Instant = lastStatusAt, now - last < .milliseconds(500) { return }
        lastStatusAt = now
        statusContinuation.yield(currentStatus())
    }

    private func noteTrackDone(since started: ContinuousClock.Instant) {
        runDone += 1
        let elapsed: Duration = ContinuousClock.now - started
        let parts: (seconds: Int64, attoseconds: Int64) = elapsed.components
        let seconds: Double = Double(parts.seconds) + Double(parts.attoseconds) / 1_000_000_000_000_000_000
        recentSeconds.append(seconds)
        if recentSeconds.count > Recognizer.averageWindow {
            recentSeconds.removeFirst(recentSeconds.count - Recognizer.averageWindow)
        }
        publishStatus(force: false)
    }

    func waitUntilIdle() async {
        while let task: Task<Void, Never> = drainTask {
            await task.value
        }
    }

    // MARK: - Drain

    private func drain() async {
        drainActive = true
        defer {
            drainActive = false
            // A run that ends with nothing left (or that cannot continue) starts from zero next time; a pause or the
            // background keeps the progress of the run.
            if inForeground && pausedUntil == 0 {
                runDone = 0
                runTotal = 0
            }
            publishStatus(force: true)
            drainTask = nil
            // A kick that arrived while this (cancelled) task was finishing: start again.
            if rerunRequested && inForeground {
                rerunRequested = false
                kick()
            }
        }
        cancelWake()
        layout.prepareCoversDirectory()
        _ = try? await store.pruneMetadataCache(now: LibraryClock.nowMilliseconds())
        repeat {
            rerunRequested = false
            // True only when the pending loop ran out of due tracks: a switch turned off or a page of failed writes
            // ends the run instead of handing over to the enrichment (which would send it back here forever).
            var pendingDrained: Bool = false
            outer: while !Task.isCancelled && inForeground {
                let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
                guard settings.canRecognize else { break }
                let items: [RecognitionWorkItem]
                do {
                    items = try await store.pendingRecognition(now: LibraryClock.nowMilliseconds(), limit: 16)
                } catch {
                    DiagLog.log("recognition: store read failed")
                    break
                }
                if items.isEmpty {
                    pendingDrained = true
                    break
                }
                if let counts: RecognitionCounts = try? await store.recognitionCounts(now: LibraryClock.nowMilliseconds()) {
                    runTotal = max(runTotal, runDone + counts.pendingReady)
                } else {
                    runTotal = max(runTotal, runDone + items.count)
                }
                publishStatus(force: true)
                continuation.yield(session)  // the coordinator re-reads the counts when a page starts, not only when it ends
                var changed: Int = 0
                for item: RecognitionWorkItem in items {
                    if Task.isCancelled || !inForeground { break }
                    let started: ContinuousClock.Instant = ContinuousClock.now
                    let outcome: Outcome = await recognize(item, settings: settings)
                    switch outcome {
                    case .changed, .skipped:
                        changed += 1
                        consecutiveBusy = 0
                        noteTrackDone(since: started)
                    case .unchanged:
                        break
                    case .busy(let retryAfter):
                        continuation.yield(session)
                        let offline: Bool = await queue.lastFailureWasOffline
                        pause(retryAfter: retryAfter, offline: offline)
                        publishStatus(force: true)
                        break outer
                    }
                }
                continuation.yield(session)
                // Every write of the page failed: stop instead of looping on the same rows.
                if changed == 0 { break }
            }
            // Pending tracks first; then the tagged tracks without album or cover (ADR 0034 #5).
            if pendingDrained && !Task.isCancelled && inForeground && pausedUntil == 0 && !rerunRequested {
                await enrichTagged()
            }
        } while rerunRequested && !Task.isCancelled && inForeground && pausedUntil == 0
        await scheduleWake()
        DiagLog.log(
            "recognition idle accepted=\(session.accepted) verify=\(session.toVerify) review=\(session.review)"
                + " alias=\(session.fromAlias) deferred=\(session.deferred) covers=\(session.covers)"
                + " enriched=\(session.enriched)"
                + " writeFailures=\(session.writeFailures)")
        let providers: String = await queue.statsLine()
        if !providers.isEmpty { DiagLog.log("providers " + providers) }
        continuation.yield(session)
    }

    private enum Outcome: Equatable {
        /// Verdict stored.
        case changed
        /// The user confirmed the track while its lookup ran: nothing written, the row still left `pending`.
        case skipped
        /// Nothing written: cancelled, or the write failed.
        case unchanged
        /// The track was deferred; the drain pauses.
        case busy(retryAfter: Double?)
    }

    /// One track.
    private func recognize(_ item: RecognitionWorkItem, settings: RecognitionSettings.Snapshot) async -> Outcome {
        guard let sourceName: String = item.sourceName, !sourceName.isEmpty else {
            return await save(item, state: .inbox(reason: .noMatch), match: nil, candidates: [], count: \.review)
        }
        let name: ParsedName = parser.parse(ImportTagText.baseName(ofFileName: sourceName))
        // An alias only for a name that carries an artist: "01 - Intro" alone is too generic to remember.
        // The current key first, then the key aliases had before slice 4.5b.
        if !name.splitPairs.isEmpty {
            for key: String in name.aliasLookupKeys {
                if let alias: NameAlias = try? await store.alias(nameKey: key) {
                    let outcome: Outcome = await save(
                        item, state: .userConfirmed, match: AppliedMatch(alias), candidates: [], count: \.fromAlias)
                    // A remembered MusicBrainz choice carries its release group: the album gets its cover too.
                    if outcome == .changed, let releaseGroup: String = alias.releaseGroupMBID {
                        await fetchCoverIfNeeded(
                            trackID: item.trackID, releaseGroup: releaseGroup, settings: settings, priority: .background)
                    }
                    return outcome
                }
            }
        }
        let engine: RecognitionEngine = RecognitionEngine(
            queue: queue, config: config, useITunes: settings.useITunes, cache: cache)
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine.recognize(name: name, durationMs: item.durationMs ?? 0, priority: .background)
        // Cancelled by the background: the answer may be a cancellation, not a verdict. Write nothing.
        if Task.isCancelled || !inForeground { return .unchanged }
        let version: String? = RecognitionRules.versionText(name.versions)
        switch result.decision {
        case .accepted(let best, let alternatives):
            let outcome: Outcome = await save(
                item, state: .autoAccepted(score: best.score, source: best.entry.source.rawValue),
                match: AppliedMatch(matching: best, version: version), candidates: [best] + alternatives, count: \.accepted)
            if outcome == .changed, best.entry.source.isMusicBrainz, let releaseGroup: String = best.entry.releaseGroupID {
                await fetchCoverIfNeeded(
                    trackID: item.trackID, releaseGroup: releaseGroup, settings: settings, priority: .background)
            }
            return outcome
        case .toVerify(let best, let alternatives):
            // No cover for an unconfirmed match: a wrong album must not get its cover and palette (ADR 0031 #6).
            return await save(
                item, state: .toVerify(score: best.score, source: best.entry.source.rawValue),
                match: AppliedMatch(matching: best, version: version), candidates: [best] + alternatives, count: \.toVerify)
        case .review(let reason, let candidates):
            return await save(item, state: .inbox(reason: reason), match: nil, candidates: candidates, count: \.review)
        case .retryLater(let after):
            if item.attempts + 1 >= Recognizer.maxAttempts {
                return await save(item, state: .inbox(reason: .noMatch), match: nil, candidates: [], count: \.review)
            }
            let delay: Double = RecognitionRules.retryDelaySeconds(attempts: item.attempts, retryAfter: after)
            let until: Int64 = LibraryClock.nowMilliseconds() + Int64(delay * 1000)
            do {
                try await store.deferRecognition(trackID: item.trackID, until: until)
                session.deferred += 1
                return .busy(retryAfter: after)
            } catch {
                session.writeFailures += 1
                return .unchanged
            }
        }
    }

    /// Stores a verdict unless the user confirmed the track while its lookup ran; `count` is the session counter
    /// raised when the verdict is stored.
    private func save(
        _ item: RecognitionWorkItem,
        state: RecognitionState,
        match: AppliedMatch?,
        candidates: [ScoredCandidate],
        count: WritableKeyPath<Session, Int>
    ) async -> Outcome {
        let ranked: [StoredCandidate] = candidates.prefix(config.keptCandidates).enumerated().map {
            (pair: (offset: Int, element: ScoredCandidate)) -> StoredCandidate in
            return StoredCandidate(pair.element, rank: pair.offset)
        }
        do {
            let stored: Bool = try await store.applyRecognitionIfPending(
                trackID: item.trackID, state: state, match: match, candidates: ranked,
                // The recognizer confirms on the user's behalf only from a remembered choice.
                confirmation: state == .userConfirmed ? .alias : nil)
            if !stored { return .skipped }
            session[keyPath: count] += 1
            return .changed
        } catch LibraryError.notFound {
            return .skipped  // deleted meanwhile (ADR 0056): not a failure, the page goes on
        } catch {
            session.writeFailures += 1
            return .unchanged
        }
    }

    // MARK: - Enrichment (ADR 0034 #5)

    private enum EnrichOutcome: Equatable {
        /// Looked up (filled or not): the track is marked and never asked again.
        case done
        /// Nothing written (cancelled, a write failed, or the cover switch is off for a cover-only track).
        case unchanged
        /// MusicBrainz busy (or offline): the track is deferred and the whole run pauses, like recognition.
        case busy(retryAfter: Double?)
        /// The Cover Art Archive busy (or the fetch cancelled): the track is deferred and the enrichment stops for this
        /// run, without pausing recognition (another host; the wake-up brings the track back).
        case coverBusy
    }

    /// Tagged tracks without album or cover, each looked up once. Runs only after the pending loop emptied its queue.
    /// Stops at a busy answer, when new tracks are pending or a deferred one is due (they go first), in the
    /// background or with the lookups off.
    private func enrichTagged() async {
        while !Task.isCancelled && inForeground && !rerunRequested && pausedUntil == 0 {
            let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
            guard settings.canRecognize else { return }
            let now: Int64 = LibraryClock.nowMilliseconds()
            // A pending track whose retry time passed meanwhile goes first: back to the pending loop.
            if let due: [RecognitionWorkItem] = try? await store.pendingRecognition(now: now, limit: 1), !due.isEmpty {
                rerunRequested = true
                return
            }
            guard let items: [EnrichmentWorkItem] = try? await store.pendingEnrichment(
                now: now, limit: 16, coverArt: settings.useCoverArt),
                !items.isEmpty
            else { return }
            var done: Int = 0
            for item: EnrichmentWorkItem in items {
                if Task.isCancelled || !inForeground || rerunRequested { break }
                switch await enrich(item, settings: settings) {
                case .done:
                    done += 1
                    consecutiveBusy = 0
                case .unchanged:
                    break
                case .busy(let retryAfter):
                    continuation.yield(session)
                    let offline: Bool = await queue.lastFailureWasOffline
                    pause(retryAfter: retryAfter, offline: offline)
                    publishStatus(force: true)
                    return
                case .coverBusy:
                    continuation.yield(session)
                    return
                }
            }
            continuation.yield(session)
            if done == 0 { return }  // nothing moved: do not loop on the same rows
        }
    }

    private func enrich(_ item: EnrichmentWorkItem, settings: RecognitionSettings.Snapshot) async -> EnrichOutcome {
        // The album's release group is known: only the cover is missing.
        if let group: String = item.albumReleaseGroupMBID {
            // The cover switch off leaves these rows out of the query (they wait for the switch).
            guard settings.useCoverArt else { return .unchanged }
            let cover: CoverFetch = await fetchCoverIfNeeded(
                trackID: item.trackID, releaseGroup: group, settings: settings, priority: .background)
            // Left the foreground: the answer may be a cancellation. The track stays open (it is not marked yet), no
            // attempt counted; a cover already stored takes it out of the queue anyway.
            if Task.isCancelled || !inForeground { return .unchanged }
            if case .busy(let after) = cover { return await deferEnrichment(item, retryAfter: after, then: .coverBusy) }
            return await markEnriched(item)
        }
        let engine: EnrichmentEngine = EnrichmentEngine(queue: queue, config: config, cache: cache)
        let request: EnrichmentRequest = EnrichmentRequest(
            title: item.title, artist: item.artist, albumTitle: item.albumTitle, durationMs: item.durationMs ?? 0,
            recordingMBID: item.recordingMBID, isrc: item.isrc)
        let result: EnrichmentResult = await engine.enrich(request, priority: .background)
        // Cancelled by the background: the answer may be a cancellation, not a verdict. Write nothing.
        if Task.isCancelled || !inForeground { return .unchanged }
        switch result {
        case .found(let match):
            let release: EnrichmentRelease? = match.release
            let fill: EnrichmentFill = EnrichmentFill(
                recordingMBID: match.recordingMBID, albumTitle: release?.title, albumArtist: release?.albumArtist,
                releaseGroupMBID: release?.releaseGroupID, year: release?.year)
            do {
                // Edited by the user meanwhile ("Modifica dati"): the answer is about the old data.
                guard try await store.applyEnrichment(trackID: item.trackID, fill: fill) != nil else { return .done }
            } catch {
                session.writeFailures += 1
                return .unchanged
            }
            if release != nil { session.enriched += 1 }
            if let group: String = release?.releaseGroupID {
                let cover: CoverFetch = await fetchCoverIfNeeded(
                    trackID: item.trackID, releaseGroup: group, settings: settings, priority: .background)
                // The fill is stored (and marked). Left the foreground: open the track again at once, no attempt
                // counted; it comes back as cover-only unless the cover got stored. Busy: open it with a back-off.
                if Task.isCancelled || !inForeground {
                    try? await store.reopenEnrichment(trackID: item.trackID)
                    return .unchanged
                }
                if case .busy(let after) = cover {
                    return await deferEnrichment(item, retryAfter: after, then: .coverBusy)
                }
            }
            return .done
        case .notFound:
            return await markEnriched(item)
        case .retryLater(let after):
            return await deferEnrichment(item, retryAfter: after, then: .busy(retryAfter: after))
        }
    }

    /// Busy: the track waits with the usual back-off and `outcome` tells the run what to do; after `maxAttempts` it
    /// is given up (marked).
    private func deferEnrichment(
        _ item: EnrichmentWorkItem, retryAfter: Double?, then outcome: EnrichOutcome
    ) async -> EnrichOutcome {
        if item.attempts + 1 >= Recognizer.maxAttempts { return await markEnriched(item) }
        let delay: Double = RecognitionRules.retryDelaySeconds(attempts: item.attempts, retryAfter: retryAfter)
        do {
            try await store.deferEnrichment(
                trackID: item.trackID, until: LibraryClock.nowMilliseconds() + Int64(delay * 1000))
            session.deferred += 1
            return outcome
        } catch {
            session.writeFailures += 1
            return .unchanged
        }
    }

    private func markEnriched(_ item: EnrichmentWorkItem) async -> EnrichOutcome {
        do {
            try await store.markEnriched(trackID: item.trackID)
            return .done
        } catch {
            session.writeFailures += 1
            return .unchanged
        }
    }

    // MARK: - Cover

    /// The user confirmed a MusicBrainz candidate in "Da rivedere" (slice 4.5c): its album gets the cover an automatic
    /// accept would have fetched. Visible priority: the user is looking at the result. Nothing in the background.
    func fetchCoverForConfirmed(trackID: Int64, releaseGroup: String) async {
        guard inForeground else { return }
        await fetchCoverIfNeeded(
            trackID: trackID, releaseGroup: releaseGroup, settings: RecognitionSettings.current(), priority: .visible,
            replacesOther: true)
        continuation.yield(session)  // a new cover reloads the library screens (the coordinator watches the count)
    }

    /// How a cover fetch ended: `.busy` only when the Cover Art Archive was busy or the phone offline (the enrichment
    /// retries then); everything else (stored, not needed, switch off, no cover, a bad image) is `.done`.
    private enum CoverFetch: Equatable {
        case done
        case busy(Double?)
    }

    /// Cover Art Archive front image (500 px) of a MusicBrainz release group for the track's album, when the album has
    /// no cover and no palette yet (an embedded cover already gave the palette). Recognition does not retry a busy
    /// answer; the enrichment does (ADR 0034 #5).
    @discardableResult
    private func fetchCoverIfNeeded(
        trackID: Int64, releaseGroup: String, settings: RecognitionSettings.Snapshot, priority: ProviderQueue.Priority,
        replacesOther: Bool = false
    ) async -> CoverFetch {
        guard settings.useCoverArt, !releaseGroup.isEmpty,
            let track: TrackRecord = try? await store.track(id: trackID),
            // None: the user moved the track to another album, which this cover may not belong to.
            track.releaseGroupMBID != nil,
            let askedFor: Int64 = track.albumID,
            let info: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: askedFor),
            (info.coverFile == nil && !info.hasPalette)
                || (replacesOther && Recognizer.isCoverOfAnotherGroup(info.coverFile, than: releaseGroup))
        else { return .done }
        let outcome: CoverOutcome = await CoverArtProvider(queue: queue).frontCover(
            releaseGroupID: releaseGroup, priority: priority)
        if case .busy(let retryAfter) = outcome { return .busy(retryAfter) }
        guard case .image(let data) = outcome, !data.isEmpty, !Task.isCancelled,
            let albumID: Int64 = await coverTarget(of: track, album: askedFor)
        else { return .done }
        let fileName: String = "\(releaseGroup.lowercased()).jpg"
        let url: URL = layout.coverURL(fileName: fileName)
        let palette: PressingPalette? = await ImportWorker.palette(fromCover: [UInt8](data))
        // A cover the user chose meanwhile stays. Asked again by the write below; here so that no file is left for nothing.
        let replaced: String? = albumID == askedFor ? info.coverFile : nil
        guard let now: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: albumID), now.coverFile == replaced
        else { return .done }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return .done
        }
        LibraryLayout.excludeFromBackup(url)
        // Refused in the last instant: the file belongs to no album, or to another one of the same group; `pruneCovers` knows.
        guard let stored: Bool = try? await store.setDownloadedCover(
            albumID: albumID, fileName: fileName, palette: palette, replacing: replaced), stored
        else { return .done }
        session.covers += 1
        return .done
    }

    /// The picture was downloaded for another release group, whose id is the name of its file: it came along with a track that
    /// was recognized wrong, and stays only until the right one is here (ADR 0066 #7). A picture of the file or of the user
    /// has another kind of name.
    static func isCoverOfAnotherGroup(_ file: String?, than releaseGroup: String) -> Bool {
        guard let file, file.hasSuffix(".jpg") else { return false }
        let name: String = String(file.dropLast(4))
        return UUID(uuidString: name) != nil && name.lowercased() != releaseGroup.lowercased()
    }

    /// Where a downloaded cover goes: the album it was asked for, or the one that took its place while it was on the way
    /// (the user fixed the album's name or the artist's). Nil when the track is another album's now.
    private func coverTarget(of track: TrackRecord, album albumID: Int64) async -> Int64? {
        if (try? await store.album(id: albumID)) != nil { return albumID }
        guard let now: TrackRecord = try? await store.track(id: track.id), let newID: Int64 = now.albumID,
            now.artistKey == track.artistKey
                || SearchKey.make(now.albumTitle ?? "") == SearchKey.make(track.albumTitle ?? ""),
            let album: AlbumRecord = try? await store.album(id: newID), album.trackCount == 1,
            album.coverFile == nil, album.palette == nil
        else { return nil }
        return newID
    }
}
