import Foundation

// Precision of the automatic accepts on a labelled library (SPEC 19 #5, ADR 0031 #3): of the tracks recognition
// accepted on its own (score at or above the auto-accept threshold), how many carry the title and primary artist a
// person says the file is. Pure: the app reads the labelled rows and the library's recognition fields and hands them
// over; counts come out. No file access, no logging.

/// What the library holds for one track, as far as this measurement needs it.
public struct RecognitionAuditEntry: Sendable, Equatable {
    /// The original file name without its extension (`ImportTagText.baseName`). Matched to the labelled rows.
    public var baseName: String
    public var state: RecognitionKind
    /// The stored recognition score (auto-accepted and to-verify tracks), nil otherwise.
    public var score: Double?
    /// The title now stored for the track (what recognition applied).
    public var title: String
    /// The version now stored (Live, Remix ...), nil when none.
    public var version: String?
    /// The first primary artist now stored, nil when the track has none.
    public var primaryArtist: String?
    /// How a `userConfirmed` track was confirmed, nil otherwise or when it was not recorded.
    public var confirmation: RecognitionConfirmation?

    public init(
        baseName: String,
        state: RecognitionKind,
        score: Double?,
        title: String,
        version: String?,
        primaryArtist: String?,
        confirmation: RecognitionConfirmation? = nil
    ) {
        self.baseName = baseName
        self.state = state
        self.score = score
        self.title = title
        self.version = version
        self.primaryArtist = primaryArtist
        self.confirmation = confirmation
    }
}

/// The counters of one audit.
public struct RecognitionPrecisionResult: Sendable, Equatable {
    /// Labelled rows given.
    public var truthRows: Int = 0
    /// Library tracks given.
    public var libraryTracks: Int = 0
    /// Library tracks whose name matched a labelled row.
    public var matchedTracks: Int = 0
    /// Labelled rows that at least one track matched.
    public var matchedRows: Int = 0
    /// Library tracks by recognition state (all tracks given).
    public var libraryByState: [RecognitionKind: Int] = [:]
    /// Matched tracks by recognition state.
    public var matchedByState: [RecognitionKind: Int] = [:]
    /// Matched tracks accepted automatically: state `autoAccepted` with a score at or above the threshold.
    public var autoAccepted: Int = 0
    /// Of those, the ones whose applied title and primary artist equal the expected ones.
    public var autoAcceptedCorrect: Int = 0
    /// Matched tracks that ended right on their own or with one tap on the first candidate (ADR 0035 #5b).
    public var endToEndRight: Int = 0
    /// Matched tracks confirmed by the user, right, but without a record of how: outside `endToEndRight`.
    public var confirmedUnrecorded: Int = 0
    /// Indices (into the entries given) of the matched auto-accepted tracks that are wrong, ascending.
    public var wrongEntryIndices: [Int] = []
    /// Indices (into the entries given) of the tracks that matched no labelled row, ascending.
    public var unmatchedEntryIndices: [Int] = []

    public init() {}

    /// Share of the automatic accepts that are right; nil when there are none.
    public var precision: Double? {
        if autoAccepted <= 0 { return nil }
        return Double(autoAcceptedCorrect) / Double(autoAccepted)
    }
}

public enum RecognitionPrecision {
    /// Compares what recognition applied with the labelled truth.
    /// - A track matches the row whose name, folded (`NameFold.fold`), equals the track's base name, folded; with
    ///   repeated names in `truth` the first row wins.
    /// - Auto-accepted: `state == .autoAccepted` and `score >= threshold` (use `RecognitionConfig.verifyBand`).
    /// - End to end (ADR 0035 #5b): a correct track that is tagged, auto-accepted, "da verificare", or confirmed with
    ///   one tap on the first candidate.
    /// - Correct: the applied title (alone, or with the applied version) equals, folded, the expected title (alone,
    ///   or with the expected version), and the applied primary artist equals, folded, the expected primary artist.
    ///   A labelled row without an artist does not check the artist.
    public static func audit(
        truth: [NameCorpusRow],
        entries: [RecognitionAuditEntry],
        threshold: Double = RecognitionConfig().verifyBand
    ) -> RecognitionPrecisionResult {
        var result: RecognitionPrecisionResult = RecognitionPrecisionResult()
        result.truthRows = truth.count
        result.libraryTracks = entries.count
        var rowByKey: [String: Int] = [:]
        for (index, row) in truth.enumerated() {
            let key: String = NameFold.fold(row.name)
            if key.isEmpty || rowByKey[key] != nil { continue }
            rowByKey[key] = index
        }
        var matchedRowIndices: Set<Int> = []
        for (index, entry) in entries.enumerated() {
            result.libraryByState[entry.state, default: 0] += 1
            guard let rowIndex: Int = rowByKey[NameFold.fold(entry.baseName)] else {
                result.unmatchedEntryIndices.append(index)
                continue
            }
            result.matchedTracks += 1
            matchedRowIndices.insert(rowIndex)
            result.matchedByState[entry.state, default: 0] += 1
            if isCorrect(entry, expected: truth[rowIndex]) {
                switch entry.state {
                case .tagged, .autoAccepted, .toVerify:
                    result.endToEndRight += 1
                case .userConfirmed:
                    if entry.confirmation == .topCandidate { result.endToEndRight += 1 }
                    if entry.confirmation == nil { result.confirmedUnrecorded += 1 }
                case .pending, .inbox:
                    break
                }
            }
            guard entry.state == .autoAccepted, let score: Double = entry.score, score.isFinite, score >= threshold else {
                continue
            }
            result.autoAccepted += 1
            if isCorrect(entry, expected: truth[rowIndex]) {
                result.autoAcceptedCorrect += 1
            } else {
                result.wrongEntryIndices.append(index)
            }
        }
        result.matchedRows = matchedRowIndices.count
        return result
    }

    /// The title and primary artist rule of `audit`.
    public static func isCorrect(_ entry: RecognitionAuditEntry, expected row: NameCorpusRow) -> Bool {
        let expectedAlone: String = NameFold.fold(row.title)
        let expectedWithVersion: String = NameFold.fold(row.title + " " + row.version)
        // A catalog title may carry its guests ("Song (feat. A & B)"); the labelled title never does.
        let appliedTitle: String = withoutGuestBracket(entry.title)
        let appliedAlone: String = NameFold.fold(appliedTitle)
        let appliedWithVersion: String = NameFold.fold(appliedTitle + " " + (entry.version ?? ""))
        let titleOK: Bool = appliedAlone == expectedAlone || appliedAlone == expectedWithVersion
            || appliedWithVersion == expectedAlone || appliedWithVersion == expectedWithVersion
        if !titleOK { return false }
        guard let expectedArtist: String = row.artists.first else { return true }
        return NameFold.fold(entry.primaryArtist ?? "") == NameFold.fold(expectedArtist)
    }

    /// `title` without a trailing "(feat. …)", "[ft. …]" or "(featuring …)" bracket; unchanged otherwise.
    public static func withoutGuestBracket(_ title: String) -> String {
        return GuestBracket.split(title)?.title ?? title
    }
}
