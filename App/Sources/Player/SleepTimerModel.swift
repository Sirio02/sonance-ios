import Foundation
import Observation
import SonanceCore

/// The sleep timer (slice 5.3a, ADR 0039): the pure `SleepTimer` plus the clock and the waiting. The player gives
/// the two effects (fade volume, stop). Not kept between launches.
@MainActor
@Observable
final class SleepTimerModel {
    private(set) var timer: SleepTimer = SleepTimer()

    /// Output gain of the fade (1 = untouched).
    @ObservationIgnored var onGain: ((Double) -> Void)?
    /// The time is over: stop now (the gain is already 0).
    @ObservationIgnored var onExpire: (() -> Void)?
    /// "Fine del brano" was switched on or off: the engine window must lose, or get back, the following tracks.
    @ObservationIgnored var onTrackEndModeChange: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let clock: @MainActor () -> Double

    init(clock: @escaping @MainActor () -> Double = { SleepTimerModel.monotonicSeconds() }) {
        self.clock = clock
    }

    /// Seconds of a clock that also runs while the device sleeps and ignores changes of the wall clock.
    static func monotonicSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    var isActive: Bool { timer.isActive }
    var stopsAtTrackEnd: Bool { timer.stopsAtTrackEnd }
    /// Seconds left of a timed stop (read it inside a `TimelineView`: it does not change by itself).
    var remaining: Double? { timer.remaining(now: clock()) }

    func start(minutes: Int) {
        update { (timer: inout SleepTimer) in timer.start(seconds: Double(minutes) * 60, now: clock()) }
        DiagLog.log("sleep: \(minutes) min")
        run()
    }

    func startEndOfTrack() {
        update { (timer: inout SleepTimer) in timer.startEndOfTrack() }
        DiagLog.log("sleep: end of track")
    }

    /// Off, with the volume back at once (`keepGain`: the caller is stopping the sound itself).
    func cancel(keepGain: Bool = false) {
        guard timer.isActive else { return }
        update { (timer: inout SleepTimer) in timer.cancel() }
        if !keepGain { onGain?(1) }
        DiagLog.log("sleep: off")
    }

    /// Output gain of this instant (an engine start puts the volume back to 1: the player applies this again).
    var gain: Double { timer.gain(now: clock()) }

    /// "Fine del brano" did its work: off, without the callbacks (the player is already stopping).
    func trackEnded() {
        timer.cancel()
        DiagLog.log("sleep: track ended")
    }

    /// The user gave the player a command. During the fade (or past the time) someone is still listening: the timer
    /// goes off. Before the fade it goes on.
    func userActed(keepGain: Bool = false) {
        if timer.isFading(now: clock()) { cancel(keepGain: keepGain) }
    }

    private func update(_ change: (inout SleepTimer) -> Void) {
        task?.cancel()
        task = nil
        let wasTrackEnd: Bool = timer.stopsAtTrackEnd
        let wasFading: Bool = timer.isFading(now: clock())
        var next: SleepTimer = timer
        change(&next)
        timer = next
        if wasFading && next.isActive { onGain?(1) }  // restarted during its own fade
        if wasTrackEnd != next.stopsAtTrackEnd { onTrackEndModeChange?() }
    }

    private func run() {
        task = Task { @MainActor [weak self] in
            while let wait: Double = self?.nextWait() {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled, self.timer.isExpired(now: self.clock()) else { return }
            self.task = nil
            self.timer.cancel()
            DiagLog.log("sleep: time over")
            self.onExpire?()
        }
    }

    /// Applies the gain of this instant and says how long to wait for the next one; nil when the time is over.
    private func nextWait() -> Double? {
        let now: Double = clock()
        if timer.isFading(now: now) { onGain?(timer.gain(now: now)) }
        return timer.nextCheck(now: now)
    }
}
