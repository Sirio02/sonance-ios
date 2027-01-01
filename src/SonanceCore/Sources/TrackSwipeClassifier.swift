// Track change by a horizontal swipe OUTSIDE the disc (SPEC 7.3 "Altri gesti", slice 5.2): left = next,
// right = previous. SPEC 19 #1 asks for 0 involuntary track changes in 60 s of scratch, so a swipe is refused
// while a hand is on the disc and shortly after it lifted (a second finger or a palm brushing the title band
// while scratching). Pure, no Foundation: points, points per second, seconds.

/// The track a swipe asks for.
public enum TrackSwipe: String, Sendable, Equatable {
    case next
    case previous
}

/// Decides whether a finished drag on the title band is a track-change swipe.
public enum TrackSwipeClassifier {
    /// A slow swipe must travel this far horizontally.
    public static let minimumDistance: Double = 60
    /// A flick (fast release) may travel less, down to this.
    public static let flickDistance: Double = 32
    /// Horizontal release speed of a flick, points per second.
    public static let flickSpeed: Double = 600
    /// Horizontal over vertical travel, at least.
    public static let dominance: Double = 1.5
    /// Seconds after the hand left the disc during which no swipe counts.
    public static let quietAfterScratch: Double = 0.35

    /// `translationX/Y`: the drag's travel; `velocityX`: its horizontal speed at release; `handOnDisc`: a scratch
    /// gesture is active; `secondsSinceHandLifted`: time since the last one ended (`nil` = none yet).
    public static func classify(
        translationX: Double, translationY: Double, velocityX: Double = 0, handOnDisc: Bool = false,
        secondsSinceHandLifted: Double? = nil
    ) -> TrackSwipe? {
        guard !handOnDisc else { return nil }
        if let lifted = secondsSinceHandLifted, lifted.isFinite, lifted < quietAfterScratch { return nil }
        guard translationX.isFinite, translationY.isFinite else { return nil }
        let horizontal = abs(translationX)
        guard horizontal > dominance * abs(translationY) else { return nil }
        let speed = velocityX.isFinite ? velocityX : 0
        let isFlick = horizontal >= flickDistance && abs(speed) >= flickSpeed && (speed < 0) == (translationX < 0)
        guard horizontal >= minimumDistance || isFlick else { return nil }
        return translationX < 0 ? .next : .previous
    }
}
