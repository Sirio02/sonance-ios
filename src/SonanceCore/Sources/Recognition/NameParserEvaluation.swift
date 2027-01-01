// Parser accuracy on a labelled name corpus (SPEC 9.2 part a, ADR 0031 #3). The same rule runs on the synthetic corpus
// in CI (`NameParserCorpusTests`) and on the real library names on the device (Diagnostics, slice 4.5, SPEC 19 #5):
// rows in, counters and the indices of the failing rows out. Pure: no file access, no logging.

/// One labelled name: what the file is called and what a person says it is.
public struct NameCorpusRow: Sendable, Equatable {
    public var name: String
    /// Expected artists, primary first; empty when the name carries no artist.
    public var artists: [String]
    public var title: String
    /// Expected version text ("Live", "Remastered 2011"); empty when none.
    public var version: String

    public init(name: String, artists: [String], title: String, version: String) {
        self.name = name
        self.artists = artists
        self.title = title
        self.version = version
    }
}

/// What `NameParserEvaluation.parseTSV` read.
public struct NameCorpusParse: Sendable, Equatable {
    /// The well-formed rows, in file order.
    public var rows: [NameCorpusRow]
    /// Non-empty lines after the header that do not have exactly four columns (skipped).
    public var malformedLines: Int
    /// The first line is the header `name, artists, title, version`. Without it nothing is read (`rows` is empty).
    public var headerOK: Bool

    public init(rows: [NameCorpusRow], malformedLines: Int, headerOK: Bool) {
        self.rows = rows
        self.malformedLines = malformedLines
        self.headerOK = headerOK
    }
}

/// Which check a row failed.
public enum NameParserFailureKind: String, Sendable, Equatable {
    /// A row without an artist that the parser still split, or whose title differs.
    case noArtist
    /// No split pair gives the expected title and the expected artists.
    case artists
    /// The version words found differ from the expected ones.
    case version
}

/// A failed check on a row (a row can fail more than one check: one entry per check).
public struct NameParserFailure: Sendable, Equatable {
    /// Index into the rows that were evaluated.
    public var rowIndex: Int
    public var kind: NameParserFailureKind

    public init(rowIndex: Int, kind: NameParserFailureKind) {
        self.rowIndex = rowIndex
        self.kind = kind
    }
}

/// The counters of one evaluation.
public struct NameParserEvaluationResult: Sendable, Equatable {
    public var rows: Int = 0
    public var withArtist: Int = 0
    /// Rows with an artist where some split pair has the expected title and exactly the expected artists.
    public var strictOK: Int = 0
    /// Same, comparing only the primary artist.
    public var primaryOK: Int = 0
    public var withoutArtist: Int = 0
    public var withoutArtistOK: Int = 0
    /// Rows whose version words equal the expected ones.
    public var versionOK: Int = 0
    /// Rows whose expected version has "live" or "unplugged".
    public var liveRows: Int = 0
    public var liveOK: Int = 0
    /// Every failed check, in row order.
    public var failures: [NameParserFailure] = []

    public init() {}

    /// Distinct indices of the rows with at least one failed check, ascending.
    public var failedRowIndices: [Int] {
        var seen: Set<Int> = []
        var indices: [Int] = []
        for failure: NameParserFailure in failures where seen.insert(failure.rowIndex).inserted {
            indices.append(failure.rowIndex)
        }
        return indices
    }

    /// `part / whole` as a fraction, 0 when `whole` is 0.
    public static func fraction(_ part: Int, of whole: Int) -> Double {
        if whole <= 0 { return 0 }
        return Double(part) / Double(whole)
    }

    public var strictRate: Double { return NameParserEvaluationResult.fraction(strictOK, of: withArtist) }
    public var primaryRate: Double { return NameParserEvaluationResult.fraction(primaryOK, of: withArtist) }
    public var withoutArtistRate: Double { return NameParserEvaluationResult.fraction(withoutArtistOK, of: withoutArtist) }
    public var versionRate: Double { return NameParserEvaluationResult.fraction(versionOK, of: rows) }
}

public enum NameParserEvaluation {
    /// The header of the corpus file.
    public static let header: [String] = ["name", "artists", "title", "version"]

    /// Separator between artists in the second column.
    public static let artistSeparator: String = " | "

    /// Reads the 4-column tab-separated corpus: a header line (required), then `name`, `artists` (" | " between
    /// names, primary first, empty when none), `title`, `version`. LF or CRLF lines, a leading BOM and blank lines
    /// are tolerated. Never traps on any bytes.
    public static func parseTSV(_ text: String) -> NameCorpusParse {
        var rows: [NameCorpusRow] = []
        var malformed: Int = 0
        var sawHeader: Bool = false
        var headerOK: Bool = true
        for (lineNumber, line) in splitLines(text).enumerated() {
            var content: String = line
            if lineNumber == 0, content.unicodeScalars.first?.value == 0xFEFF {
                content = String(String.UnicodeScalarView(content.unicodeScalars.dropFirst()))
            }
            if content.isEmpty { continue }
            let columns: [String] = splitColumns(content)
            if !sawHeader {
                sawHeader = true
                if columns != header {
                    headerOK = false
                    break
                }
                continue
            }
            if columns.count != 4 {
                malformed += 1
                continue
            }
            let artists: [String] = columns[1].isEmpty ? [] : split(columns[1], by: artistSeparator)
            rows.append(NameCorpusRow(name: columns[0], artists: artists, title: columns[2], version: columns[3]))
        }
        if !sawHeader { headerOK = false }
        return NameCorpusParse(rows: headerOK ? rows : [], malformedLines: malformed, headerOK: headerOK)
    }

    /// Runs the pass rule of SPEC 9.2 part a on every row.
    ///
    /// A row with an artist passes when some split pair has the expected title (alone, or followed by its version
    /// words) and its artist text splits (`NameParser.splitArtists`) into the expected artists. A row without one
    /// passes when the parser found no split and shows the expected title. The version words found must equal the
    /// expected ones, and a live version must set `isLive`.
    public static func evaluate(
        rows: [NameCorpusRow],
        config: RecognitionConfig = RecognitionConfig()
    ) -> NameParserEvaluationResult {
        let parser: NameParser = NameParser(config: config)
        var result: NameParserEvaluationResult = NameParserEvaluationResult()
        result.rows = rows.count
        for (index, row) in rows.enumerated() {
            let parsed: ParsedName = parser.parse(row.name)
            let title: String = NameFold.fold(row.title)
            let titleWithVersion: String = NameFold.fold(row.title + " " + row.version)
            let expectedArtists: [String] = row.artists.map { (artist: String) -> String in NameFold.fold(artist) }

            if row.artists.isEmpty {
                result.withoutArtist += 1
                let shown: String = NameFold.fold(parsed.provisional.title)
                if parsed.splitPairs.isEmpty && parsed.provisional.artist.isEmpty
                    && (shown == title || shown == titleWithVersion)
                {
                    result.withoutArtistOK += 1
                } else {
                    result.failures.append(NameParserFailure(rowIndex: index, kind: .noArtist))
                }
            } else {
                result.withArtist += 1
                var strict: Bool = false
                var primary: Bool = false
                for pair: NameSplit in parsed.splitPairs {
                    let pairTitle: String = NameFold.fold(pair.title)
                    if pairTitle != title && pairTitle != titleWithVersion { continue }
                    let artists: [String] = NameParser.splitArtists(pair.artist).map { (artist: String) -> String in
                        return NameFold.fold(artist)
                    }
                    if artists.first == expectedArtists.first { primary = true }
                    if artists == expectedArtists { strict = true }
                }
                if strict {
                    result.strictOK += 1
                } else {
                    result.failures.append(NameParserFailure(rowIndex: index, kind: .artists))
                }
                if primary { result.primaryOK += 1 }
            }

            let expectedVersions: [String] = versionWords(row.version, config: config)
            if parsed.versions == expectedVersions {
                result.versionOK += 1
            } else {
                result.failures.append(NameParserFailure(rowIndex: index, kind: .version))
            }
            if expectedVersions.contains("live") || expectedVersions.contains("unplugged") {
                result.liveRows += 1
                if parsed.isLive { result.liveOK += 1 }
            }
        }
        return result
    }

    /// The version words of `text` that the parser keeps as attributes, folded, each once, in order.
    static func versionWords(_ text: String, config: RecognitionConfig) -> [String] {
        var words: [String] = []
        for token: String in NameFold.tokens(text) where config.versionTokens.contains(token) && !words.contains(token) {
            words.append(token)
        }
        return words
    }

    // MARK: - Text helpers (no Foundation)

    /// Lines split on LF (the string `split` would keep CRLF together as one character), CR at the end dropped.
    private static func splitLines(_ text: String) -> [String] {
        var lines: [String] = []
        var current: [UInt8] = []
        for byte: UInt8 in text.utf8 {
            if byte == 0x0A {
                if current.last == 0x0D { current.removeLast() }
                lines.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(byte)
            }
        }
        if current.last == 0x0D { current.removeLast() }
        if !current.isEmpty { lines.append(String(decoding: current, as: UTF8.self)) }
        return lines
    }

    private static func splitColumns(_ line: String) -> [String] {
        var columns: [String] = []
        var current: [UInt8] = []
        for byte: UInt8 in line.utf8 {
            if byte == 0x09 {
                columns.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(byte)
            }
        }
        columns.append(String(decoding: current, as: UTF8.self))
        return columns
    }

    /// `text` cut at every occurrence of `separator` (non-empty, ASCII).
    private static func split(_ text: String, by separator: String) -> [String] {
        let source: [UInt8] = Array(text.utf8)
        let cut: [UInt8] = Array(separator.utf8)
        if cut.isEmpty { return [text] }
        var parts: [String] = []
        var current: [UInt8] = []
        var index: Int = 0
        while index < source.count {
            if index + cut.count <= source.count && Array(source[index..<(index + cut.count)]) == cut {
                parts.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
                index += cut.count
            } else {
                current.append(source[index])
                index += 1
            }
        }
        parts.append(String(decoding: current, as: UTF8.self))
        return parts
    }
}
