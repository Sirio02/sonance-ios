# STATE
Updated: 2026-12-25 (s35) · Phase: **8 — Discover** (plan approved 12-24: `reports/phase-8-piano.md`, ADR 0051) · `main` = 8.2 ·
**Now: slice 8.3** (a record of Discover into the library, ADR 0053), code done and reviewed once; **Fable review, last full CI, IPA to do**. Branch `wip/slice-8.3`.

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
  read: they do not forbid this use (ADR 0051). Review: 15 findings fixed.
- **Slices 8.1, 8.2** (12-25, no IPA, ADR 0052): the pages of Discover; a record plays on the disc as a guest that leaves no trace.

## First step on resume: the Fable review (a session on Fable), then Opus 5.6, effort high
1. **Fable session, review only** (the one use planned, ADR 0010): ask for `/usage`, not from 70% on; log it below. Read
   `git diff dc2fae7..HEAD -- App/Sources src/*/Sources` (3,100 lines) with ADR 0052 and 0053, no subagents, no edits. First `GuestShelf`,
   `DiscoverKeeper`, `PlayerModel`, `GuestFetcher`, `KeptRecord`, `LibraryStore+Origin`, `Importer+Drain`. Look for: races between
   listening, adding and importing; a record left half way by a closed app, lost Wi-Fi, full disk, restore; tracks or covers lost or
   doubled; a guest that leaves traces. Findings into `reports/slice-8.3-fable.md` (Italian), commit, back to Opus.
2. **Opus:** fix the findings, `/code-review` on those commits, push, `gh workflow run ci.yml --ref wip/slice-8.3` (cancel the push run it
   doubles), QA only of the shots that change, IPA #63 to Downloads, checklist `reports/slice-8.3-prova.md`, `main`. The user makes an app
   backup before installing: migration 16 does not go back.
3. **CI so far:** app code of `92663ec` passed every job and UI test at least once. The ten UI failures of 12-25 fell in the first minutes of
   a shard on a loaded Simulator, no defect of the app found; the last fix (long press of 4 s) never ran yet. The shards wait up to 6 min
   and print what holds the machine (ADR 0023): read it at the next run.
4. **Defects for gate 8**, all fixed: pages by Sonnet 17 (6 read by Opus, 7 by
   `/code-review`, 4 by QA; at least 3 from the brief or older code); 8.2 (Opus) 15 by two `/code-review`; 8.3 (Opus) 8 by
   `/code-review`, 1 by the compiler, 0 by QA. Add Fable's.
5. The OK to push / CI / IPA / `main` and to call archive.org holds for all of Phase 8 (12-24). `.claude/settings.json` has a local change of the
   user: never commit it. In `tmp/` (not in git): `rerun-until.sh <run>` (only the jobs that never got a Mac), `first-failure.sh <run>`.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage root · 0023 CI gates ·
0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031 recognition implementation · 0032 library browsing · 0033
backup/restore · 0034 recognition completeness · 0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036
playback queue · 0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl · 0039 ratings, lock screen,
sleep timer · 0040 EQ, limiter, crossfade · 0041 self-test · 0042 warm-up · 0043 IO buffer · 0044 paused hand · 0045 artist images,
tracklists (no Deezer) · 0046 lyrics, karaoke · 0047 editing any track · 0048 plays, playlists · 0049 statistics, year record, postcard ·
0050 loudness, speed, turntable · 0051 Discover · 0052 guest tracks · 0053 adding a record

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is grouped per folder as "Various Artists"; side
  files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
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
