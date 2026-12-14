// PlaybackEngine: the scratchable deck on AVAudioEngine (ADR 0016; origin: spike S0.2).
// The kernel is always in the path; decoding, gapless queue and track changes are ours
// (docs/design/platter-dsp.md, sections 8 and 11).

import AVFoundation
import SonanceCore
import SonanceDSP

/// The EQ presets (SPEC 8 lists more; they plug in here).
public enum EQPreset: String, Sendable, CaseIterable {
    case flat
    case bassBoost

    /// Gains in dB for the ISO octave bands 31.5 Hz ... 16 kHz.
    public var gains: [Float] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: return [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0]
        }
    }

    /// Preamp (global gain) in dB: headroom for the boost.
    public var preamp: Float {
        switch self {
        case .flat: return 0
        case .bassBoost: return -6
        }
    }
}

@MainActor
public final class PlaybackEngine {
    public struct Configuration: Sendable {
        /// Sample rate of the source node. `nil`: follow the first track of each queue loaded while
        /// the engine is stopped (the mixer then converts to the hardware rate with Apple's
        /// converter, and the kernel copies bit-exactly). Required in manual rendering mode.
        public var outputSampleRate: Double?
        /// Offline manual rendering (tests): the engine renders only through `renderOffline`.
        public var manualRendering: Bool
        /// Largest render block in manual rendering mode.
        public var maximumFrameCount: Int
        /// Decode on the caller's thread before every offline render block (deterministic tests)
        /// instead of on a background queue.
        public var synchronousFeeding: Bool
        /// PCM window around the playhead, seconds (SPEC 7.3: +-30-60 s).
        public var windowSeconds: Double
        public var behindSeconds: Double
        public var refillAheadSeconds: Double
        public var refillBehindSeconds: Double
        public var keepPreviousSeconds: Double
        /// Preallocated PCM slots and their size in frames (60 s at 48 kHz by default: 23 MB each).
        public var slotCount: Int
        public var slotCapacityFrames: Int
        /// Configure and activate the shared `AVAudioSession` (.playback) on iOS.
        public var managesAudioSession: Bool

        public init(
            outputSampleRate: Double? = nil,
            manualRendering: Bool = false,
            maximumFrameCount: Int = 4_096,
            synchronousFeeding: Bool = false,
            windowSeconds: Double = 60,
            behindSeconds: Double = 20,
            refillAheadSeconds: Double = 15,
            refillBehindSeconds: Double = 5,
            keepPreviousSeconds: Double = 10,
            slotCount: Int = 3,
            slotCapacityFrames: Int = 2_880_000,
            managesAudioSession: Bool = true
        ) {
            self.outputSampleRate = outputSampleRate
            self.manualRendering = manualRendering
            self.maximumFrameCount = maximumFrameCount
            self.synchronousFeeding = synchronousFeeding
            self.windowSeconds = windowSeconds
            self.behindSeconds = behindSeconds
            self.refillAheadSeconds = refillAheadSeconds
            self.refillBehindSeconds = refillBehindSeconds
            self.keepPreviousSeconds = keepPreviousSeconds
            self.slotCount = slotCount
            self.slotCapacityFrames = slotCapacityFrames
            self.managesAudioSession = managesAudioSession
        }
    }

    /// One queue entry. No title or file name is kept (public repo, Diagnostics).
    public struct Track: Sendable, Equatable {
        public let id: UInt64
        public let url: URL
        public let sampleRate: Double
        public let frameCount: Int
        public let channelCount: Int
        public var duration: Double { Double(frameCount) / sampleRate }
    }

    public enum EngineError: Error {
        case emptyQueue
        case notInManualRenderingMode
        case renderFailed(Int)
        /// `setUpcoming`: the track is not in `tracks`, or the platter (or the target of a pending `skip(to:)`)
        /// is already in a track the call would replace. Nothing changed; follow the platter or use `load`.
        case staleTrack
    }

    /// The Audio <-> UI contract of SPEC 8. Main thread only.
    public let controller: ScratchController
    public let configuration: Configuration
    public private(set) var tracks: [Track] = []
    public private(set) var repeatAll = false
    /// The motor is (being) switched on.
    public private(set) var isPlaying = false
    public private(set) var eqPreset: EQPreset = .flat
    public private(set) var configurationChanges = 0
    public private(set) var interruptions = 0
    public private(set) var routeChanges = 0
    public private(set) var lastError: String?
    /// Called on the main actor after the engine changed state by itself (interruption, route
    /// change, configuration change).
    public var onStateChange: (@MainActor () -> Void)?
    /// Called on the main actor once each time the platter enters another track of `tracks` by itself: a gapless
    /// crossing, a repeat-all wrap, a scratch back over a track's start into the one before it. Never for the
    /// target of `load`, `skip(to:)` or `seek(toSeconds:)`, nor for a repeat-one restart (same track id). Background
    /// feeding: within about 20 ms (longer while the decoder is busy with a window); synchronous feeding: after the
    /// render block in which it happened. The handler may call any method of the engine.
    public var onTrackChange: (@MainActor (Track) -> Void)?
    /// Called on the main actor once when the engine has nothing more the app knows of: the platter is past the
    /// end of the last track with no repeat (the silence after the queue), or in a track that is no longer in
    /// `tracks` (it crossed into a track `setUpcoming` had just replaced). The app continues from its queue.
    /// Armed again by `load`, `setUpcoming`, `skip(to:)` and `seek(toSeconds:)`.
    public var onQueueEnd: (@MainActor () -> Void)?

    private let graph: AudioGraph
    private let feeder: PCMFeeder
    private var nextTrackID: UInt64 = 1
    private var motorStart: Double = PlatterConfig().startTime
    private var motorBrake: Double = PlatterConfig().brakeTime
    private var pauseTask: Task<Void, Never>?
    private var resumeAfterInterruption = false
    private var starvedBaseline: UInt64 = 0
    /// A load while stopped asked for the motor already settled and the gate open at once; the
    /// next engine start must not turn that into a fade-in.
    private var settledLoadPending = false
    private var offlineBuffer: AVAudioPCMBuffer?
    /// The track the app knows the platter is in: the target of the last `load` / `skip(to:)`, or the last
    /// reported `onTrackChange`.
    private var reportedTimeline: UInt64 = 0
    private var queueEndReported = false
    /// The target of the latest `load`, `skip(to:)` or `seek(toSeconds:)` and the mailbox generation when it was
    /// asked for. Until the render thread has published a state that includes it (`pendingTarget`), the reads
    /// (`currentTrack`, `currentTime`, ...) answer with it and no track event is judged.
    private var appTarget: (id: UInt64, frame: Double, generation: UInt64)?
    /// The latest track length the decoder measured (shorter than `Track.frameCount` when a file ends early).
    private var measuredLength: (id: UInt64, frameCount: Int)?
    /// Background feeding: the re-check that waits for a pending app target (`recheckWhenTargetSettles`).
    private var recheckTask: Task<Void, Never>?
    /// IO buffer duration Sonance asks the session for; `nil` = system default.
    private var preferredIOBuffer: Double?
    #if os(iOS)
    /// The session's own preference before Sonance's first request (restored by `nil`).
    private var originalPreferredIOBuffer: Double?
    #endif
    // `nonisolated(unsafe)`: appended only on the main actor when observation is installed and read in `deinit`,
    // which is nonisolated and runs after the last reference is gone, so nothing can race with it.
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    public init(configuration: Configuration = Configuration()) throws {
        self.configuration = configuration
        let pool = PCMSlotPool(
            slotCount: configuration.slotCount, capacity: configuration.slotCapacityFrames, guardFrames: 16)
        let rate = configuration.outputSampleRate ?? 48_000
        graph = AudioGraph(sampleRate: rate, pool: pool)
        controller = ScratchController(ring: graph.ring)
        var settings = PCMFeeder.Settings()
        settings.windowSeconds = configuration.windowSeconds
        settings.behindSeconds = configuration.behindSeconds
        settings.refillAheadSeconds = configuration.refillAheadSeconds
        settings.refillBehindSeconds = configuration.refillBehindSeconds
        settings.keepPreviousSeconds = configuration.keepPreviousSeconds
        feeder = PCMFeeder(
            exchange: graph.exchange, mailbox: graph.mailbox, settings: settings,
            mode: configuration.synchronousFeeding ? .synchronous : .background)
        if configuration.manualRendering {
            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)
            else { throw EngineError.notInManualRenderingMode }
            try graph.engine.enableManualRenderingMode(
                .offline, format: format, maximumFrameCount: AVAudioFrameCount(configuration.maximumFrameCount))
        }
        feeder.start()
        observeFeeder()
        observeEngine()
        #if os(iOS)
        if configuration.managesAudioSession { observeSession() }
        #endif
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Queue

    /// Loads a queue and starts at `startSeconds` (rounded down to a whole frame, clamped to the track) of track
    /// `startIndex`. While the engine is stopped the first track is loaded at once (no fade) and `playing` starts
    /// the motor already settled; while it runs, the change is a de-clicked jump. The reads (`currentTrack`,
    /// `currentTime`, ...) answer with the new target at once, also while the engine is stopped.
    public func load(
        _ urls: [URL], startIndex: Int = 0, startSeconds: Double = 0, repeatAll: Bool = false, playing: Bool = false
    ) throws {
        var newTracks: [Track] = []
        for url in urls {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            newTracks.append(Track(
                id: nextTrackID, url: url, sampleRate: format.sampleRate, frameCount: Int(file.length),
                channelCount: Int(format.channelCount)))
            nextTrackID += 1
        }
        guard !newTracks.isEmpty else { throw EngineError.emptyQueue }
        let first = newTracks[min(max(startIndex, 0), newTracks.count - 1)]
        let seconds: Double = startSeconds.isFinite ? min(max(startSeconds, 0), first.duration) : 0
        let startFrame: Double = (seconds * first.sampleRate).rounded(.down)
        tracks = newTracks
        self.repeatAll = repeatAll

        let running = graph.engine.isRunning
        if !running {
            if configuration.outputSampleRate == nil && first.sampleRate != graph.sampleRate {
                // A fresh render state at the track's rate: bit-exact kernel, Apple's converter after the mixer.
                graph.build(sampleRate: first.sampleRate)
                starvedBaseline = 0
            }
            graph.exchange.forceAcknowledge()
        }
        feeder.setQueue(
            newTracks.map {
                PCMFeeder.Entry(
                    id: $0.id, url: $0.url, sampleRate: $0.sampleRate, frameCount: $0.frameCount,
                    channels: $0.channelCount)
            },
            repeatAll: repeatAll, focusID: first.id, frame: startFrame)
        noteAppTarget(first, frame: startFrame, changesTrack: true)
        if running {
            controller.jump(toFrame: startFrame, timeline: first.id, sourceSampleRate: first.sampleRate)
            if playing && !isPlaying { try play() }
            if !playing && isPlaying { pause() }
        } else {
            controller.load(frame: startFrame, timeline: first.id, sourceSampleRate: first.sampleRate, motorOn: playing)
            graph.controls.setGate(open: playing, snap: .toTarget)
            settledLoadPending = playing
            isPlaying = playing
        }
        feeder.serviceIfSynchronous()
    }

    /// Replaces the tracks after `trackID` without touching the platter: `trackID` keeps its id, its position, its
    /// PCM window and its open reader (no jump, no gate change, nothing audible), and so does the track before it
    /// (scratching back over the start). Every other track is replaced by new tracks for `urls`, in order, with new
    /// ids; a later natural crossing into them is gapless, as inside a loaded queue. The app wraps a repeat-all
    /// queue itself, by passing the first entries again; `repeatAll` becomes `loopCurrent`.
    ///
    /// `loopCurrent` (repeat one): `trackID` alone stays and loops by itself, gaplessly and with the same id (no
    /// `onTrackChange`); `urls` is ignored; scratching back over its start plays its own tail. `false` ends it.
    ///
    /// Call it for the track the engine reported (`onTrackChange`) or the app chose (`load`, `skip(to:)`). A window
    /// that is already right needs no call: after a scratch back into the previous track, what follows it is still
    /// in `tracks`, and replacing it would race the platter crossing forward again.
    ///
    /// Throws `EngineError.staleTrack` (the app is late: follow the platter, or `load`) or a file error; in both
    /// cases nothing changed. Returns the new tracks; `tracks` is the kept ones followed by them. The files are
    /// opened here, on the main actor: pass only the few the window needs.
    @discardableResult
    public func setUpcoming(after trackID: UInt64, urls: [URL], loopCurrent: Bool) throws -> [Track] {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { throw EngineError.staleTrack }
        var kept: [Track] = []
        if !loopCurrent {
            var previous: Int? = index > 0 ? index - 1 : nil
            if previous == nil && repeatAll && tracks.count > 1 { previous = tracks.count - 1 }
            if let previous { kept.append(tracks[previous]) }
        }
        kept.append(tracks[index])
        // Late: the platter (or where a pending skip takes it) is in a track this call would replace.
        let state = graph.mailbox.read()
        let headed: UInt64 = pendingTarget(state)?.id ?? state.platter.timeline
        if !kept.contains(where: { $0.id == headed }) && tracks.contains(where: { $0.id == headed }) {
            throw EngineError.staleTrack
        }

        var added: [Track] = []
        var id = nextTrackID
        if !loopCurrent {
            for url in urls {
                let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
                let format = file.processingFormat
                added.append(Track(
                    id: id, url: url, sampleRate: format.sampleRate, frameCount: Int(file.length),
                    channelCount: Int(format.channelCount)))
                id += 1
            }
        }
        nextTrackID = id
        tracks = kept + added
        repeatAll = loopCurrent
        queueEndReported = false
        prepareFeeding()
        feeder.splice(
            keeping: kept.map { $0.feederEntry }, upcoming: added.map { $0.feederEntry }, repeatAll: loopCurrent)
        feeder.serviceIfSynchronous()
        return added
    }

    /// The track the platter is in, from the latest render quantum; right after `load`, `skip(to:)` or
    /// `seek(toSeconds:)` (also on a stopped engine), the track they asked for.
    public var currentTrack: Track? {
        let id = position().id
        return tracks.first { $0.id == id }
    }

    public var currentIndex: Int? {
        let id = position().id
        return tracks.firstIndex { $0.id == id }
    }

    /// Seconds into the current track (not compensated for the output latency).
    public var currentTime: Double {
        let now = position()
        guard let track = tracks.first(where: { $0.id == now.id }) else { return 0 }
        return min(max(now.frame / track.sampleRate, 0), track.duration)
    }

    /// The platter's track and frame, or the app's target while the render thread has not reached it yet.
    private func position() -> (id: UInt64, frame: Double) {
        let state = graph.mailbox.read()
        if let target = pendingTarget(state) { return target }
        return (state.platter.timeline, state.platter.playhead)
    }

    /// The app's latest target until the render thread has published a state that includes it: two publications
    /// after the request (the callback that may have been running then, and one that drained the command) and no
    /// jump fading. On a stopped engine nothing is published, so it stays until the engine runs.
    private func pendingTarget(_ state: PublishedPlatterState) -> (id: UInt64, frame: Double)? {
        guard let target = appTarget else { return nil }
        if state.generation >= target.generation &+ 2 && !state.platter.pendingJump {
            appTarget = nil
            return nil
        }
        return (target.id, target.frame)
    }

    /// Records a target the app asked for. Call before sending the command to the render thread.
    private func noteAppTarget(_ track: Track, frame: Double, changesTrack: Bool) {
        appTarget = (track.id, frame, graph.mailbox.read().generation)
        if changesTrack { reportedTimeline = track.id }
        queueEndReported = false
    }

    // MARK: Track events

    private func observeFeeder() {
        feeder.setObserver { [weak self] (timeline: UInt64, frameCount: Int) in
            Task { @MainActor in self?.feederObserved(timeline: timeline, frameCount: frameCount) }
        }
    }

    /// Background feeding: the feeder saw the platter enter another timeline or reach (or leave) the end of the
    /// last entry. `frameCount` is that track's length as decoding measured it (0: not in the feeder's queue).
    private func feederObserved(timeline: UInt64, frameCount: Int) {
        if frameCount > 0 { measuredLength = (timeline, frameCount) }
        checkTrackEvents()
    }

    /// Judges what the platter did by itself since the last check (`onTrackChange`, then `onQueueEnd`). While an
    /// app target is pending nothing is judged; in background feeding the check then runs again once the target
    /// is reached (the feeder reports only changes, so an event seen meanwhile would otherwise be lost).
    private func checkTrackEvents() {
        if pendingTarget(graph.mailbox.read()) != nil {
            recheckWhenTargetSettles()
            return
        }
        reportTrackChange()
        // The handler may have changed the queue or jumped: the end is judged on fresh state.
        reportQueueEnd()
    }

    /// Background feeding: polls every 20 ms, only while an app target is pending and the engine runs, then
    /// judges the events once. (A stopped engine publishes nothing; `start()` calls this again.)
    private func recheckWhenTargetSettles() {
        guard !configuration.synchronousFeeding, recheckTask == nil else { return }
        recheckTask = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self, !Task.isCancelled else { return }
                if self.pendingTarget(self.graph.mailbox.read()) == nil {
                    self.recheckTask = nil
                    self.checkTrackEvents()
                    return
                }
                if !self.graph.engine.isRunning {
                    self.recheckTask = nil
                    return
                }
            }
        }
    }

    private func reportTrackChange() {
        let state = graph.mailbox.read()
        guard pendingTarget(state) == nil else { return }
        let timeline = state.platter.timeline
        guard timeline != reportedTimeline, let track = tracks.first(where: { $0.id == timeline }) else { return }
        reportedTimeline = timeline
        onTrackChange?(track)
    }

    /// `onQueueEnd`: past the end of the last track with no repeat, or in a track that is no longer in `tracks`
    /// (the platter crossed into a track that `setUpcoming` replaced before the decoder took the change).
    private func reportQueueEnd() {
        guard !queueEndReported, let last = tracks.last else { return }
        let state = graph.mailbox.read()
        guard pendingTarget(state) == nil else { return }
        let timeline = state.platter.timeline
        let lost = !tracks.contains(where: { $0.id == timeline })
        var length = last.frameCount
        if let measured = measuredLength, measured.id == last.id { length = min(length, measured.frameCount) }
        let ended = !repeatAll && timeline == last.id && state.platter.playhead >= Double(length)
        guard lost || ended else { return }
        queueEndReported = true
        onQueueEnd?()
    }

    public var currentDuration: Double { currentTrack?.duration ?? 0 }

    /// The latest platter state published by the render thread.
    public var platterState: PublishedPlatterState { graph.mailbox.read() }

    /// De-clicked seek inside the current track (after `load` / `skip(to:)`, the track they asked for, even
    /// before the render thread got there). The target names its track, so a seek that races a gapless crossing
    /// still lands in the track it was meant for. A crossing that happened before the seek is still reported.
    public func seek(toSeconds seconds: Double) {
        guard let track = currentTrack else { return }
        let frame = min(max(seconds, 0), track.duration) * track.sampleRate
        prepareFeeding()
        feeder.setFocus(id: track.id, frame: frame)
        noteAppTarget(track, frame: frame, changesTrack: false)
        controller.jump(toFrame: frame, timeline: track.id, sourceSampleRate: track.sampleRate)
        feeder.serviceIfSynchronous()
    }

    /// De-clicked change to another track of the queue.
    public func skip(to index: Int) {
        guard tracks.indices.contains(index) else { return }
        let track = tracks[index]
        prepareFeeding()
        feeder.setFocus(id: track.id, frame: 0)
        noteAppTarget(track, frame: 0, changesTrack: true)
        controller.jump(toFrame: 0, timeline: track.id, sourceSampleRate: track.sampleRate)
        feeder.serviceIfSynchronous()
    }

    private func prepareFeeding() {
        if !graph.engine.isRunning { graph.exchange.forceAcknowledge() }
    }

    // MARK: Transport (through the motor)

    /// Starts the engine if needed, opens the output gate and switches the motor on (start curve).
    public func play() throws {
        pauseTask?.cancel()
        pauseTask = nil
        #if os(iOS)
        if configuration.managesAudioSession && !configuration.manualRendering {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            applyPreferredIOBufferDuration()  // a hint, best set before activation (QA1631)
            try session.setActive(true)
        }
        #endif
        let running = graph.engine.isRunning
        controller.setMotor(on: true)
        // A stopped engine left its gate wherever the last callback was (open, after an
        // interruption or a configuration change): restart from silence and fade in, unless a
        // settled load asked for the gate open at once. The gate is set before the start, so the
        // first callback already sees it.
        let snap: GateSnap = running ? .none : (settledLoadPending ? .toTarget : .fromSilence)
        graph.controls.setGate(open: true, snap: snap)
        if !running { try start() }
        isPlaying = true
    }

    /// Switches the motor off (brake curve, pitch falls), then closes the gate and pauses the engine.
    public func pause() {
        controller.setMotor(on: false)
        isPlaying = false
        pauseTask?.cancel()
        let brake = motorBrake
        pauseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(brake + 0.1))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            // The record has stopped (output = a constant sample): fade that out, then stop.
            self.graph.controls.setGate(open: false, snap: .none)
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, !self.isPlaying else { return }
            if !self.configuration.manualRendering { self.graph.engine.pause() }
        }
    }

    public func setMotorTimes(start: Double, brake: Double) {
        motorStart = min(max(start, 0), 3)
        motorBrake = min(max(brake, 0), 3)
        controller.setMotorTimes(start: motorStart, brake: motorBrake)
    }

    // MARK: Live tuning (spike S0.3a dials)

    /// Hand coupling lead (`PlatterConfig.handLead`, -0.5 smoothest ... 1), flick threshold (rate)
    /// and flick deceleration (rate per second). Applied on the render thread without any rate
    /// discontinuity; non-finite values keep the current setting, the rest is clamped.
    public func setHandTuning(lead: Double, flickThreshold: Double, flickDeceleration: Double) {
        controller.setHandTuning(lead: lead, flickThreshold: flickThreshold, flickDeceleration: flickDeceleration)
    }

    /// Return-to-speed time after a normal release, seconds (clamped to 0.02-1 by the platter).
    public func setReleaseTime(_ seconds: Double) {
        controller.setReleaseTime(seconds)
    }

    /// IO buffer duration to ask the audio session for (for example 0.005), or `nil` for the
    /// system default. Applied at once when Sonance manages the session, and again in `play()`
    /// before activation. A hint: read the result in `routeInfo`. Never throws; a failure is
    /// recorded in `lastError`.
    public func setPreferredIOBufferDuration(_ seconds: Double?) {
        if let seconds {
            preferredIOBuffer = seconds.isFinite && seconds > 0 ? min(max(seconds, 0.001), 0.1) : nil
        } else {
            preferredIOBuffer = nil
        }
        #if os(iOS)
        applyPreferredIOBufferDuration()
        #endif
    }

    /// Output route, IO buffer and hardware latency. In manual rendering mode and on macOS:
    /// the engine's own rate and last buffer, no output latency, route `.unknown`.
    public var routeInfo: AudioRouteInfo {
        #if os(iOS)
        if !configuration.manualRendering {
            let session = AVAudioSession.sharedInstance()
            let output = AudioOutputKind(port: session.currentRoute.outputs.first?.portType)
            return AudioRouteInfo(
                preferredIOBufferDuration: preferredIOBuffer, ioBufferDuration: session.ioBufferDuration,
                outputLatency: session.outputLatency, sampleRate: session.sampleRate, output: output,
                latencyGuaranteed: output.latencyGuaranteed)
        }
        #endif
        let rate = graph.sampleRate
        let frames = Int(graph.controls.lastFrames.load(ordering: .relaxed))
        return AudioRouteInfo(
            preferredIOBufferDuration: preferredIOBuffer,
            ioBufferDuration: Double(frames > 0 ? frames : configuration.maximumFrameCount) / rate,
            outputLatency: 0, sampleRate: rate, output: .unknown, latencyGuaranteed: false)
    }

    #if os(iOS)
    private func applyPreferredIOBufferDuration() {
        guard configuration.managesAudioSession && !configuration.manualRendering else { return }
        let session = AVAudioSession.sharedInstance()
        let target: Double
        if let seconds = preferredIOBuffer {
            if originalPreferredIOBuffer == nil { originalPreferredIOBuffer = session.preferredIOBufferDuration }
            target = seconds
        } else {
            // Back to "system": what the session preferred before Sonance's first request, or
            // 1024 frames at the hardware rate (the iOS default IO buffer) if it had no preference.
            guard let original = originalPreferredIOBuffer else { return }  // never changed
            target = original > 0 ? original : 1_024 / max(session.sampleRate, 8_000)
        }
        do {
            try session.setPreferredIOBufferDuration(target)
        } catch {
            lastError = "ioBuffer \((error as NSError).code)"
        }
    }
    #endif

    /// Starts `AVAudioEngine` (also required before `renderOffline`).
    public func start() throws {
        graph.engine.prepare()
        try graph.engine.start()
        settledLoadPending = false
        // A target asked for while stopped is reached now: judge the events then.
        if appTarget != nil { recheckWhenTargetSettles() }
    }

    // MARK: EQ

    public static var eqBandFrequencies: [Float] { AudioGraph.bandFrequencies }

    /// Gains in dB per band (missing bands are 0) and preamp in dB. All zero = real bypass.
    public func setEQ(gains: [Float], preamp: Float) {
        for (index, band) in graph.eq.bands.enumerated() {
            band.gain = index < gains.count ? min(max(gains[index], -24), 24) : 0
        }
        graph.eq.globalGain = min(max(preamp, -24), 24)
        graph.eq.bypass = preamp == 0 && gains.allSatisfy { $0 == 0 }
    }

    public func setEQPreset(_ preset: EQPreset) {
        eqPreset = preset
        setEQ(gains: preset.gains, preamp: preset.preamp)
    }

    public var isEQBypassed: Bool { graph.eq.bypass }

    // MARK: Diagnostics

    public var statistics: RenderStatistics {
        let controls = graph.controls
        let starved = graph.mailbox.read().starvedFrames
        if starved < starvedBaseline { starvedBaseline = 0 }  // a new render state started from 0
        return RenderStatistics(
            callbacks: controls.callbacks.load(ordering: .relaxed),
            maximumCallbackSeconds: Double(controls.maximumTicks.load(ordering: .relaxed)) * graph.secondsPerTick,
            bufferSecondsAtMaximum: Double(controls.framesAtMaximum.load(ordering: .relaxed)) / graph.sampleRate,
            lateCallbacks: controls.lateCallbacks.load(ordering: .relaxed),
            lastBufferFrames: Int(controls.lastFrames.load(ordering: .relaxed)),
            starvedFrames: starved &- starvedBaseline)
    }

    /// Starts a new measurement (for example the 10-minute soak of S0.2).
    public func resetStatistics() {
        graph.controls.resetCounters()
        starvedBaseline = graph.mailbox.read().starvedFrames
    }

    /// Scratch latency (ADR 0007) and scratch-path cost since the last `resetLatencyStatistics()`.
    public var latencyStatistics: LatencyStatistics {
        let controls = graph.controls
        let drain = controls.drainLatency.snapshot()
        let present = controls.presentLatency.snapshot()
        return LatencyStatistics(
            count: Int(clamping: controls.touchBatches.load(ordering: .relaxed)),
            drainCount: Int(clamping: drain.count),
            presentCount: Int(clamping: present.count),
            negativeCount: Int(clamping: present.negativeCount),
            overflowCount: Int(clamping: controls.touchBatchOverflow.load(ordering: .relaxed)),
            drainP50: drain.percentile(0.5), drainP95: drain.percentile(0.95), drainMax: drain.maximum,
            presentP50: present.percentile(0.5), presentP95: present.percentile(0.95), presentMax: present.maximum,
            scratchCallbacks: controls.scratchCallbacks.load(ordering: .relaxed),
            scratchMaximumCallbackSeconds:
                Double(controls.scratchMaximumTicks.load(ordering: .relaxed)) * graph.secondsPerTick,
            scratchBufferSecondsAtMaximum:
                Double(controls.scratchFramesAtMaximum.load(ordering: .relaxed)) / graph.sampleRate)
    }

    /// Starts a new latency measurement (histograms, counts and the scratch-window maximum).
    public func resetLatencyStatistics() {
        graph.controls.resetLatency()
    }

    public var sampleRate: Double { graph.sampleRate }
    /// Files the decoder could not open or read.
    public var decodeFailures: Int { feeder.decodeFailures.load(ordering: .relaxed) }

    // MARK: Manual rendering (tests)

    /// Renders `frameCount` frames offline and returns them per channel (left, right). In
    /// synchronous feeding mode the decoder runs before every block.
    public func renderOffline(frameCount: Int) throws -> [[Float]] {
        guard configuration.manualRendering else { throw EngineError.notInManualRenderingMode }
        let engine = graph.engine
        let buffer: AVAudioPCMBuffer
        if let existing = offlineBuffer {
            buffer = existing
        } else {
            guard let created = AVAudioPCMBuffer(
                pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)
            else { throw EngineError.renderFailed(-1) }
            offlineBuffer = created
            buffer = created
        }
        var output: [[Float]] = [[], []]
        output[0].reserveCapacity(frameCount)
        output[1].reserveCapacity(frameCount)
        var done = 0
        while done < frameCount {
            feeder.serviceIfSynchronous()
            let block = min(frameCount - done, Int(engine.manualRenderingMaximumFrameCount))
            let status = try engine.renderOffline(AVAudioFrameCount(block), to: buffer)
            guard status == .success, let data = buffer.floatChannelData else {
                throw EngineError.renderFailed(status.rawValue)
            }
            let got = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            output[0].append(contentsOf: UnsafeBufferPointer(start: data[0], count: got))
            output[1].append(contentsOf: UnsafeBufferPointer(start: data[min(1, channels - 1)], count: got))
            done += got
            // Synchronous feeding: track events after every block, so that tests see each one deterministically.
            // (Background feeding: the feeder reports them, as on the device.)
            if configuration.synchronousFeeding { checkTrackEvents() }
            if got == 0 { break }
        }
        return output
    }

    // MARK: Engine and session events

    private func observeEngine() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: nil
        ) { @Sendable [weak self] _ in
            Task { @MainActor in self?.handleConfigurationChange() }
        })
    }

    /// The hardware format changed (route, sample rate): the engine stopped itself. Restart it if
    /// the deck was playing; the source node keeps its format, the mixer adapts.
    private func handleConfigurationChange() {
        configurationChanges += 1
        guard !configuration.manualRendering else { return }
        if isPlaying && !graph.engine.isRunning {
            graph.exchange.forceAcknowledge()
            // The last callback before the stop may have left the gate open: fade back in.
            graph.controls.setGate(open: true, snap: .fromSilence)
            do {
                try start()
            } catch {
                lastError = "restart \((error as NSError).code)"
            }
        }
        onStateChange?()
    }

    #if os(iOS)
    private func observeSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in self?.handleInterruption(type: type, options: options) }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { @Sendable [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in self?.handleRouteChange(reason: reason) }
        })
    }

    private func handleInterruption(type: UInt?, options: UInt) {
        interruptions += 1
        if type == AVAudioSession.InterruptionType.began.rawValue {
            // The system already silenced the engine: settle the deck as paused, gate closed.
            resumeAfterInterruption = isPlaying
            pauseTask?.cancel()
            controller.setMotor(on: false)
            graph.controls.setGate(open: false, snap: .toTarget)
            isPlaying = false
        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            if shouldResume && resumeAfterInterruption {
                if !graph.engine.isRunning { graph.exchange.forceAcknowledge() }
                do {
                    try play()
                } catch {
                    lastError = "resume \((error as NSError).code)"
                }
            }
            resumeAfterInterruption = false
        }
        onStateChange?()
    }

    private func handleRouteChange(reason: UInt) {
        routeChanges += 1
        // Headphones unplugged: stop at once (SPEC 7.5). Not `pause()`: its audible motor brake
        // would play on the speaker. Motor off, the 20 ms gate fade, then the engine pauses.
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue && isPlaying {
            controller.setMotor(on: false)
            isPlaying = false
            pauseTask?.cancel()
            graph.controls.setGate(open: false, snap: .none)
            pauseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, !Task.isCancelled, !self.isPlaying else { return }
                if !self.configuration.manualRendering { self.graph.engine.pause() }
            }
            onStateChange?()
        }
    }
    #endif
}

extension PlaybackEngine.Track {
    /// The decoder's view of the track.
    fileprivate var feederEntry: PCMFeeder.Entry {
        PCMFeeder.Entry(id: id, url: url, sampleRate: sampleRate, frameCount: frameCount, channels: channelCount)
    }
}
