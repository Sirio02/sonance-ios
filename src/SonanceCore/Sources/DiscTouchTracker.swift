// Finger -> disc rotation (spike S0.3a). Pure, no Foundation, no CoreGraphics.
// Screen coordinates as in UIKit: x right, y down, so `atan2(dy, dx)` grows clockwise and
// clockwise = positive = forward, which is the ScratchController convention.

/// A point in the touch view's coordinate space (points, y down).
public struct DiscPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: DiscPoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// One touch sample: a position and its `UITouch.timestamp` (seconds, unchanged).
public struct TouchSample: Sendable, Equatable {
    public var point: DiscPoint
    public var timestamp: Double

    public init(point: DiscPoint, timestamp: Double) {
        self.point = point
        self.timestamp = timestamp
    }

    public init(x: Double, y: Double, timestamp: Double) {
        self.init(point: DiscPoint(x: x, y: y), timestamp: timestamp)
    }
}

/// Turns finger positions into rotation of the disc around its center.
///
/// - Deltas are unwrapped into `(-pi, pi]`, so crossing the +-180 degree line is seamless.
/// - Dead zone near the spindle (`deadZoneFraction` of the radius): the angle is undefined there,
///   so the tracker holds it and emits no rotation; when the finger leaves the zone the tracking
///   restarts from the exit angle (no jump through the center).
/// - Release velocity: the slope of the accumulated rotation over the last `velocityWindow`
///   seconds of real samples; 0 if the finger was still for more than `stillIntervals` touch
///   intervals before lifting (UIKit sends no events for a resting finger).
/// - Predicted touches: `foldPrediction` stores the extra rotation of a predicted sample; the caller
///   adds it to its last real move (with the last real timestamp) and `takePrediction` gives it
///   back so the first move of the next batch retracts it. Predicted rotation never enters the
///   accumulated rotation or the velocity history.
public struct DiscTouchTracker: Sendable {
    public var center: DiscPoint
    public var radius: Double
    /// Dead zone radius as a fraction of the disc radius.
    public var deadZoneFraction: Double = 0.15
    /// Span of real samples used for the release velocity, seconds.
    public var velocityWindow: Double = 0.040
    /// The finger counts as still after this many touch intervals without motion.
    public var stillIntervals: Double = 2
    /// Lower bound of the stillness limit, seconds.
    public var minimumStillLimit: Double = 0.012
    /// Smallest per-sample rotation that counts as motion, radians (digitizer jitter is below it).
    public var motionThreshold: Double = 0.002
    /// Largest rotation a predicted sample may add, radians.
    public var maximumPredictedRotation: Double = 0.35

    public private(set) var isTracking = false
    /// Angle of the first contact (0 if it was inside the dead zone).
    public private(set) var startAngle: Double = 0
    /// Real rotation since `begin`, radians, clockwise positive.
    public private(set) var rotation: Double = 0
    /// Predicted rotation folded into the last move and not yet retracted, radians.
    public private(set) var predictedRotation: Double = 0
    /// Measured interval between real samples (exponential average), seconds.
    public private(set) var touchInterval: Double = 1.0 / 60.0
    /// Timestamp of the latest real sample.
    public private(set) var lastTimestamp: Double = 0

    private var lastAngle: Double?
    private var lastMotionTimestamp: Double = 0
    private var history: [Entry]
    private var historyNext = 0
    private var historyCount = 0

    private struct Entry: Sendable {
        var timestamp: Double
        var rotation: Double
    }

    private static let historyCapacity = 64

    public init(center: DiscPoint = DiscPoint(x: 0, y: 0), radius: Double = 1) {
        self.center = center
        self.radius = radius
        history = Array(repeating: Entry(timestamp: 0, rotation: 0), count: Self.historyCapacity)
    }

    /// Angle of `point` around the center in radians, `(-pi, pi]`; `nil` inside the dead zone.
    public func angle(of point: DiscPoint) -> Double? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let squared = dx * dx + dy * dy
        let dead = max(deadZoneFraction, 0) * radius
        guard squared > 0, squared >= dead * dead else { return nil }
        return CoreMath.angle(y: dy, x: dx)
    }

    /// `point` lies on the disc (within `radius * (1 + tolerance)`).
    public func contains(_ point: DiscPoint, tolerance: Double = 0) -> Bool {
        center.distance(to: point) <= radius * (1 + tolerance)
    }

    /// Starts a gesture at the first contact. Returns its angle (0 inside the dead zone).
    @discardableResult
    public mutating func begin(_ sample: TouchSample) -> Double {
        isTracking = true
        rotation = 0
        predictedRotation = 0
        historyNext = 0
        historyCount = 0
        lastAngle = angle(of: sample.point)
        startAngle = lastAngle ?? 0
        lastTimestamp = sample.timestamp
        lastMotionTimestamp = sample.timestamp
        push(Entry(timestamp: sample.timestamp, rotation: 0))
        return startAngle
    }

    /// Adds one real (coalesced) sample and returns its rotation in radians (0 in the dead zone).
    public mutating func add(_ sample: TouchSample) -> Double {
        guard isTracking else { return 0 }
        let current = angle(of: sample.point)
        var delta = 0.0
        if let current, let lastAngle {
            delta = CoreMath.wrapPi(current - lastAngle)
        }
        lastAngle = current
        let interval = sample.timestamp - lastTimestamp
        if interval > 0.001 && interval < 0.1 {
            touchInterval += 0.25 * (interval - touchInterval)
        }
        if sample.timestamp > lastTimestamp { lastTimestamp = sample.timestamp }
        rotation += delta
        if abs(delta) > motionThreshold { lastMotionTimestamp = sample.timestamp }
        push(Entry(timestamp: sample.timestamp, rotation: rotation))
        return delta
    }

    /// Computes and stores the extra rotation of a predicted sample (relative to the latest real
    /// sample), clamped to `maximumPredictedRotation`. Returns it; 0 if it cannot be predicted
    /// (dead zone, not tracking).
    public mutating func foldPrediction(_ predicted: TouchSample) -> Double {
        guard isTracking, let lastAngle, let target = angle(of: predicted.point) else {
            predictedRotation = 0
            return 0
        }
        let extra = CoreMath.clamp(
            CoreMath.wrapPi(target - lastAngle), -maximumPredictedRotation, maximumPredictedRotation)
        predictedRotation = extra
        return extra
    }

    /// Returns the outstanding predicted rotation and clears it (the caller retracts it).
    public mutating func takePrediction() -> Double {
        let value = predictedRotation
        predictedRotation = 0
        return value
    }

    /// Seconds of stillness after which the release velocity is 0.
    public var stillLimit: Double {
        max(stillIntervals * touchInterval, minimumStillLimit)
    }

    /// Angular velocity at release, radians per second (clockwise positive).
    public func releaseVelocity(at timestamp: Double) -> Double {
        guard historyCount >= 2 else { return 0 }
        if timestamp - lastMotionTimestamp > stillLimit { return 0 }
        let newest = entry(0)
        let windowStart = newest.timestamp - velocityWindow
        var reference = entry(1)
        var k = 1
        while k < historyCount {
            reference = entry(k)
            if reference.timestamp <= windowStart { break }
            k += 1
        }
        let span = newest.timestamp - reference.timestamp
        guard span > 0.001 else { return 0 }
        let velocity = (newest.rotation - reference.rotation) / span
        return velocity.isFinite ? velocity : 0
    }

    /// Ends the gesture.
    public mutating func end() {
        isTracking = false
        lastAngle = nil
        predictedRotation = 0
    }

    private mutating func push(_ value: Entry) {
        history[historyNext] = value
        historyNext = (historyNext + 1) % Self.historyCapacity
        historyCount = min(historyCount + 1, Self.historyCapacity)
    }

    /// `age` 0 = newest.
    private func entry(_ age: Int) -> Entry {
        let index = (historyNext - 1 - age + 2 * Self.historyCapacity) % Self.historyCapacity
        return history[index]
    }
}
