import AVFoundation
import Foundation
import QuartzCore
import SonanceAudio

/// Play to sound (SPEC 12, ADR 0043 and 0069: 150 ms the first time after a launch, then 120 for a new track on a stopped
/// engine and 100 from a pause): from the command to the moment the first buffer rendered after it reaches the output.
/// The engine's published state gives the host time at which the latest buffer ends at the output; the callbacks counted
/// since the command bring it back to the first one. The motor's start curve and the 20 ms gate fade are part of the
/// sound, not of the wait. The render thread is not touched.
@MainActor
final class PlayLatencyMeter {
    struct Sample: Sendable, Equatable {
        let seconds: Double
        /// The first sound since the app was launched.
        let cold: Bool
        /// Where the time went, for the report.
        let steps: PlaybackEngine.StartTimings
    }

    private(set) var samples: [Sample] = []
    /// Something already sounded in this launch. Not reset by the self-test: there is one first play per launch.
    private(set) var hasSounded: Bool = false
    private var task: Task<Void, Never>?
    /// The running measurement: a cancelled task that ends late must not clear the next one.
    private var ticket: Int = 0

    static let capacity: Int = 50
    static let timeout: Double = 4

    init() {}

    /// Called by the play command (and again by the steps it goes through: the first call counts).
    func begin(engine: @escaping @MainActor () -> PlaybackEngine?) {
        guard task == nil else { return }
        let asked: Double = CACurrentMediaTime()
        let baseline: UInt64 = engine()?.statistics.callbacks ?? 0
        ticket &+= 1
        let current: Int = ticket
        task = Task { [weak self] in
            defer { self?.ended(current) }
            while CACurrentMediaTime() - asked < Self.timeout {
                try? await Task.sleep(for: .milliseconds(2))
                guard let self, !Task.isCancelled else { return }
                guard let running: PlaybackEngine = engine(), running.isEngineRunning else { continue }
                let statistics: RenderStatistics = running.statistics
                guard statistics.callbacks != baseline, statistics.callbacks > 0 else { continue }
                let state = running.platterState
                guard state.generation > 0, state.hostTime > asked else { continue }
                // A statistics reset meanwhile starts the count again from 0.
                let count: UInt64 = statistics.callbacks > baseline
                    ? statistics.callbacks - baseline : statistics.callbacks
                let buffer: Double = Double(statistics.lastBufferFrames) / max(running.sampleRate, 1)
                let first: Double = state.hostTime - Double(count) * buffer
                let seconds: Double = max(first - asked, 0) + AVAudioSession.sharedInstance().outputLatency
                self.add(Sample(seconds: seconds, cold: !self.hasSounded, steps: running.startTimings))
                return
            }
        }
    }

    var isMeasuring: Bool { task != nil }

    /// The play it was timing will not sound (paused, stopped, failed): the next play is timed from its own command.
    func cancel() {
        task?.cancel()
        task = nil
    }

    private func ended(_ finished: Int) {
        if finished == ticket { task = nil }
    }

    /// A hand on a paused record started the audio hardware (ADR 0044): the next play is no longer the launch's first.
    func hardwareStarted() { hasSounded = true }

    /// The self-test judges its own plays only.
    func resetForSelfTest() {
        cancel()
        samples = []
    }

    private func add(_ sample: Sample) {
        hasSounded = true
        samples.append(sample)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
        let kind: String = sample.cold ? "primo dopo l'avvio" : "motore fermo"
        DiagLog.log("player: play -> suono \(Int((sample.seconds * 1_000).rounded())) ms (\(kind))"
            + " · \(Self.text(sample.steps))")
    }

    private static func text(_ steps: PlaybackEngine.StartTimings) -> String {
        return "sessione \(milliseconds(steps.session)) · attesa dati \(milliseconds(steps.wait))"
            + " · avvio \(milliseconds(steps.start))"
    }

    private static func milliseconds(_ seconds: Double) -> Int { Int((seconds * 1_000).rounded()) }

    /// One report line.
    var summary: String {
        func text(_ cold: Bool) -> String {
            let values: [Sample] = samples.filter { (sample: Sample) -> Bool in sample.cold == cold }
            guard let worst: Sample = values.max(by: { (a: Sample, b: Sample) -> Bool in a.seconds < b.seconds })
            else { return "n 0" }
            return "max \(Self.milliseconds(worst.seconds)) ms (n \(values.count); \(Self.text(worst.steps)))"
        }
        return "play -> suono: primo dopo l'avvio \(text(true)) · poi, a motore fermo \(text(false))"
            + " · obiettivi: primo 150 ms, brano nuovo 120, dalla pausa 100"
    }
}
