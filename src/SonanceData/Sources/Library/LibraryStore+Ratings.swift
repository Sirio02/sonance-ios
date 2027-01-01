import Foundation

extension LibraryStore {
    // MARK: - Ratings (slice 5.3a)

    /// Sets the rating of a track and the time of the change (the store's clock; clearing with `.none` writes the
    /// time too). Nothing else of the track changes, `updated_at` included: a like is not a metadata edit. Throws
    /// `LibraryError.notFound` when there is no such track.
    public func setRating(trackID: Int64, _ rating: TrackRating) throws {
        let changed: Int = try run(
            "UPDATE track SET rating = ?, rated_at = ? WHERE id = ?",
            [.integer(Int64(rating.rawValue)), .integer(clock()), .integer(trackID)]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// Every rated track (rating <> 0) with its rating; unrated tracks are absent. Served by the partial index.
    /// A stored value outside -1...1 cannot exist (CHECK), and is skipped rather than trapped on if one ever did.
    public func ratings() throws -> [Int64: TrackRating] {
        let rows: [(Int64, Int64)] = try query(
            "SELECT id, rating FROM track WHERE rating <> 0"
        ) { (row: SQLiteStatement) -> (Int64, Int64) in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            let value: Int64 = reader.integer()
            return (id, value)
        }
        var result: [Int64: TrackRating] = [:]
        for entry: (Int64, Int64) in rows {
            guard let value: Int = Int(exactly: entry.1), let rating: TrackRating = TrackRating(rawValue: value),
                rating != TrackRating.none
            else { continue }
            result[entry.0] = rating
        }
        return result
    }
}
