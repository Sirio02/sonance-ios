import Foundation
import SonanceCore

/// What a tagged track brings to its lookup (ADR 0034 #5). Local only, never logged.
public struct EnrichmentRequest: Sendable, Equatable {
    public var title: String
    public var artist: String
    /// The track's album title (from the tags), nil when it has none.
    public var albumTitle: String?
    /// 0 when unknown.
    public var durationMs: Int
    public var recordingMBID: String?
    public var isrc: String?

    public init(
        title: String, artist: String, albumTitle: String? = nil, durationMs: Int = 0, recordingMBID: String? = nil,
        isrc: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.durationMs = durationMs
        self.recordingMBID = recordingMBID
        self.isrc = isrc
    }
}

/// What the lookup found: the recording and, when one fits, its release (album data and release group).
public struct EnrichmentMatch: Sendable, Equatable {
    public var recordingMBID: String?
    public var release: EnrichmentRelease?

    public init(recordingMBID: String?, release: EnrichmentRelease?) {
        self.recordingMBID = recordingMBID
        self.release = release
    }
}

public enum EnrichmentResult: Sendable, Equatable {
    case found(EnrichmentMatch)
    /// Nothing sure: the track keeps what it has.
    case notFound
    /// A provider was busy (or every query failed): try again later.
    case retryLater(afterSeconds: Double?)
}

/// The lookup of a tagged track for its album and cover (ADR 0034 #5), MusicBrainz only, through the one queue:
/// 1. a recording ID from the tags: `rid:` search, trusted;
/// 2. else (or when that ID is unknown) the ISRC and the fielded "artist - title" search, scored together with the
///    name "artist - title" and the duration; only an ADR 0021 automatic accept (verify band, margin) is used.
/// The first busy answer stops the lookup (`.retryLater`).
public struct EnrichmentEngine: Sendable {
    private let config: RecognitionConfig
    private let musicBrainz: MusicBrainzProvider

    public init(queue: ProviderQueue, config: RecognitionConfig = RecognitionConfig(), cache: (any ResponseCache)? = nil) {
        self.config = config
        self.musicBrainz = MusicBrainzProvider(queue: queue, config: config, cache: cache)
    }

    public func enrich(_ request: EnrichmentRequest, priority: ProviderQueue.Priority) async -> EnrichmentResult {
        if let id: String = request.recordingMBID {
            switch await musicBrainz.byRecordingID(id, priority: priority) {
            case .busy(let retryAfter):
                return .retryLater(afterSeconds: retryAfter)
            case .matches(let entries):
                let wanted: String = id.lowercased()
                let entry: CatalogEntry? = entries.first(where: { (candidate: CatalogEntry) -> Bool in
                    return candidate.recordingID?.lowercased() == wanted
                })
                if let found: CatalogEntry = entry {
                    return .found(match(found, request))
                }
            case .notFound, .failed:
                break  // an unknown or unreadable ID: the other evidence decides
            }
        }

        let name: ParsedName = NameParser(config: config).parse(
            EnrichmentRules.scoringName(title: request.title, artist: request.artist))
        var outcomes: [ProviderOutcome] = []
        if let isrc: String = request.isrc {
            let answer: ProviderOutcome = await musicBrainz.byISRC(isrc, priority: priority)
            if case .busy(let retryAfter) = answer { return .retryLater(afterSeconds: retryAfter) }
            outcomes.append(answer)
        }
        let split: NameSplit = NameSplit(artist: request.artist, title: request.title)
        let fielded: ProviderOutcome = await musicBrainz.fielded(split: split, fileIsLive: name.isLive, priority: priority)
        if case .busy(let retryAfter) = fielded { return .retryLater(afterSeconds: retryAfter) }
        outcomes.append(fielded)

        var entries: [CatalogEntry] = []
        var failed: Int = 0
        for outcome: ProviderOutcome in outcomes {
            switch outcome {
            case .matches(let found): entries.append(contentsOf: found)
            case .failed: failed += 1
            case .notFound, .busy: break
            }
        }
        if failed > 0 && failed == outcomes.count { return .retryLater(afterSeconds: nil) }
        if entries.isEmpty || name.tokens.isEmpty { return .notFound }

        let scorer: RecognitionScorer = RecognitionScorer(config: config)
        let scored: [ScoredCandidate] = entries.map { (entry: CatalogEntry) -> ScoredCandidate in
            return scorer.score(entry, name: name, fileDurationMs: request.durationMs)
        }
        guard case .accepted(let best, _) = scorer.decide(musicBrainz: scorer.select(scored), iTunes: nil) else {
            return .notFound
        }
        return .found(match(best.entry, request))
    }

    private func match(_ entry: CatalogEntry, _ request: EnrichmentRequest) -> EnrichmentMatch {
        return EnrichmentMatch(
            recordingMBID: entry.recordingID, release: EnrichmentRules.release(for: entry, tagAlbum: request.albumTitle))
    }
}
