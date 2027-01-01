// The 10-band equalizer of the render path (ADR 0040): RBJ peaking biquads, one octave wide, plus a preamp.
// The main thread computes the coefficients (`EqualizerTable`) and hands them over lock-free
// (`EqualizerExchange`); the render thread filters (`Equalizer`). No Foundation: only the C math library, and
// only in `EqualizerTable.init`, which never runs on the audio thread.

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif
import Synchronization

// MARK: - Coefficients (main thread)

/// The coefficients of one equalizer setting at one sample rate. Computed off the audio thread (it allocates and
/// calls the math library).
public struct EqualizerTable: Sendable, Equatable {
    public static var bandCount: Int { 10 }
    /// Centres of the ISO octave bands, Hz.
    public static var bandFrequencies: [Double] {
        [31.5, 63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    }
    /// Gains and preamp are clamped to plus or minus this many dB.
    public static var maximumGain: Float { 24 }

    // Layout of `values`: 5 coefficients per band (b0 b1 b2 a1 a2, with a0 = 1), then one flag per band
    // (1 = filters, 0 = neutral), the linear preamp gain and the bypass flag (1 = nothing to do).
    static var activeOffset: Int { 50 }
    static var preampOffset: Int { 60 }
    static var bypassOffset: Int { 61 }
    static var stride: Int { 62 }

    let values: [Double]

    /// - Parameters:
    ///   - gains: dB per band; missing bands are 0, non-finite values are 0.
    ///   - preamp: gain of the whole signal, dB.
    ///   - sampleRate: rate of the samples to filter. A band at 90% of its Nyquist frequency or above is neutral:
    ///     next to Nyquist the bilinear transform would turn the peak into a broadband gain.
    public init(gains: [Float], preamp: Float, sampleRate: Double) {
        var values = [Double](repeating: 0, count: Self.stride)
        let frequencies: [Double] = Self.bandFrequencies
        let highest: Double = 0.45 * sampleRate
        var bypass = true
        for band in 0..<Self.bandCount {
            let base: Int = band * 5
            values[base] = 1  // neutral
            let gain: Double = band < gains.count ? Self.clamped(gains[band]) : 0
            let frequency: Double = frequencies[band]
            guard gain != 0, frequency < highest else { continue }
            // RBJ audio EQ cookbook, peakingEQ, bandwidth in octaves.
            let amplitude: Double = pow(10, gain / 40)
            let omega: Double = 2 * Double.pi * frequency / sampleRate
            let sine: Double = sin(omega)
            let halfOctave: Double = 0.346_573_590_279_972_65  // ln(2) / 2, bandwidth 1 octave
            let alpha: Double = sine * sinh(halfOctave * omega / sine)
            let a0: Double = 1 + alpha / amplitude
            let middle: Double = -2 * cos(omega) / a0
            values[base] = (1 + alpha * amplitude) / a0
            values[base + 1] = middle
            values[base + 2] = (1 - alpha * amplitude) / a0
            values[base + 3] = middle
            values[base + 4] = (1 - alpha / amplitude) / a0
            values[Self.activeOffset + band] = 1
            bypass = false
        }
        let preampGain: Double = Self.clamped(preamp)
        if preampGain != 0 { bypass = false }
        values[Self.preampOffset] = preampGain == 0 ? 1 : pow(10, preampGain / 20)
        values[Self.bypassOffset] = bypass ? 1 : 0
        self.values = values
    }

    /// Raw values (tests of the exchange).
    init(values: [Double]) {
        precondition(values.count == Self.stride)
        self.values = values
    }

    /// No band filters and the preamp is 0 dB: the equalizer leaves the path.
    public var isBypass: Bool { values[Self.bypassOffset] != 0 }

    /// Highest point of the curve of `gains` (no preamp) between 25 Hz and 20 kHz, dB, at least 0. Neighbouring
    /// boosts overlap, so it can be well above the largest gain. Read at 48 kHz, six points per octave (within
    /// 0.1 dB); the other usual rates differ only near the top band. Main thread: math library.
    public static func curvePeak(gains: [Float]) -> Double {
        let sampleRate: Double = 48_000
        let table = EqualizerTable(gains: gains, preamp: 0, sampleRate: sampleRate)
        var highest: Double = 0
        for point in 0..<58 {
            let frequency: Double = 25 * pow(2, Double(point) / 6)
            let omega: Double = 2 * Double.pi * frequency / sampleRate
            var power: Double = 1
            for band in 0..<bandCount where table.values[activeOffset + band] != 0 {
                let base: Int = band * 5
                let b: (Double, Double, Double) = (table.values[base], table.values[base + 1], table.values[base + 2])
                let a: (Double, Double, Double) = (1, table.values[base + 3], table.values[base + 4])
                power *= squaredMagnitude(b, omega: omega) / squaredMagnitude(a, omega: omega)
            }
            highest = max(highest, 10 * log10(power))
        }
        return highest
    }

    /// `|c0 + c1 z^-1 + c2 z^-2|^2` on the unit circle.
    private static func squaredMagnitude(_ c: (Double, Double, Double), omega: Double) -> Double {
        let real: Double = c.0 + c.1 * cos(omega) + c.2 * cos(2 * omega)
        let imaginary: Double = c.1 * sin(omega) + c.2 * sin(2 * omega)
        return real * real + imaginary * imaginary
    }

    private static func clamped(_ decibels: Float) -> Double {
        guard decibels.isFinite else { return 0 }
        return Double(min(max(decibels, -maximumGain), maximumGain))
    }
}

// MARK: - Main thread -> render thread

/// Two table slots and one atomic word, `box`: 0 = nothing to take, k + 1 = slot k holds a table the render thread
/// has not taken yet. `box` is `published` and `acknowledged` of `FeedExchange` in one word: taking a table empties
/// it. Both sides are wait-free. One writer (the main thread), one reader (the render thread).
///
/// No half-written table is ever read, and the last value always wins:
/// - The writer first empties `box`. If a table was still in it, the render thread never saw that slot and can no
///   longer take it: the writer rewrites the same slot with the newer value. So a burst of any length collapses to
///   its last table, also while the engine is stopped or no callback runs: the table simply waits in `box`.
/// - If `box` was already empty, the render thread took the last slot written and may still be copying it: the
///   writer uses the other slot. That one is free, because the reader finished with it before it took the last
///   (its exchange releases, the writer's acquires).
/// - During a fade the render thread does not look at `box`; the newest table waits there and is taken on the very
///   frame the fade ends. Nothing has to be published again by the writer.
public final class EqualizerExchange: @unchecked Sendable {
    private let box = Atomic<Int>(0)
    private let slots: UnsafeMutablePointer<Double>
    /// Instance copy of the static size: the render thread never touches a static.
    private let stride: Int
    /// Writer side only: the slot written last.
    private var writtenSlot: Int = 1

    public init() {
        stride = EqualizerTable.stride
        slots = UnsafeMutablePointer<Double>.allocate(capacity: 2 * EqualizerTable.stride)
        slots.initialize(repeating: 0, count: 2 * EqualizerTable.stride)
    }

    deinit {
        slots.deinitialize(count: 2 * stride)
        slots.deallocate()
    }

    /// Main thread. Replaces whatever the render thread has not taken yet. Never waits.
    public func publish(_ table: EqualizerTable) {
        let unread: Int = box.exchange(0, ordering: .acquiringAndReleasing)
        let slot: Int = unread != 0 ? unread - 1 : 1 - writtenSlot
        let target: UnsafeMutablePointer<Double> = slots + slot * stride
        for index in 0..<stride { target[index] = table.values[index] }
        writtenSlot = slot
        box.store(slot + 1, ordering: .releasing)
    }

    /// Main thread: drops a table nobody took. For a rebuild at another sample rate, where a new `Equalizer`
    /// starts from its own initial table.
    public func discardPending() {
        _ = box.exchange(0, ordering: .acquiringAndReleasing)
    }

    /// Render thread: copies the latest table, if there is a new one, to `destination` (`stride` values).
    @inline(__always)
    func take(into destination: UnsafeMutablePointer<Double>) -> Bool {
        // REAL-TIME: two atomic operations at most and a bounded copy; never waits.
        if box.load(ordering: .relaxed) == 0 { return false }
        let full: Int = box.exchange(0, ordering: .acquiringAndReleasing)
        if full == 0 { return false }  // the writer took it back: the newer table comes with a later callback
        let source: UnsafeMutablePointer<Double> = slots + (full - 1) * stride
        var index = 0
        while index < stride {
            destination[index] = source[index]
            index += 1
        }
        return true
    }
}

// MARK: - Filters (render thread)

/// The filters. Two banks (a table and the filter state of two channels each): one plays, the other one receives
/// the next table, then the output crossfades from the first to the second over 20 ms.
///
/// - A table published during a fade is taken when the fade ends, so every change is a complete fade.
/// - The new bank starts from the old bank's state (a neutral band has an all-zero state, which is exact), so a
///   slider drag does not restart the slow low bands at each step.
/// - Bypass is a bank with nothing to do: the fade to it ends on the exact input sample, then `process` returns
///   without touching the buffers.
///
/// Owns raw memory: call `destroy()` once, when no callback can run any more. The exchange must outlive it.
public struct Equalizer {
    private let exchange: Unmanaged<EqualizerExchange>
    /// Two banks: `[table | state of channel 0 | state of channel 1]` each.
    private let memory: UnsafeMutablePointer<Double>
    // Instance copies of the layout: no statics on the render path.
    private let bandCount: Int
    private let activeOffset: Int
    private let preampOffset: Int
    private let bypassOffset: Int
    private let stateOffset: Int
    private let bankStride: Int
    private let fadeFrames: Int
    /// The bank that plays (the old one during a fade).
    private var current: Int
    /// Frames left in the running fade; 0 = none.
    private var fadeRemaining: Int

    /// Starts on `initial` without a fade. Main thread.
    public init(exchange: EqualizerExchange, initial: EqualizerTable, sampleRate: Double) {
        self.exchange = Unmanaged.passUnretained(exchange)
        bandCount = EqualizerTable.bandCount
        activeOffset = EqualizerTable.activeOffset
        preampOffset = EqualizerTable.preampOffset
        bypassOffset = EqualizerTable.bypassOffset
        stateOffset = EqualizerTable.stride
        let bank: Int = EqualizerTable.stride + 2 * 2 * EqualizerTable.bandCount
        bankStride = bank
        fadeFrames = max(Int((0.02 * sampleRate).rounded()), 1)
        current = 0
        fadeRemaining = 0
        memory = UnsafeMutablePointer<Double>.allocate(capacity: 2 * bank)
        memory.initialize(repeating: 0, count: 2 * bank)
        for index in 0..<EqualizerTable.stride { memory[index] = initial.values[index] }
    }

    /// Frees the memory. Once, with no callback running; the value must not be used afterwards.
    public func destroy() {
        memory.deinitialize(count: 2 * bankStride)
        memory.deallocate()
    }

    /// A setting is applied, or a fade is running.
    public var isInPath: Bool {
        // REAL-TIME: one load.
        fadeRemaining > 0 || memory[current * bankStride + bypassOffset] == 0
    }

    /// The filter state of both banks is exactly zero (tests; not called on the render path).
    var isAtRest: Bool {
        for index in 0..<(2 * bankStride) where index % bankStride >= stateOffset {
            if memory[index] != 0 { return false }
        }
        return true
    }

    /// Filters up to `frameCount` frames in place and returns how many it handled: it stops where a fade ends, so
    /// that the caller sees the exact frame at which the equalizer leaves the path (at least 1 frame when
    /// `frameCount > 0`; call again for the rest). `inPath` is false when those frames were left untouched.
    public mutating func process(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frameCount: Int
    ) -> (frames: Int, inPath: Bool) {
        // REAL-TIME: no allocation, no locks; loops bounded by the frame count and the band count.
        if fadeRemaining == 0 { adoptPending() }
        if !isInPath { return (frameCount, false) }
        let old: UnsafeMutablePointer<Double> = memory + current * bankStride
        let oldLeft: UnsafeMutablePointer<Double> = old + stateOffset
        let oldRight: UnsafeMutablePointer<Double> = oldLeft + 2 * bandCount
        var frame = 0
        if fadeRemaining == 0 {
            while frame < frameCount {
                left[frame] = Float(filter(finite(left[frame]), bank: old, state: oldLeft))
                if let right { right[frame] = Float(filter(finite(right[frame]), bank: old, state: oldRight)) }
                frame += 1
            }
            return (frameCount, true)
        }

        let new: UnsafeMutablePointer<Double> = memory + (1 - current) * bankStride
        let newLeft: UnsafeMutablePointer<Double> = new + stateOffset
        let newRight: UnsafeMutablePointer<Double> = newLeft + 2 * bandCount
        let count: Int = min(frameCount, fadeRemaining)
        let first: Int = fadeFrames - fadeRemaining + 1
        let total = Double(fadeFrames)
        while frame < count {
            // Exactly 1 on the last frame: the old bank is gone without a remainder.
            let weight: Double = Double(first + frame) / total
            let inputLeft: Double = finite(left[frame])
            let leftBefore: Double = filter(inputLeft, bank: old, state: oldLeft)
            let leftAfter: Double = filter(inputLeft, bank: new, state: newLeft)
            left[frame] = Float((1 - weight) * leftBefore + weight * leftAfter)
            if let right {
                let inputRight: Double = finite(right[frame])
                let rightBefore: Double = filter(inputRight, bank: old, state: oldRight)
                let rightAfter: Double = filter(inputRight, bank: new, state: newRight)
                right[frame] = Float((1 - weight) * rightBefore + weight * rightAfter)
            }
            frame += 1
        }
        fadeRemaining -= count
        if fadeRemaining == 0 { current = 1 - current }
        return (count, true)
    }

    /// Takes a newer table, if any, into the spare bank and starts the fade to it. Only while no fade runs.
    private mutating func adoptPending() {
        // REAL-TIME: a bounded copy; the exchange outlives every callback.
        let old: UnsafeMutablePointer<Double> = memory + current * bankStride
        let new: UnsafeMutablePointer<Double> = memory + (1 - current) * bankStride
        let taken: Bool = exchange._withUnsafeGuaranteedRef { $0.take(into: new) }
        if !taken { return }
        var band = 0
        while band < bandCount {
            let active: Bool = new[activeOffset + band] != 0
            var channel = 0
            while channel < 2 {
                let offset: Int = stateOffset + 2 * (channel * bandCount + band)
                new[offset] = active ? old[offset] : 0
                new[offset + 1] = active ? old[offset + 1] : 0
                channel += 1
            }
            band += 1
        }
        if old[bypassOffset] != 0 && new[bypassOffset] != 0 {
            current = 1 - current  // flat to flat: nothing to fade, the path stays bit-identical
        } else {
            fadeRemaining = fadeFrames
        }
    }

    /// A non-finite sample counts as silence: it must not stay in the filter state for ever.
    @inline(__always)
    private func finite(_ sample: Float) -> Double {
        // REAL-TIME: pure arithmetic.
        sample.isFinite ? Double(sample) : 0
    }

    /// One sample through the active bands of one bank (transposed direct form II, double precision).
    @inline(__always)
    private func filter(
        _ input: Double, bank: UnsafeMutablePointer<Double>, state: UnsafeMutablePointer<Double>
    ) -> Double {
        // REAL-TIME: pure arithmetic on preallocated memory, loop bounded by the band count.
        var signal: Double = input
        var band = 0
        while band < bandCount {
            if bank[activeOffset + band] != 0 {
                let c: UnsafeMutablePointer<Double> = bank + 5 * band
                let s: UnsafeMutablePointer<Double> = state + 2 * band
                let output: Double = c[0] * signal + s[0]
                let first: Double = c[1] * signal - c[3] * output + s[1]
                let second: Double = c[2] * signal - c[4] * output
                // A decayed state goes to zero at -600 dB, long before it could become denormal (slow arithmetic).
                // Both values together: clearing one alone can keep the other one circulating for ever.
                let decayed: Bool = first.magnitude + second.magnitude < 1e-30
                s[0] = decayed ? 0 : first
                s[1] = decayed ? 0 : second
                signal = output
            }
            band += 1
        }
        return signal * bank[preampOffset]
    }
}
