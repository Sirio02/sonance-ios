// Mood measurement (slice 7.5): reads the middle of an audio file, like the player and `LoudnessProbe` do, and gives it
// to `MoodAnalyzer`. Never on the audio thread.

import AVFoundation
import Foundation
import SonanceCore
import SonanceDSP

public enum MoodProbe {
    /// To be raised when the numbers change (the analysis or the part that is read): stored measures are dropped.
    public static let version: Int = 1

    /// 75 s from the middle. The middle leaves out intros, fades and applause; a verse and a chorus fit in it, and at
    /// 70 BPM there are still 87 beats to find the tempo on. The whole file would take about three times longer.
    public static let excerptSeconds: Double = 75

    public enum Failure: Error {
        /// The file's format has no PCM buffer.
        case buffer
    }

    /// About 1.5 s of audio between two cancellation checks.
    private static let chunkFrames: AVAudioFrameCount = 65_536

    /// Off the caller's actor, at the calling task's priority. nil: silence, or too short. Throws `CancellationError`,
    /// or the error of the file, which may carry its path: log its code only.
    @concurrent public static func measure(url: URL) async throws -> MoodFeatures? {
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format: AVAudioFormat = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            throw Failure.buffer
        }
        let length: AVAudioFramePosition = file.length
        let wanted: AVAudioFramePosition = min(length, AVAudioFramePosition(excerptSeconds * format.sampleRate))
        guard wanted > 0 else { return nil }
        file.framePosition = (length - wanted) / 2

        let isStereo: Bool = format.channelCount > 1
        var mono: [Float] = []
        mono.reserveCapacity(Int(wanted))
        while mono.count < Int(wanted) {
            try Task.checkCancellation()
            let frames: AVAudioFrameCount = min(chunkFrames, AVAudioFrameCount(Int(wanted) - mono.count))
            try file.read(into: buffer, frameCount: frames)
            let got = Int(buffer.frameLength)
            // A file shorter than its header says ends here.
            guard got > 0, let data = buffer.floatChannelData else { break }
            let left: UnsafeMutablePointer<Float> = data[0]
            let right: UnsafeMutablePointer<Float> = data[isStereo ? 1 : 0]
            for i in 0..<got { mono.append(0.5 * (left[i] + right[i])) }
            await Task.yield()  // a whole library is measured in the background: let others in
        }
        let features: MoodFeatures? = MoodAnalyzer.analyze(mono, sampleRate: format.sampleRate)
        try Task.checkCancellation()  // a cancelled analysis answers nil too
        return features
    }
}
