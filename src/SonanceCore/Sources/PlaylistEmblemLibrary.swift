// The covers of the automatic playlists (docs/DESIGN.md "Covers of the automatic playlists"): one emblem in the hand
// line on a ground of its own colour, on a 120 grid, y down. Pure: the app fills the outlines, non-zero, in the order
// ground, fields, lines, emblem, spot.

/// Fixed colours: they do not follow the record that plays.
public struct PlaylistCoverColors: Sendable, Equatable {
    /// The ground: a gradient from the top left corner to the bottom right one.
    public let top: OKLCH
    public let bottom: OKLCH
    /// Large flat shapes of the background.
    public let field: OKLCH
    /// Thin lines of the background.
    public let line: OKLCH
    /// The emblem.
    public let mark: OKLCH
    /// Its one warm part.
    public let spot: OKLCH

    /// Every colour that can be under the emblem.
    public var grounds: [OKLCH] { [top, bottom, field, line] }

    /// One hue, four lightnesses of it.
    init(hue: Double, chroma: Double) {
        top = OKLCH(l: 0.33, c: chroma, degrees: hue)
        bottom = OKLCH(l: 0.24, c: chroma * 0.8, degrees: hue)
        field = OKLCH(l: 0.365, c: chroma, degrees: hue)
        line = OKLCH(l: 0.38, c: chroma, degrees: hue)
        mark = BrandColor.cream
        spot = OKLCH(l: 0.80, c: 0.10, degrees: 65)
    }
}

public struct PlaylistEmblem: Sendable, Equatable {
    public let colors: PlaylistCoverColors
    /// Background: they may leave the grid, the cover cuts them.
    public let fields: [HandShape]
    public let lines: [HandShape]
    /// Always inside the grid.
    public let mark: [HandShape]
    public let spot: [HandShape]

    /// The outlines to fill together for a part of the emblem.
    public static func outline(_ shapes: [HandShape]) -> [[HandPoint]] {
        var polygons: [[HandPoint]] = []
        for shape in shapes {
            polygons.append(contentsOf: HandLine.outline(shape))
        }
        return polygons
    }

    /// The same for the background: fewer samples (the lines are thin and faint) and nothing that falls off the cover.
    public static func backgroundOutline(_ shapes: [HandShape]) -> [[HandPoint]] {
        var polygons: [[HandPoint]] = []
        for shape in shapes {
            switch shape {
            case .stroke(let stroke):
                polygons.append(contentsOf: HandLine.outline(
                    HandLine.samples(stroke.spans, perSpan: 3), startWidth: stroke.startWidth,
                    endWidth: stroke.endWidth))
            case .dot, .polygon:
                polygons.append(contentsOf: HandLine.outline(shape))
            }
        }
        return polygons.filter { (polygon: [HandPoint]) -> Bool in touchesGrid(polygon) }
    }

    private static func touchesGrid(_ polygon: [HandPoint]) -> Bool {
        let grid: Double = PlaylistEmblemLibrary.grid
        let isLeft: Bool = polygon.allSatisfy { (point: HandPoint) -> Bool in point.x < 0 }
        let isRight: Bool = polygon.allSatisfy { (point: HandPoint) -> Bool in point.x > grid }
        let isAbove: Bool = polygon.allSatisfy { (point: HandPoint) -> Bool in point.y < 0 }
        let isBelow: Bool = polygon.allSatisfy { (point: HandPoint) -> Bool in point.y > grid }
        return !(isLeft || isRight || isAbove || isBelow)
    }
}

public enum PlaylistEmblemLibrary {
    public static let grid: Double = 120
    /// The strokes of an emblem, unless it says otherwise: light start, firm end.
    public static let startWidth: Double = 2.6
    public static let endWidth: Double = 4.7

    /// Not cached: the app keeps the paths.
    public static func emblem(_ playlist: AutoPlaylist) -> PlaylistEmblem {
        switch playlist {
        case .recentlyPlayed: return recentlyPlayed()
        case .mostPlayed: return mostPlayed()
        case .favorites: return favorites()
        case .thisYear: return thisYear()
        case .favoriteArtists: return favoriteArtists()
        case .recentlyAdded: return recentlyAdded()
        case .neverPlayed: return neverPlayed()
        }
    }

    // MARK: Drawing

    private static func p(_ x: Double, _ y: Double) -> HandPoint { HandPoint(x: x, y: y) }

    /// A point at `degrees` on a circle.
    private static func polar(_ center: HandPoint, _ radius: Double, _ degrees: Double) -> HandPoint {
        let angle: Double = degrees * Double.pi / 180
        return HandPoint(x: center.x + radius * CoreMath.cosine(angle), y: center.y + radius * CoreMath.sine(angle))
    }

    private static func stroke(_ spans: [[HandPoint]], _ start: Double = PlaylistEmblemLibrary.startWidth,
                               _ end: Double = PlaylistEmblemLibrary.endWidth) -> HandShape {
        .stroke(HandStroke(spans: spans, startWidth: start, endWidth: end))
    }

    private static func arc(_ center: HandPoint, _ radius: Double, _ start: Double, _ sweep: Double,
                            grow: Double = 0) -> [HandPoint] {
        HandLine.arc(center: center, radius: radius, from: start, sweep: sweep, grow: grow, every: 15)
    }

    private static func line(_ a: HandPoint, _ b: HandPoint, bow: Double = 0.2) -> [HandPoint] {
        HandLine.bowed(a, b, bow: bow)
    }

    /// The small ring in the middle of a record.
    private static func recordLabel(_ center: HandPoint, _ radius: Double, _ start: Double) -> HandShape {
        let ring: [HandPoint] = HandLine.arc(
            center: center, radius: radius, from: start, sweep: 338, grow: -0.08, every: 24)
        return stroke([ring], 2.8, 4.4)
    }

    /// Faint grooves around a point, 9 apart; each one opens at `start`, `turn` degrees further than the one inside.
    private static func grooves(_ center: HandPoint, radius: Double, count: Int, start: Double,
                                turn: Double = 0) -> [HandShape] {
        (0..<count).map { (index: Int) -> HandShape in
            let i: Double = Double(index)
            return stroke([arc(center, radius + 9 * i, start + turn * i, 350, grow: -0.012)], 0.7, 1.3)
        }
    }

    // MARK: Emblems

    /// A record read as a clock, in one line; the last quarter is the one just heard.
    private static func recentlyPlayed() -> PlaylistEmblem {
        let center: HandPoint = p(60, 60)
        let clock: HandShape = stroke([
            arc(center, 35, 170, -260), line(p(60, 25), center, bow: 0.4), line(center, p(74, 68.5), bow: 0.3),
        ])
        let last: HandShape = stroke([arc(center, 35.5, 186, 74)], 3.6, 4.7)
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 215, chroma: 0.045), fields: [],
            lines: grooves(center, radius: 47, count: 6, start: -44, turn: 6), mark: [clock], spot: [last])
    }

    /// The same groove gone over again and again: almost five turns of one pen.
    private static func mostPlayed() -> PlaylistEmblem {
        var worn: [HandPoint] = []
        for degrees in stride(from: 0, to: 1700, by: 20) {
            let a: Double = Double(degrees)
            let radius: Double = 29.5 + 3.4 * CoreMath.sine(a * 0.43 * Double.pi / 180)
            let at: HandPoint = polar(p(60, 60), radius, a - 60)
            let dx: Double = 1.8 * CoreMath.sine(a * 0.31 * Double.pi / 180)
            let dy: Double = 1.8 * CoreMath.cosine(a * 0.27 * Double.pi / 180)
            worn.append(p(at.x + dx, at.y + dy))
        }
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 35, chroma: 0.085), fields: [],
            lines: grooves(p(0, 120), radius: 30, count: 13, start: 90),
            mark: [stroke([worn], 1.6, 3.8)], spot: [.dot(center: p(60, 60), radius: 5)])
    }

    /// The house heart as a groove: where it closes, the same line goes on inside.
    private static func favorites() -> PlaylistEmblem {
        let left: [HandPoint] = [
            p(60, 43.2), p(52.8, 33.2), p(41.6, 30), p(30.8, 36), p(26, 48), p(30.8, 62.4), p(44, 77.6), p(60, 90.4),
        ]
        let right: [HandPoint] = [
            p(60, 90.4), p(76, 77.6), p(89.2, 62.4), p(94, 48), p(89.2, 36), p(78.4, 30), p(67.2, 34), p(59.4, 44),
        ]
        let innerLeft: [HandPoint] = [p(58.4, 44.8), p(49.6, 46.4), p(45.2, 52.8), p(48.8, 61.6), p(60, 72)]
        let innerRight: [HandPoint] = [p(60, 72), p(70.4, 62.4), p(75.2, 54), p(73.2, 47.2)]
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 10, chroma: 0.075), fields: [],
            lines: grooves(p(60, 130), radius: 40, count: 12, start: 90),
            mark: [stroke([left, right], 2.6, 4.5)], spot: [stroke([innerLeft, innerRight], 3.4, 4.7)])
    }

    /// A year is one turn around the sun: the planet sits where the groove does not close, twelve rays are the months.
    private static func thisYear() -> PlaylistEmblem {
        let center: HandPoint = p(60, 60)
        let rays: [HandShape] = (0..<12).map { (index: Int) -> HandShape in
            let a: Double = 30 * Double(index)
            return .polygon([
                polar(center, 45, a - 7), polar(center, 100, a - 7),
                polar(center, 100, a + 7), polar(center, 45, a + 7),
            ])
        }
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 85, chroma: 0.06), fields: rays, lines: [],
            mark: [stroke([arc(center, 35, -22, 326, grow: -0.03)]), recordLabel(center, 11, 30)],
            spot: [.dot(center: p(86.8, 38.3), radius: 5.6)])
    }

    /// A microphone in the beam of a stage light.
    private static func favoriteArtists() -> PlaylistEmblem {
        let beam: HandShape = .polygon([p(46, -5), p(74, -5), p(112, 125), p(8, 125)])
        let head: HandShape = stroke([
            line(p(46, 54), p(46, 39)), arc(p(60, 39), 14, 180, 180), line(p(74, 39), p(74, 54)),
            arc(p(60, 54), 14, 0, 165),
        ])
        let cradle: HandShape = stroke([arc(p(60, 54), 25, 176, -172)])
        let stem: HandShape = stroke([line(p(60, 80), p(60, 95))], 3.4, 4.7)
        let foot: HandShape = stroke([line(p(48, 96), p(72, 95.5), bow: 0.4)], 3.4, 4.7)
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 325, chroma: 0.06), fields: [beam], lines: [],
            mark: [head, cradle, stem], spot: [foot])
    }

    /// A record and a plus in the opening of its groove, in front of the spines of a shelf.
    private static func recentlyAdded() -> PlaylistEmblem {
        let spines: [HandShape] = (0..<10).map { (index: Int) -> HandShape in
            let x: Double = 13 * Double(index)
            return stroke([line(p(9 + x, -5), p(3 + x, 125), bow: 0.22)], 0.7, 1.4)
        }
        let center: HandPoint = p(58, 58)
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 150, chroma: 0.05), fields: [], lines: spines,
            mark: [stroke([arc(center, 34, 82, 280, grow: -0.02)]), recordLabel(center, 10, 60)],
            spot: [
                stroke([line(p(83, 72.5), p(83, 94))], 3.2, 4.7), stroke([line(p(72, 83), p(94, 83))], 3.2, 4.7),
            ])
    }

    /// The record is on the platter, the arm is still on its rest.
    private static func neverPlayed() -> PlaylistEmblem {
        let center: HandPoint = p(51, 62)
        let platter: [HandPoint] = stride(from: 0, to: 360, by: 4).map { (degrees: Int) -> HandPoint in
            polar(center, 65, Double(degrees))
        }
        let arm: [HandPoint] = [p(93, 30), p(94, 46), p(93.5, 62), p(91.5, 76), p(86.5, 90)]
        return PlaylistEmblem(
            colors: PlaylistCoverColors(hue: 275, chroma: 0.045), fields: [.polygon(platter)], lines: [],
            mark: [
                stroke([arc(center, 30, -35, 342, grow: -0.04)]), recordLabel(center, 9, -60), stroke([arm], 2.8, 4.7),
            ],
            spot: [.dot(center: p(93, 28), radius: 5)])
    }
}
