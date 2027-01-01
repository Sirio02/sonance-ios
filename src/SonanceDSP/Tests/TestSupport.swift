import Foundation
import SonanceCore
import SonanceDSP

let testSampleRate: Double = 48_000

/// Owns decoded PCM for a test and vends windows over it.
final class TestPCM {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>?
    let count: Int

    init(left leftSamples: [Float], right rightSamples: [Float]? = nil) {
        count = leftSamples.count
        left = UnsafeMutablePointer<Float>.allocate(capacity: max(count, 1))
        for i in 0..<count { left[i] = leftSamples[i] }
        if let rightSamples {
            precondition(rightSamples.count == leftSamples.count)
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: max(count, 1))
            for i in 0..<count { pointer[i] = rightSamples[i] }
            right = pointer
        } else {
            right = nil
        }
    }

    deinit {
        left.deallocate()
        right?.deallocate()
    }

    /// A window whose element 0 is track frame `startFrame`.
    func window(startFrame: Int = 0, trackFrameCount: Int? = nil) -> PCMWindow {
        PCMWindow(
            channel0: UnsafePointer(left),
            channel1: right.map { UnsafePointer($0) },
            startFrame: startFrame,
            frameCount: count,
            trackFrameCount: trackFrameCount ?? (startFrame + count)
        )
    }
}

/// Deterministic noise in [-1, 1) (linear congruential generator, no platform randomness).
func noise(count: Int, seed: UInt64) -> [Float] {
    var state = seed
    var out: [Float] = []
    out.reserveCapacity(count)
    for _ in 0..<count {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let bits = UInt32(truncatingIfNeeded: state >> 40)  // 24 random bits
        out.append(Float(bits) / 8_388_608.0 - 1.0)
    }
    return out
}

func sine(count: Int, cyclesPerFrame: Double, amplitude: Double = 1) -> [Float] {
    var out: [Float] = []
    out.reserveCapacity(count)
    for i in 0..<count {
        out.append(Float(amplitude * sin(2 * Double.pi * cyclesPerFrame * Double(i))))
    }
    return out
}

/// Renders `frames` frames in chunks of `chunk` and returns both channels.
func render(
    _ kernel: inout ScratchKernel, window: PCMWindow, frames: Int, chunk: Int? = nil
) -> (left: [Float], right: [Float]) {
    var left = [Float](repeating: .nan, count: frames)
    var right = [Float](repeating: .nan, count: frames)
    let size = max(chunk ?? frames, 1)
    left.withUnsafeMutableBufferPointer { leftBuffer in
        right.withUnsafeMutableBufferPointer { rightBuffer in
            var done = 0
            while done < frames {
                let n = min(size, frames - done)
                let l = UnsafeMutableBufferPointer(rebasing: leftBuffer[done..<(done + n)])
                let r = UnsafeMutableBufferPointer(rebasing: rightBuffer[done..<(done + n)])
                kernel.render(window: window, left: l, right: r, frameCount: n)
                done += n
            }
        }
    }
    return (left, right)
}

/// Touch samples of a hand trajectory as timed commands, the way the UI would send them.
/// Keys are output frame indices; `hand` is the angle in turns since the grab.
func handCommands(
    startFrame: Int,
    touchSeconds: Double,
    touchRate: Double = 60,
    delay: Double = 0.010,
    release: (seconds: Double, turnsPerSecond: Double)? = nil,
    hand: (Double) -> Double
) -> [Int: [ScratchCommand]] {
    var commands: [Int: [ScratchCommand]] = [:]
    let base = 1_000.0
    commands[startFrame, default: []].append(.handBegin(timestamp: base))
    var previous = hand(0)
    var k = 1
    while Double(k) / touchRate <= touchSeconds + 1e-9 {
        let t = Double(k) / touchRate
        let current = hand(t)
        let frame = startFrame + Int((t + delay) * testSampleRate)
        commands[frame, default: []].append(.handMove(deltaTurns: current - previous, timestamp: base + t))
        previous = current
        k += 1
    }
    if let release {
        let frame = startFrame + Int(release.seconds * testSampleRate)
        commands[frame, default: []].append(
            .handEnd(velocityTurnsPerSecond: release.turnsPerSecond, timestamp: base + release.seconds))
    }
    return commands
}

/// What the "no click" check measured over a run.
struct ContinuityReport {
    var worstRatio: Double = 0       // largest |dy| / bound; must stay <= 1
    var largestOutputStep: Double = 0
    var largestPositionStep: Double = 0  // while audible
    var largestRateStep: Double = 0      // while audible on both sides
    var silentFrames = 0
    var reversals = 0
    var peakHalfWidth: Double = 0
}

/// Runs the kernel one frame at a time and checks, for every pair of consecutive output samples:
///
///     |y[n] - y[n-1]|  <=  L * (|x[n] - x[n-1]| + |h[n] - h[n-1]|)  +  P * |g[n] - g[n-1]|  +  eps
///
/// where x is the read position, h the anti-alias half-width, g the gain, `L = slope` is the
/// Lipschitz constant of the interpolated source (2 * largest adjacent-sample difference) and
/// `P = peak` bounds the interpolated source magnitude. A click is, by definition, an output step
/// that this bound does not explain. When either gain is zero only the gain term is allowed
/// (the position may jump while the output is silent, and only then).
func checkContinuity(
    kernel: inout ScratchKernel,
    window: PCMWindow,
    frames: Int,
    commands: [Int: [ScratchCommand]],
    slope: Double,
    peak: Double
) -> ContinuityReport {
    var report = ContinuityReport()
    var sample: Float = 0
    var previousY = 0.0
    var previousX = 0.0
    var previousH = 0.0
    var previousG = 0.0
    var previousR = 0.0
    for n in 0..<frames {
        if let batch = commands[n] {
            for command in batch { kernel.apply(command) }
        }
        let x = kernel.platter.playhead
        let r = kernel.platter.rate
        let h = VariableRateReader.kernelHalfWidth(step: kernel.platter.sourceStep)
        withUnsafeMutablePointer(to: &sample) { pointer in
            let buffer = UnsafeMutableBufferPointer(start: pointer, count: 1)
            kernel.render(window: window, left: buffer, right: nil, frameCount: 1)
        }
        let y = Double(sample)
        let g = Double(kernel.lastGain)
        report.peakHalfWidth = max(report.peakHalfWidth, h)
        if g == 0 { report.silentFrames += 1 }
        if n > 0 {
            let dy = abs(y - previousY)
            var bound = peak * abs(g - previousG) + 1e-5
            if g > 0 && previousG > 0 {
                bound += slope * (abs(x - previousX) + abs(h - previousH))
                report.largestPositionStep = max(report.largestPositionStep, abs(x - previousX))
                report.largestRateStep = max(report.largestRateStep, abs(r - previousR))
                if r * previousR < 0 { report.reversals += 1 }
            }
            report.worstRatio = max(report.worstRatio, dy / bound)
            report.largestOutputStep = max(report.largestOutputStep, dy)
        }
        previousY = y
        previousX = x
        previousH = h
        previousG = g
        previousR = r
    }
    return report
}
