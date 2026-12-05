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

/// One written fixture.
public struct WrittenFixture: Sendable {
    public let spec: FixtureSpec
    public let url: URL
    /// Tagged M4A: digest of the samples AVAudioFile decodes from the encoder's file before the tags were
    /// injected (see `TagProbe.decodeDigest`); nil otherwise or when that decode failed.
    public let digestBeforeInjection: UInt64?
    /// The file was rewritten by `MP4MetadataInjector`.
    public let injected: Bool
}

public enum TagFixtureFactory {
    /// Writes all fixtures of `FixtureCatalog.all` to `directory` (created if needed), file names =
    /// spec id + extension, and returns each spec with the file it was written to.
    public static func writeAll(to directory: URL) throws -> [(FixtureSpec, URL)] {
        try writeAllDetailed(to: directory).map { ($0.spec, $0.url) }
    }

    /// Like `writeAll`, plus what the decode check needs to prove the M4A injection left the audio intact.
    public static func writeAllDetailed(to directory: URL) throws -> [WrittenFixture] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [WrittenFixture] = []
        for spec in FixtureCatalog.all {
            let url: URL = directory.appendingPathComponent(spec.id + "." + spec.fileExtension)
            try? FileManager.default.removeItem(at: url)
            var digest: UInt64?
            var injected = false
            if spec.needsAppleEncoder {
                let outcome: (digest: UInt64?, injected: Bool) = try writeM4A(spec, to: url)
                digest = outcome.digest
                injected = outcome.injected
            } else {
                guard let bytes = FixtureCatalog.bytes(for: spec) else {
                    throw TagFixtureError.unknownFixture(spec.id)
                }
                try Data(bytes).write(to: url, options: .atomic)
            }
            written.append(
                WrittenFixture(spec: spec, url: url, digestBeforeInjection: digest, injected: injected))
        }
        return written
    }

    // MARK: M4A

    @discardableResult
    private static func writeM4A(_ spec: FixtureSpec, to url: URL) throws -> (digest: UInt64?, injected: Bool) {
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
        // The samples AVAudioFile decodes are digested first, so the probe can show they are unchanged.
        if !spec.expected.isEmpty {
            let digest: UInt64? = TagProbe.decodeDigest(url: url)?.digest
            let original: [UInt8] = [UInt8](try Data(contentsOf: url))
            guard let tagged = MP4MetadataInjector.inject(
                into: original, tags: spec.expected, iTunNORM: spec.iTunNORM)
            else { throw TagFixtureError.injectionFailed(spec.id) }
            try Data(tagged).write(to: url, options: .atomic)
            return (digest, true)
        }
        return (nil, false)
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
