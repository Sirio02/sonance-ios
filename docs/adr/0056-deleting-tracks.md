# ADR 0056 — Deleting tracks

Status: Accepted (2026-12-26, asked by the user; that the plays go too: confirmed by the user the same day).

## Context
Nothing could be taken out of the library: `LibraryStore.deleteTrack` existed for the tests, no screen called it.

## Decision
1. **From three places:** a track's menu (lists, search, album, artist, playlist pages, the player), "Elimina album" on the album page, several
   tracks with "Seleziona brani" in the track list. The same item for VoiceOver as an action.
2. **One question, always,** with the number of tracks and the space they free. No bin and no undo: the backup is the way back.
3. **All goes with the track:** file, places in the playlists, likes, lyrics, loudness and **plays**, so the hours of the statistics and the
   Disco dell'anno go down. The alternative (plays without a track, as hours only) needed a migration and rows nobody can name.
4. **The database first, in one transaction, then the files.** A file left behind is only space, and "Spazio" finds it; a track without its file
   would be a broken row. A file is not deleted if a track uses it again or an import has touched it since: the check of the orphans.
5. **The track that plays is left for the next one,** as when it is taken out of the queue; the engine keeps the open file until then.
6. **An ID is never given twice** (migration 17: a table with the highest ID deleted, kept by triggers). SQLite gives the last ID again once its
   row is gone, while the app keeps IDs outside the database: the stored queue, a page being recognized or measured, the albums an import has
   finished. The review of 9.1 found five places where a new track would have taken something of a deleted one.
7. **Not during a backup or a restore,** which read the files: a message says so.
8. A deleted file can be imported again, and a record of Discover added again: the duplicate check looks at the tracks that are there.

## Consequences
- Migration 17 does not go back: a backup before installing the IPA.
- An import that finds the track of a file deleted while it reads the file takes it as a new one.
- Covers and artist photos nobody uses any more go at the next launch, as before.
