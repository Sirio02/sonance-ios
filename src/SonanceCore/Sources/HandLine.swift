// The hand line (ADR 0061 #3-#4, docs/DESIGN.md "The hand line"): every line we draw is a centre line through a few
// control points with a width that grows along it, turned here into filled polygons. Pure, no Foundation: the app only
// fills the result. Coordinates are y-down; angles are degrees, 0 = east, clockwise on screen.

public struct HandPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// One stroke of the pen. Each span is its own curve through its control points (they meet at corners and cusps).
public struct HandStroke: Sendable, Equatable {
    public var spans: [[HandPoint]]
    public var startWidth: Double
    public var endWidth: Double

    public init(spans: [[HandPoint]], startWidth: Double, endWidth: Double) {
        self.spans = spans
        self.startWidth = startWidth
        self.endWidth = endWidth
    }
}

public enum HandShape: Sendable, Equatable {
    case stroke(HandStroke)
    case dot(center: HandPoint, radius: Double)
    /// A closed fill with straight edges; the last point joins the first by itself.
    case polygon([HandPoint])
}

public enum HandLine {
    /// Sides of the disc set down at every sample (round joins and caps), and of a dot.
    static let jointSides: Int = 16
    static let dotSides: Int = 24
    /// Pieces shorter than this have no direction: they are skipped.
    private static let shortest: Double = 1e-9

    // MARK: Centre lines

    /// Control points of a circle that does not close: the radius changes by the fraction `grow` along the sweep.
    /// One point every `every` degrees or a little more (the count is rounded down), at least three.
    public static func arc(center: HandPoint, radius: Double, from start: Double, sweep: Double,
                           grow: Double = 0, every: Double = 30) -> [HandPoint] {
        let wanted: Double = every > 0 ? abs(sweep) / every : 0
        let count: Int = wanted.isFinite ? max(2, Int(min(wanted, 100_000))) : 2
        var points: [HandPoint] = []
        points.reserveCapacity(count + 1)
        for index in 0...count {
            let t: Double = Double(index) / Double(count)
            let r: Double = radius * (1 + grow * t)
            let angle: Double = (start + sweep * t) * Double.pi / 180
            points.append(HandPoint(x: center.x + r * CoreMath.cosine(angle), y: center.y + r * CoreMath.sine(angle)))
        }
        return points
    }

    /// A straight line as a hand draws it: the midpoint moved sideways by `bow` (less when shorter than 14).
    public static func bowed(_ a: HandPoint, _ b: HandPoint, bow: Double = 0.22) -> [HandPoint] {
        let dx: Double = b.x - a.x
        let dy: Double = b.y - a.y
        let measured: Double = distance(a, b)
        let span: Double = measured > 0 ? measured : 1
        let offset: Double = bow * min(span / 14, 1)
        let middle = HandPoint(x: (a.x + b.x) / 2 - dy / span * offset, y: (a.y + b.y) / 2 + dx / span * offset)
        return [a, middle, b]
    }

    /// A line with corners: one bowed span per side.
    public static func corners(_ points: [HandPoint], bow: Double = 0.16) -> [[HandPoint]] {
        guard points.count > 1 else { return [] }
        var spans: [[HandPoint]] = []
        for index in 1..<points.count {
            spans.append(bowed(points[index - 1], points[index], bow: bow))
        }
        return spans
    }

    /// Points along the spans, `perSpan` for each pair of control points, plus the last point of every span.
    public static func samples(_ spans: [[HandPoint]], perSpan: Int = 8) -> [HandPoint] {
        let steps: Int = max(1, perSpan)
        var result: [HandPoint] = []
        for span in spans {
            guard let last: HandPoint = span.last else { continue }
            for index in 0..<(span.count - 1) {
                let before: HandPoint = span[max(index - 1, 0)]
                let after: HandPoint = span[min(index + 2, span.count - 1)]
                appendCurve(before, span[index], span[index + 1], after, steps: steps, to: &result)
            }
            result.append(last)
        }
        return result
    }

    public static func length(_ points: [HandPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total: Double = 0
        for index in 1..<points.count {
            total += distance(points[index - 1], points[index])
        }
        return total
    }

    /// A filled circle as a brush leaves it: a closed curve through `points` points, sampled to a polygon (8 per
    /// span; the last point joins the first by itself). `phase` turns the unevenness, `rough` scales it.
    public static func blob(center: HandPoint, radius: Double, phase: Double = 0, rough: Double = 1,
                            points count: Int = 14) -> [HandPoint] {
        guard count > 2 else { return [] }
        var knots: [HandPoint] = []
        knots.reserveCapacity(count)
        for index in 0..<count {
            let t: Double = 2 * Double.pi * Double(index) / Double(count)
            let second: Double = 0.035 * CoreMath.sine(2 * t + 1.1 + phase)
            let third: Double = 0.022 * CoreMath.sine(3 * t + 4.0 + phase)
            let fifth: Double = 0.012 * CoreMath.sine(5 * t + 2.0)
            let r: Double = radius * (1 + rough * (second + third + fifth))
            knots.append(HandPoint(x: center.x + r * CoreMath.cosine(t), y: center.y + r * CoreMath.sine(t)))
        }
        var result: [HandPoint] = []
        result.reserveCapacity(count * 8)
        for index in 0..<count {
            appendCurve(knots[(index + count - 1) % count], knots[index], knots[(index + 1) % count],
                        knots[(index + 2) % count], steps: 8, to: &result)
        }
        return wound(result)
    }

    // MARK: Outlines

    /// The filled outline of the part of a line between two fractions of its length: polygons to fill together,
    /// non-zero, all wound the same way. The width is linear in the length of the WHOLE line, so a part is exactly
    /// as wide as it is in the full line. Empty for an empty part or a line without length.
    public static func outline(_ samples: [HandPoint], startWidth: Double, endWidth: Double,
                               from: Double = 0, to: Double = 1) -> [[HandPoint]] {
        let total: Double = length(samples)
        guard total.isFinite, total > shortest, from.isFinite, to.isFinite else { return [] }
        let start: Double = CoreMath.clamp(from, 0, 1) * total
        let end: Double = CoreMath.clamp(to, 0, 1) * total
        guard end > start else { return [] }

        func halfWidth(_ at: Double) -> Double {
            (startWidth + (endWidth - startWidth) * at / total) / 2
        }

        var polygons: [[HandPoint]] = []
        polygons.reserveCapacity(samples.count * 2)
        var segmentStart: Double = 0
        for index in 1..<samples.count {
            let a: HandPoint = samples[index - 1]
            let b: HandPoint = samples[index]
            let span: Double = distance(a, b)
            let origin: Double = segmentStart
            segmentStart += span
            let first: Double = max(origin, start)
            let second: Double = min(segmentStart, end)
            guard span > shortest, second - first > shortest else { continue }
            let ux: Double = (b.x - a.x) / span
            let uy: Double = (b.y - a.y) / span
            let p = HandPoint(x: a.x + ux * (first - origin), y: a.y + uy * (first - origin))
            let q = HandPoint(x: a.x + ux * (second - origin), y: a.y + uy * (second - origin))
            let hp: Double = halfWidth(first)
            let hq: Double = halfWidth(second)
            if polygons.isEmpty { polygons.append(disc(p, radius: hp, sides: jointSides)) }
            // The left normal is (-uy, ux); this order has a positive signed area, like the discs.
            polygons.append([
                HandPoint(x: p.x + uy * hp, y: p.y - ux * hp),
                HandPoint(x: q.x + uy * hq, y: q.y - ux * hq),
                HandPoint(x: q.x - uy * hq, y: q.y + ux * hq),
                HandPoint(x: p.x - uy * hp, y: p.y + ux * hp),
            ])
            polygons.append(disc(q, radius: hq, sides: jointSides))
        }
        return polygons
    }

    /// The same for a stroke, through its curves.
    public static func outline(_ stroke: HandStroke, from: Double = 0, to: Double = 1) -> [[HandPoint]] {
        outline(samples(stroke.spans), startWidth: stroke.startWidth, endWidth: stroke.endWidth, from: from, to: to)
    }

    public static func outline(_ shape: HandShape) -> [[HandPoint]] {
        switch shape {
        case .stroke(let stroke):
            return outline(stroke, from: 0, to: 1)
        case .dot(let center, let radius):
            return radius > 0 ? [disc(center, radius: radius, sides: dotSides)] : []
        case .polygon(let points):
            return points.count > 2 ? [wound(points)] : []
        }
    }

    /// Shoelace area; positive = clockwise on screen, the winding of every outline here.
    public static func signedArea(_ polygon: [HandPoint]) -> Double {
        guard var previous: HandPoint = polygon.last else { return 0 }
        var twice: Double = 0
        for point in polygon {
            twice += previous.x * point.y - point.x * previous.y
            previous = point
        }
        return twice / 2
    }

    // MARK: Parts

    /// The polygon in the common winding.
    static func wound(_ polygon: [HandPoint]) -> [HandPoint] {
        signedArea(polygon) < 0 ? Array(polygon.reversed()) : polygon
    }

    private static func disc(_ center: HandPoint, radius: Double, sides: Int) -> [HandPoint] {
        var points: [HandPoint] = []
        points.reserveCapacity(sides)
        for index in 0..<sides {
            let angle: Double = 2 * Double.pi * Double(index) / Double(sides)
            points.append(HandPoint(x: center.x + radius * CoreMath.cosine(angle),
                                    y: center.y + radius * CoreMath.sine(angle)))
        }
        return points
    }

    private static func distance(_ a: HandPoint, _ b: HandPoint) -> Double {
        let dx: Double = b.x - a.x
        let dy: Double = b.y - a.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// One piece of a uniform Catmull-Rom curve from `p1` to `p2`, as a Bezier: `steps` points, `p2` left out.
    private static func appendCurve(_ p0: HandPoint, _ p1: HandPoint, _ p2: HandPoint, _ p3: HandPoint,
                                    steps: Int, to result: inout [HandPoint]) {
        let c1 = HandPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
        let c2 = HandPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
        for step in 0..<steps {
            let t: Double = Double(step) / Double(steps)
            let s: Double = 1 - t
            let w0: Double = s * s * s
            let w1: Double = 3 * s * s * t
            let w2: Double = 3 * s * t * t
            let w3: Double = t * t * t
            let x: Double = w0 * p1.x + w1 * c1.x + w2 * c2.x + w3 * p2.x
            let y: Double = w0 * p1.y + w1 * c1.y + w2 * c2.y + w3 * p2.y
            result.append(HandPoint(x: x, y: y))
        }
    }
}
