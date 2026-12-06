// Motion tokens (ADR 0026, docs/DESIGN.md "Motion"). Pure values; the app maps them to SwiftUI / Core
// Animation. Transforms and opacity only; Reduce Motion turns autonomous motion into `reducedCrossFade`.

public enum MotionToken {
    /// A spring by perceptual duration and bounce (SwiftUI `.spring(duration:bounce:)`).
    public struct Spring: Equatable, Sendable {
        public var duration: Double
        public var bounce: Double

        public init(duration: Double, bounce: Double) {
            self.duration = duration
            self.bounce = bounce
        }
    }

    /// Mini-vinyl <-> player (slice 3.3: from 0.30 s; p95 of the measured transition <= 333 ms).
    public static let flight = Spring(duration: 0.28, bounce: 0)
    /// Panels, sheets, tab indicator.
    public static let standard = Spring(duration: 0.35, bounce: 0)
    /// Like heart, snap of the mini-vinyl.
    public static let emphasis = Spring(duration: 0.45, bounce: 0.15)
    /// Press states and small fades: ease-out, seconds.
    public static let quick = 0.18
    /// What flights and the splash become with Reduce Motion: a cross-fade, seconds.
    public static let reducedCrossFade = 0.2

    /// The splash (ADR 0025): rings propagate once from the label, then the wordmark fades in.
    public enum Splash {
        public static let total = 1.8
        public static let ringStagger = 0.12
        public static let wordmarkFade = 0.4
    }
}
