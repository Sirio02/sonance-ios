import Foundation
import Observation
import SonanceAudio
import SonanceCore
import SonanceData

/// The page "Taglia" (slice 10.6b, ADR 0064): the cut being chosen, the shape of the file, the trial of a few seconds, the
/// saving. The rules of a cut are `TrackTrim`'s, places and pieces of the strips `TrimStrip`'s.
@MainActor
@Observable
final class TrimModel {
    /// Which strip the finger holds.
    enum Grip: Equatable {
        case whole
        case close
    }

    enum Problem {
        /// A backup is reading the library, or a restore waits for the next launch.
        case busy
        case failed
    }

    let row: TrackRow
    /// Length of the file; nil until it is read when the library does not know it.
    private(set) var fileMs: Int?
    private(set) var wave: TrimWave = .flat
    /// The cut that takes the silence away; nil when there is none, or not known yet.
    private(set) var silence: TrackTrim?
    /// The cut in the library, nil until it is read.
    private(set) var stored: TrackTrim?
    /// The cut on the page.
    private(set) var trim: TrackTrim
    private(set) var side: TrimSide = .start
    private(set) var grip: Grip?
    /// The side that is sounding, or about to.
    private(set) var trial: TrimSide?
    private(set) var isFileMissing: Bool = false
    /// Not in the library any more, or the library is closed.
    private(set) var isGone: Bool = false
    private(set) var isSaving: Bool = false
    var problem: Problem?

    @ObservationIgnored private let environment: TrimEnvironment
    @ObservationIgnored private let sound: any TrimSound
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var isOpen: Bool = false
    /// The music was asked to be quiet, and it was playing.
    @ObservationIgnored private var hasQuietedMusic: Bool = false
    @ObservationIgnored private var musicWasPlaying: Bool = false
    @ObservationIgnored private var sleepTimerRan: Bool = false

    init(row: TrackRow, environment: TrimEnvironment) {
        self.row = row
        self.environment = environment
        fileMs = row.fileMs
        trim = row.trim
        sound = environment.makeSound()
    }

    // MARK: Opening and closing

    /// Reads the stored cut, then the shape of the file. Meanwhile, and if the file cannot be read, the page works.
    /// Cancelled with the task that calls it.
    func open() async {
        guard !isOpen else { return }
        isOpen = true
        sound.onEnd = { [weak self] (ending: TrimSoundEnd) in self?.trialEnded(ending) }
        guard let found: TrackTrim = await environment.stored(row) else {
            isGone = true
            return
        }
        // The list may be older than the library.
        if trim == row.trim { trim = found }
        stored = found
        guard let file: URL = environment.file(row) else {
            isFileMissing = true
            return
        }
        url = file
        guard let reading: TrimReading = try? await environment.measure(file), !Task.isCancelled else {
            // Without a length there is nothing to cut.
            if fileMs == nil { isGone = true }
            return
        }
        let length: Int = fileMs ?? Int((min(max(reading.seconds, 0), 1_000_000) * 1_000).rounded())
        fileMs = length
        wave = TrimWave(rms: reading.rms)
        silence = SilenceFinder.cut(rms: reading.rms, fileMs: length)
    }

    /// However the page closes: the trial stops, the music that it had interrupted goes on.
    func close() {
        stopTrial()
        sound.close()
        guard hasQuietedMusic else { return }
        hasQuietedMusic = false
        // The time of the sleep timer ran out meanwhile: silence is what was asked for.
        let isBedtime: Bool = sleepTimerRan && !environment.sleepTimerRuns()
        if musicWasPlaying && !isBedtime { environment.resumeMusic() }
    }

    // MARK: Reading

    var isTooShort: Bool { fileMs.map { (ms: Int) -> Bool in !TrackTrim.canCut(fileMs: ms) } ?? false }
    var isChanged: Bool { stored.map { (cut: TrackTrim) -> Bool in cut != trim } ?? false }
    var canSave: Bool { isChanged && !isSaving && !isTooShort }
    var canListen: Bool { !isFileMissing && !isSaving && stored != nil }

    /// Offered only on a track that is whole.
    var offeredSilence: TrackTrim? { trim.isWhole ? silence : nil }

    /// Where a side stands, in file time.
    func place(of side: TrimSide) -> Int { TrimStrip.place(of: side, in: trim, fileMs: fileMs ?? 0) }

    /// Seconds into the file, while a trial sounds.
    var trialPlace: Double? { trial == nil ? nil : sound.place }

    // MARK: Cutting

    func choose(_ side: TrimSide) {
        guard side != self.side else { return }
        stopTrial()
        self.side = side
    }

    /// A finger takes a side.
    func grab(_ side: TrimSide, on strip: Grip) {
        choose(side)
        grip = strip
    }

    func letGo() { grip = nil }

    func move(_ side: TrimSide, to ms: Int) {
        guard let fileMs, !isSaving else { return }
        let before: Int = place(of: side)
        choose(side)
        change(to: side == .start
            ? trim.movingStart(to: ms, fileMs: fileMs) : trim.movingEnd(to: ms, fileMs: fileMs))
        if grip == .close, TrimStrip.meetsSecond(from: before, to: place(of: side)) { environment.tick() }
    }

    /// Without a finger: VoiceOver.
    func nudge(_ side: TrimSide, by ms: Int) {
        var target: Int = place(of: side) + ms
        // The file ends between two tenths: the first step goes to the last one that is a cut, or it would round back.
        if side == .end, ms < 0, trim.endMs == nil, let fileMs {
            target = min(target, (fileMs - TrackTrim.stepMs) / TrackTrim.stepMs * TrackTrim.stepMs)
        }
        move(side, to: target)
    }

    func removeSilence() {
        guard !isSaving, let cut: TrackTrim = offeredSilence else { return }
        change(to: cut)
    }

    func restore() {
        guard !isSaving else { return }
        change(to: .whole)
    }

    private func change(to new: TrackTrim) {
        guard new != trim else { return }
        stopTrial()
        trim = new
    }

    // MARK: The trial

    func toggleTrial() {
        if trial == nil { startTrial() } else { stopTrial() }
    }

    private func startTrial() {
        guard canListen, let url, let fileMs else { return }
        if !hasQuietedMusic {
            hasQuietedMusic = true
            musicWasPlaying = environment.quietMusic()
            // After the pause, which turns off a timer that was already fading: that one did not run out.
            sleepTimerRan = environment.sleepTimerRuns()
        }
        let span: Range<Int> = TrimStrip.trial(of: side, in: trim, fileMs: fileMs)
        trial = side
        sound.play(url, from: Double(span.lowerBound) / 1_000, to: Double(span.upperBound) / 1_000)
    }

    private func stopTrial() {
        guard trial != nil else { return }
        trial = nil
        sound.stop()
    }

    private func trialEnded(_ ending: TrimSoundEnd) {
        trial = nil
        // The headphones are gone: the music does not come back aloud.
        if ending == .unplugged { musicWasPlaying = false }
    }

    /// The music plays again by itself (lock screen, headphones): it has the word, and from now on it is not ours to resume.
    func musicStarted() {
        stopTrial()
        hasQuietedMusic = false
        musicWasPlaying = false
    }

    // MARK: Saving

    /// True when the page can close.
    func save() async -> Bool {
        guard canSave, let old: TrackTrim = stored else { return false }
        guard !environment.isBlocked() else {
            problem = .busy
            return false
        }
        stopTrial()
        isSaving = true
        defer { isSaving = false }
        let new: TrackTrim = trim
        do {
            try await environment.store(row.id, new)
        } catch {
            DiagLog.log("trim: save FAILED (\((error as NSError).code))")
            problem = .failed
            return false
        }
        stored = new
        environment.changed(row.id, old, new)
        DiagLog.log("trim: saved")
        return true
    }
}

/// The volume of each stretch of a file, evenly spaced, 1 = full scale.
struct TrimReading: Sendable, Equatable {
    let rms: [Float]
    let seconds: Double
}

/// What the page asks of the rest of the app: the tests and the demo have their own.
@MainActor
struct TrimEnvironment {
    /// The cut in the library; nil when the track is no longer there.
    var stored: @MainActor (TrackRow) async -> TrackTrim?
    /// The audio file, nil when it is gone.
    var file: @MainActor (TrackRow) -> URL?
    var measure: @Sendable (URL) async throws -> TrimReading
    var makeSound: @MainActor () -> any TrimSound
    var isBlocked: @MainActor () -> Bool
    var store: @MainActor (Int64, TrackTrim) async throws -> Void
    /// The library has the new cut: the player and the lists take it.
    var changed: @MainActor (_ trackID: Int64, _ old: TrackTrim, _ new: TrackTrim) -> Void
    /// Whether it was playing.
    var quietMusic: @MainActor () -> Bool
    var resumeMusic: @MainActor () -> Void
    var sleepTimerRuns: @MainActor () -> Bool
    /// A round second passes under the needle.
    var tick: @MainActor () -> Void

    static var current: TrimEnvironment { TrimDemo.environment ?? live }

    static var live: TrimEnvironment {
        TrimEnvironment(
            stored: { (row: TrackRow) async -> TrackTrim? in
                guard let store: LibraryStore = LibraryHost.shared.store,
                    let record: TrackRecord = try? await store.track(id: row.id)
                else { return nil }
                return record.trim
            },
            file: { (row: TrackRow) -> URL? in PlayerModel.fileURL(of: row) },
            measure: { (url: URL) async throws -> TrimReading in
                let reading: GrooveReading = try await GrooveProbe.measure(url: url)
                return TrimReading(rms: reading.rms, seconds: reading.seconds)
            },
            makeSound: { () -> any TrimSound in TrimPlayer() },
            isBlocked: { () -> Bool in BackupCoordinator.shared.isBusy || RestoreGate.isPending },
            store: { (trackID: Int64, trim: TrackTrim) async throws -> Void in
                guard let store: LibraryStore = LibraryHost.shared.store else { throw LibraryDataError.notReady }
                try await store.setTrim(trackID: trackID, trim)
            },
            changed: { (trackID: Int64, old: TrackTrim, new: TrackTrim) -> Void in
                PlayerModel.shared.trackCut(trackID, from: old, to: new)
                LibraryHost.shared.noteChange()
            },
            quietMusic: { () -> Bool in
                LockedGroove.shared.stop()
                return PlayerModel.shared.pauseForTrial()
            },
            resumeMusic: { () -> Void in PlayerModel.shared.play() },
            sleepTimerRuns: { () -> Bool in PlayerModel.shared.sleep.isActive },
            tick: { () -> Void in Haptics.tick() })
    }
}
