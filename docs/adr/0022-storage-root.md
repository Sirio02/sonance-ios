# 0022 — Storage root: library in Application Support, visible folder only as an inbox, audio out of backups

Status: **Accepted** (proposed slice 2.2, 2026-12-06; accepted 2026-12-11, C4 closed). Settles the choice
SPEC 9.1 asks for.

## Context
- Free signing gives no App Group container (ADR 0014): everything is in the app's own container.
- The vanished build-4 track came most likely from `SpikeStorage` deleting the old track before copying the
  new one. Fixed in 2.2: the new track is in place before the old one goes.
- Four sentinels (`SonanceDiagnostics.PersistenceProbe`) show which places survive each event.
- A library can be many GB. iCloud backups would include it unless it is excluded.

| Event (iPhone 15, iOS 26.2.1) | App Support | Documents | UserDefaults | Keychain |
|---|---|---|---|---|
| Reinstall of the same IPA (build 11, 12-06) | kept | kept | kept | kept |
| Update to a newer build (build 11 → 19, 12-06) | kept | kept | kept | kept |
| Sideloadly auto-refresh re-sign before expiry (build 27, 12-11) | kept | kept | kept | kept |

The expired-signature period itself was not observed: the user chose on 12-11 not to let the signature expire
on purpose (`docs/archive/checklist-2.2.md` point 9 not run). Residual risk, NOT CONFIRMED: data across a real expiry.
Mitigation: auto-refresh stays on, and #6 below (backup before the real library) applies anyway.

## Decision
1. **Library in `Application Support/Library/`:** audio files named by content hash (also the dedup key), with
   the database next to them. Never in Documents, where Files can rename or delete them.
2. **Audio is excluded from backup** (`isExcludedFromBackup`). Database and settings stay in the backup.
   ADR 0011 backup/restore (Phase 4) exports the metadata, and the audio on request.
3. **Derived data** (waveforms, palettes, thumbnails, recognition caches) goes in `Caches/`.
4. **A visible Documents folder only as an inbox**, together with import in Phase 4. It needs
   `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`, which also changes "Apri con" (ADR 0009), so
   the two are tested together. Until then Documents holds `Logs/` and the sentinel; the log is shared from
   Avanzate. The same inbox is the **cable channel** from Windows: iTunes File Sharing copies files into it, so
   no "Apple Devices" app and no extra code (user decision, 2026-12-08; device test in slice 4.2, after C4).
   Folder picker (also on a PC share via SMB in Files) and Share / "Apri con" stay the other channels.
5. **File protection:** the default (complete until first user authentication), so background playback and
   the BGProcessingTask can read the library while the phone is locked.
6. **If an event wipes data:**
   - backup/restore moves ahead of the first real library;
   - Settings warns first;
   - the Keychain sentinel can detect "same phone, data lost".

## Consequences
- ADR 0012 (2.4) uses this root. The Phase 4 import writes to `Application Support/Library` only.
