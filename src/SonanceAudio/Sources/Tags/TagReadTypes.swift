// Types shared by the S0.5 tag readers and the probe (spike S0.5, SPEC 9). Apple-only module, no values
// of real files are ever stored in the report types (public repo, personal data).

import Foundation
import SonanceCore
import SonanceFixtures

/// The three readers compared by the spike.
public enum TagReaderKind: String, Sendable, CaseIterable {
    case avFoundation
    case audioToolbox
    case own

    /// Two or three characters for the compact phone report.
    public var shortLabel: String {
        switch self {
        case .avFoundation: return "AV"
        case .audioToolbox: return "AT"
        case .own: return "own"
        }
    }

    /// Italian name shown to the user.
    public var title: String {
        switch self {
        case .avFoundation: return "AVFoundation"
        case .audioToolbox: return "AudioToolbox"
        case .own: return "Parser nostro"
        }
    }
}

/// What our parser decided from the magic bytes (never from the file extension).
public enum OwnContainer: Sendable, Equatable {
    /// MPEG audio with a leading ID3v2.3 or v2.4 tag (the versions our parser reads).
    case id3Mpeg
    /// A leading ID3v2 tag of a major version we do not parse (2 or an unknown one).
    case id3Unsupported(major: Int)
    /// MPEG audio frame sync at offset 0, no leading tag.
    case mpegSync
    case flac
    case flacWithID3
    case riffWave
    case mp4
    case unknown

    /// Italian label for the report (a tag version we skip says so, which explains an empty "own" column).
    public var label: String {
        switch self {
        case .id3Mpeg: return "MPEG con ID3v2"
        case .id3Unsupported(let major): return "ID3v2.\(major) non supportato"
        case .mpegSync: return "MPEG senza ID3v2 iniziale"
        case .flac: return "FLAC"
        case .flacWithID3: return "FLAC con ID3v2 davanti"
        case .riffWave: return "RIFF/WAVE"
        case .mp4: return "MP4/M4A"
        case .unknown: return "non riconosciuto"
        }
    }
}

/// What one reader returned for one file.
public struct TagReadResult: Sendable {
    /// The tags the reader found (empty when it found none or could not open the file).
    public var tags: TagSet = TagSet()
    /// The reader could open the file and ask for its metadata.
    public var opened: Bool = false
    /// Key names the system exposed ("keySpace/key" or identifier strings), never values.
    public var keysSeen: [String] = []
    /// Short notes (statuses, counts), never values.
    public var diagnostics: [String] = []
    /// Only set by `SystemTagReader.own`.
    public var container: OwnContainer?
    /// Our reader stopped early: a size cap was hit or the file ends inside a metadata block.
    public var capped: Bool = false
    /// Bytes our reader pulled from the file (only set by `SystemTagReader.own`).
    public var bytesRead: Int = 0

    public init() {}
}

/// Result of comparing one field of one reader with what the fixture carries.
public enum FieldGrade: Sendable, Equatable {
    /// The fixture has the field and the reader returned the same value.
    case correct
    /// Track or disc only: the number is right and the total is missing ("3" instead of "3/12").
    case partial
    /// The fixture has the field and the reader returned another value.
    case wrong
    /// The fixture has the field and the reader returned nothing.
    case missing
    /// The fixture does not have the field and the reader returned something.
    case falsePositive
    /// The fixture does not have the field and the reader returned nothing (nothing to read).
    case notApplicable

    public var symbol: Character {
        switch self {
        case .correct: return "\u{2713}"
        case .partial: return "~"
        case .wrong: return "\u{2717}"
        case .missing: return "\u{00B7}"
        case .falsePositive: return "!"
        case .notApplicable: return "-"
        }
    }

    /// Grades `field` of `actual` against `expected` (every comparison goes through `TagField.matches`).
    public static func grade(_ field: TagField, actual: TagSet, expected: TagSet) -> FieldGrade {
        let expectedPresent: Bool = field.isPresent(in: expected)
        let actualPresent: Bool = field.isPresent(in: actual)
        if expectedPresent {
            if !actualPresent { return .missing }
            if field.matches(actual, expected: expected) { return .correct }
            return isNumberOnlyMatch(field, actual: actual, expected: expected) ? .partial : .wrong
        }
        return actualPresent ? .falsePositive : .notApplicable
    }

    /// Track or disc: the number is right and the reader returned no total, so the value is only
    /// incomplete (checked through `TagField.matches` with the expected total filled in).
    static func isNumberOnlyMatch(_ field: TagField, actual: TagSet, expected: TagSet) -> Bool {
        var completed: TagSet = actual
        switch field {
        case .track:
            guard actual.trackTotal == nil, expected.trackTotal != nil else { return false }
            completed.trackTotal = expected.trackTotal
        case .disc:
            guard actual.discTotal == nil, expected.discTotal != nil else { return false }
            completed.discTotal = expected.discTotal
        default:
            return false
        }
        return field.matches(completed, expected: expected)
    }
}

/// One reader's grades for one fixture.
public struct ReaderReading: Sendable {
    public let kind: TagReaderKind
    public let opened: Bool
    public let grades: [TagField: FieldGrade]
    public let keysSeen: [String]
    public let diagnostics: [String]

    public init(kind: TagReaderKind, result: TagReadResult, expected: TagSet) {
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

    public func grade(_ field: TagField) -> FieldGrade {
        grades[field] ?? .notApplicable
    }

    public var falsePositiveCount: Int {
        grades.values.filter { $0 == .falsePositive }.count
    }

    public var correctCount: Int {
        grades.values.filter { $0 == .correct }.count
    }

    /// Every field is correct or has nothing to read: no partial or wrong value, no miss, no false positive.
    public var isPerfect: Bool {
        for grade in grades.values where grade != .correct && grade != .notApplicable { return false }
        return true
    }
}

/// Outcome of decoding a fixture with `AVAudioFile`.
public struct DecodeCheck: Sendable {
    public var opens: Bool = false
    /// `AVAudioFile.length`, when it opened.
    public var frames: Int64?
    public var expectedFrames: Int64 = 0
    /// Allowed difference between `frames` and `expectedFrames` (0 for FLAC and WAV).
    public var tolerance: Int64 = 0
    /// FLAC and WAV: every sample must equal `FixtureSignal` (Int16 / 32768).
    public var bitExactRequired: Bool = false
    /// Number of differing samples (only when `bitExactRequired` and the file decoded).
    public var mismatches: Int?
    public var note: String = ""

    public init() {}

    public var lengthOK: Bool {
        guard let frames = frames else { return false }
        let difference: Int64 = frames >= expectedFrames ? frames - expectedFrames : expectedFrames - frames
        return difference <= tolerance
    }

    public var bitExactOK: Bool {
        if !bitExactRequired { return true }
        guard let mismatches = mismatches else { return false }
        return mismatches == 0
    }

    /// Tagged M4A only: the decoded samples (digest over every sample bit) of the encoder's file before the
    /// tags were injected and of the final file. Equal digests prove the chunk-offset shift is right.
    public var digestBeforeInjection: UInt64?
    public var digestAfterInjection: UInt64?

    /// The file had tags injected, so the two digests must exist and be equal.
    public var injectionChecked: Bool = false

    /// nil when the file was not injected.
    public var injectionIdentical: Bool? {
        guard injectionChecked else { return nil }
        guard let before = digestBeforeInjection, let after = digestAfterInjection else { return false }
        return before == after
    }

    public var injectionOK: Bool { injectionIdentical ?? true }

    public var ok: Bool { opens && lengthOK && bitExactOK && injectionOK }
}

public struct FixtureResult: Sendable {
    public let spec: FixtureSpec
    public let decode: DecodeCheck
    public let readings: [ReaderReading]

    public init(spec: FixtureSpec, decode: DecodeCheck, readings: [ReaderReading]) {
        self.spec = spec
        self.decode = decode
        self.readings = readings
    }

    public func reading(_ kind: TagReaderKind) -> ReaderReading? {
        readings.first(where: { $0.kind == kind })
    }

    /// An untagged control (nothing expected).
    public var isControl: Bool { spec.expected.isEmpty }
}

/// How the parser of ours and a system reader compare on one field of a real file.
public enum Agreement: Sendable, Equatable {
    case same
    case different
    /// Track or disc: same number, one of the two has no total.
    case partial
    /// One of the two returned the field, the other did not.
    case oneMissing
    case bothMissing

    public var symbol: String {
        switch self {
        case .same: return "="
        case .different: return "\u{2260}"
        case .partial: return "~"
        case .oneMissing: return "?"
        case .bothMissing: return "-"
        }
    }
}
