# STATE

Updated: 2026-12-08 · Phase: **4 — Library** · Slices 4.0-4.1 done (12-08) · Current task: **slice 4.2** (plan in
`reports/phase-3.md`); C4 runs in parallel and must close before slice 4.5 (ADR 0020, amended 12-06).

## Done
- **Phase 1** (11-30..12-05): spikes passed, Gate 0b GO with conditions (`reports/phase-1.md`, `spike-0.md`,
  ADR 0013-0020). PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is
  an unrelated PWA: read-only, never modify).
- **Phase 2** (12-05..06): `reports/phase-2.md`, `slice-2.2.md`, `slice-2.3.md`, `ci-budget.md`; ADR 0012,
  0021-0023. Recognition 74/97 auto-accepted, 0 wrong; Diagnostics; CI gates (C2 codegen, app tests, privacy
  `PRIVATE_TERMS`); build number = Build IPA run number.
- **Phase 3** (12-06, slices 3.0-3.4, ADR 0024-0028, `docs/DESIGN.md`, `reports/slice-3.3.md`, `phase-3.md`):
  brand, tokens, themes, Fraunces, DiscView v1, label, sheen, mini-vinyl ring, Reduce Motion cross-fade, string
  catalog (it + en), `StatesUITests` + `qa-engineer`. Flight p95 316 ms on device. **Gate passed 12-06.**
  To Phase 5: ~179 ms stall at first play, footprint 70 → 128 MB playing, mini-vinyl parked top covers titles.
  CI flake seen once: simulator audio RPC timeout at engine start (`gh run rerun <id> --failed` passes).
- **Slice 4.0** (12-08): ADR 0029 (system SQLite via `src/CSQLite`, own wrapper, WAL, FTS5, migrations by
  `user_version` with foreign keys off + `foreign_key_check`); `SonanceData` module (connection, statement,
  errors without values, migrator, `DatabaseEngineInfo`) with Linux + macOS tests; Diagnostics line "Database";
  `DatabaseEngineTests` on the Simulator (FTS5 + WAL in Application Support); Linux CI installs `libsqlite3-dev`
  every run (image lacks it); `app-ui-engineer` agent; cable = Documents inbox via iTunes File Sharing (ADR 0022 #4).
  Review: 1 important (FK cascade on table rebuild) + 5 nits, all fixed; CI + UI smoke green; no visual change.
- **Slice 4.1** (12-08): schema v1 (`artist`, `album`, `track`, `track_artist`, FTS5 `track_search`), `LibraryStore`
  actor, Core helpers `SearchKey` (Latin/Greek-only diacritic folding, format scalars dropped), `RecognitionState`,
  `FTSQuery`, `PaletteCodec`; `LibraryHost` opens the DB at launch off the main actor (Diagnostics "Libreria").
  CI macOS, 10,000 tracks on a WAL file: insert 5.2 s (one transaction per track: batch in 4.2), search < 1 ms,
  page of 100 1 ms, Inbox 10 ms. Review: 2 important (Inbox filter vs decoder, diacritics merging non-Latin
  names) + 7 nits, fixed except: a compilation without album-artist tags splits per track artist (4.2 groups it
  by folder/batch). IPA #29 not installed (C4).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **C4 (before slice 4.5, ADR 0020 amended 12-06):** build 27 installed 12-06, expiry **12-13 19:55**,
   Sideloadly auto-refresh on. **No new install until C4 closes** (an install re-signs and hides the result).
   Around 12-11/12 ask the expiry shown in Settings > Firma. Moved: auto-refresh VERIFIED; then auto-refresh off,
   let it expire, reinstall, read the sentinels (`docs/checklist-2.2.md` point 9). Not moved: no manual renew,
   12-13 19:55 is C4. Then ADR 0022 Accepted, `docs/SIDELOAD_WINDOWS.md` §4-5 updated. Device tests of 4.2-4.4
   are batched after C4.
3. **Slice 4.2** on branch `wip/slice-4.2` (SPEC 9.1 lines 293-303; ADR 0009, 0012 `ImportSource`, 0019, 0022,
   0029): import pipeline (ADR 0030), folder picker (also SMB), multi-file picker, Share / "Apri con", Documents
   inbox (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`, iTunes File Sharing = cable), copy into
   `Application Support/Library/Audio` named by SHA-256, dedup (partial key, then full hash), resume after crash,
   validation → Inbox, tags + palette from embedded covers; minimal import UI (`app-ui-engineer`). Device tests
   after C4. App tests must not pass SonanceData objects between app and test code (own copy in the test bundle).
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → UI smoke + IPA at the end (`gh workflow run ci.yml --ref <branch>`,
   `gh workflow run build-ipa.yml --ref <branch>`; never bump the build number). Before a push:
   `powershell -NoProfile -ExecutionPolicy Bypass -File tools/ci/Test-PersonalData.ps1`. Slice end:
   `/code-review` + checklist, `qa-engineer` on the StatesUITests screenshots, then fast-forward `main`.
5. Installed: build **27** (12-06, slice 3.4). Signing expires **12-13 19:55**. Slice 4.0 IPA = Build IPA #28 (commit
   before the review fixes), NOT installed (C4); IPA #29 (slice 4.1) not installed either; the IPA to install after C4 comes from the latest slice. Device check pending after C4: Diagnostics line "Database" (iOS SQLite version, FTS5).

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components · 0006
Sideloadly, fixed Apple ID · 0007 60 Hz, latency definition · 0008 PlatterModel + pure DSP kernel · 0009 share, no
extension · 0010 no advisor, Fable table · 0011 backup in Phase 4 · 0012 extension points · 0013 bundle IDs ·
0014 free-signing limits · 0015 `src/` on Linux CI · 0016 kernel always in path, own decoder + gapless · 0017 disc
input, gesture zones, latency <= 17 / 32 ms, IO 2.5 ms · 0018 root overlay, own tab bar, one shared disc · 0019 tags
(AVFoundation + own parsers) · 0020 Gate 0b, C1-C4 (C4 before 4.5) · 0021 recognition (MusicBrainz + iTunes, Inbox)
· 0022 storage root (Proposed) · 0023 CI gates, build = run number · 0024 brand brief · 0025 logo, motto, splash ·
0026 OKLCH tokens, themes, fonts, motion · 0027 DiscView v1, mini-vinyl ring · 0028 Reduce Motion, strings, QA loop
· 0029 database: system SQLite, own wrapper, WAL, FTS5, versioned migrations

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats mixed MP3/M4A/FLAC (all real files seen so far are M4A). Parser corpus synthetic.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4); device test in 4.2 after C4.
- 12-06: Phase 3 gate passed: identity approved, I-11..I-13 discarded ("superfluous complexity"), Phase 4 plan
  approved. C4 + auto-refresh test in parallel with 4.0-4.4, closed before 4.5; no installs until then.
  Earlier 12-06: mini-vinyl ring (ADR 0027); Fraunces, paused disc sounds (0026); logo A + motto (0025); brief,
  I-08/I-09 approved, I-10 discarded (0024). Standing OK: the agent fast-forwards `main` at every slice end;
  skills on a procedure's third repeat.
- 12-05: no fingerprint for now, unusable names to the Inbox (AcoustID: Phase 4). Library **mostly untagged** →
  recognition is the main path. Double tap = play/pause (ADR 0018). 12-04: 60 Hz latency (ADR 0017). 12-02: Smart
  App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes…" on? Real file names export. Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Sonance's Background App Refresh on ·
  usage credits off, advisor off · during C4 no manual re-sign, no install (Sideloadly "N app ids remaining" =
  App ID quota) · keep PC on, Sideloadly in the tray, iPhone on the cable now and then (auto-refresh).

## NON CONFERMATO and risks
Hang payloads via MetricKit (crash payloads CONFIRMED, build 11) · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · Swift kernel real-time safety (C2 gate,
ADR 0023) · personal data in a public repo · the user's device-test time · CI speed (push-to-green 6.4 min).

## Fable log (date · agent · purpose · Fable bar)
- 11-30 · architect · Phase 0B plan · 1% → 2% weekly. 12-02 · s4 · Phase 1 use 1/2 (audio-engineer role) ·
  PlatterModel + DSP kernel · 5%. 12-05 · s9 · Phase 1 use 2/2 as `principal-engineer` · Gate 0b review · 8%.
- Other sessions (opus): no Fable. Starts: s10 session 20% / Fable 9%; s11 not asked; s12 (slice 3.0) 36% / 6%; s13 (slices 3.3-3.4, gate) 53% / 6%; s14 (slice 4.0) 40% / 20% (Fable +14 points with no Fable in this project: used elsewhere or a new weekly window).
- Budget (ADR 0010): Phase 1 used 2/2; Phases 2-4 escalation only after 2 failed attempts; amber 70%, red 90%.
