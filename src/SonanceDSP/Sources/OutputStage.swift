// What runs between the kernel and the output gate (ADR 0040, 0067): equalizer, "Analogico", limiter. One value type, so that the
// exact sequence of the render callback is tested on Linux. No Foundation.

/// Render thread (created and destroyed on the main thread while no callback can run).
public struct OutputStage {
    private var equalizer: Equalizer
    private var analog: AnalogStage
    private var limiter: PeakLimiter

    /// Starts on `table` and on the switch's value with everything settled: no fade, and the limiter fully active if one of
    /// them works on the signal.
    public init(exchange: EqualizerExchange, table: EqualizerTable, analog control: AnalogSwitch, sampleRate: Double) {
        equalizer = Equalizer(exchange: exchange, initial: table, sampleRate: sampleRate)
        analog = AnalogStage(control: control, sampleRate: sampleRate)
        limiter = PeakLimiter(sampleRate: sampleRate, active: !table.isBypass || control.isOn)
    }

    /// Frees the memory of the stages. Once, with no callback running.
    public func destroy() {
        equalizer.destroy()
        analog.destroy()
    }

    /// One of the stages is working on the signal (fades and ramps included).
    public var isInPath: Bool { equalizer.isInPath || analog.isInPath || limiter.isInPath }

    /// Processes `frameCount` frames in place. Equalizer flat, "Analogico" off, no fade running and no reason to limit: the buffers
    /// are not touched, the output is bit-identical to the input. The result does not depend on the block size.
    ///
    /// `crossfadeOn` (the limiter's second reason) holds for all the frames given; when it changes inside a block,
    /// call this once per stretch. `rate`: the record's speed at the end of these frames (1 = as it was cut).
    public mutating func process(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frameCount: Int, crossfadeOn: Bool,
        rate: Double
    ) {
        // REAL-TIME: each pass handles at least one frame, so the loop is bounded by the frame count.
        var done = 0
        while done < frameCount {
            let leftPart: UnsafeMutablePointer<Float> = left + done
            var rightPart: UnsafeMutablePointer<Float>?
            if let right { rightPart = right + done }
            let segment: (frames: Int, inPath: Bool) = equalizer.process(
                left: leftPart, right: rightPart, frameCount: frameCount - done)
            var inner = 0
            while inner < segment.frames {
                let left: UnsafeMutablePointer<Float> = leftPart + inner
                var right: UnsafeMutablePointer<Float>?
                if let rightPart { right = rightPart + inner }
                let part: (frames: Int, inPath: Bool) = analog.process(
                    left: left, right: right, frameCount: segment.frames - inner, rate: rate)
                limiter.process(
                    left: left, right: right, frameCount: part.frames, equalizerOn: segment.inPath || part.inPath,
                    crossfadeOn: crossfadeOn)
                inner += part.frames
            }
            done += segment.frames
        }
    }

    /// What the limiter did since the previous call.
    public mutating func takeLimiterActivity() -> LimiterActivity {
        // REAL-TIME: copies two numbers.
        limiter.takeActivity()
    }
}
