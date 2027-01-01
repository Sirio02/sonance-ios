// Recognition state of a library track (ADR 0012 `Track.recognition`, ADR 0021, SPEC 9.2). Pure value types plus
// a lossless, never-trapping row encoding for the database column group (state, score, source, reason).

/// Why a file is in the Inbox "Da rivedere" instead of the library proper (SPEC 9.1 validation, SPEC 9.2 below 0.5).
public enum InboxReason: String, Sendable, Equatable, CaseIterable {
    /// Best candidate scored below 0.5.
    case lowConfidence
    /// No candidate at all.
    case noMatch
    /// Candidates disagree with each other or with the tags.
    case conflict
    /// The file could not be decoded.
    case unreadable
    /// The file ends early.
    case truncated
    /// Zero bytes or no audio.
    case empty
    /// Protected content that cannot be played.
    case drm
    /// Not an audio format Sonance decodes (ADR 0030 #2): reported, never imported.
    case unsupported
}

/// The coarse state without payload, used to filter in SQL. `rawValue` is the text stored in `track.rec_state`.
public enum RecognitionKind: String, Sendable, Equatable, CaseIterable {
    case pending
    case tagged
    case autoAccepted = "auto_accepted"
    case toVerify = "to_verify"
    case inbox
    case userConfirmed = "user_confirmed"
}

/// How a `userConfirmed` track got its metadata (slice 6.0, ADR 0035 #5b). `rawValue` is the text stored in
/// `track.confirmed_by`; a track confirmed before that column existed may have none.
public enum RecognitionConfirmation: String, Sendable, Equatable, CaseIterable {
    /// One tap on the first candidate of "Da rivedere".
    case topCandidate = "top"
    /// One tap on another candidate.
    case otherCandidate = "other"
    /// Artist and title typed by the user.
    case typed
    /// "Applica alla cartella".
    case folder
    /// A remembered choice ("ricorda questa scelta") applied by the recognizer.
    case alias
}

/// The database form of a `RecognitionState`: four plain columns.
public struct RecognitionRow: Sendable, Equatable {
    public var state: String
    public var score: Double?
    public var source: String?
    public var reason: String?

    public init(state: String, score: Double? = nil, source: String? = nil, reason: String? = nil) {
        self.state = state
        self.score = score
        self.source = source
        self.reason = reason
    }
}

/// Where a track stands in the recognition pipeline.
public enum RecognitionState: Sendable, Equatable {
    /// Imported, recognition has not run yet.
    case pending
    /// Title and artist came from embedded tags.
    case tagged
    /// Recognized with a score at or above the auto-accept threshold (ADR 0021: 0.85).
    case autoAccepted(score: Double, source: String)
    /// Recognized in the 0.5 to 0.85 band: used, but flagged "da verificare".
    case toVerify(score: Double, source: String)
    /// Needs a human: Inbox "Da rivedere".
    case inbox(reason: InboxReason)
    /// The user picked or confirmed the metadata.
    case userConfirmed

    public var kind: RecognitionKind {
        switch self {
        case .pending: return .pending
        case .tagged: return .tagged
        case .autoAccepted: return .autoAccepted
        case .toVerify: return .toVerify
        case .inbox: return .inbox
        case .userConfirmed: return .userConfirmed
        }
    }

    /// The column values for this state. Non-finite scores are stored as 0 (SQLite stores NaN as NULL and the
    /// decoder would reject it).
    public var row: RecognitionRow {
        switch self {
        case .pending, .tagged, .userConfirmed:
            return RecognitionRow(state: kind.rawValue)
        case .autoAccepted(let score, let source), .toVerify(let score, let source):
            let safe: Double = score.isFinite ? score : 0
            return RecognitionRow(state: kind.rawValue, score: safe, source: source)
        case .inbox(let reason):
            return RecognitionRow(state: kind.rawValue, reason: reason.rawValue)
        }
    }

    /// Decodes a stored row. Returns nil for an unknown state or reason, or a missing/non-finite score or source,
    /// so a damaged or future value never traps. Extra columns on the payload-free states are ignored.
    public init?(row: RecognitionRow) {
        guard let kind: RecognitionKind = RecognitionKind(rawValue: row.state) else { return nil }
        switch kind {
        case .pending:
            self = .pending
        case .tagged:
            self = .tagged
        case .userConfirmed:
            self = .userConfirmed
        case .autoAccepted, .toVerify:
            guard let score: Double = row.score, score.isFinite, let source: String = row.source else { return nil }
            self = (kind == .autoAccepted)
                ? RecognitionState.autoAccepted(score: score, source: source)
                : RecognitionState.toVerify(score: score, source: source)
        case .inbox:
            guard let text: String = row.reason, let reason: InboxReason = InboxReason(rawValue: text) else {
                return nil
            }
            self = .inbox(reason: reason)
        }
    }

    /// Convenience over `init?(row:)` for callers holding the four loose values.
    public init?(state: String, score: Double?, source: String?, reason: String?) {
        self.init(row: RecognitionRow(state: state, score: score, source: source, reason: reason))
    }
}
