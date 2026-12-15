# STATE
Updated: 2026-12-15 (s23) · Phase: **5 — Player and mini-vinyl** (plan in `reports/phase-4.md`) · `main` = 5.0b ·
**Next: slice 5.1 — cover as the disc label and pressing from the cover.**

## Done
- **Phases 1-4** (11-30..12-13): `reports/phase-1.md`..`phase-4.md`; **gate 4 passed 12-13** (ADR 0035). PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Phase 4 slices 4.0-4.5f** (12-08..12-13, IPA #28-#42; ADR 0029-0035, ARCHITECTURE): SQLite library, import,
  recognition, browsing, backup/restore; three device trials (`reports/slice-4.5-prova.md`): parser ≈ 79% on real
  names, MusicBrainz sheds ~50% (retries, ADR 0034 #7), real wrong accepts 0-1. Each slice: `/code-review` + QA
  fixed, rest in BACKLOG.
- **Slice 5.0** (12-14, IPA **#43**, ADR 0036): pure `PlaybackQueue` (repeat off/all/one, shuffle with artist
  spread, play next / add to queue, reorder, snapshot) replaces `SpikePlayer` + `LibraryPlayback`; engine window of
  3 extended gaplessly (`setUpcoming`, `onTrackChange`, `onQueueEnd`); `PlayerModel` with Now Playing + remote
  next/previous/scrub, queue saved in `queue.json` and restored paused; product player around the disc (title band,
  scrub bar, transport, shuffle/repeat/queue, «…» menu with the measuring tools), queue sheet, track context menu.
  Screenshots 70-73. `/code-review` 3 rounds (16 findings fixed: window races, unreadable library, launch prune,
  queue end past a short window); QA: top bar capped at XXXL, rest in BACKLOG. CI green. Device 12-14 (IPA #43,
  112 tracks): checklist 5.0 passed by ear, but Diagnostics «frame affamati 11547» (≈ 0.26 s; rule: 0).
- **Slice 5.0b** (12-15, IPA **#44**): cause = jumps and starts sent before the decoder had PCM at the target.
  Load / skip / seek / start now wait for a short decoded window at the target (old track keeps playing; 1 s
  deadline, `releasedUnready`); `setUpcoming` keeps a same-file next track; `onStarved` → log line and Diagnostics
  «affamati per evento». 9 background-feeding tests (`PlaybackEngineStarvationTests`), render path unchanged.
  `/code-review` 4 rounds (7 findings fixed). CI green. **Device 12-15 (IPA #44): 0 starved frames** over 114,714
  callbacks, max callback 0.15 ms; shell open p95 319 ms (`reports/slice-5.0-prova.md`).

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Device: IPA **#44** installed (5.0b verified 12-15: 0 starved frames, jumps fine by ear). Nothing pending on it.
3. **Slice 5.1** on `wip/slice-5.1` (from `main`): plan **approved 12-15** in `reports/slice-5.1-piano.md`; read it,
   ADR 0012/0024-0027, `.claude/rules/audio.md`; build (vinyl-ui-engineer: DiscModel/skin, splash; app-ui-engineer:
   Settings → Giradischi, generated demo covers), review, CI, QA, IPA (next #45).

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-15 s24: push, CI runs/reruns and the end-of-slice `main` fast-forward without asking, for session s24 only.
- 12-14: slice 5.0 plan approved; «Mi piace» deferred to 5.3; the mini-vinyl stays visible with an empty queue.
  Bash commands without asking for session s23 only.
- 12-15: 5.0b by ear: jumps fine. Slice 5.1 plan approved; track change = colour fade (slide-away judged in 5.2).
- 12-15: slice 5.0b before 5.1; git, push and CI reruns without asking, for session s23 only.
- 12-13: Phase 4 gate passed; ADR 0035 accepted; Phase 5 plan approved (5.0-5.4); I-14..I-16 discarded.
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
Recognition: exact end-to-end count (estimate ≥ 80%, trials 3-4) and enrichment hit rate (Picard tag names
checked on Picard's source only); wake-up timer only in the foreground ·
Import: files of a cancelled Documents batch are remembered until their size changes · cancelled "Apri con"
copies stay in `Documents/Inbox/` · signing: expired-profile period never observed · MetricKit hang payloads ·
Deezer ToS (Phase 6) · free-signing changes · library loss on Team ID change · personal data in a public repo.

## Fable log (date · agent · purpose · Fable bar)
- 11-30 0B plan 2% · 12-02 s4 kernel 5% · 12-05 s9 Gate 0b 8%. Phase 1 used 2/2; Phases 2-4 only after 2
  failed tries; amber 70%, red 90%. Session starts (opus; session %/Fable %): s14 40/20 · s15 14/$4 · s16 6/9.
- 12-10 s17 · main agent on Fable 5.2 (the user's model choice) · planning only, no code changed · bar not noted.
- 12-11 s19 (opus, no Fable): start session 5% · week 56% · Fable 17%; end 12-12 not noted.
- 12-12 s20-s21 (opus, no Fable): starts session 0%/14% · Fable 5%/17%; ends not noted.
- 12-13 s22 (opus, no Fable): start session 0%.
- 12-14..15 s23 (opus, no Fable): start session 2% · Fable 0%; end not noted.
- 12-15 s24 (opus, no Fable): start session 1% · Fable week 6%.
