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
        /// Every track is here, the cover is not: it can still be given up.
        case picture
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
        /// The cover was asked for in vain once: the next time the record goes in without it.
        var missedPicture: Bool = false

        var id: String { return kept.record.summary.id }
        /// Tells apart two attempts at the same record.
        fileprivate var name: String { return folder.lastPathComponent }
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
        /// What is still to come is stored twice for a moment; what is here is copied once more by the import.
        fileprivate var neededBytes: Int64 {
            return missingBytes * 2 + DiscoverKeeper.spareBytes
                + arrived.reduce(0) { (sum: Int64, place: Int) -> Int64 in sum + kept.record.tracks[place].bytes }
        }
    }

    /// Left free beyond the record itself.
    nonisolated static let spareBytes: Int64 = 200_000_000

    private(set) var jobs: [Job] = []
    /// By record, then by file name in the item: the tracks that are in the library with their audio.
    private var owned: [String: [String: TrackRow]] = [:]

    @ObservationIgnored private let shelf: GuestShelf
    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let library: DiscoverLibrary
    @ObservationIgnored private let isMetered: @MainActor () -> Bool
    @ObservationIgnored private let isAllowed: @MainActor () -> Bool
    @ObservationIgnored private let freeBytes: @MainActor (URL) async -> Int64?
    /// The app is in front: an import cut short by the background is asked for again at once.
    @ObservationIgnored private let isInFront: @MainActor () -> Bool
    @ObservationIgnored private var isStarted: Bool = false
    /// `isAllowed` at the last step.
    @ObservationIgnored private var wasAllowed: Bool = true
    /// The free space, for the step that asked. Read off the main actor: 18 ms a time on the iPhone, up to 55 (IPA #63).
    private enum Room {
        case unread
        case reading
        case read(Int64?)
    }
    @ObservationIgnored private var room: Room = .unread
    /// By record, then by file name in the item: how many times the library refused a file that had come whole.
    private var refusals: [String: [String: Int]] = [:]
    /// A track is on its way from the temporary folder to the record's.
    @ObservationIgnored private var isCopying: Bool = false
    /// Folders on their way into the library, from the wait for the cover on.
    @ObservationIgnored private var importing: Set<String> = []
    /// The searches for a cover, by folder: one at a time for each record.
    @ObservationIgnored private var pictures: [String: Task<Bool, Never>] = [:]

    init(
        shelf: GuestShelf, root: URL?, library: DiscoverLibrary, isMetered: @escaping @MainActor () -> Bool,
        isAllowed: @escaping @MainActor () -> Bool = { () -> Bool in GuestShelf.sourceIsOn },
        freeBytes: @escaping @MainActor (URL) async -> Int64? = { (url: URL) async -> Int64? in
            await DiscoverKeeper.readFreeBytes(at: url)
        },
        isInFront: @escaping @MainActor () -> Bool = { () -> Bool in UIApplication.shared.applicationState == .active }
    ) {
        self.shelf = shelf
        self.root = root
        self.library = library
        self.isMetered = isMetered
        self.isAllowed = isAllowed
        self.freeBytes = freeBytes
        self.isInFront = isInFront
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

    /// The places "Aggiungi" would bring: not in the library, still on the site, and not refused twice by the library since
    /// the launch (the second time the file was a new download).
    func missingPlaces(of record: DiscoverRecord) -> [Int] {
        let have: [TrackRow?] = libraryRows(of: record)
        let guests: [TrackRow] = shelf.rows(of: record)
        let refused: [String: Int] = refusals[record.summary.id] ?? [:]
        return record.tracks.indices.filter { (place: Int) -> Bool in
            have[place] == nil && !shelf.isGone(guests[place].id) && refused[record.tracks[place].fileName, default: 0] < 2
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
            path: KeptRecord.newFolderName(recordID: record.summary.id), directoryHint: .isDirectory)
        var job: Job = Job(
            kept: KeptRecord(record: record, places: places, allowsMetered: allowsMetered), folder: folder)
        // On disk at once, also when it must wait for Wi-Fi or for another record: the app may be closed meanwhile.
        job.isWritten = (try? job.kept.write(to: folder)) != nil
        jobs.append(job)
        DiagLog.log("discover: adding a record tracks=\(places.count)")
        step()
    }

    /// Nothing of the record is in the library before its import begins; from there on it is a matter of seconds. What an
    /// import cut short had added stays.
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
        for old: Job in found {
            guard let known: Job = job(of: old.id) else {
                jobs.append(old)
                continue
            }
            // Two folders of one record: one is enough. The one just written may be in the list too.
            if known.name != old.name { try? FileManager.default.removeItem(at: old.folder) }
        }
        if !found.isEmpty { DiagLog.log("discover: records to go on with=\(found.count)") }
        follow()
        // The switches of the source are preferences.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated {
                guard let self, !self.jobs.isEmpty, self.isAllowed() != self.wasAllowed else { return }
                self.step()
            }
        }
        step()
    }

    /// The app is in front again: what stopped is tried once more.
    func sceneDidBecomeActive() {
        guard isStarted else { return }
        tryAgain([.refused, .noSpace, .suspended])
    }

    private func tryAgain(_ phases: [Phase]) {
        for index: Int in jobs.indices where phases.contains(jobs[index].phase) { jobs[index].phase = .waiting }
        step()
    }

    /// The network changed: Wi-Fi came or went, or there is one again.
    private func follow() {
        withObservationTracking {
            _ = isMetered()
            _ = Connectivity.shared.isOnline
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.follow()
                self.tryAgain(Connectivity.shared.isOnline ? [.refused] : [])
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
    /// change: it starts nothing twice. A record that needs the free space waits for a reading, which calls this again.
    func step() {
        // A reading serves one step: files come and go in between.
        defer { if case .read = room { room = .unread } }
        guard !isCopying else { return }
        wasAllowed = isAllowed()
        guard wasAllowed else {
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
        guard let hasRoom: Bool = hasRoom(for: job) else { return true }
        if !hasRoom {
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
        // Ahead of the import, while the site is answering.
        if job.arrived.isEmpty { _ = picture(of: job) }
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

    /// nil while the free space is being read: `step` is called again when it is known.
    private func hasRoom(for job: Job) -> Bool? {
        guard let root: URL = root else { return true }
        switch room {
        case .read(let free): return free.map { (free: Int64) -> Bool in free >= job.neededBytes } ?? true
        case .reading: return nil
        case .unread:
            room = .reading
            let volume: URL = root.deletingLastPathComponent()
            Task { [weak self, freeBytes = self.freeBytes] in
                let free: Int64? = await freeBytes(volume)
                guard let self else { return }
                self.room = .read(free)
                self.step()
            }
            return nil
        }
    }

    @concurrent
    private static func readFreeBytes(at url: URL) async -> Int64? {
        return BackupIO.availableBytes(at: url)
    }

    /// The same attempt is still there: the record may have been given up meanwhile, and even asked for again.
    private func isCurrent(_ job: Job) -> Bool {
        return self.job(of: job.id)?.name == job.name
    }

    /// The search for the cover that is under way, or a new one. One that failed is forgotten: the next caller asks again.
    private func picture(of job: Job) -> Task<Bool, Never> {
        if let running: Task<Bool, Never> = pictures[job.name] { return running }
        let search: Task<Bool, Never> = Task { [weak self, library = self.library] in
            let isDone: Bool = await library.savePicture(job.kept.record, job.folder)
            if !isDone { self?.pictures[job.name] = nil }
            return isDone
        }
        pictures[job.name] = search
        return search
    }

    private func take(_ track: Int64, place: Int, of job: Job) {
        isCopying = true
        let destination: URL = job.kept.trackURL(place, in: job.folder)
        Task { [weak self] in
            guard let self else { return }
            let result: GuestCopy = await self.shelf.copy(track, to: destination)
            self.isCopying = false
            guard self.isCurrent(job) else {
                self.step()
                return
            }
            switch result {
            case .done: self.change(job.id) { (job: inout Job) in job.arrived.insert(place) }
            case .noFile: self.shelf.retry(track)  // iOS emptied the temporary folder: it is downloaded again
            case .failed where !KeptRecord.exists(in: job.folder): self.remove(job)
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
        guard let hasRoom: Bool = hasRoom(for: job) else { return }
        guard hasRoom else {
            set(job.id, .noSpace)
            return
        }
        set(job.id, .picture)
        guard importing.insert(job.name).inserted else { return }
        Task { [weak self] in
            guard let self else { return }
            // No later chance: nothing looks for the cover of these albums afterwards (ADR 0053 #8).
            let hasPicture: Bool = await self.picture(of: job).value
            guard self.isCurrent(job) else {
                self.importing.remove(job.name)
                return
            }
            if !hasPicture, !job.missedPicture {
                self.importing.remove(job.name)
                self.change(job.id) { (job: inout Job) in
                    job.missedPicture = true
                    job.phase = .refused
                }
                self.step()
                return
            }
            self.set(job.id, .importing)
            var refused: Set<Int> = await self.library.importRecord(job.kept, job.folder)
            // Cut short by the background, and the app is in front again.
            if KeptRecord.exists(in: job.folder), self.isInFront() {
                refused.formUnion(await self.library.importRecord(job.kept, job.folder))
            }
            await self.refresh(job.kept.record)
            self.tellPlayer(job.kept.record)
            self.importing.remove(job.name)
            if KeptRecord.exists(in: job.folder) {
                self.set(job.id, .suspended)
            } else {
                self.jobs.removeAll { (each: Job) -> Bool in each.id == job.id }
                self.pictures[job.name] = nil
                // The folder goes also when the import was cancelled or no file was good.
                let rows: [TrackRow?] = self.libraryRows(of: job.kept.record)
                let added: Int = job.arrived.filter { (place: Int) -> Bool in rows[place] != nil }.count
                DiagLog.log("discover: record ended tracks=\(job.arrived.count) added=\(added) gone=\(job.gone.count)")
                self.noteRefusals(job, refused: refused)
                if added > 0 { AccessibilityNotification.Announcement(String(localized: "In libreria")).post() }
            }
            self.step()
        }
    }

    /// Files that came whole and that the import found no good (not those of an import the user stopped). They go from the
    /// temporary folder too: a bad copy of a good track is downloaded again, not handed in again. One that is on the disc
    /// stays, and does not count: the next try would hand in the same bytes.
    private func noteRefusals(_ job: Job, refused: Set<Int>) {
        let guests: [TrackRow] = shelf.rows(of: job.kept.record)
        for place: Int in job.arrived where refused.contains(place) && shelf.discard(guests[place].id) {
            refusals[job.id, default: [:]][job.kept.record.tracks[place].fileName, default: 0] += 1
        }
    }

    /// A queue made before the record came in goes on from the library (ADR 0053 #9).
    private func tellPlayer(_ record: DiscoverRecord) {
        var owned: [Int64: TrackRow] = [:]
        for (guest, row) in zip(shelf.rows(of: record), libraryRows(of: record)) { owned[guest.id] = row }
        if !owned.isEmpty { shelf.onOwned?(owned) }
    }

    private func remove(_ job: Job) {
        jobs.removeAll { (each: Job) -> Bool in each.id == job.id }
        pictures.removeValue(forKey: job.name)?.cancel()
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
    /// Writes the cover in the folder. False when it cannot be had now; true also when the record has none.
    let savePicture: @MainActor (DiscoverRecord, URL) async -> Bool
    /// Returns when the import is idle, with the places whose file is no good; the folder is gone when the record is in.
    let importRecord: @MainActor (KeptRecord, URL) async -> Set<Int>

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
        savePicture: { (record: DiscoverRecord, folder: URL) async -> Bool in
            if KeptRecord.hasCover(in: folder) { return true }
            let id: String = record.summary.id
            var answer: DiscoverPictureAnswer<UIImage> = .nothing
            if let file: String = record.coverFileName {
                answer = await DiscoverPictures.fetch(id: id, coverFile: file, pixels: DiscoverPictures.coverPixels)
            }
            if case .nothing = answer {
                answer = await DiscoverPictures.fetch(id: id, coverFile: nil, pixels: DiscoverPictures.thumbnailPixels)
            }
            switch answer {
            case .later: return false
            case .nothing: return true
            case .found(let image):
                guard let picture: CGImage = image.cgImage else { return true }
                return await Task.detached(priority: .utility) { () -> Bool in
                    // Given up meanwhile: the folder must not come back.
                    guard KeptRecord.exists(in: folder) else { return true }
                    return GuestFiles.write(picture, name: KeptRecord.coverName, in: folder)
                }.value
            }
        },
        importRecord: { (kept: KeptRecord, folder: URL) async -> Set<Int> in
            let names: Set<String> = await ImportCoordinator.shared.importRecord(folder: folder)
            LibraryHost.shared.noteChange()
            return Set(kept.places.filter { (place: Int) -> Bool in
                names.contains(kept.trackURL(place, in: folder).lastPathComponent)
            })
        })
}
