# STATE
Updated: 2026-12-16 (s25) · Phase: **5 — Player and mini-vinyl** (plan in `reports/phase-4.md`) · `main` = 5.2 ·
**Next: device checklist 5.2 on IPA #46 (`docs/checklist-5.2.md`), then the 5.3 plan.**

## Done
- **Phases 1-4** (11-30..12-13): `reports/phase-1.md`..`phase-4.md`; **gate 4 passed 12-13** (ADR 0035). PUBLIC repo
  `github.com/Sirio02/sonance-ios`, `main` = reference (the user's repo `sonance` is an unrelated PWA: never modify).
  Deferred QA/review findings by phase: `docs/BACKLOG.md`.
- **Phase 4** (12-08..13, IPA #28-#42, ADR 0029-0035): library, import, recognition, browsing, backup; trials in
  `reports/slice-4.5-prova.md` (parser ≈ 79% on real names, real wrong accepts 0-1).
- **Slices 5.0-5.0b** (12-14..15, IPA #43-#44, ADR 0036): pure `PlaybackQueue`, engine window extended gaplessly,
  `PlayerModel` (Now Playing, remote commands, queue saved), product player and queue sheet; jumps wait for decoded
  PCM at the target. Device 12-15 (#44): **0 starved frames**, callback max 0.15 ms, shell open p95 319 ms
  (`reports/slice-5.0-prova.md`).
- **Slice 5.1** (12-15, IPA **#45**, ADR 0037): the disc of the track: pure `PressingResolver` (cover / low chroma
  / no cover / brand / classic black / 7 fixed tints), album palette with the track (computed at first play when
  missing), cover label, next texture pre-rendered, 0.4 s fade, Impostazioni → Giradischi, code-made demo covers,
  splash, Diagnostics lines. **Device 12-16: passed**, 0 starved frames, apply on main max 0.21 ms
  (`reports/slice-5.1-prova.md`). Motto «Let it spin.» in every language (12-16, ships with 5.2).
- **Slice 5.2** (12-16, IPA **#46**, ADR 0038): product mini-vinyl: pure placement (S/M/L, parking, clearance bands,
  quick-action arc, track swipe classifier), reserved bands (148 pt top, 80 pt above the tab bar),
  `.miniVinylClearance()` on every list (margin measured per scroll view), fling translucency, long press
  (Precedente / Coda / Successivo), Barra classica, swipe track change with a slide, player prewarmed behind the
  splash, ShellLab windows launch / transition / drag / scroll / idle (first open apart), UI smoke in two shards.
  `/code-review` (5 findings) and QA (search field, Libreria picker, last row) fixed; rest in BACKLOG. Not yet on
  the device.

## First step on resume (recommended: Opus 5.5, effort high; Fable per ADR 0010 table)
1. Ask the user to paste `/usage`; note it in the Fable log. Push / CI / `main` authorization was s25 only: ask again.
2. Device: install IPA **#46** (Sideloadly, `docs/SIDELOAD_WINDOWS.md`) and walk `docs/checklist-5.2.md` with the
   user; write `reports/slice-5.2-prova.md` from the Diagnostics report (first open ≤ 350 ms, drag 0 dropped frames,
   idle hitches with context). Not confirmed until then: long press next to drag / tap / double tap, the slide's
   one-frame jump, the prewarm's effect, the queue sheet from the overlay (`docs/API_NOTES.md` 5.2).
3. Then the **5.3 plan** (`reports/phase-4.md`: lock screen, «Mi piace», sleep timer, crossfade, EQ; the quick
   actions gain «Mi piace» and sleep), approved by the user before coding.

## Live decisions (ADR, titles in `docs/adr/`)
0001-0019 stack, CI, signing, audio core, disc, tags · 0020 Gate 0b, C4 before 4.5 · 0021 recognition · 0022 storage
root · 0023 CI gates · 0024-0028 brand + design · 0029 database · 0030 import pipeline · 0031
recognition implementation · 0032 library browsing · 0033 backup/restore · 0034 recognition completeness ·
0035 SPEC 19 #5 recalibrated (synthetic parser, real end-to-end ≥ 80%, precision) · 0036 playback queue ·
0037 disc of the track (pressing source, cover label, fade, splash) · 0038 product mini-vinyl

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
- s23-s25 (12-14..16, opus, no Fable), session/Fable-week % at start: s23 2/0 · s24 1/6 · s25 1/6; ends not noted.
