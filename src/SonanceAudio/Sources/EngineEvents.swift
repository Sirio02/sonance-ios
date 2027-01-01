// Attribution of starved frames on the device (slice 5.0b): the engine remembers the kind and the time of its
// last event, and reports every growth of the starved count with the event that preceded it. Counts and kinds
// only: no file name, no title (public repo, Diagnostics).

/// What the engine did last, as far as starved frames are concerned.
public enum EngineEventKind: String, Sendable, CaseIterable {
    /// Nothing since the engine was created.
    case none
    /// `load` at the start of its first track.
    case load
    /// `load` at a position inside its first track (`startSeconds > 0`, a restored queue).
    case loadAt
    case skip
    case seek
    case setUpcoming
    /// The platter entered another track of the window by itself (gapless crossing, repeat, scratch back).
    case crossing
    /// The platter went past the end of the window, or into a track `setUpcoming` had replaced.
    case queueEnd
    /// A hand command on the disc (`ScratchController.begin` / `move` / `end`).
    case scratch
    /// The audio engine started (`play()` on a stopped engine, `start()`, a restart after a configuration change).
    case start
}

/// One growth of the starved count (`RenderStatistics.starvedFrames`), as seen by the engine on the main actor.
public struct StarvedEvent: Sendable, Equatable {
    /// Starved frames added since the previous report.
    public let frames: UInt64
    /// The engine's last event before the report.
    public let lastEvent: EngineEventKind
    /// Milliseconds from that event to the report (the report comes up to about 20 ms after the frames were
    /// rendered); 0 when `lastEvent` is `.none`.
    public let millisecondsSinceEvent: Double
    /// Jumps released because their window did not arrive in time (or failed to decode) since the engine was
    /// created: a starved count right after one of them is that wait giving up.
    public let releasedUnready: Int

    public init(frames: UInt64, lastEvent: EngineEventKind, millisecondsSinceEvent: Double, releasedUnready: Int) {
        self.frames = frames
        self.lastEvent = lastEvent
        self.millisecondsSinceEvent = millisecondsSinceEvent
        self.releasedUnready = releasedUnready
    }
}
