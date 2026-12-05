import Foundation
import Observation
import QuartzCore
import SonanceCore

/// Measurements of the S0.3b shell, per overlay variant: open / close transitions
/// (`TransitionTimer`), frame pacing of the disc's display link split into drag, transition and
/// idle windows, drag sessions, and (UIKit variant) tap lift -> command delay. Main thread only.
///
/// Everything is `@ObservationIgnored`: written per frame without invalidating SwiftUI; the HUD
/// polls `hudText` at 4 Hz.
///
/// Persistence: per variant, the kept transition samples and the cumulative pacing / drag totals
/// are written to UserDefaults (`ShellMeasurementRecord`, after each transition and drag, every
/// 600 frames and when the app leaves the foreground) and restored at launch, so the report
/// survives iOS killing the app in the background. "Reset misure shell" clears them.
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

    struct VariantStats {
        var transitions = TransitionTimer(capacity: 100)
        var dragPacing = FramePacing()
        var transitionPacing = FramePacing()
        var idlePacing = FramePacing()
        var dragSessions = 0
        var dragSeconds: Double = 0
        /// UIKit variant: tap lift (`UITouch.timestamp`) -> open command.
        var tapToCommand = RollingWindow(capacity: 100)
        var surface: FrameSurface?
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

    /// UserDefaults key of a variant's record.
    private static func storageKey(_ variant: OverlayVariant) -> String {
        "shell.lab.\(variant.rawValue)"
    }

    @ObservationIgnored private var stats: [OverlayVariant: VariantStats] = [:]
    @ObservationIgnored private(set) var activity: Activity = .idle
    @ObservationIgnored private var transitionVariant: OverlayVariant?
    @ObservationIgnored private var movingFrameMarked = false
    @ObservationIgnored private var dragVariant: OverlayVariant?
    @ObservationIgnored private var dragStartedAt: Double?
    /// Pacing of the current drag session only (one log line per session).
    @ObservationIgnored private var sessionPacing = FramePacing()

    init() {
        restore()
    }

    // MARK: Persistence

    private func restore() {
        let defaults = UserDefaults.standard
        for variant in OverlayVariant.allCases {
            guard let values = defaults.array(forKey: Self.storageKey(variant)) as? [Double],
                  let record = ShellMeasurementRecord(encoded: values)
            else { continue }
            var entry = VariantStats()
            entry.carried = record
            for sample in record.samples {
                entry.transitions.record(sample)
            }
            // The samples now live in the timer: the carried record keeps only the totals.
            entry.carried.samples = []
            stats[variant] = entry
        }
    }

    private func persist(_ variant: OverlayVariant) {
        guard let entry = stats[variant] else { return }
        UserDefaults.standard.set(entry.record.encoded(), forKey: Self.storageKey(variant))
    }

    /// Saves every variant (the app leaves the foreground).
    func persistAll() {
        for variant in OverlayVariant.allCases {
            persist(variant)
        }
    }

    // MARK: Recording

    /// A display-link frame of the variant's disc: recorded in the window of the current activity.
    func recordFrame(variant: OverlayVariant, surface: FrameSurface, timestamp: Double, targetTimestamp: Double) {
        stats[variant, default: VariantStats()].surface = surface
        stats[variant, default: VariantStats()].frames += 1
        if activity == .drag && variant == dragVariant {
            sessionPacing.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
        if stats[variant, default: VariantStats()].frames % 600 == 0 { persist(variant) }
        switch activity {
        case .idle:
            stats[variant, default: VariantStats()].idlePacing.record(
                timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .drag:
            stats[variant, default: VariantStats()].dragPacing.record(
                timestamp: timestamp, targetTimestamp: targetTimestamp)
        case .transition:
            stats[variant, default: VariantStats()].transitionPacing.record(
                timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
    }

    private func enter(_ newActivity: Activity) {
        guard newActivity != activity else { return }
        activity = newActivity
        // The time spent in the other windows is not a frame interval of this one.
        for variant in OverlayVariant.allCases {
            switch newActivity {
            case .idle: stats[variant, default: VariantStats()].idlePacing.breakSequence()
            case .drag: stats[variant, default: VariantStats()].dragPacing.breakSequence()
            case .transition: stats[variant, default: VariantStats()].transitionPacing.breakSequence()
            }
        }
    }

    private func settledActivity() -> Activity {
        if transitionVariant != nil { return .transition }
        return dragVariant != nil ? .drag : .idle
    }

    func beginTransition(_ kind: TransitionKind, variant: OverlayVariant, start: Double) {
        if let previous = transitionVariant, previous != variant {
            stats[previous, default: VariantStats()].transitions.cancel()
        }
        stats[variant, default: VariantStats()].transitions.begin(kind, inputTimestamp: start)
        transitionVariant = variant
        movingFrameMarked = false
        enter(.transition)
    }

    /// A transition is running and its first moving frame is not known yet.
    var needsMovingFrame: Bool { transitionVariant != nil && !movingFrameMarked }

    func markMovingFrame(timestamp: Double) {
        guard let variant = transitionVariant, !movingFrameMarked else { return }
        movingFrameMarked = stats[variant, default: VariantStats()].transitions.markMovingFrame(timestamp: timestamp)
    }

    func completeTransition(timestamp: Double) {
        guard let variant = transitionVariant else { return }
        if let sample = stats[variant, default: VariantStats()].transitions.complete(timestamp: timestamp) {
            let delay = sample.startDelay.map { Self.ms($0) } ?? "n/d"
            DiagLog.log(
                "shell: \(variant.rawValue) \(sample.kind.rawValue) \(Self.ms(sample.totalDuration)) ms"
                    + " (avvio \(delay) ms)")
        }
        transitionVariant = nil
        enter(settledActivity())
        persist(variant)
    }

    func cancelTransition() {
        guard let variant = transitionVariant else { return }
        stats[variant, default: VariantStats()].transitions.cancel()
        transitionVariant = nil
        enter(settledActivity())
    }

    func beginDrag(variant: OverlayVariant, at time: Double) {
        dragVariant = variant
        dragStartedAt = time
        sessionPacing.reset()
        if transitionVariant == nil { enter(.drag) }
    }

    /// End of a drag session (the snap included).
    func endDrag(at time: Double) {
        guard let variant = dragVariant else { return }
        stats[variant, default: VariantStats()].dragSessions += 1
        var seconds: Double = 0
        if let start = dragStartedAt, time > start {
            seconds = time - start
            stats[variant, default: VariantStats()].dragSeconds += seconds
        }
        let session = sessionPacing
        DiagLog.log(
            "shell: drag \(variant.shortLabel) \(Self.number(seconds, digits: 1)) s · persi"
                + " \(session.droppedFrames)/\(session.frames + session.droppedFrames)"
                + " · max \(Self.ms(session.longestInterval)) ms")
        dragVariant = nil
        dragStartedAt = nil
        enter(settledActivity())
        persist(variant)
    }

    /// A disc surface was hidden and is shown again: its next frame starts a new sequence in the
    /// current window (a short pause must not read as dropped frames).
    func surfaceResumed(variant: OverlayVariant) {
        switch activity {
        case .idle: stats[variant, default: VariantStats()].idlePacing.breakSequence()
        case .drag: stats[variant, default: VariantStats()].dragPacing.breakSequence()
        case .transition: stats[variant, default: VariantStats()].transitionPacing.breakSequence()
        }
    }

    func recordTapToCommand(variant: OverlayVariant, seconds: Double) {
        guard seconds.isFinite, seconds >= 0, seconds < 2 else { return }
        stats[variant, default: VariantStats()].tapToCommand.add(seconds)
    }

    func reset() {
        stats = [:]
        sessionPacing.reset()
        for variant in OverlayVariant.allCases {
            UserDefaults.standard.removeObject(forKey: Self.storageKey(variant))
        }
        movingFrameMarked = false
        if transitionVariant != nil { transitionVariant = nil }
        dragVariant = nil
        dragStartedAt = nil
        activity = .idle
        DiagLog.log("shell: measurements reset")
    }

    // MARK: Text

    /// HUD: the active variant first, compact.
    func hudText(variant: OverlayVariant) -> String {
        var lines = ["SHELL \(variant.label) · attività \(activity.rawValue)"]
        lines += variantLines(variant, compact: true)
        return lines.joined(separator: "\n")
    }

    /// Lines for `DiagnosticsReport` (no personal data).
    func reportLines(activeVariant: OverlayVariant) -> [String] {
        var lines = ["S0.3b shell (overlay attivo: \(activeVariant.label)):"]
        for variant in OverlayVariant.allCases {
            guard let entry = stats[variant],
                  entry.frames > 0 || entry.transitions.samples.count > 0 || entry.carried.idlePacing.frames > 0
            else {
                lines.append("  \(variant.label): nessuna misura")
                continue
            }
            lines.append(
                "  \(variant.label) · superficie \(variant.surface.label) · frame in questo avvio \(entry.frames)")
            lines += variantLines(variant, compact: false).map { "    " + $0 }
        }
        lines.append(
            "  nota: inizio transizione = CACurrentMediaTime() nel gestore del comando (uguale nelle due varianti);"
                + " primo frame in movimento = targetTimestamp del primo frame in cui il disco risulta spostato"
                + " (limite superiore, +-1 frame); fine = completamento dell'animazione.")
        lines.append("  nota: misure conservate tra gli avvii dell'app; \"Reset misure shell\" le azzera.")
        lines.append(
            "  nota: un display link vede i ritardi dell'app (commit tardivi), non quelli del render server:"
                + " conta anche il giudizio a occhio.")
        return lines
    }

    private func variantLines(_ variant: OverlayVariant, compact: Bool) -> [String] {
        let entry = stats[variant] ?? VariantStats()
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
        if entry.tapToCommand.count > 0 {
            lines.append(
                "tocco -> comando \(Self.ms(entry.tapToCommand.percentile(50)))"
                    + "/\(Self.ms(entry.tapToCommand.percentile(95))) ms · n \(entry.tapToCommand.count)")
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
