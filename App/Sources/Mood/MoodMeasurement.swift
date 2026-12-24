import Foundation
import Observation
import SonanceAudio
import SonanceCore
import SonanceData
import UIKit

/// The mood trial (slice 7.5, SPEC 10): measures level, brightness and tempo of the tracks and puts them in groups, for
/// a person to judge whether they make sense. Nothing runs until the button is pressed. Then like
/// `LoudnessCoordinator`: one track at a time, at low priority, only with the app in front, never during the self-test or with a restore
/// pending. Logs and report carry counts only.
@MainActor
@Observable
final class MoodMeasurement {
    enum Phase: Sendable {
        case idle
        case running
        /// Started, but the app is not in front, or the phone is busy with something that must not be disturbed.
        case paused
    }

    struct Track: Identifiable, Sendable, Equatable {
        let row: TrackRow
        let features: MoodFeatures
        var id: Int64 { return row.id }
    }

    struct Group: Identifiable, Sendable, Equatable {
        let result: MoodGroupResult
        /// The most typical first.
        let tracks: [Track]
        var id: Int { return result.group.rawValue }
    }

    /// Everything that is worked out from the measures, off the main actor.
    struct Digest: Sendable, Equatable {
        /// The six groups, or none before the first measure.
        var groups: [Group] = []
        /// Tracks with their three numbers (a silent one has none).
        var measured: Int = 0
        var withoutTempo: Int = 0
        /// Median: a track measured while the phone was busy, or put to sleep, must not count for ten.
        var secondsPerTrack: Double? = nil
    }

    static let shared: MoodMeasurement = MoodMeasurement()
    nonisolated static let summaryKey: String = "mood.summary"

    private(set) var phase: Phase = .idle
    /// Until the library and the file have been read.
    private(set) var isLoading: Bool = true
    private(set) var failed: Bool = false
    private(set) var total: Int = 0
    /// Tracks still to be measured.
    private(set) var pendingCount: Int = 0
    /// Files that could not be read since launch.
    private(set) var unreadableCount: Int = 0
    private(set) var digest: Digest = Digest()

    var doneCount: Int { return total - pendingCount }

    @ObservationIgnored private let file: MoodFile = MoodFile()
    @ObservationIgnored private var hasReadFile: Bool = false
    @ObservationIgnored private var loadedRevision: Int? = nil
    @ObservationIgnored private var rows: [TrackRow] = []
    @ObservationIgnored private var records: [Int64: MoodRecord] = [:]
    /// The next one is the last.
    @ObservationIgnored private var pending: [TrackRow] = [] {
        didSet { pendingCount = pending.count }
    }
    @ObservationIgnored private var unreadable: Set<Int64> = [] {
        didSet { unreadableCount = unreadable.count }
    }
    @ObservationIgnored private var work: Task<Void, Never>? = nil
    @ObservationIgnored private var digestTicket: Int = 0
    @ObservationIgnored private var sinceDigest: Int = 0
    @ObservationIgnored private var hasLoggedWriteFailure: Bool = false

    private init() {}

    // MARK: Reading

    /// The library and what was already measured; called by the page, again when the library changes.
    func load(revision: Int) async {
        if loadedRevision == revision { return }
        failed = false
        if LibraryDemo.mode != nil {
            let demo: [TrackRow] = LibraryDemo.rows(sort: .title)
            for row: TrackRow in demo { records[row.id] = MoodMeasurement.demoRecord(row) }
            hasReadFile = true
        }
        if !hasReadFile {
            let stored: [Int64: MoodRecord] = await file.load()
            // What was measured meanwhile is newer than the file that was read.
            records.merge(stored) { (current: MoodRecord, _: MoodRecord) -> MoodRecord in current }
            hasReadFile = true
        }
        do {
            let found: [TrackRow] = try await MoodMeasurement.libraryRows()
            if Task.isCancelled { return }
            rows = found
        } catch is LibraryDataError {
            return  // the database is opening: the revision changes when it is ready
        } catch {
            if !Task.isCancelled { failed = true }
            return
        }
        loadedRevision = revision
        total = rows.count
        let known: [Int64: MoodRecord] = records
        let skipped: Set<Int64> = unreadable
        pending = rows.reversed().filter { (row: TrackRow) -> Bool in
            known[row.id]?.hash != MoodRecord.hash(of: row) && !skipped.contains(row.id)
        }
        await refreshDigest()
        isLoading = false
    }

    func retry() async {
        loadedRevision = nil
        await load(revision: LibraryHost.shared.revision)
    }

    private static func libraryRows() async throws -> [TrackRow] {
        if LibraryDemo.mode != nil { return LibraryDemo.rows(sort: .title) }
        guard let store: LibraryStore = LibraryHost.shared.store else { throw LibraryDataError.notReady }
        var result: [TrackRow] = []
        var cursor: TrackPageCursor? = nil
        repeat {
            // By title: whoever stops half way has a fair sample, not the albums of the first artists.
            let page: TrackLoader.Page = try await TrackLoader.page(
                store: store, sort: .title, after: cursor, limit: TrackListModel.pageSize)
            result.append(contentsOf: page.rows)
            cursor = page.rows.isEmpty ? nil : page.next
        } while cursor != nil
        return result
    }

    // MARK: The button

    var canStart: Bool { return !isLoading && phase == .idle && pendingCount > 0 && LibraryDemo.mode == nil }

    func start() {
        guard canStart, work == nil else { return }
        DiagLog.log("mood: start pending=\(pending.count)")
        enter(mayWork ? .running : .paused)
        work = Task(priority: .utility) { [weak self] in
            await self?.measureAll()
            // A task that was stopped has already been replaced, or nobody wants one.
            guard let self, !Task.isCancelled else { return }
            self.finish()
            await self.refreshDigest()
        }
    }

    func stop() {
        guard let work else { return }
        work.cancel()
        finish()
        Task { await refreshDigest() }
    }

    /// The screen stays on only while something is being measured: a pause may last for days (a restore that waits for
    /// the app to be opened again).
    private func enter(_ next: Phase) {
        if phase != next { phase = next }
        KeepAwake.shared.set(next == .running, for: .mood)
    }

    private func finish() {
        work = nil
        enter(.idle)
        DiagLog.log("mood: stop done=\(doneCount) pending=\(pending.count) unreadable=\(unreadable.count)")
    }

    // MARK: Measuring

    private var mayWork: Bool {
        return UIApplication.shared.applicationState != .background && !PlayerModel.shared.isSelfTesting
            && !RestoreGate.isPending
    }

    private func measureAll() async {
        guard let layout: LibraryLayout = LibraryLayout.current else { return }
        while !Task.isCancelled, let row: TrackRow = pending.last {
            guard mayWork else {
                enter(.paused)
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            enter(.running)
            await measure(row, at: layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension))
        }
    }

    private func measure(_ row: TrackRow, at url: URL) async {
        let started: ContinuousClock.Instant = ContinuousClock.now
        let probe: Task<MoodFeatures?, any Error> = Task(priority: .utility) { () async throws -> MoodFeatures? in
            try await MoodProbe.measure(url: url)
        }
        // Nobody tells this class about the self-test or the background: it looks, four times a second.
        let watch: Task<Void, Never> = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                if !self.mayWork {
                    probe.cancel()
                    return
                }
            }
        }
        let outcome: Result<MoodFeatures?, any Error> = await withTaskCancellationHandler {
            await probe.result
        } onCancel: {
            probe.cancel()
        }
        watch.cancel()
        switch outcome {
        case .success(let features):
            let record: MoodRecord = MoodRecord(
                id: row.id, hash: MoodRecord.hash(of: row), features: features,
                seconds: started.duration(to: ContinuousClock.now).totalSeconds)
            records[row.id] = record
            removePending(row.id)
            if await !file.append(record), !hasLoggedWriteFailure {
                hasLoggedWriteFailure = true
                DiagLog.log("mood: measures not saved")
            }
        case .failure(let error):
            // Stopped or paused: the track stays the next one.
            if error is CancellationError { return }
            // The error may carry the path: only its code.
            unreadable.insert(row.id)
            removePending(row.id)
            DiagLog.log("mood: not measured (\((error as NSError).code))")
        }
        sinceDigest += 1
        // The groups are relative to all the tracks, so they move with each one: often at first, then less.
        if sinceDigest >= max(10, doneCount / 20) { await refreshDigest() }
    }

    private func removePending(_ id: Int64) {
        if pending.last?.id == id {
            pending.removeLast()
        } else {
            pending.removeAll { (row: TrackRow) -> Bool in row.id == id }  // the library was read again meanwhile
        }
    }

    // MARK: Groups

    private func refreshDigest() async {
        sinceDigest = 0
        digestTicket += 1
        let ticket: Int = digestTicket
        let fresh: Digest = await Digest.make(rows: rows, records: records)
        guard ticket == digestTicket else { return }
        digest = fresh
        if LibraryDemo.mode == nil, fresh.measured > 0 {
            let text: String = MoodText.report(fresh, total: total, unreadable: unreadable.count)
            UserDefaults.standard.set(text, forKey: MoodMeasurement.summaryKey)
        }
    }

    /// Lines for the Diagnostics report: counts and means only. Of the last measure, after a relaunch too.
    static var reportLines: [String] {
        guard let text: String = UserDefaults.standard.string(forKey: summaryKey) else {
            return ["Misura del mood: mai fatta"]
        }
        return text.components(separatedBy: "\n")
    }

    // MARK: Demo

    /// Invented numbers, spread by the ID, for UI tests and screenshots.
    nonisolated static func demoRecord(_ row: TrackRow) -> MoodRecord {
        func spread(_ step: Double) -> Double {
            return (Double(row.id) * step).truncatingRemainder(dividingBy: 1)
        }
        let tempo: Double? = row.id % 9 == 0 ? nil : (62 + 100 * spread(0.732_051)).rounded()
        let features: MoodFeatures = MoodFeatures(
            energyDB: -26 + 17 * spread(0.618_034), energyRangeDB: 3 + 8 * spread(0.236_068),
            brightnessHz: 900 + 2_800 * spread(0.414_214), tempo: tempo, beatStrength: tempo == nil ? 0.05 : 0.4)
        return MoodRecord(id: row.id, hash: MoodRecord.hash(of: row), features: features, seconds: 0.6)
    }
}

extension MoodMeasurement.Digest {
    /// Measures of tracks that are gone are left out.
    @concurrent static func make(rows: [TrackRow], records: [Int64: MoodRecord]) async -> MoodMeasurement.Digest {
        var digest: MoodMeasurement.Digest = MoodMeasurement.Digest()
        var byID: [Int64: MoodMeasurement.Track] = [:]
        var seconds: [Double] = []
        for row: TrackRow in rows {
            guard let record: MoodRecord = records[row.id], record.hash == MoodRecord.hash(of: row) else { continue }
            seconds.append(record.seconds)
            guard let features: MoodFeatures = record.features else { continue }
            byID[row.id] = MoodMeasurement.Track(row: row, features: features)
            if features.tempo == nil { digest.withoutTempo += 1 }
        }
        digest.measured = byID.count
        if !seconds.isEmpty {
            seconds.sort()
            digest.secondsPerTrack = seconds[seconds.count / 2]
        }
        if byID.isEmpty { return digest }
        let results: [MoodGroupResult] = MoodGrouping.groups(
            byID.mapValues { (track: MoodMeasurement.Track) -> MoodFeatures in track.features })
        digest.groups = results.map { (result: MoodGroupResult) -> MoodMeasurement.Group in
            let tracks: [MoodMeasurement.Track] = result.trackIDs.compactMap { (id: Int64) -> MoodMeasurement.Track? in
                byID[id]
            }
            return MoodMeasurement.Group(result: result, tracks: tracks)
        }
        return digest
    }
}
