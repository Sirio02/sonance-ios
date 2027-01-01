import Foundation
import Observation
import SonanceCore
import SonanceData
import SonanceServices

/// "Cerca di nuovo" (ADR 0066 #7): the catalogues asked with the words of a form, not with the name of the file. It writes
/// nothing: what comes back are proposals. The requests go through the one `ProviderQueue`, before the background ones.
struct TrackLookup: Sendable {
    let store: LibraryStore
    let queue: ProviderQueue

    enum Answer: Sendable, Equatable {
        /// Best first.
        case found([StoredCandidate])
        case nothing
        /// Busy or offline.
        case later
    }

    /// What a form asks for.
    struct Words: Sendable, Equatable {
        var title: String
        /// The main artist.
        var artist: String
        var version: String?
        var durationMs: Int?

        /// The catalogues are asked for a title by somebody: one alone finds everything and nothing.
        var isEnough: Bool { return !SearchKey.make(title).isEmpty && !SearchKey.make(artist).isEmpty }
    }

    func ask(_ words: Words) async -> Answer {
        let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
        guard settings.canRecognize else { return .later }
        guard words.isEnough else { return .nothing }
        let name: ParsedName = TrackLookup.name(of: words)
        let config: RecognitionConfig = RecognitionConfig()
        let engine: RecognitionEngine = RecognitionEngine(
            queue: queue, config: config, useITunes: settings.useITunes, cache: StoreResponseCache(store: store))
        let result: (decision: RecognitionDecision, musicBrainz: CandidateSelection, iTunes: CandidateSelection?) =
            await engine.recognize(name: name, durationMs: words.durationMs ?? 0, priority: .visible)
        let scored: [ScoredCandidate]
        switch result.decision {
        case .accepted(let best, let alternatives), .toVerify(let best, let alternatives): scored = [best] + alternatives
        case .review(_, let candidates): scored = candidates
        case .retryLater:
            // iTunes is only a witness: what MusicBrainz said is shown without it.
            scored = result.musicBrainz.ranked
            if scored.isEmpty { return .later }
        }
        let found: [StoredCandidate] = scored.prefix(config.keptCandidates).enumerated().map {
            (pair: (offset: Int, element: ScoredCandidate)) -> StoredCandidate in
            StoredCandidate(pair.element, rank: pair.offset)
        }
        return found.isEmpty ? .nothing : .found(found)
    }

    /// The front cover of a proposal, only to look at it: nothing is stored.
    func cover(releaseGroup: String) async -> Data? {
        guard RecognitionSettings.current().useCoverArt else { return nil }
        let outcome: CoverOutcome = await CoverArtProvider(queue: queue).frontCover(
            releaseGroupID: releaseGroup, priority: .visible)
        guard case .image(let data) = outcome else { return nil }
        return data
    }

    /// The words as the scorer wants them. Not the joined "artist - title" of a file name: the parser would take "883 - " for
    /// a track number, and a " - " inside the title for another way to split it.
    static func name(of words: Words) -> ParsedName {
        let artist: String = words.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed: String = words.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var title: String = GuestBracket.split(typed)?.title ?? typed
        if let version: String = VersionLabel.shown(title: title, version: words.version) { title += " (\(version))" }
        var name: ParsedName = NameParser().parse(title)
        name.cleaned = "\(artist) - \(name.cleaned)"
        name.tokens = NameFold.tokens(artist) + name.tokens
        name.splitPairs = [NameSplit(artist: artist, title: title)]
        name.provisional = NameSplit(artist: artist, title: title)
        return name
    }
}

/// The lookup of one form: "Modifica dati" and "Da rivedere".
@MainActor
@Observable
final class TrackLookupModel {
    enum Phase: Equatable {
        case idle
        case searching
        case found([StoredCandidate])
        case nothing
        case later
    }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private let ask: @MainActor (TrackLookup.Words) async -> TrackLookup.Answer
    @ObservationIgnored private var task: Task<Void, Never>? = nil

    init(ask: @escaping @MainActor (TrackLookup.Words) async -> TrackLookup.Answer = TrackLookupModel.live) {
        self.ask = ask
    }

    var proposals: [StoredCandidate] {
        guard case .found(let found) = phase else { return [] }
        return found
    }

    /// The last words win: an answer to older ones is dropped.
    func search(_ words: TrackLookup.Words) {
        task?.cancel()
        phase = .searching
        task = Task { [weak self, ask] in
            let answer: TrackLookup.Answer = await ask(words)
            guard !Task.isCancelled, let self else { return }
            switch answer {
            case .found(let found): self.phase = .found(found)
            case .nothing: self.phase = .nothing
            case .later: self.phase = .later
            }
        }
    }

    /// The page goes away, or a proposal was taken.
    func clear() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    static func live(_ words: TrackLookup.Words) async -> TrackLookup.Answer {
        if LibraryDemo.mode != nil || ReviewModel.shared.isDemo { return demo(words) }
        guard !RestoreGate.isPending, let lookup: TrackLookup = RecognitionCoordinator.shared.lookup else { return .later }
        return await lookup.ask(words)
    }

    /// Invented, for the UI tests.
    private static func demo(_ words: TrackLookup.Words) -> TrackLookup.Answer {
        return .found([
            StoredCandidate(
                rank: 0, source: CatalogSource.musicBrainzFielded.rawValue, title: words.title, artist: words.artist,
                allArtists: [words.artist, "Coro dei Prati"], album: "Acque ferme", year: 2011, lengthMs: words.durationMs,
                score: 0.93, guests: ["Coro dei Prati"]),
            StoredCandidate(
                rank: 1, source: CatalogSource.musicBrainzFielded.rawValue, title: words.title + " (dal vivo)", artist: words.artist,
                allArtists: [words.artist], album: "Raccolta immaginaria", year: 2015, lengthMs: 198_000, score: 0.61),
        ])
    }
}
