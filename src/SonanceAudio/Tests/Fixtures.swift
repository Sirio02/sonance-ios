import AVFoundation
import Foundation
import SonanceDSP
import XCTest

// Synthetic fixtures, generated at test time in a temporary directory and deleted afterwards.
// Never real music, never committed.

/// A temporary directory removed when the object goes away.
final class FixtureDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonance-audio-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appendingPathComponent(name)
    }
}

enum FixtureError: Error {
    case buffer
}

enum Fixtures {
    /// Writes non-interleaved PCM (one array per channel) to a lossless file: Float32 (`bitDepth`
    /// 32) or integer PCM. The container comes from the extension (.caf, .wav).
    static func writePCM(_ channels: [[Float]], sampleRate: Double, to url: URL, bitDepth: Int = 32) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVLinearPCMBitDepthKey: bitDepth,
            AVLinearPCMIsFloatKey: bitDepth == 32,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try write(channels, settings: settings, to: url)
    }

    /// Writes AAC (encoded by AVAudioFile, so the file carries its priming / remainder information).
    static func writeAAC(_ channels: [[Float]], sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVEncoderBitRateKey: 160_000,
        ]
        try write(channels, settings: settings, to: url)
    }

    /// Writes Apple Lossless, 16 bits (the container is .m4a).
    static func writeALAC(_ channels: [[Float]], sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVEncoderBitDepthHintKey: 16,
        ]
        try write(channels, settings: settings, to: url)
    }

    private static func write(_ channels: [[Float]], settings: [String: Any], to url: URL) throws {
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = channels[0].count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { throw FixtureError.buffer }
        buffer.frameLength = AVAudioFrameCount(frames)
        for (c, samples) in channels.enumerated() {
            for i in 0..<frames { data[c][i] = samples[i] }
        }
        try file.write(from: buffer)
        file.close()
    }

    /// AVAudioFile's own decode of a whole file, one array per channel.
    static func decode(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = max(Int(file.length), 1)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { throw FixtureError.buffer }
        try file.read(into: buffer)
        let count = Int(buffer.frameLength)
        return (0..<Int(buffer.format.channelCount)).map { c in
            Array(UnsafeBufferPointer(start: data[c], count: count))
        }
    }

    /// Deterministic noise in [-amplitude, amplitude) (no platform randomness).
    static func noise(count: Int, seed: UInt64, amplitude: Float = 0.5) -> [Float] {
        var state = seed
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let bits = UInt32(truncatingIfNeeded: state >> 40)
            out[i] = amplitude * (Float(bits) / 8_388_608.0 - 1.0)
        }
        return out
    }

    /// `amplitude * sin(2 pi f (start + k / rate))`, k = 0 ..< count.
    static func tone(frequency: Double, rate: Double, count: Int, start: Double = 0, amplitude: Double = 0.5) -> [Float] {
        (0..<count).map { k in Float(amplitude * sin(2 * Double.pi * frequency * (start + Double(k) / rate))) }
    }

    /// What a track of `samples` cut to `range` must sound like, written out again: 20 ms of smoothstep at an edge that
    /// is not the file's own.
    static func cut(_ samples: [Float], to range: Range<Int>, rate: Double) -> [Float] {
        var out: [Float] = Array(samples[range])
        let fade = Int((0.02 * rate).rounded())
        for k: Int in 0..<min(fade, out.count) {
            let x: Double = Double(k) / Double(fade)
            let gain = Float(x * x * (3 - 2 * x))
            if range.lowerBound > 0 { out[k] *= gain }
            if range.upperBound < samples.count { out[out.count - 1 - k] *= gain }
        }
        return out
    }

    /// A few partials with a slow envelope: something an AAC encoder treats like music.
    static func chord(rate: Double, count: Int, seed: Double) -> [Float] {
        (0..<count).map { k in
            let t = Double(k) / rate
            let envelope = 0.5 + 0.3 * sin(2 * Double.pi * 0.7 * t + seed)
            let value = sin(2 * Double.pi * 220 * t) + 0.5 * sin(2 * Double.pi * 330 * t + seed)
                + 0.25 * sin(2 * Double.pi * 554 * t) + 0.1 * sin(2 * Double.pi * 3_100 * t)
            return Float(0.3 * envelope * value)
        }
    }
}

/// Owns PCM copied out of arrays and vends a `PCMWindow` over all of it (reference kernel runs).
final class OwnedPCM {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>?
    let count: Int

    init(_ channels: [[Float]]) {
        count = channels[0].count
        left = UnsafeMutablePointer<Float>.allocate(capacity: max(count, 1))
        left.initialize(from: channels[0], count: count)
        if channels.count > 1 {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: max(count, 1))
            pointer.initialize(from: channels[1], count: count)
            right = pointer
        } else {
            right = nil
        }
    }

    deinit {
        left.deallocate()
        right?.deallocate()
    }

    var window: PCMWindow {
        PCMWindow(
            channel0: UnsafePointer(left), channel1: right.map { UnsafePointer($0) }, startFrame: 0,
            frameCount: count, trackFrameCount: count)
    }
}

/// Fails at the first sample whose bit pattern differs, with enough context to debug a CI run.
func assertBitExact(
    _ output: ArraySlice<Float>, _ expected: ArraySlice<Float>, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(output.count, expected.count, "\(message): length", file: file, line: line)
    var mismatches = 0
    var first = -1
    var largest: Float = 0
    for (i, (a, b)) in zip(output, expected).enumerated() where a.bitPattern != b.bitPattern {
        if first < 0 { first = i }
        mismatches += 1
        largest = max(largest, abs(a - b))
    }
    if mismatches > 0 {
        let a = output[output.startIndex + first]
        let b = expected[expected.startIndex + first]
        XCTFail(
            "\(message): \(mismatches) samples differ, first at \(first) (\(a) vs \(b)), largest difference \(largest)",
            file: file, line: line)
    }
}

/// Fails at the first sample that differs. Unlike `assertBitExact`, -0 is 0: a faded edge holds both.
func assertEqualSamples(
    _ output: ArraySlice<Float>, _ expected: ArraySlice<Float>, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(output.count, expected.count, "\(message): length", file: file, line: line)
    for (i, (a, b)) in zip(output, expected).enumerated() where !(a == b) {
        XCTFail("\(message): \(a) at \(i), expected \(b)", file: file, line: line)
        return
    }
}
