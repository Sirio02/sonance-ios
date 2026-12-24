# 0048 — Listening history, automatic and manual playlists

Status: **Accepted** (slices 7.0-7.2, 2026-12-23; plan approved by the user). Implements SPEC 10 and criterion 19 #9.

## Decision
1. **A listen** is 30 s or 50% of the track, whichever comes first, of sound really played: `ListenMeter` (SonanceCore) adds up the
   time the motor is on. A jump forward adds nothing, a pause stops the count, time heard twice counts twice. An unknown duration
   uses 30 s only. With the speed of ADR 0050 the seconds are of music, not of the clock; the time stored is the clock's.
2. **A skip** is a track the user left (next, previous, another track) before it was a listen, after at least 2 s of sound. Less than
   2 s is searching, not an opinion: nothing is stored. A pause, a closed app or the end of a short remainder is not a skip.
3. **Written at once.** A listen is stored when it becomes valid, not when the track ends: a killed app does not lose it, and the
   playlists follow within 1 s. When the track is left, the row takes the final time (completion %). Repeat one: every pass is an
   event of its own. The self-test and the demo library store nothing.
4. **Table `play_event`** (migration 13), one row per listen or skip, on the phone only, in the backup with the database. It goes away
   with its track. Nothing before IPA #60 can be recovered.
5. **Automatic playlists** are computed, never stored: pure rules in SonanceCore (`AutoPlaylistRules`) over the track facts and the
   events. A disliked track sinks to the end wherever the list is an opinion, never out of the library.

| Playlist | Criterion | Limit |
|---|---|---|
| `recentlyPlayed` Ascoltati di recente | last listen, newest first | 50 |
| `mostPlayed` Più ascoltati | listens, then newest listen; disliked last | 50 |
| `favorites` Preferiti | liked, newest like first | 500 |
| `thisYear` Dell'anno | listens since 1 January (local time); disliked last | 50 |
| `favoriteArtists` Artisti preferiti | tracks of the 5 artists with the best score above 0, best artist first; disliked last | 50 |
| `recentlyAdded` Appena aggiunti | import time, newest first | 50 |
| `neverPlayed` Mai ascoltati | no listen, newest import first; disliked last | 100 |

   **Artist score** (main artist of the track): each listen +1, each skip −0.5, both halved every 90 days; each liked track +2, each
   disliked one −2, without decay. Within an artist: listens, then newest listen. An event dated in the future does not decay.
6. **Manual playlists** (migration 14): `playlist` and `playlist_item`. A track is in a playlist once: adding it again changes nothing
   and the app says so. Names may repeat. Order is the user's. A deleted track leaves its playlists.
   Unknown tracks in a call are skipped, unknown playlists are an error; an edit that changes nothing does not move `updated_at`.
7. **Cover** of a playlist: a picture from the phone (a file of `Covers/`, prefix `playlist-`, so the backup carries it and the launch clean-up spares it: `playlistCoverFiles()`), else a collage
   of the first four different album covers, else the default disc.
8. **Refresh.** `PlaylistLibrary.shared.revision` (app) grows after a listen, a rating, an edit of a playlist or a library change; the
   open pages read again. It is apart from `LibraryHost.revision`, so a listen does not reload the track lists.

## Contract
```swift
// SonanceCore
public struct TrackFacts: Sendable, Equatable { trackID: Int64, artistID: Int64?, addedAt: Int64, rating: Int, ratedAt: Int64? }
public struct PlayEvent: Sendable, Equatable { trackID: Int64, startedAt: Int64, isListen: Bool }
public enum AutoPlaylist: String, CaseIterable, Sendable, Codable { recentlyPlayed, mostPlayed, favorites, thisYear, favoriteArtists, recentlyAdded, neverPlayed }
public enum AutoPlaylistRules { static func trackIDs(_: AutoPlaylist, tracks: [TrackFacts], events: [PlayEvent], now: Int64, yearStart: Int64) -> [Int64] }

// SonanceData, extension LibraryStore
recordPlay(trackID: Int64, startedAt: Int64, heardMs: Int64, isListen: Bool) throws -> Int64      // the event's id; .notFound
updatePlay(id: Int64, heardMs: Int64) throws                                                       // unknown id: nothing
playEventCounts() throws -> (listens: Int, skips: Int)                                             // Diagnostics
autoPlaylistTracks(_: AutoPlaylist, now: Int64, yearStart: Int64) throws -> [TrackRecord]
autoPlaylistSummaries(now: Int64, yearStart: Int64) throws -> [AutoPlaylistSummary]                // all seven, in case order
struct AutoPlaylistSummary { playlist: AutoPlaylist, trackCount: Int, coverFiles: [String] }       // at most 4, different
struct PlaylistRecord { id, name, coverFile: String?, trackCount: Int, durationMs: Int64, collage: [String], createdAt, updatedAt }
playlists() throws -> [PlaylistRecord]                                                             // newest change first
playlist(id: Int64) throws -> PlaylistRecord?
playlistTracks(id: Int64) throws -> [TrackRecord]                                                  // in the user's order
createPlaylist(name: String, trackIDs: [Int64]) throws -> PlaylistRecord                           // .emptyMetadata
renamePlaylist(id: Int64, name: String) throws
duplicatePlaylist(id: Int64, name: String, coverFile: String?) throws -> PlaylistRecord            // the app copies the file first
deletePlaylist(id: Int64) throws
addToPlaylist(id: Int64, trackIDs: [Int64]) throws -> Int                                          // how many were new
removeFromPlaylist(id: Int64, trackIDs: [Int64]) throws
reorderPlaylist(id: Int64, trackIDs: [Int64]) throws                                               // tracks not listed keep their order, after
setPlaylistCover(id: Int64, fileName: String?) throws
playlistCoverFiles() throws -> [String]                                                            // sorted, no repeats
```

## Consequences
- The collage and the counts are read with the list: no extra table to keep in step.
- The rules read every event: 10,000 tracks and 50,000 events are a few MB inside the store's actor. If the list ever takes longer
  than the 1 s of the criterion, daily totals come first.
- Combinable rules («smart») are not part of this: they are in the backlog.
- No mood playlists (SPEC 10 "Per mood"), decided by the user on 12-24. IPA #61 measured level, brightness and tempo and sorted the
  library in six groups to judge by ear: too complex and subjective. The trial was removed after #61 (code in git: `8f08b4c`).
