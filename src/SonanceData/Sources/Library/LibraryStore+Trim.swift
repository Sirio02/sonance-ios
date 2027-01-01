import Foundation
import SonanceCore

extension LibraryStore {
    // MARK: - Cut (slice 10.6b, ADR 0064)

    /// Sets where a track begins and ends; `.whole` takes the cut away. Nothing else of the track changes, `updated_at`
    /// included: that time makes the app ask the online sources again (artist photo, tracklist, lyrics), and a cut tells
    /// them nothing new. Throws `LibraryError.notFound` when there is no such track.
    public func setTrim(trackID: Int64, _ trim: TrackTrim) throws {
        let changed: Int = try run(
            "UPDATE track SET trim_start_ms = ?, trim_end_ms = ? WHERE id = ?",
            [.optionalInt(trim.startMs), .optionalInt(trim.endMs), .integer(trackID)]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// `TrackTrim.playedMs` in SQL, over a track `t`; NULL when the file's length is unknown. The two must agree.
    static let playedMsSQL: String = """
        CASE WHEN min(COALESCE(t.trim_end_ms, t.duration_ms), t.duration_ms) > COALESCE(t.trim_start_ms, 0) \
        THEN min(COALESCE(t.trim_end_ms, t.duration_ms), t.duration_ms) - COALESCE(t.trim_start_ms, 0) \
        ELSE t.duration_ms END
        """
}
