# STATE
Updated: 2026-12-16 (s24) · Phase: **5 — Player and mini-vinyl** (plan in `reports/phase-4.md`) · `main` = 5.1 ·
**Next: slice 5.2 — product mini-vinyl and transition (plan `reports/slice-5.2-piano.md`, approved 12-16).**

## Done
- **Phases 1-4** (11-30..12-13): `reports/phase-1.md`..`phase-4.md`; **gate 4 passed 12-13** (ADR 0035). PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Phase 4 slices 4.0-4.5f** (12-08..12-13, IPA #28-#42; ADR 0029-0035, ARCHITECTURE): SQLite library, import,
  recognition, browsing, backup/restore; three device trials (`reports/slice-4.5-prova.md`): parser ≈ 79% on real
  names, MusicBrainz sheds ~50% (retries, ADR 0034 #7), real wrong accepts 0-1. Each slice: `/code-review` + QA
  fixed, rest in BACKLOG.
- **Slices 5.0-5.0b** (12-14..15, IPA #43-#44, ADR 0036): pure `PlaybackQueue`, engine window extended gaplessly,
  `PlayerModel` (Now Playing, remote commands, queue saved), product player and queue sheet; jumps wait for decoded
  PCM at the target. Device 12-15 (#44): **0 starved frames**, callback max 0.15 ms, shell open p95 319 ms
  (`reports/slice-5.0-prova.md`).
- **Slice 5.1** (12-15, IPA **#45**, ADR 0037): the disc of the track: pure `PressingResolver` (cover / low chroma
  / no cover / brand / classic black / 7 fixed tints), album palette with the track (computed at first play when
  missing), cover label, next texture pre-rendered, 0.4 s fade, Impostazioni → Giradischi, code-made demo covers,
  splash, Diagnostics lines. **Device 12-16: passed**, 0 starved frames, apply on main max 0.21 ms
  (`reports/slice-5.1-prova.md`). Motto «Let it spin.» in every language (12-16, committed, CI pending).

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask the user to paste `/usage`; note it in the Fable log. Push / CI / `main` authorization was s24 only: ask again.
2. Close the motto change (12-16): CI run `49679407222` on `wip/slice-5.1` was still running at handoff (macOS
   runners were scarce: rerun jobs "not acquired by Runner" with `gh run rerun <id> --failed`). Local commit
   `7e612d1` (plan approved) is not pushed. When green: push `wip/slice-5.1`, fast-forward `main`
   (`origin/main` = `92e8623` = 5.1 without the motto commits). No IPA for it: the motto ships with 5.2.
3. Device: IPA **#45** installed (5.1 verified 12-16). Nothing pending on it.
4. **Slice 5.2** on `wip/slice-5.2` (from the updated `main`): plan `reports/slice-5.2-piano.md` (approved 12-16);
   read it, SPEC 7.6 (lines 254-263), SPEC 19 #15, ADR 0017/0018/0027, BACKLOG Phase 5. Agents: vinyl-ui
   (parking, long press, sizes, scroll translucency, swipe track change, transition/drops), app-ui (list
   clearance, search and A–Z, Barra classica, settings, screenshots), ci-release (UI smoke split in two jobs);
   me: `ShellModel` anchors and clearance, Diagnostics (launch / idle / drag drops), ADR 0038. Brief each agent
   to keep within ~50 turns and to list shared files it may touch (two agents edited in parallel in 5.1).

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash)

## ASSUNTO (defaults applied, not confirmed by the user)
- Mixed MP3/M4A/FLAC (real files: M4A). 60 Hz test device (iPhone 15, iOS 26.2.1). Slip mode off by default.
- Import (ADR 0030): Documents-inbox originals deleted after ingest; a compilation without album-artist tags is
  grouped per folder as "Various Artists"; side files (images, m3u, cue, log, nfo) skipped silently.

## Decided by the user
- 12-16: 5.1 device test passed; the motto is always the English «Let it spin.» (splash and brand disc, ADR
  0037 #7). Slice 5.2 plan approved as written (Barra classica and swipe track change included). s25: push/CI/
  `main` without asking granted for this session only.
- 12-14..15: 5.0 plan approved («Mi piace» in 5.3, mini-vinyl visible with an empty queue); 5.0b before 5.1;
  5.1 plan approved (track change = colour fade). Push/CI/`main` without asking was granted per session (s23,
  s24) only: ask again in a new session.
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
- 12-14..15 s23 (opus, no Fable): start session 2% · Fable 0%; end not noted.
- 12-15..16 s24 (opus, no Fable): start session 1% · Fable week 6%; end not noted.
- 12-16 s25 (opus, no Fable): start session 1% · Fable week 6%.
