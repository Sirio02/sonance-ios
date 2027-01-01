// The mark "Solco e anello" (ADR 0061 #2, docs/DESIGN.md "Brand") on a 1024 grid, y down. The icon script in
// `tools/brand/` carries the same numbers; the tests pin them.

public enum BrandMarkGeometry {
    public static let grid: Double = 1024
    public static let center = HandPoint(x: 512, y: 512)

    // MARK: Groove (cream): eight half turns on two centres, outside in, counter-clockwise on screen.

    /// Centre x of the even half turns (they start at the west) and of the odd ones (they start at the east).
    public static let evenCenterX: Double = 493
    public static let oddCenterX: Double = 531
    /// Radius of the innermost half turn, and what each one further out adds.
    public static let innerRadius: Double = 165
    public static let radiusStep: Double = 38
    public static let halfTurns: Int = 8
    public static let samplesPerHalfTurn: Int = 48
    public static let grooveStartWidth: Double = 8.5
    public static let grooveEndWidth: Double = 30

    /// From (962, 512) to (658, 512).
    public static let groove: [HandPoint] = makeGroove()

    // MARK: Ring (terracotta): it overlaps itself.

    public static let ringRadius: Double = 104
    public static let ringStart: Double = -14
    public static let ringSweep: Double = -500
    public static let ringGrow: Double = -0.16
    public static let ringStartWidth: Double = 16
    public static let ringEndWidth: Double = 34

    public static let ring: [HandPoint] = HandLine.samples([
        HandLine.arc(center: center, radius: ringRadius, from: ringStart, sweep: ringSweep, grow: ringGrow, every: 10),
    ])

    // MARK: Dot (terracotta)

    public static let dotCenter = HandPoint(x: 511, y: 511)
    public static let dotRadius: Double = 22

    /// A closed polygon, wound like the outlines.
    public static let dot: [HandPoint] = HandLine.blob(
        center: dotCenter, radius: dotRadius, phase: 1.0, rough: 1.4, points: 8)

    // MARK: Outlines

    public static func grooveOutline(from: Double = 0, to: Double = 1) -> [[HandPoint]] {
        HandLine.outline(groove, startWidth: grooveStartWidth, endWidth: grooveEndWidth, from: from, to: to)
    }

    public static func ringOutline(from: Double = 0, to: Double = 1) -> [[HandPoint]] {
        HandLine.outline(ring, startWidth: ringStartWidth, endWidth: ringEndWidth, from: from, to: to)
    }

    private static func makeGroove() -> [HandPoint] {
        var points: [HandPoint] = []
        points.reserveCapacity(halfTurns * samplesPerHalfTurn + 1)
        for turn in stride(from: halfTurns - 1, through: 0, by: -1) {
            let isOdd: Bool = turn % 2 == 1
            let x: Double = isOdd ? oddCenterX : evenCenterX
            let radius: Double = innerRadius + Double(turn) * radiusStep
            let start: Double = isOdd ? 0 : 180
            for index in 0..<samplesPerHalfTurn {
                let degrees: Double = start - 180 * Double(index) / Double(samplesPerHalfTurn)
                let angle: Double = degrees * Double.pi / 180
                points.append(HandPoint(x: x + radius * CoreMath.cosine(angle),
                                        y: center.y + radius * CoreMath.sine(angle)))
            }
        }
        points.append(HandPoint(x: evenCenterX + innerRadius, y: center.y))
        return points
    }
}
