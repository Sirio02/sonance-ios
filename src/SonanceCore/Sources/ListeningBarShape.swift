// The bar of the listening chart (docs/DESIGN.md "Ascolti"): a round, slightly uneven top and flanks that drift by a
// point, flat on the axis. Pure, no Foundation. y down, clockwise on screen.

/// The hand is in the top and in the flanks, never in the height: the highest point is exactly the value.
public enum ListeningBarShape {
    /// Drawings. A bar takes the one of its place in the chart.
    public static let variants: Int = drawings.count
    /// Up to this width a bar has a plain half round top and straight flanks: unevenness would look like a fault.
    public static let plainUpTo: Double = 9
    /// From this width on the hand is whole; in between it grows.
    public static let wholeFrom: Double = 22
    /// How far a flank moves inwards, in points, at most.
    public static let drift: Double = 1

    /// The largest radius of the top before a drawing's own factor, in points: a wide bar is not a dome.
    private static let largestRadius: Double = 8
    /// A bar lower than this drifts less, or it would look like a pebble.
    private static let tall: Double = 40

    /// The closed outline in a box from (0, 0) to (`width`, `height`): the value is y = 0, the axis is y = `height`. The
    /// last point joins the first by itself, along the axis. Empty without a width or a height: a zero is nothing.
    public static func outline(width: Double, height: Double, variant: Int) -> [HandPoint] {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return [] }
        let drawing: Drawing = drawings[((variant % variants) + variants) % variants]
        let hand: Double = CoreMath.clamp((width - plainUpTo) / (wholeFrom - plainUpTo), 0, 1)
        let reach: Double = drift * hand * min(height / tall, 1)

        // Half the width when plain, a flatter top when the hand is whole.
        let common: Double = min(width * (0.5 - 0.23 * hand), largestRadius)
        let leftRadius: Double = min(common * (1 + (drawing.left.radius - 1) * hand), height * 0.6)
        let rightRadius: Double = min(common * (1 + (drawing.right.radius - 1) * hand), height * 0.6)
        // 0.5523 is a quarter of a circle; more is squarer.
        let fullness: Double = 0.5523 + 0.0677 * hand
        let peak: HandPoint = HandPoint(x: width * (0.5 + drawing.lean * hand), y: 0)

        let left: Flank = Flank(drawing.left, edge: 0, inwards: reach, radius: leftRadius, height: height)
        let right: Flank = Flank(drawing.right, edge: width, inwards: -reach, radius: rightRadius, height: height)
        let leftTurn: HandPoint = HandPoint(x: left.shoulder.x, y: leftRadius * (1 - fullness))
        let rightTurn: HandPoint = HandPoint(x: right.shoulder.x, y: rightRadius * (1 - fullness))
        let beforePeak: HandPoint = HandPoint(x: peak.x + (left.shoulder.x - peak.x) * fullness, y: 0)
        let afterPeak: HandPoint = HandPoint(x: peak.x + (right.shoulder.x - peak.x) * fullness, y: 0)

        var points: [HandPoint] = []
        points.reserveCapacity(2 * (flankSteps + topSteps) + 1)
        append(left.base, left.low, left.high, left.shoulder, steps: flankSteps, to: &points)
        append(left.shoulder, leftTurn, beforePeak, peak, steps: topSteps, to: &points)
        append(peak, afterPeak, rightTurn, right.shoulder, steps: topSteps, to: &points)
        append(right.shoulder, right.high, right.low, right.base, steps: flankSteps, to: &points)
        points.append(right.base)
        return points
    }

    // MARK: The drawings

    private struct Side {
        /// How far the flank stays inside the box at its top, half way and on the axis, in parts of the drift.
        let top: Double
        let middle: Double
        let base: Double
        /// Of its corner, over the common one.
        let radius: Double
    }

    private struct Drawing {
        let left: Side
        let right: Side
        /// Where the highest point is, from the middle, in parts of the width.
        let lean: Double
    }

    private static let drawings: [Drawing] = [
        Drawing(left: Side(top: 0.10, middle: 0.75, base: 0.20, radius: 1.00),
                right: Side(top: 0.45, middle: 0.00, base: 0.70, radius: 1.22), lean: -0.055),
        Drawing(left: Side(top: 0.60, middle: 0.05, base: 0.45, radius: 1.20),
                right: Side(top: 0.00, middle: 0.80, base: 0.25, radius: 0.94), lean: 0.050),
        Drawing(left: Side(top: 0.00, middle: 0.55, base: 0.95, radius: 0.92),
                right: Side(top: 0.55, middle: 0.15, base: 0.10, radius: 1.12), lean: -0.030),
        Drawing(left: Side(top: 0.35, middle: 0.00, base: 0.60, radius: 1.14),
                right: Side(top: 0.20, middle: 0.70, base: 0.90, radius: 0.98), lean: 0.065),
        Drawing(left: Side(top: 0.80, middle: 0.30, base: 0.00, radius: 1.04),
                right: Side(top: 0.05, middle: 0.55, base: 0.35, radius: 1.24), lean: -0.045),
        Drawing(left: Side(top: 0.05, middle: 0.65, base: 0.40, radius: 0.96),
                right: Side(top: 0.75, middle: 0.20, base: 0.00, radius: 1.10), lean: 0.035),
        Drawing(left: Side(top: 0.50, middle: 0.10, base: 0.85, radius: 1.18),
                right: Side(top: 0.10, middle: 0.60, base: 0.15, radius: 1.02), lean: -0.060),
    ]

    // MARK: Geometry

    private static let flankSteps: Int = 8
    private static let topSteps: Int = 10

    /// One flank as a cubic curve, upright where the top begins.
    private struct Flank {
        let base: HandPoint
        let low: HandPoint
        let high: HandPoint
        let shoulder: HandPoint

        /// `edge`: the side of the box; `inwards`: one drift, with the sign that leads inside.
        init(_ side: Side, edge: Double, inwards: Double, radius: Double, height: Double) {
            let length: Double = height - radius
            let pull: Double = side.middle * 1.5 - (side.top + side.base) * 0.25
            let shoulderX: Double = edge + side.top * inwards
            base = HandPoint(x: edge + side.base * inwards, y: height)
            low = HandPoint(x: edge + pull * inwards, y: height - length * 0.35)
            high = HandPoint(x: shoulderX, y: radius + length * 0.35)
            shoulder = HandPoint(x: shoulderX, y: radius)
        }
    }

    /// `steps` points of a cubic curve, its end left out.
    private static func append(
        _ p0: HandPoint, _ p1: HandPoint, _ p2: HandPoint, _ p3: HandPoint, steps: Int, to points: inout [HandPoint]
    ) {
        for step in 0..<steps {
            points.append(HandFrames.cubic(p0, p1, p2, p3, Double(step) / Double(steps)))
        }
    }
}
