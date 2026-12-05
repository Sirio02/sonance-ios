// The S0.5 probe: writes the synthetic fixtures, reads each with the three readers, grades every field,
// checks that the file decodes, and analyses a real shared file reporting only yes/no per field.

import AVFoundation
import Foundation
import SonanceCore
import SonanceFixtures

/// Everything `TagProbe.run` measured. Rendering lives in `TagReportText`.
public struct TagProbeReport: Sendable {
    public let results: [FixtureResult]
    /// Problems that stopped the probe (fixture writing); error domain and code only.
    public let errors: [String]

    public init(results: [FixtureResult], errors: [String]) {
        self.results = results
        self.errors = errors
    }

    public func result(id: String) -> FixtureResult? {
        results.first(where: { $0.spec.id == id })
    }

    /// The phone report, one string per line (monospaced, at most 60 columns).
    public func lines() -> [String] {
        TagReportText.probeLines(self)
    }

    public var text: String { lines().joined(separator: "\n") }
}

/// What `TagProbe.analyze` learned about a real file: presence per field and reader, agreement between
/// our parser and each system reader, decode check. Deliberately holds no tag value, no key name, no file name.
public struct RealFileReport: Sendable {
    /// Lowercased extension, limited to a-z0-9 and 8 characters ("?" otherwise).
    public let fileExtension: String
    public let container: OwnContainer
    public let opened: [TagReaderKind: Bool]
    public let present: [TagReaderKind: [TagField: Bool]]
    /// Our parser against AVFoundation and AudioToolbox.
    public let agreement: [TagReaderKind: [TagField: Agreement]]
    public let decodeOpens: Bool
    /// Whole seconds (rounded), when the file opened.
    public let durationSeconds: Int?
    /// Our reader stopped early (size cap, or the file ends inside a metadata block).
    public let capped: Bool

    public func isPresent(_ kind: TagReaderKind, _ field: TagField) -> Bool {
        present[kind]?[field] ?? false
    }

    public func agreement(_ kind: TagReaderKind, _ field: TagField) -> Agreement {
        agreement[kind]?[field] ?? .bothMissing
    }

    /// The phone report for this file; `title` is e.g. "File 1".
    public func lines(title: String) -> [String] {
        TagReportText.realFileLines(self, title: title)
    }
}

public enum TagProbe {
    /// Frames of the fixture signal (one second at 44.1 kHz).
    static let signalFrames: Int64 = Int64(FixtureSignal.sampleRate)
    /// MP3: the fixture is 39 silent frames of 1152 samples. The decoder may drop its delay (1105 samples)
    /// and the frame count is estimated without a Xing header: two frames (2304) of slack.
    static let mp3Frames: Int64 = Int64(39 * MP3SilentFrames.samplesPerFrame)
    static let mp3Tolerance: Int64 = Int64(2 * MP3SilentFrames.samplesPerFrame)
    /// M4A: AAC priming is 2112 samples and AVAudioFile normally removes it through the packet table, so
    /// the length is expected to be about 44100. A tolerance of 2112 lets an untrimmed file (priming left
    /// in) still pass; the exact length is always printed in the report.
    static let m4aTolerance: Int64 = 2112

    // MARK: Fixtures

    /// Writes the fixtures to `directory`, reads each with the three readers and grades them.
    @concurrent public static func run(directory: URL) async -> TagProbeReport {
        let written: [WrittenFixture]
        do {
            written = try TagFixtureFactory.writeAllDetailed(to: directory)
        } catch {
            let nsError = error as NSError
            return TagProbeReport(
                results: [], errors: ["scrittura fixture: \(nsError.domain)#\(nsError.code)"])
        }
        var results: [FixtureResult] = []
        for fixture in written {
            let spec: FixtureSpec = fixture.spec
            let url: URL = fixture.url
            let decode: DecodeCheck = decodeCheck(
                url: url, spec: spec, digestBeforeInjection: fixture.digestBeforeInjection,
                injected: fixture.injected)
            let av: TagReadResult = await SystemTagReader.avFoundation(url)
            let at: TagReadResult = SystemTagReader.audioToolbox(url)
            let own: TagReadResult = SystemTagReader.own(url)
            let readings: [ReaderReading] = [
                ReaderReading(kind: .avFoundation, result: av, expected: spec.expected),
                ReaderReading(kind: .audioToolbox, result: at, expected: spec.expected),
                ReaderReading(kind: .own, result: own, expected: spec.expected),
            ]
            results.append(FixtureResult(spec: spec, decode: decode, readings: readings))
        }
        return TagProbeReport(results: results, errors: [])
    }

    /// FNV-1a style digest over the bit patterns of every decoded Float32 sample (all channels), plus the
    /// number of frames; nil when the file does not open or decode. Used to prove that injecting tags into
    /// an M4A (which shifts the chunk offsets) leaves the decoded audio identical.
    static func decodeDigest(url: URL) -> (frames: Int64, digest: UInt64)? {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        else { return nil }
        let length: Int64 = file.length
        guard length > 0, length <= 10_000_000, let frameCount = AVAudioFrameCount(exactly: length),
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCount),
            let data = buffer.floatChannelData
        else { return nil }
        do { try file.read(into: buffer) } catch { return nil }
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        let channels: Int = Int(buffer.format.channelCount)
        let frames: Int = Int(buffer.frameLength)
        hash = (hash ^ UInt64(channels)) &* 0x0000_0100_0000_01B3
        hash = (hash ^ UInt64(frames)) &* 0x0000_0100_0000_01B3
        for channel in 0 ..< channels {
            for index in 0 ..< frames {
                hash = (hash ^ UInt64(data[channel][index].bitPattern)) &* 0x0000_0100_0000_01B3
            }
        }
        return (Int64(frames), hash)
    }

    /// Opens the fixture with `AVAudioFile`, compares the frame length with the expected one and, for
    /// FLAC, WAV and ALAC, every sample with `FixtureSignal` (Int16 / 32768, bit for bit). A tagged M4A
    /// must decode to the same samples as the encoder's file before the injection.
    static func decodeCheck(
        url: URL, spec: FixtureSpec, digestBeforeInjection: UInt64? = nil, injected: Bool = false
    ) -> DecodeCheck {
        var check = DecodeCheck()
        switch spec.kind {
        case .flac, .wav, .m4aALAC:
            check.expectedFrames = signalFrames
            check.tolerance = 0
            check.bitExactRequired = true
        case .mp3:
            check.expectedFrames = mp3Frames
            check.tolerance = mp3Tolerance
        case .m4aAAC:
            check.expectedFrames = signalFrames
            check.tolerance = m4aTolerance
        }
        if injected {
            check.injectionChecked = true
            check.digestBeforeInjection = digestBeforeInjection
            check.digestAfterInjection = decodeDigest(url: url)?.digest
        }
        do {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            check.opens = true
            check.frames = file.length
            guard check.bitExactRequired else { return check }
            guard file.length == signalFrames, let frameCount = AVAudioFrameCount(exactly: file.length),
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCount),
                let data = buffer.floatChannelData
            else {
                check.note = "lunghezza inattesa"
                return check
            }
            try file.read(into: buffer)
            let expected: [[Int16]] = FixtureSignal.channels(channelCount: 2)
            let channelCount: Int = Int(buffer.format.channelCount)
            guard channelCount == expected.count, Int(buffer.frameLength) == expected[0].count else {
                check.note = "formato inatteso"
                return check
            }
            var mismatches = 0
            for channel in 0 ..< channelCount {
                for index in 0 ..< expected[channel].count {
                    let wanted: Float = Float(expected[channel][index]) / 32768.0
                    if data[channel][index].bitPattern != wanted.bitPattern { mismatches += 1 }
                }
            }
            check.mismatches = mismatches
        } catch {
            let nsError = error as NSError
            check.note = "\(nsError.domain)#\(nsError.code)"
        }
        return check
    }

    // MARK: Real file

    /// Reads a real file with the three readers and reports yes/no per field. Never returns a value, a key
    /// name or the file name.
    @concurrent public static func analyze(url: URL) async -> RealFileReport {
        let own: TagReadResult = SystemTagReader.own(url)
        let av: TagReadResult = await SystemTagReader.avFoundation(url)
        let at: TagReadResult = SystemTagReader.audioToolbox(url)

        var opened: [TagReaderKind: Bool] = [:]
        opened[.own] = own.opened
        opened[.avFoundation] = av.opened
        opened[.audioToolbox] = at.opened

        var present: [TagReaderKind: [TagField: Bool]] = [:]
        present[.own] = presence(own.tags)
        present[.avFoundation] = presence(av.tags)
        present[.audioToolbox] = presence(at.tags)

        var agreement: [TagReaderKind: [TagField: Agreement]] = [:]
        agreement[.avFoundation] = compare(own.tags, with: av.tags)
        agreement[.audioToolbox] = compare(own.tags, with: at.tags)

        var decodeOpens = false
        var seconds: Int?
        do {
            let file = try AVAudioFile(forReading: url)
            decodeOpens = true
            let rate: Double = file.fileFormat.sampleRate
            if rate > 0 {
                let duration: Double = Double(file.length) / rate
                if duration.isFinite && duration >= 0 && duration < 1.0e7 { seconds = Int(duration.rounded()) }
            }
        } catch {
            decodeOpens = false
        }
        return RealFileReport(
            fileExtension: sanitizedExtension(url),
            container: own.container ?? .unknown,
            opened: opened,
            present: present,
            agreement: agreement,
            decodeOpens: decodeOpens,
            durationSeconds: seconds,
            capped: own.capped)
    }

    static func presence(_ tags: TagSet) -> [TagField: Bool] {
        var map: [TagField: Bool] = [:]
        for field in TagField.allCases { map[field] = field.isPresent(in: tags) }
        return map
    }

    /// Our parser (`reference`) against another reader, per field.
    static func compare(_ reference: TagSet, with other: TagSet) -> [TagField: Agreement] {
        var map: [TagField: Agreement] = [:]
        for field in TagField.allCases {
            let ours: Bool = field.isPresent(in: reference)
            let theirs: Bool = field.isPresent(in: other)
            if !ours && !theirs {
                map[field] = .bothMissing
            } else if ours && theirs {
                if field.matches(other, expected: reference) {
                    map[field] = .same
                } else if FieldGrade.isNumberOnlyMatch(field, actual: other, expected: reference)
                    || FieldGrade.isNumberOnlyMatch(field, actual: reference, expected: other)
                {
                    map[field] = .partial
                } else {
                    map[field] = .different
                }
            } else {
                map[field] = .oneMissing
            }
        }
        return map
    }

    /// Lowercased extension limited to a-z0-9 and 8 characters, "?" otherwise (also used for the received-file
    /// summary, log line and stored copy name, so an odd extension never reaches a report).
    public static func sanitizedExtension(_ url: URL) -> String {
        let raw: String = url.pathExtension.lowercased()
        if raw.isEmpty || raw.count > 8 { return "?" }
        for scalar in raw.unicodeScalars {
            let isLetter: Bool = scalar.value >= 0x61 && scalar.value <= 0x7A
            let isDigit: Bool = scalar.value >= 0x30 && scalar.value <= 0x39
            if !isLetter && !isDigit { return "?" }
        }
        return raw
    }
}
