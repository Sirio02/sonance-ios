# STATE

Updated: 2026-12-04 · Phase: **1 — Spikes** · Current task: **S0.3a** (touch → scratch, latency), device retest pending.

## Done
- Phase 0A/0B: plan approved and persisted. Phase 1 s1 (opus): `gh`, noreply identity · PUBLIC repo
  `github.com/Sirio02/sonance-ios` (the user's repo `sonance` is an unrelated PWA: never touch it) · secret scanning +
  push protection · skill `handoff`, agents `scout`, `ci-release-engineer` · **S0.4 passed**.
- s2 (opus): iTunes + iCloud, Sideloadly v0.71.0, dedicated Apple ID · `project.yml`, `ci.yml`, `build-ipa.yml` ·
  **S0.1a passed** · ADR 0013.
- s3 (opus): **S0.1b passed** (ADR 0014): no App Group / shared keychain, Live Activity yes, BGProcessingTask yes.
- s4 (opus + Fable): S0.2 local half written (PlatterModel, SonanceDSP, `docs/design/platter-dsp.md`).
- s5 (opus, 2026-12-02/03): Smart App Control blocks the Windows Swift toolchain → ADR 0015 (Linux CI); toolchain,
  VS Build Tools + Win SDK and VS Installer uninstalled (user approved): no local Swift/MSVC. **S0.2 passed**
  (ADR 0016): kernel always in the path, own windowed decoder, per-track timelines + `rebase` at boundaries,
  10-band EQ with real bypass. Independent review: 5 fixes + 2 nits, all fixed with tests. CI 73/73 (Linux 61,
  macOS manual rendering +12). Device, IPA `0.1.0 (3)`: 0 starved frames in 19:54, max callback 0.40 ms / 85.33 ms
  (screen locked), no click on brake/start/EQ/unplug/interruption (`reports/spike-0.md` S0.2).
  Files: `.github/workflows/ci.yml` (jobs `swift-test-linux`, `swift-test-macos`; `wip/**` runs CI), `project.yml`
  (`packages: SonanceKit`, build 3), `src/**` (new `SonanceAudio` + tests), `App/Sources/**`, ADR 0005/0015/0016,
  `docs/design/platter-dsp.md` §10-12, `reports/spike-0.md`. All merged to `main` and pushed; `main` CI green.

## S0.3a in progress (s6, 2026-12-04)
- Branch `wip/s0.3a` pushed, CI green. Audio: per-touch-batch latency markers (`touchBatch`), drain/present histograms,
  `setHandTuning`, IO buffer + route info. UI: `App/Sources/Vinyl/` lab screen, pure gesture logic + PaletteExtractor in
  SonanceCore. Independent review: 8 findings, all fixed. Agent file `vinyl-ui-engineer` added.
- Device test 1 (IPA build 4): feel OK, no clicks, rotation readable, flick/tap/pressing OK. User picks handLead -0.5,
  predicted off, tap deferred (= defaults). Same clock confirmed (0 negatives); mHostTime = output time.
  Latency present p50/p95/max 19.0/21.2/33.0 ms, drain p95 13.8, touch age p50 8.7, outLat 15.6 (speaker), total p95 ~37 ms.
  60 s test FAIL: 1 track-change swipe (title band adjacent to the disc). Frames dropped 1.24% session-wide (texture
  rendered on main, 55 ms). Starved frames 941 over the session (seeks/loads?, check).
- In flight: neutral gap disc/title band, wider rim hit area, texture off main, per-test frame counters, 2.5 ms IO
  dial, build 5 -> short retest. Then ask the user to recalibrate the latency criterion in ADR 0017 (proposal:
  present p95 <= 22 ms, total on speaker <= 40 ms; 30 ms not reachable at 60 Hz on the speaker: ~25 ms is iOS+hardware).
- Spike track file vanished after the build-4 install while UserDefaults survived: investigate (not iOS wiping data).

## First step on resume (recommended: Opus 5.5, effort high; no Fable)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Continue S0.3a from the section above: build-5 retest (60 s test, latency 2.5 vs 5 ms IO, frames in test), then
   the latency recalibration question, ADR 0017 (disc input + gesture arbitration), `reports/spike-0.md` S0.3a, merge.
3. Loop: commit → push branch → watch CI. macOS runners were capacity-limited after a GitHub outage: when a job is
   "cancelled / not acquired by runner", run `gh run rerun <id> --failed` (no code fault). Then the IPA
   (`gh workflow run build-ipa.yml --ref <branch>`, bump `CURRENT_PROJECT_VERSION`), then the user's device test.
4. Dials (by ear): `handLead` -0.5 (smooth, ~30 ms trail at 60 Hz) vs 0 (~25 ms, more ripple); flick 2.5x, decel 4/s.
   Still open from S0.2: MP3 gapless with real files; CPU of the 13-tap path at 6x; callback codegen check.
5. Signing expires **2026-12-11 01:11** (in-app report, build 4 install). Sideloadly's "N app ids remaining, updated Nd" is the
   free-account App ID quota, not the expiry. Remind the user to re-sign before.

## Spikes (criteria: `reports/phase-0b.md` §1)
S0.4 ✅ -> S0.1a ✅ -> S0.1b ✅ -> S0.2 ✅ -> S0.3a -> S0.3b -> S0.5.

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components ·
0005 superseded by 0015 · 0006 Sideloadly, fixed Apple ID · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension · 0010 no advisor, Fable table ·
0011 backup in Phase 4 · 0012 extension points (draft) · 0013 bundle IDs, entitlements by ad-hoc codesign ·
0014 free-signing capabilities (Live Activity, static widget, no shared container, BGProcessingTask, MetricKit) ·
0015 `src/` toolchain = Linux CI (Smart App Control), WSL2/Codespaces fallback · 0016 kernel always in the audio
path, own decoder + gapless, SonanceKit = Core/DSP (Linux) + Audio (macOS), `Synchronization`, XCTest

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC. Parser corpus synthetic until the user exports real file names.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".

## Decided by the user
- 12-02: Smart App Control stays on, Linux CI for `src/` (ADR 0015), Windows toolchain uninstalled.
  12-01: dedicated free Apple ID only in Sideloadly (ADR 0006); SideStore not evaluated (ADR 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on?
- Export of real file names (optional, local only). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on until the spikes end · no "Apple Devices" app · global Background
  App Refresh as the user likes (Sonance's switch on) · usage credits off, advisor off · re-sign by 12-11 01:11.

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

Budget (ADR 0010): Phase 1 has 1 invocation left (Gate 0b). Amber at 70%, red at 90% of the Fable bar.
