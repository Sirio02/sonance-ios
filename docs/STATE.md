# STATE
Updated: 2026-12-24 (s32) · Phase: **8 — Discover** (plan approved 12-24: `reports/phase-8-piano.md`, ADR 0051) · `main` = 7.6 ·
**Now: slice 8.0**, not started. Branch `wip/slice-8.0`. No code yet.

## Done
- **Phases 1-4** (11-30..12-13, IPA up to #42, ADR 0001-0035): `reports/phase-1.md`..`phase-4.md`. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` =
  reference (the user's repo `sonance` is an unrelated PWA: never modify). Deferred findings: `docs/BACKLOG.md`.
- **Slices 5.0-5.5** (12-14..20, IPA #43-#53, ADR 0036-0043): queue, `PlayerModel`, product player; disc of the
  track; mini-vinyl, quick actions, Barra classica; likes, lock screen, sleep timer; EQ, limiter, crossfade; in-app
  self-test; engine warm-up; 2.5 ms IO buffer, player menu, AirPlay. Device: 0 starved frames, first play 73-104 ms
  (limit 150), a new track on a stopped engine 104.9 ms (5 ms over, accepted). `reports/slice-5.0-prova.md`..`5.5`.
- **Slice 5.6** (IPA #54, ADR 0044): paused scratch; touch to audio 32.1 ms accepted; a play over another app blocks the main actor 0.8 s
  (`docs/BACKLOG.md`). **Phase 6** (12-21..23, IPA #55-#59, ADR 0045-0047, `reports/phase-6.md`, `slice-6.4-prova.md`..`6.6`): missing tracks
  of an album, artist photos from Wikimedia or the phone, lyrics and karaoke, "Modifica dati" (migrations 7-12). **Gate 6 passed 12-23.**
- **Slices 7.0-7.2** (12-23..24, IPA **#60**, build run 51565332131, ADR 0048): listening history (migration 13), seven automatic
  playlists, the user's playlists with covers (migration 14, in the backup). Review: 3 findings fixed. CI run 51456094384.
  **Device 12-24: passed**, self-test 19/21, none failed (`reports/slice-7.2-prova.md`).
- **Slices 7.3-7.5** (12-23..24, IPA **#61**, build run 51604635385, ADR 0049, 0050): statistics, Disco dell'anno, postcard; even
  volume (migration 15), motor, speed, run-out groove, patina; language, space, credits; mood trial. Reviews: 7 findings
  fixed. CI run 51592851350. **Device 12-24: passed**, self-test 20/21, none failed (`reports/slice-7.5-prova.md`).
- **Slice 7.6** (12-24, IPA **#62**, build run 51649261801): mood trial removed. CI run 51633316168.
  **Device 12-24: passed**, self-test 20/21; memory 183 MB: not growth, the earlier maxima were read too rarely (`reports/slice-7.6-prova.md`).

## First step on resume (recommended: Opus 5.6, effort high; Fable: one use planned, see the plan)
1. Ask for `/usage`; the OK to push / CI / IPA / `main` and to call archive.org holds for all of Phase 8 (12-24).
2. Work in the main checkout on `wip/slice-8.0`. The worktree `agent-ad4cdce1db7bc8740` is no longer needed. `.claude/settings.json` has a
   local change made by the user on purpose (12-24: no question for curl and push): leave it, do not commit it.
3. **Before any code:** read the current terms of `archive.org/about/terms` in a browser (JavaScript page). If they forbid this use, stop, tell the user.
4. Slice 8.0 as in the plan: rules in `SonanceCore/Sources/Discover/`, provider in `SonanceServices`, memory reading in the self-test
   (`docs/BACKLOG.md`). Facts and queries of the source: `docs/API_NOTES.md`, "Discover". Then 8.1 pages, 8.2 guests, 8.3 adding, one IPA (#63).
5. CI helpers in `tmp/` (not in git): `rerun-until.sh <run>` reruns only the jobs that never got a Mac, `first-failure.sh <run>`.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl ·
0039 ratings, lock screen, sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer ·
0044 paused hand · 0045 artist images, tracklists (no Deezer) · 0046 lyrics, karaoke · 0047 editing any track ·
0048 plays, playlists · 0049 statistics, year record, postcard · 0050 loudness, speed, turntable · 0051 Discover: free music, no YouTube

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-24: Discover = niche free music only: Internet Archive with a Creative Commons licence, no YouTube at all, no Audius for now; the
  uncertainty on the site's terms is accepted (ADR 0051). Gate 7 passed. Subagents: Opus for audio, data, disc and reviews, smaller models for searches, documents, logs; the same analysis
  and proposal at every later gate. Phase 8: Fable where the architect finds it worth it (ADR 0010).
- 12-24: no mood playlists, the trial goes away: too complex and subjective (ADR 0048). 12-23: gate 6 passed, Phase 7 plan approved.
- 12-22: edit title and artists of any track (ADR 0047). Karaoke lights the whole line, no progressive fill. Yes to an artist photo chosen from the phone.
- 12-22: karaoke = small disc on top, text below, no scratch meanwhile, full-screen text; lyrics looked for only when
  opened (and for the next queued track); a small mark on the tracks with downloaded lyrics.
- 12-20: gate 5 proposals confirmed: 5 ms over for a new track accepted; no tonearm; I-01 in Phase 9; no report over the cable; first play limit 150 ms.
- 12-19: headphones' double press changes track with «±10 s» too: keep. New IPAs go to the
  user's Downloads as `Sonance-b<N>.ipa`. The crossfade applies to every automatic change, albums too.
- 12-17: disc movable anywhere without moving the UI. 12-16: motto always «Let it spin.». 12-08: `libsqlite3-dev` on the Linux runner; cable
  import = iTunes File Sharing inbox (ADR 0022 #4).
- 12-06: Standing OK: the agent fast-forwards `main` at every slice end; skills on a third repeat.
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
Seconds per track of the loudness measure · Wikimedia numeric limits · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30..12-13 (s1-s22): Fable only for 0B plan, s4 kernel, s9 Gate 0b, s17 planning; Phases 2-4 only after 2 failed
  tries; amber 70%, red 90%. Session starts (session/Fable %): s14 40/20 · s16 6/9 · s19 5/17 · s21 14/17 · s22 0/–.
- s23-s32 (12-14..22, opus, no Fable), session/Fable-week % at start: s23 2/0 · s25 1/6 · s29 37/6 · s30 0/0 · s31 8/4 · s32 0/5.
