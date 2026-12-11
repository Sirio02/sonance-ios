# ADR 0033 — Backup and restore: database snapshot + manifest + files, restore applied at launch (slice 4.5)

Status: Accepted (2026-12-11, slice 4.5; user decisions 12-11). Implements ADR 0011; refines its "JSON + files".

## Context
ADR 0011 moves a first backup/restore to the end of Phase 4, before the real library. ADR 0022: the library is
`Application Support/Library/` (`sonance.sqlite` in WAL mode, `Audio/<sha256>.<ext>`, `Covers/`); audio and covers
are excluded from the iCloud backup. C4 closed on a re-sign before expiry; the expired period was not observed, so
the backup is the safety net. The real library is 500-1000 tracks, mostly M4A (≈ 3-8 GB). User decisions 12-11:
audio included by default, with a switch to leave it out.

## Decisions
1. **Format: a folder** `Sonance backup <yyyy-MM-dd HH.mm>/` created inside a folder the user picks in Files
   (folder picker with security-scoped access, as the import; a PC share over SMB or an external disk work too):
   - `library.sqlite`: a consistent snapshot taken by the store with `VACUUM INTO` into `Library/Staging/`, then
     copied (SQLite never writes straight to a file provider). It carries `PRAGMA user_version`.
   - `Covers/`: every file the albums point at.
   - `Audio/<sha256>.<ext>`: only with "Includi l'audio" on (default on).
   - `settings.json`: a whitelist of user preferences (theme, pressing, recognition switches). No diagnostics,
     no signing data, no sentinels.
   - `manifest.json`, written **last** (its presence marks a complete backup): `format` 1, app version and build,
     `schema` (user_version), creation time, track/album/artist counts, `includesAudio`, and the list of audio and
     cover files with byte sizes. No titles, names or paths in the manifest.
   The database is the metadata format: it is versioned (ADR 0029 migrations), complete and needs no second
   serializer. A JSON dump would add a format to keep in step for no gain at this scale.
2. **Export runs off the main actor**, cancellable, with progress (files and bytes) in Settings. Audio files are
   copied by name (the hash), sizes checked after each copy. A cancelled or failed export deletes the folder it
   started (best effort); a folder left without `manifest.json` (a kill) is refused by restore ("backup incompleto"). Import and recognition keep running during the export:
   the snapshot is one transaction, audio is content-addressed and never rewritten.
3. **Restore in two steps.**
   - *Stage* (in the app): the user picks a backup folder; the app checks the manifest (format known, schema ≤ the
     app's latest, every listed file present with its size), asks for confirmation ("sostituisce la libreria
     attuale"), then copies everything into `Library/Restore/` with progress and cancel, and writes
     `Library/Restore/ready` last. The UI then says: close Sonance from the app switcher and reopen it.
   - *Apply* (next launch, in `LibraryHost.open`, before the store opens): if `Restore/ready` exists, move the
     audio files not already in `Audio/` (same volume: a rename), replace `Covers/`, delete `sonance.sqlite-wal`
     and `-shm`, replace `sonance.sqlite`, apply `settings.json`, delete `Restore/`. Every step can run again after
     a kill. The preferences are written before the UI appears, so the restored theme shows at once. Audio files
     the restored database does not list stay on disk (orphans; a cleanup can come later). The store then opens and migrates as usual. Diagnostics logs counts only.
   Applying at launch avoids swapping the database under live import and recognition coordinators.
4. **A backup without audio** restores the metadata; tracks whose file is missing stay in the database. Importing
   the same file again **relinks** it: a duplicate by hash whose audio file is missing gets the file copied in
   (today it would only count as a duplicate). It counts as imported in the progress, while its import item
   is stored as `duplicate`, so recognition and compilation grouping leave the track alone.
5. **The Documents inbox skips** top-level folders whose name starts with `Sonance backup`, so a backup copied into
   the app's Documents by cable is never imported as new tracks.
6. **Out of scope:** automatic or scheduled backups, incremental backups, merging a backup into an existing library
   (restore replaces), the settings UI polish (Phase 7, ADR 0011).

## Consequences
- New store API: `snapshot(to:)`; manifest type and validation in a pure package with tests (round trip, newer
  schema refused, missing file refused, incomplete folder refused).
- Device checklist of 4.5: backup with audio to the PC share, delete the app, reinstall, restore, library and
  covers back, playback works; a backup without audio followed by a re-import relinks.
- Restore needs as much free space as the backup on the phone (staging + move on the same volume).
