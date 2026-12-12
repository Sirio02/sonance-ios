import Foundation

/// What the recognition worker is doing right now, for the status card on Home and the Diagnostics line (slice 4.5b).
/// `RecognitionCoordinator.activity` publishes it; counts only, never a name.
enum RecognitionActivity: Equatable, Sendable {
    /// Nothing pending, or nothing due and no wake-up planned.
    case idle
    /// Every pending track waits for its own retry time; the worker wakes up by itself at `until` (slice 4.5c).
    case waiting(until: Date)
    /// This drain: tracks finished / tracks pending when it started (grows when new tracks arrive).
    case running(done: Int, total: Int)
    /// The provider answered busy: nothing is asked until `until`. `offline` when the device had no connection.
    case paused(until: Date, offline: Bool)
    /// The app is in the background: pending tracks wait for the foreground.
    case background
    /// Online lookups are switched off in `RecognitionSettings`.
    case disabled
}
