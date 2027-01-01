// Shared value types of the recognition pipeline (ADR 0021, ADR 0031). Pure Swift, no Foundation: the parser and
// the scorer (`NameParser`, `RecognitionScorer`) produce and consume them, `SonanceServices` fills `CatalogEntry`
// from MusicBrainz / iTunes responses, the app stores `RecognitionDecision`. Nothing here carries a file path.

/// Which catalog a candidate came from. `rawValue` is stored (`track.rec_source`, `recognition_candidate.source`).
public enum CatalogSource: String, Sendable, Equatable, Hashable, CaseIterable {
    /// MusicBrainz, split-free query (all name tokens on both fields, duration window).
    case musicBrainzSplitFree = "mb_s"
    /// MusicBrainz, fielded query ("artist - title" split pair).
    case musicBrainzFielded = "mb_f"
    /// iTunes Search: a matching witness only (no artwork, nothing shown from it but title and artist).
    case iTunes = "it"
    /// MusicBrainz, identifier query (recording ID or ISRC from the tags, ADR 0034 #5).
    case musicBrainzIdentifier = "mb_id"

    public var isMusicBrainz: Bool { return self != .iTunes }
}

/// What the file name says, after cleaning (SPEC 9.2 `ParsedName`, probe `Get-CleanName` / `Get-NameTokens`).
public struct ParsedName: Sendable, Equatable {
    /// The cleaned name with its " - " separators kept (noise brackets removed, feat brackets unwrapped, producer
    /// credits removed, `_` as space, leading track number and trailing "(n)" removed).
    public var cleaned: String
    /// Folded name tokens without noise tokens (the claim targets of the scorer).
    public var tokens: [String]
    /// "live" or "unplugged" among the tokens.
    public var isLive: Bool
    /// Version words found in the name (live, remix, acoustic, remastered...), folded, in order.
    public var versions: [String]
    /// "artist - title" candidates from the " - " separators: (parts[0], rest) and, with 3+ parts, (parts[1], rest).
    public var splitPairs: [NameSplit]
    /// A provisional display artist/title before any lookup (first split pair, or the whole name as title).
    public var provisional: NameSplit
    /// Key of the name for "ricorda questa scelta" (`SearchKey` of a cleaning that keeps the whole text of version
    /// brackets, so two remixers are two keys). Aliases are saved under it.
    public var aliasKey: String
    /// The key the cleaning before slice 4.5b gave: aliases saved then are still found under it.
    public var legacyAliasKey: String

    /// The keys to look an alias up with: `aliasKey`, then `legacyAliasKey` when it differs. Empty keys are left out.
    public var aliasLookupKeys: [String] {
        var keys: [String] = []
        if !aliasKey.isEmpty { keys.append(aliasKey) }
        if !legacyAliasKey.isEmpty && legacyAliasKey != aliasKey { keys.append(legacyAliasKey) }
        return keys
    }

    public init(
        cleaned: String,
        tokens: [String],
        isLive: Bool,
        versions: [String],
        splitPairs: [NameSplit],
        provisional: NameSplit,
        aliasKey: String = "",
        legacyAliasKey: String = ""
    ) {
        self.cleaned = cleaned
        self.tokens = tokens
        self.isLive = isLive
        self.versions = versions
        self.splitPairs = splitPairs
        self.provisional = provisional
        self.aliasKey = aliasKey
        self.legacyAliasKey = legacyAliasKey
    }
}

/// One "artist - title" reading of a name. `artist` is empty when the name has no separator.
public struct NameSplit: Sendable, Equatable, Hashable {
    public var artist: String
    public var title: String

    public init(artist: String, title: String) {
        self.artist = artist
        self.title = title
    }
}

/// One release a MusicBrainz recording appears on (ADR 0034 #5: the tag album is matched against them).
public struct CatalogRelease: Sendable, Equatable {
    public var title: String
    public var releaseGroupID: String?
    /// The release's album artist when it differs from the recording's primary artist, nil otherwise.
    public var albumArtist: String?
    public var year: Int?

    public init(title: String, releaseGroupID: String? = nil, albumArtist: String? = nil, year: Int? = nil) {
        self.title = title
        self.releaseGroupID = releaseGroupID
        self.albumArtist = albumArtist
        self.year = year
    }
}

/// One recording a catalog returned, before scoring.
public struct CatalogEntry: Sendable, Equatable {
    public var source: CatalogSource
    public var title: String
    /// The first credited artist as credited.
    public var primaryArtist: String
    /// Spellings of the primary artist to try (credited name, artist name, aliases), first = `primaryArtist`.
    public var artistVariants: [String]
    /// Every credited artist name (featured ones included), in credit order.
    public var allArtists: [String]
    /// Those of `allArtists` that MusicBrainz credits after a "feat." (ADR 0066 #3). The scorer does not read it.
    public var guests: [String]
    /// Length in milliseconds, nil when unknown.
    public var lengthMs: Int?
    /// Release-type prior (probe `Get-MbPrior`; 1.0 for an official album/single/EP, lower for live, compilation,
    /// unofficial; iTunes 1.0 or 0.8 on a live mismatch). The scorer applies the version-word penalty itself.
    public var prior: Double
    /// Album title of the release used for the prior (display and album grouping), nil when unknown.
    public var albumTitle: String?
    /// MusicBrainz recording ID (nil for iTunes).
    public var recordingID: String?
    /// MusicBrainz release-group ID of that release (the Cover Art Archive key), nil when unknown.
    public var releaseGroupID: String?
    /// The release's album artist when it differs from the primary artist ("Various Artists"), nil otherwise.
    public var albumArtist: String?
    /// Release year when known.
    public var year: Int?
    /// Every release of a MusicBrainz recording, in answer order (empty for iTunes).
    public var releases: [CatalogRelease]

    public init(
        source: CatalogSource,
        title: String,
        primaryArtist: String,
        artistVariants: [String],
        allArtists: [String],
        lengthMs: Int?,
        prior: Double,
        albumTitle: String? = nil,
        recordingID: String? = nil,
        releaseGroupID: String? = nil,
        albumArtist: String? = nil,
        year: Int? = nil,
        releases: [CatalogRelease] = [],
        guests: [String] = []
    ) {
        self.source = source
        self.title = title
        self.primaryArtist = primaryArtist
        self.artistVariants = artistVariants
        self.allArtists = allArtists
        self.guests = guests
        self.lengthMs = lengthMs
        self.prior = prior
        self.albumTitle = albumTitle
        self.recordingID = recordingID
        self.releaseGroupID = releaseGroupID
        self.albumArtist = albumArtist
        self.year = year
        self.releases = releases
    }
}

/// A catalog entry with its score and the factors behind it (Diagnostics and tests read the factors).
public struct ScoredCandidate: Sendable, Equatable {
    public var entry: CatalogEntry
    /// covT × covA × (0.5 + 0.5 × explained) × durationFactor × prior, rounded to 3 decimals.
    public var score: Double
    public var titleCoverage: Double
    public var artistCoverage: Double
    public var explained: Double
    public var durationFactor: Double
    /// The prior after the version-word penalty.
    public var prior: Double
    /// Folded "main title|primary artist": candidates with the same key are the same song.
    public var songKey: String

    public init(
        entry: CatalogEntry,
        score: Double,
        titleCoverage: Double,
        artistCoverage: Double,
        explained: Double,
        durationFactor: Double,
        prior: Double,
        songKey: String
    ) {
        self.entry = entry
        self.score = score
        self.titleCoverage = titleCoverage
        self.artistCoverage = artistCoverage
        self.explained = explained
        self.durationFactor = durationFactor
        self.prior = prior
        self.songKey = songKey
    }
}

/// The best candidate of one catalog and its margin over the best candidate of a different song (probe
/// `Select-Best`). `margin` equals the best score when there is no rival.
public struct CandidateSelection: Sendable, Equatable {
    public var best: ScoredCandidate?
    public var margin: Double
    /// Every candidate, best first (the review UI shows the top few).
    public var ranked: [ScoredCandidate]

    public init(best: ScoredCandidate?, margin: Double, ranked: [ScoredCandidate]) {
        self.best = best
        self.margin = margin
        self.ranked = ranked
    }

    public static let empty: CandidateSelection = CandidateSelection(best: nil, margin: 0, ranked: [])
}

/// What a provider answered for one query (ADR 0012). Busy is never "not found": the track stays pending.
public enum ProviderOutcome: Sendable, Equatable {
    case matches([CatalogEntry])
    case notFound
    /// Load shedding, rate limit or offline. `retryAfterSeconds` from the `Retry-After` header when present.
    case busy(retryAfterSeconds: Double?)
    /// A malformed answer or a non-retryable HTTP status: counted, the track is retried at a later launch.
    case failed
}

/// The verdict for one track (ADR 0031 #2).
public enum RecognitionDecision: Sendable, Equatable {
    /// Accepted with score >= `RecognitionConfig.verifyBand` (`autoAccepted`).
    case accepted(ScoredCandidate, alternatives: [ScoredCandidate])
    /// Accepted below the verify band (`toVerify`): used, flagged "da verificare".
    case toVerify(ScoredCandidate, alternatives: [ScoredCandidate])
    /// Not accepted: Inbox "Da rivedere" with the reason and the best candidates found.
    case review(InboxReason, candidates: [ScoredCandidate])
    /// A provider was busy or offline before a verdict was possible: try again later.
    case retryLater(afterSeconds: Double?)
}

/// Every tunable value of the scorer and the pipeline (probe defaults, ADR 0021). Tuning waits for the real corpus.
public struct RecognitionConfig: Sendable, Equatable {
    /// Minimum score for acceptance.
    public var threshold: Double = 0.6
    /// Minimum lead over the best candidate of a different song.
    public var margin: Double = 0.1
    /// Accepted at or above this: `autoAccepted`; below: `toVerify` (SPEC 9.2 band).
    public var verifyBand: Double = 0.85
    /// MusicBrainz split-free query: duration window around the file length, milliseconds.
    public var durationWindowMs: Int = 5000
    /// Candidates kept for the review UI.
    public var keptCandidates: Int = 5
    /// Tokens dropped from names and bracket contents (probe `$NoiseTokens`).
    public var noiseTokens: Set<String>
    /// Version words kept as attributes (probe `$VersionTokens`).
    public var versionTokens: Set<String>

    public init() {
        self.noiseTokens = RecognitionConfig.defaultNoiseTokens
        self.versionTokens = RecognitionConfig.defaultVersionTokens
    }

    public static let defaultVersionTokens: Set<String> = [
        "live", "remix", "rmx", "mix", "cover", "unplugged", "acoustic", "acustica", "remastered", "remaster",
        "edit", "version", "versione", "demo", "instrumental", "strumentale",
    ]

    /// The probe's `$NoiseTokens` (S0.6 corpus) plus "vevo", "mv" and "performance" (slice 4.5b, download tags). SPEC 9.2
    /// noise ("[320kbps]", URLs, "(Official Video)") is handled by `NameParser` rules on top of this list.
    public static let defaultNoiseTokens: Set<String> = [
        "visual", "video", "videoclip", "official", "officiel", "ufficiale", "clip", "lyrics", "lyric", "testo",
        "audio", "hd", "hq", "4k", "amazon", "original", "sanremo", "feat", "ft", "featuring", "vevo", "mv",
        "performance",
    ]
}
