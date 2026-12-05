# STATE

Updated: 2026-12-05 · Phase: **2 — Foundations** · Current task: **slice 2.0**. Gate 0b passed 2026-12-05 (ADR 0020).

## Done (details per spike: `reports/spike-0.md`; decisions: ADRs)
- Phase 0A/0B plan approved. s1: `gh`, noreply identity, PUBLIC repo `github.com/Sirio02/sonance-ios` (the user's
  repo `sonance` is an unrelated PWA: read-only, never modify), secret scanning + push protection, skill `handoff`,
  agents `scout`, `ci-release-engineer` · **S0.4**. s2: Sideloadly, dedicated Apple ID, CI + IPA workflows ·
  **S0.1a** (ADR 0013). s3: **S0.1b** (ADR 0014). s4 (Fable): PlatterModel + SonanceDSP.
- s5: Linux CI for `src/` (ADR 0015) · **S0.2** (ADR 0016). s6: agent `vinyl-ui-engineer`, `App/Sources/Vinyl` ·
  **S0.3a** (ADR 0017, 60 Hz criterion). s7: `App/Sources/Shell` · **S0.3b** (ADR 0018, open/close p95 349.4/349.8 ms).
- s8 (opus, 12-05): **S0.5 passed** (ADR 0019): on iOS AVFoundation reads all 12 fields of MP3/FLAC/WAV-ID3/M4A,
  nothing of WAV LIST/INFO; AudioToolbox basic only; own parsers correct everywhere, 0 false positives. New: agent
  `data-engineer`, `SonanceCore/Sources/Tags`, target `SonanceFixtures`, `SonanceAudio/Sources/Tags` (`TagProbe`),
  `App/Sources/Spike/TagLab.swift`, CI step printing the probe, `docs/design/recognition-notes.md` (read-only look
  at the PWA). Review: 10 findings fixed; iTunSMPB injector bug caught by CI. Build 9; `main` = merge of `wip/s0.5`.
- s9 (opus, 12-05): **Gate 0b: GO with conditions** (ADR 0020, `reports/phase-1.md`). Agent file
  `principal-engineer` created (loaded only from the next session; this run used general-purpose + fable override).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phase 2, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. **Slice 2.0** (ADR 0020): `.claude/rules/audio.md` (real-time rules for the render callback); review checklist
   from SPEC 16 used by `/code-review`; Italian sideload guide (`ci-release-engineer`). Remind the user to enable
   and verify Sideloadly auto-refresh before 12-12 19:09.
3. Then 2.1 S0.6 recognition → 2.2 Diagnostics/de-spike → 2.3 CI complete → 2.4 close (table in ADR 0020).
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → IPA (`gh workflow run build-ipa.yml --ref <branch>`, bump `CURRENT_PROJECT_VERSION`, now 9).
5. Gate conditions C1-C4 and open items by phase: ADR 0020. Phase 2 items: callback codegen check (2.3), vanished
   track (2.2; hypothesis `SpikePlayer` deletes before copy), `SonanceFixtures` out of the app (2.2), runner queue
   speed (2.3), 10 min soak at 2.5 ms scratching (2.2).
6. Signing expires **2026-12-12 19:09** (re-signed 12-05 with build 9). Sideloadly's "N app ids remaining" is the App ID quota.

## Spikes (criteria: `reports/phase-0b.md` §1)
S0.4 ✅ -> S0.1a ✅ -> S0.1b ✅ -> S0.2 ✅ -> S0.3a ✅ -> S0.3b ✅ -> S0.5 ✅ -> Gate 0b ✅ (GO with conditions). S0.6 recognition = Phase 2 slice 2.1.

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components ·
0005 superseded by 0015 · 0006 Sideloadly, fixed Apple ID · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension · 0010 no advisor, Fable table ·
0011 backup in Phase 4 · 0012 extension points (draft) · 0013 bundle IDs, entitlements by ad-hoc codesign ·
0014 free-signing capabilities (Live Activity, static widget, no shared container, BGProcessingTask, MetricKit) ·
0015 `src/` toolchain = Linux CI (Smart App Control), WSL2/Codespaces fallback · 0016 kernel always in the audio
path, own decoder + gapless, SonanceKit = Core/DSP (Linux) + Audio (macOS), `Synchronization`, XCTest ·
0017 disc input (UIView + coalesced, no predicted), gesture zones + gap, 60 Hz latency <= 17 / 32 ms, IO 2.5 ms ·
0018 SwiftUI root overlay + own tab bar, one shared disc, transform-only flight, tap = open / double tap = play-pause ·
0019 tags: AVFoundation primary, own parsers fallback + only reader for WAV INFO, AudioToolbox unused ·
0020 Gate 0b: stack A GO with conditions C1-C4, Phase 2 in 5 slices, no new agents, reviewer = /code-review + checklist

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC (the 4 real files tried were M4A). Parser corpus synthetic until the user
  exports real file names.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-05: Gate 0b GO with conditions; S0.6 as Phase 2 slice 2.1; Phase 2 plan approved as is; the 2 Idea Lab
  proposals from the review discarded.
- 12-05: S0.5 closed; the library is **mostly untagged** → recognition (SPEC 9.2 steps 2-3) is the main path.
  The user's PWA repo `sonance` may be read (never modified) for its recognition attempt ("works rather badly").
- 12-05: S0.3b: SwiftUI overlay (judged smoother, ADR 0018); double tap = play/pause on the mini-vinyl kept (dropped in
  build 7, reintroduced in build 8 by the user's choice).
- 12-04: latency criterion recalibrated for 60 Hz (ADR 0017); dials handLead -0.5, predicted off, tap deferred.
- 12-02: Smart App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on?
- Export of real file names (optional, local only). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on until the spikes end · no "Apple Devices" app · global Background
  App Refresh as the user likes (Sonance's switch on) · usage credits off, advisor off · re-sign by 12-12 19:09.

## NON CONFERMATO and risks
MetricKit diagnostic payloads (crash/hang) reach a dev build · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · real-time safety of the Swift kernel ·
personal data in a public repo · the user's device-test time · macOS runner queues (CI loop speed).

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect · Phase 0B plan + persistence · 1% → **2%** weekly. Phase 1 s1-s3 (opus): no Fable.
- 2026-12-02 · s4: **Fable use 1/2 of Phase 1**, general-purpose (audio-engineer role) · PlatterModel + DSP kernel
  (S0.2) · user approved · start: Fable 5% weekly.
- s5-s8 (opus, 12-02..12-05): no Fable. Session starts: s5 weekly 18% / Fable 8% · s6 weekly 1% / Fable 8% ·
  s7 session 9% / Fable 8% · s8 (S0.5) session 15% / Fable 8% · s9 (Gate 0b) session 17% / Fable 8%.
- 2026-12-05 · s9: **Fable use 2/2 of Phase 1**, general-purpose acting as `principal-engineer` (agent file not yet
  loaded) · Gate 0b review, read-only · user approved the plan and the prompt · start: Fable 8% weekly.

Budget (ADR 0010): Phase 1 used 2/2. Phases 2-4: escalation only after 2 failed attempts with other models. Amber at 70%, red at 90% of the Fable bar.
