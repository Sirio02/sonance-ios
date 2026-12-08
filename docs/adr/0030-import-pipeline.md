# 0030 — Import pipeline: sources, content-hash storage, dedup, resume, validation

Status: **Accepted** (slice 4.2, 2026-12-08). Implements SPEC 9.1 with ADR 0009 (share), 0012 (`ImportSource`),
0019 (tags), 0022 (storage root, inbox, cable) and 0029 (database). Device evidence after C4 (ADR 0020).

## Context
- A real library is thousands of files, mostly untagged M4A (ADR 0019, 0021), reached through a folder picker
  (also a PC share over SMB in Files), Share / "Apri con", or the Documents inbox filled by iTunes File Sharing.
- Files must survive Files-app actions: the library lives in `Application Support/Library` (ADR 0022).
- An import can be interrupted (app killed, phone locked, signing expiry). SPEC 9.1: idempotent, resumable,
  non-blocking, and nothing unreadable is ever imported in silence.

## Decision
1. **Sources (`ImportSource`, ADR 0012):** folder picker (recursive), multi-file picker, `onOpenURL` (Share and
   "Apri con", opened in place now that `LSSupportsOpeningDocumentsInPlace` is on), and the **Documents inbox**
   (`UIFileSharingEnabled`), scanned at launch and on return to the foreground. Every source yields candidate URLs
   into one queue; the pipeline does not know where a file came from beyond a source kind for Diagnostics.
2. **What is a candidate:** audio extensions the engine decodes (`m4a`, `mp3`, `flac`, `wav`, `aif/aiff`, `caf`,
   `alac` in `m4a`). Skipped silently: hidden files, AppleDouble `._*` and `.DS_Store` (SMB shares from a Mac),
   and the app's own `Documents/Logs`, `Documents/Diagnostics`, `Documents/Inbox` system folder. Anything else that
   looks like a file the user meant (other extensions, Ogg/Opus voice notes, ADR 0009) goes to the Inbox as
   "formato non supportato".
3. **Storage:** each track is copied to `Application Support/Library/Audio/<sha256>.<ext>`, the full SHA-256 of the
   bytes being the file name and the dedup key (`track.content_hash`). The copy is written to `Library/Staging/`
   first, hashed in the same pass, then moved into place. `Audio/` and every file in it are excluded from backup
   (ADR 0022 #2). Originals are never modified; the Documents inbox originals are deleted after a successful
   ingest or a confirmed duplicate (the PC keeps its copy).
4. **Dedup in two steps:** a partial key (size + SHA-256 of the first and last MiB) is checked first, so a duplicate
   on a slow SMB share costs 2 MiB of reading, not a full copy; on a partial match the full hash decides. A
   duplicate is counted, never inserted (`LibraryError.duplicate`).
5. **Validation before insert:** the file must open with `AVAudioFile`, have a length > 0 and no protected content.
   Exact duration, sample rate and channels come from the decoder (ADR 0021 uses the exact duration). Failures go
   to the Inbox with a reason (`empty`, `unreadable`, `truncated`, `drm`, `unsupported`), never into the library.
6. **Metadata at import:** tags via `SystemTagReader` (AVFoundation first, own parsers as fallback, ADR 0019);
   recognition state `tagged` when title and artist are present, otherwise `pending` for slice 4.3. The embedded
   cover is decoded with ImageIO at 64 px into `PaletteExtractor` and stored as the album's pressing palette.
   A compilation without album-artist tags is grouped by album title within the same source folder.
7. **Resume:** an `import_batch` (source kind, security-scoped bookmark for folders) and its `import_item`s
   (relative path, size, state `queued / done / duplicate / failed(reason)`) live in the database (migration 2).
   On launch, staging leftovers are deleted and unfinished batches continue from their first `queued` item.
   Relative paths stay in the local database only (it is in the iCloud backup, never in logs or reports).
8. **Execution:** one serial importer off the main actor, so SMB and the database are never hammered; UI updates
   at most a few times per second (progress: done / total, duplicates, Inbox). A short
   `beginBackgroundTask` grace when the app leaves the foreground; otherwise the batch resumes at the next launch.
   Database writes for one file are one transaction.
9. **Diagnostics:** counts only (files seen, imported, duplicates, per Inbox reason, bytes, files per minute).
   Never a file name, a folder name or a path.

## Consequences
- Info.plist: `UIFileSharingEnabled` = YES, `LSSupportsOpeningDocumentsInPlace` = YES. Both need a new install, so
  the device checks (SMB speed on a large folder, iTunes File Sharing, Share from another app, resume after a kill)
  are batched after C4. Documents becomes visible in Files with `Logs/` and `Diagnostics/` inside; the import
  ignores them, and the C4 sentinel must not be deleted by the user until C4 closes.
- The spike `SpikeStorage` stops receiving shared files; the lab player keeps playing the last stored spike track.
- Slice 4.3 consumes `pending` tracks; slice 4.4 shows progress, Inbox and the library.
