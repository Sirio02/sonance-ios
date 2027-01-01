// Test-only (S0.5 is closed, ADR 0019): writes the synthetic fixtures, reads each with the three readers,
// grades every field and checks that the file decodes. The real-file path (`TagProbe.analyze`) stays in
// the SonanceAudio library; this fixture side no longer ships in the app binary.

import AVFoundation
import Foundation
import SonanceCore
import SonanceFixtures

@testable import SonanceAudio

/// One reader's grades for one fixture.
struct ReaderReading: Sendable {
    let kind: TagReaderKind
    let opened: Bool
    let grades: [TagField: FieldGrade]
    let keysSeen: [String]
    let diagnostics: [String]

    init(kind: TagReaderKind, result: TagReadResult, expected: TagSet) {
        self.kind = kind
        self.opened = result.opened
        var map: [TagField: FieldGrade] = [:]
        for field in TagField.allCases {
            map[field] = FieldGrade.grade(field, actual: result.tags, expected: expected)
        }
        self.grades = map
        self.keysSeen = result.keysSeen
        self.diagnostics = result.diagnostics
    }

    func grade(_ field: TagField) -> FieldGrade {
        grades[field] ?? .notApplicable
    }

    var falsePositiveCount: Int {
        grades.values.filter { $0 == .falsePositive }.count
    }

    var correctCount: Int {
        grades.values.filter { $0 == .correct }.count
    }

    /// Every field is correct or has nothing to read: no partial or wrong value, no miss, no false positive.
    var isPerfect: Bool {
        for grade in grades.values where grade != .correct && grade != .notApplicable { return false }
        return true
    }
}

/// Outcome of decoding a fixture with `AVAudioFile`.
struct DecodeCheck: Sendable {
    var opens: Bool = false
    /// `AVAudioFile.length`, when it opened.
    var frames: Int64?
    var expectedFrames: Int64 = 0
    /// Allowed difference between `frames` and `expectedFrames` (0 for FLAC and WAV).
    var tolerance: Int64 = 0
    /// FLAC and WAV: every sample must equal `FixtureSignal` (Int16 / 32768).
    var bitExactRequired: Bool = false
    /// Number of differing samples (only when `bitExactRequired` and the file decoded).
    var mismatches: Int?
    var note: String = ""

    init() {}

    var lengthOK: Bool {
        guard let frames = frames else { return false }
        let difference: Int64 = frames >= expectedFrames ? frames - expectedFrames : expectedFrames - frames
        return difference <= tolerance
    }

    var bitExactOK: Bool {
        if !bitExactRequired { return true }
        guard let mismatches = mismatches else { return false }
        return mismatches == 0
    }

    /// Tagged M4A only: the decoded samples (digest over every sample bit) of the encoder's file before the
    /// tags were injected and of the final file. Equal digests prove the chunk-offset shift is right.
    var digestBeforeInjection: UInt64?
    var digestAfterInjection: UInt64?

    /// The file had tags injected, so the two digests must exist and be equal.
    var injectionChecked: Bool = false

    /// nil when the file was not injected.
    var injectionIdentical: Bool? {
        guard injectionChecked else { return nil }
        guard let before = digestBeforeInjection, let after = digestAfterInjection else { return false }
        return before == after
    }

    var injectionOK: Bool { injectionIdentical ?? true }

    var ok: Bool { opens && lengthOK && bitExactOK && injectionOK }
}

struct FixtureResult: Sendable {
    let spec: FixtureSpec
    let decode: DecodeCheck
    let readings: [ReaderReading]

    func reading(_ kind: TagReaderKind) -> ReaderReading? {
        readings.first(where: { $0.kind == kind })
    }

    /// An untagged control (nothing expected).
    var isControl: Bool { spec.expected.isEmpty }
}

/// Everything `FixtureProbe.run` measured. Rendering lives in `FixtureReportText`.
struct TagProbeReport: Sendable {
    let results: [FixtureResult]
    /// Problems that stopped the probe (fixture writing); error domain and code only.
    let errors: [String]

    func result(id: String) -> FixtureResult? {
        results.first(where: { $0.spec.id == id })
    }

    /// The phone report, one string per line (monospaced, at most 60 columns).
    func lines() -> [String] {
        FixtureReportText.probeLines(self)
    }

    var text: String { lines().joined(separator: "\n") }
}

enum FixtureProbe {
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

    /// Writes the fixtures to `directory`, reads each with the three readers and grades them.
    @concurrent static func run(directory: URL) async -> TagProbeReport {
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
}
