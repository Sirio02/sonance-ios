# STATE

Updated: 2026-12-08 (session s15) · Phase: **4 — Library** · Slices 4.0-4.3 done · Next: **slice 4.4**
(see the Phase 4 plan in `reports/`). C4 runs in parallel, closes before 4.5 (ADR 0020, amended 12-06).

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  To Phase 5: 179 ms stall at first play, 128 MB playing, mini-vinyl parked top covers titles; from 4.2 QA:
  dark-theme bordered button text on its pill ~3.6:1 (needs 4.5:1, token change), "Annulla" under the tab bar at
  XXXL (screenshot 53), progress track grey on the warm palette, Italian thousands separator; from 4.3 QA: "Usa
  questa" bordered text on tint ~3.9:1 (same token class), repeated "Usa questa" per candidate (tap the row?),
  "Da verificare · 72%" repeats the first candidate's percent, "Cerca online" has no hint that it gates the others.
- **Slice 4.0** (12-08): ADR 0029 database (system SQLite via `src/CSQLite`, own wrapper, WAL, FTS5, migrations by
  `user_version`, foreign keys off + `foreign_key_check` during migrations); `SonanceData`; Diagnostics "Database";
  Linux CI installs `libsqlite3-dev` every run; `app-ui-engineer` agent; cable = Documents inbox (ADR 0022 #4).
- **Slice 4.1** (12-08): schema v1 + `LibraryStore` actor (FTS5 search, keyset paging); Core `SearchKey`,
  `RecognitionState`, `FTSQuery`, `PaletteCodec`; `LibraryHost` opens the DB at launch (Diagnostics "Libreria").
  CI macOS, 10,000 tracks on a WAL file: insert 5.2 s (one transaction per track), search < 1 ms, page 1 ms.
- **Slice 4.2** (12-08, `64b5965`, IPA #32): ADR 0030 import pipeline (`App/Sources/Import/`, `ImportUI/`, see
  ARCHITECTURE "Import"); migration 2; Info.plist file sharing + open in place; sources folder/SMB, files,
  "Apri con"/Share, Documents inbox; Inbox with reasons; progress/summary/**failed** cards (`ImportFailure` code,
  closed per `failureSerial`); failed batches retried once per batch and real foreground (`enteredBackground`),
  later batches still run; "out of space" only below 200 MB free; rescan budget reset by progress; future mtimes
  count as settled. Two `/code-review` passes (second: 9 fixed, 1 false positive; #9 left, see risks).
  `ImporterTests` 20 cases on synthetic fixtures; `StatesUITests.testImport` screenshots 50-54. `TagLab` inactive.
  API_NOTES "Import pipeline". QA on 50-54: no blocking; copy, failed-card icon and Inbox footer fixed.

- **Slice 4.3** (12-08, IPA #33): ADR 0031 recognition. Core `NameFold`/`NameParser`/`RecognitionScorer` (port of
  the probe; corpus `tests/fixtures/filenames.tsv`, 1036 invented names, floors 95%); new `SonanceServices`
  (transport, per-host `ProviderQueue`, MusicBrainz/iTunes/Cover Art Archive, `RecognitionEngine`, Linux-tested);
  migration 3 (metadata cache, candidates, aliases, `source_folder` = "<batch>/<folder>"); app `Recognizer` actor
  + `RecognitionCoordinator` (kick after import, pause on busy 1-30 min, give up to review after 8 deferrals,
  never overwrites a user confirmation), covers in `Covers/` for accepted MB matches only; "Metadati online"
  switches; "Da rivedere" list/detail (one tap, manual edit, "ricorda questa scelta" only for names with an
  artist, "applica alla cartella"); Diagnostics "Riconoscimento". `/code-review` high: 10 findings, all fixed.
  Screenshots 55-57, QA: no blocking; copy, plurals, header contrast fixed.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log (not done in s15: the session started at step 3).
2. **C4:** build 27 installed 12-06, expiry **12-13 19:55**, Sideloadly auto-refresh on. **No install until C4
   closes.** Around 12-11/12 ask the expiry in Settings > Firma. Moved: auto-refresh VERIFIED; then auto-refresh off,
   let it expire, reinstall, read the sentinels (`docs/checklist-2.2.md` point 9). Not moved: 12-13 19:55 is C4.
   Then ADR 0022 Accepted, `docs/SIDELOAD_WINDOWS.md` §4-5. Device tests of 4.2-4.4 are batched after C4.
3. **Slice 4.4**: plan from the Phase 4 plan in `reports/`.
4. Code loop: privacy script (`tools/ci/Test-PersonalData.ps1`) → push branch → CI (`gh run rerun <id> --failed` on
   capacity cancellations; failures under "Failure details"; UI smoke runs only on `gh workflow run ci.yml`, its
   failures are in the `ui-smoke-screenshots` artifact) → never bump the build number.
5. Installed: build **27** (12-06). Built, NOT installed (C4): IPA #28 (4.0), #29 (4.1), #32 (4.2), #33 (4.3). After C4 install
   the latest slice's IPA; device checks: Diagnostics "Database"/"Libreria"/"Import", import from SMB folder
   (speed), iTunes File Sharing (does it keep the PC mtime? NOT CONFIRMED), Share from another app, resume after a
   kill, failed card wording; 4.3: real recognition rate on the untagged library, MusicBrainz spacing in practice,
   offline pause, "Da rivedere" flow, covers on the vinyl, Diagnostics "Riconoscimento".

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root (Proposed) · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031 recognition implementation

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
Recognition: a user-confirmed MusicBrainz match gets no cover yet (only automatic accepts fetch one); tracks deferred
one by one are not re-kicked when their `rec_next_at` passes in the same foreground (next kick/foreground does) ·
NON CONFERMATO: real hit rate (probe estimate only) ·
Import: files of a cancelled Documents batch are remembered until their size changes (same file re-copied stays
skipped; no retry UI yet) · cancelled "Apri con" copies stay in `Documents/Inbox/` · MetricKit hang payloads · Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2 failed tries; amber 70%, red 90%.
- Session starts (opus, no Fable): s10 20%/9% · s12 36%/6% · s13 53%/6% · s14 (4.0-4.2) 40%/20% (Fable +14 points
  with no Fable in this project: used elsewhere or a new weekly window) · s15 (4.2 end, pasted at 4.3 start) 14% session, Fable $4.
