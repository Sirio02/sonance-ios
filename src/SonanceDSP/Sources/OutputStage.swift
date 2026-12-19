// What runs between the kernel and the output gate (ADR 0040): equalizer, then limiter. One value type, so that the
// exact sequence of the render callback is tested on Linux. No Foundation.

/// Render thread (created and destroyed on the main thread while no callback can run).
public struct OutputStage {
    private var equalizer: Equalizer
    private var limiter: PeakLimiter

    /// Starts on `table` with everything settled: no fade, and the limiter fully active if the table filters.
    public init(exchange: EqualizerExchange, table: EqualizerTable, sampleRate: Double) {
        equalizer = Equalizer(exchange: exchange, initial: table, sampleRate: sampleRate)
        limiter = PeakLimiter(sampleRate: sampleRate, active: !table.isBypass)
    }

    /// Frees the equalizer's memory. Once, with no callback running.
    public func destroy() {
        equalizer.destroy()
    }

    /// The equalizer or the limiter is working on the signal (fades and ramps included).
    public var isInPath: Bool { equalizer.isInPath || limiter.isInPath }

    /// Processes `frameCount` frames in place. Equalizer flat, no fade running and no reason to limit: the buffers
    /// are not touched, the output is bit-identical to the input. The result does not depend on the block size.
    ///
    /// `crossfadeOn` (the limiter's second reason) holds for all the frames given; when it changes inside a block,
    /// call this once per stretch.
    public mutating func process(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frameCount: Int, crossfadeOn: Bool
    ) {
        // REAL-TIME: each pass handles at least one frame, so the loop is bounded by the frame count.
        var done = 0
        while done < frameCount {
            let leftPart: UnsafeMutablePointer<Float> = left + done
            var rightPart: UnsafeMutablePointer<Float>?
            if let right { rightPart = right + done }
            let segment: (frames: Int, inPath: Bool) = equalizer.process(
                left: leftPart, right: rightPart, frameCount: frameCount - done)
            limiter.process(
                left: leftPart, right: rightPart, frameCount: segment.frames, equalizerOn: segment.inPath,
                crossfadeOn: crossfadeOn)
            done += segment.frames
        }
    }

    /// What the limiter did since the previous call.
    public mutating func takeLimiterActivity() -> LimiterActivity {
        // REAL-TIME: copies two numbers.
        limiter.takeActivity()
    }
}
