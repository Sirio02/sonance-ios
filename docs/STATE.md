# STATE
Updated: 2026-12-12 (s21, end) · Phase: **4 — Library** · 4.0-4.5d on `main`, 4.5e on `wip/slice-4.5e` ·
**Next: the user installs IPA #40 over #37, lets recognition finish and pastes the report + «providers» lines.**

## Done
- **Phases 1-3** (11-30..12-06): `reports/phase-1.md`..`phase-3.md`; **gate 3 passed 12-06**. PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Slices 4.0-4.5** (12-08..12-12, IPA #28-#36; details in ARCHITECTURE, ADR 0029-0033): SQLite (10,000 tracks:
  search < 1 ms), import, recognition (synthetic floors 95%), library browsing, backup/restore, real-corpus
  measurement on the device; screenshots 50-65. Each slice: `/code-review` + QA fixed, rest in BACKLOG.
- **Device trial 12-12 (IPA #36, 91 real files):** 31/91 parser failures, 2 wrong auto-accepts. **Slice 4.5b**
  (IPA #37): keyboard dismiss, recognition card on Home (screenshots 66-67), six parser rules (ADR 0031
  amendment), wrong-accept details in the private share; review 5 + QA fixes; CI green.
- **Slice 4.5c** (12-12, IPA #38): ADR 0034 recognition completeness: cover for review-confirmed and alias
  MusicBrainz matches, wake-up at the earliest deferred `rec_next_at` (card «Riprende da solo alle», screenshot
  68), MusicBrainz recording/release-group IDs + ISRC read from tags (Picard names), schema v5 (`isrc`,
  `enriched_at`), one-time enrichment of tagged tracks without album or cover (`rid:` / `isrc:` / fielded, fills
  only what is missing), Diagnostics «arricchiti N». `/code-review` x3: 9 findings fixed; CI green.
- **Device trial 2 (12-12, IPA #37, clean reinstall, 90 files; `reports/slice-4.5-prova.md`):** parser 19/91
  failures (≈ 79%); the 2 "wrong" accepts are measurement false negatives (real errors 0); recognition 50/90 in
  > 1 h because MusicBrainz shed ~50% of searches (503, probed from the PC). **Slice 4.5d** (12-12, IPA #40):
  ADR 0034 #7: 6 short retries within a 30 s own-wait budget, busy pause from 20 s, log line «providers» by host,
  precision ignores «(feat. …)» in catalog titles. `/code-review` 3 passes, 3 findings fixed; CI green; checklist H.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log. The user is installing IPA #40 and will paste results.
2. **Slice 4.5e** (`wip/slice-4.5e`, pushed, NOT on main; ADR 0034 #8): catalog-title guests «(feat. …)» become
   featured credits (`GuestBracket`, `AppliedMatch.credits`). First review: 3 findings fixed (deeb37c). Open: CI
   run 48984978279 (not checked); an unfinished second review flagged `GuestBracket.merge` dropping a guest whose
   name is a word inside a credited one («Khaled» vs «DJ Khaled»): skip only on exact folded match, add a test.
   Then CI, `/code-review` on main..HEAD, IPA, STATE, main (no UI change, no screenshots).
3. **Device, IPA #40 (4.5b-d):** the user installs it over #37 (schema 4 → 5 on launch), lets recognition finish,
   pastes the Diagnostics report (lines «Riconoscimento», «Corpus reale» with the number of automatic accepts)
   and the «providers» lines of the log (`Documents/Logs`). Then the rest of `docs/checklist-4.5.md` (backup with
   audio, delete + reinstall + restore, relink, 4.2-4.4 checks, F 4.5b, G 4.5c, H 4.5d).
4. Then: finish the Phase 4 report (`reports/phase-4.md`, DRAFT: fill the «da misurare» numbers; parser 79%, real
   wrong accepts 0; it proposes the end-to-end recognition result instead of the parser 95% floor, an ADR
   recalibrating SPEC 19 #5, and the Phase 5 plan); gate decision. Gate without Fable (ADR 0010).
5. Installed: IPA **#40** (4.5b-d, installed by the user at the end of s21 over #37; 90 real files).

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4).
- 12-06: Phase 3 gate passed; I-11..I-13 discarded; Phase 4 plan approved; C4 in parallel with 4.0-4.4, no installs
  until then. Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-11: C4 closes on the Diagnostics report after the auto-refresh re-sign; deliberate expiry skipped. C4 closed 12-11.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user: GitHub "Keep my email private" on? Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · usage
  credits off, advisor off · PC on, Sideloadly in the tray, iPhone on the
  cable now and then. After the 4.2 install, Documents is visible in Files: do not delete `Diagnostics/` (C4 sentinel).

## NON CONFERMATO and risks
Recognition: NON CONFERMATO real hit rate and enrichment hit rate (Picard tag names checked on Picard's source
only); MusicBrainz load shedding (4.5d not measured on the device); wake-up timer only in the foreground ·
Import: files of a cancelled Documents batch are remembered until their size changes · cancelled "Apri con"
copies stay in `Documents/Inbox/` · signing: expired-profile period never observed · MetricKit hang payloads ·
Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2
  failed tries; amber 70%, red 90%. Session starts (opus; session %/Fable %): s14 40/20 · s15 14/$4 · s16 6/9.
- 12-10 s17 · main agent on Fable 5.2 (the user's model choice) · planning only, no code changed · bar not noted.
- 12-11 s19 (opus, no Fable): start session 5% · week 56% · Fable 17%; end 12-12 not noted.
- 12-12 s20 (opus, no Fable): start session 0% · week 50% · Fable 5%; end not noted.
- 12-12 s21 (opus, no Fable): start session 14% · Fable 17% (reset tomorrow).
- 12-13 s22 (opus, no Fable): start session 0%.
