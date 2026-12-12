/// Pure rules of the recognition worker (ADR 0031 #6) that do not touch the store or the network, so they are tested
/// on Linux. The app's `Recognizer` calls them.
public enum RecognitionRules {
    /// "live" -> "Live", "remastered" -> "Remastered"; nil when the name carries no version word.
    public static func versionText(_ versions: [String]) -> String? {
        if versions.isEmpty { return nil }
        return versions.map { (word: String) -> String in word.prefix(1).uppercased() + word.dropFirst() }
            .joined(separator: " ")
    }

    /// Per-track deferral after a busy or failed lookup: exponential, 1, 2, 4 ... minutes, at most 6 hours, never less
    /// than the provider's Retry-After. Not the same as `ProviderQueue.Policy.backoff`, which spaces the retries of one
    /// request inside the queue (seconds, capped at one minute); this one decides when a whole track is tried again.
    /// Pause of the whole drain after a busy answer, by the busy answers in a row before it: a busy service starts at
    /// 20 s (MusicBrainz sheds load in bursts, ADR 0034 #7), offline at 1 minute; doubles, at most 30 minutes, never
    /// less than the provider's Retry-After.
    public static func drainPauseSeconds(consecutiveBusy: Int, offline: Bool, retryAfter: Double?) -> Double {
        let exponent: Int = min(max(consecutiveBusy, 0), 10)
        let base: Double = offline ? 60 : 20
        return max(min(base * Double(1 << exponent), 1800), retryAfter ?? 0)
    }

    public static func retryDelaySeconds(attempts: Int, retryAfter: Double?) -> Double {
        let exponent: Int = min(max(attempts, 0), 9)
        let backoff: Double = min(60 * Double(1 << exponent), 6 * 3600)
        return max(backoff, retryAfter ?? 0)
    }
}
