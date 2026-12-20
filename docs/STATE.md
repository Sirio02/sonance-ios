# STATE
Updated: 2026-12-20 (s30) · Phase: **5 — Player and mini-vinyl** (plan in `reports/phase-4.md`) · `main` = 5.5 ·
**Now: slice 5.6** (branch `wip/slice-5.6`, ADR 0044), then the Phase 5 gate (`reports/phase-5.md`).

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
  load, session activated only by a play, step times in the log; flaky audio test fixed.
  **Device 12-20: 16/17**, 74 min locked, first play 121-166 ms.
- **Slice 5.5** (12-20, IPA **#53**, ADR 0043): 2.5 ms IO buffer in the foreground only, first play limit 150 ms; player
  menu (album, artist, info, share), AirPlay button, library pages by value. **Device 12-20: passed by hand, 15/17**
  (`reports/slice-5.5-prova.md`): first play 73-104 ms; a new track on a stopped engine 104.9 ms (limit 100).

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask for `/usage`. Push / CI / IPA / `main` without asking: allowed until the end of 5.6, then ask again.
2. Slice 5.6 code is done and pushed (`wip/slice-5.6`, review fixed, checklist walked, docs and
   `docs/checklist-5.6.md` written). Read full CI **50690123009** (`conclusion`); UI flakes: rerun `--failed`. The
   self-test row is a text attachment `selftest-scratch-in-pausa` (last: 1.72 s of 1.72, SUPERATO). Then
   `slice-close` from step 5: QA of both shards' screenshots, IPA (#54) to Downloads, STATE Done entry, `main`.
3. Phase 6 (plan in `reports/phase-5.md`, approved). Known flaky: `testLikeAndSleepTimer`.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl ·
0039 ratings, lock screen, sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer · 0044 paused hand

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-20: gate 5 proposals all confirmed: 5.6 first; the 5 ms over for a new track accepted, limit unchanged; no tonearm in
  the player; brake/start/slip and I-04 in Phase 7; I-17 in Phase 6; I-01 seen again in Phase 9; no report over the cable.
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
Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30..12-13 (s1-s22): Fable only for 0B plan 2% · s4 kernel 5% · s9 Gate 0b 8% · s17 planning (main agent,
  bar not noted). Phase 1 used 2/2; Phases 2-4 only after 2 failed tries; amber 70%, red 90%. Session starts
  (session/Fable %): s14 40/20 · s15 14/$4 · s16 6/9 · s19 5/17 · s20-21 0/5, 14/17 · s22 0/–.
- s23-s30 (12-14..20, opus, no Fable), session/Fable-week % at start: s23 2/0 · s24 1/6 · s25 1/6 · s28 0/4 (end 34/6) · s29 37/6 · s30 0/0.
