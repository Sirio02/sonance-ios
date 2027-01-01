// The time line of the player (docs/DESIGN.md "Player"): one line by hand across the width that never moves. What is left is
// the line as the pen first drew it, what was heard is the same line gone over with a firmer hand; only the cut between
// the two and the knob move. The cut is a place in x, so a fraction of the track is exactly that fraction of the width.
// Points, y-down, the line around y = 0. Pure, no Foundation.

public enum ProgressLine {
    /// Where the hand passes, in points off the middle, at equal steps along the width: slow enough not to read as a wobble.
    static let drift: [Double] = [0.3, -0.8, 0.1, 0.9, -0.2]

    /// Light start, firm end: the widths of an icon for the rest, more than twice as much for what was heard.
    public static let restWidth: (start: Double, end: Double) = (start: 1.25, end: 2.05)
    public static let heardWidth: (start: Double, end: Double) = (start: 2.8, end: 4.8)

    public static let knobRadius: Double = 6.2
    /// Under the finger.
    public static let scrubKnobRadius: Double = 10

    /// The line on a width of 1: x is the fraction, y is in points on every width. Kept, so that finding a point costs no
    /// memory.
    static let unit: [HandPoint] = samples(width: 1)

    static func samples(width: Double) -> [HandPoint] {
        let step: Double = width / Double(drift.count - 1)
        var knots: [HandPoint] = []
        for (index, y) in drift.enumerated() {
            knots.append(HandPoint(x: step * Double(index), y: y))
        }
        return HandLine.samples([knots])
    }

    /// The whole line, light: polygons to fill together. Empty without a width.
    public static func rest(width: Double) -> [[HandPoint]] {
        guard width.isFinite, width > 0 else { return [] }
        return HandLine.outline(samples(width: width), startWidth: restWidth.start, endWidth: restWidth.end)
    }

    /// The whole line gone over: show the part of it left of `point(at:width:).x`.
    public static func heard(width: Double) -> [[HandPoint]] {
        guard width.isFinite, width > 0 else { return [] }
        return HandLine.outline(samples(width: width), startWidth: heardWidth.start, endWidth: heardWidth.end)
    }

    /// Where the track is at `fraction` (0...1, clamped): the cut and the centre of the knob, on the line.
    public static func point(at fraction: Double, width: Double) -> HandPoint {
        let place: Double = fraction.isNaN ? 0 : CoreMath.clamp(fraction, 0, 1)
        for index in 1..<unit.count where unit[index].x >= place {
            let a: HandPoint = unit[index - 1]
            let b: HandPoint = unit[index]
            let part: Double = b.x > a.x ? (place - a.x) / (b.x - a.x) : 0
            return HandPoint(x: place * width, y: a.y + (b.y - a.y) * part)
        }
        return HandPoint(x: place * width, y: unit[unit.count - 1].y)
    }

    /// The knob in a 2 x 2 box, centred on (1, 1): a dot as a pen leaves it, less uneven than a label or a play circle
    /// because it is read as a place.
    public static let knob: [HandPoint] = HandLine.blob(
        center: HandPoint(x: 1, y: 1), radius: 1, phase: 0.6, rough: 0.55)
}
