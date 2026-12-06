# STATE

Updated: 2026-12-06 · Phase: **3 closed** (gate passed 12-06) → **4 — Library** · Current task: **slice 4.0** (plan in `reports/phase-3.md`); C4 runs in
parallel and must close before slice 4.5 (ADR 0020, amended 12-06).

## Done
- **Phase 1 closed** (11-30..12-05): spikes passed, Gate 0b GO with conditions. `reports/phase-1.md`,
  `reports/spike-0.md`, ADR 0013-0020. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` = reference (the
  user's repo `sonance` is an unrelated PWA: read-only, never modify).
- **Phase 2** (12-05..06, slices 2.0-2.4, no Fable): `reports/phase-2.md` (summary + Phase 3 plan), slice reports
  `reports/slice-2.2.md`, `reports/slice-2.3.md`, `reports/ci-budget.md`; ADR 0012, 0021, 0022 (Proposed), 0023.
  Key facts: recognition 74/97 auto-accepted, 0 wrong (ShazamKit unusable); Diagnostics module; CI gates C2
  codegen (every push + IPA), app tests, privacy (`PRIVATE_TERMS`, 4 terms); build = Build IPA run number
  (installed then: 19); update 11 → 19 and reinstall keep 4/4 places; C3 by ear. Closed by the user 12-06; C4
  signature-expiry test still open, due before Phase 4 (ADR 0020 amended).
- **Phase 3** (12-06): 3.0 `docs/ARCHITECTURE.md`, `docs/IDEAS.md`, ADR 0024; 3.1 logo + motto, ADR 0025; 3.2
  tokens + themes (AA by test), Fraunces, motion, brand assets + app icon, `docs/DESIGN.md`, ADR 0026.
  3.3 DiscView v1 + DiscSkin (I-09 label, I-08 sheen eased per frame), themes in SwiftUI, Fraunces bundled,
  flight 0.28 s (device p95 316 ms open / 316 ms close, 0 dropped), mini-vinyl ring, ADR 0027,
  `reports/slice-3.3.md`. Not from 3.3: ~179 ms main-thread stall at the first play after launch, footprint
  70 → 128 MB while playing (both to Phase 5).
  3.4 Reduce Motion cross-fade (ADR 0028), string catalog (it source, en), `StatesUITests` (12 screenshots),
  `qa-engineer` agent (first inspection: 6 findings, fixed), review 8 findings fixed. `reports/phase-3.md`.
  CI flake seen once: simulator audio RPC timeout at engine start (crash, `gh run rerun --failed` passed).
  **Gate passed 12-06:** identity approved, I-11..I-13 discarded, Phase 4 plan approved; build 27 tested on
  device (Reduce Motion cross-fade ok, English ok).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **C4 (before slice 4.5, ADR 0020):** build 27 installed 12-06, expiry **12-13 19:55**, Sideloadly auto-refresh
   on. **No new install until C4 closes** (an install re-signs and hides the result). Around 12-11/12 ask the
   user the expiry shown in Settings > Firma. If it moved: auto-refresh VERIFIED; then auto-refresh off, let it
   expire, reinstall, read the sentinels (`docs/checklist-2.2.md` point 9). If it did not move: no manual renew,
   let 12-13 19:55 pass, that expiry is C4. Then ADR 0022 Accepted and `docs/SIDELOAD_WINDOWS.md` §4-5 updated.
   Device tests of 4.2-4.4 are batched after C4.
3. **Slice 4.0:** DB choice ADR (system SQLite, no dependency), `SonanceData` module, `app-ui-engineer` agent;
   decide with the user the "cable" import from Windows.
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → UI smoke + IPA at the end (`gh workflow run ci.yml --ref <branch>`,
   `gh workflow run build-ipa.yml --ref <branch>`; the build number is the run number, never bump it by hand).
   Before a push: `powershell -File tools/ci/Test-PersonalData.ps1`. Slice end: review, then fast-forward `main`.
5. Installed: build **27** (12-06, slice 3.4). Signing expires **12-13 19:55**.

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components ·
0005 superseded by 0015 · 0006 Sideloadly, fixed Apple ID · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension · 0010 no advisor, Fable table ·
0011 backup in Phase 4 · 0012 extension points (decided, coded with their first user) · 0013 bundle IDs, ad-hoc
entitlements · 0014 free signing: Live Activity, static widget, no shared container, BGProcessingTask, MetricKit ·
0015 `src/` builds on Linux CI · 0016 kernel always in the audio path, own decoder + gapless, Core/DSP Linux-clean ·
0017 disc input (UIView + coalesced, no predicted), gesture zones + gap, 60 Hz latency <= 17 / 32 ms, IO 2.5 ms ·
0018 SwiftUI root overlay + own tab bar, one shared disc, transform-only flight, tap = open / double tap = play-pause ·
0019 tags: AVFoundation primary, own parsers fallback + only reader for WAV INFO, AudioToolbox unused ·
0020 Gate 0b GO with C1-C4, Phase 2 in 5 slices, reviewer = /code-review + checklist · 0021 recognition: name +
duration on MusicBrainz, iTunes witness, Inbox below threshold, no ShazamKit, no fingerprint yet ·
0022 storage root (Proposed): library in Application Support, audio out of backups, Documents inbox in Phase 4 ·
0023 CI complete: C2 codegen gate (every push + IPA), build = Build IPA run number, privacy gate, UI smoke on dispatch ·
0024 brand brief (living room, themes Notte/Crema/Aura/Carbone, restrained + 1 flourish), I-08 tilt sheen, I-09 ·
0025 logo A "Risonanza", motto "Lascialo girare." / "Let it spin.", splash = rings propagate once ·
0026 OKLCH tokens, Notte/Crema/Aura/Carbone, Fraunces + SF Pro Rounded, motion tokens, paused disc sounds under hand ·
0027 DiscView v1: DiscSkin, I-09 label on arcs, I-08 sheen (Core Motion 30 Hz, player only), mini-vinyl ring ·
0028 Reduce Motion cross-fade, string catalog (it source + en), visual review loop (StatesUITests + qa-engineer)

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats mixed MP3/M4A/FLAC (all real files seen so far are M4A). Parser corpus synthetic.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-06 (Phase 3 gate): identity approved; I-11, I-12, I-13 discarded ("superfluous complexity"); Phase 4 plan
  approved.
- 12-06: C4 and the auto-refresh test run in parallel with 4.0-4.4, before 4.5; no installs until then.
- 12-06: mini-vinyl = progress ring (mockup A, ADR 0027). Fraunces + font files OK, paused disc sounds under the hand (ADR 0026); logo A + motto (ADR 0025);
  brief + Idea Lab (ADR 0024): I-08, I-09 approved, I-10 discarded. C4 expiry test before Phase 4 (ADR 0020; superseded: before 4.5).
  Standing OK: the agent fast-forwards `main` at every slice end; skills on a procedure's third repeat.
- 12-05: no fingerprint for now, unusable names to the Inbox (AcoustID: Phase 4). Gate 0b GO with conditions.
  Library **mostly untagged** → recognition is the main path. Double tap = play/pause (ADR 0018). 12-04: 60 Hz
  latency criterion (ADR 0017). 12-02: Smart App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple
  ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes…" on? Real file names export. Era UI name.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Sonance's Background App Refresh on ·
  usage credits off, advisor off · re-sign by 12-13 19:55 (Sideloadly "N app ids remaining" = App ID quota).

## NON CONFERMATO and risks
Hang payloads via MetricKit (crash payloads CONFIRMED, build 11) · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · Swift kernel real-time safety (C2 gate,
ADR 0023) · personal data in a public repo · the user's device-test time · CI speed (push-to-green 6.4 min).

## Fable log (date · agent · purpose · Fable bar)
- 11-30 · architect · Phase 0B plan · 1% → 2% weekly. 12-02 · s4 · Phase 1 use 1/2 (audio-engineer role) ·
  PlatterModel + DSP kernel · 5%. 12-05 · s9 · Phase 1 use 2/2 as `principal-engineer` · Gate 0b review · 8%.
- Other sessions (opus): no Fable. Starts: s10 session 20% / Fable 9%; s11 not asked; s12 (slice 3.0) 36% / 6%; s13 (slice 3.3) 53% / 6%.
- Budget (ADR 0010): Phase 1 used 2/2; Phases 2-4 escalation only after 2 failed attempts; amber 70%, red 90%.
