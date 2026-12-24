import Foundation
import SonanceCore
import SonanceData
import SonanceServices

/// What the pages of "Scopri" ask for. A protocol so that the tests and the demo answer without a network.
@MainActor
protocol DiscoverSource: AnyObject {
    /// - Parameter isPreparation: for the next taps, not for the user who waits: any other request stops it
    ///   (`.retryLater`).
    func draw(
        genre: DiscoverGenre?, limit: Int, seen: Set<String>, isPreparation: Bool
    ) async -> DiscoverOutcome<[DiscoverSummary]>
    func search(text: String, page: Int) async -> DiscoverOutcome<DiscoverResults>
    func record(id: String) async -> DiscoverOutcome<DiscoverRecord>
}

/// The only door to `DiscoverProvider` (slice 8.1, ADR 0051), with the recognizer's provider queue and cache. Switched
/// off, or during a restore, nothing is asked. Logs carry counts and outcomes only: never a title, a text or an ID.
@MainActor
final class DiscoverCatalog: DiscoverSource {
    static let shared: DiscoverCatalog = DiscoverCatalog()

    private var provider: DiscoverProvider? = nil
    /// The queue sends one request at a time to a site: a slow preparation would keep the user waiting behind it.
    private var preparation: Task<DiscoverOutcome<[DiscoverSummary]>, Never>? = nil

    /// Called once, when the library is open.
    func configure(store: LibraryStore, queue: ProviderQueue) {
        provider = DiscoverProvider(queue: queue, cache: StoreResponseCache(store: store))
    }

    /// nil when nothing may be asked now.
    private var allowed: DiscoverProvider? {
        guard RecognitionSettings.current().useDiscover, !RestoreGate.isPending else { return nil }
        return provider
    }

    func draw(
        genre: DiscoverGenre?, limit: Int, seen: Set<String>, isPreparation: Bool
    ) async -> DiscoverOutcome<[DiscoverSummary]> {
        preparation?.cancel()
        guard let provider: DiscoverProvider = allowed else { return .retryLater }
        let year: Int = Calendar(identifier: .gregorian).component(.year, from: Date())
        let work: Task<DiscoverOutcome<[DiscoverSummary]>, Never> = Task {
            await provider.draw(
                genre: genre, limit: limit, seen: seen, currentYear: year,
                priority: isPreparation ? .background : .visible)
        }
        preparation = isPreparation ? work : nil
        let outcome: DiscoverOutcome<[DiscoverSummary]> = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        switch outcome {
        case .found(let records): DiagLog.log("discover: draw found=\(records.count)")
        case .notFound: DiagLog.log("discover: draw nothing")
        case .retryLater: DiagLog.log("discover: draw later")
        }
        return outcome
    }

    func search(text: String, page: Int) async -> DiscoverOutcome<DiscoverResults> {
        preparation?.cancel()
        guard let provider: DiscoverProvider = allowed else { return .retryLater }
        let outcome: DiscoverOutcome<DiscoverResults> = await DiscoverCatalog.search(text, page: page, with: provider)
        switch outcome {
        case .found(let results): DiagLog.log("discover: search page=\(page) found=\(results.records.count)")
        case .notFound: DiagLog.log("discover: search nothing")
        case .retryLater: DiagLog.log("discover: search later")
        }
        return outcome
    }

    /// The Italian name of a shelf ("Sperimentale") means the genre: the labels write "experimental".
    private static func search(
        _ text: String, page: Int, with provider: DiscoverProvider
    ) async -> DiscoverOutcome<DiscoverResults> {
        if let genre: DiscoverGenre = DiscoverText.genre(named: text) {
            return await provider.search(text: "", genre: genre, page: page)
        }
        return await provider.search(text: text, page: page)
    }

    func record(id: String) async -> DiscoverOutcome<DiscoverRecord> {
        preparation?.cancel()
        guard let provider: DiscoverProvider = allowed else { return .retryLater }
        let outcome: DiscoverOutcome<DiscoverRecord> = await provider.record(id: id)
        switch outcome {
        case .found(let record): DiagLog.log("discover: record tracks=\(record.tracks.count)")
        case .notFound: DiagLog.log("discover: record gone")
        case .retryLater: DiagLog.log("discover: record later")
        }
        return outcome
    }
}
