import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore
import SonanceData

/// The product player (slice 5.0, ADR 0036): the queue (`PlaybackQueue`, pure, SonanceCore) and the engine
/// (`PlaybackEngine`). The queue may hold the whole library; the engine gets a window of `windowSize` entries
/// (current + the next ones) because `PlaybackEngine.load` opens every file on the main actor. When the platter
/// crosses into the next track by itself (gapless) the engine reports it (`onTrackChange`), the queue follows and
/// the window is extended with `setUpcoming` (no jump). A user move inside the window is `skip(to:)`; outside it, a
/// new `load` (a de-clicked jump).
///
/// Tracks are resolved to rows (`TrackRow`: title, artist, file) from a cache seeded by the list that was tapped,
/// else from the store. A track whose file is missing is left out of the engine window and skipped. The engine is
/// built right after the launch, off the main actor, with the restored entry loaded (`warmUp`, ADR 0042), or at the
/// first play if that comes before (`onEngineCreated` tells `VinylLab`).
///
/// System glue (Now Playing, remote commands, session notifications) is in `PlayerModel+System.swift`; the
/// probes of the Diagnostics (engine counters, playback in the background) in `Diagnostics/PlaybackProbes.swift`.
@MainActor
@Observable
final class PlayerModel {
    static let shared: PlayerModel = PlayerModel()
    /// Entries handed to the engine: the current one and the next two.
    static let windowSize: Int = 3
    /// Seconds before its turn in which the next track is no longer decoded again for its volume (ADR 0067).
    static let gainLead: Double = 20
    /// "Precedente" restarts the track instead when more than this has played (SPEC 7.3).
    static let restartThreshold: Double = 3

    /// The motor is on (or switching on).
    private(set) var isPlaying = false {
        didSet {
            if isPlaying { followListening() }
            if countsListening { listening.setPlaying(isPlaying) }
            guard oldValue, !isPlaying else { return }
            playLatency.cancel()
            if !selfTestAllowsPause { onSelfTestStopped?() }
        }
    }
    private(set) var queue: PlaybackQueue = PlaybackQueue()
    /// The current entry's row; nil with an empty queue, or while it is being read from the store.
    private(set) var nowPlaying: TrackRow?
    /// The guests (ADR 0052): tracks of "Scopri" and their files.
    @ObservationIgnored let guests: GuestShelf
    /// The current entry is a guest whose file is not here yet: the disc shows it, silent. `play`: it starts when the
    /// file arrives; pause and play only change that.
    struct GuestWait: Equatable {
        let entryID: UInt64
        let trackID: Int64
        var play: Bool
    }
    private(set) var guestWait: GuestWait?
    /// "Ascolta" while other music plays: that goes on until the file is here, then this list takes its place.
    struct GuestRequest: Equatable {
        let list: [TrackRow]
        let index: Int
        var trackID: Int64 { return list[index].id }
    }
    private(set) var guestRequest: GuestRequest?
    /// The load that must not start the sound any more: a pause, a call or unplugged headphones came meanwhile.
    @ObservationIgnored private var heldTicket: Int?
    /// Bumped when anything the queue sheet shows may have changed.
    private(set) var queueRevision: Int = 0
    /// Session counters (set by the notification observers in `PlayerModel+System.swift`).
    var interruptions = 0
    var routeChanges = 0

    /// Soak and background playback (spike, still useful for Diagnostics).
    let probes: PlaybackProbes = PlaybackProbes()
    /// Sleep timer (slice 5.3a, ADR 0039).
    let sleep: SleepTimerModel = SleepTimerModel()
    /// Equalizer choice and its persistence (slice 5.3b, ADR 0040): it reaches the engine through `apply`.
    let equalizer: EqualizerModel = EqualizerModel()
    let analog: AnalogModel = AnalogModel()
    /// "Fine del brano": the entry whose end stops the music. Nil = the current one, taken at the next engine window.
    @ObservationIgnored private var sleepEntryID: UInt64?
    /// Listens and skips (slice 7.0, ADR 0048).
    @ObservationIgnored private let listening: ListenRecorder = ListenRecorder()

    /// Lock-screen image of the current track.
    @ObservationIgnored let artwork: NowPlayingArtwork = NowPlayingArtwork()
    /// Refreshes the lock-screen time once the platter is back at speed after a scratch.
    @ObservationIgnored private var handTask: Task<Void, Never>?

    @ObservationIgnored private(set) var engine: PlaybackEngine?
    /// Called once, when the engine is created (the vinyl lab attaches it to the disc).
    @ObservationIgnored var onEngineCreated: ((PlaybackEngine) -> Void)?
    /// Rows by track ID (seeded by the tapped list, else read from the store).
    @ObservationIgnored private var rows: [Int64: TrackRow] = [:]
    /// Rows read before the library last changed (a recognition or a correction can give a track another title, album or
    /// artist): read again once they are in the window, after the sound (`refreshStaleRows`).
    @ObservationIgnored private var staleRows: Set<Int64> = []
    /// Even volume (ADR 0067): the linear gain by track, as far as it was asked for. Empty with the switch off.
    @ObservationIgnored private var gains: [Int64: Float] = [:]
    /// The entry that was on the disc when the switch was moved and whose volume is not known yet.
    @ObservationIgnored private var awaitsGain: UInt64?
    @ObservationIgnored private var gainTask: Task<Void, Never>?
    @ObservationIgnored private var staleTask: Task<Void, Never>?
    /// Queue entry of each engine track (engine track id -> entry id).
    @ObservationIgnored private var engineEntries: [UInt64: UInt64] = [:]
    /// The engine track the player last put the platter in (load, skip, or the engine's own crossing). Kept here
    /// rather than read from the engine, whose state lags until the render thread runs.
    @ObservationIgnored private var engineTrackID: UInt64?
    /// Incremented by every user action that reloads the engine: a slower, older reload then does nothing.
    @ObservationIgnored private var generation: Int = 0
    /// Starved frames by the engine event before them, since launch (Diagnostics).
    @ObservationIgnored private(set) var starvedByEvent: [String: UInt64] = [:]
    /// Incremented by every window extension: only the newest one reaches the engine.
    @ObservationIgnored private var upcomingTicket: Int = 0
    /// The ticket of the window load in flight (nil: none). Meanwhile the old window's crossings and end are
    /// ignored, so they cannot move the queue away from the entry the user chose.
    @ObservationIgnored private var loadingTicket: Int?
    /// Seconds into the current entry before the engine has it (a restored queue).
    @ObservationIgnored private var pendingPosition: Double = 0
    /// Where in the current track the platter was when the track became the current one by itself: 0 for a gapless
    /// change or with repeat one, the middle of the fade after a crossfade. "Precedente" counts its 3 s from here
    /// (ADR 0040 #10).
    @ObservationIgnored private var entryPosition: Double = 0
    /// The IO buffer asked for while the app is in front (ADR 0043).
    static let foregroundIOBuffer: Double = VinylDials.ioBufferSeconds
    /// In the background or with the screen locked: the system's IO buffer.
    @ObservationIgnored private var inBackground = false
    /// Play to sound (SPEC 12, ADR 0043: 150 ms the first time after a launch, then 100), for every play that starts a stopped engine.
    @ObservationIgnored let playLatency: PlayLatencyMeter = PlayLatencyMeter()
    /// The engine being built at launch (`warmUp`): a load that comes meanwhile waits for it.
    @ObservationIgnored private var warmUpTask: Task<Void, Never>?
    /// The user's queue while the self-test plays its own (slice 5.4). Nothing is stored meanwhile: an app killed in
    /// the middle comes back with the queue saved before the test.
    @ObservationIgnored private var selfTestSnapshot: QueueSnapshot?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var observers: [NSObjectProtocol] = []
    @ObservationIgnored var commandsInstalled = false
    /// The disc follows the track (slice 5.1): called with the current track (nil = empty queue) and the next one
    /// (to prepare its texture), only when one of them changed. Set once at launch (`SonanceApp`).
    @ObservationIgnored var onDiscTracks: ((_ current: DiscTrack?, _ next: DiscTrack?) -> Void)? {
        didSet {
            lastDiscTracks = nil
            updateDiscTracks()
        }
    }
    /// The pair last sent to `onDiscTracks` (nil: nothing sent yet).
    @ObservationIgnored private var lastDiscTracks: DiscTrackPair?
    /// Albums whose missing palette was already computed (or tried) this session: never twice.
    @ObservationIgnored private var paletteAttempted: Set<Int64> = []
    /// The rows of guests whose picture arrived.
    @ObservationIgnored private var guestLooks: [Int64: TrackRow] = [:]
    /// The library's row of each guest whose record was added meanwhile.
    @ObservationIgnored private var ownedGuests: [Int64: TrackRow] = [:]
    /// The guest whose file each engine track plays: its queue entry may be a track of the library by now.
    @ObservationIgnored private var engineGuests: [UInt64: Int64] = [:]
    /// Palettes computed at the first play, by album: a row cached later from an older list (read before the palette
    /// existed) takes it too, so the disc does not fall back to classic black.
    @ObservationIgnored private var computedPalettes: [Int64: PressingPalette] = [:]

    private struct DiscTrackPair: Equatable {
        let current: DiscTrack?
        let next: DiscTrack?
    }

    init(guests: GuestShelf = .shared) {
        self.guests = guests
        observeSession()
        guests.onArrived = { [weak self] (id: Int64) in self?.guestArrived(id) }
        guests.onGone = { [weak self] (id: Int64) in self?.guestIsGone(id) }
        guests.onRefused = { [weak self] in self?.guestRefused() }
        guests.onRows = { [weak self] (rows: [TrackRow]) in self?.guestRowsChanged(rows) }
        guests.onOwned = { [weak self] (rows: [Int64: TrackRow]) in self?.guestsOwned(rows) }
        guests.inUse = { [weak self] () -> Set<Int64> in self?.guestsInUse ?? [] }
        sleep.onGain = { [weak self] (gain: Double) in self?.engine?.outputVolume = Float(gain) }
        sleep.onExpire = { [weak self] in self?.sleepExpired() }
        sleep.onTrackEndModeChange = { [weak self] in
            self?.sleepEntryID = nil
            self?.refreshUpcoming()
        }
        artwork.onReady = { [weak self] in self?.updateNowPlaying() }
        equalizer.apply = { [weak self] (gains: [Float], preamp: Float) in
            self?.engine?.setEQ(gains: gains, preamp: preamp)
        }
        analog.apply = { [weak self] (on: Bool) in self?.engine?.isAnalog = on }
        AnalogModel.join(analog, equalizer)
        listening.place = { [weak self] in
            ListenRecorder.Place(
                position: self?.currentTime ?? 0, duration: self?.currentDuration ?? 0,
                loops: self?.queue.loopsCurrent ?? false)
        }
        restoreQueue()
    }

    // MARK: Listening (ADR 0048)

    /// The self-test and the invented library are not listening.
    private var countsListening: Bool { selfTestSnapshot == nil && LibraryDemo.mode == nil }

    /// After every change of the current entry. `ended`: the one before gave way by itself, the user did not leave it.
    private func followListening(ended: Bool = false) {
        guard countsListening else { return }
        if ended { listening.ended() }
        let entry: QueueEntry? = queue.current
        let known: Int? = entry.flatMap { (entry: QueueEntry) -> Int? in rows[entry.trackID]?.durationMs }
        listening.follow(entry, duration: known.map { (ms: Int) -> Double in Double(ms) / 1_000 })
    }

    // MARK: Reading

    var hasQueue: Bool { !queue.isEmpty }

    /// The music plays, or will as soon as the guest's file is here: the play button shows a pause.
    var wantsSound: Bool { isPlaying || (guestWait?.play ?? false) }

    /// The current track when it is one of the library: a guest cannot be liked, listed or edited.
    var libraryTrackID: Int64? {
        nowPlaying.flatMap { (row: TrackRow) -> Int64? in row.isGuest ? nil : row.id }
    }

    /// Seconds into the current track (the engine's, else the restored position).
    var currentTime: Double {
        if let engine, engineHasCurrentEntry { return engine.currentTime }
        return pendingPosition
    }

    /// Duration of the current track (the engine's, else the catalog's).
    var currentDuration: Double {
        if let engine, engineHasCurrentEntry, let track = engine.currentTrack { return track.duration }
        return Double(nowPlaying?.durationMs ?? 0) / 1000
    }

    /// Position of the current entry and the queue length, for "Brano 3 di 40".
    var queuePosition: (index: Int, count: Int)? {
        guard let index: Int = queue.currentIndex else { return nil }
        return (index: index + 1, count: queue.count)
    }

    /// A known row for a queue entry (the queue sheet reads it; nil = not loaded yet).
    func row(for entry: QueueEntry) -> TrackRow? { rows[entry.trackID] }

    /// Reads the rows of these entries from the store if they are not cached (the queue sheet's visible part).
    func loadRows(for entries: [QueueEntry]) async {
        let missing: [Int64] = entries.map { (entry: QueueEntry) -> Int64 in entry.trackID }.filter {
            (id: Int64) -> Bool in rows[id] == nil
        }
        guard !missing.isEmpty else { return }
        let before: Int = rows.count
        await fetchRows(missing)
        // Only when rows arrived: the sheet's task restarts on every bump, and an ID the store no longer has would
        // otherwise be asked for again and again.
        if rows.count != before { queueRevision &+= 1 }
    }

    // MARK: Starting a queue

    /// A tap on a track: the whole list becomes the queue, playing from `index`.
    func play(_ list: [TrackRow], startAt index: Int) {
        guard list.indices.contains(index) else { return }
        sleep.userActed()
        start(list, at: index)
    }

    /// The same without a hand on the player: a record that was asked for before, now here.
    private func start(_ list: [TrackRow], at index: Int) {
        guestRequest = nil
        // A queue with guests is never stored: the one of before is what the next launch finds.
        if list.contains(where: { (row: TrackRow) -> Bool in row.isGuest }) { saveNow() }
        for row: TrackRow in list { remember(row) }
        queue.replace(with: list.map(Self.queueTrack), startAt: index)
        DiagLog.log("queue: list count=\(list.count) start=\(index)")
        queueChanged()
        startCurrent(at: 0, play: true)
    }

    /// "Casuale" of an album or artist page: the list shuffled, from a random track.
    func playShuffled(_ list: [TrackRow]) {
        guard !list.isEmpty else { return }
        sleep.userActed()
        guestRequest = nil
        for row: TrackRow in list { remember(row) }
        let start: Int = Int.random(in: list.indices)
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        queue.replace(with: list.map(Self.queueTrack), startAt: start, shuffle: true, using: &generator)
        DiagLog.log("queue: shuffled list count=\(list.count)")
        queueChanged()
        startCurrent(at: 0, play: true)
    }

    /// "Riproduci in shuffle": the whole library, shuffled. Returns false when there is nothing to play.
    @discardableResult
    func shuffleLibrary() async -> Bool {
        if LibraryDemo.mode != nil {
            let demo: [TrackRow] = LibraryDemo.rows(sort: .title)
            guard !demo.isEmpty else { return false }
            playShuffled(demo)
            return true
        }
        guard let store: LibraryStore = LibraryHost.shared.store,
            let entries: [(id: Int64, artistKey: String?)] = try? await store.shuffleEntries(), !entries.isEmpty
        else { return false }
        let tracks: [QueueTrack] = entries.map { (entry: (id: Int64, artistKey: String?)) -> QueueTrack in
            QueueTrack(trackID: entry.id, artistKey: entry.artistKey)
        }
        sleep.userActed()
        guestRequest = nil
        var generator: SystemRandomNumberGenerator = SystemRandomNumberGenerator()
        // The store's order is already random; the queue's shuffle spreads the artists and keeps "shuffle off".
        queue.replace(with: tracks, startAt: 0, shuffle: true, using: &generator)
        DiagLog.log("queue: library shuffle count=\(tracks.count)")
        queueChanged()
        startCurrent(at: 0, play: true)
        return true
    }

    /// "Riproduci dopo".
    func playNext(_ list: [TrackRow]) {
        guard !list.isEmpty else { return }
        let wasEmpty: Bool = queue.isEmpty
        for row: TrackRow in list { remember(row) }
        queue.playNext(list.map(Self.queueTrack))
        DiagLog.log("queue: play next count=\(list.count)")
        queueChanged()
        if wasEmpty { startCurrent(at: 0, play: false) } else { refreshUpcoming() }
    }

    /// "Aggiungi in coda".
    func addToQueue(_ list: [TrackRow]) {
        guard !list.isEmpty else { return }
        let wasEmpty: Bool = queue.isEmpty
        for row: TrackRow in list { remember(row) }
        queue.append(list.map(Self.queueTrack))
        DiagLog.log("queue: append count=\(list.count)")
        queueChanged()
        if wasEmpty { startCurrent(at: 0, play: false) } else { refreshUpcoming() }
    }

    // MARK: Transport

    func toggle() { wantsSound ? pause() : play() }

    func play() {
        sleep.userActed()
        resume()
    }

    /// Starts the sound: the user's play, or the player going on by itself after a window load.
    private func resume() {
        guard hasQueue else { return }
        LockedGroove.shared.stop()
        // Waiting for a guest: "Play" asks for its file again.
        if let awaited: Int64 = awaitedGuestID { guests.retry(awaited) }
        measurePlay()
        guard let engine, engineHasCurrentEntry else {
            startCurrent(at: pendingPosition, play: true)
            return
        }
        do {
            let started: Double = CACurrentMediaTime()
            try engine.play()  // the engine sets the session to .playback and activates it
            logSlow("avvio", since: started)
            isPlaying = true
            if sleep.isActive { engine.outputVolume = Float(sleep.gain) }
        } catch {
            playFailed(error)
        }
        installRemoteCommands()
        DiagLog.log("player: play \(isPlaying ? "ok" : "FAILED") rate=\(Int(engine.sampleRate))"
            + (engine.isActivatingSession ? " · toglie il suono a un'altra app" : ""))
        stateChanged()
    }

    /// Also later than `resume`: over another app the engine activates the session off the main actor.
    private func playFailed(_ error: any Error) {
        playLatency.cancel()
        isPlaying = false
        DiagLog.log("engine: play FAILED (\((error as NSError).code))")
    }

    /// Pause through the motor: the platter brakes (pitch falls), then the engine stops.
    func pause() {
        playLatency.cancel()  // also when the sound has not started yet
        holdGuests()
        sleep.userActed(keepGain: true)  // the brake stays as quiet as the fade; the engine then restores the volume
        engine?.pause()
        selfTestAllowsPause = selfTestOwnsPause
        isPlaying = false
        selfTestAllowsPause = false
        DiagLog.log("player: pause")
        stateChanged()
        saveSoon()
    }

    /// The next entry; `false` when there is none (nothing changes).
    @discardableResult
    func next() -> Bool {
        sleep.userActed()
        guard queue.next() else { return false }
        moveToCurrent()
        return true
    }

    /// More than 3 s played since the track became the current one (or no previous entry): back to the start of the
    /// track; else the previous entry.
    /// `true` only when the entry changed (not for a restart).
    @discardableResult
    func previous() -> Bool {
        sleep.userActed()
        if currentTime - entryPosition > Self.restartThreshold || !queue.previous() {
            seek(to: 0)
            return false
        }
        moveToCurrent()
        return true
    }

    func seek(to seconds: Double) {
        sleep.userActed()
        guard let engine, engineHasCurrentEntry else {
            pendingPosition = max(0, min(seconds, currentDuration))
            stateChanged()
            return
        }
        listening.placeChanged()
        engine.seek(toSeconds: seconds)
        entryPosition = 0
        listening.jumped()
        stateChanged()
        saveSoon()
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    /// A tap on a queue row.
    func jump(toEntry entryID: UInt64) {
        guard queue.jump(toEntry: entryID) else { return }
        sleep.userActed()
        guestRequest = nil
        moveToCurrent()
    }

    /// The hand left the disc: the scratch moved the playhead, so the lock screen's time is wrong until it is sent
    /// again. Sent when the platter is back at the motor's speed (3 s at most: a long flick).
    func handLifted() {
        handTask?.cancel()
        handTask = Task { [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                guard let state = self.engine?.platterState.platter else { return }
                if abs(state.rate - state.motorRate) < 0.02 { break }
            }
            guard let self, !Task.isCancelled else { return }
            self.updateNowPlaying()
            self.listening.placeChanged()
            self.saveSoon()
        }
    }

    /// The sleep timer's time is over, the fade is at silence: stop without the motor brake. Also when nothing plays:
    /// a call may have silenced the deck, and it must not start again when the call ends.
    private func sleepExpired() {
        holdGuests()
        engine?.pauseAtOnce()
        guard isPlaying else { return }
        isPlaying = false
        DiagLog.log("player: stopped by the sleep timer")
        stateChanged()
        saveSoon()
    }

    // MARK: Modes and editing

    func cycleRepeat() {
        queue.repeatMode = queue.repeatMode.next
        // A track that loops starts again from 0, and the engine does not report it.
        if queue.loopsCurrent { entryPosition = 0 }
        listening.placeChanged()
        DiagLog.log("queue: repeat \(queue.repeatMode.rawValue)")
        queueChanged()
        refreshUpcoming()
    }

    /// Shuffle on (also: reshuffle) or off.
    func setShuffle(_ on: Bool) {
        if !on && !queue.isShuffled { return }
        queue.setShuffle(on)
        DiagLog.log("queue: shuffle \(on ? "on" : "off")")
        queueChanged()
        refreshUpcoming()
    }

    /// Reorders the upcoming entries (`onMove` offsets relative to `upNext`).
    func moveUpcoming(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard let current: Int = queue.currentIndex else { return }
        queue.move(fromOffsets: offsets.map { (i: Int) -> Int in i + current + 1 }, toOffset: destination + current + 1)
        queueChanged()
        refreshUpcoming()
    }

    func remove(entryIDs: Set<UInt64>) {
        let currentChanged: Bool = queue.remove(entryIDs: entryIDs)
        queueChanged()
        if queue.isEmpty {
            stopEngine()
        } else if currentChanged {
            moveToCurrent()
        } else {
            refreshUpcoming()
        }
    }

    /// These tracks left the library (ADR 0056): the next one plays if the current one is among them, as for a track taken
    /// out of the queue. The engine keeps an open file until then, so its deletion cuts nothing short.
    func tracksDeleted(_ trackIDs: Set<Int64>) {
        // First: a guest of the queue must not turn into one of them.
        ownedGuests = ownedGuests.filter { (pair: (key: Int64, value: TrackRow)) -> Bool in !trackIDs.contains(pair.value.id) }
        let entries: Set<UInt64> = Set(
            queue.entries.filter { (entry: QueueEntry) -> Bool in trackIDs.contains(entry.trackID) }
                .map { (entry: QueueEntry) -> UInt64 in entry.entryID })
        if !entries.isEmpty { remove(entryIDs: entries) }
        for trackID: Int64 in trackIDs { rows[trackID] = nil }
        staleRows.subtract(trackIDs)
    }

    // MARK: Engine window

    /// A hand on the paused disc may wake the engine (ADR 0044): the engine holds the queue's current entry and no load
    /// is in flight. With an empty queue the engine may still hold a removed track: it must not sound.
    var acceptsHand: Bool { hasQueue && engineHasCurrentEntry && loadingTicket == nil }

    /// Whether the engine holds the queue's current entry as its current track.
    private var engineHasCurrentEntry: Bool {
        guard engine != nil, let trackID: UInt64 = engineTrackID, let current: QueueEntry = queue.current else {
            return false
        }
        return engineEntries[trackID] == current.entryID
    }

    /// The queue's current entry changed by a user action: inside the engine window = `skip(to:)`, else a reload.
    private func moveToCurrent() {
        LockedGroove.shared.stop()
        queueChanged()
        guard let engine, let current: QueueEntry = queue.current,
            // One the engine holds as it was before a cut, or with another volume, is loaded again.
            let index: Int = engine.tracks.firstIndex(where: { (track: PlaybackEngine.Track) -> Bool in
                engineEntries[track.id] == current.entryID && isAsCut(track) && track.gain == gain(of: current)
            })
        else {
            startCurrent(at: 0, play: wantsSound)
            return
        }
        // Back from a guest that was awaited to a track the engine still holds, paused.
        let resumes: Bool = guestWait?.play ?? false
        guestWait = nil
        generation &+= 1
        sleepEntryID = nil
        loadingTicket = nil  // a skip inside the window supersedes a reload in flight
        engine.skip(to: index)
        engineTrackID = engine.tracks[index].id
        pendingPosition = 0
        entryPosition = 0
        updateNowPlayingRow()
        if resumes { resume() } else { stateChanged() }
        updateGuestDemand()
        refreshUpcoming()
    }

    /// Loads the window from the queue's current entry (skipping entries whose file is gone), at `position`.
    private func startCurrent(at position: Double, play: Bool) {
        generation &+= 1
        let ticket: Int = generation
        sleepEntryID = nil
        loadingTicket = ticket
        pendingPosition = max(position, 0)
        entryPosition = 0
        if guestWait?.entryID == queue.current?.entryID { guestWait?.play = play }
        if play {
            LockedGroove.shared.stop()
            measurePlay()
        }
        updateNowPlayingRow()
        // The position belongs to this entry only (a restored place): any other entry starts at 0.
        let positionEntry: UInt64? = queue.current?.entryID
        Task { [weak self] in
            await self?.loadWindow(ticket: ticket, positionEntry: positionEntry, play: play)
        }
    }

    private func loadWindow(ticket: Int, positionEntry: UInt64?, play: Bool) async {
        defer { if loadingTicket == ticket { loadingTicket = nil } }
        // The engine of the launch is almost ready: waiting for it is quicker than building a second one beside it.
        if engine == nil, let warmUpTask {
            await warmUpTask.value
            guard ticket == generation else { return }
        }
        var skipped: Int = 0
        while let current: QueueEntry = queue.current {
            let window: [QueueEntry] = queue.window(count: Self.windowSize)
            let windowIDs: [Int64] = window.map { (entry: QueueEntry) -> Int64 in entry.trackID }
            let readable: Bool = await fetchRows(windowIDs)
            await fetchGains(windowIDs)
            guard ticket == generation else { return }  // a newer action took over
            // The queue moved during the read (the launch prune removed this entry): judge the new current one.
            if queue.current?.entryID != current.entryID { continue }
            if fileURL(for: current) != nil { break }
            if isAwaited(current) {
                if skipped > 0 { queueChanged() }
                awaitGuest(current, play: (guestWants(current) ?? play) && heldTicket != ticket)
                return
            }
            if !readable && rows[current.trackID] == nil {
                // The library could not be read (not open yet, or a read error): unknown is not "gone". The queue
                // stays where it is.
                DiagLog.log("queue: library not readable, nothing skipped")
                playLatency.cancel()
                engine?.pause()
                engineTrackID = nil
                guestWait = nil
                isPlaying = false
                stateChanged()
                return
            }
            // The current file is gone: skip it (at most once around the queue).
            skipped += 1
            guard skipped < queue.count, queue.next() else {
                DiagLog.log("queue: no playable file (skipped \(skipped))")
                guestWait = nil
                updateGuestDemand()
                pause()
                return
            }
        }
        if skipped > 0 {
            DiagLog.log("queue: skipped \(skipped) missing file(s)")
            queueChanged()
        }
        // A pause pressed since the file of an awaited guest arrived counts.
        let wants: Bool = queue.current.flatMap { (entry: QueueEntry) -> Bool? in guestWants(entry) } ?? play
        let starts: Bool = wants && heldTicket != ticket
        guestWait = nil
        updateGuestDemand()
        // `pendingPosition`: the user may have moved within the entry while the rows were read.
        let start: Double = queue.current?.entryID == positionEntry ? pendingPosition : 0
        // The current file alone: opening a file blocks the main actor and delays the sound. The next ones follow
        // once this one has its data (`extendWhenReady`).
        guard let current: QueueEntry = queue.current else { return }
        guard let url: URL = fileURL(for: current) else {
            if isAwaited(current) { awaitGuest(current, play: starts) }
            return
        }
        guard let engine = createdEngine() else { return }
        let loops: Bool = queue.loopsCurrent && !sleep.stopsAtTrackEnd
        do {
            let began: Double = CACurrentMediaTime()
            try engine.load([source(url, of: current)], startIndex: 0, startSeconds: start, repeatAll: loops, playing: false)
            logSlow("apertura del file", since: began)
        } catch {
            DiagLog.log("engine: load FAILED (\((error as NSError).code))")
            // The temporary folder was emptied in this very moment: the guest is downloaded again.
            if isAwaited(current) {
                awaitGuest(current, play: starts)
                return
            }
            // Nothing changed in the engine: the old window must not keep sounding behind a "paused" player.
            playLatency.cancel()
            engine.pause()
            engineTrackID = nil
            isPlaying = false
            stateChanged()
            return
        }
        mapEngineTracks(engine.tracks, to: [current])
        engineTrackID = engine.tracks.first?.id
        pendingPosition = 0
        if GuestTrack.isGuest(current.trackID) { guests.noteUsed(current.trackID) }
        updateNowPlayingRow()
        DiagLog.log("player: loaded play=\(starts)")
        if starts { resume() } else { stateChanged() }
        extendWhenReady(ticket: ticket)
    }

    /// The next entries of the window, once the engine has the data of the current one (and its start is behind).
    private func extendWhenReady(ticket: Int) {
        Task { [weak self] in
            var rounds: Int = 0
            while let self, ticket == self.generation, self.engine?.isWaitingForWindow ?? false, rounds < 250 {
                rounds += 1
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard let self, ticket == self.generation else { return }
            self.refreshUpcoming()
        }
    }

    /// The engine crossed into another track by itself: the queue follows and the window grows.
    private func engineChangedTrack(_ track: PlaybackEngine.Track) {
        // While a guest is awaited the engine still holds the track of before: where its platter goes is no news.
        guard loadingTicket == nil, guestWait == nil, let entryID: UInt64 = engineEntries[track.id] else { return }
        if queue.current?.entryID != entryID {
            if !queue.jump(toEntry: entryID) {
                DiagLog.log("queue: engine track not in the queue")
                return
            }
        }
        engineTrackID = track.id
        if let id: Int64 = queue.current?.trackID, GuestTrack.isGuest(id) { guests.noteUsed(id) }
        followListening(ended: true)
        if !isAsCut(track) {
            // Cut while the platter was already on its way into it: too late to replace it there.
            queueChanged()
            startCurrent(at: 0, play: wantsSound)
            return
        }
        // At most half of the longest fade (12 s): a scratch back enters the previous track at its end, not its start.
        entryPosition = min(engine?.currentTime ?? 0, 6)
        DiagLog.log("player: next track (automatic) at \(Int((entryPosition * 1_000).rounded())) ms")
        queueChanged()
        updateNowPlayingRow()
        stateChanged()
        refreshUpcoming()
    }

    /// The engine has nothing more the player knows of: past the end of its last track, or in a track it no longer
    /// lists (a window extension that lost a race). The window may end before the queue does (missing files, a
    /// failed extension): the queue goes on from its current entry. At the real end (repeat off): back to the first
    /// entry, paused.
    private func engineReachedQueueEnd() {
        guard loadingTicket == nil, guestWait == nil else { return }
        if countsListening { listening.ended() }
        if sleep.stopsAtTrackEnd {
            holdGuests()
            // The track ended whole: paused at the start of the next entry (repeat one: of the same one).
            sleep.trackEnded()
            isPlaying = false
            engine?.pauseAtOnce()  // see below
            if !queue.advanceAtTrackEnd() { queue.jump(to: 0) }
            queueChanged()
            startCurrent(at: 0, play: false)
            return
        }
        if queue.advanceAtTrackEnd() {
            DiagLog.log("player: engine window ended, queue continues")
            queueChanged()
            // A pause in the last moments (the platter coasting past the end) stays a pause.
            startCurrent(at: 0, play: isPlaying)
            return
        }
        DiagLog.log("player: queue end")
        let wasPlaying: Bool = isPlaying
        isPlaying = false
        engine?.pauseAtOnce()  // a brake (up to 3 s) would let the start of the entry loaded next be heard
        queue.jump(to: 0)
        queueChanged()
        startCurrent(at: 0, play: false)
        // The record goes on turning in its run-out groove (I-04); not for somebody who is falling asleep.
        if wasPlaying, !isSelfTesting, !sleep.isActive { LockedGroove.shared.queueFinished() }
    }

    /// The entries the engine should hold: the current one and the next ones. With the sleep timer at "Fine del brano"
    /// nothing after the entry it was set for; that entry stays in the window while a scratch takes the platter back
    /// into the previous track. An entry no longer ahead (a queue edit) is replaced by the current one.
    private func engineWindow() -> [QueueEntry] {
        let window: [QueueEntry] = queue.window(count: Self.windowSize)
        guard sleep.stopsAtTrackEnd else { return window }
        if let last: Int = window.firstIndex(where: { (entry: QueueEntry) -> Bool in entry.entryID == sleepEntryID }) {
            return Array(window[...last])
        }
        sleepEntryID = queue.current?.entryID
        return Array(window.prefix(1))
    }

    /// Replaces the engine's tracks after the current one with the queue's next entries (no jump).
    private func refreshUpcoming() {
        guard engine != nil, engineHasCurrentEntry, let currentTrackID: UInt64 = engineTrackID else { return }
        upcomingTicket &+= 1
        let ticket: Int = upcomingTicket
        let stops: Bool = sleep.stopsAtTrackEnd
        let upcoming: [QueueEntry] = Array(engineWindow().dropFirst())
        let loops: Bool = queue.loopsCurrent && !stops
        // The next one that will play: a guest the site no longer has is skipped.
        let following: Int64? = upcoming.map { (entry: QueueEntry) -> Int64 in entry.trackID }
            .first { (id: Int64) -> Bool in !(GuestTrack.isGuest(id) && guests.isGone(id)) }
        guests.expect(following.flatMap { (id: Int64) -> Int64? in GuestTrack.isGuest(id) ? id : nil })
        Task { [weak self] in
            guard let self else { return }
            let upcomingIDs: [Int64] = upcoming.map { (entry: QueueEntry) -> Int64 in entry.trackID }
            let readable: Bool = await self.fetchRows(upcomingIDs)
            await self.fetchGains(upcomingIDs)
            LoudnessCoordinator.shared.measureFirst((self.queue.current.map { [$0.trackID] } ?? []) + upcomingIDs)
            // Superseded by a newer extension, or the platter is no longer in that track (a crossing or a user move
            // since): replacing the tracks after it would drop the one playing.
            guard ticket == self.upcomingTicket, self.engineTrackID == currentTrackID, let engine = self.engine
            else { return }
            // An unknown row (the library could not be read) may still be playable: it is not "gone".
            let unknown: (QueueEntry) -> Bool = { (entry: QueueEntry) -> Bool in !readable && self.rows[entry.trackID] == nil }
            var entries: [QueueEntry] = []
            var sources: [PlaybackEngine.Source] = []
            for entry: QueueEntry in upcoming {
                if unknown(entry) { break }  // unreadable: only the known part before it
                if self.isAwaited(entry) { break }  // a guest on its way: the window grows when it is here
                guard let url: URL = self.fileURL(for: entry) else { continue }
                entries.append(entry)
                sources.append(self.source(url, of: entry))
            }
            // The track before it, which a scratch over the start goes back into, may have been cut since.
            let place: Int? = engine.tracks.firstIndex { (t: PlaybackEngine.Track) -> Bool in t.id == currentTrackID }
            let keepsPrevious: Bool = place.map { (at: Int) -> Bool in
                engine.tracks[..<at].allSatisfy { (t: PlaybackEngine.Track) -> Bool in self.isAsCut(t) }
            } ?? true
            // Already right: the engine's following tracks are the queue's next playable (or not yet readable)
            // entries, at least as many as the window wants. After a scratch back into the previous track they are
            // one more than that: replacing them would drop the decoded track the user is scratching over and race
            // the platter crossing forward again. With the library unreadable this also keeps a window that still
            // matches the queue, instead of cutting it to the known part.
            if !stops, !loops, !engine.repeatAll, keepsPrevious, let at: Int = place {
                let following: [UInt64?] = engine.tracks[(at + 1)...].map { (t: PlaybackEngine.Track) -> UInt64? in
                    self.engineEntries[t.id]
                }
                let span: Int = 1 + max(following.count, Self.windowSize)
                let queueNext: [UInt64?] = self.queue.window(count: span).dropFirst()
                    .prefix { (e: QueueEntry) -> Bool in !self.isAwaited(e) }
                    .filter { (e: QueueEntry) -> Bool in unknown(e) || self.fileURL(for: e) != nil }
                    .map { (e: QueueEntry) -> UInt64? in e.entryID }
                let wantedCount: Int = min(Self.windowSize - 1, queueNext.count)
                if following.count >= wantedCount, Array(queueNext.prefix(following.count)) == following,
                    engine.tracks[(at + 1)...].allSatisfy({ (t: PlaybackEngine.Track) -> Bool in
                        self.isAsCut(t) && self.hasItsGain(t)
                    }) {
                    return
                }
            }
            if entries.count < upcoming.count, upcoming.contains(where: unknown) {
                DiagLog.log("engine: upcoming cut at an unreadable row")
            }
            do {
                let added: [PlaybackEngine.Track] = try engine.setUpcoming(
                    after: currentTrackID, sources: loops ? [] : sources, loopCurrent: loops,
                    keepsPrevious: keepsPrevious)
                self.mapEngineTracks(added, to: loops ? [] : entries)
            } catch {
                // The platter already moved on (its own crossing will extend the window) or a file failed to open.
                DiagLog.log("engine: upcoming FAILED (\((error as NSError).code))")
            }
        }
    }

    // MARK: Guests (slice 8.2, ADR 0052)

    /// "Ascolta" and a tap on a track of a record of "Scopri". With other music playing and the file not here yet, that
    /// music goes on meanwhile (the user's choice, 12-25); the same tap again gives it up.
    func playGuests(_ list: [TrackRow], startAt asked: Int) {
        guard list.indices.contains(asked), let index: Int = firstOnSite(list, from: asked) else { return }
        let id: Int64 = list[index].id
        if guestRequest?.trackID == list[asked].id {
            guestRequest = nil
            updateGuestDemand()
            return
        }
        if isPlaying, !isSelfTesting, !isHere(list[index]) {
            sleep.userActed()
            guestRequest = GuestRequest(list: list, index: index)
            retryGuest(id)
            return
        }
        play(list, startAt: index)
    }

    /// "Riprova": the file of a track that is awaited is asked for again.
    func retryGuest(_ id: Int64) {
        if awaitedGuestID == id { guestWait?.play = true }
        guests.retry(id)
        updateGuestDemand()
    }

    /// The first track from `index` on that the site still has.
    private func firstOnSite(_ list: [TrackRow], from index: Int) -> Int? {
        return list.indices.first { (place: Int) -> Bool in place >= index && !guests.isGone(list[place].id) }
    }

    /// It can play at once: a track of the library (a record that is partly in it), or a guest with its file.
    private func isHere(_ row: TrackRow) -> Bool {
        return !row.isGuest || guests.fileURL(of: row.id) != nil
    }

    /// A guest without its file, unlike a library track, is not gone: it is on its way.
    private func isAwaited(_ entry: QueueEntry) -> Bool {
        GuestTrack.isGuest(entry.trackID) && fileURL(for: entry) == nil && !guests.isGone(entry.trackID)
    }

    /// Whether the sound is wanted for this entry, when it is the one awaited.
    private func guestWants(_ entry: QueueEntry) -> Bool? {
        guard let wait: GuestWait = guestWait, wait.entryID == entry.entryID else { return nil }
        return wait.play
    }

    /// The guest on the disc whose file is not here yet.
    var awaitedGuestID: Int64? {
        guard let wait: GuestWait = guestWait, wait.entryID == queue.current?.entryID else { return nil }
        return wait.trackID
    }

    /// The disc takes the guest and waits, silent.
    private func awaitGuest(_ entry: QueueEntry, play: Bool) {
        playLatency.cancel()
        engine?.pause()
        engineTrackID = nil
        // Its turn has come: refused while it was only the next one, it is asked for again.
        if guestWait?.entryID != entry.entryID { guests.retry(entry.trackID) }
        guestWait = GuestWait(entryID: entry.entryID, trackID: entry.trackID, play: play)
        isPlaying = false
        DiagLog.log("player: waiting for a guest play=\(play)")
        updateGuestDemand()
        updateNowPlayingRow()
        stateChanged()
    }

    /// Pause, a call, the end of the sleep timer or "Pesca un altro disco": nothing starts by itself later.
    func holdGuests() {
        // A guest that has just come may still be loading.
        if let current: QueueEntry = queue.current, GuestTrack.isGuest(current.trackID) { heldTicket = loadingTicket }
        guard guestRequest != nil || guestWait?.play == true else { return }
        guestRequest = nil
        guestWait?.play = false
        updateGuestDemand()
    }

    /// The track the user waits for comes before every other download. A paused one is only brought ahead, so that it
    /// does not hold back the record whose page is open. A refused one neither: it waits for a "Riprova".
    private func updateGuestDemand() {
        let open: (Int64) -> Int64? = { (id: Int64) -> Int64? in self.guests.state(of: id) == .refused ? nil : id }
        var wanted: Int64? = guestRequest.flatMap { (request: GuestRequest) -> Int64? in open(request.trackID) }
        if let wait: GuestWait = guestWait {
            if wait.play {
                wanted = wanted ?? open(wait.trackID)
            } else {
                guests.expect(wait.trackID)
            }
        }
        guests.want(wanted)
    }

    private func guestArrived(_ id: Int64) {
        if let request: GuestRequest = guestRequest, request.trackID == id {
            // The rows of now: the picture may have arrived meanwhile.
            let list: [TrackRow] = request.list.map { (row: TrackRow) -> TrackRow in guestLooks[row.id] ?? row }
            start(list, at: request.index)
        } else if let wait: GuestWait = guestWait, awaitedGuestID == id {
            startCurrent(at: pendingPosition, play: wait.play)
        } else {
            refreshUpcoming()
        }
    }

    /// Every try failed: the disc stays paused on the track, and only a tap asks again.
    private func guestRefused() {
        if let id: Int64 = awaitedGuestID, guests.state(of: id) == .refused, guestWait?.play == true {
            guestWait?.play = false
            stateChanged()
        }
        updateGuestDemand()
    }

    private func guestIsGone(_ id: Int64) {
        if let request: GuestRequest = guestRequest, request.trackID == id {
            // The record goes on from its next track; the page says which ones are gone.
            guard let index: Int = firstOnSite(request.list, from: request.index) else {
                guestRequest = nil
                updateGuestDemand()
                return
            }
            if isHere(request.list[index]) {
                start(request.list, at: index)
            } else {
                guestRequest = GuestRequest(list: request.list, index: index)
                retryGuest(request.list[index].id)
            }
        } else if let wait: GuestWait = guestWait, awaitedGuestID == id {
            startCurrent(at: 0, play: wait.play)  // skips it, as a library track whose file is gone
        } else {
            refreshUpcoming()
        }
    }

    /// The picture of a record arrived: the rows in the queue take it, and the disc with them.
    private func guestRowsChanged(_ changed: [TrackRow]) {
        for row: TrackRow in changed {
            guestLooks[row.id] = row
            if rows[row.id] != nil { rows[row.id] = row }
        }
        let before: TrackRow? = nowPlaying
        updateNowPlayingRow()
        guard nowPlaying != before else { return }
        queueRevision &+= 1
        updateNowPlaying()
    }

    /// The guests whose files must stay: the window of the engine, and what is about to enter it.
    private var guestsInUse: Set<Int64> {
        let next: [Int64] = queue.window(count: Self.windowSize).map { (entry: QueueEntry) -> Int64 in entry.trackID }
        return Set(next.filter(GuestTrack.isGuest)).union(engineGuests.values)
    }

    /// The record that plays was added to the library: its other tracks go on from there, with their listens and likes.
    private func guestsOwned(_ owned: [Int64: TrackRow]) {
        ownedGuests.merge(owned) { (_: TrackRow, new: TrackRow) -> TrackRow in new }
        guard useOwnedTracks() else { return }
        DiagLog.log("queue: guests now of the library")
        queueChanged()
        refreshUpcoming()
    }

    /// The guest on the disc is not cut short: its entry changes when it is no longer the current one. The queue is stored
    /// again once no guest is left. A file the engine has opened already stays as it is: the bytes are the same.
    @discardableResult
    private func useOwnedTracks() -> Bool {
        guard !ownedGuests.isEmpty, queue.hasGuests else { return false }
        var found: [Int64: QueueTrack] = [:]
        for entry: QueueEntry in queue.entries where entry.entryID != queue.current?.entryID {
            guard found[entry.trackID] == nil, let row: TrackRow = ownedGuests[entry.trackID],
                Self.fileURL(of: row) != nil else { continue }
            if rows[row.id] == nil {
                remember(row)
                staleRows.insert(row.id)  // of when the record came in: it may have been corrected since
            }
            found[entry.trackID] = Self.queueTrack(row)
        }
        return queue.replaceTracks(found)
    }

    // MARK: Motor (slice 7.4, ADR 0050)

    /// Speed, motor times and slip to the engine: fixed values (`TurntableSettings`), at its creation and after the self-test.
    func applyTurntable() {
        guard let engine else { return }
        engine.controller.setPitch(TurntableSettings.speed)
        engine.controller.setSlip(isSelfTesting ? false : TurntableSettings.slip())
        engine.setMotorTimes(
            start: isSelfTesting ? TurntableSettings.defaultStart : TurntableSettings.start(),
            brake: isSelfTesting ? TurntableSettings.defaultBrake : TurntableSettings.brake())
    }

    private func mapEngineTracks(_ tracks: [PlaybackEngine.Track], to entries: [QueueEntry]) {
        let live: Set<UInt64> = Set((engine?.tracks ?? []).map { (track: PlaybackEngine.Track) -> UInt64 in track.id })
        engineEntries = engineEntries.filter { (pair: (key: UInt64, value: UInt64)) -> Bool in live.contains(pair.key) }
        engineGuests = engineGuests.filter { (pair: (key: UInt64, value: Int64)) -> Bool in live.contains(pair.key) }
        for (track, entry) in zip(tracks, entries) {
            engineEntries[track.id] = entry.entryID
            if GuestTrack.isGuest(entry.trackID) { engineGuests[track.id] = entry.trackID }
        }
    }

    private func stopEngine() {
        LockedGroove.shared.stop()
        generation &+= 1
        playLatency.cancel()
        engine?.pause()
        isPlaying = false
        engineEntries = [:]
        engineTrackID = nil
        loadingTicket = nil
        guestWait = nil
        updateGuestDemand()
        guests.expect(nil)
        pendingPosition = 0
        sleep.cancel()
        updateNowPlayingRow()
        stateChanged()
    }

    /// The engine, created on first use, with nothing loaded by this call.
    private func createdEngine() -> PlaybackEngine? {
        if let engine { return engine }
        let created: PlaybackEngine
        let began: Double = CACurrentMediaTime()
        do {
            created = try PlaybackEngine()
            logSlow("creazione del motore", since: began)
        } catch {
            DiagLog.log("engine: init FAILED (\((error as NSError).code))")
            return nil
        }
        adopt(created)
        return created
    }

    private func adopt(_ created: PlaybackEngine) {
        created.onStateChange = { [weak self] in self?.engineStateChanged() }
        created.onPlayFailed = { [weak self] (error: any Error) in self?.playFailed(error) }
        created.onTrackChange = { [weak self] (track: PlaybackEngine.Track) in self?.engineChangedTrack(track) }
        created.onQueueEnd = { [weak self] in self?.engineReachedQueueEnd() }
        created.onStarved = { [weak self] (event: StarvedEvent) in self?.engineStarved(event) }
        engine = created
        applyIOBuffer()  // before the first start: the first play does not wait for the system's longer buffer
        equalizer.applyNow()
        analog.applyNow()
        applyCrossfade()
        applyTurntable()
        onEngineCreated?(created)
    }

    private func applyIOBuffer() {
        engine?.setPreferredIOBufferDuration(
            IOBufferPolicy.preferredSeconds(foreground: Self.foregroundIOBuffer, inBackground: inBackground))
    }

    // MARK: Warm-up (ADR 0042)

    /// Builds the engine off the main actor and loads the restored entry, paused, so the first play only has to start
    /// it. Once per launch, at the first activation (never for a background launch). A play that comes first waits for it
    /// in `loadWindow`.
    private func warmUp() {
        guard warmUpTask == nil, engine == nil, Self.warmUpAllowed else { return }
        let began: Double = CACurrentMediaTime()
        warmUpTask = Task { [weak self] in
            let made: PlaybackEngine
            do {
                made = try await PlaybackEngine.prepared()
            } catch {
                DiagLog.log("engine: warm-up FAILED (\((error as NSError).code))")
                return
            }
            guard let self, self.engine == nil else { return }
            self.adopt(made)
            DiagLog.log("engine: ready in \(Int(((CACurrentMediaTime() - began) * 1_000).rounded())) ms")
            guard self.hasQueue, self.loadingTicket == nil, !self.isPlaying, !self.isSelfTesting else { return }
            self.startCurrent(at: self.pendingPosition, play: false)
        }
    }

    /// The Simulator's audio server sometimes aborts the app while an engine is created (BACKLOG, run 50536093669):
    /// there only the test that asks for it warms up.
    private static var warmUpAllowed: Bool {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.bool(forKey: "audio.warmUp")
        #else
        return true
        #endif
    }

    // MARK: Play to sound

    /// Starts measuring play to sound if the engine is stopped (a running one answers within a buffer).
    private func measurePlay() {
        guard !(engine?.isEngineRunning ?? false) else { return }
        playLatency.begin { [weak self] in self?.engine }
    }

    /// Main-thread steps of a play that take a frame or more (the ~179 ms stall of the first play, SPEC 12).
    private func logSlow(_ step: String, since start: Double) {
        let milliseconds: Double = (CACurrentMediaTime() - start) * 1_000
        guard milliseconds >= 16 else { return }
        DiagLog.log("player: \(step) \(Int(milliseconds.rounded())) ms sul main")
    }

    // MARK: Self-test (slice 5.4)

    var isSelfTesting: Bool { selfTestSnapshot != nil }

    /// The music stopped during the self-test and the test did not ask for it: a call, Siri, the headphones unplugged,
    /// the sleep timer, a file that fails. What follows would be measured in silence.
    @ObservationIgnored var onSelfTestStopped: (() -> Void)?
    /// The running step pauses by itself, or the user has the controls (guided part): `pause()` is no accident.
    @ObservationIgnored var selfTestOwnsPause = false
    @ObservationIgnored private var selfTestAllowsPause = false

    /// Puts the user's queue aside: from now on the self-test plays.
    func beginSelfTest() {
        guard selfTestSnapshot == nil else { return }
        LockedGroove.shared.stop()
        saveNow()
        listening.interrupt()
        listening.setPlaying(false)
        guestRequest = nil
        guestWait = nil
        updateGuestDemand()
        selfTestSnapshot = queue.snapshot(position: currentTime)
        engine?.pauseAtOnce()
        isPlaying = false
        applyTurntable()
        engine?.isAnalog = false  // the measures want the plain path
        LoudnessCoordinator.shared.hold(true)
        LockedGroove.shared.disc?.suspendPatina(true)  // the measures want the same disc every time
    }

    /// The user's queue, position and sound settings again, paused.
    func endSelfTest() {
        guard let snapshot: QueueSnapshot = selfTestSnapshot else { return }
        onSelfTestStopped = nil
        selfTestOwnsPause = false
        engine?.pauseAtOnce()
        isPlaying = false
        equalizer.applyNow()
        analog.applyNow()
        applyCrossfade()
        if let restored: PlaybackQueue = PlaybackQueue(snapshot: snapshot), !restored.isEmpty {
            queue = restored
            startCurrent(at: snapshot.position, play: false)
        } else {
            queue = PlaybackQueue()
            stopEngine()
        }
        selfTestSnapshot = nil
        applyTurntable()
        LoudnessCoordinator.shared.hold(false)
        LockedGroove.shared.disc?.suspendPatina(false)
        queueChanged()
        stateChanged()
    }

    /// The self-test's own queue: in order, repeating, whatever the user's shuffle and repeat are.
    func playForSelfTest(_ list: [TrackRow]) {
        guard isSelfTesting else { return }
        queue.repeatMode = .all
        play(list, startAt: 0)
    }

    /// Hands the stored crossfade length (Ascolti → Suono) to the engine: at its creation and at every change.
    func applyCrossfade() {
        engine?.setCrossfade(seconds: SoundSection.storedCrossfade())
    }

    /// Starved frames (the platter outside the decoded audio) with the engine event before them, for Diagnostics:
    /// the rule on the device is 0 (slice 5.0b). Counts and kinds only.
    private func engineStarved(_ event: StarvedEvent) {
        starvedByEvent[event.lastEvent.rawValue, default: 0] &+= event.frames
        DiagLog.log("engine: starved +\(event.frames) after \(event.lastEvent.rawValue)"
            + " \(Int(event.millisecondsSinceEvent.rounded())) ms · released unready \(event.releasedUnready)")
    }

    /// A call, Siri or another app took the audio session: the deck is paused.
    func interruptionBegan() {
        holdGuests()
        isPlaying = false
        stateChanged()
    }

    /// The engine changed state by itself (interruption, route change, configuration change).
    func engineStateChanged() {
        if awaitedGuestID != nil, let engine, engine.isPlaying {
            engine.pauseAtOnce()  // the end of a call resumes the track of before: the disc shows another one
        }
        isPlaying = awaitedGuestID == nil && (engine?.isPlaying ?? false)
        // It may have started by itself (a call ended), which puts the volume back to 1 in the middle of a fade.
        if isPlaying, sleep.isActive { engine?.outputVolume = Float(sleep.gain) }
        stateChanged()
    }

    // MARK: Rows and files

    nonisolated static func queueTrack(_ row: TrackRow) -> QueueTrack {
        QueueTrack(trackID: row.id, artistKey: row.artistKey)
    }

    private func updateNowPlayingRow() {
        let row: TrackRow? = queue.current.flatMap { (entry: QueueEntry) -> TrackRow? in rows[entry.trackID] }
        if row != nowPlaying { nowPlaying = row }
        followListening()  // also the duration of a row that has just been read
        updateDiscTracks()
        refreshStaleRows()
    }

    // MARK: Cuts (ADR 0064)

    /// The page "Taglia" is about to play a few seconds of its own: the music stops at once, without the motor's brake.
    /// Returns whether it was playing (the page then calls `play()` when it closes). Also when it was not: the run-out groove
    /// or the last of a brake may still be heard.
    func pauseForTrial() -> Bool {
        let wanted: Bool = wantsSound
        if wanted { pause() }
        LockedGroove.shared.stop()
        engine?.pauseAtOnce()
        return wanted
    }

    /// The user cut a track (already stored). The current one is loaded again and goes on from the same moment of the music, or
    /// from its start when that moment was cut away: the same queue entry, so no new listen begins. One before or after it
    /// leaves the engine without touching the sound.
    func trackCut(_ trackID: Int64, from old: TrackTrim, to new: TrackTrim) {
        guard old != new else { return }
        if let row: TrackRow = rows[trackID] { rows[trackID] = row.with(trim: new) }
        // A record of Discover added while it plays: its row waits here until the queue moves on.
        for (guest, row) in ownedGuests where row.id == trackID { ownedGuests[guest] = row.with(trim: new) }
        queueRevision &+= 1
        guard queue.current?.trackID == trackID else {
            updateDiscTracks()
            refreshUpcoming()
            return
        }
        let moment: Int = Int((currentTime * 1_000).rounded()) + old.offsetMs
        let place: Int = new.trackMs(atFileMs: moment, fileMs: rows[trackID]?.fileMs ?? Int.max) ?? 0
        listening.placeChanged()
        if engineHasCurrentEntry || loadingTicket != nil {
            // The engine's track is the old cut: from here on the place is `pendingPosition`, and a play that comes before the
            // load has run waits for it instead of starting the old one.
            engineTrackID = nil
            startCurrent(at: Double(place) / 1_000, play: wantsSound)
        } else {
            pendingPosition = Double(place) / 1_000
            updateNowPlayingRow()
        }
        listening.jumped()
        stateChanged()
        saveSoon()
    }

    /// Whether the engine still plays a track as the user cut it.
    private func isAsCut(_ track: PlaybackEngine.Track) -> Bool {
        guard let entryID: UInt64 = engineEntries[track.id],
            let entry: QueueEntry = queue.entries.first(where: { (e: QueueEntry) -> Bool in e.entryID == entryID }),
            let row: TrackRow = rows[entry.trackID]
        else { return true }
        return row.trim == track.trim
    }

    // MARK: Even volume (ADR 0050, 0067)

    /// The linear gains of the tracks the engine was given, by track. Empty with the switch off: 1 for all.
    private func fetchGains(_ trackIDs: [Int64]) async {
        guard LoudnessCoordinator.isOn(), !isSelfTesting, LibraryDemo.mode == nil else {
            gains = [:]
            return
        }
        let known: [Int64: Float] = await LoudnessCoordinator.shared.gains(for: trackIDs)
        guard LoudnessCoordinator.isOn(), !isSelfTesting else { return }
        gains.merge(known) { (_: Float, new: Float) -> Float in new }
    }

    private func gain(of entry: QueueEntry) -> Float { gains[entry.trackID] ?? 1 }

    private func hasItsGain(_ track: PlaybackEngine.Track) -> Bool {
        guard let entryID: UInt64 = engineEntries[track.id],
            let entry: QueueEntry = queue.entries.first(where: { (e: QueueEntry) -> Bool in e.entryID == entryID })
        else { return true }
        return track.gain == gain(of: entry)
    }

    /// The switch of Ascolti → Suono: the track on the disc goes on from the same moment with its new volume, at once when that
    /// is known, else as soon as it has been measured.
    func applyEvenVolume() {
        awaitsGain = nil
        if LoudnessCoordinator.isOn() {
            awaitsGain = queue.current?.entryID
            LoudnessCoordinator.shared.measureFirst(
                queue.window(count: Self.windowSize).map { (entry: QueueEntry) -> Int64 in entry.trackID })
        } else {
            LoudnessCoordinator.shared.kick()
        }
        takeGains()
    }

    /// A track has just been measured. The one on the disc changes only when the switch has just been moved: later its volume
    /// would jump in the middle of the music. One that comes next is decoded again, unless its turn is too close.
    func trackMeasured(_ trackID: Int64) {
        guard let current: QueueEntry = queue.current else { return }
        if current.trackID == trackID {
            if awaitsGain == current.entryID { takeGains() }
        } else if let length: Double = engine?.currentTrack?.duration,
            length - currentTime > SoundSection.storedCrossfade() + Self.gainLead,
            queue.window(count: Self.windowSize).contains(where: { (e: QueueEntry) -> Bool in e.trackID == trackID }) {
            refreshUpcoming()
        }
    }

    private func takeGains() {
        guard !isSelfTesting, engine != nil, let asked: QueueEntry = queue.current else { return }
        gainTask?.cancel()
        gainTask = Task { [weak self] in
            // Not under a hand: loading the track again would take the record out of it. Five minutes at most.
            for _ in 0..<1_500 {
                guard let mode: PlatterModel.Mode = self?.engine?.platterState.platter.mode, mode != .coupled else { break }
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            await self.fetchGains([asked.trackID])
            guard !Task.isCancelled, !self.isSelfTesting, self.queue.current?.entryID == asked.entryID, self.engineHasCurrentEntry,
                self.loadingTicket == nil, let track: PlaybackEngine.Track = self.engine?.currentTrack
            else { return }
            if track.gain == self.gain(of: asked) {
                self.refreshUpcoming()
                return
            }
            self.awaitsGain = nil
            let place: Double = self.currentTime
            self.listening.placeChanged()
            self.engineTrackID = nil  // as after a cut: a play that comes before the load has run waits for it
            self.startCurrent(at: place, play: self.wantsSound)
            self.listening.jumped()
            self.stateChanged()
        }
    }

    /// The library content may have changed: the rows on show are read again, the others when their turn comes.
    func libraryChanged() {
        staleRows.formUnion(rows.keys.filter { (id: Int64) -> Bool in !GuestTrack.isGuest(id) })
        refreshStaleRows()
    }

    /// Never in the way of a play: the old row stays in use until the new one is there. A failed read is tried again at the
    /// next change of track or library.
    private func refreshStaleRows() {
        guard staleTask == nil, !staleRows.isEmpty, LibraryDemo.mode == nil,
            let store: LibraryStore = LibraryHost.shared.store
        else { return }
        let window: [Int64] = queue.window(count: Self.windowSize).map { (entry: QueueEntry) -> Int64 in entry.trackID }
        let ids: [Int64] = Array(Set(window).intersection(staleRows))
        guard !ids.isEmpty else { return }
        staleRows.subtract(ids)  // now: a change during the read marks them again
        staleTask = Task { [weak self] in
            let records: [TrackRecord]? = try? await store.tracks(ids: ids)
            guard let self else { return }
            self.staleTask = nil
            guard let records else {
                self.staleRows.formUnion(ids)
                return
            }
            let before: TrackRow? = self.nowPlaying
            for record: TrackRecord in records { self.remember(TrackRow(record)) }
            self.updateNowPlayingRow()
            self.queueRevision &+= 1
            if self.nowPlaying != before { self.updateNowPlaying() }
        }
    }

    // MARK: Disc

    /// Tells the disc the current and the next track when either changed. A current entry whose row is not read yet
    /// changes nothing (the disc keeps what it shows until the row arrives); an empty queue gives the brand disc.
    private func updateDiscTracks() {
        guard let onDiscTracks else { return }
        let pair: DiscTrackPair
        if queue.isEmpty {
            pair = DiscTrackPair(current: nil, next: nil)
        } else {
            guard let entry: QueueEntry = queue.current, let row: TrackRow = rows[entry.trackID] else { return }
            let following: QueueEntry? = queue.window(count: 2).dropFirst().first
            let nextRow: TrackRow? = following.flatMap { (next: QueueEntry) -> TrackRow? in rows[next.trackID] }
            pair = DiscTrackPair(current: DiscTrack(row), next: nextRow.map { (next: TrackRow) -> DiscTrack in DiscTrack(next) })
            computeMissingPalette(for: row)
            if let nextRow { computeMissingPalette(for: nextRow) }
        }
        guard pair != lastDiscTracks else { return }
        lastDiscTracks = pair
        onDiscTracks(pair.current, pair.next)
    }

    /// Caches a row; a row without palette, or with one of an earlier build, takes the one computed for its album this
    /// session.
    private func remember(_ row: TrackRow) {
        if PressingPalette.needsComputing(row.palette), let albumID: Int64 = row.albumID,
            let palette: PressingPalette = computedPalettes[albumID] {
            rows[row.id] = row.with(palette: palette)
        } else {
            rows[row.id] = row
        }
    }

    /// An album with a cover but no stored palette (a cover stored before palettes were computed, or a failed
    /// computation), or with the one of a build that pressed records by other rules (`PressingPalette.isOutdated`): the
    /// palette is computed now off the main actor, stored, and the cached rows of the album take it, so the disc changes
    /// colour once at most and it is never computed again.
    private func computeMissingPalette(for row: TrackRow) {
        guard PressingPalette.needsComputing(row.palette), let file: String = row.coverFile,
            let albumID: Int64 = row.albumID, LibraryDemo.mode == nil, selfTestSnapshot == nil,
            !paletteAttempted.contains(albumID)
        else { return }
        paletteAttempted.insert(albumID)
        Task { [weak self] in
            let palette: PressingPalette? = await Task.detached(priority: .utility) { () -> PressingPalette? in
                CoverImage.palette(file: file)
            }.value
            guard let self, let palette else {
                DiagLog.log("disc: album palette not computed (cover unreadable)")
                return
            }
            if let store: LibraryStore = LibraryHost.shared.store {
                do {
                    try await store.setPalette(albumID: albumID, palette)
                } catch {
                    DiagLog.log("disc: album palette not stored (\((error as NSError).code))")
                }
            }
            self.computedPalettes[albumID] = palette
            for (_, cached) in self.rows where cached.albumID == albumID && PressingPalette.needsComputing(cached.palette) {
                self.remember(cached)
            }
            DiagLog.log("disc: album palette computed at first play")
            self.updateNowPlayingRow()
        }
    }

    /// Reads the rows of `ids` that are not cached. Returns false when the store could not be asked (still not open
    /// after waiting for it, or the read failed): an unknown row then means "not read", not "deleted".
    @discardableResult
    private func fetchRows(_ ids: [Int64]) async -> Bool {
        let missing: [Int64] = Array(Set(ids.filter { (id: Int64) -> Bool in rows[id] == nil }))
        guard !missing.isEmpty, LibraryDemo.mode == nil else { return true }
        guard let store: LibraryStore = await openedStore(),
            let records: [TrackRecord] = try? await store.tracks(ids: missing)
        else { return false }
        for record: TrackRecord in records { remember(TrackRow(record)) }
        updateNowPlayingRow()
        return true
    }

    /// The library store, waiting up to 10 s for it at launch (it opens off the main actor).
    private func openedStore() async -> LibraryStore? {
        var waited: Int = 0
        while LibraryHost.shared.store == nil && waited < 40 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        return LibraryHost.shared.store
    }

    /// The audio file of an entry, nil when the row is unknown or its file is gone. Demo rows (no file) play the
    /// synthetic test tone, so UI tests and screenshots have a working queue.
    private func fileURL(for entry: QueueEntry) -> URL? {
        if GuestTrack.isGuest(entry.trackID) { return guests.fileURL(of: entry.trackID) }
        return rows[entry.trackID].flatMap(Self.fileURL(of:))
    }

    /// What the engine plays of an entry: its file, with the user's cut and the even volume.
    private func source(_ url: URL, of entry: QueueEntry) -> PlaybackEngine.Source {
        PlaybackEngine.Source(url: url, trim: rows[entry.trackID]?.trim ?? .whole, gain: gain(of: entry))
    }

    /// The audio file of a row, nil when it is gone.
    static func fileURL(of row: TrackRow) -> URL? {
        if row.isGuest { return shared.guests.fileURL(of: row.id) }
        if row.contentHash.isEmpty {
            return LibraryDemo.mode != nil ? try? ToneMaker.toneURL() : nil
        }
        guard let layout: LibraryLayout = LibraryLayout.current else { return nil }
        let url: URL = layout.audioURL(contentHash: row.contentHash, fileExtension: row.fileExtension)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    // MARK: State fan-out and persistence

    private func queueChanged() {
        useOwnedTracks()
        queueRevision &+= 1
        updateNowPlayingRow()
        saveSoon()
    }

    func stateChanged() {
        updateNowPlaying()
        probes.playbackChanged(playing: isPlaying, engine: engine)
    }

    /// Saves the queue within a second (coalesced).
    private func saveSoon() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    /// Writes the queue and the position now (also when the app goes to the background).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        // With a guest in it the queue is not stored: the file keeps the last one of the library alone.
        guard LibraryDemo.mode == nil, selfTestSnapshot == nil, !queue.hasGuests else { return }
        QueueStorage.save(queue.snapshot(position: currentTime))
    }

    /// The queue of the last session, paused at its position. Tracks the library no longer has are dropped when
    /// the store answers.
    private func restoreQueue() {
        guard LibraryDemo.mode == nil, let snapshot: QueueSnapshot = QueueStorage.load(),
            let restored: PlaybackQueue = PlaybackQueue(snapshot: snapshot), !restored.isEmpty
        else { return }
        queue = restored
        pendingPosition = snapshot.position
        DiagLog.log("queue: restored count=\(restored.count)")
        Task { [weak self] in await self?.pruneRestoredQueue() }
    }

    private func pruneRestoredQueue() async {
        // Only the restored entries are judged: a queue the user starts meanwhile has new entry IDs.
        let restored: [QueueEntry] = queue.entries
        let restoredIDs: Set<UInt64> = Set(restored.map { (entry: QueueEntry) -> UInt64 in entry.entryID })
        guard let store: LibraryStore = await openedStore() else { return }
        let ids: [Int64] = Array(Set(restored.map { (entry: QueueEntry) -> Int64 in entry.trackID }))
        guard let records: [TrackRecord] = try? await store.tracks(ids: ids) else { return }
        for record: TrackRecord in records where rows[record.id] == nil { remember(TrackRow(record)) }
        let known: Set<Int64> = Set(records.map { (record: TrackRecord) -> Int64 in record.id })
        let gone: Set<UInt64> = Set(queue.entries.filter { (entry: QueueEntry) -> Bool in
            restoredIDs.contains(entry.entryID) && !known.contains(entry.trackID)
        }.map { (entry: QueueEntry) -> UInt64 in entry.entryID })
        if !gone.isEmpty {
            DiagLog.log("queue: \(gone.count) restored entries no longer in the library")
            if queue.remove(entryIDs: gone) {
                pendingPosition = 0
                if engineTrackID != nil { moveToCurrent() }
            }
            if queue.isEmpty { stopEngine() }
        }
        queueChanged()
        stateChanged()
    }

    /// Equalizer, limiter and crossfade for the Diagnostics report.
    var soundSummary: String {
        let setting: String = "equalizzatore \(equalizer.summary)"
            + (analog.isEnabled ? " · analogico" : "")
            + " · dissolvenza \(Int(SoundSection.storedCrossfade())) s"
            + " · avvio \(TurntableSettings.start()) s, freno \(TurntableSettings.brake()) s"
            + (TurntableSettings.slip() ? " · slip" : "")
        guard let stats: RenderStatistics = engine?.statistics else { return setting }
        let reduction: String = String(format: "%.1f", stats.maximumReductionDB)
        return setting + " · limitatore \(stats.limitedFrames) frame, max \(reduction) dB"
            + " · dissolvenze \(stats.fadesCompleted), saltate \(stats.fadesSkipped)"
            + ", interrotte \(stats.fadesAbandoned)"
    }

    /// One line for the Diagnostics report: counts and modes only (no titles).
    var queueSummary: String {
        let position: String = queuePosition.map { "\($0.index)/\($0.count)" } ?? "vuota"
        return "coda \(position) · shuffle \(queue.isShuffled ? "sì" : "no") · ripeti \(queue.repeatMode.rawValue)"
            + " · finestra motore \(engine?.tracks.count ?? 0)"
    }

    /// Starved frames by the event before them, e.g. "affamati per evento: seek 1200 · skip 300" (or "nessuno").
    var starvedSummary: String {
        let parts: [String] = starvedByEvent.sorted { (a, b) -> Bool in a.value > b.value }
            .map { (pair: (key: String, value: UInt64)) -> String in "\(pair.key) \(pair.value)" }
        let released: Int = engine?.releasedUnready ?? 0
        return "affamati per evento: \(parts.isEmpty ? "nessuno" : parts.joined(separator: " · "))"
            + " · salti senza finestra \(released)"
    }

    func scenePhaseChanged(toBackground: Bool) {
        DiagLog.log("scene: \(toBackground ? "background" : "foreground") playing=\(isPlaying)")
        probes.noteBackgroundPlayback(inBackground: toBackground)
        if inBackground != toBackground {
            inBackground = toBackground
            applyIOBuffer()
        }
        if toBackground {
            engine?.handStopped()  // nobody touches the disc behind another app
            saveNow()
        } else {
            warmUp()
        }
    }
}
