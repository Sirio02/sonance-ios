import Foundation
import Observation
import SonanceCore
import SonanceData
import SwiftUI
import UIKit

/// "Aggiungi alla libreria" (slice 8.3, ADR 0053): records downloaded whole, one track at a time after everything the player
/// needs (`GuestDemand.keep`), then handed to the import. Each has its folder on disk, so the work goes on after a relaunch
/// from the first track that is missing. Logs carry counts only.
@MainActor
@Observable
final class DiscoverKeeper {
    static let shared: DiscoverKeeper = DiscoverKeeper(
        shelf: GuestShelf.shared,
        root: DiscoverDemo.mode == nil
            ? LibraryLayout.current?.discoverDirectory
            : URL.temporaryDirectory.appending(path: "DiscoverKeep-\(UUID().uuidString)", directoryHint: .isDirectory),
        library: DiscoverDemo.mode == nil ? DiscoverLibrary.live : DiscoverLibrary.demo,
        isMetered: { () -> Bool in
            DiscoverDemo.mode == nil ? Connectivity.shared.isMetered : DiscoverLibrary.demoIsMetered
        })

    enum Phase: Equatable, Sendable {
        /// Behind another record, or the source is switched off.
        case waiting
        case downloading
        /// A cellular network the user has not said yes to.
        case waitingForWiFi
        /// The site did not answer after every try.
        case refused
        case noSpace
        case importing
        /// The import stopped (background, full disk, a restore): it goes on when the app is opened again.
        case suspended

        fileprivate var isRunnable: Bool {
            return self == .waiting || self == .downloading || self == .waitingForWiFi
        }
    }

    struct Job: Identifiable, Equatable, Sendable {
        var kept: KeptRecord
        let folder: URL
        /// Places whose file is in the folder.
        var arrived: Set<Int> = []
        /// Places the site no longer has.
        var gone: Set<Int> = []
        var phase: Phase = .waiting
        /// `record.json` is on disk.
        var isWritten: Bool = false

        var id: String { return kept.record.summary.id }
        var total: Int { return kept.places.count }
        var done: Int { return arrived.count + gone.count }
        /// 1-based: the track being downloaded.
        var current: Int { return min(done + 1, total) }
        fileprivate var missing: [Int] {
            return kept.places.filter { (place: Int) -> Bool in !arrived.contains(place) && !gone.contains(place) }
        }
        fileprivate var missingBytes: Int64 {
            return missing.reduce(0) { (sum: Int64, place: Int) -> Int64 in sum + kept.record.tracks[place].bytes }
        }
    }

    /// Left free beyond the record itself.
    static let spareBytes: Int64 = 200_000_000

    private(set) var jobs: [Job] = []
    /// By record, then by file name in the item: the tracks that are in the library with their audio.
    private var owned: [String: [String: TrackRow]] = [:]

    @ObservationIgnored private let shelf: GuestShelf
    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let library: DiscoverLibrary
    @ObservationIgnored private let isMetered: @MainActor () -> Bool
    @ObservationIgnored private let isAllowed: @MainActor () -> Bool
    @ObservationIgnored private let freeBytes: @MainActor (URL) -> Int64?
    @ObservationIgnored private var isStarted: Bool = false
    /// A track is on its way from the temporary folder to the record's.
    @ObservationIgnored private var isCopying: Bool = false
    /// Records the import is working on.
    @ObservationIgnored private var importing: Set<String> = []

    init(
        shelf: GuestShelf, root: URL?, library: DiscoverLibrary, isMetered: @escaping @MainActor () -> Bool,
        isAllowed: @escaping @MainActor () -> Bool = { () -> Bool in GuestShelf.sourceIsOn },
        freeBytes: @escaping @MainActor (URL) -> Int64? = { (url: URL) -> Int64? in BackupIO.availableBytes(at: url) }
    ) {
        self.shelf = shelf
        self.root = root
        self.library = library
        self.isMetered = isMetered
        self.isAllowed = isAllowed
        self.freeBytes = freeBytes
        shelf.onSettled = { [weak self] (_: Int64) in self?.step() }
    }

    // MARK: - What the pages read

    func job(of recordID: String) -> Job? {
        return jobs.first { (job: Job) -> Bool in job.id == recordID }
    }

    /// The library's track in each place of the record, nil where there is none.
    func libraryRows(of record: DiscoverRecord) -> [TrackRow?] {
        let rows: [String: TrackRow] = owned[record.summary.id] ?? [:]
        return record.tracks.map { (track: DiscoverTrack) -> TrackRow? in rows[track.fileName] }
    }

    var isOnMeteredNetwork: Bool { return isMetered() }

    /// Whether the library was asked about this record.
    func isKnown(_ record: DiscoverRecord) -> Bool {
        return owned[record.summary.id] != nil
    }

    /// The places "Aggiungi" would bring: not in the library, and still on the site.
    func missingPlaces(of record: DiscoverRecord) -> [Int] {
        let have: [TrackRow?] = libraryRows(of: record)
        let guests: [TrackRow] = shelf.rows(of: record)
        return record.tracks.indices.filter { (place: Int) -> Bool in
            have[place] == nil && !shelf.isGone(guests[place].id)
        }
    }

    /// How much of the track being downloaded is here, for the bar.
    func fraction(of job: Job) -> Double {
        var part: Double = 0
        if job.phase == .downloading, let id: Int64 = shelf.demand.keep,
            case .arriving(let fraction, _) = shelf.state(of: id) { part = fraction ?? 0 }
        return min((Double(job.done) + part) / Double(max(job.total, 1)), 1)
    }

    var isLate: Bool {
        guard let id: Int64 = shelf.demand.keep, case .arriving(_, let isLate) = shelf.state(of: id) else { return false }
        return isLate
    }

    /// Reads again which tracks of a record are in the library.
    func refresh(_ record: DiscoverRecord) async {
        guard let rows: [String: TrackRow] = await library.owned(record), owned[record.summary.id] != rows else { return }
        owned[record.summary.id] = rows
    }

    // MARK: - What the user asks

    /// `allowsMetered`: the user was told the size and said yes.
    func add(_ record: DiscoverRecord, allowsMetered: Bool) {
        guard job(of: record.summary.id) == nil, let root: URL = root else { return }
        let places: [Int] = missingPlaces(of: record)
        guard !places.isEmpty else { return }
        let folder: URL = root.appending(
            path: KeptRecord.folderName(recordID: record.summary.id), directoryHint: .isDirectory)
        jobs.append(Job(kept: KeptRecord(record: record, places: places, allowsMetered: allowsMetered), folder: folder))
        DiagLog.log("discover: adding a record tracks=\(places.count)")
        step()
    }

    /// Nothing of the record is in the library before its import begins; from there on it is a matter of seconds.
    func cancel(_ recordID: String) {
        guard let job: Job = job(of: recordID), job.phase != .importing else { return }
        remove(job)
        DiagLog.log("discover: adding given up")
        step()
    }

    func retry(_ recordID: String) {
        change(recordID) { (job: inout Job) in job.phase = .waiting }
        step()
    }

    /// "Scarica lo stesso", away from Wi-Fi.
    func allowMetered(_ recordID: String) {
        change(recordID) { (job: inout Job) in
            job.kept.allowsMetered = true
            try? job.kept.write(to: job.folder)
        }
        step()
    }

    // MARK: - Launch, scene, network

    /// The library is open: the records left half way go on.
    func start() async {
        guard !isStarted, let root: URL = root else { return }
        isStarted = true
        let found: [Job] = await DiscoverKeeper.read(root)
        jobs += found.filter { (old: Job) -> Bool in job(of: old.id) == nil }
        if !found.isEmpty { DiagLog.log("discover: records to go on with=\(found.count)") }
        follow()
        step()
    }

    /// The app is in front again: what stopped is tried once more.
    func sceneDidBecomeActive() {
        guard isStarted else { return }
        for index: Int in jobs.indices where [.refused, .noSpace, .suspended].contains(jobs[index].phase) {
            jobs[index].phase = .waiting
        }
        step()
    }

    /// Wi-Fi came or went.
    private func follow() {
        withObservationTracking {
            _ = isMetered()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.step()
                self?.follow()
            }
        }
    }

    @concurrent
    private static func read(_ root: URL) async -> [Job] {
        let folders: [URL] = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated: [(URL, Date)] = folders.map { (folder: URL) -> (URL, Date) in
            (folder, (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast)
        }
        return dated.sorted { (a: (URL, Date), b: (URL, Date)) -> Bool in a.1 < b.1 }.compactMap {
            (each: (URL, Date)) -> Job? in
            guard let kept: KeptRecord = KeptRecord.read(from: each.0) else {
                try? FileManager.default.removeItem(at: each.0)
                return nil
            }
            let arrived: [Int] = kept.places.filter { (place: Int) -> Bool in kept.hasTrack(place, in: each.0) }
            return Job(kept: kept, folder: each.0, arrived: Set(arrived), isWritten: true)
        }
    }

    // MARK: - The work

    /// Looks at the records in order and asks for the first missing track of the first one that can go on. Called at every
    /// change: it starts nothing twice.
    func step() {
        guard !isCopying else { return }
        guard isAllowed() else {
            for job: Job in jobs where job.phase.isRunnable { set(job.id, .waiting) }
            shelf.keep(nil)
            return
        }
        var isTaken: Bool = false
        for id: String in jobs.map(\.id) {
            guard let job: Job = job(of: id), job.phase.isRunnable else { continue }
            if job.missing.isEmpty {
                bringIn(job)
            } else if isTaken {
                set(id, .waiting)
            } else {
                isTaken = goOn(id)
            }
        }
        if !isTaken { shelf.keep(nil) }
    }

    /// True when a track of this record is on its way.
    private func goOn(_ id: String) -> Bool {
        guard let job: Job = job(of: id) else { return false }
        if isMetered() && !job.kept.allowsMetered {
            set(id, .waitingForWiFi)
            return false
        }
        // Its tracks stay twice on the disk for a moment, here and in the library.
        if let root: URL = root, let free: Int64 = freeBytes(root.deletingLastPathComponent()),
            free < job.missingBytes * 2 + DiscoverKeeper.spareBytes {
            set(id, .noSpace)
            return false
        }
        if !job.isWritten {
            guard (try? job.kept.write(to: job.folder)) != nil else {
                set(id, .noSpace)
                return false
            }
            change(id) { (job: inout Job) in job.isWritten = true }
        }
        let guests: [TrackRow] = shelf.rows(of: job.kept.record)
        for place: Int in job.missing {
            let track: Int64 = guests[place].id
            switch shelf.state(of: track) {
            case .ready:
                set(id, .downloading)
                shelf.keep(track)
                take(track, place: place, of: job)
                return true
            case .gone:
                change(id) { (job: inout Job) in job.gone.insert(place) }
            case .refused where shelf.demand.keep == track:
                set(id, .refused)
                return false
            case .refused, .absent, .arriving:
                set(id, .downloading)
                shelf.keep(track)
                return true
            }
        }
        // The last ones were gone.
        if let left: Job = self.job(of: id) { bringIn(left) }
        return false
    }

    private func take(_ track: Int64, place: Int, of job: Job) {
        isCopying = true
        let destination: URL = job.kept.trackURL(place, in: job.folder)
        Task { [weak self] in
            guard let self else { return }
            let result: GuestCopy = await self.shelf.copy(track, to: destination)
            self.isCopying = false
            switch result {
            case .done: self.change(job.id) { (job: inout Job) in job.arrived.insert(place) }
            case .noFile: self.shelf.retry(track)  // iOS emptied the temporary folder: it is downloaded again
            case .failed: self.set(job.id, .noSpace)
            }
            self.step()
        }
    }

    /// Every track is here: the import takes the folder, and removes it at the end.
    private func bringIn(_ job: Job) {
        guard !job.arrived.isEmpty else {
            remove(job)
            return
        }
        set(job.id, .importing)
        guard importing.insert(job.id).inserted else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.library.savePicture(job.kept.record, job.folder)
            await self.library.importRecord(job.kept, job.folder)
            await self.refresh(job.kept.record)
            self.importing.remove(job.id)
            let marker: URL = job.folder.appending(path: KeptRecord.fileName, directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)) {
                self.set(job.id, .suspended)
            } else {
                self.jobs.removeAll { (each: Job) -> Bool in each.id == job.id }
                DiagLog.log("discover: record added tracks=\(job.arrived.count) gone=\(job.gone.count)")
                AccessibilityNotification.Announcement(String(localized: "In libreria")).post()
            }
            self.step()
        }
    }

    private func remove(_ job: Job) {
        jobs.removeAll { (each: Job) -> Bool in each.id == job.id }
        try? FileManager.default.removeItem(at: job.folder)
    }

    private func set(_ id: String, _ phase: Phase) {
        change(id) { (job: inout Job) in job.phase = phase }
    }

    private func change(_ id: String, _ body: (inout Job) -> Void) {
        guard let index: Int = jobs.firstIndex(where: { (job: Job) -> Bool in job.id == id }) else { return }
        var job: Job = jobs[index]
        body(&job)
        if job != jobs[index] { jobs[index] = job }
    }
}

/// What the keeper needs from the library: the app's own, the demo's (nothing real is touched) or a test's.
@MainActor
struct DiscoverLibrary {
    /// The tracks of a record in the library, by file name in the item; nil when the library cannot say now.
    let owned: @MainActor (DiscoverRecord) async -> [String: TrackRow]?
    /// Writes the cover in the folder, when there is one.
    let savePicture: @MainActor (DiscoverRecord, URL) async -> Void
    /// Returns when the import is idle; the folder is gone when the record is in.
    let importRecord: @MainActor (KeptRecord, URL) async -> Void

    static let live: DiscoverLibrary = DiscoverLibrary(
        owned: { (record: DiscoverRecord) async -> [String: TrackRow]? in
            guard let store: LibraryStore = LibraryHost.shared.store,
                let ids: [String: Int64] = try? await store.ownedTracks(itemID: record.summary.id),
                let found: [TrackRecord] = try? await store.tracks(ids: Array(ids.values)) else { return nil }
            var rows: [Int64: TrackRow] = [:]
            for track: TrackRecord in found {
                // Without its audio (a restore without files) it is as good as missing: adding it brings the file back.
                let row: TrackRow = TrackRow(track)
                if PlayerModel.fileURL(of: row) != nil { rows[row.id] = row }
            }
            return ids.compactMapValues { (id: Int64) -> TrackRow? in rows[id] }
        },
        savePicture: { (record: DiscoverRecord, folder: URL) async in
            let id: String = record.summary.id
            var image: UIImage? = nil
            if let file: String = record.coverFileName {
                image = await DiscoverPictures.image(id: id, coverFile: file, pixels: DiscoverPictures.coverPixels)
            }
            if image == nil {
                image = await DiscoverPictures.image(id: id, coverFile: nil, pixels: DiscoverPictures.thumbnailPixels)
            }
            guard let picture: CGImage = image?.cgImage else { return }
            await Task.detached(priority: .utility) {
                _ = GuestFiles.write(picture, name: KeptRecord.coverName, in: folder)
            }.value
        },
        importRecord: { (_: KeptRecord, folder: URL) async in
            await ImportCoordinator.shared.importRecord(folder: folder)
            LibraryHost.shared.noteChange()
        })
}
