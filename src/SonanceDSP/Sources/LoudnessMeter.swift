// Integrated loudness (ITU-R BS.1770-4) and sample peak of a track, for even volume (ADR 0050). It measures files in
// the background and is never called on the audio thread (it allocates). No Foundation: only the C math library.
//
// How: each channel goes through the K weighting (a high shelf, then a high pass); the mean square is taken over
// blocks of 400 ms, one every 100 ms; the loudness is the mean of the blocks above two gates, -70 LUFS and then 10 LU
// below the mean of those. Memory: one number per block above the first gate, so at most 80 bytes per second of audio.

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

public struct LoudnessMeter: Sendable {
    /// `-0.691 + 10 log10(power)`: with it a 997 Hz sine at 0 dBFS in one channel reads -3.01 LUFS.
    private static var offset: Double { -0.691 }
    private static var absoluteGate: Double { -70 }

    private let weighting: KWeighting
    private let isStereo: Bool
    /// False for a sample rate the K weighting cannot work at: only the peak is measured.
    private let hasUsableRate: Bool
    /// 100 ms: the distance between two blocks, a quarter of a block.
    private let hopFrames: Int
    /// Mean square of a block at the absolute gate.
    private let gatePower: Double

    private var leftState = KWeighting.State()
    private var rightState = KWeighting.State()
    /// Weighted energy of the hop being filled and of the three before it, the oldest first.
    private var hopEnergy: Double = 0
    private var hopFilled: Int = 0
    private var earlier: (Double, Double, Double) = (0, 0, 0)
    /// Whole hops so far, counted up to 4 (a block needs 4).
    private var hopCount: Int = 0
    /// Mean square of every block above the absolute gate.
    private var blocks: [Double] = []

    /// Largest sample magnitude so far, 1 = 0 dBFS (a sample peak, not a true peak).
    public private(set) var peak: Float = 0

    /// - Parameters:
    ///   - sampleRate: rate of the samples, Hz; below 4 kHz (or not a number) there is no loudness, only the peak.
    ///   - channels: 1 or 2. A mono track counts as one channel, 3 LU below the same signal in two.
    public init(sampleRate: Double, channels: Int) {
        let usable: Bool = sampleRate >= 4_000 && sampleRate <= 1_000_000  // false for NaN
        let rate: Double = usable ? sampleRate : 48_000
        hasUsableRate = usable
        isStereo = channels > 1
        weighting = KWeighting(sampleRate: rate)
        hopFrames = Int((0.1 * rate).rounded())
        gatePower = pow(10, (Self.absoluteGate - Self.offset) / 10)
    }

    /// Adds the next `count` frames, in pieces of any length. Mono: the same pointer twice (`right` is not read).
    /// A sample that is not a finite number counts as 0, or it would stay in the filters for the rest of the track.
    public mutating func add(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        var done = 0
        while done < count {
            let frames: Int = min(count - done, hopFrames - hopFilled)
            let l: (energy: Double, peak: Float) = weighting.run(left + done, count: frames, state: &leftState)
            hopEnergy += l.energy
            peak = max(peak, l.peak)
            if isStereo {
                let r: (energy: Double, peak: Float) = weighting.run(right + done, count: frames, state: &rightState)
                hopEnergy += r.energy
                peak = max(peak, r.peak)
            }
            hopFilled += frames
            done += frames
            if hopFilled == hopFrames { closeHop() }
        }
    }

    /// Loudness of everything added so far, LUFS. `nil`: shorter than one block (400 ms), or nothing above -70 LUFS
    /// (silence). A last block that is not whole is left out, as the standard says.
    public func integratedLUFS() -> Double? {
        guard hasUsableRate, !blocks.isEmpty else { return nil }
        var sum: Double = 0
        for power in blocks { sum += power }
        let relativeGate: Double = 0.1 * sum / Double(blocks.count)  // -10 LU
        var gatedSum: Double = 0
        var gatedCount = 0
        for power in blocks where power > relativeGate {
            gatedSum += power
            gatedCount += 1
        }
        guard gatedCount > 0 else { return nil }
        return Self.offset + 10 * log10(gatedSum / Double(gatedCount))
    }

    private mutating func closeHop() {
        hopCount = min(hopCount + 1, 4)
        if hopCount == 4 {
            let energy: Double = earlier.0 + earlier.1 + earlier.2 + hopEnergy
            let power: Double = energy / Double(4 * hopFrames)
            if power > gatePower { blocks.append(power) }
        }
        earlier = (earlier.1, earlier.2, hopEnergy)
        hopEnergy = 0
        hopFilled = 0
        leftState.settle()
        rightState.settle()
    }
}

/// The K weighting at one sample rate: the two biquads of BS.1770-4. The standard gives coefficients for 48 kHz only;
/// these come from the analog parameters behind them, through the bilinear transform (at 48 kHz: the standard's own
/// numbers to 13 digits).
private struct KWeighting: Sendable {
    /// Both filters of one channel (transposed direct form II).
    struct State: Sendable {
        var shelf0: Double = 0
        var shelf1: Double = 0
        var pass0: Double = 0
        var pass1: Double = 0

        /// In silence the state decays for ever: to 0 before it gets to denormal numbers (slow). All together.
        mutating func settle() {
            let largest: Double = max(max(abs(shelf0), abs(shelf1)), max(abs(pass0), abs(pass1)))
            if largest < 1e-30 { self = State() }
        }
    }

    // High shelf, its numerator scaled by the gain of the high pass.
    private let b0: Double
    private let b1: Double
    private let b2: Double
    private let a1: Double
    private let a2: Double
    // High pass: the numerator is 1, -2, 1.
    private let c1: Double
    private let c2: Double

    init(sampleRate: Double) {
        // High shelf: +4 dB above about 1.7 kHz (the head).
        let shelfQ: Double = 0.707_175_236_955_419_6
        let k: Double = tan(Double.pi * 1_681.974_450_955_533 / sampleRate)
        let high: Double = pow(10, 3.999_843_853_973_347 / 20)
        let middle: Double = pow(high, 0.499_666_774_154_541_6)
        let kk: Double = k * k
        let damping: Double = k / shelfQ
        let a0: Double = 1 + damping + kk
        // High pass at about 38 Hz.
        let pass: (a0: Double, a1: Double, a2: Double) = Self.highPass(sampleRate: sampleRate)
        // The standard's high pass has the numerator 1, -2, 1 at 48 kHz, not divided by a0: a gain of a0(48 kHz) kept
        // at every rate, or the same music would read differently at each (0.2 dB at 8 kHz).
        let gain: Double = Self.highPass(sampleRate: 48_000).a0 / pass.a0
        b0 = gain * (high + middle * damping + kk) / a0
        b1 = gain * 2 * (kk - high) / a0
        b2 = gain * (high - middle * damping + kk) / a0
        a1 = 2 * (kk - 1) / a0
        a2 = (1 - damping + kk) / a0
        c1 = pass.a1
        c2 = pass.a2
    }

    /// The high pass' denominator: `a0` before the division by itself, `a1` and `a2` after.
    private static func highPass(sampleRate: Double) -> (a0: Double, a1: Double, a2: Double) {
        let k: Double = tan(Double.pi * 38.135_470_876_024_44 / sampleRate)
        let kk: Double = k * k
        let damping: Double = k / 0.500_327_037_323_877_3
        let a0: Double = 1 + damping + kk
        return (a0, 2 * (kk - 1) / a0, (1 - damping + kk) / a0)
    }

    /// Filters `count` samples of one channel: the energy after the weighting and the peak before it.
    func run(_ samples: UnsafePointer<Float>, count: Int, state: inout State) -> (energy: Double, peak: Float) {
        var s: State = state
        var energy: Double = 0
        var highest: Float = 0
        for i in 0..<count {
            let sample: Float = samples[i]
            let magnitude: Float = abs(sample)
            var x: Double = 0
            if magnitude <= Float.greatestFiniteMagnitude {  // false for NaN and infinity
                x = Double(sample)
                if magnitude > highest { highest = magnitude }
            }
            let y: Double = b0 * x + s.shelf0
            s.shelf0 = b1 * x - a1 * y + s.shelf1
            s.shelf1 = b2 * x - a2 * y
            let w: Double = y + s.pass0
            s.pass0 = s.pass1 - 2 * y - c1 * w
            s.pass1 = y - c2 * w
            energy += w * w
        }
        state = s
        return (energy, highest)
    }
}
