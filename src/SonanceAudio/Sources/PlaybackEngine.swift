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
    case voice
    case warmVinyl
    case bright

    /// Gains in dB (within +-12) for the bands of `bandFrequencies`, lowest first.
    public var gains: [Float] {
        switch self {
        // Nothing: the EQ leaves the path.
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        // Sub and kick up, tapering off by 250 Hz so that voices do not get muddy.
        case .bassBoost: return [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0]
        // Rumble down, 1-4 kHz (intelligibility) up, the sibilant top slightly back.
        case .voice: return [-4, -3, -1, 0, 1.5, 3, 3.5, 2.5, 0, -1.5]
        // A fuller low end and a soft roll-off above 4 kHz, like a worn record on a warm cartridge.
        case .warmVinyl: return [2, 2.5, 2, 1, 0.5, 0, -0.5, -1.5, -3, -5]
        // Air and detail from 2 kHz up, a touch less sub so that the top stands out.
        case .bright: return [-1, -0.5, 0, 0, 0, 0.5, 1.5, 3, 4, 4.5]
        }
    }

    /// The preamp in dB that makes room for `gains`: minus the highest point of the whole curve (neighbouring boosts
    /// add up), rounded down to 0.5 dB, at most -24; 0 without a boost. So the limiter rarely has to work.
    public static func automaticPreamp(for gains: [Float]) -> Float {
        let peak: Double = EqualizerTable.curvePeak(gains: gains)
        guard peak > 0.05 else { return 0 }
        let steps: Double = ((peak - 0.05) * 2).rounded(.up)
        return -Float(min(steps / 2, Double(EqualizerTable.maximumGain)))
    }

    /// Centres of the 10 bands in Hz (ISO octaves, 31.5 Hz ... 16 kHz).
    public static var bandFrequencies: [Double] { EqualizerTable.bandFrequencies }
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
        /// How long the engine stays awake, silent, after a hand on a paused record (ADR 0044), seconds.
        public var handLingerSeconds: Double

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
            managesAudioSession: Bool = true,
            handLingerSeconds: Double = 5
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
            self.handLingerSeconds = handLingerSeconds
        }
    }

    /// What to play: an audio file, the part of it that plays (ADR 0064) and how loud (even volume, ADR 0067).
    public struct Source: Sendable, Equatable {
        public let url: URL
        public let trim: TrackTrim
        /// Linear gain of its samples; 1 leaves them bit-identical. No limiter watches it: the caller keeps the peaks below
        /// full scale (`LoudnessRules`).
        public let gain: Float

        /// A `gain` that is not finite or not positive is 1.
        public init(url: URL, trim: TrackTrim = .whole, gain: Float = 1) {
            self.url = url
            self.trim = trim
            self.gain = gain.isFinite && gain > 0 ? gain : 1
        }
    }

    /// One queue entry. No title or file name is kept (public repo, Diagnostics). A cut track is a shorter track: its
    /// length and every position the engine takes or gives count from the start of the cut.
    public struct Track: Sendable, Equatable {
        public let id: UInt64
        public let url: URL
        /// The cut as it was asked for; `startFrame` and `frameCount` are what it means in this file.
        public let trim: TrackTrim
        /// Linear gain of its samples, fixed as long as the track is loaded (ADR 0067).
        public let gain: Float
        public let sampleRate: Double
        /// First frame of the file that plays.
        public let startFrame: Int
        /// Length of what plays.
        public let frameCount: Int
        public let channelCount: Int
        /// The track ends before its file does.
        let endIsCut: Bool
        public var duration: Double { Double(frameCount) / sampleRate }
    }

    /// A target whose window is not published yet. On a running engine its jump waits (the platter keeps playing
    /// where it is, then lands where PCM is decoded); on a stopped engine the command already went to the ring and
    /// only the start waits (`play()`).
    private struct HeldTarget {
        let token: UInt64
        let track: Track
        let frame: Double
        /// Send the de-clicked jump on release (the engine was running when it was asked for).
        let sendsJump: Bool
        /// `systemUptime` when the wait began: when asked for on a running engine, else when a start began waiting
        /// (a stopped engine with no start pending waits without a deadline).
        var asked: Double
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
    public private(set) var configurationChanges = 0
    public private(set) var interruptions = 0
    public private(set) var routeChanges = 0
    public private(set) var lastError: String?
    /// Called on the main actor after the engine changed state by itself (interruption, route
    /// change, configuration change).
    public var onStateChange: (@MainActor () -> Void)?
    /// Called on the main actor once each time the platter enters another track of `tracks` by itself: a gapless
    /// crossing, the middle of a crossfade, a repeat-all wrap, a scratch back over a track's start into the one
    /// before it. Never for the target of `load`, `skip(to:)` or `seek(toSeconds:)`, nor for a repeat-one restart
    /// (same track id). Background feeding: within about 20 ms (longer while the decoder is busy with a window); synchronous feeding: after the
    /// render block in which it happened. The handler may call any method of the engine.
    public var onTrackChange: (@MainActor (Track) -> Void)?
    /// Called on the main actor once when the engine has nothing more the app knows of: the platter is past the
    /// end of the last track with no repeat (the silence after the queue), or in a track that is no longer in
    /// `tracks` (it crossed into a track `setUpcoming` had just replaced). The app continues from its queue.
    /// Armed again by `load`, `setUpcoming`, `skip(to:)` and `seek(toSeconds:)`.
    public var onQueueEnd: (@MainActor () -> Void)?
    /// Called on the main actor when a play that returned without an error fails after all: it waited for its window
    /// (`isWaitingForWindow`), or for a session activated off the main actor (`isActivatingSession`). `isPlaying` is already false;
    /// `onStateChange` follows. Every other failure is thrown by `play()`.
    public var onPlayFailed: (@MainActor (any Error) -> Void)?
    /// Called on the main actor each time the starved count (`statistics.starvedFrames`) grew, with the frames
    /// added and the engine's last event before it (Diagnostics: which action left the platter without PCM).
    /// Background feeding: from the decoder's 20 ms timer; synchronous feeding: after the render block.
    public var onStarved: (@MainActor (StarvedEvent) -> Void)?
    /// Jumps (and held starts) released without their window: it did not arrive within `holdTimeout`, or a
    /// decode failed meanwhile. Diagnostics; 0 in a healthy session.
    public private(set) var releasedUnready = 0
    /// The engine waits for the window of its latest `load` / `skip(to:)` / `seek(toSeconds:)` before it sends
    /// the jump (running engine) or starts (`play()` on a stopped engine).
    public var isWaitingForWindow: Bool { held != nil }
    /// A play over another app is on its way: from the activation of the session, off the main actor, to the start of the
    /// sound, or until the session is given back because `isPlaying` no longer holds.
    public var isActivatingSession: Bool { sessionTask != nil }
    /// `AVAudioEngine` is running (render callbacks happen). `play()` on a stopped engine may start it a little
    /// later, once the window of the latest target is decoded.
    public var isEngineRunning: Bool { graph.engine.isRunning }

    /// Main-actor steps of the latest start of a stopped engine, seconds (Diagnostics, SPEC 12: play to sound).
    public struct StartTimings: Sendable, Equatable {
        /// Audio session: category, IO buffer, activation (off the main actor over another app's sound).
        public var session: Double = 0
        /// From the end of the session step to the start: the wait for the decoded window (0 when it was there).
        public var wait: Double = 0
        /// `AVAudioEngine` prepare and start.
        public var start: Double = 0
    }

    public private(set) var startTimings = StartTimings()
    /// `systemUptime` at which `play()` was ready to start; nil once started.
    private var startAsked: Double?

    /// Longest wait for a target's window before its jump (or start) is released anyway.
    private static let holdTimeout: Double = 1.0
    /// A stopped engine with no start pending stops polling a target whose window has not come by then.
    private static let dormantAfter: Double = 5.0

    private let graph: AudioGraph
    private let feeder: PCMFeeder
    /// Nil: the engine leaves the session alone (`managesAudioSession`, manual rendering, macOS).
    private let session: (any PlaybackSession)?
    /// The session is being activated off the main actor, or given back (`takeSession`).
    private var sessionTask: Task<Void, Never>?
    private var lastRoute: AudioRouteInfo?
    private var nextTrackID: UInt64 = 1
    private var motorStart: Double = PlatterConfig().startTime
    private var motorBrake: Double = PlatterConfig().brakeTime
    private var pauseTask: Task<Void, Never>?
    /// The engine is awake for a hand on a paused record (ADR 0044): motor off, not playing.
    private var handAwake = false
    /// Whether the end of the interruption under way starts the music again.
    private var interruption = InterruptionResume()
    /// Looks at the output again after an interruption that ended on the phone's own one (`watchOutput`).
    private var outputTask: Task<Void, Never>?
    private var starvedBaseline: UInt64 = 0
    /// A load while stopped asked for the motor already settled and the gate open at once; the
    /// next engine start must not turn that into a fade-in.
    private var settledLoadPending = false
    /// The mailbox generation at the latest load on a stopped engine: while it has not moved, that load was never
    /// rendered (`jump`).
    private var loadGeneration: UInt64?
    private var offlineBuffer: AVAudioPCMBuffer?
    /// The track the app knows the platter is in: the target of the last `load` / `skip(to:)`, or the last
    /// reported `onTrackChange`.
    private var reportedTimeline: UInt64 = 0
    private var queueEndReported = false
    /// The target of the latest `load`, `skip(to:)` or `seek(toSeconds:)` and the mailbox generation when its
    /// command was sent (`held`: not sent yet, the window is being decoded). Until the render thread has published
    /// a state that includes it (`pendingTarget`), the reads (`currentTrack`, `currentTime`, ...) answer with it and
    /// no track event is judged.
    private var appTarget: (id: UInt64, frame: Double, generation: UInt64, held: Bool)?
    /// The latest target while its window is not published yet (see `hold`).
    private var held: HeldTarget?
    private var nextHoldToken: UInt64 = 0
    /// Background feeding: polls the held target every few milliseconds until it is released.
    private var holdTask: Task<Void, Never>?
    /// `play()` found the engine stopped while a target was held: start once it is released.
    private(set) var startWhenReady = false
    /// For the tests: the window never arrives while this is true.
    var withholdsWindow = false
    /// For the tests: where the sound goes, as an interruption sees it.
    var outputForTests: InterruptionResume.Output?
    /// Attribution (`onStarved`): the engine's last event and its time (`systemUptime`), and the starved count
    /// (the render state's own counter) at the last report.
    private var lastEvent: (kind: EngineEventKind, time: Double) = (.none, 0)
    private var starvedReported: UInt64 = 0
    /// The latest track length the decoder measured (shorter than `Track.frameCount` when a file ends early).
    private var measuredLength: (id: UInt64, frameCount: Int)?
    /// Background feeding: the re-check that waits for a pending app target (`recheckWhenTargetSettles`).
    private var recheckTask: Task<Void, Never>?
    /// IO buffer duration Sonance asks the session for; `nil` = system default.
    private var preferredIOBuffer: Double?
    #if os(iOS)
    /// The session's own preference before Sonance's first request (restored by `nil`).
    private var originalPreferredIOBuffer: Double?
    /// A request that came while the session was being activated: sent when that ends.
    private var ioBufferWaits = false
    #endif
    // `nonisolated(unsafe)`: appended only on the main actor when observation is installed and read in `deinit`,
    // which is nonisolated and runs after the last reference is gone, so nothing can race with it.
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    public convenience init(configuration: Configuration = Configuration()) throws {
        try self.init(configuration: configuration, graph: Self.makeGraph(configuration, sampleRate: 48_000))
    }

    /// An engine built ahead of the first play, with nothing loaded: the slow steps (audio session, `AVAudioEngine`,
    /// its output unit; 30-113 ms for the engine alone, iPhone 15) run off the main actor, before anyone else sees
    /// the graph. The session only gets its category: activating it stops another app's music or recording and can call
    /// wireless headphones over from another device, so that stays with `play()`. `likelySampleRate`: a first track at another rate rebuilds the source node in `load`.
    public static func prepared(
        configuration: Configuration = Configuration(), likelySampleRate: Double = 44_100
    ) async throws -> PlaybackEngine {
        let graph: AudioGraph = await Task.detached(priority: .userInitiated) { () -> AudioGraph in
            #if os(iOS)
            if configuration.managesAudioSession && !configuration.manualRendering {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            }
            #endif
            let made: AudioGraph = Self.makeGraph(configuration, sampleRate: likelySampleRate)
            if !configuration.manualRendering { made.engine.prepare() }
            return made
        }.value
        return try PlaybackEngine(configuration: configuration, graph: graph)
    }

    /// For the tests: an engine with a session of theirs.
    convenience init(configuration: Configuration, session: any PlaybackSession) throws {
        try self.init(
            configuration: configuration, graph: Self.makeGraph(configuration, sampleRate: 48_000), session: session)
    }

    private static func systemSession(_ configuration: Configuration) -> (any PlaybackSession)? {
        #if os(iOS)
        if configuration.managesAudioSession && !configuration.manualRendering { return SystemPlaybackSession() }
        #endif
        return nil
    }

    private nonisolated static func makeGraph(_ configuration: Configuration, sampleRate: Double) -> AudioGraph {
        let pool = PCMSlotPool(
            slotCount: configuration.slotCount, capacity: configuration.slotCapacityFrames, guardFrames: 16)
        return AudioGraph(sampleRate: configuration.outputSampleRate ?? sampleRate, pool: pool)
    }

    private init(configuration: Configuration, graph: AudioGraph, session: (any PlaybackSession)? = nil) throws {
        self.configuration = configuration
        self.graph = graph
        if let session {
            self.session = session
        } else {
            self.session = Self.systemSession(configuration)
        }
        let rate = graph.sampleRate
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
    /// the motor already settled; while it runs, the change is a de-clicked jump, sent once the decoder has
    /// published PCM at the target (until then the platter plays on where it is). The reads (`currentTrack`,
    /// `currentTime`, ...) answer with the new target at once, also while the engine is stopped.
    public func load(
        _ sources: [Source], startIndex: Int = 0, startSeconds: Double = 0, repeatAll: Bool = false,
        playing: Bool = false
    ) throws {
        var newTracks: [Track] = []
        for source: Source in sources {
            newTracks.append(try Self.openTrack(source, id: nextTrackID))
            nextTrackID += 1
        }
        guard !newTracks.isEmpty else { throw EngineError.emptyQueue }
        let first = newTracks[min(max(startIndex, 0), newTracks.count - 1)]
        let seconds: Double = startSeconds.isFinite ? min(max(startSeconds, 0), first.duration) : 0
        let startFrame: Double = (seconds * first.sampleRate).rounded(.down)
        tracks = newTracks
        self.repeatAll = repeatAll

        endHandLinger()
        let running = graph.engine.isRunning
        if !running {
            if configuration.outputSampleRate == nil && first.sampleRate != graph.sampleRate {
                // A fresh render state at the track's rate: bit-exact kernel, Apple's converter after the mixer.
                graph.build(sampleRate: first.sampleRate)
                starvedBaseline = 0
            }
            graph.exchange.forceAcknowledge()
        }
        record(startFrame > 0 ? .loadAt : .load)
        feeder.setQueue(newTracks.map { $0.feederEntry }, repeatAll: repeatAll)
        hold(first, frame: startFrame, sendsJump: running)
        noteAppTarget(first, frame: startFrame, changesTrack: true, held: running)
        // Also when `play()` below throws: the hold must be resolved (or polled), or the target stays held.
        defer {
            feeder.serviceIfSynchronous()
            resolveHold()
        }
        if running {
            // The jump goes out from `resolveHold` once the window is there.
            if playing && !isPlaying { try play() }
            if !playing && isPlaying { pause() }
        } else {
            controller.load(frame: startFrame, timeline: first.id, sourceSampleRate: first.sampleRate, motorOn: playing)
            loadGeneration = graph.mailbox.read().generation
            graph.controls.setGate(open: playing, snap: .toTarget)
            settledLoadPending = playing
            isPlaying = playing
            // A start that waited for the old window belongs to the old play: the next play opens the gate and starts the
            // motor again (`takeSession` may still be waiting here).
            if !playing { startWhenReady = false }
        }
    }

    /// `load` of whole files.
    public func load(
        _ urls: [URL], startIndex: Int = 0, startSeconds: Double = 0, repeatAll: Bool = false, playing: Bool = false
    ) throws {
        let sources: [Source] = urls.map { (url: URL) -> Source in Source(url: url) }
        try load(sources, startIndex: startIndex, startSeconds: startSeconds, repeatAll: repeatAll, playing: playing)
    }

    /// Opens the file for its format and its length.
    private static func openTrack(_ source: Source, id: UInt64) throws -> Track {
        let file = try AVAudioFile(forReading: source.url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format: AVAudioFormat = file.processingFormat
        let fileFrames = Int(file.length)
        let played: Range<Int> = source.trim.frames(fileFrames: fileFrames, sampleRate: format.sampleRate)
        return Track(
            id: id, url: source.url, trim: source.trim, gain: source.gain, sampleRate: format.sampleRate,
            startFrame: played.lowerBound,
            frameCount: played.count, channelCount: Int(format.channelCount), endIsCut: played.upperBound < fileFrames)
    }

    /// Replaces the tracks after `trackID` without touching the platter: `trackID` keeps its id, its position, its
    /// PCM window and its open reader (no jump, no gate change, nothing audible), and so does the track before it
    /// (scratching back over the start). The tracks that already follow `trackID` with the same files, cuts and gains
    /// as the first `sources`, in order, are kept too (same ids, their PCM is not decoded again); every other track is
    /// replaced by new tracks for the rest of `sources`, in order, with new ids. A later natural crossing into them is
    /// gapless, as inside a loaded queue. The app wraps a repeat-all queue itself, by passing the first entries
    /// again; `repeatAll` becomes `loopCurrent`.
    ///
    /// `loopCurrent` (repeat one): `trackID` alone stays and loops by itself, gaplessly and with the same id (no
    /// `onTrackChange`); `sources` is ignored; scratching back over its start plays its own tail. `false` ends it.
    ///
    /// Call it for the track the engine reported (`onTrackChange`) or the app chose (`load`, `skip(to:)`). A window
    /// that is already right needs no call: after a scratch back into the previous track, what follows it is still
    /// in `tracks`, and replacing it would race the platter crossing forward again.
    ///
    /// `keepsPrevious` false: the track before `trackID` goes too (its cut changed); a scratch over the start then finds
    /// silence before it, and the app loads that track again when the user goes back to it.
    ///
    /// Throws `EngineError.staleTrack` (the app is late: follow the platter, or `load`) or a file error; in both
    /// cases nothing changed. Returns the tracks for `sources`, in order (the kept following ones, then the new ones;
    /// empty with `loopCurrent`); `tracks` is the previous and current track followed by them. The files are
    /// opened here, on the main actor: pass only the few the window needs.
    @discardableResult
    public func setUpcoming(
        after trackID: UInt64, sources: [Source], loopCurrent: Bool, keepsPrevious: Bool = true
    ) throws -> [Track] {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { throw EngineError.staleTrack }
        var kept: [Track] = []
        if !loopCurrent && keepsPrevious {
            var previous: Int? = index > 0 ? index - 1 : nil
            if previous == nil && repeatAll && tracks.count > 1 { previous = tracks.count - 1 }
            if let previous { kept.append(tracks[previous]) }
        }
        kept.append(tracks[index])
        // The following tracks that are already right (same files, cuts and gains, in order) stay as they are.
        var following: [Track] = []
        if !loopCurrent {
            var k = index + 1
            while following.count < sources.count, k < tracks.count,
                tracks[k].url.standardizedFileURL == sources[following.count].url.standardizedFileURL,
                tracks[k].trim == sources[following.count].trim,
                tracks[k].gain == sources[following.count].gain,
                !kept.contains(where: { $0.id == tracks[k].id }) {
                following.append(tracks[k])
                k += 1
            }
        }
        kept.append(contentsOf: following)
        // Late: the platter (or where a pending skip takes it) is in a track this call would replace.
        let state = graph.mailbox.read()
        let headed: UInt64 = pendingTarget(state)?.id ?? state.platter.timeline
        if !kept.contains(where: { $0.id == headed }) && tracks.contains(where: { $0.id == headed }) {
            throw EngineError.staleTrack
        }

        var added: [Track] = []
        var id = nextTrackID
        if !loopCurrent {
            for source: Source in sources[following.count...] {
                added.append(try Self.openTrack(source, id: id))
                id += 1
            }
        }
        nextTrackID = id
        tracks = kept + added
        repeatAll = loopCurrent
        queueEndReported = false
        record(.setUpcoming)
        prepareFeeding()
        feeder.splice(
            keeping: kept.map { $0.feederEntry }, upcoming: added.map { $0.feederEntry }, repeatAll: loopCurrent)
        feeder.serviceIfSynchronous()
        return following + added
    }

    /// `setUpcoming` with whole files.
    @discardableResult
    public func setUpcoming(
        after trackID: UInt64, urls: [URL], loopCurrent: Bool
    ) throws -> [Track] {
        let sources: [Source] = urls.map { (url: URL) -> Source in Source(url: url) }
        return try setUpcoming(after: trackID, sources: sources, loopCurrent: loopCurrent)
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
    /// after the command was sent (the callback that may have been running then, and one that drained the command)
    /// and no jump fading. A held target (command not sent yet) stays. On a stopped engine nothing is published, so
    /// it stays until the engine runs.
    private func pendingTarget(_ state: PublishedPlatterState) -> (id: UInt64, frame: Double)? {
        guard let target = appTarget else { return nil }
        if !target.held && state.generation >= target.generation &+ 2 && !state.platter.pendingJump {
            appTarget = nil
            return nil
        }
        return (target.id, target.frame)
    }

    /// Records a target the app asked for. Call before sending the command to the render thread (`held`: the
    /// command waits for the window; `resolveHold` stamps the generation when it goes).
    private func noteAppTarget(_ track: Track, frame: Double, changesTrack: Bool, held: Bool) {
        appTarget = (track.id, frame, graph.mailbox.read().generation, held)
        if changesTrack { reportedTimeline = track.id }
        queueEndReported = false
    }

    // MARK: Held targets (slice 5.0b)

    /// Names the target to the decoder (planned first, a short window) and holds it until the published table
    /// holds PCM there. Replaces any target still held (its jump is never sent).
    private func hold(_ track: Track, frame: Double, sendsJump: Bool) {
        nextHoldToken &+= 1
        feeder.setTarget(id: track.id, frame: frame, token: nextHoldToken)
        held = HeldTarget(
            token: nextHoldToken, track: track, frame: frame, sendsJump: sendsJump,
            asked: ProcessInfo.processInfo.systemUptime)
    }

    /// Releases the held target once the decoder published its window: sends the jump (if it waits) and starts
    /// the engine (if `play()` asked meanwhile). Gives up after `holdTimeout` or when the target's own file failed
    /// to decode (counted in `releasedUnready`); a stopped engine with no start pending has no deadline (nothing
    /// waits, and the forced acknowledgements must go on until the window is there). Otherwise, in background
    /// feeding, checks again in a few milliseconds.
    private func resolveHold() {
        guard let target = held else { return }
        let running = graph.engine.isRunning
        // Offline rendering runs on this actor, so no callback can be between its table load and its command
        // drain while this runs; on the device the table must also have been acknowledged once.
        let ready = feeder.isReady(token: target.token, acknowledged: running && !configuration.manualRendering)
        let failed = feeder.targetFailed(token: target.token)
        let waiting = running || startWhenReady
        let late = waiting && ProcessInfo.processInfo.systemUptime - target.asked > Self.holdTimeout
        guard ready || failed || late, !withholdsWindow else {
            scheduleHoldCheck()
            return
        }
        if !ready { releasedUnready += 1 }
        held = nil
        if target.sendsJump {
            if let pending = appTarget, pending.id == target.track.id, pending.held {
                appTarget = (pending.id, pending.frame, graph.mailbox.read().generation, false)
            }
            controller.jump(toFrame: target.frame, timeline: target.track.id, sourceSampleRate: target.track.sampleRate)
        }
        feeder.releaseTarget(token: target.token)
        if startWhenReady {
            startWhenReady = false
            if isPlaying && !graph.engine.isRunning {
                do {
                    try start()
                } catch {
                    playFailed(error, "start")
                }
            }
        }
    }

    /// Background feeding: polls the held target every 4 ms until it is released. While the engine is stopped no
    /// callback acknowledges the decoder's tables, so the acknowledgement is forced here (as `load` does) and the
    /// decoder asked for another round at once.
    private func scheduleHoldCheck() {
        guard !configuration.synchronousFeeding, holdTask == nil else { return }
        holdTask = Task { @MainActor [weak self] in
            while true {
                // Every 4 ms while something waits (a jump, a start); a paused engine only needs its window by the
                // next play, so it is polled more slowly.
                let waiting: Bool = self.map { $0.graph.engine.isRunning || $0.startWhenReady } ?? false
                try? await Task.sleep(for: .milliseconds(waiting ? 4 : 20))
                guard let self, !Task.isCancelled else { return }
                guard let target = self.held else {
                    self.holdTask = nil
                    return
                }
                let running = self.graph.engine.isRunning
                if !running && !self.startWhenReady
                    && ProcessInfo.processInfo.systemUptime - target.asked > Self.dormantAfter {
                    // Paused with nothing waiting and still no window: stop polling quietly (battery). The target
                    // stays held, so a later `play()` waits for it again (with its own deadline).
                    self.holdTask = nil
                    return
                }
                if !running {
                    self.graph.exchange.forceAcknowledge()
                    self.feeder.kick()
                }
                self.resolveHold()
                if self.held == nil {
                    self.holdTask = nil
                    return
                }
            }
        }
    }

    /// Synchronous feeding on a stopped engine: a few planning rounds with forced acknowledgements, so that a
    /// held start is decided deterministically before `play()` returns.
    private func settleHoldWhileStopped() {
        var rounds = 0
        while held != nil && !graph.engine.isRunning && rounds < 4 {
            graph.exchange.forceAcknowledge()
            feeder.serviceIfSynchronous()
            resolveHold()
            rounds += 1
        }
    }

    // MARK: Attribution (slice 5.0b)

    private func record(_ kind: EngineEventKind) {
        lastEvent = (kind, ProcessInfo.processInfo.systemUptime)
    }

    /// Reports a growth of the starved count with the last event before it. The count is read here (reports may
    /// arrive out of order); a smaller count than the last report is a new render state that started from 0.
    private func checkStarved() {
        let total = graph.mailbox.read().starvedFrames
        let added = total >= starvedReported ? total - starvedReported : total
        starvedReported = total
        guard added > 0, let onStarved else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var event = lastEvent
        // A hand command is newer than the engine's own event: the scratch is the last event. Its timestamp is
        // `UITouch.timestamp`, seconds of system uptime like `systemUptime`.
        if let hand = controller.lastHandTimestamp, hand > event.time, hand <= now + 1 {
            event = (.scratch, hand)
        }
        let milliseconds = event.kind == .none ? 0 : max(0, (now - event.time) * 1_000)
        onStarved(StarvedEvent(
            frames: added, lastEvent: event.kind, millisecondsSinceEvent: milliseconds,
            releasedUnready: releasedUnready))
    }

    // MARK: Track events

    private func observeFeeder() {
        feeder.setObserver { [weak self] (timeline: UInt64, frameCount: Int) in
            Task { @MainActor in self?.feederObserved(timeline: timeline, frameCount: frameCount) }
        }
        feeder.setStarvedObserver { [weak self] (_: UInt64) in
            Task { @MainActor in self?.checkStarved() }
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
        record(.crossing)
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
        record(.queueEnd)
        onQueueEnd?()
    }

    public var currentDuration: Double { currentTrack?.duration ?? 0 }

    /// The latest platter state published by the render thread.
    public var platterState: PublishedPlatterState { graph.mailbox.read() }

    /// De-clicked seek inside the current track (after `load` / `skip(to:)`, the track they asked for, even
    /// before the render thread got there). The target names its track, so a seek that races a gapless crossing
    /// still lands in the track it was meant for. A crossing that happened before the seek is still reported.
    /// Outside the decoded PCM the jump waits for its window (see `jump(to:frame:changesTrack:)`).
    public func seek(toSeconds seconds: Double) {
        guard let track = currentTrack else { return }
        let frame = min(max(seconds, 0), track.duration) * track.sampleRate
        record(.seek)
        jump(to: track, frame: frame, changesTrack: false)
    }

    /// De-clicked change to another track of the queue.
    public func skip(to index: Int) {
        guard tracks.indices.contains(index) else { return }
        record(.skip)
        jump(to: tracks[index], frame: 0, changesTrack: true)
    }

    /// The reads answer with the target at once. Running engine: the de-clicked jump is sent as soon as the
    /// published table holds PCM around the target (at once when it already does; otherwise after the decoder's
    /// short window, while the platter plays on where it is), so that it never lands where nothing is decoded.
    /// Stopped engine: the command goes to the ring now (the first callback applies it) and `play()` waits instead.
    private func jump(to track: Track, frame: Double, changesTrack: Bool) {
        endHandLinger()
        let running = graph.engine.isRunning
        prepareFeeding()
        hold(track, frame: frame, sendsJump: running)
        noteAppTarget(track, frame: frame, changesTrack: changesTrack, held: running)
        if !running {
            if loadGeneration == graph.mailbox.read().generation {
                // Nothing was rendered since the load: loaded again at the new place. A jump would first fade out of
                // the old one, whose window is no longer kept (the decoder never saw the platter there).
                controller.load(
                    frame: frame, timeline: track.id, sourceSampleRate: track.sampleRate, motorOn: settledLoadPending)
                if isPlaying && !settledLoadPending { controller.setMotor(on: true) }  // `play()` is waiting
            } else {
                controller.jump(toFrame: frame, timeline: track.id, sourceSampleRate: track.sampleRate)
            }
        }
        feeder.serviceIfSynchronous()
        resolveHold()
    }

    private func prepareFeeding() {
        if !graph.engine.isRunning { graph.exchange.forceAcknowledge() }
    }

    // MARK: Transport (through the motor)

    /// Starts the engine if needed, opens the output gate and switches the motor on (start curve). A stopped engine
    /// whose latest target (`load`, `skip(to:)`, `seek(toSeconds:)`) has no decoded PCM yet starts once it has
    /// (`isWaitingForWindow`; at most `holdTimeout` later): no callback renders a missing window.
    ///
    /// Over another app's sound the session takes most of a second to activate: that happens off the main actor and the
    /// engine starts afterwards (`isActivatingSession`; `isPlaying` is true at once). A pause, a stop, an interruption
    /// or a load meanwhile wins, and the other app gets its sound back. A failure then arrives by `onPlayFailed`.
    public func play() throws {
        pauseTask?.cancel()
        pauseTask = nil
        outputVolume = 1  // a fade of the app (sleep timer) never outlives the stop it led to
        let began: Double = ProcessInfo.processInfo.systemUptime
        if let session {
            // The activation under way serves this play too. Not once the engine runs: `takeSession` looks every 4 ms, and in
            // between a pause has stopped the motor, which only `startSound` starts again.
            if sessionTask != nil && !graph.engine.isRunning {
                isPlaying = true
                return
            }
            do {
                try session.setCategory()
                #if os(iOS)
                applyPreferredIOBufferDuration()  // a hint, best set before activation (QA1631)
                #endif
                // A running engine already has the session.
                if !graph.engine.isRunning && session.isOtherAudioPlaying {
                    startWhenReady = false
                    handAwake = false
                    isPlaying = true
                    takeSession(session, asked: began)
                    return
                }
                try session.activate()
            } catch {
                handStopped()  // the hand's linger was cancelled above: nothing else would stop the engine
                throw error
            }
        }
        try startSound(asked: began)
    }

    /// Activates the session off the main actor, then starts the sound if the play still stands. If it does not, or the
    /// start fails, the session is given back: it is never left active with nothing playing. One task at a time does
    /// all of it, so an activation and its undoing never cross; `isPlaying` is what the app wants, read at every step.
    private func takeSession(_ session: any PlaybackSession, asked: Double) {
        sessionTask = Task { @MainActor [weak self] in
            var began: Double = asked
            while true {
                let refused: (any Error)? = await offMainActor { try session.activate() }
                guard let self else {
                    if refused == nil { _ = await offMainActor { try session.deactivate() } }
                    return
                }
                if self.isPlaying {
                    if let refused {
                        self.sessionEnded()
                        self.playFailed(refused, "session")
                        return
                    }
                    do {
                        // Again if a pause and a play came during the wait: that play left the start to this task.
                        while self.isPlaying && !self.graph.engine.isRunning {
                            try self.startSound(asked: began)
                            while self.startWhenReady { try? await Task.sleep(for: .milliseconds(4)) }
                        }
                    } catch {
                        self.playFailed(error, "start")
                    }
                    // Not running: paused meanwhile, or the start failed. The session goes back below.
                    if self.graph.engine.isRunning {
                        self.sessionEnded()
                        self.onStateChange?()  // the sound begins now: the time on the lock screen starts here
                        return
                    }
                } else if refused != nil {
                    self.sessionEnded()
                    return
                }
                _ = await offMainActor { try session.deactivate() }
                guard self.isPlaying else {
                    self.sessionEnded()
                    return
                }
                began = ProcessInfo.processInfo.systemUptime  // a play came while the session was given back
            }
        }
    }

    private func sessionEnded() {
        sessionTask = nil
        #if os(iOS)
        if ioBufferWaits { applyPreferredIOBufferDuration() }
        #endif
    }

    /// A play that had returned to its caller cannot sound.
    private func playFailed(_ error: any Error, _ step: String) {
        lastError = "\(step) \((error as NSError).code)"
        controller.setMotor(on: false)
        isPlaying = false
        startWhenReady = false
        onPlayFailed?(error)
        onStateChange?()
    }

    /// The part of `play()` that follows the session's activation.
    private func startSound(asked began: Double) throws {
        let running = graph.engine.isRunning
        if !running {
            let now: Double = ProcessInfo.processInfo.systemUptime
            startTimings = StartTimings(session: now - began)
            startAsked = now
        }
        controller.setMotor(on: true)
        // A stopped engine left its gate wherever the last callback was (open, after an
        // interruption or a configuration change): restart from silence and fade in, unless a
        // settled load asked for the gate open at once. The gate is set before the start, so the
        // first callback already sees it.
        let snap: GateSnap = running ? .none : (settledLoadPending ? .toTarget : .fromSilence)
        graph.controls.setGate(open: true, snap: snap)
        if !running {
            if held != nil && configuration.synchronousFeeding { settleHoldWhileStopped() }
            if held != nil && !configuration.synchronousFeeding {
                // The deadline counts from now: until a start waited, nothing was late.
                if !startWhenReady { held?.asked = ProcessInfo.processInfo.systemUptime }
                startWhenReady = true
                scheduleHoldCheck()
            } else {
                startWhenReady = false
                try start()
            }
        }
        handAwake = false
        isPlaying = true
        userDecided()  // it plays already: an older interruption that ends later changes nothing
    }

    // MARK: Hand on a paused record (ADR 0026 #4, ADR 0044)

    /// Hand commands reach the sound: the record plays, or the engine is awake for a hand.
    /// While the session is being activated they would only pile up.
    public var takesHand: Bool { sessionTask == nil && (isPlaying || (handAwake && graph.engine.isRunning)) }

    /// A finger touched the disc. While nothing plays, the engine is started with the motor off and the gate closed, so
    /// that the record can sound under the hand; `isPlaying` does not change. Returns whether hand commands may be
    /// sent: not while another app plays (a touch never takes the sound away from it, only a play does), nor while the
    /// session is being activated for a play or given back, nor while the record's PCM is not decoded yet. Blocks for the
    /// start of the audio hardware (about 10-60 ms). Call `handUp()` when the finger leaves.
    @discardableResult
    public func handDown() -> Bool {
        guard sessionTask == nil else { return false }
        guard !isPlaying else { return true }
        guard !tracks.isEmpty else { return false }
        if graph.engine.isRunning {
            // Braking after a pause, or resting after the last hand: the pending stop is taken over by `handUp()`.
            pauseTask?.cancel()
            pauseTask = nil
            handAwake = true
            return true
        }
        if held != nil {
            if configuration.synchronousFeeding {
                settleHoldWhileStopped()
            } else {
                graph.exchange.forceAcknowledge()
                feeder.kick()
                resolveHold()
            }
            guard held == nil else { return false }
        }
        let began: Double = ProcessInfo.processInfo.systemUptime
        if let session {
            guard !session.isOtherAudioPlaying else { return false }
            do {
                try session.setCategory()
                #if os(iOS)
                applyPreferredIOBufferDuration()
                #endif
                try session.activate()
            } catch {
                lastError = "hand \((error as NSError).code)"
                return false
            }
        }
        let now: Double = ProcessInfo.processInfo.systemUptime
        startTimings = StartTimings(session: now - began)
        startAsked = now
        settleStoppedPlatter()
        graph.controls.setGate(open: false, snap: .toTarget)
        do {
            try start()
        } catch {
            lastError = "hand \((error as NSError).code)"
            return false
        }
        handAwake = true
        return true
    }

    /// The hand took hold of the record (not a tap): opens the gate. Returns `takesHand`.
    @discardableResult
    public func handEngaged() -> Bool {
        guard takesHand else { return false }
        if !isPlaying {
            outputVolume = 1  // a stop whose last step (volume back to 1) the hand took over
            graph.controls.setGate(open: true, snap: .none)
        }
        return true
    }

    /// The finger left. The record comes to rest by itself (friction, or the coasting of a flick); then the gate closes
    /// and, after `handLingerSeconds` without another hand, the engine stops. Does nothing once the record plays.
    public func handUp() {
        guard handAwake, !isPlaying else { return }
        pauseTask?.cancel()
        pauseTask = Task { @MainActor [weak self] in
            // 4 s: longer than the longest flick and the motor's longest brake (3 s).
            for _ in 0..<80 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled, !self.isPlaying else { return }
                let platter = self.graph.mailbox.read().platter
                if platter.mode == .coupled && platter.rate == 0 { break }
            }
            guard let linger = self?.restAfterHand() else { return }
            try? await Task.sleep(for: .seconds(linger))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            self.stopAfterHand()
        }
    }

    /// Ends a hand on a paused record at once (the app leaves the screen, headphones unplugged). Nothing while playing.
    public func handStopped() {
        guard handAwake, !isPlaying else { return }
        handAwake = false
        pauseTask?.cancel()
        graph.controls.setGate(open: false, snap: .none)
        pauseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            self.stopAfterHand()
        }
    }

    /// A stop without the whole brake (headphones unplugged, a call, the sleep timer) leaves the motor turning in the
    /// platter's state: the hand would bring back its leftover brake, audible and moving the position. The record is
    /// set again where it stopped, coupled, the motor at rest. Gate closed: no fade needed.
    private func settleStoppedPlatter() {
        let state = graph.mailbox.read()
        guard state.generation > 0, state.generation != loadGeneration else { return }
        let platter = state.platter
        guard platter.motorRate != 0 || platter.mode != .coupled || platter.rate != 0 else { return }
        guard let track = tracks.first(where: { $0.id == platter.timeline }) else { return }
        controller.load(
            frame: min(max(platter.playhead, 0), Double(track.frameCount)).rounded(.down), timeline: track.id,
            sourceSampleRate: track.sampleRate, motorOn: false)
    }

    /// A load or a jump while the engine only rests after a hand: it stops now, so that the target takes the stopped
    /// path and the next play waits for its window (a running engine would play the old record until the jump).
    private func endHandLinger() {
        guard handAwake, !isPlaying, pauseTask != nil, graph.engine.isRunning else { return }
        pauseTask?.cancel()
        pauseTask = nil
        handAwake = false
        graph.controls.setGate(open: false, snap: .toTarget)  // already closed by the rest
        if !configuration.manualRendering { graph.engine.pause() }
        outputVolume = 1
    }

    private func restAfterHand() -> Double {
        graph.controls.setGate(open: false, snap: .none)
        return max(configuration.handLingerSeconds, 0.06)  // at least the gate's fade
    }

    private func stopAfterHand() {
        handAwake = false
        if !configuration.manualRendering { graph.engine.pause() }
        outputVolume = 1
    }

    /// Switches the motor off (brake curve, pitch falls), then closes the gate and pauses the engine.
    public func pause() {
        userDecided()  // one still under way must not undo this pause when it ends
        handAwake = false
        controller.setMotor(on: false)
        isPlaying = false
        startWhenReady = false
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
            self.outputVolume = 1  // paused during the sleep timer's fade
        }
    }

    /// Stops at once: no audible motor brake, the 20 ms gate fade, then the engine pauses and the output volume goes
    /// back to 1. Headphones unplugged (SPEC 7.5) and the sleep timer, whose fade already reached silence. A deck
    /// silenced by an interruption (a call) does not start again when it ends.
    public func pauseAtOnce() {
        userDecided()
        handAwake = false
        controller.setMotor(on: false)
        isPlaying = false
        startWhenReady = false
        pauseTask?.cancel()
        graph.controls.setGate(open: false, snap: .none)
        pauseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            if !self.configuration.manualRendering { self.graph.engine.pause() }
            self.outputVolume = 1
        }
    }

    /// Volume after the whole render path, limiter included (the main mixer's), 0...1, for a slow fade from the main
    /// actor. At 1, its value at rest, the signal is untouched. `play()` and a completed pause set it back to 1. An output
    /// capture follows it.
    public var outputVolume: Float {
        get { graph.engine.mainMixerNode.outputVolume }
        set {
            let volume: Float = newValue.isFinite ? min(max(newValue, 0), 1) : 1
            if graph.engine.mainMixerNode.outputVolume != volume { graph.engine.mainMixerNode.outputVolume = volume }
            graph.capture?.follow(volume: volume)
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
    /// While a session is being activated: the last one read, because the system may answer only when that ends.
    public var routeInfo: AudioRouteInfo {
        if sessionTask != nil {
            return lastRoute ?? AudioRouteInfo(preferredIOBufferDuration: preferredIOBuffer, sampleRate: graph.sampleRate)
        }
        let route: AudioRouteInfo = readRoute()
        lastRoute = route
        return route
    }

    private func readRoute() -> AudioRouteInfo {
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
        // The session may answer nobody while it is being activated: the main actor would wait after all.
        ioBufferWaits = sessionTask != nil
        guard !ioBufferWaits else { return }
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

    /// Starts `AVAudioEngine` now (also required before `renderOffline`), whether or not the latest target's window
    /// is decoded: the app starts through `play()`, which waits for it.
    public func start() throws {
        let began: Double = ProcessInfo.processInfo.systemUptime
        graph.engine.prepare()
        graph.installMissingTap()
        try graph.engine.start()
        startTimings.start = ProcessInfo.processInfo.systemUptime - began
        startTimings.wait = startAsked.map { (asked: Double) -> Double in max(began - asked, 0) } ?? 0
        startAsked = nil
        record(.start)
        settledLoadPending = false
        // A target asked for while stopped is reached now: judge the events then.
        if appTarget != nil { recheckWhenTargetSettles() }
        // A hold that went dormant while stopped is watched again, with the running deadline from now.
        if held != nil {
            held?.asked = ProcessInfo.processInfo.systemUptime
            resolveHold()
        }
    }

    // MARK: EQ

    /// Gains in dB per band of `EQPreset.bandFrequencies` (missing bands are 0) and preamp in dB, each clamped to
    /// +-24. All zero = real bypass: the output is bit-identical once the 20 ms fade has ended. Cheap enough for
    /// every step of a slider drag: it never waits and the last call always wins, also on a stopped engine. The
    /// setting survives a change of the engine's sample rate.
    public func setEQ(gains: [Float], preamp: Float) {
        graph.setEqualizer(gains: gains, preamp: preamp)
    }

    /// The current setting does nothing, so the EQ is out of the path (also when every band with a gain is out of
    /// reach at the engine's sample rate).
    public var isEQBypassed: Bool { graph.isEqualizerBypassed }

    /// "Analogico" (ADR 0067): the sound of a record player. Off, as at the start, the output is bit-identical once the 50 ms
    /// ramp has ended. It survives a change of the engine's sample rate.
    public var isAnalog: Bool {
        get { graph.analog.isOn }
        set { graph.analog.set(newValue) }
    }

    // MARK: Crossfade (ADR 0040)

    /// Length of the crossfade between tracks, seconds; 0 = off (gapless). See `setCrossfade(seconds:)`.
    public private(set) var crossfadeSeconds: Double = 0

    /// Sets the crossfade, clamped to 0...12 s (a non-finite value is 0). Every change the platter makes by itself
    /// fades, except a repeat-one restart and the end of the queue; a fade lasts at most half of either track. Its
    /// position belongs to the platter: a scratch moves both tracks, going back rewinds it. `onTrackChange` comes in
    /// the middle, so the new track is reported at about half the length.
    ///
    /// Effective at once for the track that is playing, unless the platter is already past the new start (that change
    /// stays gapless) or a fade is in progress (it keeps its length). Works on a stopped engine and survives a change
    /// of the engine's sample rate.
    public func setCrossfade(seconds: Double) {
        let value: Double = seconds.isFinite ? min(max(seconds, 0), 12) : 0
        crossfadeSeconds = value
        graph.exchange.setCrossfade(seconds: value)
    }

    // MARK: Diagnostics

    public var statistics: RenderStatistics {
        let controls = graph.controls
        let starved = graph.mailbox.read().starvedFrames
        if starved < starvedBaseline { starvedBaseline = 0 }  // a new render state started from 0
        let limiterGain = Double(bitPattern: controls.minimumLimiterGainBits.load(ordering: .relaxed))
        let reduction: Double = limiterGain > 0 && limiterGain < 1 ? -20 * log10(limiterGain) : 0
        return RenderStatistics(
            callbacks: controls.callbacks.load(ordering: .relaxed),
            maximumCallbackSeconds: Double(controls.maximumTicks.load(ordering: .relaxed)) * graph.secondsPerTick,
            bufferSecondsAtMaximum: Double(controls.framesAtMaximum.load(ordering: .relaxed)) / graph.sampleRate,
            lateCallbacks: controls.lateCallbacks.load(ordering: .relaxed),
            lastBufferFrames: Int(controls.lastFrames.load(ordering: .relaxed)),
            starvedFrames: starved &- starvedBaseline,
            limitedFrames: controls.limitedFrames.load(ordering: .relaxed),
            maximumReductionDB: reduction,
            fadesCompleted: controls.fadesCompleted.load(ordering: .relaxed),
            fadesSkipped: controls.fadesSkipped.load(ordering: .relaxed),
            fadesAbandoned: controls.fadesAbandoned.load(ordering: .relaxed))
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
    /// Decoded audio in memory now, bytes: a 60 s window is about 21 MB; windows nobody uses are given back.
    public var decodedAudioBytes: Int { graph.exchange.pool.bytesHeld }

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
            // Synchronous feeding: a held jump goes before the block that follows its window's publication.
            if configuration.synchronousFeeding { resolveHold() }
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
            if configuration.synchronousFeeding {
                checkTrackEvents()
                checkStarved()
            }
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
        graph.installTap()  // a capture's tap follows the new format
        if handAwake && !isPlaying && !graph.engine.isRunning {
            // Waking the engine can change the hardware (the session's activation): start again, the gate as it was.
            graph.exchange.forceAcknowledge()
            do {
                try start()
            } catch {
                lastError = "hand restart \((error as NSError).code)"
                handAwake = false
                pauseTask?.cancel()
            }
        }
        // While the session is being activated the start comes by itself (`takeSession`).
        if isPlaying && !graph.engine.isRunning && sessionTask == nil {
            graph.exchange.forceAcknowledge()
            // The last callback before the stop may have left the gate open: fade back in.
            graph.controls.setGate(open: true, snap: .fromSilence)
            if held != nil {
                // A target asked for meanwhile has no PCM yet: start once it has, as `play()` does.
                if !startWhenReady { held?.asked = ProcessInfo.processInfo.systemUptime }
                startWhenReady = true
                scheduleHoldCheck()
            } else {
                do {
                    try start()
                } catch {
                    lastError = "restart \((error as NSError).code)"
                }
            }
        }
        onStateChange?()
    }

    /// The system already silenced the engine: settle the deck as paused, gate closed.
    func interruptionBegan() {
        outputTask?.cancel()
        interruption.began(wasPlaying: isPlaying, output: interruptionOutput())
        pauseTask?.cancel()
        handAwake = false
        startWhenReady = false
        controller.setMotor(on: false)
        graph.controls.setGate(open: false, snap: .toTarget)
        isPlaying = false
    }

    /// Plays again if the music was playing when the interruption began, the user has not decided otherwise meanwhile, and
    /// it would not pass from headphones to the phone's speaker. That last point may take a moment (`watchOutput`):
    /// `isPlaying` stays false until the music really starts.
    func interruptionEnded(shouldResume: Bool) {
        switch interruption.ended(shouldResume: shouldResume, output: interruptionOutput()) {
        case .resume: playAfterInterruption()
        case .recheck: watchOutput()
        case .stay: break
        }
    }

    private func playAfterInterruption() {
        if !graph.engine.isRunning { graph.exchange.forceAcknowledge() }
        do {
            try play()
        } catch {
            lastError = "resume \((error as NSError).code)"
        }
    }

    /// The headphones of before are not there, or not yet: looks again until `InterruptionResume` has an answer.
    private func watchOutput() {
        outputTask?.cancel()
        let ended: ContinuousClock.Instant = ContinuousClock.now  // it also counts the time the app is suspended
        // Nothing sounds yet: with the screen locked the app could be suspended before the answer. The task below owns the
        // grace, so each way out of it (an answer, a cancel, the engine gone) gives it back.
        let grace = BackgroundGrace()
        grace.begin("sonance-resume")
        outputTask = Task { @MainActor [weak self] in
            defer { grace.end() }
            while true {
                try? await Task.sleep(for: InterruptionResume.recheckInterval)
                guard let self, !Task.isCancelled else { return }
                let elapsed: Duration = ended.duration(to: ContinuousClock.now)
                switch self.interruption.recheck(output: self.interruptionOutput(), elapsed: elapsed) {
                case .recheck: continue
                case .stay: return
                case .resume:
                    self.playAfterInterruption()
                    self.onStateChange?()
                    return
                }
            }
        }
    }

    /// The music was paused or started on purpose: no interruption changes that any more.
    private func userDecided() {
        interruption.userDecided()
        outputTask?.cancel()
    }

    /// The port itself, not `AudioOutputKind`: there the receiver, where a call may leave the route, is one of the "other".
    /// Unknown while the session is being activated (see `routeInfo`) and where the engine has no session of its own.
    private func interruptionOutput() -> InterruptionResume.Output {
        if let output: InterruptionResume.Output = outputForTests { return output }
        #if os(iOS)
        if configuration.managesAudioSession && !configuration.manualRendering && sessionTask == nil {
            let outputs: [AVAudioSessionPortDescription] = AVAudioSession.sharedInstance().currentRoute.outputs
            guard let port: AVAudioSession.Port = outputs.first?.portType else { return .unknown }
            return port == .builtInSpeaker || port == .builtInReceiver ? .builtIn : .external
        }
        #endif
        return .unknown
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
            interruptionBegan()
        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            interruptionEnded(shouldResume: shouldResume)
        }
        onStateChange?()
    }

    private func handleRouteChange(reason: UInt) {
        routeChanges += 1
        // Headphones unplugged: stop at once (SPEC 7.5). Not `pause()`: its audible motor brake
        // would play on the speaker. Motor off, the 20 ms gate fade, then the engine pauses.
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue && isPlaying {
            pauseAtOnce()
            onStateChange?()
        } else if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            handStopped()  // a scratch on a paused record must not jump to the speaker either
        }
    }
    #endif
}

// MARK: Output capture (ADR 0070)

extension PlaybackEngine {
    /// Gives out the finished sound: kernel, equalizer, "Analogico", limiter and gate are in it, and `outputVolume` too. One
    /// capture at a time: a second call ends the first one. It starts on a running or a stopped engine and lasts until
    /// `stopOutputCapture()`, through pauses, loads, changes of output and of sample rate (`OutputCapture.generation`).
    ///
    /// `silencesLocalOutput` makes the phone silent meanwhile, with `.renderRing` only. With `.mixerTap` it does nothing and
    /// the phone stays audible: the tap is the last place before the output, so whatever silenced the phone before it would
    /// silence the tap too, and a second mixer after it would have to follow every change of the output by hand.
    public func startOutputCapture(_ source: OutputCaptureSource, silencesLocalOutput: Bool) -> OutputCapture {
        graph.startCapture(source, silencing: silencesLocalOutput)
    }

    /// The phone sounds again and the render thread copies nothing any more. The capture given out reads no more frames.
    public func stopOutputCapture() {
        graph.stopCapture()
    }
}

extension PlaybackEngine.Track {
    /// The decoder's view of the track.
    fileprivate var feederEntry: PCMFeeder.Entry {
        PCMFeeder.Entry(
            id: id, url: url, sampleRate: sampleRate, startFrame: startFrame, cutEnd: endIsCut ? frameCount : nil,
            frameCount: frameCount, channels: channelCount, gain: gain)
    }
}
