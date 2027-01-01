// "Analogico" (ADR 0067): the music as a record player gives it, between the equalizer and the limiter. A softer top, a
// fuller low middle, the deep bass in mono, a light saturation, surface noise and ticks. No delay: every filter is a
// biquad that answers at once. The coefficients are computed on the main thread (`AnalogTable`), once per sample rate.
//
// The noise belongs to the groove, not to the time: it is as loud as the record is fast, it is silent under a hand that
// holds the record, and the ticks sit at fixed places, so a scratch meets the same ones going back.
// No Foundation: only the C math library, and only in `AnalogTable.init`, which never runs on the audio thread.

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

// MARK: - Main thread

/// The switch. Written by the main thread, read once per block by the render thread; the last value wins.
public final class AnalogSwitch: Sendable {
    let on: Atomic<Bool>

    public init(on: Bool = false) { self.on = Atomic<Bool>(on) }

    public func set(_ value: Bool) { on.store(value, ordering: .relaxed) }

    public var isOn: Bool { on.load(ordering: .relaxed) }
}

/// The sound, as numbers: the strength the user chose by ear on 2027-01-01 ("marcato").
enum AnalogSound {
    static let bumpFrequency: Double = 170
    static let bumpDecibels: Double = 3
    static let shelfFrequency: Double = 5_500
    static let shelfDecibels: Double = -6
    static let topFrequency: Double = 10_500
    /// Below it nothing is left of the music: a record holds no such bass.
    static let subsonicFrequency: Double = 28
    /// Below it the two channels are one.
    static let monoFrequency: Double = 150
    static let sideGain: Double = 0.75
    /// Even and odd harmonics: `x + even x^2 - odd x^3`.
    static let even: Double = 0.12
    static let odd: Double = 0.15
    /// Gives back what the chain adds, so that the switch does not change the volume.
    static let musicDecibels: Double = -1.5
    static let hissDecibels: Double = -54
    static let rumbleDecibels: Double = -50
    static let tickDecibels: Double = -30
    static let popDecibels: Double = -23
    static let ticksPerSecond: Double = 12
    static let popsPerSecond: Double = 0.8
    /// The hiss breathes with the turn of the record by this share.
    static let breath: Double = 0.18
    static let secondsPerTurn: Double = 1.8
    /// Length of a cell of the groove, seconds: each holds one tick, one pop or nothing.
    static let cellSeconds: Double = 0.001
}

/// Coefficients and levels at one sample rate.
struct AnalogTable {
    // The filters, in the order of their coefficients (b0 b1 b2 a1 a2, with a0 = 1).
    static var subsonic: Int { 0 }
    static var bump: Int { 1 }
    static var shelf: Int { 2 }
    static var top: Int { 3 }
    static var mono: Int { 4 }
    static var block: Int { 5 }
    static var hissLow: Int { 6 }
    static var hissHigh: Int { 7 }
    static var rumbleLow: Int { 8 }
    static var rumbleHigh: Int { 9 }
    static var tick: Int { 10 }
    static var pop: Int { 11 }
    static var filterCount: Int { 12 }

    /// Five per filter.
    let coefficients: [Double]
    let musicGain: Double
    let hissGain: Double
    let rumbleGain: Double
    let tickGain: Double
    let popGain: Double

    init(sampleRate: Double) {
        let filters: [[Double]] = [
            Self.pass(high: true, AnalogSound.subsonicFrequency, q: 0.707, sampleRate),
            Self.peak(AnalogSound.bumpFrequency, AnalogSound.bumpDecibels, q: 0.6, sampleRate),
            Self.highShelf(AnalogSound.shelfFrequency, AnalogSound.shelfDecibels, sampleRate),
            Self.pass(high: false, AnalogSound.topFrequency, q: 0.707, sampleRate),
            Self.pass(high: true, AnalogSound.monoFrequency, q: 0.707, sampleRate),
            Self.pass(high: true, 12, q: 0.707, sampleRate),
            Self.pass(high: false, 5_200, q: 0.6, sampleRate),
            Self.pass(high: true, 350, q: 0.6, sampleRate),
            Self.pass(high: false, 55, q: 0.707, sampleRate),
            Self.pass(high: true, 22, q: 0.707, sampleRate),
            Self.pass(high: false, 3_800, q: 1.1, sampleRate),
            Self.pass(high: false, 1_100, q: 1.6, sampleRate),
        ]
        coefficients = filters.flatMap { (filter: [Double]) -> [Double] in filter }
        musicGain = Self.linear(AnalogSound.musicDecibels)
        hissGain = Self.linear(AnalogSound.hissDecibels)
            / Self.noiseLevel(filters[Self.hissLow], filters[Self.hissHigh], sampleRate)
        rumbleGain = Self.linear(AnalogSound.rumbleDecibels)
            / Self.noiseLevel(filters[Self.rumbleLow], filters[Self.rumbleHigh], sampleRate)
        tickGain = Self.linear(AnalogSound.tickDecibels) / Self.impulsePeak(filters[Self.tick])
        popGain = Self.linear(AnalogSound.popDecibels) / Self.impulsePeak(filters[Self.pop])
    }

    private static func linear(_ decibels: Double) -> Double { pow(10, decibels / 20) }

    /// RBJ cookbook, low or high pass. Near Nyquist the frequency stays at 45% of the sample rate.
    private static func pass(high: Bool, _ frequency: Double, q: Double, _ sampleRate: Double) -> [Double] {
        let omega: Double = 2 * Double.pi * min(frequency, 0.45 * sampleRate) / sampleRate
        let cosine: Double = cos(omega)
        let alpha: Double = sin(omega) / (2 * q)
        let a0: Double = 1 + alpha
        let edge: Double = (high ? 1 + cosine : 1 - cosine) / a0
        return [edge / 2, high ? -edge : edge, edge / 2, -2 * cosine / a0, (1 - alpha) / a0]
    }

    private static func peak(_ frequency: Double, _ decibels: Double, q: Double, _ sampleRate: Double) -> [Double] {
        let amplitude: Double = pow(10, decibels / 40)
        let omega: Double = 2 * Double.pi * frequency / sampleRate
        let alpha: Double = sin(omega) / (2 * q)
        let a0: Double = 1 + alpha / amplitude
        let middle: Double = -2 * cos(omega) / a0
        return [(1 + alpha * amplitude) / a0, middle, (1 - alpha * amplitude) / a0, middle, (1 - alpha / amplitude) / a0]
    }

    /// Slope 1.
    private static func highShelf(_ frequency: Double, _ decibels: Double, _ sampleRate: Double) -> [Double] {
        let a: Double = pow(10, decibels / 40)
        let omega: Double = 2 * Double.pi * min(frequency, 0.45 * sampleRate) / sampleRate
        let cosine: Double = cos(omega)
        let root: Double = a.squareRoot() * sin(omega) * (2.0).squareRoot()
        let a0: Double = (a + 1) - (a - 1) * cosine + root
        let b0: Double = a * ((a + 1) + (a - 1) * cosine + root)
        let b1: Double = -2 * a * ((a - 1) + (a + 1) * cosine)
        let b2: Double = a * ((a + 1) + (a - 1) * cosine - root)
        let a1: Double = 2 * ((a - 1) - (a + 1) * cosine)
        let a2: Double = (a + 1) - (a - 1) * cosine - root
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    /// RMS of white noise, uniform in [-1, 1), after the two filters.
    private static func noiseLevel(_ first: [Double], _ second: [Double], _ sampleRate: Double) -> Double {
        let points = 4_000
        let low: Double = 2 * Double.pi * 1 / sampleRate
        let ratio: Double = pow(Double.pi / low, 1 / Double(points))
        var power: Double = 0
        var omega: Double = low
        for _ in 0..<points {
            let next: Double = omega * ratio
            let middle: Double = (omega + next) / 2
            power += squaredMagnitude(first, middle) * squaredMagnitude(second, middle) * (next - omega)
            omega = next
        }
        return (power / Double.pi / 3).squareRoot()
    }

    private static func squaredMagnitude(_ c: [Double], _ omega: Double) -> Double {
        func part(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            let real: Double = c0 + c1 * cos(omega) + c2 * cos(2 * omega)
            let imaginary: Double = c1 * sin(omega) + c2 * sin(2 * omega)
            return real * real + imaginary * imaginary
        }
        return part(c[0], c[1], c[2]) / part(1, c[3], c[4])
    }

    private static func impulsePeak(_ c: [Double]) -> Double {
        var s0: Double = 0
        var s1: Double = 0
        var highest: Double = 0
        for n in 0..<2_000 {
            let input: Double = n == 0 ? 1 : 0
            let output: Double = c[0] * input + s0
            s0 = c[1] * input - c[3] * output + s1
            s1 = c[2] * input - c[4] * output
            highest = max(highest, output.magnitude)
        }
        return highest
    }
}

// MARK: - Render thread

/// The stage. It enters and leaves over 50 ms; out of the path the buffers are not touched, so the output is bit-identical
/// to the input, and the filters are at rest.
///
/// Owns raw memory: call `destroy()` once, when no callback can run any more. The switch must outlive it.
public struct AnalogStage {
    private let control: Unmanaged<AnalogSwitch>
    /// `[coefficients | filter states]`.
    private let memory: UnsafeMutablePointer<Double>
    // Instance copies of everything the render path needs: it never touches a static.
    private let stateOffset: Int
    private let stateCount: Int
    private let musicGain: Double
    private let hissGain: Double
    private let rumbleGain: Double
    private let tickGain: Double
    private let popGain: Double
    private let sideGain: Double
    private let even: Double
    private let odd: Double
    private let breath: Double
    private let tickShare: Double
    private let popShare: Double
    private let cellsPerTurn: Double
    private let cellsPerFrame: Double
    private let speedStep: Double
    private let rampFrames: Int
    /// 0 = out of the path, `rampFrames` = the effect alone.
    private var ramp: Int
    /// Speed of the record, smoothed; 1 = as fast as it was cut, negative backwards.
    private var speed: Double
    /// Place in the groove, in cells.
    private var groove: Double
    private var cell: Double
    private var random: UInt64

    /// Starts settled on the switch's value. Main thread.
    public init(control: AnalogSwitch, sampleRate: Double) {
        self.control = Unmanaged.passUnretained(control)
        let table = AnalogTable(sampleRate: sampleRate)
        stateOffset = 5 * AnalogTable.filterCount
        // Music: 4 of the middle, 5 of the side, 2 outputs. Noise: 4 of the hiss, 4 of the rumble, 2 ticks, 2 pops.
        stateCount = 2 * 23
        memory = UnsafeMutablePointer<Double>.allocate(capacity: stateOffset + stateCount)
        memory.initialize(repeating: 0, count: stateOffset + stateCount)
        for index in 0..<stateOffset { memory[index] = table.coefficients[index] }
        musicGain = table.musicGain
        hissGain = table.hissGain
        rumbleGain = table.rumbleGain
        tickGain = table.tickGain
        popGain = table.popGain
        sideGain = AnalogSound.sideGain
        even = AnalogSound.even
        odd = AnalogSound.odd
        breath = AnalogSound.breath
        tickShare = AnalogSound.ticksPerSecond * AnalogSound.cellSeconds
        popShare = AnalogSound.popsPerSecond * AnalogSound.cellSeconds
        cellsPerTurn = AnalogSound.secondsPerTurn / AnalogSound.cellSeconds
        cellsPerFrame = 1 / (AnalogSound.cellSeconds * sampleRate)
        speedStep = min(1 / (0.003 * sampleRate), 1)
        rampFrames = max(Int((0.05 * sampleRate).rounded()), 1)
        ramp = control.isOn ? rampFrames : 0
        speed = 0
        groove = 0
        cell = 0
        random = 0x9E37_79B9_7F4A_7C15
    }

    /// Frees the memory. Once, with no callback running; the value must not be used afterwards.
    public func destroy() {
        memory.deinitialize(count: stateOffset + stateCount)
        memory.deallocate()
    }

    public var isInPath: Bool { ramp > 0 }

    /// The filters hold nothing (tests; not called on the render path).
    var isAtRest: Bool {
        for index in 0..<stateCount where memory[stateOffset + index] != 0 { return false }
        return true
    }

    /// Processes up to `frameCount` frames in place and returns how many it handled: it stops where its ramp out ends, so
    /// that the caller sees the exact frame at which it leaves the path (at least 1 frame when `frameCount > 0`; call again
    /// for the rest). `inPath` is false when those frames were left untouched. `rate`: the record's speed at their end.
    public mutating func process(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frameCount: Int, rate: Double
    ) -> (frames: Int, inPath: Bool) {
        // REAL-TIME: no allocation, no locks; one relaxed load, arithmetic on preallocated memory, loop bounded by the
        // frame count.
        let wanted: Bool = control._withUnsafeGuaranteedRef { $0.on.load(ordering: .relaxed) }
        if !wanted && ramp == 0 { return (frameCount, false) }
        let target: Double = rate.isFinite ? min(max(rate, -6), 6) : 0
        let states: UnsafeMutablePointer<Double> = memory + stateOffset
        let total = Double(rampFrames)
        var frame = 0
        while frame < frameCount {
            if wanted {
                if ramp < rampFrames { ramp += 1 }
            } else {
                ramp -= 1
                if ramp <= 0 {
                    // Out: this frame stays as it is, and the next time begins from rest.
                    ramp = 0
                    clear()
                    return (frame + 1, true)
                }
            }

            let dryLeft: Double = finite(left[frame])
            var dryRight: Double = dryLeft
            if let right { dryRight = finite(right[frame]) }

            // The music: middle and side, the same tone for both, the side without its bass.
            var middle: Double = 0.5 * (dryLeft + dryRight)
            var side: Double = 0.5 * (dryLeft - dryRight) * sideGain
            middle = filter(filter(filter(filter(middle, 0, states), 1, states + 2), 2, states + 4), 3, states + 6)
            side = filter(side, 4, states + 8)
            side = filter(filter(filter(filter(side, 0, states + 10), 1, states + 12), 2, states + 14), 3, states + 16)
            var wetLeft: Double = filter(saturate(middle + side), 5, states + 18) * musicGain
            var wetRight: Double = filter(saturate(middle - side), 5, states + 20) * musicGain

            // The groove.
            speed += (target - speed) * speedStep
            if (target - speed).magnitude < 1e-6 { speed = target }
            groove += speed * cellsPerFrame
            if groove.magnitude > 1e12 { groove = 0 }
            let loudness: Double = min(speed.magnitude, 1.5)
            let now: Double = groove.rounded(.down)
            var tickLeft: Double = 0
            var tickRight: Double = 0
            var popLeft: Double = 0
            var popRight: Double = 0
            if now != cell {
                cell = now
                let bits: UInt64 = mixed(now.bitPattern)
                let chance: Double = unit(bits)
                if chance < tickShare + popShare {
                    let size: Double = unit(bits >> 16)
                    let strength: Double = (0.13 + 1.3 * size * size * size) * loudness
                    let signed: Double = bits >> 63 == 0 ? strength : -strength
                    let place: Double = 0.5 + unit(bits >> 32)  // 0.5...1.5: nearer one side, never in one only
                    if chance < popShare {
                        popLeft = signed * place * popGain
                        popRight = signed * (2 - place) * popGain
                    } else {
                        tickLeft = signed * place * tickGain
                        tickRight = signed * (2 - place) * tickGain
                    }
                }
            }
            random = random &+ 0x9E37_79B9_7F4A_7C15
            let noise: UInt64 = mixed(random)
            let turn: Double = groove / cellsPerTurn
            let phase: Double = turn - turn.rounded(.down)
            let arc: Double = phase * (1 - phase)
            let hiss: Double = hissGain * loudness * (1 + breath * (32 * arc * arc - 1))
            let rumble: Double = rumbleGain * loudness
            wetLeft += filter(filter(white(noise) * hiss, 6, states + 22), 7, states + 24)
            wetRight += filter(filter(white(noise >> 16) * hiss, 6, states + 26), 7, states + 28)
            wetLeft += filter(filter(white(noise >> 32) * rumble, 8, states + 30), 9, states + 32)
            wetRight += filter(filter(white(noise >> 48) * rumble, 8, states + 34), 9, states + 36)
            wetLeft += filter(tickLeft, 10, states + 38) + filter(popLeft, 11, states + 40)
            wetRight += filter(tickRight, 10, states + 42) + filter(popRight, 11, states + 44)

            if ramp == rampFrames {
                left[frame] = Float(wetLeft)
                if let right { right[frame] = Float(wetRight) }
            } else {
                let weight: Double = Double(ramp) / total
                left[frame] = Float(dryLeft + weight * (wetLeft - dryLeft))
                if let right { right[frame] = Float(dryRight + weight * (wetRight - dryRight)) }
            }
            frame += 1
        }
        return (frameCount, true)
    }

    private func clear() {
        // REAL-TIME: a bounded loop.
        var index = 0
        while index < stateCount {
            memory[stateOffset + index] = 0
            index += 1
        }
    }

    /// Beyond full scale it goes on along its tangent: no corner for a master that is louder than the record.
    @inline(__always)
    private func saturate(_ x: Double) -> Double {
        // REAL-TIME: pure arithmetic.
        let inside: Double = min(max(x, -1), 1)
        let bent: Double = inside + even * inside * inside - odd * inside * inside * inside
        return bent + (x - inside) * (1 + 2 * even * inside - 3 * odd * inside * inside)
    }

    /// One sample through filter `index` (transposed direct form II, double precision).
    @inline(__always)
    private func filter(_ input: Double, _ index: Int, _ state: UnsafeMutablePointer<Double>) -> Double {
        // REAL-TIME: pure arithmetic on preallocated memory.
        let c: UnsafeMutablePointer<Double> = memory + 5 * index
        let output: Double = c[0] * input + state[0]
        let first: Double = c[1] * input - c[3] * output + state[1]
        let second: Double = c[2] * input - c[4] * output
        // As in `Equalizer`: a decayed state goes to zero long before it could become denormal.
        let decayed: Bool = first.magnitude + second.magnitude < 1e-30
        state[0] = decayed ? 0 : first
        state[1] = decayed ? 0 : second
        return output
    }

    @inline(__always)
    private func finite(_ sample: Float) -> Double {
        // REAL-TIME: pure arithmetic.
        sample.isFinite ? Double(sample) : 0
    }

    /// 64 well mixed bits (splitmix64).
    @inline(__always)
    private func mixed(_ seed: UInt64) -> UInt64 {
        // REAL-TIME: pure arithmetic.
        var z: UInt64 = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// The lowest 16 bits as a number in [0, 1).
    @inline(__always)
    private func unit(_ bits: UInt64) -> Double {
        // REAL-TIME: pure arithmetic.
        Double(UInt16(truncatingIfNeeded: bits)) / 65_536
    }

    /// The lowest 16 bits as a number in [-1, 1).
    @inline(__always)
    private func white(_ bits: UInt64) -> Double {
        // REAL-TIME: pure arithmetic.
        Double(Int16(truncatingIfNeeded: bits)) / 32_768
    }
}
