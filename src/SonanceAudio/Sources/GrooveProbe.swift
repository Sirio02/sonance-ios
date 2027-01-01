// Reads the volume of an audio file over its length, for the groove of its record (I-01, ADR 0058). Decodes like the
// player does (`PCMFeeder`: same format, first two channels), never on the audio thread.

import AVFoundation
import Foundation

/// The RMS of each stretch of a file, evenly spaced, 1 = full scale.
public struct GrooveReading: Sendable, Equatable {
    public let rms: [Float]
    public let seconds: Double
}

public enum GrooveProbe {
    public enum Failure: Error {
        /// The file's format has no PCM buffer.
        case buffer
    }

    private static let chunkFrames: AVAudioFrameCount = 65_536
    /// A stretch is 100 ms, longer only for a file of more than an hour.
    private static let stretchSeconds: Double = 0.1
    private static let maximumStretches: Double = 36_000

    /// Reads the whole file, a piece at a time, off the caller's actor and at the calling task's priority. Throws
    /// `CancellationError` within one piece of a cancellation, or the error of the file (it may carry the path: log its code).
    @concurrent public static func measure(url: URL) async throws -> GrooveReading {
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format: AVAudioFormat = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            throw Failure.buffer
        }
        let length: AVAudioFramePosition = file.length
        let seconds: Double = Double(length) / format.sampleRate
        let stretch: Int = max(1, Int((max(stretchSeconds, seconds / maximumStretches) * format.sampleRate).rounded()))
        let right: Int = format.channelCount > 1 ? 1 : 0
        var rms: [Float] = []
        rms.reserveCapacity(Int(length) / stretch + 1)
        var energy: Double = 0
        var filled: Int = 0
        while file.framePosition < length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: chunkFrames)
            let got = Int(buffer.frameLength)
            guard got > 0, let data = buffer.floatChannelData else { break }
            var done: Int = 0
            while done < got {
                let count: Int = min(got - done, stretch - filled)
                var sum: Float = 0
                for index: Int in done..<(done + count) {
                    let l: Float = data[0][index]
                    let r: Float = data[right][index]
                    sum += l * l + r * r
                }
                if sum.isFinite { energy += Double(sum) }
                done += count
                filled += count
                if filled == stretch {
                    rms.append(Float((energy / Double(2 * stretch)).squareRoot()))
                    energy = 0
                    filled = 0
                }
            }
            await Task.yield()
        }
        if filled > 0 { rms.append(Float((energy / Double(2 * filled)).squareRoot())) }
        return GrooveReading(rms: rms, seconds: seconds)
    }
}
