// Bidirectional variable-rate reader: 4-point Hermite (Catmull-Rom) interpolation, a triangular
// anti-alias kernel above 1x, and a position-based fade toward missing PCM.
// Stateless and allocation-free: every function is a pure function of its arguments.
// No Foundation. Design: docs/design/platter-dsp.md.

public enum VariableRateReader {
    /// Taps on each side of the centre tap of the anti-alias kernel (13 taps in total).
    public static let antiAliasHalfTaps: Int = 6
    /// Largest half-width of the anti-alias kernel, source frames.
    public static let maximumKernelHalfWidth: Double = 6
    /// Farthest frame the reader can touch on either side of the read position
    /// (kernel half-width + 2 frames of Hermite support).
    public static let reach: Int = 8
    /// Largest read position magnitude accepted (keeps `Double -> Int` conversion safe).
    public static let maximumPosition: Double = 1.0e15

    /// `3t^2 - 2t^3` on `[0, 1]`, clamped outside. Slope is at most 1.5.
    @inline(__always)
    public static func smoothstep(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        return t * t * (3 - 2 * t)
    }

    /// Half-width (source frames) of the anti-alias kernel for a read step of `step` source frames
    /// per output frame. Zero up to 1x, continuous everywhere, equal to the step from 2x up.
    @inline(__always)
    public static func kernelHalfWidth(step: Double) -> Double {
        let a = abs(step)
        guard a > 1 else { return 0 }  // also false for NaN
        return min(a * min(1, a - 1), maximumKernelHalfWidth)
    }

    @inline(__always)
    static func fetch(_ samples: UnsafePointer<Float>, _ window: PCMWindow, _ frame: Int) -> Float {
        let index = frame &- window.startFrame
        if index >= 0 && index < window.frameCount { return samples[index] }
        return 0
    }

    /// Catmull-Rom interpolation at a fractional track position. On a whole frame the stored
    /// sample is returned untouched, which is what makes 1x playback bit-exact.
    @inline(__always)
    static func hermite(_ samples: UnsafePointer<Float>, _ window: PCMWindow, _ position: Double) -> Float {
        let floorPosition = position.rounded(.down)
        let frame = Int(floorPosition)
        let t = Float(position - floorPosition)
        let y0 = fetch(samples, window, frame)
        if t == 0 { return y0 }
        let ym = fetch(samples, window, frame &- 1)
        let y1 = fetch(samples, window, frame &+ 1)
        let y2 = fetch(samples, window, frame &+ 2)
        let c1 = 0.5 * (y1 - ym)
        let c2 = ym - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym) + 1.5 * (y0 - y1)
        return ((c3 * t + c2) * t + c1) * t + y0
    }

    /// Reads one sample of one channel.
    /// - Parameters:
    ///   - samples: channel buffer of `window` (`channel0` or `channel1`).
    ///   - position: track position in source frames (fractional, any sign).
    ///   - step: source frames travelled per output frame (signed); selects the anti-alias width.
    public static func read(
        samples: UnsafePointer<Float>,
        window: PCMWindow,
        position: Double,
        step: Double
    ) -> Float {
        guard position.isFinite, abs(position) <= maximumPosition else { return 0 }
        let halfWidth = kernelHalfWidth(step: step)
        if halfWidth <= 0 {
            return hermite(samples, window, position)
        }
        // Triangular kernel sampled at 13 fixed taps: weights are constant and offsets are a
        // continuous function of the step, so the output is continuous in both position and rate.
        let taps = antiAliasHalfTaps
        let spacing = halfWidth / Double(taps + 1)
        let norm = Float((taps + 1) * (taps + 1))
        var sum: Float = 0
        var j = -taps
        while j <= taps {
            let weight = Float(taps + 1 - abs(j))
            sum += weight * hermite(samples, window, position + Double(j) * spacing)
            j += 1
        }
        return sum / norm
    }

    /// Gain in `[0, 1]` that reaches zero before the reader can touch missing PCM.
    ///
    /// A window edge that coincides with the start or the end of the track is not an edge: beyond
    /// it there is true silence. Any other edge gets a smoothstep fade `fadeFrames` long that
    /// ends `reach` frames inside the window. The gain depends on the position only, so its
    /// change per sample is at most `1.5 * |step| / fadeFrames`.
    public static func edgeGain(window: PCMWindow, position: Double, fadeFrames: Double) -> Double {
        guard position.isFinite else { return 0 }
        guard window.channel0 != nil, window.frameCount > 0 else {
            // No PCM: only positions outside the track are known (silence), everything else is missing.
            return 0
        }
        let fade = max(fadeFrames, 1)
        var gain = 1.0
        if window.startFrame > 0 {
            let edge = Double(window.startFrame) + Double(reach)
            gain *= smoothstep((position - edge) / fade)
        }
        if window.endFrame < window.trackFrameCount {
            let edge = Double(window.endFrame) - 1 - Double(reach)
            gain *= smoothstep((edge - position) / fade)
        }
        return gain
    }
}
