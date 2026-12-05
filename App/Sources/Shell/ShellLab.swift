import Foundation
import Observation
import QuartzCore
import SonanceCore

/// Measurements of the S0.3b shell (SwiftUI overlay, ADR 0018): open / close transitions
/// (`TransitionTimer`), frame pacing of the disc's display link split into drag, transition and
/// idle windows, and drag sessions. Main thread only.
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
        case idle
        case drag
        case transition
    }

    struct Stats {
        var transitions = TransitionTimer(capacity: 100)
        var dragPacing = FramePacing()
        var transitionPacing = FramePacing()
        var idlePacing = FramePacing()
        var dragSessions = 0
        var dragSeconds: Double = 0
        var frames = 0
        /// Totals restored from earlier launches (added to this session's for display and saving).
        var carried = ShellMeasurementRecord()

        init() {}

        /// Carried + live, ready to save.
        var record: ShellMeasurementRecord {
            ShellMeasurementRecord(
                samples: transitions.samples,
                dragPacing: carried.dragPacing.adding(PacingTotals(dragPacing)),
                transitionPacing: carried.transitionPacing.adding(PacingTotals(transitionPacing)),
                idlePacing: carried.idlePacing.adding(PacingTotals(idlePacing)),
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
    @ObservationIgnored private(set) var activity: Activity = .idle
    @ObservationIgnored private var transitionRunning = false
    @ObservationIgnored private var movingFrameMarked = false
    @ObservationIgnored private var dragRunning = false
    @ObservationIgnored private var dragStartedAt: Double?
    /// Pacing of the current drag session only (one log line per session).
    @ObservationIgnored private var sessionPacing = FramePacing()

    init() {
        restore()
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
        UserDefaults.standard.set(stats.record.encoded(), forKey: Self.storageKey)
    }

    /// Saves the record (the app leaves the foreground).
    func persistAll() {
        persist()
    }

    // MARK: Recording

    /// A display-link frame of the shell's disc: recorded in the window of the current activity.
    func recordFrame(timestamp: Double, targetTimestamp: Double) {
        stats.frames += 1
        if activity == .drag && dragRunning {
            sessionPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
        if stats.frames % 600 == 0 { persist() }
        switch activity {
        case .idle: stats.idlePacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .drag: stats.dragPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .transition: stats.transitionPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
    }

    private func enter(_ newActivity: Activity) {
        guard newActivity != activity else { return }
        activity = newActivity
        // The time spent in the other windows is not a frame interval of this one.
        switch newActivity {
        case .idle: stats.idlePacing.breakSequence()
        case .drag: stats.dragPacing.breakSequence()
        case .transition: stats.transitionPacing.breakSequence()
        }
    }

    private func settledActivity() -> Activity {
        if transitionRunning { return .transition }
        return dragRunning ? .drag : .idle
    }

    func beginTransition(_ kind: TransitionKind, start: Double) {
        stats.transitions.begin(kind, inputTimestamp: start)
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
            DiagLog.log(
                "shell: \(sample.kind.rawValue) \(Self.ms(sample.totalDuration)) ms"
                    + " (avvio \(delay) ms)")
        }
        transitionRunning = false
        enter(settledActivity())
        persist()
    }

    func cancelTransition() {
        guard transitionRunning else { return }
        stats.transitions.cancel()
        transitionRunning = false
        enter(settledActivity())
    }

    func beginDrag(at time: Double) {
        dragRunning = true
        dragStartedAt = time
        sessionPacing.reset()
        if !transitionRunning { enter(.drag) }
    }

    /// End of a drag session (the snap included).
    func endDrag(at time: Double) {
        guard dragRunning else { return }
        stats.dragSessions += 1
        var seconds: Double = 0
        if let start = dragStartedAt, time > start {
            seconds = time - start
            stats.dragSeconds += seconds
        }
        let session = sessionPacing
        DiagLog.log(
            "shell: drag \(Self.number(seconds, digits: 1)) s · persi"
                + " \(session.droppedFrames)/\(session.frames + session.droppedFrames)"
                + " · max \(Self.ms(session.longestInterval)) ms")
        dragRunning = false
        dragStartedAt = nil
        enter(settledActivity())
        persist()
    }

    func reset() {
        stats = Stats()
        sessionPacing.reset()
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.legacySwiftUIKey)
        defaults.removeObject(forKey: Self.legacyWindowKey)
        movingFrameMarked = false
        transitionRunning = false
        dragRunning = false
        dragStartedAt = nil
        activity = .idle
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
            "  nota: un display link vede i ritardi dell'app (commit tardivi), non quelli del render server:"
                + " conta anche il giudizio a occhio.")
        return lines
    }

    private func statsLines(compact: Bool) -> [String] {
        let entry = stats
        let totals = entry.record
        var lines: [String] = []
        for kind in TransitionKind.allCases {
            let summary = entry.transitions.summary(for: kind)
            let name = kind == .open ? "apertura" : "chiusura"
            guard summary.count > 0 else {
                lines.append("\(name) n 0")
                continue
            }
            let verdict = (summary.totalP95 ?? .infinity) <= 0.350 ? "<= 350 OK" : "OLTRE 350"
            var line = "\(name) n \(summary.count) · totale \(Self.ms(summary.totalP50))/\(Self.ms(summary.totalP95))"
                + "/\(Self.ms(summary.totalMax)) ms (\(verdict))"
            if summary.delayCount > 0 {
                line += " · avvio \(Self.ms(summary.delayP50))/\(Self.ms(summary.delayP95)) ms"
            }
            lines.append(line)
        }
        let dragVerdict = totals.dragPacing.droppedFrames == 0 ? "OK" : "PERSI"
        lines.append(
            "trascinamento n \(totals.dragSessions) · \(Self.number(totals.dragSeconds, digits: 1)) s"
                + " · persi \(Self.pacingText(totals.dragPacing)) (\(dragVerdict))")
        lines.append("transizioni persi \(Self.pacingText(totals.transitionPacing))")
        if !compact {
            lines.append("riposo persi \(Self.pacingText(totals.idlePacing))")
            lines.append("transizioni interrotte \(totals.interrupted)")
        }
        return lines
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
