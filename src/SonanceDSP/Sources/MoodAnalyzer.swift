// Mood measurement (slice 7.5): level, brightness and tempo of a piece of music. It runs in the background on samples
// already in memory and is never called on the audio thread (it allocates). No Foundation: only the C math library.
//
// How the tempo is found: the spectrum of 46 ms every 12 ms, in 24 bands; the onsets are where the bands grow; the
// autocorrelation of the onsets says after how long they repeat. Every candidate beat is scored on itself and its next
// three multiples, so that one pair of equal distances is not a tempo.
//
// Half or double: a song at 70 BPM with eighth notes also repeats at 140, and no measure tells the two apart for
// certain. Two choices. The bands go through log(1 + 10 x power), with 1 = the mean power of the piece: a kick and a
// snare count much more than a hi-hat, so the distance between the strong hits wins over the one between all of them.
// Then a preference centred on 100 BPM. Drum and bass at 174 reads 87 this way; slow songs do not read double, which
// matters more for groups made to tell calm from lively. The constants were chosen on synthetic rhythms.

import SonanceCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

public enum MoodAnalyzer {
    /// Quieter than this is silence (mean square of a block; -60 dB).
    private static var silence: Double { 1e-6 }
    private static var lowestHz: Double { 60 }
    /// Above it there is little music, and lossy files are cut at different points: brightness would tell the codec.
    private static var highestHz: Double { 11_000 }
    private static var bandCount: Int { 24 }

    private static var slowestBPM: Double { 55 }
    private static var fastestBPM: Double { 200 }
    private static var preferredBPM: Double { 100 }
    /// Below this strength there is no beat. Synthetic music without one reached 0.11, a rhythm behind loud pads 0.36.
    private static var leastBeatStrength: Double { 0.15 }
    /// Below this the onsets are only ripples of held notes, which can be very regular (two notes that beat at 2 Hz).
    private static var leastOnset: Double { 0.4 }

    /// - Parameters:
    ///   - samples: one channel, 1 = full scale. What is not a number, or absurdly large, counts as 0.
    ///   - sampleRate: Hz, from 4 kHz to 1 MHz.
    /// - Returns: nil for silence, for less than 400 ms, or when the calling task was cancelled (check it before
    ///   keeping the answer). No tempo in less than about 9 s: four of the slowest beats, twice.
    public static func analyze(_ samples: [Float], sampleRate: Double) -> MoodFeatures? {
        guard sampleRate >= 4_000, sampleRate <= 1_000_000 else { return nil }  // false for NaN
        let factor: Int = max(1, Int((sampleRate / 48_000).rounded()))
        let rate: Double = sampleRate / Double(factor)
        let mono: [Float] = clean(samples, factor: factor)
        guard let level: (mean: Double, range: Double) = measureLevel(mono, rate: rate),
            let spectrum: Spectrum = measureSpectrum(mono, rate: rate)
        else { return nil }
        let beat: (bpm: Double?, strength: Double) = findTempo(spectrum)
        return MoodFeatures(
            energyDB: level.mean, energyRangeDB: level.range, brightnessHz: spectrum.centroid, tempo: beat.bpm,
            beatStrength: beat.strength)
    }

    /// Only good numbers, at 32-72 kHz at most: above, the mean of `factor` samples (what folds back is inaudible).
    private static func clean(_ samples: [Float], factor: Int) -> [Float] {
        var result = [Float](repeating: 0, count: samples.count / factor)
        for i in 0..<result.count {
            var sum: Float = 0
            for k in 0..<factor {
                let sample: Float = samples[i * factor + k]
                if abs(sample) <= 16 { sum += sample }  // false for NaN
            }
            result[i] = sum / Float(factor)
        }
        return result
    }

    // MARK: Level

    /// Blocks of 400 ms, the silent ones left out.
    private static func measureLevel(_ mono: [Float], rate: Double) -> (mean: Double, range: Double)? {
        let length: Int = Int(0.4 * rate)
        var powers: [Double] = []
        var start = 0
        while start + length <= mono.count {
            var sum: Double = 0
            for i in start..<(start + length) {
                let sample: Double = Double(mono[i])
                sum += sample * sample
            }
            let power: Double = sum / Double(length)
            if power > silence { powers.append(power) }
            start += length
        }
        if powers.isEmpty { return nil }
        let mean: Double = powers.reduce(0, +) / Double(powers.count)
        powers.sort()
        let last: Double = Double(powers.count - 1)
        let quiet: Double = powers[Int((0.1 * last).rounded())]
        let loud: Double = powers[Int((0.9 * last).rounded())]
        return (10 * log10(mean), 10 * log10(loud / quiet))
    }

    // MARK: Spectrum

    private struct Spectrum {
        /// Power of every band of every frame, one frame after the other.
        let bands: [Float]
        let frameCount: Int
        /// Frames per second.
        let frameRate: Double
        /// Hz: of the mean spectrum, so the loud moments count more, like for the ear.
        let centroid: Double
    }

    private static func measureSpectrum(_ mono: [Float], rate: Double) -> Spectrum? {
        var size = 256
        while Double(size) < 0.032 * rate { size *= 2 }
        guard mono.count >= size else { return nil }
        let hop: Int = size / 4
        let frameCount: Int = (mono.count - size) / hop + 1
        let binWidth: Double = rate / Double(size)
        let top: Double = min(highestHz, 0.45 * rate)
        let firstBin: Int = Int((lowestHz / binWidth).rounded(.up))
        let lastBin: Int = min(size / 2 - 1, Int(top / binWidth))

        // Bands of equal width for the ear (mel scale).
        let bandOfBin: [Int] = (0...lastBin).map { (bin: Int) -> Int in
            let position: Double = (mel(Double(bin) * binWidth) - mel(lowestHz)) / (mel(top) - mel(lowestHz))
            return min(bandCount - 1, max(0, Int(position * Double(bandCount))))
        }
        // Scaled so that a sine at full scale has magnitude 1.
        let window: [Float] = (0..<size).map { (i: Int) -> Float in
            Float((0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))) * 4 / Double(size))
        }
        let transform = FourierTransform(size: size)
        let real = UnsafeMutablePointer<Float>.allocate(capacity: size)
        let imaginary = UnsafeMutablePointer<Float>.allocate(capacity: size)
        defer {
            real.deallocate()
            imaginary.deallocate()
        }

        var bands = [Float](repeating: 0, count: frameCount * bandCount)
        var magnitudes: Double = 0
        var weighted: Double = 0
        var frame = 0
        // Two frames in one transform, as its real and imaginary parts: half the work.
        while frame < frameCount {
            if frame % 128 == 0 && Task.isCancelled { return nil }
            let first: Int = frame * hop
            let hasSecond: Bool = frame + 1 < frameCount
            for i in 0..<size {
                let gain: Float = window[i]
                real[i] = mono[first + i] * gain
                imaginary[i] = hasSecond ? mono[first + hop + i] * gain : 0
            }
            transform.run(real, imaginary)
            for bin in firstBin...lastBin {
                let ar: Float = real[bin]
                let ai: Float = imaginary[bin]
                let br: Float = real[size - bin]
                let bi: Float = -imaginary[size - bin]
                let onePower: Float = 0.25 * ((ar + br) * (ar + br) + (ai + bi) * (ai + bi))
                let twoPower: Float = 0.25 * ((ar - br) * (ar - br) + (ai - bi) * (ai - bi))
                let sum: Double = Double(onePower.squareRoot() + twoPower.squareRoot())
                magnitudes += sum
                weighted += sum * Double(bin) * binWidth
                let band: Int = frame * bandCount + bandOfBin[bin]
                bands[band] += onePower
                if hasSecond { bands[band + bandCount] += twoPower }
            }
            frame += 2
        }
        // Nothing the ear could call a sound (a constant offset, a rumble below 60 Hz).
        guard magnitudes > 1e-5 * Double(frameCount) else { return nil }
        return Spectrum(
            bands: bands, frameCount: frameCount, frameRate: rate / Double(hop), centroid: weighted / magnitudes)
    }

    private static func mel(_ hertz: Double) -> Double { log(1 + hertz / 700) }

    // MARK: Tempo

    /// How much the bands grew at each frame, less its own mean over the 1.5 s around.
    private static func findOnsets(_ spectrum: Spectrum) -> [Double] {
        let count: Int = spectrum.frameCount
        var total: Double = 0
        for power in spectrum.bands { total += Double(power) }
        // Relative to the piece's own power: the same song mastered quieter has the same onsets.
        let gain: Double = 10 * Double(count) / max(total, 1e-20)
        let levels: [Double] = spectrum.bands.map { (power: Float) -> Double in log(1 + gain * Double(power)) }
        // Two frames back: a hit takes that long to enter a window.
        let back: Int = 2
        var growth = [Double](repeating: 0, count: count)
        for frame in 0..<count where frame >= back {
            var sum: Double = 0
            for band in 0..<bandCount {
                let change: Double = levels[frame * bandCount + band] - levels[(frame - back) * bandCount + band]
                if change > 0 { sum += change }
            }
            growth[frame] = sum
        }
        var running = [Double](repeating: 0, count: count + 1)
        for frame in 0..<count { running[frame + 1] = running[frame] + growth[frame] }
        let half: Int = Int((0.75 * spectrum.frameRate).rounded())
        return growth.indices.map { (frame: Int) -> Double in
            let from: Int = max(0, frame - half)
            let to: Int = min(count, frame + half + 1)
            return growth[frame] - (running[to] - running[from]) / Double(to - from)
        }
    }

    private static func findTempo(_ spectrum: Spectrum) -> (bpm: Double?, strength: Double) {
        let framesPerMinute: Double = 60 * spectrum.frameRate
        // Room for the search around the slowest beat below.
        let longestLag: Int = Int((4 * framesPerMinute / slowestBPM).rounded(.up)) + 5
        let count: Int = spectrum.frameCount
        guard count >= 2 * longestLag else { return (nil, 0) }
        let onsets: [Double] = findOnsets(spectrum)
        var energy: Double = 0
        for value in onsets { energy += value * value }
        energy /= Double(count)
        guard energy.squareRoot() >= leastOnset else { return (nil, 0) }

        var repetition = [Double](repeating: 0, count: longestLag + 1)
        onsets.withUnsafeBufferPointer { (values: UnsafeBufferPointer<Double>) in
            for lag in 0...longestLag {
                var sum: Double = 0
                for i in 0..<(count - lag) { sum += values[i] * values[i + lag] }
                repetition[lag] = sum / Double(count - lag) / energy
            }
        }

        /// How well the onsets repeat after one, two, three and four times `period` (in frames, not only whole ones).
        func strength(_ period: Double) -> Double {
            var sum: Double = 0
            for multiple in 1...4 {
                let lag: Double = Double(multiple) * period
                let whole = Int(lag)
                let part: Double = lag - Double(whole)
                sum += repetition[whole] * (1 - part) + repetition[whole + 1] * part
            }
            return sum / 4
        }

        var best: Double = framesPerMinute / fastestBPM
        var bestScore: Double = -Double.infinity
        var period: Double = best
        while period <= framesPerMinute / slowestBPM {
            let octaves: Double = log2(framesPerMinute / period / preferredBPM) / 0.7
            let score: Double = strength(period) * exp(-0.5 * octaves * octaves)
            if score > bestScore {
                bestScore = score
                best = period
            }
            period += 0.1
        }
        // Half the period just as good: the hits between the beats are no weaker than the beats, so they are beats.
        if 2 * framesPerMinute / best <= fastestBPM {
            var halved: Double = -Double.infinity
            for step in -5...5 { halved = max(halved, strength(best / 2 + 0.1 * Double(step))) }
            if halved > 0.9 * strength(best) { best /= 2 }
        }
        // The multiples tell the period more finely than one beat does.
        let centre: Double = best
        for step in -12...12 {
            let candidate: Double = centre + 0.05 * Double(step)
            if strength(candidate) > strength(best) { best = candidate }
        }
        let found: Double = min(1, max(0, strength(best)))
        return (found >= leastBeatStrength ? framesPerMinute / best : nil, found)
    }
}

/// Complex Fourier transform of a power of two, in place (radix 2, decimation in time).
private struct FourierTransform {
    private let size: Int
    private let cosines: [Float]
    private let sines: [Float]
    /// Where each element goes before the first step: its index with the bits in reverse.
    private let reversed: [Int]

    init(size: Int) {
        self.size = size
        let angles: [Double] = (0..<(size / 2)).map { (k: Int) -> Double in -2 * Double.pi * Double(k) / Double(size) }
        cosines = angles.map { (angle: Double) -> Float in Float(cos(angle)) }
        sines = angles.map { (angle: Double) -> Float in Float(sin(angle)) }
        var places = [Int](repeating: 0, count: size)
        for i in 1..<size { places[i] = places[i / 2] / 2 + (i % 2 == 1 ? size / 2 : 0) }
        reversed = places
    }

    func run(_ real: UnsafeMutablePointer<Float>, _ imaginary: UnsafeMutablePointer<Float>) {
        for i in 0..<size {
            let j: Int = reversed[i]
            if j > i {
                let r: Float = real[i]
                real[i] = real[j]
                real[j] = r
                let m: Float = imaginary[i]
                imaginary[i] = imaginary[j]
                imaginary[j] = m
            }
        }
        cosines.withUnsafeBufferPointer { (c: UnsafeBufferPointer<Float>) in
            sines.withUnsafeBufferPointer { (s: UnsafeBufferPointer<Float>) in
                var half = 1
                while half < size {
                    let stride: Int = size / (2 * half)
                    var start = 0
                    while start < size {
                        for k in 0..<half {
                            let wr: Float = c[k * stride]
                            let wi: Float = s[k * stride]
                            let top: Int = start + k
                            let bottom: Int = top + half
                            let r: Float = real[bottom] * wr - imaginary[bottom] * wi
                            let m: Float = real[bottom] * wi + imaginary[bottom] * wr
                            real[bottom] = real[top] - r
                            imaginary[bottom] = imaginary[top] - m
                            real[top] += r
                            imaginary[top] += m
                        }
                        start += 2 * half
                    }
                    half *= 2
                }
            }
        }
    }
}
