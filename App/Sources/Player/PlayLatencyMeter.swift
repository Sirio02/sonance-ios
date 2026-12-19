import AVFoundation
import Foundation
import QuartzCore
import SonanceAudio

/// Play to sound (SPEC 12: 100 ms; slice 5.4): from the command to the moment the first buffer rendered after it
/// reaches the output. The engine's published state gives the host time at which the latest buffer ends at the output;
/// the callbacks counted since the command bring it back to the first one. The motor's start curve and the 20 ms gate
/// fade are part of the sound, not of the wait. The render thread is not touched.
@MainActor
final class PlayLatencyMeter {
    struct Sample: Sendable, Equatable {
        let seconds: Double
        /// The engine did not exist yet: the first play after a launch.
        let cold: Bool
    }

    private(set) var samples: [Sample] = []
    private var task: Task<Void, Never>?

    static let capacity: Int = 50
    static let timeout: Double = 4

    init() {}

    /// Called by the play command (and again by the steps it goes through: the first call counts).
    func begin(cold: Bool, engine: @escaping @MainActor () -> PlaybackEngine?) {
        guard task == nil else { return }
        let asked: Double = CACurrentMediaTime()
        let baseline: UInt64 = engine()?.statistics.callbacks ?? 0
        task = Task { [weak self] in
            defer { self?.task = nil }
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
                self.add(Sample(seconds: seconds, cold: cold))
                return
            }
        }
    }

    /// The self-test judges its own plays only.
    func resetForSelfTest() {
        task?.cancel()
        task = nil
        samples = []
    }

    private func add(_ sample: Sample) {
        samples.append(sample)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
        let kind: String = sample.cold ? "primo dopo l'avvio" : "motore fermo"
        DiagLog.log("player: play -> suono \(Int((sample.seconds * 1_000).rounded())) ms (\(kind))")
    }

    /// One report line.
    var summary: String {
        func text(_ cold: Bool) -> String {
            let values: [Double] = samples.filter { (sample: Sample) -> Bool in sample.cold == cold }
                .map { (sample: Sample) -> Double in sample.seconds }
            guard let worst: Double = values.max() else { return "n 0" }
            return "max \(Int((worst * 1_000).rounded())) ms (n \(values.count))"
        }
        return "play -> suono: primo dopo l'avvio \(text(true)) · dalla pausa \(text(false)) · obiettivo 100 ms"
    }
}
