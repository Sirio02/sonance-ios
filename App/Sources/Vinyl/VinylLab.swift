import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore

/// State of the S0.3a vinyl screen: dials, gesture counters, the 60 s false-positive test and the
/// measurements shown in the HUD and the Diagnostics report. Main thread only.
///
/// Per-touch and per-frame statistics are `@ObservationIgnored`, so writing them never invalidates
/// SwiftUI; the HUD polls them at 4 Hz.
@MainActor
@Observable
final class VinylLab {
    enum GestureKind {
        case reduction
        case trackChange
    }

    struct TestCounts: Equatable {
        var reductions = 0
        var trackChanges = 0
        var taps = 0
        var grabs = 0
    }

    private(set) var reductionGestures = 0
    private(set) var trackChangeGestures = 0
    private(set) var reductionButtons = 0
    private(set) var trackChangeButtons = 0
    private(set) var discTaps = 0
    private(set) var flashMessage: String?
    private(set) var testStartedAt: Date?
    private(set) var testCounts = TestCounts()
    private(set) var lastTestResult = "mai eseguito"
    /// Written by the disc view during layout: not observed (no SwiftUI update from a view update).
    @ObservationIgnored private(set) var pressingSummary = "non ancora disegnato"
    /// Session counters of the disc texture (`DiscModel` writes them; report only).
    @ObservationIgnored var pressingCounters = DiscPressingCounters()

    @ObservationIgnored private(set) var engine: PlaybackEngine?
    @ObservationIgnored private weak var player: PlayerModel?
    /// The dials were applied once (the player was opened): a later engine gets them too.
    @ObservationIgnored private var dialsActive = false
    @ObservationIgnored private(set) var dials = VinylDials()
    @ObservationIgnored var touchStatistics = TouchStatistics()
    /// Session frame pacing (reset only by "Reset misure").
    @ObservationIgnored private(set) var framePacing = FramePacing()
    /// Frame pacing of the 60 s test window only (reset when a test starts, frozen when it ends).
    @ObservationIgnored private(set) var testPacing = FramePacing(maximumGap: .infinity)
    @ObservationIgnored private var testPacingActive = false
    /// Session frames with the hand on the disc or the disc settling after it (slice 5.4: the whole session does not
    /// tell whether scratching drops frames, SPEC 12).
    @ObservationIgnored private(set) var scratchPacing = FramePacing()
    /// The self-test drives the disc: its frames go to `simulatedPacing` and its grabs are not counted.
    @ObservationIgnored var isSimulating = false {
        didSet {
            guard isSimulating != oldValue else { return }
            frameSequenceBroken()
            if isSimulating { simulatedPacing.reset() }
        }
    }
    @ObservationIgnored private(set) var simulatedPacing = FramePacing(maximumGap: .infinity)
    /// The player's disc, for the self-test's simulated scratch (the last one shown).
    @ObservationIgnored weak var simulatedTouchTarget: (any SimulatedTouchTarget)?
    /// Times the hand engaged (begin), and those not sent because the motor was off.
    @ObservationIgnored private(set) var grabs = 0
    @ObservationIgnored private(set) var grabsNotSent = 0
    /// Hands that woke the engine on a paused record (ADR 0044): how many, the latest and the longest wait on the main
    /// actor (seconds), and the touches the engine refused (another app plays, no decoded audio yet).
    @ObservationIgnored private(set) var handWakes = 0
    @ObservationIgnored private(set) var lastHandWake: Double?
    @ObservationIgnored private(set) var longestHandWake: Double = 0
    @ObservationIgnored private(set) var handRefusals = 0
    @ObservationIgnored private var route: AudioRouteInfo?
    @ObservationIgnored private var routeReadAt: Double = -10
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var testTask: Task<Void, Never>?

    static let testDuration = 60

    init() {}

    // MARK: Engine and dials

    /// Called when the player screen becomes active: takes the player's engine (nil until the first play; the
    /// player reports its creation through `onEngineCreated`) and applies the dials.
    func attach(player: PlayerModel) {
        attachEngine(player: player)
        dialsActive = true
        route = nil
        apply(dials)
        DiagLog.log("vinyl: screen open engine=\(engine == nil ? "none" : "ok")")
    }

    /// Shell launch: follows the player's engine so the mini-vinyl can read the audio angle. Applies no
    /// dials: `VinylScreen` applies them (`attach` + `apply`) on the rising edge of `hooks.isActive`, i.e. at the end of
    /// EVERY open transition; an engine created later (first play) gets them at once if they were applied before. The IO
    /// buffer belongs to the player (`foregroundIOBuffer`, ADR 0043). Without an engine the disc
    /// stays still.
    func attachEngine(player: PlayerModel) {
        guard self.player !== player else { return }
        self.player = player
        engine = player.engine
        player.onEngineCreated = { [weak self] (created: PlaybackEngine) in self?.engineCreated(created) }
        DiagLog.log("vinyl: engine for the mini-vinyl \(engine == nil ? "none" : "ok")")
    }

    private func engineCreated(_ created: PlaybackEngine) {
        engine = created
        route = nil
        if dialsActive { apply(dials) }
        DiagLog.log("vinyl: engine created")
    }

    func apply(_ newDials: VinylDials) {
        let changed = newDials != dials
        dials = newDials
        guard let engine else { return }
        engine.setHandTuning(
            lead: newDials.handLead, flickThreshold: newDials.flickThreshold,
            flickDeceleration: newDials.flickDeceleration)
        engine.setReleaseTime(newDials.releaseTime)
        player?.foregroundIOBuffer = newDials.ioBuffer.seconds  // the player gives it up in the background (ADR 0043)
        route = nil
        if changed { DiagLog.log("vinyl: dials \(newDials.summary)") }
    }

    /// Output latency of the current route, re-read at most once per second (display-link use).
    func outputLatency(now: Double) -> Double {
        currentRoute(now: now)?.outputLatency ?? 0
    }

    private func currentRoute(now: Double) -> AudioRouteInfo? {
        if route == nil || now - routeReadAt > 1 {
            route = engine?.routeInfo
            routeReadAt = now
        }
        return route
    }

    // MARK: Gestures

    func togglePlayback() {
        player?.toggle()
    }

    /// Accessibility: seek inside the current track.
    func skip(by seconds: Double) {
        guard let engine else { return }
        engine.seek(toSeconds: engine.currentTime + seconds)
    }

    func discTapped() {
        discTaps += 1
        if isTestRunning { testCounts.taps += 1 }
        togglePlayback()
    }

    /// The paused record may sound under a hand (ADR 0044).
    var acceptsHand: Bool { player?.acceptsHand ?? false }

    /// `seconds`: how long the engine took to start under the hand; nil = it was refused.
    func handWoke(seconds: Double?) {
        guard let seconds else {
            handRefusals += 1
            return
        }
        player?.playLatency.hardwareStarted()
        handWakes += 1
        lastHandWake = seconds
        longestHandWake = max(longestHandWake, seconds)
    }

    func handGrabbed(sent: Bool) {
        guard !isSimulating else { return }
        grabs += 1
        if !sent { grabsNotSent += 1 }
        if isTestRunning { testCounts.grabs += 1 }
    }

    /// A reduction or track change, from its gesture zone or from its button: counted (the player screen acts on
    /// it). Only gestures count as false positives in the test; the flash shows only during the test.
    func register(_ kind: GestureKind, fromButton: Bool) {
        switch kind {
        case .reduction:
            if fromButton { reductionButtons += 1 } else { reductionGestures += 1 }
            if isTestRunning && !fromButton { testCounts.reductions += 1 }
            if isTestRunning { flash(fromButton ? "Riduzione (pulsante)" : "Riduzione") }
        case .trackChange:
            if fromButton { trackChangeButtons += 1 } else { trackChangeGestures += 1 }
            if isTestRunning && !fromButton { testCounts.trackChanges += 1 }
            if isTestRunning { flash(fromButton ? "Cambio brano (pulsante)" : "Cambio brano") }
        }
    }

    private func flash(_ message: String) {
        flashMessage = message
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.flashMessage = nil
        }
    }

    /// A pressing was applied: `source` and `mode` by name (never titles or file names), `renderMilliseconds` off
    /// the main thread (cover decode, palette, label, texture), `applyMilliseconds` on the main actor (layer
    /// contents swap on every disc surface). `cached`: the texture came from `DiscModel`'s cache (rendered earlier
    /// or ahead, nothing re-rendered). `faded`: the surfaces cross-fade to it.
    func setPressing(
        _ palette: PressingPalette, source: PressingSource, mode: PressingMode, pixels: Int,
        renderMilliseconds: Double, applyMilliseconds: Double, imageMissing: Bool, cached: Bool, faded: Bool
    ) {
        var text = "sorgente \(Self.sourceLabel(source)) · modo \(Self.modeLabel(mode)) · "
        if palette.kind == .classicBlack {
            text += "vinile nero classico"
        } else {
            text += String(
                format: "vinile L %.2f C %.3f h %.0f°", palette.disc.l, palette.disc.c, palette.disc.hueDegrees)
        }
        text += " · texture \(pixels) px · render in background \(String(format: "%.0f", renderMilliseconds)) ms"
            + " · applicata sul main \(String(format: "%.2f", applyMilliseconds)) ms"
        if cached { text += " · dalla cache" }
        if faded { text += " · sfumata" }
        if imageMissing { text += " · TEXTURE NON CREATA (resta la precedente)" }
        pressingSummary = text
        DiagLog.log("vinyl: pressing \(text)")
    }

    /// Italian name of a pressing source for the report (the raw value in brackets, for searching logs).
    static func sourceLabel(_ source: PressingSource) -> String {
        let name: String
        switch source {
        case .cover: name = "copertina"
        case .coverLowChroma: name = "copertina croma bassa"
        case .noCover: name = "senza copertina"
        case .brand: name = "marca"
        case .classicBlack: name = "nero classico"
        case .fixed: name = "fisso"
        case .lab: name = "laboratorio"
        }
        return "\(name) (\(source.rawValue))"
    }

    static func modeLabel(_ mode: PressingMode) -> String {
        switch mode {
        case .cover: return "dalla copertina"
        case .classicBlack: return "nero classico"
        case .fixed(let tint): return "colore fisso \(tint.rawValue)"
        }
    }

    /// The pressing counters line of the report.
    private var pressingCountersLine: String {
        let counters = pressingCounters
        return "pressing contatori: cache hit \(counters.cacheHits) / miss \(counters.cacheMisses)"
            + " · preparati \(counters.preparedRenders) (usati \(counters.preparedUsed))"
            + " · sfumature \(counters.fades) (interrotte \(counters.fadesInterrupted))"
            + " · copertine non decodificate \(counters.coverDecodeFailures)"
            + " · render max \(String(format: "%.0f", counters.renderMaxMilliseconds)) ms"
            + " · main max \(String(format: "%.2f", counters.applyMaxMilliseconds)) ms"
    }

    /// Display-link frame (main thread): session pacing always, scratch pacing while `scratching`, test pacing during
    /// the 60 s test.
    func recordFrame(timestamp: Double, targetTimestamp: Double, scratching: Bool) {
        if isSimulating {
            if scratching {
                simulatedPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
            } else {
                simulatedPacing.breakSequence()
            }
            return
        }
        if scratching {
            scratchPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        } else {
            scratchPacing.breakSequence()
        }
        framePacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        if testPacingActive {
            testPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
    }

    /// The display link stopped for a while (player collapsed, app not active): the time without frames is no dropped
    /// frame. Until slice 5.4 a pause under 0.5 s was counted as one long interval.
    func frameSequenceBroken() {
        framePacing.breakSequence()
        testPacing.breakSequence()
        scratchPacing.breakSequence()
        simulatedPacing.breakSequence()
    }

    // MARK: 60 s test

    var isTestRunning: Bool { testStartedAt != nil }

    /// Seconds left in the running test.
    var testRemaining: Int? {
        guard let start = testStartedAt else { return nil }
        return max(0, Self.testDuration - Int(Date.now.timeIntervalSince(start)))
    }

    func startTest() {
        guard testStartedAt == nil else { return }
        testCounts = TestCounts()
        // Latency and touch statistics restart for the test; the session frame pacing does not
        // (the test window has its own counters).
        engine?.resetLatencyStatistics()
        touchStatistics.reset()
        grabs = 0
        grabsNotSent = 0
        testPacing.reset()
        testPacingActive = true
        testStartedAt = .now
        DiagLog.log("vinyl: test 60 s start")
        testTask?.cancel()
        testTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.testDuration))
            guard !Task.isCancelled else { return }
            self?.finishTest()
        }
    }

    /// Ends a running test early without a result (the self-test was cancelled).
    func cancelTest() {
        guard testStartedAt != nil else { return }
        testTask?.cancel()
        testStartedAt = nil
        testPacingActive = false
        DiagLog.log("vinyl: test 60 s cancelled")
    }

    private func finishTest() {
        guard testStartedAt != nil else { return }
        testStartedAt = nil
        testPacingActive = false
        let counts = testCounts
        let pass = counts.reductions == 0 && counts.trackChanges == 0
        var latency = "latenza: nessun campione"
        if let stats = engine?.latencyStatistics {
            // The verdict needs real present samples: drained markers alone prove nothing.
            if stats.presentCount > 0 {
                // ADR 0017 (60 Hz device): present p95 <= 17 ms.
                let verdict = stats.presentP95 <= 0.017 ? "<= 17 ms OK" : "OLTRE 17 ms"
                latency = "latenza p95 \(Self.ms(stats.presentP95)) ms (\(verdict), n \(stats.presentCount))"
            } else if stats.count > 0 {
                latency = "latenza n/d (nessun campione present su \(stats.count) batch)"
            }
        }
        let outcome = pass ? "PASS" : "FAIL"
        let time = Date.now.formatted(date: .omitted, time: .shortened)
        lastTestResult = "\(outcome) · riduzioni \(counts.reductions) · cambi brano \(counts.trackChanges)"
            + " · tap play/pausa \(counts.taps) · prese del disco \(counts.grabs) · \(latency)"
            + " · frame persi nel test \(Self.pacingText(testPacing)) · \(time)"
        DiagLog.log("vinyl: test 60 s \(lastTestResult)")
    }

    // MARK: Measurements

    func resetMeasurements() {
        engine?.resetLatencyStatistics()
        touchStatistics.reset()
        framePacing.reset()
        scratchPacing.reset()
        grabs = 0
        grabsNotSent = 0
    }

    /// Small monospaced HUD (polled at 4 Hz).
    var hudText: String {
        measurementLines(now: CACurrentMediaTime()).joined(separator: "\n")
    }

    /// One line per measurement group (HUD and report).
    private func measurementLines(now: Double) -> [String] {
        var lines: [String] = []
        let latency = engine?.latencyStatistics  // read once per refresh
        if let stats = latency, stats.count > 0 {
            var present = "n/d"
            if stats.presentCount > 0 {
                present = "\(Self.ms(stats.presentP50))/\(Self.ms(stats.presentP95))/\(Self.ms(stats.presentMax)) ms"
            }
            let drain = stats.drainCount > 0 ? "\(Self.ms(stats.drainP95)) ms" : "n/d"
            // Difference of the two medians: about one IO buffer if mHostTime is the output time
            // of the buffer, about 0 if it is the render time (API_NOTES, NOT CONFIRMED).
            var offset = "n/d"
            if stats.presentCount > 0 && stats.drainCount > 0 {
                offset = "\(Self.ms(stats.presentP50 - stats.drainP50)) ms"
            }
            lines.append(
                "LAT present \(present) (p50/p95/max) · drain p95 \(drain)"
                    + " · n \(stats.count) (pres \(stats.presentCount), drain \(stats.drainCount))"
                    + " · negativi \(stats.negativeCount) · present-drain p50 \(offset)")
        } else {
            lines.append("LAT nessun campione (scratch con il disco in riproduzione)")
        }
        if let route = currentRoute(now: now) {
            let preferred = route.preferredIOBufferDuration.map { Self.ms($0, digits: 2) } ?? "sistema"
            lines.append(
                "IO \(Self.ms(route.ioBufferDuration, digits: 2)) ms (pref \(preferred)) · outLat"
                    + " \(Self.ms(route.outputLatency)) ms · \(Int(route.sampleRate)) Hz")
            var total = "totale stimato n/d"
            if let stats = latency, stats.presentCount > 0 {
                total = "totale stimato \(Self.ms(stats.presentP95 + route.outputLatency)) ms (p95 + outLat)"
            }
            let warning = route.latencyGuaranteed ? "" : " · latenza non garantita"
            lines.append(total + " · uscita \(Self.outputLabel(route.output))\(warning)")
        } else {
            lines.append("IO motore non disponibile")
        }
        let touch = touchStatistics.summary
        let batch = "\(Self.ms(touch.batchIntervalP50))/\(Self.ms(touch.batchIntervalP95))"
        let rate = Self.number(touch.sampleRateHz, digits: 0)
        let age = "\(Self.ms(touch.ageP50))/\(Self.ms(touch.ageP95))/\(Self.ms(touch.ageMax))"
        let size = "\(Self.number(touch.batchSizeP50, digits: 0))/\(Self.number(touch.batchSizeMax, digits: 0))"
        lines.append("TOCCO batch \(batch) ms · coalesced \(rate) Hz · età \(age) ms · per batch \(size)")

        let fps = Self.number(framePacing.framesPerSecond, digits: 1)
        let recent = Self.ms(framePacing.maximumInterval)
        lines.append(
            "FPS \(fps) · sessione persi \(Self.pacingText(framePacing))"
                + " · frame max ultimi 240 \(recent) ms")
        if scratchPacing.frames > 0 {
            lines.append("FPS con la mano sul disco persi \(Self.pacingText(scratchPacing))")
        }
        if testPacingActive {
            lines.append("TEST frame persi nel test (in corso) \(Self.pacingText(testPacing))")
        } else if testPacing.frames > 0 {
            lines.append("TEST frame persi nel test (ultimo) \(Self.pacingText(testPacing))")
        }

        if let stats = latency {
            let callback = Self.ms(stats.scratchMaximumCallbackSeconds, digits: 2)
            let buffer = Self.ms(stats.scratchBufferSecondsAtMaximum, digits: 2)
            let droppedCommands = engine?.controller.droppedCommands ?? 0
            lines.append(
                "SCRATCH cb max \(callback) ms su \(buffer) ms · cb \(stats.scratchCallbacks)"
                    + " · comandi persi \(droppedCommands) · prese \(grabs) (non inviate \(grabsNotSent))")
        }
        lines.append(
            "MANO a disco in pausa: risvegli \(handWakes), max \(Self.ms(longestHandWake, digits: 0)) ms"
                + " · rifiutati \(handRefusals)")
        return lines
    }

    /// Status under the buttons: test countdown and counters.
    var statusText: String {
        var text = "Gesti: riduzioni \(reductionGestures) · cambi brano \(trackChangeGestures) · tap \(discTaps)"
        if let remaining = testRemaining {
            text += "\nTest in corso: \(remaining) s · riduzioni \(testCounts.reductions)"
                + " · cambi brano \(testCounts.trackChanges) · tap \(testCounts.taps) · prese \(testCounts.grabs)"
        } else {
            text += "\nUltimo test 60 s: \(lastTestResult)"
        }
        return text
    }

    /// Lines for `DiagnosticsReport` (no personal data).
    var reportLines: [String] {
        guard engine != nil else {
            return [
                "S0.3a vinile: schermo mai aperto in questa sessione", "  taratura: \(dials.summary)",
                "  pressing: \(pressingSummary)", "  \(pressingCountersLine)",
            ]
        }
        var lines = ["S0.3a vinile:"]
        lines += measurementLines(now: CACurrentMediaTime()).map { "  " + $0 }
        let touch = touchStatistics.summary
        lines.append("  tocchi registrati: batch \(touch.batches) · campioni \(touch.samples)")
        lines.append(
            "  gesti: riduzioni gesto \(reductionGestures) / pulsante \(reductionButtons)"
                + " · cambi brano gesto \(trackChangeGestures) / pulsante \(trackChangeButtons) · tap disco \(discTaps)")
        lines.append("  test 60 s: \(isTestRunning ? "in corso" : lastTestResult)")
        lines.append("  taratura: \(dials.summary)")
        lines.append("  pressing: \(pressingSummary)")
        lines.append("  \(pressingCountersLine)")
        lines.append("  \(TiltSheenSource.shared.summary)")
        return lines
    }

    // MARK: Formatting

    /// "X/Y (Z%) · max N ms": dropped over expected frames and the longest interval since the
    /// pacing's last reset (whole window, not the rolling one).
    private static func pacingText(_ pacing: FramePacing) -> String {
        let expected = pacing.frames + pacing.droppedFrames
        let percent = number(pacing.droppedFraction * 100, digits: 2)
        return "\(pacing.droppedFrames)/\(expected) (\(percent)%) · max \(ms(pacing.longestInterval)) ms"
    }

    private static func ms(_ seconds: Double?, digits: Int = 1) -> String {
        guard let seconds, seconds.isFinite else { return "-" }
        return String(format: "%.\(digits)f", seconds * 1_000)
    }

    private static func number(_ value: Double?, digits: Int) -> String {
        guard let value, value.isFinite else { return "-" }
        return String(format: "%.\(digits)f", value)
    }

    private static func outputLabel(_ kind: AudioOutputKind) -> String {
        let labels = [
            "builtInSpeaker": "altoparlante", "wired": "cuffie con filo", "bluetooth": "Bluetooth",
            "airPlay": "AirPlay", "other": "altro", "unknown": "sconosciuta",
        ]
        return labels[kind.rawValue] ?? kind.rawValue
    }
}

/// Disc texture counters of the session (slice 5.1, Diagnostics): counts and times only.
struct DiscPressingCounters: Equatable, Sendable {
    /// A requested texture was already in the cache / had to be rendered.
    var cacheHits = 0
    var cacheMisses = 0
    /// Next-track textures rendered ahead, and those later shown.
    var preparedRenders = 0
    var preparedUsed = 0
    /// Cross-fades started, and those replaced by a newer one before they ended.
    var fades = 0
    var fadesInterrupted = 0
    /// Cover files that could not be decoded (the brand mark was drawn instead).
    var coverDecodeFailures = 0
    /// Longest background render and main-actor apply, milliseconds.
    var renderMaxMilliseconds: Double = 0
    var applyMaxMilliseconds: Double = 0
}
