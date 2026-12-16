// Mini-vinyl placement, slice 5.2 (SPEC 7.6, SPEC 19 #15): sizes S/M/L, "parking" half past a side
// edge, and the space scrolling content reserves so the disc never covers its first or last rows.
// Pure, no Foundation: the coordinate space of `MiniVinylLayout` (points, y down, CENTERS of the disc).

/// The three sizes of the mini-vinyl (Impostazioni -> Giradischi), default M.
public enum MiniVinylSize: String, CaseIterable, Sendable {
    case small
    case medium
    case large

    public static let `default`: MiniVinylSize = .medium

    /// Diameter of the drawn disc, points.
    public var diameter: Double {
        switch self {
        case .small: 64
        case .medium: 72
        case .large: 88
        }
    }
}

/// A side edge of the safe rect, where a parked disc rests with half of it visible.
public enum MiniVinylEdge: String, CaseIterable, Sendable {
    case leading
    case trailing
}

/// Space a scroll view reserves at its start (`top`) and end (`bottom`), so its first / last content
/// can scroll clear of the disc. Points; at most one of the two is non-zero.
public struct MiniVinylClearance: Sendable, Equatable {
    public var top: Double
    public var bottom: Double

    public init(top: Double, bottom: Double) {
        self.top = top
        self.bottom = bottom
    }

    public static let zero = MiniVinylClearance(top: 0, bottom: 0)
}

extension MiniVinylLayout {
    /// Share of the free height, from each end, where a disc counts as "at the top" / "at the bottom" and
    /// the content reserves space for it. A disc in the middle band (the middle anchors) gets none: no
    /// margin could keep rows from passing under it, the scroll translucency does that job.
    public static let clearanceBand = 0.25

    /// How far (points, beyond the free area) a release must push the center toward a side edge to park.
    /// The radius: for M, 24 pt of the disc (a third) over the safe edge.
    public var parkingPush: Double { diameter / 2 }

    /// Centers a drag may take: the free area, widened horizontally up to the safe rect's side edges (the
    /// disc may be pushed half past them, to park). A collapsed horizontal axis does not widen (no parking).
    public var dragArea: LayoutRect {
        let area = freeArea
        guard area.width > 0 else { return area }
        return LayoutRect(x: safeRect.minX, y: area.minY, width: safeRect.width, height: area.height)
    }

    /// Keeps a dragged center inside `dragArea` (non-finite values go to the middle).
    public func clampForDrag(position: DiscPoint) -> DiscPoint {
        let area = dragArea
        return DiscPoint(
            x: Self.clampFinite(position.x, area.minX, area.maxX),
            y: Self.clampFinite(position.y, area.minY, area.maxY))
    }

    /// Center of a disc parked on `edge`: on the safe rect's side edge (half the disc visible), at the
    /// height `normalizedY` (0...1 over the free area, as `position(normalized:)`).
    public func parkedPosition(edge: MiniVinylEdge, normalizedY: Double) -> DiscPoint {
        let y = position(normalized: DiscPoint(x: 0.5, y: normalizedY)).y
        return DiscPoint(x: edge == .leading ? safeRect.minX : safeRect.maxX, y: y)
    }

    /// The edge a release parks against, or `nil` (snap to an anchor). Parks when the released center is
    /// pushed past the free area toward a side edge by at least `parkingPush`, or when a horizontal throw
    /// (|vx| > 2 |vy|) toward that edge would carry the center past the safe edge by a whole safe width.
    /// A collapsed horizontal axis never parks.
    public func parkingEdge(
        position: DiscPoint, velocity: DiscPoint = DiscPoint(x: 0, y: 0),
        projectionTime: Double = MiniVinylLayout.defaultProjectionTime
    ) -> MiniVinylEdge? {
        let area = freeArea
        guard area.width > 0, position.x.isFinite else { return nil }
        if position.x <= area.minX - parkingPush { return .leading }
        if position.x >= area.maxX + parkingPush { return .trailing }
        let time = projectionTime.isFinite ? max(0, projectionTime) : 0
        let vx = velocity.x.isFinite ? velocity.x : 0
        let vy = velocity.y.isFinite ? velocity.y : 0
        guard abs(vx) > 2 * abs(vy) else { return nil }
        let landing = position.x + vx * time
        if vx < 0, landing <= safeRect.minX - safeRect.width { return .leading }
        if vx > 0, landing >= safeRect.maxX + safeRect.width { return .trailing }
        return nil
    }

    /// The anchor a parked disc returns to (tap): the nearest one on its side.
    public func unparkAnchor(edge: MiniVinylEdge, normalizedY: Double) -> MiniVinylAnchor {
        let y = normalizedY.isFinite ? normalizedY : 0.5
        let side: [MiniVinylAnchor] = edge == .leading
            ? [.topLeading, .middleLeading, .bottomLeading]
            : [.topTrailing, .middleTrailing, .bottomTrailing]
        var best = side[0]
        var bestDistance = Double.infinity
        for anchor in side {
            let distance = abs(anchor.normalized.y - y)
            if distance < bestDistance {
                bestDistance = distance
                best = anchor
            }
        }
        return best
    }

    /// Space the content of a scroll view filling the safe rect reserves for a disc centered at `center`:
    /// in the top band, from the safe top to the disc's bottom + `outset`; in the bottom band, from the
    /// disc's top - `outset` to the safe bottom; in the middle band (or a collapsed vertical axis), none.
    /// `outset` = ring and breathing room around the drawn disc.
    public func clearance(center: DiscPoint, outset: Double) -> MiniVinylClearance {
        let area = freeArea
        guard area.height > 0, center.y.isFinite else { return .zero }
        let extra = diameter / 2 + max(0, outset.isFinite ? outset : 0)
        let ny = (Self.clampFinite(center.y, area.minY, area.maxY) - area.minY) / area.height
        if ny <= Self.clearanceBand {
            return MiniVinylClearance(top: max(0, center.y + extra - safeRect.minY), bottom: 0)
        }
        if ny >= 1 - Self.clearanceBand {
            return MiniVinylClearance(top: 0, bottom: max(0, safeRect.maxY - (center.y - extra)))
        }
        return .zero
    }

    private static func clampFinite(_ value: Double, _ low: Double, _ high: Double) -> Double {
        guard value.isFinite else { return (low + high) / 2 }
        return min(max(value, low), high)
    }
}
