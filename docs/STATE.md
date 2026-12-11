# STATE

Updated: 2026-12-11 (session s18, handoff) · Phase: **4 — Library** · Slices 4.0-4.4 done + review, all on `main` ·
**Next: close C4 on the Diagnostics report (step 2), then slice 4.5.** Auto-refresh verified 12-11.

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Slices 4.0-4.3** (12-08; IPA #28, #29, #32, #33; details in ARCHITECTURE): ADR 0029 SQLite (10,000 tracks:
  search < 1 ms, page 1 ms); ADR 0030 import (folder/SMB, files, Share, Documents inbox, Inbox, screenshots 50-54);
  ADR 0031 recognition (`NameParser`/`RecognitionScorer` on 1036 invented names, floors 95%; `SonanceServices`;
  "Da rivedere", "Metadati online", screenshots 55-57). Each slice: `/code-review` fixed, QA ok.
- **Slice 4.4** (12-09, IPA #34): ADR 0032 library browsing (Home, Libreria, album/artist pages, search, A–Z,
  covers, play bridge `LibraryPlayback` until Phase 5, screenshots 58-63); review + QA fixed, rest in BACKLOG.
- **Review 12-09** (on `main`): `slice-close` skill, agents/CLAUDE.md/docs aligned with code, Settings in English +
  source credits, lab code and dead code removed, `LibraryStore`/`Importer` split, shared UI pieces, new tests.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **C4 (close first):** 12-11 Sideloadly auto-refresh re-signed build 27 (iPhone on the cable, Sideloadly open):
   expiry 12-13 19:55 → **12-18 22:37**. User decision 12-11: no deliberate expiry; close C4 if the report after
   this re-sign shows the 4 lines `persistenza <posto>: presente` (Sonance → Impostazioni → Avanzate → Diagnostica
   → "Aggiorna report"; ask the user). All `presente` → ADR 0022 table row "auto-refresh re-sign 12-11: kept ×4",
   expired period not observed (residual risk), Status Accepted; ADR 0020 amendment "C4 closed 12-11";
   `SIDELOAD_WINDOWS.md` §4 B verified (drop the "Verifica entro 12-12" box), §5 expiry line; checklist-2.2 point 9
   "non eseguito (decisione 12-11)". Any `NUOVA` → C4 stays open, backup before the real library (ADR 0022 #6).
   Keep auto-refresh on; PC on and iPhone on the cable before 12-18 22:37.
3. **Slice 4.5** (after C4 only; `reports/phase-3.md`): backup (ADR 0011), trial with the real library, measure
   SPEC 19 #5, Phase 4 report. First build a fresh IPA from `main` (`build-ipa.yml`; #34 predates the 12-09
   review), install it, run the batched device checks (point 5). Phase 4
   gate: no Fable (ADR 0010): `/code-review` + checklist as at gate 3, or `principal-engineer` with model opus.
4. Code loop and slice end: the `slice-close` skill (privacy script, CI, UI smoke artifact, QA, IPA, docs, `main`).
5. Installed: build **27** (12-06, re-signed 12-11). Built, not installed: up to IPA #34. Device checks after
   the install: Diagnostics "Database"/"Libreria"/"Import", import from SMB folder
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
- 12-11: C4 closes on the Diagnostics report after the auto-refresh re-sign; deliberate expiry skipped.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user: GitHub "Keep my email private" on? Real file names export. Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · usage
  credits off, advisor off · until C4 closes no install · PC on, Sideloadly in the tray, iPhone on the
  cable now and then. After the 4.2 install, Documents is visible in Files: do not delete `Diagnostics/` (C4 sentinel).

## NON CONFERMATO and risks
Recognition: a user-confirmed MusicBrainz match gets no cover yet (only automatic accepts fetch one); tracks deferred
one by one are not re-kicked when their `rec_next_at` passes in the same foreground (next kick/foreground does) ·
NON CONFERMATO: real hit rate · Import: files of a cancelled Documents batch are remembered until their size
changes (same file re-copied stays skipped; no retry UI yet) · cancelled "Apri con" copies stay in
`Documents/Inbox/` · signing: the expired-profile period itself never observed (C4 by re-sign) · MetricKit hang
payloads · Deezer ToS (Phase 6) · free-signing changes · library loss on Team
ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2
  failed tries; amber 70%, red 90%.
- Session starts (opus, no Fable; session %/Fable %): s14 40/20 · s15 14/$4 · s16 6/9 (4.4 close-out + review).
- 12-10 s17 · main agent on Fable 5.2 (the user's model choice) · planning only, no code changed · bar not noted.
