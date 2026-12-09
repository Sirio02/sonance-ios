// `Duration` as a floating-point number of seconds. Pure, no Foundation.

extension Duration {
    /// The whole duration in seconds (seconds plus attoseconds, 1 s = 10^18 as). Used for timings and logs, where
    /// a `Double` is precise enough.
    public var totalSeconds: Double {
        let parts: (seconds: Int64, attoseconds: Int64) = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
