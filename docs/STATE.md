# STATE

Updated: 2026-12-05 · Phase: **1 — Spikes** · Current task: **S0.3b** (own tab bar, root overlay, shared transition). S0.3a passed 2026-12-04.
**S0.3b in progress (s7):** branch `wip/s0.3b` (e175eac, CI green, IPA build 6). Shared `DiscModel`/`DiscLayerView`,
`App/Sources/Shell/` (own tab bar, mini-vinyl, variant A SwiftUI overlay, variant B UIKit `PassthroughWindow`,
`ShellLab` measurements in the report), SonanceCore `MiniVinylLayout`, `TransitionTimer`. Review: 9 findings, 8 fixed
(IO buffer after collapse stays open, ADR 0017 §6). Waiting for the user's device test (checklist in chat), then
ADR 0018 + `reports/spike-0.md` S0.3b + merge. Open for the user: double tap = play/pause delays every tap-to-open.

## Done
- Phase 0A/0B: plan approved and persisted. Phase 1 s1 (opus): `gh`, noreply identity · PUBLIC repo
  `github.com/Sirio02/sonance-ios` (the user's repo `sonance` is an unrelated PWA: never touch it) · secret scanning +
  push protection · skill `handoff`, agents `scout`, `ci-release-engineer` · **S0.4 passed**.
- s2 (opus): iTunes + iCloud, Sideloadly v0.71.0, dedicated Apple ID · `project.yml`, `ci.yml`, `build-ipa.yml` ·
  **S0.1a passed** · ADR 0013.
- s3 (opus): **S0.1b passed** (ADR 0014): no App Group / shared keychain, Live Activity yes, BGProcessingTask yes.
- s4 (opus + Fable): S0.2 local half written (PlatterModel, SonanceDSP, `docs/design/platter-dsp.md`).
- s5 (opus, 12-02/03): Smart App Control blocks the Windows Swift toolchain → ADR 0015 (Linux CI), no local
  Swift/MSVC. **S0.2 passed** (ADR 0016): kernel always in the path, own windowed decoder + gapless, EQ with real
  bypass; device 0 starved frames in 19:54 (`reports/spike-0.md` S0.2). CI jobs `swift-test-linux/-macos`, iOS
  type-check; `wip/**` runs CI.
- s6 (opus, 12-04): **S0.3a passed** (ADR 0017, criterion recalibrated by the user for 60 Hz): `present` p95
  16.2 ms at 2.5 ms IO (<= 17), total 31.9 ms on the speaker (<= 32); 0 false positives in 60 s (after a 28 pt gap
  under the disc); 0 dropped frames per test. Review: 8 findings fixed. New: agent `vinyl-ui-engineer`,
  `App/Sources/Vinyl/**`, SonanceCore gesture logic + `PaletteExtractor`, SonanceDSP `touchBatch`/`setHandTuning`/
  `LatencyHistogram`, SonanceAudio IO buffer + route info, platter-dsp §13. `main` = f721ae0+, CI green, build 5.

## First step on resume (recommended: Opus 5.5, effort high; no Fable)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Branch `wip/s0.3b`. Criteria (`reports/phase-0b.md` §1): own tab bar + root overlay (mini-vinyl) + shared
   transition overlay -> player, SwiftUI overlay vs dedicated UIKit window, decide by ADR measuring transition
   <= 350 ms and 0 dropped frames while dragging the mini-vinyl (SPEC 7.6, 19 #15). Reuse the S0.3a disc layers
   (`App/Sources/Vinyl/`). Agent `vinyl-ui-engineer` (opus); add per-window frame counters as in S0.3a.
3. Loop: commit → push branch → watch CI. macOS runners were capacity-limited after a GitHub outage: when a job is
   "cancelled / not acquired by runner", run `gh run rerun <id> --failed` (no code fault). Then the IPA
   (`gh workflow run build-ipa.yml --ref <branch>`, bump `CURRENT_PROJECT_VERSION`), then the user's device test.
4. Still open: MP3 gapless with real files; callback codegen check; why the spike track vanished on the build-4
   install (UserDefaults survived); scratching a paused record (engine stopped after the brake); IO buffer policy
   off the player screen (ADR 0017 §6).
5. Signing expires **2026-12-12 11:52** (re-signed 12-05, in-app report). Sideloadly's "N app ids remaining" is the App ID quota.

## Spikes (criteria: `reports/phase-0b.md` §1)
S0.4 ✅ -> S0.1a ✅ -> S0.1b ✅ -> S0.2 ✅ -> S0.3a ✅ -> S0.3b -> S0.5.

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components ·
0005 superseded by 0015 · 0006 Sideloadly, fixed Apple ID · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension · 0010 no advisor, Fable table ·
0011 backup in Phase 4 · 0012 extension points (draft) · 0013 bundle IDs, entitlements by ad-hoc codesign ·
0014 free-signing capabilities (Live Activity, static widget, no shared container, BGProcessingTask, MetricKit) ·
0015 `src/` toolchain = Linux CI (Smart App Control), WSL2/Codespaces fallback · 0016 kernel always in the audio
path, own decoder + gapless, SonanceKit = Core/DSP (Linux) + Audio (macOS), `Synchronization`, XCTest ·
0017 disc input (UIView + coalesced, no predicted), gesture zones + gap, 60 Hz latency <= 17 / 32 ms, IO 2.5 ms

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC. Parser corpus synthetic until the user exports real file names.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-05: S0.3b test 1: SwiftUI overlay judged smoother (ADR 0018 to come); mini-vinyl single tap opens at once,
  double tap = play/pause dropped (deviation from SPEC 7.6).
- 12-04: latency criterion recalibrated for 60 Hz (ADR 0017); dials handLead -0.5, predicted off, tap deferred.
- 12-02: Smart App Control stays on, Linux CI for `src/` (ADR 0015), Windows toolchain uninstalled.
  12-01: dedicated free Apple ID only in Sideloadly (ADR 0006); SideStore not evaluated (ADR 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on?
- Export of real file names (optional, local only). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on until the spikes end · no "Apple Devices" app · global Background
  App Refresh as the user likes (Sonance's switch on) · usage credits off, advisor off · re-sign by 12-12 11:52.

## NON CONFERMATO and risks
MetricKit diagnostic payloads (crash/hang) reach a dev build · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · real-time safety of the Swift kernel ·
personal data in a public repo · the user's device-test time · macOS runner queues (CI loop speed).

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect · Phase 0B plan + persistence · 1% → **2%** weekly. Phase 1 s1-s3 (opus): no Fable.
- 2026-12-02 · s4: **Fable use 1/2 of Phase 1**, general-purpose (audio-engineer role) · PlatterModel + DSP kernel
  (S0.2) · user approved · start: Fable 5% weekly.
- 2026-12-02 · s5 (opus): no Fable. Start of session: weekly 18%, Fable 8%.
- 2026-12-04 · s6 (opus, S0.3a): no Fable. Start of session: weekly 1%, Fable 8%.
- 2026-12-05 · s7 (opus, S0.3b): no Fable. Start of session: session 9%, Fable 8%.

Budget (ADR 0010): Phase 1 has 1 invocation left (Gate 0b). Amber at 70%, red at 90% of the Fable bar.
