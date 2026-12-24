import Foundation

/// Outcome of one self-test check (slice 5.4). A check without enough samples is never a pass.
public enum SelfTestVerdict: String, Sendable, Equatable {
    case pass
    case fail
    case notMeasured

    /// Italian word of the report.
    public var label: String {
        switch self {
        case .pass: return "SUPERATO"
        case .fail: return "NON SUPERATO"
        case .notMeasured: return "NON MISURATO"
        }
    }
}

/// One line of the self-test's result: what, the measured value, the target, the verdict. No titles, no file names.
public struct SelfTestCheck: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let value: String
    public let target: String
    public let verdict: SelfTestVerdict

    public init(id: String, title: String, value: String, target: String, verdict: SelfTestVerdict) {
        self.id = id
        self.title = title
        self.value = value
        self.target = target
        self.verdict = verdict
    }

    public var line: String { "\(verdict.label) · \(title): \(value) (obiettivo \(target))" }
}

/// Frames of one measured window.
public struct SelfTestFrames: Sendable, Equatable {
    /// Frames shown + dropped.
    public var expected: Int
    public var dropped: Int
    /// Longest interval, seconds.
    public var longest: Double

    public init(expected: Int, dropped: Int, longest: Double) {
        self.expected = max(0, expected)
        self.dropped = max(0, dropped)
        self.longest = longest.isFinite ? max(0, longest) : 0
    }

    public var droppedFraction: Double { expected > 0 ? Double(dropped) / Double(expected) : 0 }
}

/// What the self-test measured; nil = that step did not run (cancelled, skipped, not possible).
public struct SelfTestMeasures: Sendable, Equatable {
    /// Audio engine over the automatic part.
    public struct Audio: Sendable, Equatable {
        public var callbacks: UInt64
        public var starvedFrames: UInt64
        public var lateCallbacks: UInt64
        public var maximumCallback: Double
        public var bufferAtMaximum: Double

        public init(
            callbacks: UInt64, starvedFrames: UInt64, lateCallbacks: UInt64, maximumCallback: Double,
            bufferAtMaximum: Double
        ) {
            self.callbacks = callbacks
            self.starvedFrames = starvedFrames
            self.lateCallbacks = lateCallbacks
            self.maximumCallback = maximumCallback
            self.bufferAtMaximum = bufferAtMaximum
        }
    }

    public struct Fades: Sendable, Equatable {
        public var asked: Int
        public var completed: Int
        public var skipped: Int
        public var abandoned: Int

        public init(asked: Int, completed: Int, skipped: Int, abandoned: Int) {
            self.asked = asked
            self.completed = completed
            self.skipped = skipped
            self.abandoned = abandoned
        }
    }

    /// Finger scratch of the guided part.
    public struct Scratch: Sendable, Equatable {
        /// Touch batches with a latency sample.
        public var samples: Int
        /// Touch to the first rendered sample, p95, seconds.
        public var softwareP95: Double
        public var outputLatency: Double
        /// The route has a guaranteed latency (speaker or wire, not Bluetooth).
        public var guaranteedRoute: Bool
        /// Reductions and track changes during the test: all false positives.
        public var falsePositives: Int
        public var frames: SelfTestFrames

        public init(
            samples: Int, softwareP95: Double, outputLatency: Double, guaranteedRoute: Bool, falsePositives: Int,
            frames: SelfTestFrames
        ) {
            self.samples = samples
            self.softwareP95 = softwareP95
            self.outputLatency = outputLatency
            self.guaranteedRoute = guaranteedRoute
            self.falsePositives = falsePositives
            self.frames = frames
        }
    }

    /// A hand on a paused record (ADR 0044).
    public struct PausedScratch: Sendable, Equatable {
        /// The engine took the hand.
        public var answered: Bool
        /// From the touch to the started engine, seconds.
        public var wake: Double
        /// Audio travelled under the hand and what the hand's rotation asked for, seconds.
        public var moved: Double
        public var expected: Double
        /// Nothing started to play by itself.
        public var stayedPaused: Bool

        public init(answered: Bool, wake: Double, moved: Double, expected: Double, stayedPaused: Bool) {
            self.answered = answered
            self.wake = wake
            self.moved = moved
            self.expected = expected
            self.stayedPaused = stayedPaused
        }
    }

    /// The karaoke (ADR 0046), seconds.
    public struct Karaoke: Sendable, Equatable {
        /// Heard position minus the line's start, at each change of line.
        public var lineErrors: [Double]
        /// From the tap on a line to the music there.
        public var taps: [Double]

        public init(lineErrors: [Double], taps: [Double]) {
            self.lineErrors = lineErrors
            self.taps = taps
        }
    }

    public var karaoke: Karaoke?
    public var audio: Audio?
    /// Play to sound, seconds: the first play after the app's launch; the test's own first play when something had
    /// already played in this launch (it loads a new track on a stopped engine); the later ones, from a pause.
    public var coldPlay: Double?
    public var newTrackPlay: Double?
    public var warmPlays: [Double] = []
    public var fades: Fades?
    /// Open and close durations, seconds.
    public var opens: [Double] = []
    public var closes: [Double] = []
    public var transitionFrames: SelfTestFrames?
    public var simulatedScratchFrames: SelfTestFrames?
    public var pausedScratch: PausedScratch?
    public var simulatedDrags: Int = 0
    public var simulatedDragFrames: SelfTestFrames?
    public var scrollFrames: SelfTestFrames?
    /// Highest memory seen, bytes.
    public var peakMemory: UInt64?
    /// The process peak when the test started, bytes: an import before the test may have set it.
    public var launchPeakAtStart: UInt64?
    public var fingerScratch: Scratch?
    public var fingerDrags: Int = 0
    public var fingerDragFrames: SelfTestFrames?

    public init() {}

    /// One reading. The peak since the launch counts only once it has risen during the test: before that it belongs to
    /// something else.
    public mutating func noteMemory(now: UInt64, launchPeak: UInt64?) {
        var highest: UInt64 = max(peakMemory ?? 0, now)
        if let launchPeak: UInt64 = launchPeak, let before: UInt64 = launchPeakAtStart, launchPeak > before {
            highest = max(highest, launchPeak)
        }
        peakMemory = highest
    }
}

/// Thresholds of SPEC 12 / SPEC 19 and the verdicts (pure: tested on Linux).
public enum SelfTestRules {
    /// SPEC 19 #15: an open or a close.
    public static let transitionLimit: Double = 0.350
    /// SPEC 12: play to sound.
    public static let playLimit: Double = 0.100
    /// ADR 0043: the first play after a launch also starts the audio hardware (about 60 ms).
    public static let firstPlayLimit: Double = 0.150
    /// The record must be where the hand took it, within this many seconds of audio.
    public static let pausedScratchTolerance: Double = 0.15
    /// The active line against the music as heard, and a tap on a line.
    public static let karaokeLineLimit: Double = 0.150
    public static let karaokeTapLimit: Double = 0.100
    public static let minimumKaraokeLines: Int = 5
    public static let minimumKaraokeTaps: Int = 3
    /// ADR 0017 #4 (60 Hz device): software p95 and total with the output latency.
    public static let softwareLatencyLimit: Double = 0.017
    public static let totalLatencyLimit: Double = 0.032
    /// SPEC 12: under 1% of the frames dropped.
    public static let droppedLimit: Double = 0.01
    /// SPEC 12: about 200 MB.
    public static let memoryLimit: UInt64 = 200 * 1_048_576
    /// Fewer touch batches say nothing about a p95.
    public static let minimumTouchSamples: Int = 300
    /// Fewer drags say nothing about "0 dropped".
    public static let minimumDrags: Int = 30
    /// Ten seconds at 60 Hz for a scratch, about two for the others.
    public static let minimumScratchFrames: Int = 600
    public static let minimumFrames: Int = 100

    public static func checks(_ m: SelfTestMeasures) -> [SelfTestCheck] {
        var result: [SelfTestCheck] = []
        result.append(starved(m.audio))
        result.append(callback(m.audio))
        result.append(play(
            id: "play.cold", title: "Primo play dopo l'avvio", m.coldPlay.map { [$0] } ?? [], limit: firstPlayLimit,
            otherwise: m.newTrackPlay == nil ? nil : "qualcosa aveva già suonato"))
        result.append(play(
            id: "play.new", title: "Play di un brano nuovo", m.newTrackPlay.map { [$0] } ?? [], limit: playLimit,
            otherwise: m.coldPlay == nil ? nil : "era il primo play"))
        result.append(play(id: "play.warm", title: "Play dalla pausa", m.warmPlays, limit: playLimit))
        result.append(fades(m.fades))
        result.append(transition(id: "open", title: "Apertura del player", m.opens))
        result.append(transition(id: "close", title: "Chiusura del player", m.closes))
        result.append(frames(id: "transition.frames", title: "Frame nelle transizioni", m.transitionFrames))
        result.append(frames(
            id: "scratch.simulated", title: "Frame con scratch simulato", m.simulatedScratchFrames,
            minimum: minimumScratchFrames))
        result.append(pausedScratch(m.pausedScratch))
        result.append(karaoke(
            id: "karaoke.line", title: "Karaoke, riga attiva", m.karaoke?.lineErrors, limit: karaokeLineLimit,
            minimum: minimumKaraokeLines))
        result.append(karaoke(
            id: "karaoke.tap", title: "Karaoke, tocco su una riga", m.karaoke?.taps, limit: karaokeTapLimit,
            minimum: minimumKaraokeTaps))
        result.append(drags(
            id: "drag.simulated", title: "Mini-vinile, spostamenti simulati", count: m.simulatedDrags,
            m.simulatedDragFrames))
        result.append(frames(id: "scroll", title: "Scorrimento della libreria", m.scrollFrames))
        result.append(memory(m.peakMemory))
        result += fingerScratch(m.fingerScratch)
        result.append(drags(
            id: "drag.finger", title: "Mini-vinile, spostamenti col dito", count: m.fingerDrags, m.fingerDragFrames))
        return result
    }

    /// "12 superati · 1 non superato · 2 non misurati".
    public static func summary(_ checks: [SelfTestCheck]) -> String {
        func count(_ verdict: SelfTestVerdict) -> Int {
            checks.filter { (check: SelfTestCheck) -> Bool in check.verdict == verdict }.count
        }
        return "superati \(count(.pass)) · non superati \(count(.fail)) · non misurati \(count(.notMeasured))"
    }

    // MARK: Single checks

    private static func starved(_ audio: SelfTestMeasures.Audio?) -> SelfTestCheck {
        let title: String = "Motore audio, frame affamati"
        guard let audio, audio.callbacks > 0 else { return missing(id: "starved", title: title, target: "0") }
        return SelfTestCheck(
            id: "starved", title: title, value: "\(audio.starvedFrames) su \(audio.callbacks) callback", target: "0",
            verdict: audio.starvedFrames == 0 ? .pass : .fail)
    }

    private static func callback(_ audio: SelfTestMeasures.Audio?) -> SelfTestCheck {
        let title: String = "Motore audio, callback in ritardo"
        guard let audio, audio.callbacks > 0 else { return missing(id: "callback", title: title, target: "0") }
        let value: String = "\(audio.lateCallbacks) · max \(ms(audio.maximumCallback, digits: 2)) ms"
            + " su \(ms(audio.bufferAtMaximum, digits: 2)) ms"
        return SelfTestCheck(
            id: "callback", title: title, value: value, target: "0", verdict: audio.lateCallbacks == 0 ? .pass : .fail)
    }

    /// `otherwise`: why there is no sample, when that is known.
    private static func play(
        id: String, title: String, _ samples: [Double], limit: Double, otherwise: String? = nil
    ) -> SelfTestCheck {
        let target: String = "<= \(ms(limit, digits: 0)) ms"
        guard let worst: Double = samples.max() else {
            return missing(id: id, title: title, target: target, reason: otherwise)
        }
        return SelfTestCheck(
            id: id, title: title, value: "max \(ms(worst)) ms (n \(samples.count))", target: target,
            verdict: worst <= limit ? .pass : .fail)
    }

    private static func pausedScratch(_ scratch: SelfTestMeasures.PausedScratch?) -> SelfTestCheck {
        let id: String = "scratch.paused"
        let title: String = "Scratch a disco in pausa"
        let target: String = "segue la mano, resta in pausa"
        guard let scratch else { return missing(id: id, title: title, target: target) }
        guard scratch.answered else {
            return SelfTestCheck(
                id: id, title: title, value: "il motore non ha risposto alla mano", target: target, verdict: .fail)
        }
        let follows: Bool = abs(scratch.moved - scratch.expected) <= pausedScratchTolerance
        let value: String = "audio mosso \(String(format: "%.2f", scratch.moved)) s su"
            + " \(String(format: "%.2f", scratch.expected)), risveglio \(ms(scratch.wake, digits: 0)) ms"
            + (scratch.stayedPaused ? "" : ", la musica è partita da sola")
        return SelfTestCheck(
            id: id, title: title, value: value, target: target,
            verdict: follows && scratch.stayedPaused ? .pass : .fail)
    }

    /// The worst sample, early or late.
    private static func karaoke(
        id: String, title: String, _ samples: [Double]?, limit: Double, minimum: Int
    ) -> SelfTestCheck {
        let target: String = "<= \(ms(limit, digits: 0)) ms"
        let sizes: [Double] = (samples ?? []).map { (value: Double) -> Double in abs(value) }
        guard let worst: Double = sizes.max() else { return missing(id: id, title: title, target: target) }
        return SelfTestCheck(
            id: id, title: title, value: "max \(ms(worst)) ms (n \(sizes.count))", target: target,
            verdict: sizes.count < minimum ? .notMeasured : (worst <= limit ? .pass : .fail))
    }

    private static func fades(_ fades: SelfTestMeasures.Fades?) -> SelfTestCheck {
        let title: String = "Dissolvenze"
        let target: String = "tutte complete"
        guard let fades, fades.asked > 0 else { return missing(id: "fades", title: title, target: target) }
        let good: Bool = fades.completed >= fades.asked && fades.skipped == 0 && fades.abandoned == 0
        return SelfTestCheck(
            id: "fades", title: title,
            value: "\(fades.completed) su \(fades.asked), saltate \(fades.skipped), interrotte \(fades.abandoned)",
            target: target, verdict: good ? .pass : .fail)
    }

    private static func transition(id: String, title: String, _ samples: [Double]) -> SelfTestCheck {
        let target: String = "p95 <= \(ms(transitionLimit, digits: 0)) ms"
        guard let p95: Double = percentile95(samples), let worst: Double = samples.max() else {
            return missing(id: id, title: title, target: target)
        }
        return SelfTestCheck(
            id: id, title: title, value: "p95 \(ms(p95)) ms, max \(ms(worst)) ms (n \(samples.count))", target: target,
            verdict: p95 <= transitionLimit ? .pass : .fail)
    }

    private static func frames(
        id: String, title: String, _ frames: SelfTestFrames?, minimum: Int = SelfTestRules.minimumFrames
    ) -> SelfTestCheck {
        let target: String = "< 1% persi"
        guard let frames, frames.expected > 0 else { return missing(id: id, title: title, target: target) }
        guard frames.expected >= minimum else {
            return SelfTestCheck(
                id: id, title: title, value: "campione piccolo: \(text(frames))", target: target, verdict: .notMeasured)
        }
        return SelfTestCheck(
            id: id, title: title, value: text(frames), target: target,
            verdict: frames.droppedFraction < droppedLimit ? .pass : .fail)
    }

    /// SPEC 19 #15 asks for 0; SPEC 12 for under 1%: the text says which of the two holds.
    private static func drags(id: String, title: String, count: Int, _ frames: SelfTestFrames?) -> SelfTestCheck {
        let target: String = "0 persi"
        guard let frames, count > 0, frames.expected > 0 else { return missing(id: id, title: title, target: target) }
        guard count >= minimumDrags else {
            return SelfTestCheck(
                id: id, title: title, value: "solo \(count) spostamenti su \(minimumDrags): \(text(frames))",
                target: target, verdict: .notMeasured)
        }
        let within: String = frames.dropped > 0 && frames.droppedFraction < droppedLimit ? ", sotto l'1%" : ""
        return SelfTestCheck(
            id: id, title: title, value: "n \(count), \(text(frames))\(within)", target: target,
            verdict: frames.dropped == 0 ? .pass : .fail)
    }

    private static func memory(_ peak: UInt64?) -> SelfTestCheck {
        let target: String = "<= \(memoryLimit / 1_048_576) MB"
        guard let peak else { return missing(id: "memory", title: "Memoria massima", target: target) }
        return SelfTestCheck(
            id: "memory", title: "Memoria massima", value: "\(peak / 1_048_576) MB", target: target,
            verdict: peak <= memoryLimit ? .pass : .fail)
    }

    private static func fingerScratch(_ scratch: SelfTestMeasures.Scratch?) -> [SelfTestCheck] {
        let softwareTitle: String = "Tocco -> audio, parte software"
        let totalTitle: String = "Tocco -> audio, totale"
        let falseTitle: String = "Gesti involontari in 60 s di scratch"
        let framesTitle: String = "Frame in 60 s di scratch"
        let softwareTarget: String = "p95 <= \(ms(softwareLatencyLimit, digits: 0)) ms"
        let totalTarget: String = "<= \(ms(totalLatencyLimit, digits: 0)) ms"
        guard let scratch else {
            return [
                missing(id: "latency.software", title: softwareTitle, target: softwareTarget),
                missing(id: "latency.total", title: totalTitle, target: totalTarget),
                missing(id: "scratch.false", title: falseTitle, target: "0"),
                missing(id: "scratch.finger", title: framesTitle, target: "< 1% persi"),
            ]
        }
        let enough: Bool = scratch.samples >= minimumTouchSamples
        let total: Double = scratch.softwareP95 + scratch.outputLatency
        let count: String = "n \(scratch.samples)"
        let software = SelfTestCheck(
            id: "latency.software", title: softwareTitle, value: "\(ms(scratch.softwareP95)) ms (\(count))",
            target: softwareTarget,
            verdict: enough ? (scratch.softwareP95 <= softwareLatencyLimit ? .pass : .fail) : .notMeasured)
        let route: String = scratch.guaranteedRoute ? "" : ", uscita senza garanzia (Bluetooth o AirPlay)"
        let whole = SelfTestCheck(
            id: "latency.total", title: totalTitle,
            value: "\(ms(total)) ms, di cui uscita \(ms(scratch.outputLatency)) ms\(route)", target: totalTarget,
            verdict: enough && scratch.guaranteedRoute ? (total <= totalLatencyLimit ? .pass : .fail) : .notMeasured)
        // Without enough scratching, "no accidental gesture" proves nothing; one accidental gesture always counts.
        let accidental: SelfTestVerdict = scratch.falsePositives > 0 ? .fail : (enough ? .pass : .notMeasured)
        let involuntary = SelfTestCheck(
            id: "scratch.false", title: falseTitle, value: "\(scratch.falsePositives)", target: "0",
            verdict: accidental)
        let pacing: SelfTestCheck = frames(
            id: "scratch.finger", title: framesTitle, scratch.frames, minimum: minimumScratchFrames)
        return [software, whole, involuntary, pacing]
    }

    // MARK: Helpers

    private static func missing(id: String, title: String, target: String, reason: String? = nil) -> SelfTestCheck {
        SelfTestCheck(
            id: id, title: title, value: reason ?? "nessuna misura", target: target, verdict: .notMeasured)
    }

    /// Nearest rank.
    static func percentile95(_ samples: [Double]) -> Double? {
        guard !samples.isEmpty else { return nil }
        let sorted: [Double] = samples.sorted()
        let rank: Int = Int((0.95 * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank - 1, 0), sorted.count - 1)]
    }

    private static func text(_ frames: SelfTestFrames) -> String {
        let percent: String = String(format: "%.2f", frames.droppedFraction * 100)
        return "persi \(frames.dropped)/\(frames.expected) (\(percent)%), max \(ms(frames.longest)) ms"
    }

    private static func ms(_ seconds: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", seconds * 1_000)
    }
}
