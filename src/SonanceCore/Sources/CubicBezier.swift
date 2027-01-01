/// A timing curve as CSS writes it: `cubic-bezier(x1, y1, x2, y2)`, from (0, 0) to (1, 1). Pure, no Foundation. `y1` and
/// `y2` may leave 0...1 (an overshoot); `x1` and `x2` are held inside, so every moment has one value.
public struct CubicBezier: Equatable, Sendable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = CoreMath.clamp(x1, 0, 1)
        self.y1 = y1
        self.x2 = CoreMath.clamp(x2, 0, 1)
        self.y2 = y2
    }

    public static let linear = CubicBezier(0, 0, 1, 1)
    public static let easeOut = CubicBezier(0, 0, 0.58, 1)

    /// Halvings of the parameter: the error is under 1e-14.
    private static let halvings: Int = 48

    /// The eased value at the fraction `x` of the time; exactly 0 before the start (or for NaN) and 1 from the end on.
    public func value(at x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        var low: Double = 0
        var high: Double = 1
        for _ in 0..<Self.halvings {
            let middle: Double = (low + high) / 2
            if Self.component(x1, x2, at: middle) < x {
                low = middle
            } else {
                high = middle
            }
        }
        return Self.component(y1, y2, at: (low + high) / 2)
    }

    private static func component(_ a: Double, _ b: Double, at t: Double) -> Double {
        let s: Double = 1 - t
        let first: Double = 3 * s * s * t * a
        let second: Double = 3 * s * t * t * b
        return first + second + t * t * t
    }
}
