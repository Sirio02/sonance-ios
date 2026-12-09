// Mini-vinyl placement (spike S0.3b, SPEC 7.6): anchors, snapping with velocity projection, clamping
// and a normalized position for persistence. Pure, no Foundation, no CoreGraphics: plain Doubles in
// the coordinate space of the caller (points, x right, y down, as in UIKit / SwiftUI).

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

/// The six resting places of the mini-vinyl: the 4 corners and the middle of the left and right
/// edges of the safe area.
public enum MiniVinylAnchor: String, CaseIterable, Sendable {
    case topLeading
    case topTrailing
    case middleLeading
    case middleTrailing
    case bottomLeading
    case bottomTrailing

    /// Position in the free area, 0...1 on each axis (0, 0 = top leading).
    public var normalized: DiscPoint {
        switch self {
        case .topLeading: DiscPoint(x: 0, y: 0)
        case .topTrailing: DiscPoint(x: 1, y: 0)
        case .middleLeading: DiscPoint(x: 0, y: 0.5)
        case .middleTrailing: DiscPoint(x: 1, y: 0.5)
        case .bottomLeading: DiscPoint(x: 0, y: 1)
        case .bottomTrailing: DiscPoint(x: 1, y: 1)
        }
    }

    /// The four corners (the VoiceOver "sposta in un angolo" actions).
    public static let corners: [MiniVinylAnchor] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
}

/// Geometry of the mini-vinyl inside a safe rectangle.
///
/// Every position is the CENTER of the disc. The free area is the set of centers that keep the
/// whole disc, plus `margin` on every side, inside `safeRect`; a position normalized in 0...1 is
/// relative to that area, so it survives a change of safe rect (rotation, Dynamic Type, a taller
/// tab bar). When the safe rect is too small on an axis, that axis collapses to the middle of the
/// safe rect (normalized 0.5).
public struct MiniVinylLayout: Sendable, Equatable {
    public var safeRect: LayoutRect
    public var diameter: Double
    public var margin: Double

    /// UIKit `UIScrollView.DecelerationRate.normal`.
    public static let normalDecelerationRate = 0.998

    /// Projection time of the normal deceleration rate (about 0.5 s).
    public static let defaultProjectionTime: Double = MiniVinylLayout.projectionTime(
        decelerationRate: MiniVinylLayout.normalDecelerationRate)

    public init(safeRect: LayoutRect, diameter: Double, margin: Double) {
        self.safeRect = safeRect
        self.diameter = max(0, diameter)
        self.margin = max(0, margin)
    }

    /// Time that turns a release velocity into the distance a flick would travel with a per-ms
    /// deceleration rate (the UIKit scroll view projection: distance = v * r / (1000 * (1 - r))).
    public static func projectionTime(decelerationRate: Double) -> Double {
        guard decelerationRate > 0, decelerationRate < 1 else { return 0 }
        return decelerationRate / (1_000 * (1 - decelerationRate))
    }

    /// Centers the disc can take: `safeRect` inset by radius + margin. An axis that is too small has
    /// length 0 at the middle of the safe rect (see the type's documentation).
    public var freeArea: LayoutRect {
        let inset = diameter / 2 + margin
        let (x, width) = Self.axis(start: safeRect.minX, length: safeRect.width, inset: inset)
        let (y, height) = Self.axis(start: safeRect.minY, length: safeRect.height, inset: inset)
        return LayoutRect(x: x, y: y, width: width, height: height)
    }

    /// Start and length of the free interval on one axis (length 0 = collapsed to the middle).
    private static func axis(start: Double, length: Double, inset: Double) -> (Double, Double) {
        let free = length - 2 * inset
        guard free > 0 else { return (start + length / 2, 0) }
        return (start + inset, free)
    }

    /// Center of the disc resting at `anchor`.
    public func position(of anchor: MiniVinylAnchor) -> DiscPoint {
        position(normalized: anchor.normalized)
    }

    /// All anchors with their centers, in `MiniVinylAnchor.allCases` order.
    public var anchors: [(anchor: MiniVinylAnchor, position: DiscPoint)] {
        MiniVinylAnchor.allCases.map { (anchor: $0, position: position(of: $0)) }
    }

    /// Keeps the whole disc (and its margin) inside the safe rect.
    public func clamp(position: DiscPoint) -> DiscPoint {
        let area = freeArea
        return DiscPoint(
            x: Self.clamp(position.x, area.minX, area.maxX),
            y: Self.clamp(position.y, area.minY, area.maxY))
    }

    /// Where a release at `position` with `velocity` (points per second) would come to rest:
    /// `position + velocity * projectionTime`, clamped to the free area.
    public func projected(position: DiscPoint, velocity: DiscPoint, projectionTime: Double) -> DiscPoint {
        let time = projectionTime.isFinite ? max(0, projectionTime) : 0
        let vx = velocity.x.isFinite ? velocity.x : 0
        let vy = velocity.y.isFinite ? velocity.y : 0
        return clamp(position: DiscPoint(x: position.x + vx * time, y: position.y + vy * time))
    }

    /// The anchor nearest to the projected release point (ties: the first in `allCases` order).
    public func nearestAnchor(
        position: DiscPoint, velocity: DiscPoint = DiscPoint(x: 0, y: 0),
        projectionTime: Double = MiniVinylLayout.defaultProjectionTime
    ) -> MiniVinylAnchor {
        let target = projected(position: position, velocity: velocity, projectionTime: projectionTime)
        var best = MiniVinylAnchor.topLeading
        var bestDistance = Double.infinity
        for anchor in MiniVinylAnchor.allCases {
            let distance = self.position(of: anchor).distance(to: target)  // `position` is the parameter
            if distance < bestDistance {
                bestDistance = distance
                best = anchor
            }
        }
        return best
    }

    /// Normalized (0...1 on each axis, over the free area) form of a center, for persistence.
    /// Positions outside the free area are clamped first; a collapsed axis gives 0.5.
    public func normalized(position: DiscPoint) -> DiscPoint {
        let area = freeArea
        let point = clamp(position: position)
        return DiscPoint(
            x: area.width > 0 ? (point.x - area.minX) / area.width : 0.5,
            y: area.height > 0 ? (point.y - area.minY) / area.height : 0.5)
    }

    /// Absolute center from a normalized position (values outside 0...1, or not finite, are clamped).
    public func position(normalized: DiscPoint) -> DiscPoint {
        let area = freeArea
        let nx = normalized.x.isFinite ? Self.clamp(normalized.x, 0, 1) : 0.5
        let ny = normalized.y.isFinite ? Self.clamp(normalized.y, 0, 1) : 0.5
        return DiscPoint(x: area.minX + nx * area.width, y: area.minY + ny * area.height)
    }

    /// The disc's square (for frames and hit areas) around a center.
    public func discRect(center: DiscPoint) -> LayoutRect {
        LayoutRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }

    /// Not `CoreMath.clamp`: a non-finite value (NaN, infinity) maps to the midpoint here, where `CoreMath.clamp`
    /// would pass NaN through; a persisted or computed position must always land inside the free area.
    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        guard value.isFinite else { return (low + high) / 2 }
        return min(max(value, low), high)
    }
}
