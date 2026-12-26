import Foundation
import Observation
import SonanceCore
import SonanceData

/// «Mi piace» and «Non mi piace» (SPEC 10, ADR 0039): the rated track IDs, read once when the library opens and
/// kept in memory, so a like redraws the hearts on screen and never reloads a list. Writes go to the store in
/// order; a failed one puts the stored value back. The demo library keeps them in memory only.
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
    /// Ratings known to be in the library (absent = 0): what a failed write goes back to.
    @ObservationIgnored private var saved: [Int64: Int] = [:]
    /// Changes asked for per track this session: tells a newer tap from the one whose write failed.
    @ObservationIgnored private var changes: [Int64: Int] = [:]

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
            for (trackID, rating) in stored {
                if saved[trackID] == nil { saved[trackID] = rating.rawValue }
                // Rated by the user before the library answered: the newer choice stays.
                if changes[trackID] == nil { set(rating.rawValue, for: trackID) }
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

    /// These tracks left the library; a new one may take the ID.
    func forget(_ trackIDs: Set<Int64>) {
        if !liked.isDisjoint(with: trackIDs) { liked.subtract(trackIDs) }
        if !disliked.isDisjoint(with: trackIDs) { disliked.subtract(trackIDs) }
        for trackID: Int64 in trackIDs {
            saved[trackID] = nil
            // Not back to 0: a write on its way must not take a rating of the next track with this ID for its own.
            if let change: Int = changes[trackID] { changes[trackID] = change + 1 }
        }
    }

    private func value(of trackID: Int64) -> Int {
        isLiked(trackID) ? 1 : (isDisliked(trackID) ? -1 : 0)
    }

    private func set(_ value: Int, for trackID: Int64) {
        if value == 1 { liked.insert(trackID) } else if liked.contains(trackID) { liked.remove(trackID) }
        if value == -1 { disliked.insert(trackID) } else if disliked.contains(trackID) { disliked.remove(trackID) }
    }

    private func rate(_ trackID: Int64, _ value: Int) {
        guard !GuestTrack.isGuest(trackID), value != self.value(of: trackID) else { return }
        let change: Int = changes[trackID, default: 0] + 1
        changes[trackID] = change
        set(value, for: trackID)
        onChange?(trackID)
        guard LibraryDemo.mode == nil else {
            PlaylistLibrary.shared.noteChange()
            return
        }
        let previous: Task<Void, Never>? = lastWrite
        lastWrite = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                guard let writer: Writer = self.writer else { throw CocoaError(.fileNoSuchFile) }
                try await writer(trackID, value)
                self.saved[trackID] = value
                PlaylistLibrary.shared.noteChange()  // «Preferiti» and the lists that are an opinion
            } catch {
                DiagLog.log("ratings: write FAILED (\((error as NSError).code))")
                // Only if the user has not changed it again meanwhile (that change has its own write).
                guard self.changes[trackID] == change else { return }
                self.set(self.saved[trackID] ?? 0, for: trackID)
                self.onChange?(trackID)
            }
        }
    }

    /// Waits for the writes asked for so far (tests).
    func settle() async { await lastWrite?.value }
}
