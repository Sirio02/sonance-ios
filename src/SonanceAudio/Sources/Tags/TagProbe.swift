// The real-file part of the tag probe (ADR 0019; origin: spike S0.5): reads a shared file with the three readers and reports only yes/no
// per field. The synthetic-fixture probe (write, grade, decode checks) lives in the test target.

import AVFoundation
import Foundation
import SonanceCore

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
