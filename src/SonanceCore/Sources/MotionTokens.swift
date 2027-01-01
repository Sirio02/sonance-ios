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
    /// The ring that leaves the heart: ease-out, seconds.
    public static let heartRing: Double = 0.6
    /// Press states and small fades: ease-out, seconds.
    public static let quick = 0.18
    /// The accent when the record changes: ease-in-out, seconds.
    public static let colour: Double = 0.5
    /// Cross-fade between two tabs: ease-out, seconds.
    public static let tabFade: Double = 0.18
    /// What flights and the splash become with Reduce Motion: a cross-fade, seconds.
    public static let reducedCrossFade = 0.2

    /// A stretch of time with its curve, seconds from the first frame.
    public struct Window: Equatable, Sendable {
        public let start: Double
        public let end: Double
        public let curve: CubicBezier

        public init(from start: Double, to end: Double, curve: CubicBezier = .linear) {
            self.start = start
            self.end = end
            self.curve = curve
        }

        /// Exactly 0 up to `start`, exactly 1 from `end` on; a curve may go over 1 in between.
        public func progress(at time: Double) -> Double {
            guard time > start else { return 0 }
            guard time < end else { return 1 }
            return curve.value(at: (time - start) / (end - start))
        }
    }

    /// The splash as one line (ADR 0061 #12), seconds from the first frame: the thread falls, the motto writes itself, one
    /// pen draws the way up, the groove and the ring; meanwhile the thread is pulled away and the wordmark fades in.
    public enum SplashLine {
        public static let thread = Window(from: 0.10, to: 0.75, curve: CubicBezier(0.3, 0.35, 0.5, 0.8))
        public static let motto = Window(from: 0.75, to: 1.30)
        public static let pen = Window(from: 1.30, to: 2.20, curve: CubicBezier(0.3, 0.12, 0.3, 1))
        public static let pull = Window(from: 1.95, to: 2.40, curve: CubicBezier(0.5, 0, 0.3, 1))
        public static let wordmark = Window(from: 2.00, to: 2.40, curve: .easeOut)
        /// The curve goes 8 % over.
        public static let dot = Window(from: 2.10, to: 2.35, curve: CubicBezier(0.3, 1.5, 0.5, 1))
        /// The thread is pulled up to this fraction of its length: the rest stays in the "L".
        public static let pulledTo: Double = 0.93
        /// Everything is still from here on.
        public static let limit: Double = 2.40
        /// The finished picture stays this long, then the splash fades out.
        public static let hold: Double = 0.25
        public static let exitFade: Double = 0.30
        /// From the first frame until the splash is gone.
        public static let total: Double = limit + hold + exitFade
        /// With Reduce Motion: the finished picture for this long, then `reducedCrossFade`.
        public static let reducedHold: Double = 1.0
    }
}
