// Writes every S0.5 fixture to a directory (spike S0.5). MP3, FLAC and WAV come from the pure
// `FixtureCatalog`; M4A is encoded here with `AVAudioFile` (AAC and ALAC) and the tags are injected
// afterwards with `MP4MetadataInjector`. All values are invented (public repository).

import AVFoundation
import Foundation
import SonanceCore
import SonanceFixtures

public enum TagFixtureError: Error, Sendable, Equatable {
    case unknownFixture(String)
    case encoderBuffer
    case injectionFailed(String)
}

public enum TagFixtureFactory {
    /// Writes all fixtures of `FixtureCatalog.all` to `directory` (created if needed), file names =
    /// spec id + extension, and returns each spec with the file it was written to.
    public static func writeAll(to directory: URL) throws -> [(FixtureSpec, URL)] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [(FixtureSpec, URL)] = []
        for spec in FixtureCatalog.all {
            let url: URL = directory.appendingPathComponent(spec.id + "." + spec.fileExtension)
            try? FileManager.default.removeItem(at: url)
            if spec.needsAppleEncoder {
                try writeM4A(spec, to: url)
            } else {
                guard let bytes = FixtureCatalog.bytes(for: spec) else {
                    throw TagFixtureError.unknownFixture(spec.id)
                }
                try Data(bytes).write(to: url, options: .atomic)
            }
            written.append((spec, url))
        }
        return written
    }

    // MARK: M4A

    private static func writeM4A(_ spec: FixtureSpec, to url: URL) throws {
        let source: [[Int16]] = FixtureSignal.channels(channelCount: 2)
        let channels: [[Float]] = source.map { channel in channel.map { Float($0) / 32768.0 } }
        let settings: [String: Any]
        switch spec.kind {
        case .m4aALAC:
            settings = [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: Double(FixtureSignal.sampleRate),
                AVNumberOfChannelsKey: channels.count,
                AVEncoderBitDepthHintKey: 16,
            ]
        default:
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Double(FixtureSignal.sampleRate),
                AVNumberOfChannelsKey: channels.count,
                AVEncoderBitRateKey: 160_000,
            ]
        }
        try encode(channels, settings: settings, to: url)

        // Tagged specs: read the encoder's file back and inject the iTunes metadata into moov.
        if !spec.expected.isEmpty {
            let original: [UInt8] = [UInt8](try Data(contentsOf: url))
            guard let tagged = MP4MetadataInjector.inject(
                into: original, tags: spec.expected, iTunNORM: spec.iTunNORM)
            else { throw TagFixtureError.injectionFailed(spec.id) }
            try Data(tagged).write(to: url, options: .atomic)
        }
    }

    /// Encodes non-interleaved Float32 PCM with AVAudioFile; the file is closed before returning so the
    /// container is finalized.
    private static func encode(_ channels: [[Float]], settings: [String: Any], to url: URL) throws {
        guard let first = channels.first else { throw TagFixtureError.encoderBuffer }
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames: Int = first.count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
            let data = buffer.floatChannelData,
            Int(buffer.format.channelCount) == channels.count
        else { throw TagFixtureError.encoderBuffer }
        buffer.frameLength = AVAudioFrameCount(frames)
        for (channelIndex, samples) in channels.enumerated() {
            for index in 0 ..< frames { data[channelIndex][index] = samples[index] }
        }
        try file.write(from: buffer)
        file.close()
    }
}
