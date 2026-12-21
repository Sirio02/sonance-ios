# STATE
Updated: 2026-12-21 (s31) · Phase: **6 — Discover data** (plan in `reports/phase-5.md`) · `main` = 5.6 ·
**Now: close 6.1** (CI, QA, IPA #55, `main`; device checklist `docs/checklist-6.1.md`), then 6.2 artist images.

## Done
- **Phases 1-4** (11-30..12-13): `reports/phase-1.md`..`phase-4.md`; **gate 4 passed 12-13** (ADR 0035). PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Phase 4** (12-08..13, IPA #28-#42, ADR 0029-0035): library, import, recognition, browsing, backup; trials in
  `reports/slice-4.5-prova.md` (parser ≈ 79% on real names, real wrong accepts 0-1).
- **Slices 5.0-5.5** (12-14..20, IPA #43-#53, ADR 0036-0043): queue, `PlayerModel`, product player; disc of the
  track; mini-vinyl, quick actions, Barra classica; likes, lock screen, sleep timer; EQ, limiter, crossfade; in-app
  self-test; engine warm-up; 2.5 ms IO buffer, player menu, AirPlay. Device: 0 starved frames, 0 lost scratching,
  first play 73-104 ms (limit 150), a new track on a stopped engine 104.9 ms (limit 100, 5 ms accepted). Reports:
  `reports/slice-5.0-prova.md` .. `slice-5.5-prova.md`. Motto «Let it spin.» in every language.
- **Slice 5.6** (12-20..21, IPA **#54**, ADR 0044): a hand on a paused record wakes the engine and scratches.
  **Device 12-21: 17/19** (`reports/slice-5.6-prova.md`): paused scratch 1.72 s, wake 15 ms; touch to audio 32.1 ms
  (limit 32, not changed); a play over another app blocks the main actor 0.8 s (`docs/BACKLOG.md`).
- **Slices 6.0-6.1** (12-21, branch `wip/slice-6.0`, ADR 0045): Deezer not usable (terms), artist images from
  Wikimedia; how a reviewed track was confirmed (migration 7, ADR 0035 #5b); album page with the missing tracks
  from MusicBrainz, counter «7/12 in libreria» (migration 8). Review: 8 findings fixed. CI green in parts (macOS runners
  short on 12-21): unit 50898988143, UI rest 50904525804, UI heavy 50913440137; later commits touch no app code. IPA #55.

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask for `/usage`; the OK to push / CI / IPA / `main` holds for all of Phase 6 (12-21).
2. Close 6.1 with `slice-close`, then 6.2-6.5 (`reports/phase-5.md`). Flaky UI tests: `docs/BACKLOG.md`, Phase 5.
3. On resume: download IPA #55 (run 50924400059) as `Sonance-b55.ipa`, fast-forward `main`, send `docs/checklist-6.1.md`.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl ·
0039 ratings, lock screen, sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer ·
0044 paused hand · 0045 artist images, album tracklists (no Deezer)

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-21: OK to push / CI / IPA / `main` without asking for the whole of Phase 6. 5.6: by ear passed (no click,
  flick ok); touch to audio 32.1 ms accepted (limit 32 kept).
- 12-20: gate 5 proposals confirmed: 5.6 first; 5 ms over for a new track accepted (limit kept); no
  tonearm; brake/start/slip and I-04 in Phase 7; I-17 in Phase 6; I-01 in Phase 9; no report over the cable.
- 12-20: first play limit 150 ms (ADR 0043); speed and loudness to Phase 7.
- 12-19: 5.2b, 5.3a, 5.3b passed. Headphones' double press changes track with «±10 s» too: keep. New IPAs go to the
  user's Downloads as `Sonance-b<N>.ipa`. 5.3b: the crossfade applies to every automatic change, albums too.
- 12-17: after IPA #46: disc movable anywhere without moving the UI (fixed list end space, fixed A–Z leaving the
  bottom free); quick actions by press-slide-release; Barra classica ⏮ ⏭. Plan 5.2b approved.
- 12-16: the motto is always the English «Let it spin.» (ADR 0037 #7).
- 12-13: Phase 4 gate passed; ADR 0035 accepted; Phase 5 plan approved (5.0-5.4); I-14..I-16 discarded.
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4).
- 12-06: Phase 3 gate passed. Standing OK: the agent fast-forwards `main` at every slice end; skills on a third repeat.
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Open questions for the user: GitHub "Keep my email private" on? Era UI name.
## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · credits
  and advisor off · PC on, Sideloadly in the tray, iPhone on the cable at times · keep `Documents/Diagnostics/`.

## NON CONFERMATO and risks
Recognition: exact end-to-end count (estimate ≥ 80%, trials 3-4) and enrichment hit rate (Picard tag names
checked on Picard's source only); wake-up timer only in the foreground ·
Import: files of a cancelled Documents batch are remembered until their size changes · cancelled "Apri con"
copies stay in `Documents/Inbox/` · signing: expired-profile period never observed · MetricKit hang payloads ·
Wikimedia numeric limits · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30..12-13 (s1-s22): Fable only for 0B plan, s4 kernel, s9 Gate 0b, s17 planning; Phases 2-4 only after 2 failed
  tries; amber 70%, red 90%. Session starts (session/Fable %): s14 40/20 · s16 6/9 · s19 5/17 · s21 14/17 · s22 0/–.
- s23-s31 (12-14..21, opus, no Fable), session/Fable-week % at start: s23 2/0 · s25 1/6 · s29 37/6 · s30 0/0 · s31 8/4 (mid-session).
