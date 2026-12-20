/// Which IO buffer Sonance asks the audio session for (ADR 0043): the short one while the app is in front, so a scratch
/// and the first play answer at once; the system's in the background or with the screen locked, where nobody touches the
/// disc and a 2.5 ms buffer only wakes the phone about 400 times a second.
public enum IOBufferPolicy {
    /// Seconds to ask for; nil = the system default. `foreground`: the choice for an app in front (nil = the system's).
    public static func preferredSeconds(foreground: Double?, inBackground: Bool) -> Double? {
        inBackground ? nil : foreground
    }
}
