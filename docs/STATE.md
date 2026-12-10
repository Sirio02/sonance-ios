# STATE

Updated: 2026-12-09 (session s16) · Phase: **4 — Library** · Slices 4.0-4.4 done + review, all on `main` ·
**Next: slice 4.5, only after C4 closes** (ADR 0020). C4 ends 12-13 19:55 at the latest.

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Slices 4.0-4.3** (12-08; IPA #28, #29, #32, #33; details in ARCHITECTURE): ADR 0029 SQLite (10,000 tracks:
  search < 1 ms, page 1 ms); ADR 0030 import (folder/SMB, files, Share, Documents inbox, Inbox, screenshots 50-54);
  ADR 0031 recognition (`NameParser`/`RecognitionScorer` on 1036 invented names, floors 95%; `SonanceServices`;
  "Da rivedere", "Metadati online", screenshots 55-57). Each slice: `/code-review` fixed, QA ok.
- **Slice 4.4** (12-09, IPA #34): ADR 0032 library browsing. Migration 4 `track.artist_key` + album/artist reads
  (`LibraryBrowseTests`); embedded covers saved at import; `App/Sources/LibraryUI/` (Home, Libreria Brani/Album/
  Artisti/Playlist "in arrivo", album/artist pages, search, A–Z + rotor, `CoverThumbnail`, demo `-library.demo`);
  throwaway play bridge `LibraryPlayback` (12-file window) until Phase 5; screenshots 58-63 (`testLibrary`);
  `/code-review` high 10 fixed; QA: Libreria large title was hidden by a top `safeAreaInset` (fixed: stack), sort
  menu hidden on an empty library; the rest deferred (`docs/BACKLOG.md`).
- **Review 12-09** (merged to `main`, user-approved scope): session context (`slice-close` skill now holds the
  review checklist, agents and CLAUDE.md updated), docs aligned with code (ARCHITECTURE spike section, ADR status
  lines, API_NOTES), Settings in English + data-source credits, TagLab/ShazamLab/share-receive removed, dead code,
  `LibraryStore`/`Importer` split by area, shared UI components, track list applies only first + final page, new
  tests (app: track list layout, play window, import cards; packages: recognition rules, applied match, durations).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **C4:** build 27 installed 12-06, expiry **12-13 19:55**, Sideloadly auto-refresh on. **No install until C4
   closes.** Around 12-11/12 ask the expiry in Settings > Firma. Moved: auto-refresh VERIFIED; then auto-refresh off,
   let it expire, reinstall, read the sentinels (`docs/checklist-2.2.md` point 9). Not moved: 12-13 19:55 is C4.
   Then ADR 0022 Accepted, `docs/SIDELOAD_WINDOWS.md` §4-5. Device tests of 4.2-4.4 are batched after C4.
3. **Slice 4.5** (after C4 only; `reports/phase-3.md`): backup (ADR 0011), trial with the real library, measure
   SPEC 19 #5, Phase 4 report. First install the latest IPA and run the batched device checks (point 5). Phase 4
   gate: no Fable (ADR 0010): `/code-review` + checklist as at gate 3, or `principal-engineer` with model opus.
4. Code loop and slice end: the `slice-close` skill (privacy script, CI, UI smoke artifact, QA, IPA, docs, `main`).
5. Installed: build **27** (12-06). Built, NOT installed (C4): up to IPA #34 (4.4). After C4 install
   the latest slice's IPA; device checks: Diagnostics "Database"/"Libreria"/"Import", import from SMB folder
   (speed), iTunes File Sharing (does it keep the PC mtime? NOT CONFIRMED), Share from another app, resume after a
   kill, failed card wording; 4.3: real recognition rate on the untagged library, MusicBrainz spacing in practice,
   offline pause, "Da rivedere" flow, covers on the vinyl, Diagnostics "Riconoscimento"; 4.4: list fluidity and
   memory with the real library, A–Z strip + VoiceOver rotor on unrendered rows (NOT CONFIRMED), covers in lists,
   tap-to-play window, search speed, Libreria title on the device.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root (Proposed) · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4).
- 12-06: Phase 3 gate passed; I-11..I-13 discarded; Phase 4 plan approved; C4 in parallel with 4.0-4.4, no installs
  until then. Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user: GitHub "Keep my email private" on? Real file names export. Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · usage
  credits off, advisor off · during C4 no manual re-sign, no install · PC on, Sideloadly in the tray, iPhone on the
  cable now and then. After the 4.2 install, Documents is visible in Files: do not delete `Diagnostics/` (C4 sentinel).

## NON CONFERMATO and risks
Recognition: a user-confirmed MusicBrainz match gets no cover yet (only automatic accepts fetch one); tracks deferred
one by one are not re-kicked when their `rec_next_at` passes in the same foreground (next kick/foreground does) ·
NON CONFERMATO: real hit rate · Import: files of a cancelled Documents batch are remembered until their size
changes (same file re-copied stays skipped; no retry UI yet) · cancelled "Apri con" copies stay in
`Documents/Inbox/` · MetricKit hang payloads · Deezer ToS (Phase 6) · free-signing changes · library loss on Team
ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2
  failed tries; amber 70%, red 90%.
- Session starts (opus, no Fable; session %/Fable %): s14 40/20 · s15 14/$4 · s16 6/9 (4.4 close-out + review).
- 12-10 s17 · main agent on Fable 5.2 (the user's model choice) · planning only, no code changed · bar not noted.
