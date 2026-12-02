# STATE

Updated: 2026-12-02 · Phase: **1 — Spikes** · Current task: **S0.2** (local half written by Fable, not compiled). S0.1b closed, matrix complete.

## Done
- Phase 0A (opus) and 0B (fable). Plan approved and persisted: spec copy, ADR 0001-0012, `CLAUDE.md`.
- Phase 1, session 1 (opus): pre-flight ok · `gh` 2.105.0 installed (winget), user logged in ·
  commit identity = GitHub noreply (repo-local) · PUBLIC repo `github.com/Sirio02/sonance-ios` (name `sonance`
  belongs to an unrelated PWA repo of the user: never touch it) · secret scanning + push protection on ·
  skeleton: `.claude/settings.json`, skill `handoff`, agents `scout`, `ci-release-engineer` · **S0.4 passed**.
- Phase 1, session 2 (opus): iTunes + iCloud (web, Apple-signed), Sideloadly v0.71.0 installed · dedicated Apple
  ID · `project.yml`, `ci.yml`, `build-ipa.yml` green on `macos-26` · **S0.1a passed** · S0.1b part 1 (ADR 0013).
- Phase 1, session 3 (opus): **S0.1b passed** (ADR 0014, `reports/spike-0.md`). Shared keychain probe failed
  (`-34018`), App Groups no → static widget, Live Activity yes, no shared container. BGProcessingTask resubmit bug
  fixed (submit only when nothing is pending). SideStore skipped (user decision). IPA `0.1.0 (2)` installed.
  Files touched: `Shared/SharedKeychain.swift`, `App/Sources/**`, `Widget/Sources/**`, `docs/API_NOTES.md`,
  `docs/adr/0012-*`, `docs/adr/0014-*`, `reports/spike-0.md`. All pushed.

## First step on resume (new session on `opus`, after the PC reboot)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Swift 6.3.3 (winget `Swift.Toolchain`) + VS 2022 Build Tools (MSVC x64, Win11 SDK 22621) were installed on
   2026-12-02; `swift --version` failed before the reboot. Check `swift --version`, then `cd src; swift build;
   swift test`. One-hour time box (ADR 0005), else fall back to Codespaces/WSL2 with a new ADR.
3. Fix compile/test failures in `src/` (Fable code, never compiled: "Unverified" list in
   `docs/design/platter-dsp.md` §10) with `audio-engineer` on opus. No more Fable for this.
4. Then: ADR for atomics (`Synchronization`), XCTest and the single `src/Package.swift` (SonanceKit) layout;
   add a Linux `swift test` job to `ci.yml`; S0.2 CI half (AVAudioSourceNode, EQ, hand-off, manual rendering,
   gapless) — evaluate keeping the kernel always in the path (bit-exact at rate 1) vs the SPEC hand-off.
5. Open design dials (decide by ear in S0.3a): `handLead` -0.5 (smooth, ~30 ms trail at 60 Hz) vs 0 (~25 ms,
   more ripple); flick threshold 2.5x, deceleration 4/s.
6. Signing expires **2026-12-08 13:48**: remind the user to re-run Sideloadly before.

## Spike order and exit criteria
S0.4 ✅ -> S0.1a ✅ -> S0.1b ✅ -> S0.2 -> S0.3a -> S0.3b -> S0.5. Criteria: table in `reports/phase-0b.md` §1.

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 target iOS 26.0 ·
0004 own components, no compatibility key · 0005 Swift for Windows as local toolchain ·
0006 Sideloadly, fixed Apple ID (SideStore clause replaced by 0014) · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension (confirmed by S0.1a) ·
0010 no advisor, Fable table (ask rule verified) · 0011 backup moved to Phase 4 · 0012 extension points (draft) ·
0013 bundle IDs, dedicated Apple ID, entitlements embedded by ad-hoc codesign at packaging ·
0014 free-signing capabilities: Live Activity yes, static widget, no shared container, BGProcessingTask yes
(opportunistic, overnight), MetricKit metrics yes

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC (the user did not say).
- Parser corpus is synthetic only until the user exports real file names (SPEC 19 #5 must say so).
- Slip mode ships in the core but is off by default.
- Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz paths are "not verified".

## Decided by the user
- 2026-12-01: sideloading uses a **dedicated** free Apple ID (ADR 0006); typed only into Sideloadly.
- 2026-12-01: SideStore is not evaluated (ADR 0014).

## Open questions for the user
- Did the user turn on GitHub "Keep my email private" + "Block command line pushes that expose my email"?
- Export of real file names (optional, local only).
- UI name of the Era (candidates in the plan, section 5). Decide in Phase 3 or later.
- Idea Lab: the 5 ideas in the plan are proposals; none is approved yet.

## Standing reminders for the user
- Do not update the iPhone to iOS 27, and keep automatic updates off, until the spikes end.
- Do not install the "Apple Devices" app (it takes device management away from iTunes).
- Usage credits stay disabled; advisor stays off. Re-sign with Sideloadly before 2026-12-08 13:48.

## Unverified facts (NON CONFERMATO)
- MetricKit diagnostic payloads (crash/hang) reach a development build (metrics verified 2026-12-02).
- `swift test` works on Windows with Swift 6.3.3 (installed, check after reboot).
- Deezer ToS for continuous metadata use (before Phase 6).

## Risks being watched
Apple-side changes breaking free signing · library loss on Team ID change · real-time safety of the Swift kernel ·
personal data in a public repo · the user's device-test time is the bottleneck.
Decided constraint (ADR 0014): extensions get no data from the app.

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect (main session) · Phase 0B plan + persistence · 1% weekly before; **2% after**.
- 2026-11-30 · Phase 1 session 1 (opus): no Fable used. Start of session: Fable 2% weekly, session 10%.
- 2026-12-01 · Phase 1 session 2 (opus): no Fable used. Start of session: Fable 2% weekly, session 10%.
- 2026-12-01 · Phase 1 session 3 (opus): no Fable used. Start of session: Fable 2% weekly, session 0%.

- 2026-12-02 · Phase 1 session 4 (opus). Start of session: Fable 5% weekly, session 0%. **Fable use 1/2 of Phase 1:**
  general-purpose subagent (audio-engineer role; the new agent file loads next session) · PlatterModel + DSP
  kernel design and pure packages (S0.2) · user approved.

## Fable budget (ADR 0010)
Phase 1: 1 invocation left (Gate 0b). Amber at 70%, red at 90% of the Fable bar.
