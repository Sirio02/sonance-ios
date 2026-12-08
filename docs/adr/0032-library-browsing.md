# ADR 0032 — Library browsing: Home, Libreria, search (slice 4.4)

Status: Accepted (2026-12-08, slice 4.4; Phase 4 plan approved 12-06)

## Context
SPEC 6 asks for Home (track list with A–Z index and sorting, "Riproduci in shuffle", import, *Appena aggiunti*,
"Da rivedere", global search) and Libreria (Brani | Album | Artisti | Playlist). Slices 4.0-4.3 store tracks,
albums, artists, palettes and Cover Art Archive covers; Home still shows 500 synthetic rows and Libreria is a
placeholder. The product player is Phase 5; the player around the disc is still the spike player. SPEC 12: lists
fluid with 10,000 tracks, ≤ ~200 MB, thumbnails through ImageIO with a cache.

## Decisions
1. **Scope.** In: Home, Libreria (Brani, Album, Artisti; Playlist shows "in arrivo"), album and artist pages,
   search, cover thumbnails, embedded covers saved at import, a minimal play bridge. Out (later phases): favourites
   and Playlist (Phase 7, SPEC 10), *Riprendi* and the queue UI (Phase 5), album tracklists with missing tracks
   disabled and artist images (Phase 6).
2. **Track list in memory.** The list model pages the store (first page 200 rows, then the rest in 2,000-row pages
   off the main actor) into light `TrackRow` values (~0.5 KB each: 10,000 rows ≈ 5 MB). The A–Z index, jumps and
   VoiceOver rotor work on that array; SwiftUI `List` renders lazily. A library change (import batch, recognition,
   review edit) bumps `LibraryHost.revision`; visible models reload. Recognition bumps are coalesced to at most one
   every 5 s (it changes ~1 track a second).
3. **Sorts:** title (`title_key`), artist (new `track.artist_key` = `SearchKey` of the first credited artist,
   migration 4, kept by the store on every write; tracks with no artist sort last), recently added. A–Z index:
   letters A–Z by the first character of the sort key, "#" for the rest.
4. **Search:** one field (`.searchable`) on Home and Libreria; results in three sections: Brani (existing FTS5
   search), Album and Artisti (`title_key` / `name_key` containing the folded query, small tables). Typed queries
   are debounced 150 ms; a newer query cancels the older one.
5. **Covers.** An embedded cover is saved once per album at import as `Covers/<album id>-<6-byte hash>-e.jpg` (the hash keeps a reused album id
   from showing a cached old cover; unreferenced files are pruned at launch) (longest side 600
   px, JPEG 0.85, ImageIO, excluded from backup) when the album has no cover; Cover Art Archive covers keep their
   `<release group>.jpg` name. Thumbnails are decoded with ImageIO at the displayed pixel size, off the main actor,
   and kept in an `NSCache` (cost = bytes, ~24 MB). No cover: a pressed blank disc drawn in the album palette
   (or the theme's neutral) — the brand's vinyl instead of a grey square.
6. **Play bridge (until Phase 5).** Tapping a track loads the visible list from that track into the existing engine
   (`PlaybackEngine.load(_:startIndex:)`, which opens every file on the main actor: so at most 12 files from the
   tapped row, missing files skipped, the tapped track alone if the window fails) and plays; "Riproduci in shuffle"
   loads 12 random tracks. Now Playing follows the track (one check scheduled at the end of each track). No queue
   UI, no persistence.
7. **Demo mode** `-library.demo 1` (UI tests, screenshots 58-63): invented rows, no store.

## Consequences
- Migration 4 adds one column and one index; old rows are backfilled from `track_artist` position 0.
- Memory grows ~5 MB per 10,000 tracks plus the thumbnail cache; measured on the device in 4.5.
- The play bridge is throwaway code replaced by the Phase 5 queue.
