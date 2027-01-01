// Mini-vinyl geometry (ADR 0060, 0061 #10): one size, one place, the well at the right end of the tab bar. Pure, no
// Foundation, no CoreGraphics: plain Doubles in the coordinate space of the caller (points, x right, y down, as in UIKit /
// SwiftUI).

/// An axis-aligned rectangle (points, y down).
public struct LayoutRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

/// Everything at the bottom of the shell, from the window alone: the capsule of the tabs, the well at its right end and the
/// disc that rests in its centre. `safeBottom` is the window's own bottom safe area, without the keyboard.
public enum MiniVinylLayout {
    /// Diameter of the drawn disc, points.
    public static let diameter: Double = TabBarMetrics.discDiameter

    /// From the bottom edge of the bar to the bottom of the screen.
    public static func barBottomGap(safeBottom: Double) -> Double {
        max(TabBarMetrics.minimumBottom, safeBottom - TabBarMetrics.bottomLift)
    }

    /// From the top edge of the bar to the bottom of the screen.
    public static func pageInset(safeBottom: Double) -> Double {
        barBottomGap(safeBottom: safeBottom) + TabBarMetrics.capsuleHeight
    }

    /// From where a page's content ends to the bottom of the screen: above the bar and above the fade behind it.
    public static func contentInset(safeBottom: Double) -> Double {
        pageInset(safeBottom: safeBottom) + TabBarMetrics.contentGap
    }

    /// The round well of the record: the touch target of the mini-vinyl.
    public static func well(in window: LayoutRect, safeBottom: Double) -> LayoutRect {
        let side: Double = TabBarMetrics.wellDiameter
        let middle: Double = window.maxY - barBottomGap(safeBottom: safeBottom) - TabBarMetrics.capsuleHeight / 2
        return LayoutRect(
            x: window.maxX - TabBarMetrics.sideMargin - side, y: middle - side / 2, width: side, height: side)
    }

    /// The capsule of the tabs, left of the well.
    public static func capsule(in window: LayoutRect, safeBottom: Double) -> LayoutRect {
        let x: Double = window.minX + TabBarMetrics.sideMargin
        let end: Double = well(in: window, safeBottom: safeBottom).minX - TabBarMetrics.gap
        return LayoutRect(
            x: x, y: window.maxY - pageInset(safeBottom: safeBottom), width: max(0, end - x),
            height: TabBarMetrics.capsuleHeight)
    }

    /// Centre of the resting disc: the centre of its well.
    public static func restingCenter(in window: LayoutRect, safeBottom: Double) -> DiscPoint {
        let place: LayoutRect = well(in: window, safeBottom: safeBottom)
        return DiscPoint(x: place.midX, y: place.midY)
    }

    /// Where the quick actions of the disc may be: under the top safe area, 8 points from the sides of the screen and 8 above
    /// the bar, so none lies on a tab. The price is a circle of about 185 points around the disc, 28 mm on the phone.
    public static func quickActionArea(in window: LayoutRect, safeTop: Double, safeBottom: Double) -> LayoutRect {
        let margin: Double = Spacing.s
        let top: Double = window.minY + safeTop
        let bottom: Double = window.maxY - pageInset(safeBottom: safeBottom) - margin
        return LayoutRect(
            x: window.minX + margin, y: top, width: max(0, window.width - 2 * margin), height: max(0, bottom - top))
    }
}
