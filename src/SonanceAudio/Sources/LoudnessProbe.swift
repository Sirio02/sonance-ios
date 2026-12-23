// Measures the loudness of an audio file for even volume (ADR 0050 #5): decodes it like the player does (`PCMFeeder`:
// same format, first two channels) and gives the samples to `LoudnessMeter`. Never on the audio thread.

import AVFoundation
import Foundation
import SonanceDSP

/// What `LoudnessProbe` found in a file.
public struct LoudnessReading: Sendable, Equatable {
    /// Integrated loudness, LUFS; `nil`: silence, or shorter than 400 ms.
    public let lufs: Double?
    /// Largest sample magnitude, 1 = 0 dBFS. A lossy file may go above 1.
    public let peak: Double

    public init(lufs: Double?, peak: Double) {
        self.lufs = lufs
        self.peak = peak
    }
}

public enum LoudnessProbe {
    public enum Failure: Error {
        /// The file's format has no PCM buffer.
        case buffer
    }

    /// Frames per read: about 1.5 s of audio, a few milliseconds of work between two cancellation checks.
    private static let chunkFrames: AVAudioFrameCount = 65_536

    /// Reads the whole file, a piece at a time, off the caller's actor and at the calling task's priority (the caller
    /// chooses a low one). Throws `CancellationError` within one piece of a cancellation, or the error of the file: a
    /// read error half way gives no reading, because the part not read could hold the peak. An error of the file may
    /// carry its path: log its code only.
    @concurrent public static func measure(url: URL) async throws -> LoudnessReading {
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format: AVAudioFormat = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            throw Failure.buffer
        }
        let isStereo: Bool = format.channelCount > 1
        // A mono file comes out of both speakers, as loud as the same signal in two channels: measured like that.
        var meter = LoudnessMeter(sampleRate: format.sampleRate, channels: 2)
        let length: AVAudioFramePosition = file.length
        while file.framePosition < length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: chunkFrames)
            let got = Int(buffer.frameLength)
            // A file shorter than its header says ends here, for the player too.
            guard got > 0, let data = buffer.floatChannelData else { break }
            meter.add(left: data[0], right: data[isStereo ? 1 : 0], count: got)
            await Task.yield()  // a whole library is measured in the background: let others in
        }
        return LoudnessReading(lufs: meter.integratedLUFS(), peak: Double(meter.peak))
    }
}
