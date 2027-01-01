// Where everything of the splash is (ADR 0061 #12, docs/DESIGN.md "Motion"): a canvas of 390 x 844 points, y down, scaled
// to fit the screen and centred. Pure, no Foundation; the app only fills the outlines and sets the type.

/// How the canvas sits on a screen: `screen = canvas * scale + offset`.
public struct SplashFit: Equatable, Sendable {
    public let scale: Double
    public let offsetX: Double
    public let offsetY: Double

    public init(scale: Double, offsetX: Double, offsetY: Double) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

public enum SplashGeometry {
    public static let canvasWidth: Double = 390
    public static let canvasHeight: Double = 844
    public static let centerX: Double = 195

    // MARK: Mark

    public static let markOrigin = HandPoint(x: 95, y: 150)
    public static let markSide: Double = 200
    /// Canvas points for one unit of the mark's grid.
    public static let markScale: Double = markSide / BrandMarkGeometry.grid

    /// A point of the mark's grid on the canvas.
    public static func onCanvas(_ point: HandPoint) -> HandPoint {
        HandPoint(x: markOrigin.x + point.x * markScale, y: markOrigin.y + point.y * markScale)
    }

    // MARK: Type

    public static let wordmarkSize: Double = 54
    public static let wordmarkWeight: Double = 500
    /// A text box one em high with its top at 408: Fraunces' ascent is 0.978 em, its descent 0.255 em, so the baseline is
    /// 408 + 27 + 54 * (0.978 - 0.255) / 2.
    public static let wordmarkBaseline: Double = 454.5
    /// Added after every letter.
    public static let wordmarkTracking: Double = -0.5
    /// It comes from this much lower.
    public static let wordmarkRise: Double = 8

    public static let mottoSize: Double = 54
    public static let mottoBaseline: Double = 601.9
    /// The box of the wipe: the text's bounds and this much more at the left, at the right and below.
    public static let mottoMargin: Double = 16

    // MARK: Lines

    /// Both lines, from end to end.
    public static let lineWidth: Double = 2

    /// It falls from above the screen and ends inside the "L".
    public static let threadPoints: [HandPoint] = [
        HandPoint(x: 62, y: -12), HandPoint(x: 60, y: 150), HandPoint(x: 48, y: 340), HandPoint(x: 37, y: 480),
        HandPoint(x: 36, y: 548), HandPoint(x: 47, y: 584), HandPoint(x: 68, y: 600), HandPoint(x: 86, y: 603.4),
        HandPoint(x: 100.5, y: 602.4), HandPoint(x: 108, y: 600.6),
    ]

    /// It leaves the last letter (ADR 0061 #12; the full stop stays beside it), climbs on the right and ends where the
    /// groove of the mark begins.
    public static let lineOutPoints: [HandPoint] = [
        HandPoint(x: 284.5, y: 598.6), HandPoint(x: 287.6, y: 594), HandPoint(x: 298, y: 578), HandPoint(x: 320, y: 556),
        HandPoint(x: 343, y: 522), HandPoint(x: 356, y: 480), HandPoint(x: 355, y: 436), HandPoint(x: 342, y: 392),
        HandPoint(x: 322, y: 354), HandPoint(x: 303, y: 326), HandPoint(x: 289, y: 302), HandPoint(x: 283.3, y: 280),
        onCanvas(HandPoint(x: BrandMarkGeometry.oddCenterX + outerRadius, y: BrandMarkGeometry.center.y)),
    ]

    /// Radius of the outermost half turn of the groove, which starts at its east.
    private static let outerRadius: Double =
        BrandMarkGeometry.innerRadius + Double(BrandMarkGeometry.halfTurns - 1) * BrandMarkGeometry.radiusStep

    /// The centre lines, sampled once.
    public static let thread: [HandPoint] = HandLine.samples([threadPoints])
    public static let lineOut: [HandPoint] = HandLine.samples([lineOutPoints])

    /// What the pen travels in one go, in canvas points.
    public static let pen = SplashPen(
        lineOut: HandLine.length(lineOut),
        groove: HandLine.length(BrandMarkGeometry.groove) * markScale,
        ring: HandLine.length(BrandMarkGeometry.ring) * markScale)

    public static func threadOutline(from: Double, to: Double) -> [[HandPoint]] {
        HandLine.outline(thread, startWidth: lineWidth, endWidth: lineWidth, from: from, to: to)
    }

    public static func lineOutOutline(to: Double) -> [[HandPoint]] {
        HandLine.outline(lineOut, startWidth: lineWidth, endWidth: lineWidth, from: 0, to: to)
    }

    // MARK: Screen

    /// Aspect fit, centred; nothing (scale 0) on a screen without a size.
    public static func fit(width: Double, height: Double) -> SplashFit {
        guard width > 0, height > 0, width.isFinite, height.isFinite else {
            return SplashFit(scale: 0, offsetX: 0, offsetY: 0)
        }
        let scale: Double = min(width / canvasWidth, height / canvasHeight)
        return SplashFit(
            scale: scale, offsetX: (width - canvasWidth * scale) / 2, offsetY: (height - canvasHeight * scale) / 2)
    }

    // MARK: Wipe

    /// The edge of the wipe goes from the first to the second fraction of the box's width; its foot is `wipeSlant` behind.
    public static let wipeStart: Double = 0.02
    public static let wipeEnd: Double = 1.08
    public static let wipeSlant: Double = 0.08

    /// What the wipe shows of a box at `progress`: nothing at 0, the whole box at 1.
    public static func wipe(minX: Double, minY: Double, width: Double, height: Double, progress: Double) -> [HandPoint] {
        guard progress > 0, width > 0, height > 0 else { return [] }
        let head: Double = wipeStart + (wipeEnd - wipeStart) * min(progress, 1)
        let foot: Double = head - wipeSlant
        let corner = HandPoint(x: minX, y: minY)
        let top = HandPoint(x: minX + width * head, y: minY)
        guard foot > 0 else {
            // The slanted edge still leaves the box through its left side.
            return [corner, top, HandPoint(x: minX, y: minY + height * head / wipeSlant)]
        }
        return [
            corner, top, HandPoint(x: minX + width * foot, y: minY + height), HandPoint(x: minX, y: minY + height),
        ]
    }
}
