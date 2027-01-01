// Angle and speed constants of the platter (SPEC 7.2). Pure functions, no imports.

/// Angle math shared by the model, the UI and the tests.
///
/// The disc angle is a function of the audio playhead only:
/// `angle = (playheadSeconds * rpm * 6 deg/s) mod 360`. The playback rate never appears,
/// because it is already inside the playhead.
public enum PlatterMath {
    /// 33 1/3 rpm: 200 deg/s, one turn = 1.8 s of audio.
    public static let rpm33: Double = 100.0 / 3.0

    /// Seconds of audio in one full turn.
    public static func secondsPerTurn(rpm: Double) -> Double {
        60.0 / rpm
    }

    /// Degrees of rotation per second of audio.
    /// Test support.
    public static func degreesPerSecond(rpm: Double) -> Double {
        rpm * 6.0
    }

    /// Unwrapped angle in turns (can be negative or larger than 1).
    public static func angleTurns(playheadSeconds: Double, rpm: Double) -> Double {
        playheadSeconds * rpm / 60.0
    }

    /// Angle in degrees, wrapped to `[0, 360)`. Returns 0 for non-finite input.
    public static func angleDegrees(playheadSeconds: Double, rpm: Double) -> Double {
        let raw = playheadSeconds * rpm * 6.0
        guard raw.isFinite else { return 0 }
        var wrapped = raw.truncatingRemainder(dividingBy: 360.0)
        if wrapped < 0 { wrapped += 360.0 }
        if wrapped >= 360.0 { wrapped = 0 }
        return wrapped
    }
}
