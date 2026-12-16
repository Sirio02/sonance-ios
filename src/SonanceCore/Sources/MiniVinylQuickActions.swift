// Quick actions of the mini-vinyl (slice 5.2, SPEC 7.6: long press -> previous, next, queue; "Mi piace" and the
// sleep timer join in 5.3): a short arc of round buttons around the disc, opening toward the middle of the area,
// so it never leaves the screen whatever the anchor or the parking edge. Pure, no Foundation: points, y down.

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

/// One quick action, in reading order along the arc.
public enum MiniVinylQuickAction: String, CaseIterable, Sendable {
    case previous
    case queue
    case next
}

/// Centers of the quick-action buttons around a disc.
public struct MiniVinylQuickActionPlacement: Sendable, Equatable {
    public var previous: DiscPoint
    public var queue: DiscPoint
    public var next: DiscPoint

    public init(previous: DiscPoint, queue: DiscPoint, next: DiscPoint) {
        self.previous = previous
        self.queue = queue
        self.next = next
    }

    public func point(for action: MiniVinylQuickAction) -> DiscPoint {
        switch action {
        case .previous: previous
        case .queue: queue
        case .next: next
        }
    }

    /// The arc: three buttons `buttonDiameter + spacing` apart (center to center) on a circle around the disc,
    /// at least `discDiameter / 2 + gap + buttonDiameter / 2` from its center, the middle one (queue) toward the
    /// middle of `area`. When the arc would leave `area` (inset by a button radius: a parked or cornered disc)
    /// it turns away from the edge in 2 degree steps (up to 90), then the circle grows in 8 pt steps (up to 48);
    /// only if nothing fits are the buttons clamped into the area. The end that comes first in reading order
    /// (left, or top when the arc is vertical) is "previous". A disc at the middle of the area opens upward.
    /// Non-finite input gives the middle of the area for every button.
    public static func arc(
        center: DiscPoint, discDiameter: Double, area: LayoutRect, buttonDiameter: Double = 48,
        gap: Double = 10, spacing: Double = 10
    ) -> MiniVinylQuickActionPlacement {
        let middle = DiscPoint(x: area.midX, y: area.midY)
        guard center.x.isFinite, center.y.isFinite, discDiameter.isFinite, buttonDiameter.isFinite,
              gap.isFinite, spacing.isFinite
        else { return MiniVinylQuickActionPlacement(previous: middle, queue: middle, next: middle) }
        let button = max(0, buttonDiameter)
        let inset = button / 2
        let baseRadius = max(0, discDiameter) / 2 + max(0, gap) + inset
        var dx = middle.x - center.x
        var dy = middle.y - center.y
        if dx * dx + dy * dy < 1 {
            dx = 0
            dy = -1
        }
        let base = atan2(dy, dx)
        let chord = button + max(0, spacing)
        let degree = Double.pi / 180
        for growth in 0...6 {
            let radius = baseRadius + Double(growth) * 8
            let step = radius > 0 ? 2 * asin(min(1, chord / (2 * radius))) : 0
            for turn in 0...45 {
                for sign in (turn == 0 ? [1.0] : [1.0, -1.0]) {
                    let angle = base + sign * Double(turn) * 2 * degree
                    let points = [angle - step, angle, angle + step].map {
                        point(center: center, radius: radius, angle: $0)
                    }
                    if points.allSatisfy({ inside($0, area: area, inset: inset) }) {
                        return ordered(first: points[0], queue: points[1], last: points[2])
                    }
                }
            }
        }
        let fallback = [base - 2 * asin(min(1, chord / (2 * max(baseRadius, 1)))), base,
                        base + 2 * asin(min(1, chord / (2 * max(baseRadius, 1))))].map {
            clamp(point(center: center, radius: baseRadius, angle: $0), area: area, inset: inset)
        }
        return ordered(first: fallback[0], queue: fallback[1], last: fallback[2])
    }

    private static func ordered(first: DiscPoint, queue: DiscPoint, last: DiscPoint) -> MiniVinylQuickActionPlacement {
        let firstLeads: Bool
        if abs(first.x - last.x) >= abs(first.y - last.y) {
            firstLeads = first.x <= last.x
        } else {
            firstLeads = first.y <= last.y
        }
        return MiniVinylQuickActionPlacement(
            previous: firstLeads ? first : last, queue: queue, next: firstLeads ? last : first)
    }

    private static func inside(_ point: DiscPoint, area: LayoutRect, inset: Double) -> Bool {
        point.x >= area.minX + inset - 1e-9 && point.x <= area.maxX - inset + 1e-9
            && point.y >= area.minY + inset - 1e-9 && point.y <= area.maxY - inset + 1e-9
    }

    private static func point(center: DiscPoint, radius: Double, angle: Double) -> DiscPoint {
        DiscPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private static func clamp(_ point: DiscPoint, area: LayoutRect, inset: Double) -> DiscPoint {
        let lowX = area.minX + inset
        let highX = max(lowX, area.maxX - inset)
        let lowY = area.minY + inset
        let highY = max(lowY, area.maxY - inset)
        return DiscPoint(x: min(max(point.x, lowX), highX), y: min(max(point.y, lowY), highY))
    }
}
