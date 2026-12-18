import Foundation
import Observation
import SonanceData

/// «Mi piace» and «Non mi piace» (SPEC 10, ADR 0039): the rated track IDs, read once when the library opens and
/// kept in memory, so a like redraws the hearts on screen and never reloads a list. Writes go to the store in
/// order; a failed one puts the old value back. The demo library keeps them in memory only.
@MainActor
@Observable
final class TrackRatings {
    static let shared: TrackRatings = TrackRatings()

    /// Writes one rating (-1, 0, 1) to the library.
    typealias Writer = @Sendable (_ trackID: Int64, _ value: Int) async throws -> Void

    private(set) var liked: Set<Int64> = []
    private(set) var disliked: Set<Int64> = []
    /// Called after a change by the user (lock screen state).
    @ObservationIgnored var onChange: ((Int64) -> Void)?
    @ObservationIgnored private var writer: Writer?
    /// The last write: the next one waits for it.
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    /// Tracks rated before the library answered: what was read does not replace them.
    @ObservationIgnored private var touched: Set<Int64> = []

    init(writer: Writer? = nil) {
        self.writer = writer
    }

    /// The library is open: reads the stored ratings.
    func storeOpened(_ store: LibraryStore) async {
        guard LibraryDemo.mode == nil else { return }
        writer = { (trackID: Int64, value: Int) in
            try await store.setRating(trackID: trackID, TrackRating(rawValue: value) ?? TrackRating.none)
        }
        do {
            let stored: [Int64: TrackRating] = try await store.ratings()
            for (trackID, rating) in stored where !touched.contains(trackID) {
                set(rating.rawValue, for: trackID)
            }
            DiagLog.log("ratings: liked \(liked.count) · disliked \(disliked.count)")
        } catch {
            DiagLog.log("ratings: read FAILED (\((error as NSError).code))")
        }
    }

    func isLiked(_ trackID: Int64) -> Bool { liked.contains(trackID) }
    func isDisliked(_ trackID: Int64) -> Bool { disliked.contains(trackID) }

    /// «Mi piace» on, or off when it already was.
    func toggleLike(_ trackID: Int64) { rate(trackID, isLiked(trackID) ? 0 : 1) }

    /// «Non mi piace» on, or off when it already was.
    func toggleDislike(_ trackID: Int64) { rate(trackID, isDisliked(trackID) ? 0 : -1) }

    private func value(of trackID: Int64) -> Int {
        isLiked(trackID) ? 1 : (isDisliked(trackID) ? -1 : 0)
    }

    private func set(_ value: Int, for trackID: Int64) {
        if value == 1 { liked.insert(trackID) } else if liked.contains(trackID) { liked.remove(trackID) }
        if value == -1 { disliked.insert(trackID) } else if disliked.contains(trackID) { disliked.remove(trackID) }
    }

    private func rate(_ trackID: Int64, _ value: Int) {
        let old: Int = self.value(of: trackID)
        guard value != old else { return }
        touched.insert(trackID)
        set(value, for: trackID)
        onChange?(trackID)
        guard LibraryDemo.mode == nil else { return }
        let previous: Task<Void, Never>? = lastWrite
        lastWrite = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                guard let writer: Writer = self.writer else { throw CocoaError(.fileNoSuchFile) }
                try await writer(trackID, value)
            } catch {
                DiagLog.log("ratings: write FAILED (\((error as NSError).code))")
                // Only if the user has not changed it again meanwhile.
                guard self.value(of: trackID) == value else { return }
                self.set(old, for: trackID)
                self.onChange?(trackID)
            }
        }
    }

    /// Waits for the writes asked for so far (tests).
    func settle() async { await lastWrite?.value }
}
