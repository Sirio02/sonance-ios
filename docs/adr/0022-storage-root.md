# 0022 — Storage root: library in Application Support, visible folder only as an inbox, audio out of backups

Status: **Proposed** (slice 2.2, 2026-12-06). Accepted once the C4 device checks (ADR 0020) have shown which places
survive a reinstall, a newer build and a signature expiry (`docs/checklist-2.2.md`, report section
"Diagnostica (2.2)"). Settles the decision SPEC 9.1 asks for ("visible folder as inbox, or as library").

## Context
- SPEC 9.1 recommends a visible `Sonance` folder used as an *inbox* (files are ingested and moved), with the
  library in Application Support.
- Free signing gives no App Group container (ADR 0014). Everything lives in the app's own container, so a
  container wipe loses everything at once.
- C4: a spike track vanished on the build-4 install. The code hypothesis is confirmed: `SpikeStorage` deleted
  the stored track before copying the new one, so a failed copy left nothing. Fixed in slice 2.2
  (copy aside, then replace). Whether a reinstall or an expiry wipes the container is measured on the device by
  four sentinels (Application Support, Documents, UserDefaults, Keychain, `SonanceDiagnostics.PersistenceProbe`).
- A library can be many GB. iCloud device backups would include it unless excluded, and the user's iCloud
  quota is not ours to spend.

## Measured survival (C4, iPhone 15, iOS 26.2.1)

| Event | Application Support | Documents | UserDefaults | Keychain |
|---|---|---|---|---|
| Reinstall of the same IPA with Sideloadly (build 11, 2026-12-06) | kept | kept | kept | kept |
| Update to a newer build (11 → 12) | pending | pending | pending | pending |
| Signature expiry, then re-sign (checklist point 9) | pending | pending | pending | pending |

The vanished build-4 track is therefore most likely the delete-before-copy code path, not the reinstall itself.

## Decision (proposed)
1. **Library root: `Application Support/Library/`.**
   - Audio files, named by content hash, which also serves as dedup (SPEC 9.1).
   - The database next to them.
   - Never in Documents: anything visible there can be renamed or deleted from Files.
2. **Audio files are excluded from backup** (`isExcludedFromBackup` on the audio folder). The database and
   settings stay in the backup. The backup/restore of ADR 0011 (Phase 4) exports metadata and, on request,
   the audio.
3. **Derived data** (waveforms, palettes, cover thumbnails, recognition caches) goes in `Caches/`: purgeable,
   rebuildable.
4. **A visible folder in Documents only as an inbox**, introduced with import in Phase 4. Turning it on needs
   `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`. The second key also changes how "Apri con"
   hands files over (ADR 0009: today a copy in `Documents/Inbox`), so it is switched on and tested together
   with the import work, not before. Until then Documents holds only `Logs/` and the C4 sentinel.
5. **File protection:** the default *complete until first user authentication*, so background playback and the
   BGProcessingTask can read the library while the phone is locked.
6. **If C4 shows a wipe** on reinstall or expiry:
   - backup/restore (ADR 0011) moves before the first real library;
   - Settings warns before any action known to wipe;
   - the Keychain sentinel (if it survives) lets the app recognize "same phone, data lost" and offer a
     restore.

## Consequences
- ADR 0012 (slice 2.4) uses this root for the library and storage seams.
- The Phase 4 import writes to `Application Support/Library` only. The inbox folder and the share flow are
  tested together.
- Open until C4: the survival table (place × event) that turns this ADR into Accepted.
