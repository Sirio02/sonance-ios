import AVFoundation
import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore
import SonanceDiagnostics
import UIKit

/// The in-app self-test (slice 5.4, SPEC 16.1 / 19): one tap runs the automatic part (sound, jumps, simulated
/// scratches, transitions, mini-vinyl, scrolling), then asks for a real finger twice (60 s of scratching, 30 drags)
/// and gives one verdict per criterion (`SelfTestRules`, pure).
///
/// The user's data is only read: the queue, the position, the sound settings, the mini's place and the shell's
/// measurements are put aside (`beginSelfTest` of player and shell, `ShellLab.beginIsolated`) and put back at the
/// end; nothing is stored meanwhile, so an app killed in the middle loses nothing. No import, no recognition.
@MainActor
@Observable
final class SelfTestModel {
    enum Step: Int, CaseIterable, Sendable {
        case play
        case equalizer
        case fades
        case jumps
        case scratch
        case pausedScratch
        case karaoke
        case transitions
        case miniVinyl
        case scroll

        var title: String {
            switch self {
            case .play: return "Avvio della musica"
            case .equalizer: return "Equalizzatore"
            case .fades: return "Dissolvenze"
            case .jumps: return "Salti e cambi di brano"
            case .scratch: return "Scratch simulato"
            case .pausedScratch: return "Scratch a disco in pausa"
            case .karaoke: return "Karaoke"
            case .transitions: return "Apertura e chiusura del player"
            case .miniVinyl: return "Mini-vinile"
            case .scroll: return "Scorrimento della libreria"
            }
        }
    }

    enum Guided: Sendable {
        case scratchReady
        case scratchRunning
        case drags
    }

    enum State: Equatable, Sendable {
        case idle
        case automatic(Step)
        case guided(Guided)
    }

    private(set) var state: State = .idle
    private(set) var checks: [SelfTestCheck] = []
    /// Why the last test did not start or did not finish.
    private(set) var message: String?
    /// The overlay takes every touch (the automatic part: a finger on the app would spoil it).
    private(set) var blocksTouches = false
    /// Drags done so far in the guided part.
    private(set) var dragCount: Int = 0

    @ObservationIgnored private var measures = SelfTestMeasures()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let driver = FrameDriver()
    @ObservationIgnored private var guidedAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var cancelled = false
    /// "Basta così" was tapped in the running guided step.
    @ObservationIgnored private var stepEnded = false

    /// Tracks the test plays: spread over the library.
    static let trackCount: Int = 8
    static let minimumTracks: Int = 3
    /// The last result, kept beside the log: counts and times only.
    static var resultURL: URL { DiagLog.directory.appending(path: "autotest.txt") }

    init() {}

    var isRunning: Bool { state != .idle }

    /// The last result as text, for sharing and for the Diagnostics report.
    static var lastResult: String? { try? String(contentsOf: resultURL, encoding: .utf8) }

    // MARK: Commands

    func start(shell: ShellModel) {
        guard !isRunning else { return }
        message = nil
        guard !shell.player.sleep.isActive else {
            message = "Spegni il timer di spegnimento, poi riprova."
            return
        }
        guard !ImportCoordinator.shared.progress.isRunning else {
            message = "È in corso un'importazione: aspetta che finisca, poi riprova."
            return
        }
        let tracks: [TrackRow] = Self.pickTracks(TrackListModel.shared.rows)
        guard tracks.count >= Self.minimumTracks else {
            message = "Servono almeno \(Self.minimumTracks) brani in libreria."
            return
        }
        cancelled = false
        checks = []
        measures = SelfTestMeasures()
        measures.launchPeakAtStart = DiagnosticsCenter.physFootprintPeak()
        state = .automatic(.play)
        blocksTouches = true
        task = Task { [weak self] in await self?.run(shell: shell, tracks: tracks) }
    }

    /// "Annulla", or the app went to the background: what was measured so far is kept.
    func cancel(because reason: String? = nil) {
        guard isRunning, !cancelled else { return }
        cancelled = true
        message = "Autotest interrotto\(reason.map { " (\($0))" } ?? ""): le voci mancanti risultano «non misurato»."
        DiagLog.log("selftest: cancelled\(reason.map { " (\($0))" } ?? "")")
        driver.stop()
        answer(false)
        task?.cancel()
    }

    /// The button of the guided banner: start the step (true) or skip / end it (false).
    func answer(_ go: Bool) {
        stepEnded = true
        let waiting: CheckedContinuation<Bool, Never>? = guidedAnswer
        guidedAnswer = nil
        waiting?.resume(returning: go)
    }

    /// Up to `trackCount` tracks long enough for a seek and a fade, evenly spread over the list.
    static func pickTracks(_ rows: [TrackRow]) -> [TrackRow] {
        let usable: [TrackRow] = rows.filter { (row: TrackRow) -> Bool in (row.durationMs ?? 0) >= 45_000 }
        guard usable.count > trackCount else { return usable }
        return (0..<trackCount).map { (index: Int) -> TrackRow in usable[index * usable.count / trackCount] }
    }

    // MARK: Run

    private func run(shell: ShellModel, tracks: [TrackRow]) async {
        DiagLog.log("selftest: start tracks=\(tracks.count)")
        let player: PlayerModel = shell.player
        KeepAwake.shared.set(true, for: .selfTest)
        player.beginSelfTest()
        player.onSelfTestStopped = { [weak self] in
            self?.cancel(because: "la musica si è fermata: una chiamata, Siri, le cuffie staccate o il timer")
        }
        shell.beginSelfTest()
        LyricsModel.shared.beginSelfTest()
        shell.lab.beginIsolated()
        await automaticPart(shell: shell, tracks: tracks)
        if !cancelled { await guidedPart(shell: shell) }
        await finish(shell: shell)
    }

    private func automaticPart(shell: ShellModel, tracks: [TrackRow]) async {
        let player: PlayerModel = shell.player
        for step: Step in Step.allCases {
            guard !cancelled else { break }
            state = .automatic(step)
            DiagLog.log("selftest: \(step)")
            switch step {
            case .play: await playStep(player, tracks: tracks)
            case .equalizer: await equalizerStep(player)
            case .fades: await fadesStep(player)
            case .jumps: await jumpsStep(player)
            case .scratch: await scratchStep(shell)
            case .pausedScratch: await pausedScratchStep(shell)
            case .karaoke: await karaokeStep(shell)
            case .transitions: await transitionsStep(shell)
            case .miniVinyl: await miniVinylStep(shell)
            case .scroll: await scrollStep(shell)
            }
            noteMemory("\(step)")
        }
        noteAudio(player)
        let record: ShellMeasurementRecord = shell.lab.takeIsolated()
        for sample: TransitionSample in record.samples {
            if sample.kind == .open {
                measures.opens.append(sample.totalDuration)
            } else {
                measures.closes.append(sample.totalDuration)
            }
        }
        measures.transitionFrames = Self.frames(record.transitionPacing)
        measures.simulatedDrags = record.dragSessions
        measures.simulatedDragFrames = Self.frames(record.dragPacing)
        measures.scrollFrames = Self.frames(record.scrollPacing)
    }

    private func finish(shell: ShellModel) async {
        // Cancelled in the middle of an open or a close: let it land (a cancelled task cannot sleep).
        for _ in 0..<40 where shell.phase == .expanding || shell.phase == .collapsing {
            await Self.pauseEvenIfCancelled(0.05)
        }
        shell.vinyl.cancelTest()
        shell.vinyl.simulatedTouchTarget?.simulatedTouchCancelled()
        shell.vinyl.isSimulating = false
        shell.lab.setScrolling(false)
        shell.player.endSelfTest()
        shell.endSelfTest()
        LyricsModel.shared.endSelfTest()
        // Back to the page the test was started from. The user's measurements come back last: the aborted drag and
        // this close are the test's own.
        if shell.phase == .expanded { shell.closePlayer() }
        for _ in 0..<40 where shell.phase == .collapsing { await Self.pauseEvenIfCancelled(0.05) }
        shell.lab.endIsolated()
        blocksTouches = false
        checks = SelfTestRules.checks(measures)
        save()
        shell.requestedTab = .settings
        KeepAwake.shared.set(false, for: .selfTest)
        state = .idle
        task = nil
        DiagLog.log("selftest: end, \(SelfTestRules.summary(checks))")
    }

    private func save() {
        let version: String = "\(DiagnosticsCenter.version) (\(DiagnosticsCenter.build))"
        var lines: [String] = [
            "Autotest Sonance \(version) · \(Date.now.formatted(date: .abbreviated, time: .shortened))"
                + (cancelled ? " · INTERROTTO" : ""),
            SelfTestRules.summary(checks),
        ]
        lines += checks.map { (check: SelfTestCheck) -> String in check.line }
        let text: String = lines.joined(separator: "\n")
        do {
            try FileManager.default.createDirectory(at: DiagLog.directory, withIntermediateDirectories: true)
            try text.write(to: Self.resultURL, atomically: true, encoding: .utf8)
        } catch {
            DiagLog.log("selftest: save FAILED (\((error as NSError).code))")
        }
    }

    // MARK: Helpers

    /// Sleeps; false when the test was cancelled meanwhile.
    @discardableResult
    private func wait(_ seconds: Double) async -> Bool {
        guard !cancelled else { return false }
        try? await Task.sleep(for: .seconds(seconds))
        return !cancelled
    }

    /// Waits until `condition` holds; false at the timeout or when cancelled.
    private func wait(upTo seconds: Double, poll: Double = 0.03, until condition: () -> Bool) async -> Bool {
        let end: Double = CACurrentMediaTime() + seconds
        while !condition() {
            guard CACurrentMediaTime() < end, await wait(poll) else { return false }
        }
        return !cancelled
    }

    private static func pauseEvenIfCancelled(_ seconds: Double) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { continuation.resume() }
        }
    }

    /// The value at the end of a step, and the peak iOS kept: one reading a step misses what happens inside it.
    private func noteMemory(_ step: String) {
        guard let now: UInt64 = DiagnosticsCenter.physFootprint() else { return }
        let peak: UInt64? = DiagnosticsCenter.physFootprintPeak()
        measures.noteMemory(now: now, launchPeak: peak)
        let peakText: String = peak.map { (bytes: UInt64) -> String in "\(bytes / 1_048_576)" } ?? "?"
        let decoded: Int = (PlayerModel.shared.engine?.decodedAudioBytes ?? 0) / 1_048_576
        DiagLog.log("selftest: memory \(step) now=\(now / 1_048_576) MB peak=\(peakText) MB audio=\(decoded) MB")
    }

    private func noteAudio(_ player: PlayerModel) {
        guard let engine: PlaybackEngine = player.engine else { return }
        let statistics: RenderStatistics = engine.statistics
        measures.audio = SelfTestMeasures.Audio(
            callbacks: statistics.callbacks, starvedFrames: statistics.starvedFrames,
            lateCallbacks: statistics.lateCallbacks, maximumCallback: statistics.maximumCallbackSeconds,
            bufferAtMaximum: statistics.bufferSecondsAtMaximum)
    }

    private static func frames(_ totals: PacingTotals) -> SelfTestFrames? {
        guard totals.expectedFrames > 0 else { return nil }
        return SelfTestFrames(
            expected: totals.expectedFrames, dropped: totals.droppedFrames, longest: totals.longestInterval ?? 0)
    }

    // MARK: Sound

    private func playStep(_ player: PlayerModel, tracks: [TrackRow]) async {
        player.selfTestOwnsPause = true
        defer { player.selfTestOwnsPause = false }
        if player.engine != nil { await wait(0.5) }  // `beginSelfTest` paused: the first play must start a stopped engine too
        player.engine?.resetStatistics()
        player.playLatency.resetForSelfTest()
        player.playForSelfTest(tracks)
        guard await wait(upTo: 5, until: { !player.playLatency.samples.isEmpty }) else { return }
        await wait(1.5)
        for _ in 0..<3 {
            player.pause()
            // The motor's brake, then the engine stops.
            guard await wait(upTo: 4, until: { !(player.engine?.isEngineRunning ?? false) }) else { break }
            let before: Int = player.playLatency.samples.count
            player.play()
            guard await wait(upTo: 4, until: { player.playLatency.samples.count > before }) else { break }
            await wait(1)
        }
        let samples: [PlayLatencyMeter.Sample] = player.playLatency.samples
        measures.coldPlay = samples.first { (sample: PlayLatencyMeter.Sample) -> Bool in sample.cold }?.seconds
        // Something had already played in this launch: the first sample is the test's queue loaded on a stopped engine,
        // not a pause that ends.
        if measures.coldPlay == nil { measures.newTrackPlay = samples.first?.seconds }
        measures.warmPlays = samples.dropFirst()
            .map { (sample: PlayLatencyMeter.Sample) -> Double in sample.seconds }
    }

    private func equalizerStep(_ player: PlayerModel) async {
        for preset: EQPreset in EQPreset.allCases {
            player.engine?.setEQ(gains: preset.gains, preamp: EQPreset.automaticPreamp(for: preset.gains))
            guard await wait(1.5) else { break }
        }
        player.equalizer.applyNow()
    }

    private func fadesStep(_ player: PlayerModel) async {
        guard let engine: PlaybackEngine = player.engine else { return }
        let before: RenderStatistics = engine.statistics
        var asked: Int = 0
        for seconds: Double in [3, 12] {
            guard !cancelled else { break }
            engine.setCrossfade(seconds: seconds)
            let duration: Double = player.currentDuration
            let fade: Double = min(seconds, duration / 2)  // the engine never fades over more than half a track
            player.seek(to: max(duration - fade - 3, 0))
            asked += 1
            let wanted: UInt64 = before.fadesCompleted + UInt64(asked)
            _ = await wait(upTo: fade + 8, until: { engine.statistics.fadesCompleted >= wanted })
            await wait(1)
        }
        engine.setCrossfade(seconds: 0)
        guard !cancelled else { return }
        let after: RenderStatistics = engine.statistics
        measures.fades = SelfTestMeasures.Fades(
            asked: asked, completed: Int(clamping: after.fadesCompleted &- before.fadesCompleted),
            skipped: Int(clamping: after.fadesSkipped &- before.fadesSkipped),
            abandoned: Int(clamping: after.fadesAbandoned &- before.fadesAbandoned))
    }

    private func jumpsStep(_ player: PlayerModel) async {
        for fraction: Double in [0.2, 0.7, 0.45, 0.8, 0.1, 0.5] {
            player.seek(to: player.currentDuration * fraction)
            guard await wait(0.7) else { return }
        }
        for _ in 0..<3 {
            player.next()
            guard await wait(0.9) else { return }
        }
        player.previous()
        await wait(0.9)
    }

    // MARK: Disc

    private func openPlayer(_ shell: ShellModel) async -> Bool {
        if shell.phase == .expanded { return true }
        shell.openPlayer()
        return await wait(upTo: 3, until: { shell.phase == .expanded })
    }

    @discardableResult
    private func closePlayer(_ shell: ShellModel) async -> Bool {
        if shell.phase == .collapsed { return true }
        shell.closePlayer()
        return await wait(upTo: 3, until: { shell.phase == .collapsed })
    }

    /// Three hands on the record: baby scratch, long pulls back and forward, a fast trill. Each one ends with the
    /// finger leaving at speed (a flick).
    private func scratchStep(_ shell: ShellModel) async {
        guard await openPlayer(shell), await wait(0.5) else { return }
        let player: PlayerModel = shell.player
        player.seek(to: player.currentDuration * 0.4)
        guard await wait(1), let disc = shell.vinyl.simulatedTouchTarget else { return }
        shell.vinyl.isSimulating = true
        let gestures: [(amplitude: Double, hertz: Double, seconds: Double)] = [
            (amplitude: 0.6, hertz: 2, seconds: 6), (amplitude: 2.5, hertz: 0.4, seconds: 7),
            (amplitude: 0.25, hertz: 5, seconds: 4),
        ]
        for gesture in gestures {
            guard !cancelled else { break }
            let angle: (Double) -> Double = { (time: Double) -> Double in
                gesture.amplitude * sin(2 * Double.pi * gesture.hertz * time)
            }
            guard disc.simulatedTouchDown(angle: 0, timestamp: CACurrentMediaTime()) else { break }
            await driver.run(seconds: gesture.seconds) { (elapsed: Double, now: Double) in
                // Two samples per frame, like the 120 Hz digitizer.
                let half: Double = 1.0 / 120
                disc.simulatedTouchMoved([
                    (angle: angle(max(elapsed - half, 0)), timestamp: now - half), (angle: angle(elapsed), timestamp: now),
                ])
            }
            if cancelled {
                disc.simulatedTouchCancelled()
            } else {
                disc.simulatedTouchUp(angle: angle(gesture.seconds), timestamp: CACurrentMediaTime())
            }
            await wait(1.2)
        }
        let pacing: FramePacing = shell.vinyl.simulatedPacing
        shell.vinyl.isSimulating = false
        measures.simulatedScratchFrames = Self.frames(PacingTotals(pacing))
    }

    /// A hand on a paused record (ADR 0044): a slow, steady turn. The record must travel with it and stay paused.
    private func pausedScratchStep(_ shell: ShellModel) async {
        let player: PlayerModel = shell.player
        guard await openPlayer(shell), let engine: PlaybackEngine = player.engine,
            let disc = shell.vinyl.simulatedTouchTarget
        else { return }
        player.selfTestOwnsPause = true
        defer { player.selfTestOwnsPause = false }
        // Room on both sides: the demo tracks last 8 s, and a turn past the end would read the next track's time.
        player.seek(to: player.currentDuration * 0.3)
        guard await wait(0.3) else { return }
        player.pause()
        guard await wait(upTo: 4, until: { !engine.isEngineRunning }) else { return }
        let track: UInt64? = engine.currentTrack?.id
        shell.vinyl.isSimulating = true
        defer { shell.vinyl.isSimulating = false }
        let wakes: Int = shell.vinyl.handWakes
        let before: Double = engine.currentTime
        let turn: Double = 1.5  // radians per second
        let seconds: Double = 4
        var answered: Bool = false
        guard disc.simulatedTouchDown(angle: 0, timestamp: CACurrentMediaTime()) else { return }
        await driver.run(seconds: seconds) { (elapsed: Double, now: Double) in
            if engine.takesHand { answered = true }
            disc.simulatedTouchMoved([(angle: turn * elapsed, timestamp: now)])
        }
        await wait(0.2)  // the finger is still: the record has caught up
        let moved: Double = engine.currentTime - before
        guard engine.currentTrack?.id == track else {
            DiagLog.log("selftest: paused scratch crossed a track, not measured")
            disc.simulatedTouchUp(angle: turn * seconds, timestamp: CACurrentMediaTime())
            player.play()
            return
        }
        let stayedPaused: Bool = !player.isPlaying
        guard !cancelled else {
            disc.simulatedTouchCancelled()
            return
        }
        disc.simulatedTouchUp(angle: turn * seconds, timestamp: CACurrentMediaTime())
        measures.pausedScratch = SelfTestMeasures.PausedScratch(
            answered: answered && shell.vinyl.handWakes > wakes, wake: shell.vinyl.lastHandWake ?? 0, moved: moved,
            expected: turn * seconds / (2 * Double.pi) * PlatterMath.secondsPerTurn(rpm: PlatterMath.rpm33),
            stayedPaused: stayedPaused)
        DiagLog.log(
            "selftest: paused scratch answered=\(answered) wakes=\(shell.vinyl.handWakes - wakes)"
                + " refused=\(shell.vinyl.handRefusals) moved=\(String(format: "%.3f", moved)) s"
                + " playing=\(player.isPlaying)")
        await wait(0.5)
        player.play()
        await wait(1)
    }

    /// A made-up text with a line per second (SPEC 19, ADR 0046): how late each line lights up against the music as
    /// heard, then how long a tap on a line takes to move the music.
    private func karaokeStep(_ shell: ShellModel) async {
        let player: PlayerModel = shell.player
        let lyrics: LyricsModel = LyricsModel.shared
        guard await openPlayer(shell), let engine: PlaybackEngine = player.engine else { return }
        if !player.isPlaying { player.play() }
        player.seek(to: player.currentDuration * 0.1)
        guard await wait(1) else { return }
        let lines: [LyricLine] = (0..<900).map { (second: Int) -> LyricLine in
            LyricLine(startMs: second * 1000, text: "Riga di prova numero \(second)")
        }
        lyrics.setTestTimeline(LyricsTimeline(lines: lines))
        defer {
            lyrics.onLineChange = nil
            lyrics.setTestTimeline(nil)
        }
        guard await wait(1) else { return }  // the first line shown is not a change
        var late: [Double] = []
        lyrics.onLineChange = { (index: Int, heardMs: Int) in late.append(Double(heardMs - index * 1000) / 1000) }
        await wait(8)
        lyrics.onLineChange = nil
        var taps: [Double] = []
        for fraction: Double in [0.6, 0.3, 0.7, 0.2, 0.5] {
            guard !cancelled, let track = engine.currentTrack, track.sampleRate > 0 else { break }
            let index: Int = min(Int(player.currentDuration * fraction), lines.count - 1)
            let tapped: Double = CACurrentMediaTime()
            lyrics.jump(to: index, player: player, latency: 0)
            let arrived: Bool = await wait(upTo: 1, poll: 0.004, until: {
                let state = engine.platterState
                let there: Double = state.platter.playhead / track.sampleRate - Double(index)
                return state.platter.timeline == track.id && there >= 0 && there < 0.3
            })
            if cancelled { break }
            taps.append(CACurrentMediaTime() - tapped)  // a tap that never arrived counts too, as the whole wait
            guard arrived else { break }
            await wait(0.8)
        }
        if !cancelled { measures.karaoke = SelfTestMeasures.Karaoke(lineErrors: late, taps: taps) }
    }

    private func transitionsStep(_ shell: ShellModel) async {
        await closePlayer(shell)
        for _ in 0..<10 {
            guard await wait(0.4), await openPlayer(shell), await wait(0.4), await closePlayer(shell) else { return }
        }
    }

    // MARK: Mini-vinyl and lists

    private func miniVinylStep(_ shell: ShellModel) async {
        // With the "Barra classica" there is no floating disc: not measured.
        guard !shell.usesClassicBar else { return }
        shell.requestedTab = .library
        guard await wait(1) else { return }
        let anchors: [MiniVinylAnchor] = [
            .topLeading, .bottomTrailing, .middleLeading, .topTrailing, .bottomLeading, .middleTrailing,
        ]
        let seconds: Double = 0.4
        for index: Int in 0..<SelfTestRules.minimumDrags {
            guard !cancelled, shell.phase == .collapsed else { return }
            let from: CGPoint = shell.miniCenter
            let point: DiscPoint = shell.miniLayout.position(of: anchors[index % anchors.count])
            // Released at 70% of the way, thrown toward the anchor.
            let to = CGPoint(x: from.x + (CGFloat(point.x) - from.x) * 0.7, y: from.y + (CGFloat(point.y) - from.y) * 0.7)
            shell.miniDragBegan()
            await driver.run(seconds: seconds) { (elapsed: Double, _: Double) in
                let part: CGFloat = CGFloat(elapsed / seconds)
                shell.simulateMiniDrag(
                    to: CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
            }
            guard !cancelled else { return }  // `endSelfTest` ends the drag
            shell.lab.dragReleased()
            shell.settleMini(
                releasedAt: shell.miniRestCenter,
                velocity: CGVector(dx: (to.x - from.x) / CGFloat(seconds), dy: (to.y - from.y) / CGFloat(seconds)))
            guard await wait(upTo: 2, until: { !shell.miniDragActive }), await wait(0.1) else { return }
        }
    }

    private func scrollStep(_ shell: ShellModel) async {
        shell.requestedTab = .library
        guard await wait(0.8) else { return }
        // The list is the one a finger in the middle of the screen would scroll: our own cover is lifted to ask.
        blocksTouches = false
        await wait(0.2)
        let list: UIScrollView? = Self.visibleList()
        blocksTouches = true
        guard !cancelled, let list else {
            DiagLog.log("selftest: no list to scroll")
            return
        }
        let top: CGFloat = -list.adjustedContentInset.top
        let bottom: CGFloat = max(
            list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height, top)
        let distance: CGFloat = bottom - top
        guard distance > 200 else { return }
        let start: CGPoint = list.contentOffset
        let speed: CGFloat = 2_500  // points per second: a fast fling
        shell.lab.setScrolling(true)
        await driver.run(seconds: 10) { [weak list] (elapsed: Double, _: Double) in
            guard let list else { return }
            // Down and up again, over and over.
            let travelled: CGFloat = (speed * CGFloat(elapsed)).truncatingRemainder(dividingBy: distance * 2)
            let y: CGFloat = travelled <= distance ? travelled : distance * 2 - travelled
            list.contentOffset = CGPoint(x: start.x, y: top + y)
        }
        shell.lab.setScrolling(false)
        list.setContentOffset(start, animated: false)
    }

    private static func visibleList() -> UIScrollView? {
        let windows: [UIWindow] = UIApplication.shared.connectedScenes
            .compactMap { (scene: UIScene) -> UIWindow? in (scene as? UIWindowScene)?.keyWindow }
        guard let window: UIWindow = windows.first else { return nil }
        let point = CGPoint(x: window.bounds.midX, y: window.bounds.height * 0.55)
        var view: UIView? = window.hitTest(point, with: nil)
        while let current: UIView = view {
            if let list = current as? UIScrollView, list.contentSize.height > list.bounds.height { return list }
            view = current.superview
        }
        return nil
    }

    // MARK: Guided part

    private func ask(_ step: Guided) async -> Bool {
        guard !cancelled else { return false }
        state = .guided(step)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            guidedAnswer = continuation
        }
    }

    private func guidedPart(shell: ShellModel) async {
        blocksTouches = false
        shell.player.selfTestOwnsPause = true  // a tap on the disc is the user's
        await fingerScratch(shell)
        guard !cancelled else { return }
        await fingerDrags(shell)
    }

    private func fingerScratch(_ shell: ShellModel) async {
        let player: PlayerModel = shell.player
        guard await openPlayer(shell) else { return }
        guard await ask(.scratchReady) else { return }
        player.seek(to: player.currentDuration * 0.2)
        if !player.isPlaying { player.play() }
        state = .guided(.scratchRunning)
        shell.vinyl.startTest()
        _ = await wait(upTo: Double(VinylLab.testDuration) + 3, until: { !shell.vinyl.isTestRunning })
        guard !cancelled, let engine: PlaybackEngine = player.engine else { return }
        let latency: LatencyStatistics = engine.latencyStatistics
        let route: AudioRouteInfo = engine.routeInfo
        let counts: VinylLab.TestCounts = shell.vinyl.testCounts
        let pacing = PacingTotals(shell.vinyl.testPacing)
        measures.fingerScratch = SelfTestMeasures.Scratch(
            samples: latency.presentCount, softwareP95: latency.presentP95, outputLatency: route.outputLatency,
            guaranteedRoute: route.latencyGuaranteed, falsePositives: counts.reductions + counts.trackChanges,
            frames: SelfTestFrames(
                expected: pacing.expectedFrames, dropped: pacing.droppedFrames, longest: pacing.longestInterval ?? 0))
        noteMemory("fingerScratch")
    }

    private func fingerDrags(_ shell: ShellModel) async {
        guard !shell.usesClassicBar else { return }
        await closePlayer(shell)
        shell.requestedTab = .home
        shell.lab.takeIsolated()
        dragCount = 0
        stepEnded = false
        state = .guided(.drags)
        _ = await wait(upTo: 600, poll: 0.25, until: {
            let done: Int = shell.lab.currentDragSessions
            if done != dragCount { dragCount = done }
            return stepEnded || done >= SelfTestRules.minimumDrags
        })
        // The last disc may still be landing.
        _ = await wait(upTo: 2, until: { !shell.miniDragActive })
        let record: ShellMeasurementRecord = shell.lab.takeIsolated()
        measures.fingerDrags = record.dragSessions
        measures.fingerDragFrames = Self.frames(record.dragPacing)
    }
}
