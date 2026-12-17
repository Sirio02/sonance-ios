// Mini-vinyl placement, slice 5.2 (SPEC 7.6, SPEC 19 #15): sizes S/M/L, "parking" half past a side
// edge, and the fixed space lists keep at their end (slice 5.2b).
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

extension MiniVinylLayout {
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

    /// Space every list keeps at its end (slice 5.2b): the room of a disc resting in a bottom corner, from the
    /// list's bottom edge (the tab bar's top) up to the disc's top + `outset`. The same whatever the disc's
    /// position, so moving the disc never moves the content; it changes only with the size.
    public static func listEndMargin(diameter: Double, margin: Double, bottomReserve: Double, outset: Double) -> Double {
        let values = [diameter, margin, bottomReserve, outset].map { $0.isFinite ? max(0, $0) : 0 }
        return values.reduce(0, +)
    }

    private static func clampFinite(_ value: Double, _ low: Double, _ high: Double) -> Double {
        guard value.isFinite else { return (low + high) / 2 }
        return min(max(value, low), high)
    }
}
