# STATE

Updated: 2026-12-01 · Phase: **1 — Spikes** · Current task: **S0.1b**, waiting for the overnight device run.

## Done
- Phase 0A (opus) and 0B (fable). Plan approved and persisted: spec copy, ADR 0001-0012, `CLAUDE.md`.
- Phase 1, session 1 (opus): pre-flight ok · `gh` 2.105.0 installed (winget), user logged in ·
  commit identity = GitHub noreply (repo-local), initial commit re-authored · PUBLIC repo
  `github.com/Sirio02/sonance-ios` (name `sonance` was taken by an unrelated PWA repo of the user: never touch it),
  secret scanning + push protection on · skeleton: `.claude/settings.json`, skill `handoff`, agents `scout`,
  `ci-release-engineer` · `Agent(model:...)` ask rule verified (ADR 0010) · **S0.4 passed** (4/4, `reports/spike-0.md`).
- Phase 1, session 2 (opus): iTunes 12.13.12.3 + iCloud 7.21.0.23 (web, Apple-signed) and Sideloadly v0.71.0
  (unsigned installer, Defender clean, user accepted) installed · dedicated Apple ID created by the user ·
  `project.yml` (XcodeGen 2.49.0), `ci.yml`, `build-ipa.yml` green on `macos-26` · **S0.1a passed** ·
  S0.1b part 1 measured (ADR 0013, `reports/spike-0.md`): widget, Live Activity, background audio + lock screen,
  signing expiry OK; **App Groups FAIL** with Sideloadly free (profile has no group entitlement).
- Files touched in session 2: `project.yml`, `.github/workflows/*`, `App/**`, `Widget/**`, `Shared/**`,
  `.gitignore`, `reports/spike-0.md`, `docs/adr/0013-*`. Spike code: `App/Sources/Spike/`. Local commits unpushed until S0.1b ends.

## First step on resume (new session on `opus`)
1. Ask the user to paste `/usage` (total + Fable) and the refreshed Diagnostics report; note usage below.
2. From the report: BGProcessingTask "esecuzioni" > 0? MetricKit payloads > 0? (MetricKit may need ~24 h: if 0,
   recheck in the evening, do not block.) The user was told: tap "Pianifica BGProcessingTask", leave the app in
   background without swiping it away, phone charging overnight.
3. SideStore time-boxed (<= 45 min, ADR 0006): Installation Request first (SPEC 17); it takes app slot 2 of 3.
   Check whether it registers the App Group. If it rewrites the group ID (e.g. team suffix), make the app read
   the group from `embedded.mobileprovision` instead of the hard-coded `SpikeShared.appGroupID`.
4. Write the capability ADR (fills ADR 0012 `SigningCapabilities`: widget without shared data, Live Activity yes),
   finish S0.1b in `reports/spike-0.md`, rebuild the IPA (version fix `0.1.0 (2)` not built yet), push.
5. Signing installed 2026-12-01 00:29 expires 2026-12-08 00:29: remind the user to re-run Sideloadly before.

## Spike order and exit criteria
S0.4 ✅ -> S0.1a ✅ -> S0.1b ⏳ -> S0.2 -> S0.3a -> S0.3b -> S0.5. Criteria: table in `reports/phase-0b.md` §1.
Stop rule: if both Sideloadly and AltServer fail in S0.1a, reopen the Gate (option C or stop).

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 target iOS 26.0 ·
0004 own components, no compatibility key · 0005 Swift for Windows as local toolchain ·
0006 Sideloadly, fixed Apple ID, SideStore time-boxed · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension (confirmed by S0.1a) ·
0010 no advisor, Fable table (ask rule verified) · 0011 backup moved to Phase 4 · 0012 extension points (draft) ·
0013 bundle IDs, dedicated Apple ID, entitlements embedded by ad-hoc codesign at packaging
## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC (the user did not say).
- Parser corpus is synthetic only until the user exports real file names (SPEC 19 #5 must say so).
- Slip mode ships in the core but is off by default.
- Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz paths are "not verified".

## Decided by the user
- 2026-12-01: sideloading uses a **dedicated** free Apple ID (ADR 0006); the user creates it and types it only
  into Sideloadly.

## Open questions for the user
- Did the user turn on GitHub "Keep my email private" + "Block command line pushes that expose my email"?
- Export of real file names (optional, local only).
- UI name of the Era (candidates in the plan, section 5). Decide in Phase 3 or later.
- Idea Lab: the 5 ideas in the plan are proposals; none is approved yet.

## Standing reminders for the user
- Do not update the iPhone to iOS 27, and keep automatic updates off, until S0.1 passes.
- Do not install the "Apple Devices" app (it takes device management away from iTunes).
- Usage credits stay disabled; advisor stays off.

## Unverified facts to close in spikes (NON CONFERMATO)
- S0.1b: BGProcessingTask actually runs; MetricKit delivers payloads; SideStore/AltServer grant App Groups.
- At install time: `swift test` works on Windows with Swift 6.3.x.
- Deezer ToS for continuous metadata use (before Phase 6).

## Risks being watched
Apple-side changes breaking free signing · library loss on Team ID change · real-time safety of the Swift kernel ·
personal data in a public repo · the user's device-test time is the bottleneck ·
no App Groups with Sideloadly free (no data shared with extensions).

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect (main session) · Phase 0B plan + persistence · 1% weekly before; **2% after**.
- 2026-11-30 · Phase 1 session 1 (opus): no Fable used. Start of session: Fable 2% weekly, session 10%.
- 2026-12-01 · Phase 1 session 2 (opus): no Fable used. Start of session: Fable 2% weekly, session 10%.
- 2026-12-01 · Phase 1 session 3 (opus): start of session: Fable 2% weekly, session 0%.

## Fable budget (ADR 0010)
Phase 1: 2 invocations left (PlatterModel + DSP kernel design; Gate 0b). Amber at 70%, red at 90% of the Fable bar.
