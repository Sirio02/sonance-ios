# STATE

Updated: 2026-12-08 (end of session s14) · Phase: **4 — Library** · Slices 4.0-4.1 done · Current task: **slice 4.2,
review fixes, WIP not compiled** on `wip/slice-4.2`. C4 runs in parallel, closes before 4.5 (ADR 0020, amended 12-06).

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  To Phase 5: 179 ms stall at first play, 128 MB playing, mini-vinyl parked top covers titles.
- **Slice 4.0** (12-08): ADR 0029 database (system SQLite via `src/CSQLite`, own wrapper, WAL, FTS5, migrations by
  `user_version`, foreign keys off + `foreign_key_check` during migrations); `SonanceData`; Diagnostics "Database";
  Linux CI installs `libsqlite3-dev` every run; `app-ui-engineer` agent; cable = Documents inbox (ADR 0022 #4).
- **Slice 4.1** (12-08): schema v1 + `LibraryStore` actor (FTS5 search, keyset paging); Core `SearchKey`,
  `RecognitionState`, `FTSQuery`, `PaletteCodec`; `LibraryHost` opens the DB at launch (Diagnostics "Libreria").
  CI macOS, 10,000 tracks on a WAL file: insert 5.2 s (one transaction per track), search < 1 ms, page 1 ms.
- **Slice 4.2 so far** (12-08, branch `wip/slice-4.2`, pushed up to `dcfd891` (the count fix); last local commit
  `21c343d` NOT pushed, NOT compiled): ADR 0030 import pipeline; Info.plist `UIFileSharingEnabled` +
  `LSSupportsOpeningDocumentsInPlace`; migration 2 (`import_batch`, `import_item`, `track.partial_key`);
  `App/Sources/Import/` (sources, `Importer` actor, `ImportCoordinator`), `App/Sources/ImportUI/` (Importa menu,
  progress/summary cards, Inbox list, `StatesUITests.testImport`); `ImporterTests` on synthetic fixtures; CI prints
  unit-test failure messages ("Failure details" step).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **C4:** build 27 installed 12-06, expiry **12-13 19:55**, Sideloadly auto-refresh on. **No install until C4
   closes.** Around 12-11/12 ask the expiry in Settings > Firma. Moved: auto-refresh VERIFIED; then auto-refresh off,
   let it expire, reinstall, read the sentinels (`docs/checklist-2.2.md` point 9). Not moved: 12-13 19:55 is C4.
   Then ADR 0022 Accepted, `docs/SIDELOAD_WINDOWS.md` §4-5. Device tests of 4.2-4.4 are batched after C4.
3. **Finish slice 4.2** on `wip/slice-4.2`:
   a. Push `21c343d` and fix compile errors (risk: `App/Sources/Import/Importer.swift`, `ImportSource.swift`, new
      `ImporterTests` block were edited by sed and never re-read). Last pushed run: one failure only,
      `ImporterTests.swift:207`: Diagnostics summary says "2 in Inbox" instead of 4 → **code bug**: files rejected
      at enqueue (unsupported) are not counted in the session's failed count. Fix in `Importer` (count them).
   b. Review items still partial (from `/code-review`): #6 a duplicate whose track came from the same item counts
      as done (only in `markImportItemDuplicate`, artificial test); #8 size-change deferral has no test; #10 a failed
      batch may retry more than once per foreground.
   c. UI (`app-ui-engineer`): add the `.failed` card ("Importazione interrotta" + `failureReason`, Chiudi, no
      retry), demo state + screenshot in `StatesUITests`, strings it + en. `.paused` = background only (wording done).
   d. `TagLab` reads `SpikeStorage.currentTrack`, which nothing sets any more: note it or point the lab elsewhere.
   e. `docs/API_NOTES.md`: pipeline APIs (CryptoKit `SHA256`, `FileHandle`, `NSFileCoordinator`, iOS bookmarks,
      `AVAudioFile`, `hasProtectedContent`, ImageIO thumbnail, `isExcludedFromBackup`, `beginBackgroundTask`).
   f. Slice end: CI green → `gh workflow run ci.yml` + `build-ipa.yml --ref wip/slice-4.2` → `qa-engineer` on the
      new import screenshots (50-53 + failed) → `/code-review` again on the fixes → STATE, ARCHITECTURE
      (Import modules) → fast-forward `main`.
4. Code loop: privacy script (`tools/ci/Test-PersonalData.ps1`) → push branch → CI (`gh run rerun <id> --failed` on
   capacity cancellations; failures under "Failure details"); never bump the build number.
5. Installed: build **27** (12-06). Built, NOT installed (C4): IPA #28 (4.0), #29 (4.1). After C4 install the latest
   slice's IPA; device checks: Diagnostics "Database"/"Libreria", import from SMB folder (speed), iTunes File
   Sharing, Share from another app, resume after a kill.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root (Proposed) · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4). Stop for the day mid-4.2.
- 12-06: Phase 3 gate passed; I-11..I-13 discarded; Phase 4 plan approved; C4 in parallel with 4.0-4.4, no installs
  until then. Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes…" on? Real file names export. Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · usage
  credits off, advisor off · during C4 no manual re-sign, no install · PC on, Sideloadly in the tray, iPhone on the
  cable now and then. After the 4.2 install, Documents is visible in Files: do not delete `Diagnostics/` (C4 sentinel).

## NON CONFERMATO and risks
MetricKit hang payloads · Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2 failed tries; amber 70%, red 90%.
- Session starts (opus, no Fable): s10 20%/9% · s12 36%/6% · s13 53%/6% · s14 (4.0-4.2) 40%/20% (Fable +14 points
  with no Fable in this project: used elsewhere or a new weekly window).
