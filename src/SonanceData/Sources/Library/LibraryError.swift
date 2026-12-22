/// Errors of the library store (ADR 0029).
///
/// None of these carries a title, an artist or a file name: the repo and Diagnostics are public and the values can be
/// real music metadata. SQLite failures are not wrapped: they surface as `SQLiteError` (whose message never carries
/// bound values either).
public enum LibraryError: Error, Sendable, Equatable {
    /// A track with the same content hash is already in the library; nothing was written.
    case duplicate(existingID: Int64)
    /// No row with the given id.
    case notFound
    /// `NewTrack.contentHash` was empty.
    case emptyContentHash
    /// A correction without a title or without an artist; nothing was written.
    case emptyMetadata
    /// A page cursor was made for the other sort order.
    case invalidCursor
    /// `snapshot(to:)` was given a path where a file already exists (ADR 0033 #1); nothing was written.
    case snapshotTargetExists
}
