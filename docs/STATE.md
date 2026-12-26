# STATE
Updated: 2026-12-26 (s36) · Phase: **9 — Finishing** (plan approved 12-26: `reports/phase-9-piano.md`) · `main` = 9.1 ·
**Gate 8 passed 12-26** (`reports/phase-8.md`). **Now: the user tries IPA #64** (step 1), then slice 9.2.

## Done
- **Phases 1-4** (11-30..12-13, IPA up to #42, ADR 0001-0035): `reports/phase-1.md`..`phase-4.md`. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` =
  reference (the user's repo `sonance` is an unrelated PWA: never modify). Deferred findings: `docs/BACKLOG.md`.
- **Phase 5** (12-14..20, IPA #43-#54, ADR 0036-0044, `reports/slice-5.0-prova.md`..`5.6`): queue, `PlayerModel`, product player, disc of the track,
  mini-vinyl, likes, lock screen, sleep timer, EQ, crossfade, self-test, warm-up, paused scratch. Device: 0 starved frames, first play 73-104 ms (limit 150),
  a new track on a stopped engine 104.9 ms, touch to audio 32.1 ms: accepted.
- **Phase 6** (12-21..23, IPA #55-#59, ADR 0045-0047, `reports/phase-6.md`, `slice-6.4-prova.md`..`6.6`): missing tracks of an album, artist photos, lyrics
  and karaoke, "Modifica dati" (migrations 7-12). **Gate 6 passed 12-23.**
- **Phase 7** (12-23..24, IPA **#60-#62**, ADR 0048-0050, `reports/slice-7.2-prova.md`, `7.5`, `7.6`): listening history (migration 13), automatic and own
  playlists (14), statistics, Disco dell'anno, postcard, even volume (15), motor, speed, run-out groove, patina, space, credits; mood trial removed. **Device
  12-24: passed**, self-test 20/21, none failed; memory 183 MB: not growth, the earlier maxima were read too rarely.
- **Slice 8.0** (12-24, no IPA): Discover without UI: rules, names, draw, `DiscoverProvider`; the self-test reads the memory peak iOS keeps. Terms of the site
  read: they do not forbid this use (ADR 0051). **8.1, 8.2** (12-25, no IPA, ADR 0052): its pages; a record plays as a guest that leaves no trace.
- **Slice 8.3** (12-26, IPA #63, ADR 0053): a record of Discover into the library (migration 16). Fable review: 8 findings, 6 fixed,
  F8 left (backlog), F3 to measure: `reports/slice-8.3-fable.md`. CI run 51863377258 green, 9 of 9. **Device 12-26: passed**,
  self-test 20/21, none failed; memory 174 MB in the test, 191 MB at the report (limit 200): `reports/slice-8.3-prova.md`.
- **Slices 9.0, 9.1** (12-26, IPA **#64**, ADR 0054-0056): widget and background task removed, PCM memory given back, play over another app without a freeze;
  **tracks can be deleted** (row, album, several, player; migration 17: an ID is never given twice). CI run 51981478895 green, 9 of 9. Device: not tried yet.

## First step on resume
1. **Device test of #64**: `reports/slice-9.1-prova.md` (backup first: the database goes to version 17). To measure: `selftest: memory` with `audio=`
   (goal: under 175 MB at the report, 191 in #63), a play over another app without a freeze. The user sends the report and the whole log file.
2. **Slice 9.2** (can start before the answer): big import, 1,000 and 10,000 fake files in a separate test library. Then 9.3-9.5 as in the plan.
3. **CI:** the UI shards never settle in their 6 min (`diagnosticd`, `apsd`, `mdworker`, not the app) and pass all the same: the wait stays, it prevents false
   failures. A shard may wait for a Mac in vain (0 steps): `bash tmp/rerun-until.sh <run>`, session open; `tmp/first-failure.sh <run>` (both not in git).
4. The OK to push / CI / IPA / `main` holds for all of Phase 9 (12-26). `.claude/settings.json` has a local change of the user: never commit it.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage root · 0023 CI gates ·
0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031 recognition implementation · 0032 library browsing · 0033
backup/restore · 0034 recognition completeness · 0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036
playback queue · 0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl · 0039 ratings, lock screen,
sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer · 0044 paused hand · 0045 artist images,
tracklists (no Deezer) · 0046 lyrics, karaoke · 0047 editing any track · 0048 plays, playlists · 0049 statistics, year record, postcard ·
0050 loudness, speed, turntable · 0051 Discover · 0052 guest tracks · 0053 adding a record ·
0054 no extension, no background task · 0055 PCM memory, play over another app · 0056 deleting tracks

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is grouped per folder as "Various Artists"; side
  files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-26: Phase 9 plan approved, plus: tracks can be deleted (9.1; their plays go too, statistics included), the welcome pages can be seen again from Impostazioni, the widget goes.
- 12-26: gate 8 passed. Phase 9: Sonnet for simple pages, Opus for audio, data, disc and reviews, Fable once for the final review. Artist photos and
  lyrics stay looked up by name for music of Discover too (O1). I-01: a trial to look at first, memory measured.
- 12-26: a queue of guests goes on from the library by itself once the record is in, except the track on the disc (ADR 0053 #9).
- 12-25: "Ascolta" lets the music that plays go on until the track is ready; the first track is brought ahead on Wi-Fi only (ADR 0052).
- 12-24: Discover = niche free music only: Internet Archive with a Creative Commons licence, no YouTube at all, no Audius for now; the uncertainty on the
  site's terms is accepted (ADR 0051). Gate 7 passed. Subagents: Opus for audio, data, disc and reviews, smaller models for searches, documents, logs; the
  same analysis and proposal at every later gate. No mood playlists (ADR 0048). Phase 8: Fable where the architect finds it worth it (ADR 0010).
- 12-22: edit title and artists of any track (ADR 0047). Karaoke lights the whole line, no progressive fill. Yes to an artist photo chosen from the phone.
- 12-22: karaoke = small disc on top, text below, no scratch meanwhile, full-screen text; lyrics looked for only when opened (and for the next track);
  a small mark on tracks that have them. 12-06: Standing OK: the agent fast-forwards `main` at every slice end; skills on a third repeat.
- 12-20: gate 5 proposals confirmed: 5 ms over for a new track accepted; no tonearm; I-01 in Phase 9; no report over the cable; first play limit 150 ms.
- 12-19: headphones' double press changes track with «±10 s» too: keep. New IPAs go to the user's Downloads as `Sonance-b<N>.ipa`. The crossfade applies to
  every automatic change, albums too.
- 12-17: disc movable anywhere without moving the UI. 12-16: motto always «Let it spin.». 12-08: `libsqlite3-dev` on the Linux runner; cable import = iTunes
  File Sharing inbox (ADR 0022 #4).
- 12-05: no fingerprint for now; library **mostly untagged** → recognition is the main path.

## Standing reminders for the user (open questions: GitHub "Keep my email private" on? Era UI name)
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Background App Refresh on · credits and advisor off · PC on, Sideloadly in the
  tray, iPhone on the cable at times · keep `Documents/Diagnostics/`.

## NON CONFERMATO and risks
Recognition: exact end-to-end count (estimate ≥ 80%, trials 3-4) and enrichment hit rate (Picard tag names checked on Picard's source only);
wake-up timer only in the foreground · import: files of a cancelled Documents batch are remembered until their size changes · cancelled
"Apri con" copies stay in `Documents/Inbox/` · signing: expired-profile period never observed · MetricKit hang payloads · seconds per track
of the loudness measure · Wikimedia numeric limits · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30..12-13 (s1-s22): Fable only for 0B plan, s4 kernel, s9 Gate 0b, s17 planning; Phases 2-4 only after 2 failed tries; amber 70%, red 90%. Session starts
  (session/Fable %): s14 40/20 · s16 6/9 · s19 5/17 · s21 14/17 · s22 0/–.
- s23-s33 (12-14..24, opus, no Fable), session/Fable-week % at start: s23 2/0 · s25 1/6 · s29 37/6 · s30 0/0 · s31 8/4 · s32 0/5.
- s36 (12-25, main session on Fable 5.2): read-only review of slice 8.3, no subagents; session and Fable week both < 3% at start.
