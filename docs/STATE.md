# STATE
Updated: 2026-12-23 (s32) · Phase: **6 — Discover data** (plan in `reports/phase-5.md`) · `main` = 6.5 ·
**Now: slice 6.6** on `wip/slice-6.6` ("Modifica dati" on any track, ADR 0047), then criteria #7 and #8 and gate 6.

## Done
- **Phases 1-4** (11-30..12-13, IPA up to #42, ADR 0001-0035): `reports/phase-1.md`..`phase-4.md`; gate 4 passed
  12-13; recognition trials in `reports/slice-4.5-prova.md`. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` =
  reference (the user's repo `sonance` is an unrelated PWA: never modify). Deferred findings: `docs/BACKLOG.md`.
- **Slices 5.0-5.5** (12-14..20, IPA #43-#53, ADR 0036-0043): queue, `PlayerModel`, product player; disc of the
  track; mini-vinyl, quick actions, Barra classica; likes, lock screen, sleep timer; EQ, limiter, crossfade; in-app
  self-test; engine warm-up; 2.5 ms IO buffer, player menu, AirPlay. Device: 0 starved frames, first play 73-104 ms
  (limit 150), a new track on a stopped engine 104.9 ms (5 ms over, accepted). `reports/slice-5.0-prova.md`..`5.5`.
- **Slice 5.6** (12-20..21, IPA **#54**, ADR 0044): a hand on a paused record wakes the engine and scratches.
  **Device 12-21: 17/19** (`reports/slice-5.6-prova.md`): paused scratch 1.72 s, wake 15 ms; touch to audio 32.1 ms
  (limit 32, not changed); a play over another app blocks the main actor 0.8 s (`docs/BACKLOG.md`).
- **Slices 6.0-6.1** (12-21, IPA #55, ADR 0045): Deezer not usable (terms); how a reviewed track was confirmed
  (migration 7, ADR 0035 #5b); album page with the missing tracks from MusicBrainz, «7/12 in libreria» (migration 8).
  **Device 12-22:** three findings, all solved in 6.2 (album opened in airplane mode: cause not proven).
- **Slice 6.2** (12-22, IPA **#56**): artist photos from Wikimedia with credits (migration 9), open pages ask again by
  themselves, "Manca" label, playing mark in the lists. CI run 51020564096. **Device 12-22: passed**, no
  namesakes, 11 photos of 16 artists; first play 167 ms (limit 150, one sample): look again in the next self-test.
- **Slices 6.3-6.4** (12-22, IPA **#57**, ADR 0046): lyrics from LRCLIB (migration 10), karaoke with the small disc,
  full screen, mark in the lists, self-test step. **Device 12-22: passed**, self-test 20/20 (`reports/slice-6.4-prova.md`).
- **Slice 6.5** (12-22, IPA **#58**, build run 51177109321): whole-line karaoke, wider lyrics search (ADR 0046 #2), artist
  photo from the phone (ADR 0045 #7), migrations 11-12. CI run 51159214634. **Device 12-22: passed**, self-test 20/20
  (`reports/slice-6.5-prova.md`).

## First step on resume (recommended: Opus 5.6, effort high; Fable per ADR 0010 table)
1. Ask for `/usage`; the OK to push / CI / IPA / `main` holds for all of Phase 6 (12-21).
2. Close 6.6: code done, 10 review findings fixed. Read full CI run 51195383193 (rerun jobs with 0 steps), look at screenshots
   154-156, then IPA #59 from `wip/slice-6.6`, `main`, `docs/checklist-6.6.md` to the user. Then finish `reports/phase-6.md` (draft), gate 6.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl ·
0039 ratings, lock screen, sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer ·
0044 paused hand · 0045 artist images, tracklists (no Deezer) · 0046 lyrics, karaoke · 0047 editing any track

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-22: edit title and artists of any track (ADR 0047). Karaoke lights the whole line, no progressive fill. Yes to an artist photo chosen from the phone.
- 12-22: karaoke = small disc on top, text below, no scratch meanwhile, full-screen text; lyrics looked for only when
  opened (and for the next queued track); a small mark on the tracks with downloaded lyrics.
- 12-21: OK to push / CI / IPA / `main` for all of Phase 6; touch to audio 32.1 ms accepted (limit 32 kept).
- 12-20: gate 5 proposals confirmed: 5.6 first; 5 ms over for a new track accepted (limit kept); no
  tonearm; brake/start/slip and I-04 in Phase 7; I-17 in Phase 6; I-01 in Phase 9; no report over the cable; first play
  limit 150 ms (ADR 0043); speed and loudness to Phase 7.
- 12-19: 5.2b, 5.3a, 5.3b passed. Headphones' double press changes track with «±10 s» too: keep. New IPAs go to the
  user's Downloads as `Sonance-b<N>.ipa`. 5.3b: the crossfade applies to every automatic change, albums too.
- 12-17: after IPA #46: disc movable anywhere without moving the UI (fixed list end space, fixed A–Z leaving the
  bottom free); quick actions by press-slide-release; Barra classica ⏮ ⏭. Plan 5.2b approved.
- 12-16: the motto is always the English «Let it spin.» (ADR 0037 #7). 12-13: Phase 4 gate passed; ADR 0035 accepted; Phase 5 plan approved (5.0-5.4); I-14..I-16 discarded.
- 12-08: OK to `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = iTunes File Sharing inbox (ADR 0022 #4).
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
- s23-s32 (12-14..22, opus, no Fable), session/Fable-week % at start: s23 2/0 · s25 1/6 · s29 37/6 · s30 0/0 · s31 8/4 (mid-session) ·
  s32 0/5.
