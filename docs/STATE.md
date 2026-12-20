# STATE
Updated: 2026-12-20 (s30) · Phase: **5 — Player and mini-vinyl** (plan in `reports/phase-4.md`) · `main` = 5.4b ·
**Now: slice 5.5 on `wip/slice-5.5` (IO buffer, player menu); then `reports/phase-5.md` and the Phase 5 gate.**

## Done
- **Phases 1-4** (11-30..12-13): `reports/phase-1.md`..`phase-4.md`; **gate 4 passed 12-13** (ADR 0035). PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Phase 4** (12-08..13, IPA #28-#42, ADR 0029-0035): library, import, recognition, browsing, backup; trials in
  `reports/slice-4.5-prova.md` (parser ≈ 79% on real names, real wrong accepts 0-1).
- **Slices 5.0-5.1** (12-14..16, IPA #43-#45, ADR 0036-0037): playback queue, `PlayerModel` (Now Playing, remote
  commands), product player and queue sheet; the disc of the track (`PressingResolver`, cover label, 0.4 s fade,
  Impostazioni → Giradischi, splash). Device: **0 starved frames**, shell open p95 319 ms, pressing apply ≤ 0.21 ms
  (`reports/slice-5.0-prova.md`, `slice-5.1-prova.md`). Motto «Let it spin.» in every language.
- **Slices 5.2-5.2b** (12-16..18, IPA #46-#47, ADR 0038): product mini-vinyl, quick actions, Barra classica. Device: passed.
- **Slice 5.3a** (12-19, IPA #48, ADR 0039): likes, shuffle weight, lock screen, sleep timer. Device: passed.
- **Slice 5.3b** (12-19, IPA **#49**, ADR 0040): EQ and limiter in the render block, crossfade 0-12 s tied to the platter.
  **Device 12-19: passed** (`reports/slice-5.3b-prova.md`): 0 starved, callback max 0.17 ms, drag 2/1395 dropped.
- **Slice 5.4a** (12-19..20, IPA **#50**, ADR 0041, plan `reports/slice-5.4-piano.md`): in-app self-test (Avanzate →
  Autotest: automatic part, then a real finger), vinyl counter corrected, play to sound, longest background run,
  accessibility audit in CI, 44 pt buttons, themed secondary text. CI green. **Device 12-20: 16/17**
  (`reports/slice-5.4-prova.md`): 0 starved, 0 frames lost scratching, touch to audio 31.9 ms; first play fails.
- **Slice 5.4b** (12-20, IPA **#52**, #51 cancelled, ADR 0042): engine built off main after the launch, one file per
  load, session activated only by a play, step times in the log; flaky audio test fixed. **Device 12-20: 16/17**, 74 min locked, first play 121-166 ms.

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask for `/usage`. Push / CI / IPA / `main` without asking: granted 12-20 until the end of 5.5.
2. Slice 5.5 (plan approved 12-20): 2.5 ms IO buffer in the foreground only, also before the first play; first play after
   a launch <= 150 ms, others <= 100 (ADR 0043); menu: album, artist, info, share; AirPlay button. Then `slice-close`.
3. Device: `docs/checklist-5.5.md`. First play over 150 ms = not passed: the user decides at the gate.
4. `reports/phase-5.md` (SPEC 19 #1-#4, #12, #15), then the Phase 5 gate with the open choices in `docs/BACKLOG.md`.
   Known flaky: `testLikeAndSleepTimer`. A wait command's exit code is not the CI outcome: read the conclusion.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl ·
0039 ratings, lock screen, sleep timer, five quick actions · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-20: 5.4b passed but the first play (limit 150 ms after one more try); speed and loudness to Phase 7.
- 12-19: plan of 5.4 approved (self-test, SPEC 19 closure; normalization, AirPlay, speed, share left to the gate).
- 12-19: 5.2b, 5.3a, 5.3b passed. Headphones' double press changes track with «±10 s» too: keep. New IPAs go to the
  user's Downloads as `Sonance-b<N>.ipa`. 5.3b: the crossfade applies to every automatic change, albums too.
- 12-17: after IPA #46: disc movable anywhere without moving the UI (fixed list end space, fixed A–Z leaving the
  bottom free); quick actions by press-slide-release; Barra classica ⏮ ⏭. Plan 5.2b approved.
- 12-16: 5.1 device test passed; the motto is always the English «Let it spin.» (ADR 0037 #7). Slice 5.2 plan
  approved as written. Push/CI/`main` without asking is granted per session only (s23-s26): ask again.
- 12-14..15: 5.0 and 5.1 plans approved (mini-vinyl visible with an empty queue; track change = colour fade).
- 12-13: Phase 4 gate passed; ADR 0035 accepted; Phase 5 plan approved (5.0-5.4); I-14..I-16 discarded.
- 12-08: Installation Request OK: `libsqlite3-dev` on the Linux CI runner (ADR 0029). Cable import = Documents
  inbox filled by iTunes File Sharing, no "Apple Devices" app (ADR 0022 #4).
- 12-06: Phase 3 gate passed; I-11..I-13 discarded; Phase 4 plan approved; C4 in parallel with 4.0-4.4, no installs
  until then. Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-11: C4 closes on the Diagnostics report after the auto-refresh re-sign; deliberate expiry skipped. C4 closed 12-11.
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
Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30..12-13 (s1-s22): Fable only for 0B plan 2% · s4 kernel 5% · s9 Gate 0b 8% · s17 planning (main agent,
  bar not noted). Phase 1 used 2/2; Phases 2-4 only after 2 failed tries; amber 70%, red 90%. Session starts
  (session/Fable %): s14 40/20 · s15 14/$4 · s16 6/9 · s19 5/17 · s20-21 0/5, 14/17 · s22 0/–.
- s23-s30 (12-14..20, opus, no Fable), session/Fable-week % at start: s23 2/0 · s24 1/6 · s25 1/6 · s28 0/4 (end 34/6) · s29 37/6 · s30 0/0.
