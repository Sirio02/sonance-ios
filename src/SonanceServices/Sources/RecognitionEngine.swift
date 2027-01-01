import Foundation
import SonanceCore

/// `ParsedName` + file duration → provider calls through the queue → scorer → decision (ADR 0021, ADR 0031 #4), the
/// network half of the probe's main loop. Stateless: the app's coordinator owns the cache, the aliases and the store.
///
/// - No name token: `.review(.noMatch)` without a request.
/// - MusicBrainz: the split-free query (only with a known duration) and one fielded query per split pair, in that
///   order. The first busy answer stops the lookup: `.retryLater`. Every query failed and nothing found: `.retryLater`
///   too (the caller counts attempts).
///   A failed query is one the service refused (403) or did not understand, or an answer that does not read; the faults of a
///   server (500, 502, 503, 504) are busy answers of the queue, here and for iTunes.
/// - iTunes (when enabled), after MusicBrainz: busy while MusicBrainz alone is accepted → decided without the witness;
///   busy while MusicBrainz is not accepted → `.retryLater`; failed → decided without the witness.
public struct RecognitionEngine: Sendable {
    private let config: RecognitionConfig
    private let useITunes: Bool
    private let musicBrainz: MusicBrainzProvider
    private let iTunes: ITunesProvider

    /// `cache` (the app's metadata cache) is shared by the MusicBrainz and iTunes providers.
    public init(
        queue: ProviderQueue,
        config: RecognitionConfig = RecognitionConfig(),
        useITunes: Bool = true,
        cache: (any ResponseCache)? = nil
    ) {
        self.config = config
        self.useITunes = useITunes
        self.musicBrainz = MusicBrainzProvider(queue: queue, config: config, cache: cache)
        self.iTunes = ITunesProvider(queue: queue, config: config, cache: cache)
    }

    public func recognize(
        name: ParsedName,
        durationMs: Int,
        priority: ProviderQueue.Priority
    ) async -> (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) {
        guard !name.tokens.isEmpty else {
            return (.review(.noMatch, candidates: []), .empty, nil)
        }

        var outcomes: [ProviderOutcome] = []
        if durationMs > 0 {
            let splitFree: ProviderOutcome = await musicBrainz.splitFree(
                name: name,
                durationMs: durationMs,
                window: config.durationWindowMs,
                priority: priority
            )
            if case .busy(let retryAfter) = splitFree {
                return (.retryLater(afterSeconds: retryAfter), .empty, nil)
            }
            outcomes.append(splitFree)
        }
        for split in name.splitPairs {
            let fielded: ProviderOutcome = await musicBrainz.fielded(
                split: split,
                fileIsLive: name.isLive,
                priority: priority
            )
            if case .busy(let retryAfter) = fielded {
                return (.retryLater(afterSeconds: retryAfter), .empty, nil)
            }
            outcomes.append(fielded)
        }

        var entries: [CatalogEntry] = []
        var failedCount: Int = 0
        for outcome in outcomes {
            switch outcome {
            case .matches(let found):
                entries.append(contentsOf: found)
            case .failed:
                failedCount += 1
            case .notFound, .busy:
                break
            }
        }
        if failedCount > 0 && failedCount == outcomes.count {
            return (.retryLater(afterSeconds: nil), .empty, nil)
        }

        let scorer: RecognitionScorer = RecognitionScorer(config: config)
        let musicBrainzScored: [ScoredCandidate] = entries.map { (entry: CatalogEntry) -> ScoredCandidate in
            return scorer.score(entry, name: name, fileDurationMs: durationMs)
        }
        let musicBrainzSelection: CandidateSelection = scorer.select(musicBrainzScored)

        var iTunesSelection: CandidateSelection? = nil
        if useITunes {
            let witness: ProviderOutcome = await iTunes.search(name: name, priority: priority)
            switch witness {
            case .matches(let found):
                let scored: [ScoredCandidate] = found.map { (entry: CatalogEntry) -> ScoredCandidate in
                    return scorer.score(entry, name: name, fileDurationMs: durationMs)
                }
                iTunesSelection = scorer.select(scored)
            case .notFound:
                iTunesSelection = .empty
            case .busy(let retryAfter):
                if !scorer.isAccepted(musicBrainzSelection) {
                    return (.retryLater(afterSeconds: retryAfter), musicBrainzSelection, nil)
                }
            case .failed:
                break
            }
        }

        let decision: RecognitionDecision = scorer.decide(musicBrainz: musicBrainzSelection, iTunes: iTunesSelection)
        return (decision, musicBrainzSelection, iTunesSelection)
    }
}
