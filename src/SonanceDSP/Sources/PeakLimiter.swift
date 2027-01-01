// The anti-clipping limiter of the render path (ADR 0040, SPEC 8 and 19 #4): ceiling -1 dBFS, stereo-linked,
// instant attack, gradual release, no lookahead, so it adds no delay to a scratch. No Foundation.

/// What the limiter did since the last `takeActivity()`.
public struct LimiterActivity: Sendable, Equatable {
    /// Frames played at least 0.1 dB below their own level (release included).
    public var limitedFrames: Int
    /// Smallest gain applied, linear (1 = it never worked). Decibels are for the main thread to compute.
    public var minimumGain: Double

    public init(limitedFrames: Int = 0, minimumGain: Double = 1) {
        self.limitedFrames = limitedFrames
        self.minimumGain = minimumGain
    }
}

/// Two independent reasons put it in the path: the equalizer and a crossfade. It enters and leaves over 50 ms by
/// weighting its gain reduction from 0 to 1: at weight w a peak P above the ceiling C comes out at P - w (P - C),
/// that is, the ceiling slides from the signal's own peak down to -1 dBFS. This has no step at any input level
/// (a ceiling that started at a fixed value would cut a hotter signal at once). A signal below the ceiling is never
/// changed. With the weight at 1 (`isFullyActive`) no output sample exceeds the ceiling.
public struct PeakLimiter: Sendable {
    /// Linear ceiling: -1 dBFS, rounded down (10^(-1/20) = 0.8912509...).
    public static var ceiling: Float { 0.891_25 }

    private let ceiling: Double
    /// Share of the missing gain recovered per frame (time constant 150 ms).
    private let releaseStep: Double
    private let rampFrames: Int
    /// 0 = out of the path, `rampFrames` = fully active.
    private var rampPosition: Int
    private var gain: Double
    private var activity: LimiterActivity

    /// `active`: starts fully active (a rebuild with the equalizer already on).
    public init(sampleRate: Double, active: Bool = false) {
        ceiling = Double(Self.ceiling)
        releaseStep = min(1 / (0.15 * sampleRate), 1)
        rampFrames = max(Int((0.05 * sampleRate).rounded()), 1)
        rampPosition = active ? rampFrames : 0
        gain = 1
        activity = LimiterActivity()
    }

    public var isInPath: Bool { rampPosition > 0 }
    public var isFullyActive: Bool { rampPosition == rampFrames }

    /// The activity since the previous call, then starts again from zero. Render thread.
    public mutating func takeActivity() -> LimiterActivity {
        // REAL-TIME: copies two numbers.
        let result: LimiterActivity = activity
        activity.limitedFrames = 0
        activity.minimumGain = 1
        return result
    }

    /// Limits `frameCount` frames in place. Out of the path, with no reason, the buffers are not touched.
    /// The reasons hold for all the frames given: call it once per stretch when a reason changes inside a block.
    public mutating func process(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frameCount: Int,
        equalizerOn: Bool, crossfadeOn: Bool
    ) {
        // REAL-TIME: pure arithmetic, loop bounded by the frame count.
        let wanted: Bool = equalizerOn || crossfadeOn
        if !wanted && rampPosition == 0 { return }
        var frame = 0
        while frame < frameCount {
            if wanted {
                if rampPosition < rampFrames { rampPosition += 1 }
            } else {
                rampPosition -= 1
                if rampPosition <= 0 {
                    // Out: this frame and the rest of the block stay as they are.
                    rampPosition = 0
                    gain = 1
                    return
                }
            }

            // A non-finite sample counts as silence: it reaches neither the gain nor the output.
            let rawLeft: Float = left[frame]
            let inputLeft: Double = rawLeft.isFinite ? Double(rawLeft) : 0
            var inputRight: Double = 0
            if let right {
                let rawRight: Float = right[frame]
                inputRight = rawRight.isFinite ? Double(rawRight) : 0
            }

            // Release first, then the attack: the gain always fits this very frame.
            if gain < 1 {
                gain += (1 - gain) * releaseStep
                if gain > 0.999_99 { gain = 1 }  // an exponential never arrives; the last 0.0001 dB do not matter
            }
            let peak: Double = max(inputLeft.magnitude, inputRight.magnitude)
            if peak * gain > ceiling { gain = ceiling / peak }

            var applied: Double = gain
            if rampPosition < rampFrames {
                let weight: Double = Double(rampPosition) / Double(rampFrames)
                applied = 1 - weight * (1 - gain)
            }
            // Fully active: peak * gain <= ceiling up to a double rounding error, and the ceiling is a Float, so
            // the conversion cannot land above it. With `applied` at 1 the sample keeps its bits.
            left[frame] = Float(inputLeft * applied)
            if let right { right[frame] = Float(inputRight * applied) }

            if applied < activity.minimumGain { activity.minimumGain = applied }
            if applied < 0.988_553_1 { activity.limitedFrames &+= 1 }  // -0.1 dB
            frame += 1
        }
    }
}
