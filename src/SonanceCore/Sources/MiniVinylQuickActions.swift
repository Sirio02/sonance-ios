// Quick actions of the mini-vinyl (slice 5.2, SPEC 7.6: long press -> previous, next, queue; "Mi piace" and the
// sleep timer join in 5.3): a short arc of round buttons around the disc, opening toward the middle of the area,
// so it never leaves the screen whatever the anchor or the parking edge. Slice 5.2b: the buttons' hit test and the
// press state machine (hold, then slide onto an action with the finger still down). Pure, no Foundation: points,
// y down.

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

    /// Hit radius of a 48 pt button under a sliding finger (slice 5.2b): generous, the finger hides the button.
    public static let defaultHitRadius: Double = 32

    /// The action whose button center is nearest to `point` (same coordinates as the placement), if it is within
    /// `hitRadius`; on an exact tie the first in reading order wins. Neighbouring buttons are 58 pt apart, so two
    /// 32 pt circles overlap: the nearest center decides. Non-finite input or a radius <= 0 gives `nil`.
    public func action(
        at point: DiscPoint, hitRadius: Double = MiniVinylQuickActionPlacement.defaultHitRadius
    ) -> MiniVinylQuickAction? {
        guard point.x.isFinite, point.y.isFinite, hitRadius.isFinite, hitRadius > 0 else { return nil }
        let limit = hitRadius * hitRadius
        var best: MiniVinylQuickAction?
        var bestDistance = Double.infinity
        for action in MiniVinylQuickAction.allCases {
            let center = self.point(for: action)
            let dx = point.x - center.x
            let dy = point.y - center.y
            let distance = dx * dx + dy * dy
            if distance <= limit && distance < bestDistance {
                best = action
                bestDistance = distance
            }
        }
        return best
    }
}

/// One press on the mini-vinyl, from touch-down to release (slice 5.2b, ADR 0038 #6): a single state machine owns
/// tap, double tap, disc move and the press-and-slide quick actions, so no gesture waits for another to fail (the
/// IPA #46 menu showed only on release). Times are seconds on one clock; translations are points from the
/// touch-down, y down.
///
/// - A move past `slop` before `holdDuration` moves the disc (`moving`) until release (`settle`).
/// - The hold elapsing with the finger still (`holdElapsed`) shows the actions (`menu`); sliding onto a button
///   highlights it (only once the finger moved past `slop` from where it was when the menu showed); release on it
///   = `perform`, release without that move = `keepMenu` (it stays open for taps), otherwise `closeMenu`.
/// - A quick release = `tap`: the caller waits `doubleTapInterval`, then asks `pendingTapExpired`; a touch-down
///   within the interval makes the next quick release a `doubleTap` (the first tap is then dropped).
public struct MiniVinylPress: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        /// No finger.
        case idle
        /// Down, not moved past the slop, hold not elapsed.
        case pressing
        /// Moved past the slop before the hold: the disc follows the finger.
        case moving
        /// The hold elapsed with the finger still: the quick actions are up and follow the finger.
        case menu
    }

    public enum Release: Sendable, Equatable {
        /// A single tap, pending until the double-tap interval has passed (`pendingTapExpired`).
        case tap
        case doubleTap
        /// End of a disc move: snap or park.
        case settle
        case perform(MiniVinylQuickAction)
        /// Released without moving since the actions showed: they stay open and work with taps.
        case keepMenu
        /// Released after moving, not on a button.
        case closeMenu
        /// No press was running.
        case ignored
    }

    /// Movement that turns a press into a disc move (before the hold) or a slide (in the menu), points.
    public static let slop: Double = 4
    /// Hold before the quick actions show, seconds.
    public static let holdDuration: Double = 0.45
    /// Longest wait from a tap's release to the next touch-down for a double tap, seconds.
    public static let doubleTapInterval: Double = 0.3

    public private(set) var mode: Mode = .idle
    /// The action under the finger in `menu` (nil before the finger moved, or over empty space).
    public private(set) var highlighted: MiniVinylQuickAction?
    /// Incremented by every touch-down: a hold timer started for an older press does nothing.
    public private(set) var pressID: UInt = 0
    private var downAt: Double = 0
    private var translation = DiscPoint(x: 0, y: 0)
    private var menuTranslation = DiscPoint(x: 0, y: 0)
    private var movedInMenu = false
    private var pendingTapAt: Double?
    private var secondTap = false

    public init() {}

    /// A finger lands. Returns true when an earlier single tap was still pending although its interval has passed
    /// (its timer was late): the caller performs that tap now.
    public mutating func touchDown(at time: Double) -> Bool {
        var expiredTap = false
        if let pending = pendingTapAt {
            if time - pending <= Self.doubleTapInterval {
                secondTap = true
            } else {
                secondTap = false
                expiredTap = true
            }
        } else {
            secondTap = false
        }
        pendingTapAt = nil
        mode = .pressing
        highlighted = nil
        movedInMenu = false
        translation = DiscPoint(x: 0, y: 0)
        menuTranslation = translation
        downAt = time
        pressID &+= 1
        return expiredTap
    }

    /// Whether the disc follows the finger at this translation (a pure query: the gesture's offset reads it).
    public func movesDisc(translation: DiscPoint) -> Bool {
        switch mode {
        case .moving: true
        case .idle, .pressing: Self.exceeds(translation)
        case .menu: false
        }
    }

    /// The finger moved; `action` is the button under it (nil when none or no menu). Returns true when this event
    /// starts the disc move. Idempotent for the same input.
    public mutating func moved(translation newTranslation: DiscPoint, over action: MiniVinylQuickAction?) -> Bool {
        translation = newTranslation
        switch mode {
        case .idle, .moving:
            return false
        case .pressing:
            guard Self.exceeds(newTranslation) else { return false }
            mode = .moving
            secondTap = false
            return true
        case .menu:
            let sinceMenu = DiscPoint(
                x: newTranslation.x - menuTranslation.x, y: newTranslation.y - menuTranslation.y)
            if !movedInMenu && Self.exceeds(sinceMenu) { movedInMenu = true }
            highlighted = movedInMenu ? action : nil
            return false
        }
    }

    /// The hold timer of press `press` fired. Returns true when the quick actions show now.
    public mutating func holdElapsed(press: UInt) -> Bool {
        guard press == pressID, mode == .pressing else { return false }
        mode = .menu
        menuTranslation = translation
        movedInMenu = false
        highlighted = nil
        secondTap = false
        return true
    }

    /// The finger lifts at `translation`, over `action` (nil when none or no menu).
    public mutating func touchUp(
        translation newTranslation: DiscPoint, over action: MiniVinylQuickAction?, at time: Double
    ) -> Release {
        _ = moved(translation: newTranslation, over: action)
        let release: Release
        switch mode {
        case .idle:
            release = .ignored
        case .pressing:
            if time - downAt >= Self.holdDuration {
                // The hold timer is late: a still hold, the actions open and stay.
                release = .keepMenu
            } else if secondTap {
                release = .doubleTap
            } else {
                pendingTapAt = time
                release = .tap
            }
        case .moving:
            release = .settle
        case .menu:
            if let highlighted {
                release = .perform(highlighted)
            } else {
                release = movedInMenu ? .closeMenu : .keepMenu
            }
        }
        mode = .idle
        highlighted = nil
        secondTap = false
        return release
    }

    /// The system took the touch (no release). Returns the mode the press was in; an idle machine (a release
    /// already handled) is left untouched, pending tap included.
    public mutating func cancel() -> Mode {
        let was = mode
        guard was != .idle else { return .idle }
        mode = .idle
        highlighted = nil
        secondTap = false
        return was
    }

    /// The double-tap interval after the tap released at `time` has passed: true when that tap is still pending
    /// (no touch-down since), and it is consumed.
    public mutating func pendingTapExpired(endedAt time: Double) -> Bool {
        guard let pending = pendingTapAt, pending == time else { return false }
        pendingTapAt = nil
        return true
    }

    private static func exceeds(_ translation: DiscPoint) -> Bool {
        translation.x * translation.x + translation.y * translation.y > slop * slop
    }
}
