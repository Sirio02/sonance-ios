import Foundation
import Observation
import QuartzCore
import SonanceCore
import UIKit

/// Measurements of the S0.3b shell (SwiftUI overlay, ADR 0018): open / close transitions
/// (`TransitionTimer`; the first open and the first close after a launch are reported apart, slice 5.2), frame
/// pacing of the disc's display link split into windows, and drag sessions. Main thread only.
///
/// Pacing windows (slice 5.2): `launch` (from the first frame until `launchSettle` after the splash went away,
/// at most `launchCap`: the library load and the first layouts), `transition`, `drag` (the mini-vinyl under the
/// finger and its snap), `scroll` (a list flinging under the mini) and `idle` (everything else: navigation, sheets,
/// the keyboard...). Frames while the app is not active (Control Center, app switcher, a call) are not counted.
/// An idle interval of `idleHitchThreshold` or longer is logged with its context (at most
/// `idleHitchLogLimit` lines per launch), so the device test can tell what the idle drops are.
///
/// Everything is `@ObservationIgnored`: written per frame without invalidating SwiftUI; the HUD
/// polls `hudText` at 4 Hz.
///
/// Persistence: the kept transition samples and the cumulative pacing / drag totals are written
/// to UserDefaults (`ShellMeasurementRecord`, after each transition and drag, every 600 frames and
/// when the app leaves the foreground) and restored at launch, so the report survives iOS killing
/// the app in the background. "Reset misure shell" clears them. Records saved per overlay variant
/// by builds 6-7 are migrated once (the SwiftUI one) and their keys removed; an unreadable record
/// is ignored (the decoder returns nil).
///
/// Known limit (stated in the report): a display link sees hitches of the app's main thread
/// (late commits), not those of the render server; the user's visual judgment is part of the
/// evidence.
@MainActor
@Observable
final class ShellLab {
    enum Activity: String {
        case launch
        case idle
        case scroll
        case drag
        case transition
    }

    /// The launch window ends this long after the splash is gone (or the first frame without a splash).
    static let launchSettle: Double = 1.0
    /// The launch window never lasts longer than this after the first frame (a splash held by UI tests).
    static let launchCap: Double = 8.0
    static let idleHitchThreshold: Double = 0.1
    static let idleHitchLogLimit = 20

    struct Stats {
        var transitions = TransitionTimer(capacity: 100)
        var dragPacing = FramePacing()
        var transitionPacing = FramePacing()
        var idlePacing = FramePacing()
        var launchPacing = FramePacing()
        var scrollPacing = FramePacing()
        var dragSessions = 0
        var dragSeconds: Double = 0
        var frames = 0
        /// Totals restored from earlier launches (added to this session's for display and saving).
        var carried = ShellMeasurementRecord()

        init() {}

        /// The self-test's windows: every pause of the link breaks the sequences, so a long interval is a freeze and
        /// counts, however long.
        static func isolated() -> Stats {
            var stats = Stats()
            stats.dragPacing.maximumGap = .infinity
            stats.transitionPacing.maximumGap = .infinity
            stats.scrollPacing.maximumGap = .infinity
            return stats
        }

        /// Carried + live, ready to save.
        var record: ShellMeasurementRecord {
            ShellMeasurementRecord(
                samples: transitions.samples,
                dragPacing: carried.dragPacing.adding(PacingTotals(dragPacing)),
                transitionPacing: carried.transitionPacing.adding(PacingTotals(transitionPacing)),
                idlePacing: carried.idlePacing.adding(PacingTotals(idlePacing)),
                launchPacing: carried.launchPacing.adding(PacingTotals(launchPacing)),
                scrollPacing: carried.scrollPacing.adding(PacingTotals(scrollPacing)),
                dragSessions: carried.dragSessions + dragSessions,
                dragSeconds: carried.dragSeconds + dragSeconds,
                interrupted: carried.interrupted + transitions.interrupted)
        }
    }

    /// UserDefaults key of the record.
    private static let storageKey = "shell.lab"
    /// Keys of the per-variant records of builds 6-7: the first is migrated, both are removed.
    private static let legacySwiftUIKey = "shell.lab.swiftUI"
    private static let legacyWindowKey = "shell.lab.uikitWindow"

    @ObservationIgnored private var stats = Stats()
    /// The user's measurements, put aside while the self-test measures (slice 5.4): simulated drags and transitions
    /// never enter them, and nothing is stored meanwhile.
    @ObservationIgnored private var stashed: Stats?
    @ObservationIgnored private(set) var activity: Activity = .launch
    @ObservationIgnored private var transitionRunning = false
    @ObservationIgnored private var movingFrameMarked = false
    @ObservationIgnored private var dragRunning = false
    @ObservationIgnored private var dragStartedAt: Double?
    /// Pacing of the current drag session only (one log line per session).
    @ObservationIgnored private var sessionPacing = FramePacing()
    /// `sessionPacing` when the finger lifted (`dragReleased`): the rest of the session is the snap.
    @ObservationIgnored private var releasedPacing: FramePacing?
    @ObservationIgnored private var releasedAt: Double = 0
    @ObservationIgnored private var lastSessionFrame: Double?
    /// Where the long frames of the running snap fall: "12-47" = from 12 to 47 ms after the release (5.3b: is it the
    /// release or the landing?). At most `snapGapLimit`.
    @ObservationIgnored private var snapGaps: [String] = []
    private static let snapGapLimit: Int = 4
    @ObservationIgnored private var scrolling = false
    /// The app is active (not under Control Center, the app switcher, a call...).
    @ObservationIgnored private var appActive = true
    @ObservationIgnored private var firstFrameAt: Double?
    /// When the launch window ends (`nil` until the splash is gone).
    @ObservationIgnored private var launchEndsAt: Double?
    @ObservationIgnored private var launchOver = false
    /// An open / close already happened in this launch (the next one is not "first after launch").
    @ObservationIgnored private var openedSinceLaunch = false
    @ObservationIgnored private var closedSinceLaunch = false
    @ObservationIgnored private var lastIdleFrame: Double?
    @ObservationIgnored private var idleHitchesLogged = 0
    @ObservationIgnored nonisolated(unsafe) private var appObservers: [NSObjectProtocol] = []

    init() {
        restore()
        observeAppState()
    }

    deinit {
        for observer: NSObjectProtocol in appObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func observeAppState() {
        let center: NotificationCenter = NotificationCenter.default
        let resign: NSObjectProtocol = center.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.setAppActive(false) }
        }
        let active: NSObjectProtocol = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.setAppActive(true) }
        }
        appObservers = [resign, active]
    }

    private func setAppActive(_ active: Bool) {
        guard active != appActive else { return }
        appActive = active
        // Whatever happened while inactive is no interval of any window.
        breakAllSequences()
    }

    /// The disc's display link resumes after a pause (e.g. the "Barra classica" flying disc): the time spent paused
    /// is no frame interval of any window.
    func frameSourceResumed() {
        breakAllSequences()
    }

    private func breakAllSequences() {
        stats.idlePacing.breakSequence()
        stats.dragPacing.breakSequence()
        stats.transitionPacing.breakSequence()
        stats.launchPacing.breakSequence()
        stats.scrollPacing.breakSequence()
        sessionPacing.breakSequence()
        lastIdleFrame = nil
    }

    // MARK: Persistence

    private func restore() {
        let defaults = UserDefaults.standard
        var migrated = false
        var values = defaults.array(forKey: Self.storageKey) as? [Double]
        if values == nil {
            values = defaults.array(forKey: Self.legacySwiftUIKey) as? [Double]
            migrated = values != nil
        }
        defaults.removeObject(forKey: Self.legacySwiftUIKey)
        defaults.removeObject(forKey: Self.legacyWindowKey)
        defaults.removeObject(forKey: "shell.overlay")  // the builds 6-7 overlay picker
        guard let values, let record = ShellMeasurementRecord(encoded: values) else { return }
        var entry = Stats()
        entry.carried = record
        for sample in record.samples {
            entry.transitions.record(sample)
        }
        // The samples now live in the timer: the carried record keeps only the totals.
        entry.carried.samples = []
        stats = entry
        if migrated { persist() }
    }

    private func persist() {
        guard stashed == nil else { return }
        UserDefaults.standard.set(stats.record.encoded(), forKey: Self.storageKey)
    }

    /// Saves the record (the app leaves the foreground).
    func persistAll() {
        persist()
    }

    // MARK: Self-test

    /// Starts measuring from zero; `takeIsolated` gives the results, `endIsolated` the user's
    /// measurements back.
    func beginIsolated() {
        guard stashed == nil else { return }
        persist()
        stashed = stats
        stats = .isolated()
        breakAllSequences()
    }

    /// What was measured since `beginIsolated` (or the last call); the next part starts from zero, still isolated.
    @discardableResult
    func takeIsolated() -> ShellMeasurementRecord {
        let record: ShellMeasurementRecord = stats.record
        guard stashed != nil else { return record }
        stats = .isolated()
        breakAllSequences()
        return record
    }

    func endIsolated() {
        guard let kept: Stats = stashed else { return }
        stats = kept
        stashed = nil
        breakAllSequences()
    }

    /// Drag sessions since `beginIsolated` or `takeIsolated` (or of this launch).
    var currentDragSessions: Int { stats.dragSessions }

    // MARK: Recording

    /// A display-link frame of the shell's disc: recorded in the window of the current activity (not while the
    /// app is inactive).
    func recordFrame(timestamp: Double, targetTimestamp: Double) {
        guard appActive else { return }
        stats.frames += 1
        updateLaunch(now: timestamp)
        if activity == .drag && dragRunning {
            let droppedBefore: Int = sessionPacing.droppedFrames
            sessionPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
            if releasedPacing != nil, sessionPacing.droppedFrames > droppedBefore, let last = lastSessionFrame {
                noteSnapGap(from: last, to: timestamp)
            }
            lastSessionFrame = timestamp
        }
        if stats.frames % 600 == 0 { persist() }
        switch activity {
        case .launch:
            noteLongInterval(timestamp: timestamp, window: "avvio")
            stats.launchPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .idle:
            noteLongInterval(timestamp: timestamp, window: "riposo")
            stats.idlePacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .scroll: stats.scrollPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .drag: stats.dragPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .transition: stats.transitionPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
    }

    private func noteSnapGap(from start: Double, to end: Double) {
        guard snapGaps.count < Self.snapGapLimit else { return }
        let first: Int = Int(((start - releasedAt) * 1_000).rounded())
        let last: Int = Int(((end - releasedAt) * 1_000).rounded())
        snapGaps.append("\(first)-\(last)")
    }

    /// Ends the launch window `launchSettle` after the splash went away (`launchCap` at most).
    private func updateLaunch(now: Double) {
        guard !launchOver else { return }
        let first: Double = firstFrameAt ?? now
        firstFrameAt = first
        if launchEndsAt == nil && !SplashGate.shouldShow { launchEndsAt = now + Self.launchSettle }
        let end: Double = min(launchEndsAt ?? .infinity, first + Self.launchCap)
        guard now >= end else { return }
        launchOver = true
        let launch = stats.launchPacing
        DiagLog.log(
            "shell: avvio \(Self.number(now - first, digits: 1)) s · persi"
                + " \(launch.droppedFrames)/\(launch.frames + launch.droppedFrames)"
                + " · max \(Self.ms(launch.longestInterval)) ms")
        enter(settledActivity())
    }

    /// Logs a long interval at rest or during the launch with its context (the drops of IPA #45-#49 were not explained).
    private func noteLongInterval(timestamp: Double, window: String) {
        defer { lastIdleFrame = timestamp }
        guard let previous = lastIdleFrame, idleHitchesLogged < Self.idleHitchLogLimit else { return }
        let interval = timestamp - previous
        guard interval >= Self.idleHitchThreshold, interval <= 0.5 else { return }
        idleHitchesLogged += 1
        let sinceLaunch: Double = timestamp - (firstFrameAt ?? timestamp)
        DiagLog.log(
            "shell: \(window), frame lungo \(Self.ms(interval)) ms a \(Self.number(sinceLaunch, digits: 1)) s"
                + " dall'avvio · \(idleContext())")
    }

    /// Context of an idle hitch, set by the shell (keyboard, sheet...). Empty = nothing known.
    @ObservationIgnored var idleContext: @MainActor () -> String = { "" }

    private func enter(_ newActivity: Activity) {
        guard newActivity != activity else { return }
        activity = newActivity
        // The time spent in the other windows is not a frame interval of this one.
        switch newActivity {
        case .launch:
            stats.launchPacing.breakSequence()
            lastIdleFrame = nil
        case .idle:
            stats.idlePacing.breakSequence()
            lastIdleFrame = nil
        case .scroll: stats.scrollPacing.breakSequence()
        case .drag: stats.dragPacing.breakSequence()
        case .transition: stats.transitionPacing.breakSequence()
        }
    }

    private func settledActivity() -> Activity {
        if transitionRunning { return .transition }
        if dragRunning { return .drag }
        if !launchOver { return .launch }
        return scrolling ? .scroll : .idle
    }

    /// A list started / stopped scrolling (any phase but idle; the fling translucency is ShellModel's).
    func setScrolling(_ flinging: Bool) {
        guard flinging != scrolling else { return }
        scrolling = flinging
        enter(settledActivity())
    }

    func beginTransition(_ kind: TransitionKind, start: Double) {
        let first: Bool
        switch kind {
        case .open:
            first = !openedSinceLaunch
            openedSinceLaunch = true
        case .close:
            first = !closedSinceLaunch
            closedSinceLaunch = true
        }
        stats.transitions.begin(kind, inputTimestamp: start, firstAfterLaunch: first)
        transitionRunning = true
        movingFrameMarked = false
        enter(.transition)
    }

    /// A transition is running and its first moving frame is not known yet.
    var needsMovingFrame: Bool { transitionRunning && !movingFrameMarked }

    func markMovingFrame(timestamp: Double) {
        guard transitionRunning, !movingFrameMarked else { return }
        movingFrameMarked = stats.transitions.markMovingFrame(timestamp: timestamp)
    }

    func completeTransition(timestamp: Double) {
        guard transitionRunning else { return }
        if let sample = stats.transitions.complete(timestamp: timestamp) {
            let delay = sample.startDelay.map { Self.ms($0) } ?? "n/d"
            let first: String = sample.firstAfterLaunch ? " · prima dopo l'avvio" : ""
            DiagLog.log(
                "shell: \(sample.kind.rawValue) \(Self.ms(sample.totalDuration)) ms"
                    + " (avvio \(delay) ms)\(first)")
        }
        transitionRunning = false
        enter(settledActivity())
        persist()
    }

    func beginDrag(at time: Double) {
        dragRunning = true
        dragStartedAt = time
        sessionPacing.reset()
        releasedPacing = nil
        lastSessionFrame = nil
        snapGaps = []
        if !transitionRunning { enter(.drag) }
    }

    /// The finger left the mini-vinyl (release or cancel): the session's log line splits its drops into finger and
    /// snap. Only the first call of a session counts.
    func dragReleased() {
        guard dragRunning, releasedPacing == nil else { return }
        releasedPacing = sessionPacing
        releasedAt = CACurrentMediaTime()
    }

    /// End of a drag session (the snap included): ONE log line per session, e.g.
    /// "shell: drag 1.4 s · frame 84 · persi 2 (dito 0, snap 2) · max 33.4 ms (dito 16.8 ms)".
    func endDrag(at time: Double) {
        guard dragRunning else { return }
        stats.dragSessions += 1
        var seconds: Double = 0
        if let start = dragStartedAt, time > start {
            seconds = time - start
            stats.dragSeconds += seconds
        }
        let session = sessionPacing
        let finger: FramePacing = releasedPacing ?? session
        let snapDropped: Int = max(0, session.droppedFrames - finger.droppedFrames)
        let gaps: String = snapGaps.isEmpty ? "" : " · snap dopo il rilascio: \(snapGaps.joined(separator: ", ")) ms"
        DiagLog.log(
            "shell: drag \(Self.number(seconds, digits: 1)) s · frame \(session.frames + session.droppedFrames)"
                + " · persi \(session.droppedFrames) (dito \(finger.droppedFrames), snap \(snapDropped))"
                + " · max \(Self.ms(session.longestInterval)) ms (dito \(Self.ms(finger.longestInterval)) ms)"
                + gaps)
        dragRunning = false
        dragStartedAt = nil
        releasedPacing = nil
        enter(settledActivity())
        persist()
    }

    func reset() {
        stats = Stats()
        stashed = nil
        sessionPacing.reset()
        releasedPacing = nil
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.legacySwiftUIKey)
        defaults.removeObject(forKey: Self.legacyWindowKey)
        movingFrameMarked = false
        transitionRunning = false
        dragRunning = false
        dragStartedAt = nil
        activity = launchOver ? (scrolling ? .scroll : .idle) : .launch
        lastIdleFrame = nil
        DiagLog.log("shell: measurements reset")
    }

    // MARK: Text

    /// HUD: compact.
    func hudText() -> String {
        var lines = ["SHELL · attività \(activity.rawValue)"]
        lines += statsLines(compact: true)
        return lines.joined(separator: "\n")
    }

    /// Lines for `DiagnosticsReport` (no personal data).
    func reportLines() -> [String] {
        var lines = ["S0.3b shell:"]
        if stats.frames > 0 || stats.transitions.samples.count > 0 || stats.carried.idlePacing.frames > 0 {
            lines.append("  superficie finestra principale · frame in questo avvio \(stats.frames)")
            lines += statsLines(compact: false).map { "  " + $0 }
        } else {
            lines.append("  nessuna misura")
        }
        lines.append(
            "  nota: inizio transizione = CACurrentMediaTime() nel gestore del comando;"
                + " primo frame in movimento = targetTimestamp del primo frame in cui il disco risulta spostato"
                + " (limite superiore, +-1 frame); fine = completamento dell'animazione.")
        lines.append("  nota: misure conservate tra gli avvii dell'app; \"Reset misure shell\" le azzera.")
        lines.append(
            "  nota: finestre dei frame: avvio (fino a 1 s dopo lo splash), transizioni, trascinamento del mini,"
                + " scorrimento delle liste, riposo (il resto); app non attiva esclusa. I frame lunghi a"
                + " riposo (>= 100 ms) sono nel log con il contesto.")
        lines.append(
            "  nota: un display link vede i ritardi dell'app (commit tardivi), non quelli del render server:"
                + " conta anche il giudizio a occhio.")
        return lines
    }

    private func statsLines(compact: Bool) -> [String] {
        let entry = stats
        let totals = entry.record
        var lines: [String] = []
        for kind in TransitionKind.allCases {
            let name = kind == .open ? "apertura" : "chiusura"
            lines.append(Self.transitionLine(name, entry.transitions.summary(for: kind)))
            if !compact {
                // Slice 5.2: the first one after a launch apart (IPA #45: the first open was the 430 ms max).
                lines.append(Self.transitionLine(
                    "  \(name) prima dopo l'avvio", entry.transitions.summary(for: kind, firstAfterLaunch: true)))
                lines.append(Self.transitionLine(
                    "  \(name) successive", entry.transitions.summary(for: kind, firstAfterLaunch: false)))
            }
        }
        let dragVerdict = totals.dragPacing.droppedFrames == 0 ? "OK" : "PERSI"
        lines.append(
            "trascinamento n \(totals.dragSessions) · \(Self.number(totals.dragSeconds, digits: 1)) s"
                + " · persi \(Self.pacingText(totals.dragPacing)) (\(dragVerdict))")
        lines.append("transizioni persi \(Self.pacingText(totals.transitionPacing))")
        if !compact {
            lines.append("avvio persi \(Self.pacingText(totals.launchPacing))")
            lines.append("scorrimento persi \(Self.pacingText(totals.scrollPacing))")
            lines.append("riposo persi \(Self.pacingText(totals.idlePacing))")
            lines.append("transizioni interrotte \(totals.interrupted)")
        }
        return lines
    }

    /// "apertura n 12 · totale p50/p95/max ms (verdict) · avvio p50/p95 ms" (the 350 ms criterion on the p95; the
    /// max is shown too).
    private static func transitionLine(_ name: String, _ summary: TransitionSummary) -> String {
        guard summary.count > 0 else { return "\(name) n 0" }
        let verdict = (summary.totalP95 ?? .infinity) <= 0.350 ? "<= 350 OK" : "OLTRE 350"
        var line = "\(name) n \(summary.count) · totale \(ms(summary.totalP50))/\(ms(summary.totalP95))"
            + "/\(ms(summary.totalMax)) ms (\(verdict))"
        if summary.delayCount > 0 {
            line += " · avvio \(ms(summary.delayP50))/\(ms(summary.delayP95)) ms"
        }
        return line
    }

    // MARK: Formatting

    private static func pacingText(_ pacing: PacingTotals) -> String {
        let expected = pacing.expectedFrames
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
}
