/// How the record answers the hand: constants, tuned by ear on the device (spike S0.3a). `VinylLab` hands them to the
/// engine, `PlayerModel` the IO buffer.
enum VinylDials {
    static let handLead: Double = -0.5
    static let flickThreshold: Double = 2.5
    static let flickDeceleration: Double = 4.0
    static let releaseTime: Double = 0.2
    /// Preferred IO buffer while the app is in front, seconds (ADR 0043).
    static let ioBufferSeconds: Double = 0.0025
}
