// What of the splash is drawn at a moment (ADR 0061 #12; the times are `MotionToken.SplashLine`). Pure: the app has one
// clock and asks for the picture.

/// The three lines one pen draws without stopping, as lengths.
public struct SplashPen: Equatable, Sendable {
    public let lineOut: Double
    public let groove: Double
    public let ring: Double

    public init(lineOut: Double, groove: Double, ring: Double) {
        self.lineOut = lineOut
        self.groove = groove
        self.ring = ring
    }

    public var total: Double { lineOut + groove + ring }

    /// How much of each line is drawn, 0...1, when the pen has gone `progress` of the whole way.
    public func parts(at progress: Double) -> (lineOut: Double, groove: Double, ring: Double) {
        guard progress > 0 else { return (lineOut: 0, groove: 0, ring: 0) }
        guard progress < 1 else { return (lineOut: 1, groove: 1, ring: 1) }
        let travelled: Double = progress * total
        return (
            lineOut: Self.part(travelled, length: lineOut),
            groove: Self.part(travelled - lineOut, length: groove),
            ring: Self.part(travelled - lineOut - groove, length: ring)
        )
    }

    private static func part(_ travelled: Double, length: Double) -> Double {
        guard travelled > 0 else { return 0 }
        return travelled < length ? travelled / length : 1
    }
}

public struct SplashState: Equatable, Sendable {
    /// The visible range of the thread, fractions of its length.
    public var threadStart: Double
    public var threadEnd: Double
    /// Progress of the wipe over the motto.
    public var motto: Double
    /// How much is drawn of the line out, of the groove and of the ring, fractions of their lengths.
    public var lineOut: Double
    public var groove: Double
    public var ring: Double
    /// Goes a little over 1 before it rests.
    public var dotScale: Double
    /// Opacity of the wordmark; it rises by the same measure.
    public var wordmark: Double

    public init(threadStart: Double, threadEnd: Double, motto: Double, lineOut: Double, groove: Double, ring: Double,
                dotScale: Double, wordmark: Double) {
        self.threadStart = threadStart
        self.threadEnd = threadEnd
        self.motto = motto
        self.lineOut = lineOut
        self.groove = groove
        self.ring = ring
        self.dotScale = dotScale
        self.wordmark = wordmark
    }

    public static let empty = SplashState(
        threadStart: 0, threadEnd: 0, motto: 0, lineOut: 0, groove: 0, ring: 0, dotScale: 0, wordmark: 0)

    /// The finished picture, the only one with Reduce Motion.
    public static let finished = SplashState(
        threadStart: MotionToken.SplashLine.pulledTo, threadEnd: 1, motto: 1, lineOut: 1, groove: 1, ring: 1, dotScale: 1,
        wordmark: 1)
}

public enum SplashTimeline {
    /// `time`: seconds from the first frame.
    public static func state(at time: Double, pen: SplashPen = SplashGeometry.pen) -> SplashState {
        let drawn: (lineOut: Double, groove: Double, ring: Double) = pen.parts(
            at: MotionToken.SplashLine.pen.progress(at: time))
        return SplashState(
            threadStart: MotionToken.SplashLine.pulledTo * MotionToken.SplashLine.pull.progress(at: time),
            threadEnd: MotionToken.SplashLine.thread.progress(at: time),
            motto: MotionToken.SplashLine.motto.progress(at: time),
            lineOut: drawn.lineOut,
            groove: drawn.groove,
            ring: drawn.ring,
            dotScale: MotionToken.SplashLine.dot.progress(at: time),
            wordmark: MotionToken.SplashLine.wordmark.progress(at: time))
    }
}
