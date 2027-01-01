// The hand square of a cover and the hand circle of an artist (docs/DESIGN.md "Frames"): closed outlines in the unit
// box, touching its four sides, and the line that goes with them. Pure, no Foundation. y down, clockwise on screen.

public enum HandFrameForm: Sendable, Hashable, CaseIterable {
    case square
    case circle
}

/// How far the hand wanders is not a fraction: a large picture drifts by more points, but by less of its side.
public enum HandFrameScale: Sendable, Hashable, CaseIterable {
    /// Rows, up to 64 pt.
    case small
    /// Tiles and strips, up to 200 pt.
    case medium
    /// The picture of a page.
    case large

    public init(points: Double) {
        if points <= 64 {
            self = .small
        } else if points <= 200 {
            self = .medium
        } else {
            self = .large
        }
    }
}

/// Where the line of a frame runs.
public enum HandFrameLine: Sendable, Hashable, CaseIterable {
    /// Inside a square, along its edge: it keeps a dark cover apart from the ink. An edge light, not a groove: it closes.
    case rim
    /// On the edge of a small circle.
    case edge
    /// Around a large circle, a groove that comes nearer while it turns.
    case groove
}

public enum HandFrames {
    /// Drawings of each form. An item keeps its own (`variant(for:)`): a column of covers is not one stamp repeated.
    public static let variants: Int = 3
    /// From this size on an artist's picture has the line around it, below it on the edge.
    public static let grooveFrom: Double = 80
    /// The rim of a cover, laid with "lighten": it shows on a dark cover only.
    public static let rimColor: OKLCH = OKLCH(l: 0.39, c: 0.016, h: 55 * Double.pi / 180)

    /// Always the same for the same key (FNV-1a), on every launch; 0 without a key.
    public static func variant(for key: String?) -> Int {
        guard let key: String = key else { return 0 }
        var hash: UInt32 = 2_166_136_261
        for byte: UInt8 in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        // The low bits of FNV are its weakest.
        return Int((hash >> 8) % UInt32(variants))
    }

    // MARK: Outlines

    /// The closed outline: the last point joins the first by itself.
    public static func outline(_ form: HandFrameForm, variant: Int, scale: HandFrameScale) -> [HandPoint] {
        let index: Int = min(max(variant, 0), variants - 1)
        switch form {
        case .square:
            return square(squares[index], corner: corner(scale), drift: squareDrift(scale))
        case .circle:
            return circle(circles[index], drift: circleDrift(scale))
        }
    }

    /// The line of a frame shown `points` wide, in the unit box of its outline: polygons to fill together, non-zero. A
    /// circle's line never closes and grows along the way. The rim is a closed band, its outer edge the outline itself:
    /// the outline, then its inner edge wound the other way.
    public static func line(_ place: HandFrameLine, variant: Int, points: Double) -> [[HandPoint]] {
        guard points.isFinite, points > 0 else { return [] }
        let index: Int = min(max(variant, 0), variants - 1)
        let form: HandFrameForm = place == .rim ? .square : .circle
        let edge: [HandPoint] = outline(form, variant: index, scale: HandFrameScale(points: points))
        // A groove is twice as heavy around a page's picture as around a tile. A rim is a hint: the same at every size.
        let weight: Double = max(1, points / 160)
        let startWidth: Double
        let endWidth: Double
        let startAway: Double
        let endAway: Double
        switch place {
        case .rim:
            return band(
                inside: edge, thinnestAt: squares[index].lineStart, from: 0.6 / points, to: 1.2 / points)
        case .edge:
            startWidth = 0.6
            endWidth = 1.25
            startAway = -0.3
            endAway = -0.8
        case .groove:
            startWidth = 0.7 * weight
            endWidth = 1.7 * weight
            startAway = 2.8 * weight
            endAway = 1.6 * weight
        }
        return ribbon(
            along: edge, from: circles[index].lineStart, startAway: startAway / points, endAway: endAway / points,
            startWidth: startWidth / points, endWidth: endWidth / points)
    }

    // MARK: The drawings

    /// Clockwise from the top left corner and from the top side.
    private struct Square {
        /// How far each corner stays inside the box, across and down, in parts of the drift.
        let inset: [HandPoint]
        /// Each corner's radius, over the common one.
        let radius: [Double]
        /// Each side's bow, positive outwards, in parts of the drift, and where along the side it is.
        let bow: [Double]
        let bowAt: [Double]
        let lineStart: Double
    }

    private struct Circle {
        let second: Double
        let third: Double
        let fifth: Double
        let lineStart: Double
    }

    private static let squares: [Square] = [
        Square(inset: [HandPoint(x: 0, y: 0.75), HandPoint(x: 0.35, y: 0), HandPoint(x: 0, y: 0.45), HandPoint(x: 0.7, y: 0.1)],
               radius: [1, 1.28, 0.86, 1.12], bow: [0.5, -0.35, 0.6, 0.3], bowAt: [0.42, 0.6, 0.56, 0.45], lineStart: 0.10),
        Square(inset: [HandPoint(x: 0.6, y: 0), HandPoint(x: 0, y: 0.6), HandPoint(x: 0.5, y: 0.1), HandPoint(x: 0, y: 0.55)],
               radius: [1.22, 0.88, 1.14, 0.96], bow: [-0.3, 0.5, 0.35, 0.55], bowAt: [0.55, 0.4, 0.45, 0.6], lineStart: 0.37),
        Square(inset: [HandPoint(x: 0.1, y: 0.3), HandPoint(x: 0.6, y: 0.55), HandPoint(x: 0, y: 0), HandPoint(x: 0.45, y: 0.6)],
               radius: [0.9, 1.1, 1.26, 1], bow: [0.6, 0.4, -0.3, 0.45], bowAt: [0.6, 0.52, 0.42, 0.4], lineStart: 0.64),
    ]

    private static let circles: [Circle] = [
        Circle(second: 0.4, third: 2.2, fifth: 1.0, lineStart: 0.82),
        Circle(second: 2.5, third: 0.3, fifth: 4.1, lineStart: 0.05),
        Circle(second: 4.4, third: 5.0, fifth: 2.6, lineStart: 0.30),
    ]

    private static func corner(_ scale: HandFrameScale) -> Double {
        switch scale {
        case .small: return 0.075
        case .medium: return 0.058
        case .large: return 0.048
        }
    }

    private static func squareDrift(_ scale: HandFrameScale) -> Double {
        switch scale {
        case .small: return 0.018
        case .medium: return 0.012
        case .large: return 0.008
        }
    }

    private static func circleDrift(_ scale: HandFrameScale) -> Double {
        switch scale {
        case .small: return 0.018
        case .medium: return 0.014
        case .large: return 0.010
        }
    }

    // MARK: Geometry

    /// One side: a quadratic curve from corner to corner.
    private struct Side {
        let a: HandPoint
        let c: HandPoint
        let b: HandPoint

        func point(_ t: Double) -> HandPoint {
            let s: Double = 1 - t
            let wa: Double = s * s
            let wc: Double = 2 * s * t
            let wb: Double = t * t
            return HandPoint(x: wa * a.x + wc * c.x + wb * b.x, y: wa * a.y + wc * c.y + wb * b.y)
        }

        /// The direction of travel, one long.
        func direction(_ t: Double) -> HandPoint {
            let x: Double = (1 - t) * (c.x - a.x) + t * (b.x - c.x)
            let y: Double = (1 - t) * (c.y - a.y) + t * (b.y - c.y)
            return HandFrames.unit(x, y)
        }
    }

    private static func square(_ drawing: Square, corner: Double, drift: Double) -> [HandPoint] {
        let steps: Int = 10
        let box: [HandPoint] = [
            HandPoint(x: 0, y: 0), HandPoint(x: 1, y: 0), HandPoint(x: 1, y: 1), HandPoint(x: 0, y: 1),
        ]
        let outwards: [HandPoint] = [
            HandPoint(x: 0, y: -1), HandPoint(x: 1, y: 0), HandPoint(x: 0, y: 1), HandPoint(x: -1, y: 0),
        ]
        var corners: [HandPoint] = []
        for index in 0..<4 {
            let inset: HandPoint = drawing.inset[index]
            let across: Double = box[index].x == 0 ? inset.x : -inset.x
            let down: Double = box[index].y == 0 ? inset.y : -inset.y
            corners.append(HandPoint(x: box[index].x + across * drift, y: box[index].y + down * drift))
        }
        var sides: [Side] = []
        for index in 0..<4 {
            let a: HandPoint = corners[index]
            let b: HandPoint = corners[(index + 1) % 4]
            let t: Double = drawing.bowAt[index]
            // A quadratic curve goes half way to its control point.
            let bow: Double = drawing.bow[index] * 2 * drift
            let x: Double = a.x + (b.x - a.x) * t + outwards[index].x * bow
            let y: Double = a.y + (b.y - a.y) * t + outwards[index].y * bow
            sides.append(Side(a: a, c: HandPoint(x: x, y: y), b: b))
        }
        var points: [HandPoint] = []
        points.reserveCapacity(8 * steps)
        for index in 0..<4 {
            let next: Int = (index + 1) % 4
            let side: Side = sides[index]
            let before: Double = corner * drawing.radius[index]
            let after: Double = corner * drawing.radius[next]
            for step in 0..<steps {
                points.append(side.point(before + (1 - after - before) * Double(step) / Double(steps)))
            }
            // The corner leaves one side and enters the next along their own directions: no kink.
            let p0: HandPoint = side.point(1 - after)
            let d0: HandPoint = side.direction(1 - after)
            let p3: HandPoint = sides[next].point(after)
            let d3: HandPoint = sides[next].direction(after)
            let handle: Double = 0.6 * after
            let p1: HandPoint = HandPoint(x: p0.x + d0.x * handle, y: p0.y + d0.y * handle)
            let p2: HandPoint = HandPoint(x: p3.x - d3.x * handle, y: p3.y - d3.y * handle)
            for step in 0..<steps {
                points.append(cubic(p0, p1, p2, p3, Double(step) / Double(steps)))
            }
        }
        return fitted(points)
    }

    private static func circle(_ drawing: Circle, drift: Double) -> [HandPoint] {
        let count: Int = 72
        var points: [HandPoint] = []
        points.reserveCapacity(count)
        for index in 0..<count {
            let t: Double = 2 * Double.pi * Double(index) / Double(count)
            let second: Double = 0.62 * CoreMath.sine(2 * t + drawing.second)
            let third: Double = 0.30 * CoreMath.sine(3 * t + drawing.third)
            let fifth: Double = 0.12 * CoreMath.sine(5 * t + drawing.fifth)
            let r: Double = 0.5 * (1 + drift * (second + third + fifth))
            points.append(HandPoint(x: 0.5 + r * CoreMath.cosine(t), y: 0.5 + r * CoreMath.sine(t)))
        }
        return fitted(points)
    }

    static func cubic(_ p0: HandPoint, _ p1: HandPoint, _ p2: HandPoint, _ p3: HandPoint, _ t: Double) -> HandPoint {
        let s: Double = 1 - t
        let w0: Double = s * s * s
        let w1: Double = 3 * s * s * t
        let w2: Double = 3 * s * t * t
        let w3: Double = t * t * t
        let x: Double = w0 * p0.x + w1 * p1.x + w2 * p2.x + w3 * p3.x
        let y: Double = w0 * p0.y + w1 * p1.y + w2 * p2.y + w3 * p3.y
        return HandPoint(x: x, y: y)
    }

    private static func unit(_ x: Double, _ y: Double) -> HandPoint {
        let length: Double = (x * x + y * y).squareRoot()
        guard length > 0 else { return HandPoint(x: 0, y: 0) }
        return HandPoint(x: x / length, y: y / length)
    }

    /// Stretched by a hair until it touches the four sides of the unit box: margins stay true.
    private static func fitted(_ points: [HandPoint]) -> [HandPoint] {
        var low: HandPoint = HandPoint(x: Double.infinity, y: Double.infinity)
        var high: HandPoint = HandPoint(x: -Double.infinity, y: -Double.infinity)
        for point: HandPoint in points {
            low = HandPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = HandPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        let width: Double = high.x - low.x
        let height: Double = high.y - low.y
        guard width > 0, height > 0 else { return points }
        return points.map { (point: HandPoint) -> HandPoint in
            HandPoint(x: (point.x - low.x) / width, y: (point.y - low.y) / height)
        }
    }

    /// A closed band inside an outline. Its width breathes once around, `low` at the fraction `start` and `high` across
    /// from it, so there is no end to be seen.
    private static func band(
        inside edge: [HandPoint], thinnestAt start: Double, from low: Double, to high: Double
    ) -> [[HandPoint]] {
        let count: Int = edge.count
        let total: Double = HandLine.length(edge + edge.prefix(1))
        var walked: Double = 0
        var inner: [HandPoint] = []
        inner.reserveCapacity(count)
        for index in 0..<count {
            let here: HandPoint = edge[index]
            let before: HandPoint = edge[(index + count - 1) % count]
            let after: HandPoint = edge[(index + 1) % count]
            let arriving: HandPoint = unit(here.x - before.x, here.y - before.y)
            let leaving: HandPoint = unit(after.x - here.x, after.y - here.y)
            let direction: HandPoint = unit(arriving.x + leaving.x, arriving.y + leaving.y)
            let turn: Double = 2 * Double.pi * (walked / total - start)
            let width: Double = low + (high - low) * (1 - CoreMath.cosine(turn)) / 2
            // Clockwise on screen: inside is at the right of the way.
            inner.append(HandPoint(x: here.x - direction.y * width, y: here.y + direction.x * width))
            walked += HandLine.length([here, after])
        }
        let back: [HandPoint] = Array(inner.reversed())
        return [edge, back]
    }

    /// A line that follows a closed outline for a little less than one turn, its centre `startAway` outside it at the
    /// start and `endAway` at the end. One polygon with a round end on each side: a list draws many, so it stays light.
    private static func ribbon(
        along edge: [HandPoint], from start: Double, startAway: Double, endAway: Double, startWidth: Double,
        endWidth: Double
    ) -> [[HandPoint]] {
        let samples: Int = 144
        let turn: Double = 0.955
        let closed: [HandPoint] = edge + edge.prefix(1)
        var reached: [Double] = [0]
        for index in 1..<closed.count {
            let dx: Double = closed[index].x - closed[index - 1].x
            let dy: Double = closed[index].y - closed[index - 1].y
            reached.append(reached[index - 1] + (dx * dx + dy * dy).squareRoot())
        }
        let total: Double = reached[reached.count - 1]

        func place(_ fraction: Double) -> HandPoint {
            let wrapped: Double = fraction - fraction.rounded(.down)
            let wanted: Double = wrapped * total
            var index: Int = 1
            while index < reached.count - 1 && reached[index] < wanted { index += 1 }
            let a: HandPoint = closed[index - 1]
            let b: HandPoint = closed[index]
            let span: Double = reached[index] - reached[index - 1]
            let t: Double = span > 0 ? (wanted - reached[index - 1]) / span : 0
            return HandPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        var outer: [HandPoint] = []
        var inner: [HandPoint] = []
        var ends: [HandPoint] = []
        for index in 0...samples {
            let t: Double = Double(index) / Double(samples)
            let at: Double = start + turn * t
            let here: HandPoint = place(at)
            let before: HandPoint = place(at - 0.006)
            let after: HandPoint = place(at + 0.006)
            let direction: HandPoint = unit(after.x - before.x, after.y - before.y)
            let away: Double = startAway + (endAway - startAway) * t
            // Clockwise on screen: outside is at the left of the way.
            func beside(_ distance: Double) -> HandPoint {
                return HandPoint(x: here.x + direction.y * distance, y: here.y - direction.x * distance)
            }
            let half: Double = (startWidth + (endWidth - startWidth) * t) / 2
            outer.append(beside(away + half))
            inner.append(beside(away - half))
            if index == 0 || index == samples { ends.append(beside(away)) }
        }
        let first: [[HandPoint]] = HandLine.outline(HandShape.dot(center: ends[0], radius: startWidth / 2))
        let last: [[HandPoint]] = HandLine.outline(HandShape.dot(center: ends[1], radius: endWidth / 2))
        let back: [HandPoint] = Array(inner.reversed())
        let line: [HandPoint] = outer + back
        return first + [line] + last
    }
}
