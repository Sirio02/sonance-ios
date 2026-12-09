// Types shared by the tag readers and the real-file probe (import pipeline, ADR 0019 and 0030; SPEC 9; origin: spike S0.5). Apple-only module, no values
// of real files are ever stored in the report types (public repo, personal data).

import Foundation
import SonanceCore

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

/// Result of comparing one field of one reader with what was expected (synthetic fixtures in the tests).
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
