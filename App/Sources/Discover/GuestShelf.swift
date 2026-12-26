import Foundation
import Observation
import SonanceCore
import SonanceServices
import UIKit

/// Where the file of a guest is.
enum GuestState: Equatable, Sendable {
    /// Not here, and nobody is bringing it.
    case absent
    /// Being downloaded. `fraction` nil: not a byte yet, or its size is unknown. `isLate`: `GuestRules.lateSeconds`
    /// have passed without a byte, or it is waiting for another try.
    case arriving(fraction: Double?, isLate: Bool)
    case ready
    /// The site did not answer after every try.
    case refused
    /// Missing on the site, or not music.
    case gone
}

/// How the copy of a guest's file ended (`GuestShelf.copy`).
enum GuestCopy: Sendable, Equatable {
    case done
    /// The file is not in the temporary folder any more.
    case noFile
    case failed
}

/// The guests of the player (slice 8.2, ADR 0052): the rows of a record of "Scopri", their files in the temporary folder
/// (`GuestFiles`), one download at a time (`GuestDemand`), and the picture and colours of their disc. Logs carry counts and
/// times only.
@MainActor
@Observable
final class GuestShelf {
    static let shared: GuestShelf = GuestShelf(
        fetcher: DiscoverDemo.mode == nil ? GuestSessionFetcher() : GuestDemoFetcher(),
        lateSeconds: DiscoverDemo.mode == nil ? GuestRules.lateSeconds : 1,
        waitToRetry: { (attempt: Int) async -> Bool in
            if DiscoverDemo.mode != nil { return !Task.isCancelled }
            return await Connectivity.shared.waitToRetry(attempt: attempt)
        })

    private struct Track {
        let url: URL?
        let name: String
        let recordID: String
    }

    /// What the disc shows: a file name for `CoverImage` and the colours of the vinyl.
    private struct Look {
        let coverFile: String
        let palette: PressingPalette?
    }

    // MARK: State the views read

    private(set) var running: Int64? = nil
    private var fraction: Double? = nil
    private var isLate: Bool = false
    @ObservationIgnored private var hasBytes: Bool = false
    private var ready: Set<Int64> = []
    private var refused: Set<Int64> = []
    private var gone: Set<Int64> = []

    // MARK: The player's side

    /// The file of a track is here.
    @ObservationIgnored var onArrived: ((Int64) -> Void)?
    /// The site has no such file: the queue goes on without it.
    @ObservationIgnored var onGone: ((Int64) -> Void)?
    /// The track the user waits for was refused.
    @ObservationIgnored var onRefused: (() -> Void)?
    /// A download ended, whatever the outcome (`DiscoverKeeper`).
    @ObservationIgnored var onSettled: ((Int64) -> Void)?
    /// The rows of a record changed: its picture arrived.
    @ObservationIgnored var onRows: (([TrackRow]) -> Void)?
    /// Guests that are tracks of the library now (`DiscoverKeeper`).
    @ObservationIgnored var onOwned: (([Int64: TrackRow]) -> Void)?
    /// Tracks the engine holds or is about to: their files stay.
    @ObservationIgnored var inUse: (() -> Set<Int64>)?

    @ObservationIgnored private(set) var demand: GuestDemand = GuestDemand()
    @ObservationIgnored private var ids: GuestIDs = GuestIDs()
    @ObservationIgnored private var tracks: [Int64: Track] = [:]
    @ObservationIgnored private var records: [String: DiscoverRecord] = [:]
    @ObservationIgnored private var looks: [String: Look] = [:]
    /// Records whose picture is being fetched.
    @ObservationIgnored private var looking: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>? = nil
    /// Grows at every download started or stopped: an answer of an older one is dropped.
    @ObservationIgnored private var ticket: Int = 0
    /// A busy site asked for a pause: nothing is asked before.
    @ObservationIgnored private var restUntil: ContinuousClock.Instant? = nil
    @ObservationIgnored private var releaseTask: Task<Void, Never>? = nil
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    @ObservationIgnored private let fetcher: any GuestFetcher
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let lateSeconds: Double
    @ObservationIgnored private let limit: Int64
    @ObservationIgnored private let isAllowed: @MainActor () -> Bool
    /// Waits before another try; false when cancelled.
    @ObservationIgnored private let waitToRetry: @MainActor (Int) async -> Bool

    init(
        fetcher: any GuestFetcher, root: URL = GuestFiles.folder, lateSeconds: Double = GuestRules.lateSeconds,
        limit: Int64 = GuestRules.folderLimit,
        isAllowed: @escaping @MainActor () -> Bool = { () -> Bool in GuestShelf.sourceIsOn },
        waitToRetry: @escaping @MainActor (Int) async -> Bool
    ) {
        self.fetcher = fetcher
        self.root = root
        self.lateSeconds = lateSeconds
        self.limit = limit
        self.isAllowed = isAllowed
        self.waitToRetry = waitToRetry
    }

    /// Offline is no reason to refuse: the download waits for the network.
    static var sourceIsOn: Bool {
        if RestoreGate.isPending { return false }
        if case .off = DiscoverEnvironment.app.availability() { return false }
        return true
    }

    // MARK: - Rows

    /// The record's tracks as the player wants them. The same track has the same ID until the app closes.
    func rows(of record: DiscoverRecord) -> [TrackRow] {
        let recordID: String = record.summary.id
        if records[recordID] != record {
            records[recordID] = record
            for track: DiscoverTrack in record.tracks {
                let key: GuestKey = GuestKey(recordID: recordID, fileName: track.fileName)
                let id: Int64 = ids.id(for: key)
                let name: String = GuestFiles.trackName(key)
                tracks[id] = Track(
                    url: DiscoverProvider.fileURL(id: recordID, fileName: track.fileName), name: name, recordID: recordID)
                // Left from another time: it plays at once.
                if GuestFiles.exists(name, in: root) { ready.insert(id) }
            }
        }
        let look: Look? = looks[recordID]
        return record.tracks.map { (track: DiscoverTrack) -> TrackRow in
            TrackRow(
                id: ids.id(for: GuestKey(recordID: recordID, fileName: track.fileName)), title: track.title,
                artist: track.artist, albumTitle: record.summary.title,
                durationMs: track.seconds.map { (seconds: Double) -> Int in Int((seconds * 1000).rounded()) },
                trackNumber: track.number, coverFile: look?.coverFile, sortKey: "", fileExtension: "mp3",
                artistKey: SearchKey.make(track.artist), palette: look?.palette)
        }
    }

    /// The record a guest comes from.
    func summary(of trackID: Int64) -> DiscoverSummary? {
        return tracks[trackID].flatMap { (track: Track) -> DiscoverSummary? in records[track.recordID]?.summary }
    }

    func state(of trackID: Int64) -> GuestState {
        if ready.contains(trackID) { return .ready }
        if gone.contains(trackID) { return .gone }
        if running == trackID { return .arriving(fraction: fraction, isLate: isLate) }
        return refused.contains(trackID) ? .refused : .absent
    }

    func isGone(_ trackID: Int64) -> Bool {
        return GuestTrack.isGuest(trackID) && (gone.contains(trackID) || tracks[trackID] == nil)
    }

    /// The file of a guest, nil while it is not here.
    func fileURL(of trackID: Int64) -> URL? {
        guard ready.contains(trackID), let track: Track = tracks[trackID], GuestFiles.exists(track.name, in: root)
        else { return nil }
        // The demo's files are empty: the test tone plays instead.
        if DiscoverDemo.mode != nil { return try? ToneMaker.toneURL() }
        return GuestFiles.url(track.name, in: root)
    }

    /// It is on the disc now: its file leaves last.
    func noteUsed(_ trackID: Int64) {
        guard let name: String = tracks[trackID]?.name else { return }
        let root: URL = self.root
        Task.detached(priority: .utility) { GuestFiles.touch(name, in: root) }
    }

    // MARK: - What is downloaded

    /// The track the user waits for, nil when there is none. A new one is tried even if it was refused before.
    func want(_ trackID: Int64?) {
        guard trackID != demand.wanted else {
            update()
            return
        }
        demand.wanted = trackID
        if let trackID: Int64 = trackID { openAgain(trackID) }
        update()
    }

    /// The next guest of the queue.
    func expect(_ trackID: Int64?) {
        guard trackID != demand.upcoming else { return }
        demand.upcoming = trackID
        update()
    }

    /// The page of a record is open: its first track is brought ahead.
    func preload(_ trackID: Int64) {
        guard trackID != demand.preload else { return }
        demand.preload = trackID
        openAgain(trackID)
        update()
    }

    /// The page was closed. Another page may have asked for its own track already.
    func endPreload(_ trackID: Int64) {
        guard demand.preload == trackID else { return }
        demand.preload = nil
        update()
    }

    /// The next track of a record being added to the library, nil when there is none.
    func keep(_ trackID: Int64?) {
        guard trackID != demand.keep else {
            update()
            return
        }
        demand.keep = trackID
        if let trackID: Int64 = trackID { openAgain(trackID) }
        update()
    }

    /// Copies the file of a guest out of the temporary folder. A copy cut short never has the final name.
    func copy(_ trackID: Int64, to destination: URL) async -> GuestCopy {
        guard let name: String = tracks[trackID]?.name else { return .noFile }
        return await GuestFiles.copy(name, in: root, to: destination)
    }

    /// "Riprova".
    func retry(_ trackID: Int64) {
        openAgain(trackID)
        update()
    }

    private func openAgain(_ trackID: Int64) {
        refused.remove(trackID)
        // The system may have emptied the folder.
        if ready.contains(trackID), let name: String = tracks[trackID]?.name, !GuestFiles.exists(name, in: root) {
            ready.remove(trackID)
        }
    }

    private func update() {
        guard isAllowed() else {
            stop()
            if let wanted: Int64 = demand.wanted, !ready.contains(wanted), refused.insert(wanted).inserted {
                onRefused?()
            }
            return
        }
        let target: Int64? = demand.next(running: running) { (id: Int64) -> Bool in
            !ready.contains(id) && !gone.contains(id) && !refused.contains(id) && tracks[id] != nil
        }
        guard target != running else { return }
        stop()
        guard let target: Int64 = target, let track: Track = tracks[target] else { return }
        guard let url: URL = track.url else {
            gone.insert(target)
            onGone?(target)
            onSettled?(target)
            return
        }
        running = target
        let current: Int = ticket
        let destination: URL = GuestFiles.url(track.name, in: root)
        holdBackground()
        task = Task { [weak self] in
            await self?.bring(target, from: url, to: destination, ticket: current)
        }
    }

    /// `keepsAwake`: the player is about to use what has come, see `releaseBackgroundSoon`.
    private func stop(keepsAwake: Bool = false) {
        ticket &+= 1
        task?.cancel()
        task = nil
        running = nil
        fraction = nil
        isLate = false
        hasBytes = false
        if !keepsAwake { releaseBackground() }
    }

    private func bring(_ id: Int64, from url: URL, to destination: URL, ticket current: Int) async {
        let began: ContinuousClock.Instant = ContinuousClock.now
        for attempt: Int in 0..<GuestRules.attempts {
            fraction = nil
            hasBytes = false
            if let restUntil: ContinuousClock.Instant = restUntil, restUntil > ContinuousClock.now {
                isLate = true
                try? await Task.sleep(until: restUntil, clock: .continuous)
                guard current == ticket else { return }
            }
            let watch: Task<Void, Never> = watchForLateness(current)
            let result: GuestFetchResult = await fetcher.fetch(
                url, to: destination, limit: DiscoverRules.maximumTrackBytes
            ) { [weak self] (received: Int64, expected: Int64?) in
                Task { @MainActor [weak self] in self?.received(received, of: expected, ticket: current) }
            }
            watch.cancel()
            guard current == ticket else { return }
            switch result {
            case .done:
                let seconds: Double = GuestShelf.seconds(since: began)
                DiagLog.log("discover: track in \(Int(seconds.rounded())) s, tries \(attempt + 1)")
                stop(keepsAwake: true)
                ready.insert(id)
                onArrived?(id)
                onSettled?(id)
                update()
                releaseBackgroundSoon()
                await trim()
                return
            case .gone:
                DiagLog.log("discover: track gone")
                stop(keepsAwake: true)
                gone.insert(id)
                onGone?(id)
                onSettled?(id)
                update()
                releaseBackgroundSoon()
                return
            case .later(let after):
                if let after: Double = after { restUntil = ContinuousClock.now + .seconds(after) }
                // Nobody waits for the first track of an open page: one try is enough.
                let isAwaited: Bool = demand.wanted == id || demand.upcoming == id || demand.keep == id
                guard isAwaited, attempt + 1 < GuestRules.attempts else { break }
                isLate = true
                guard await waitToRetry(attempt), current == ticket else { return }
                continue
            }
            break
        }
        DiagLog.log("discover: track later")
        stop()
        refused.insert(id)
        onRefused?()
        onSettled?(id)
        update()
    }

    private func received(_ bytes: Int64, of expected: Int64?, ticket current: Int) {
        guard current == ticket, bytes > 0 else { return }
        hasBytes = true
        if isLate { isLate = false }
        guard let expected: Int64 = expected else { return }
        // A percent at a time: every change draws the ring again. The steps may arrive out of order.
        let share: Double = min(max(Double(bytes) / Double(expected), 0), 1)
        if share >= (fraction ?? -1) + 0.01 { fraction = share }
    }

    private func watchForLateness(_ current: Int) -> Task<Void, Never> {
        let wait: Double = lateSeconds
        return Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled, current == self.ticket, !self.hasBytes else { return }
            self.isLate = true
        }
    }

    private static func seconds(since began: ContinuousClock.Instant) -> Double {
        let elapsed: Duration = ContinuousClock.now - began
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    /// Between two tracks there is no sound to keep the app awake behind a locked screen: a little time is asked for.
    private func holdBackground() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "sonance-discover") { [weak self] in
            MainActor.assumeIsolated { self?.releaseBackground() }
        }
    }

    /// With the screen locked the player must still open the file and start the sound, or ask for the next one: until then
    /// nothing else keeps the app awake.
    private func releaseBackgroundSoon() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled, self.running == nil else { return }
            self.releaseBackground()
        }
    }

    private func releaseBackground() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - The temporary folder

    private func keptNames() -> Set<String> {
        var kept: Set<String> = []
        for id: Int64 in demand.all.union(inUse?() ?? []) {
            guard let track: Track = tracks[id] else { continue }
            kept.insert(track.name)
            kept.insert(GuestFiles.coverName(recordID: track.recordID, isLarge: false))
            kept.insert(GuestFiles.coverName(recordID: track.recordID, isLarge: true))
        }
        return kept
    }

    private func trim() async {
        forget(await GuestFiles.trim(kept: keptNames(), limit: limit, in: root))
    }

    /// Impostazioni → Spazio, "Svuota": everything but what is on the disc.
    func empty() async {
        let removed: [String] = await GuestFiles.trim(kept: keptNames(), limit: 0, in: root)
        forget(removed)
        DiagLog.log("discover: folder emptied files=\(removed.count)")
    }

    /// The library refused this file: it goes, unless it is on the disc or on its way there. Returns whether the next who
    /// asks for the track gets a new download.
    func discard(_ trackID: Int64) -> Bool {
        guard let name: String = tracks[trackID]?.name, ready.contains(trackID) else { return true }
        guard !keptNames().contains(name) else { return false }
        try? FileManager.default.removeItem(at: GuestFiles.url(name, in: root))
        forget([name])
        return true
    }

    func bytes() async -> Int64 {
        return await GuestFiles.bytes(in: root)
    }

    private func forget(_ names: [String]) {
        guard !names.isEmpty else { return }
        let removed: Set<String> = Set(names)
        for (id, track) in tracks where removed.contains(track.name) { ready.remove(id) }
        for (recordID, look) in looks where removed.contains(look.coverFile) { looks[recordID] = nil }
    }

    // MARK: - The disc

    /// The picture for the label and the colours of the vinyl, from the thumbnail; then the large picture, when the record
    /// has one. The colours stay those of the thumbnail: the disc changes once.
    func prepareLook(of record: DiscoverRecord) {
        let recordID: String = record.summary.id
        guard looks[recordID] == nil, looking.insert(recordID).inserted else { return }
        Task { [weak self] in
            await self?.fetchLook(of: record)
            self?.looking.remove(recordID)
        }
    }

    private func fetchLook(of record: DiscoverRecord) async {
        let recordID: String = record.summary.id
        guard let small: UIImage = await DiscoverPictures.image(
            id: recordID, coverFile: nil, pixels: DiscoverPictures.thumbnailPixels) else { return }
        let palette: PressingPalette? = await Task.detached(priority: .utility) { () -> PressingPalette? in
            DiscoverPictures.palette(of: small)
        }.value
        await take(small, isLarge: false, palette: palette, record: record)
        guard let file: String = record.coverFileName,
            let large: UIImage = await DiscoverPictures.image(
                id: recordID, coverFile: file, pixels: DiscoverPictures.coverPixels) else { return }
        await take(large, isLarge: true, palette: palette, record: record)
    }

    private func take(_ image: UIImage, isLarge: Bool, palette: PressingPalette?, record: DiscoverRecord) async {
        let name: String = GuestFiles.coverName(recordID: record.summary.id, isLarge: isLarge)
        let root: URL = self.root
        let isWritten: Bool = await Task.detached(priority: .utility) { () -> Bool in
            guard let picture: CGImage = image.cgImage else { return false }
            return GuestFiles.write(picture, name: name, in: root)
        }.value
        guard isWritten else { return }
        looks[record.summary.id] = Look(coverFile: name, palette: palette)
        onRows?(rows(of: record))
    }
}
