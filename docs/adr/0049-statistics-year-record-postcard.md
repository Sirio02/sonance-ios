# ADR 0049 — Statistics, record of the year, postcard

Status: Accepted (2026-12-23, Phase 7 plan approved by the user; ideas I-20 and I-21). Slice 7.3.

## Decision
1. **Everything comes from `play_event`** (ADR 0048), computed at every read, never stored. Time heard counts skips too (it was
   heard); rankings count listens only. The page says from which day the counting starts (slice 7.0): nothing before it is known.
2. **Periods:** last 7 days, this month, this year, always. The app computes the bounds and the buckets in the user's calendar;
   the store only gets milliseconds. A time belongs to the event's `started_at`.
3. **Rankings:** tracks, artists (every credited artist gets the listen), albums. By listens, then time heard, then lower ID. 20 each.
4. **Record of the year:** a disc coloured with the covers of the year's most listened albums (at most 5, each arc as wide as
   its share of the listens), the numbers next to it, the same numbers as text for VoiceOver. Shown from 10 listens in the year.
5. **Postcard:** an image made on the phone (the track's disc, its label, one line of text), handed to the share sheet. Nothing is
   sent by the app itself. The text is also the image's description.

## Contract
```swift
// SonanceData, LibraryStore+Stats.swift
public struct TrackPlays: Sendable, Equatable { let track: TrackRecord; let listens: Int; let heardMs: Int64 }
public struct ArtistPlays: Sendable, Equatable { let artistID: Int64; let name: String; let listens: Int; let heardMs: Int64 }
public struct AlbumPlays: Sendable, Equatable {
    let albumID: Int64; let title: String; let artistName: String?; let coverFile: String?; let palette: PressingPalette?
    let listens: Int; let heardMs: Int64
}
public struct ListeningStats: Sendable, Equatable {
    let listens: Int; let skips: Int; let heardMs: Int64; let distinctTracks: Int
    let tracks: [TrackPlays]; let artists: [ArtistPlays]; let albums: [AlbumPlays]
    let series: [Int64]          // heard ms, one per bucket
}
extension LibraryStore {
    /// Events with from <= started_at < to. `buckets`: ascending starts inside the period; a bucket ends where the next begins.
    public func listeningStats(from: Int64, to: Int64, buckets: [Int64], limit: Int = 20) throws -> ListeningStats
    public func firstPlayAt() throws -> Int64?
}
```
