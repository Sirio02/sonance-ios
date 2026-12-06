# STATE

Updated: 2026-12-06 · Phase: **2 — Foundations** · Current task: **Phase 2 checkpoint with the user** (slice 2.4 done on `wip/slice-2.4`).

## Done
- **Phase 1 closed** (11-30..12-05): spikes passed, Gate 0b GO with conditions. `reports/phase-1.md`,
  `reports/spike-0.md`, ADR 0013-0020. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` = reference (the
  user's repo `sonance` is an unrelated PWA: read-only, never modify).
- **Slice 2.0** (12-05): rules `audio.md` + `review-checklist.md`, `docs/SIDELOAD_WINDOWS.md`, `principal-engineer`.
- **Slice 2.1 S0.6** (12-05, build 10): ADR 0021. 74/97 real files auto-accepted, 0 wrong; ShazamKit 202 on free
  signing. Probe `tools/api-probe/Invoke-RecognitionProbe.ps1` (real names only in git-ignored `tmp/`).
- **Slice 2.2** (12-06, on `main`, build 13): `SonanceDiagnostics` (LogRing, SigningCountdown, ExitMarker incl.
  reinstall / background-audio, PersistenceProbe) + app glue (`App/Sources/Diagnostics/`, HUD also in the vinyl
  cover, signing countdown + reminder, crash-test button), Settings → Avanzate → Laboratori, fixtures test-only,
  safe track replace, ADR 0022 **Proposed**, `docs/checklist-2.2.md`, `reports/slice-2.2.md`. Device (build 11):
  reinstall keeps all 4 places, crash detected, MetricKit crash payload on relaunch; C3 by ear (user).
  `/code-review`: 10 findings, all fixed.
- **Slice 2.3** (12-06, merged into `main`, IPA build 19): ADR 0023 Accepted, `reports/slice-2.3.md`,
  `reports/ci-budget.md`. Every push: Release build + **C2 codegen check** (`tools/ci/Test-RenderCodegen.ps1`,
  also gates the IPA), app unit tests (Simulator), SonanceKit Linux/macOS, personal-data check
  (`tools/ci/Test-PersonalData.ps1`, secret `PRIVATE_TERMS`). Dispatch adds the UI smoke (3 screenshots).
  Build number = Build IPA run number. C2 found and fixed 11 retain/release pairs (`unowned(unsafe)`) and a
  non-inlined CoreAudio helper on the render path; accepted: 1 retain/release in the block thunk.
  `@_noLocks` rejected. `/code-review`: 10 findings, all fixed. Device (build 19 over build 11): playback and
  scratch as before by ear (user); update kept all 4 places (ADR 0022 "newer build" row filled). Secret
  `PRIVATE_TERMS` set (4 terms, CI loads them, 0 findings); secret scanning + push protection enabled.

- **Slice 2.4** (12-06, `wip/slice-2.4`): ADR 0012 Accepted (seams decided, coded with their first user; ADR 0021
  seams `RecognitionProvider`, `ProviderOutcome`, `ProviderQueue`, `RecognitionScorer`, `Track.recognition`),
  `docs/DATA_SOURCES.md`, `reports/phase-2.md` (Phase 3 plan proposed), ADR 0023 condensed to the 40-line rule.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phase 2, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Sideloadly auto-refresh (enabled 12-05): around 12-11/12 ask whether the expiry moved past 12-13 13:43 without
   a manual re-sign (ADR 0006, `docs/SIDELOAD_WINDOWS.md` §4). Then checklist point 9 (let it expire once,
   re-sign, read the sentinels) → ADR 0022 Accepted.
3. **Phase 2 checkpoint** (`reports/phase-2.md`): if not yet answered, ask the user to approve the closure and the
   Phase 3 plan, and whether `ARCHITECTURE.md`/`IDEAS.md` open Phase 3. Then merge `wip/slice-2.4` into `main`
   (fast-forward) and start slice 3.0 on `wip/slice-3.0`.
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → UI smoke + IPA at the end (`gh workflow run ci.yml --ref <branch>`,
   `gh workflow run build-ipa.yml --ref <branch>`; the build number is the run number, never bump it by hand).
   Before a push: `powershell -File tools/ci/Test-PersonalData.ps1`.
5. C1-C4: ADR 0020; C2 is now a CI gate (ADR 0023). Signing expires **12-13 13:43** (renewed by the build 19
   install on 12-06, read in Impostazioni → Firma).

## Live decisions (ADR)
0001 stack A · 0002 public repo, `macos-26`, Xcode 26.6 / Swift 6.3 · 0003 iOS 26.0 · 0004 own components ·
0005 superseded by 0015 · 0006 Sideloadly, fixed Apple ID · 0007 60 Hz device, latency definition ·
0008 PlatterModel + pure DSP kernel · 0009 share without extension · 0010 no advisor, Fable table ·
0011 backup in Phase 4 · 0012 extension points (seams decided, coded with their first user) · 0013 bundle IDs, entitlements by ad-hoc codesign ·
0014 free-signing capabilities (Live Activity, static widget, no shared container, BGProcessingTask, MetricKit) ·
0015 `src/` toolchain = Linux CI (Smart App Control), WSL2/Codespaces fallback · 0016 kernel always in the audio
path, own decoder + gapless, SonanceKit = Core/DSP (Linux) + Audio (macOS), `Synchronization`, XCTest ·
0017 disc input (UIView + coalesced, no predicted), gesture zones + gap, 60 Hz latency <= 17 / 32 ms, IO 2.5 ms ·
0018 SwiftUI root overlay + own tab bar, one shared disc, transform-only flight, tap = open / double tap = play-pause ·
0019 tags: AVFoundation primary, own parsers fallback + only reader for WAV INFO, AudioToolbox unused ·
0020 Gate 0b GO with C1-C4, Phase 2 in 5 slices, reviewer = /code-review + checklist · 0021 recognition: name +
duration on MusicBrainz, iTunes witness, Inbox below threshold, no ShazamKit, no fingerprint yet ·
0022 storage root (Proposed): library in Application Support, audio out of backups, Documents inbox in Phase 4 ·
0023 CI complete: C2 codegen gate (every push + IPA), build = Build IPA run number, privacy gate, UI smoke on dispatch

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats mixed MP3/M4A/FLAC (all real files seen so far are M4A). Parser corpus synthetic.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-06: merge slice 2.3 into `main` left to the agent (fast-forward at the end of the slice); the agent set
  `PRIVATE_TERMS` from `tmp/private-terms.txt` at the user's request (only the file structure was shown).
- 12-06: slice 2.3: private terms as a GitHub secret set by the user; C2 check on every push; GitHub native secret
  scanning instead of gitleaks.
- 12-06: C3 accepted by ear (no clicks/gaps in the 10 min soak with scratching), no re-measure.
- 12-05: S0.6: no audio fingerprint for now, unusable names go to the Inbox; AcoustID reconsidered in Phase 4.
- 12-05: Gate 0b GO with conditions, Phase 2 plan as is, 2 Idea Lab proposals discarded. Library **mostly
  untagged** → recognition is the main path; the PWA repo `sonance` may be read, never modified.
- 12-05: double tap = play/pause on the mini-vinyl (ADR 0018). 12-04: 60 Hz latency criterion (ADR 0017).
- 12-02: Smart App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on? (Commits so far all use
  the noreply address: the privacy job checks it.)
- Export of real file names (optional, local only). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Sonance's Background App Refresh on ·
  usage credits off, advisor off · re-sign by 12-13 13:43 (Sideloadly "N app ids remaining" = App ID quota).

## NON CONFERMATO and risks
Hang payloads via MetricKit (crash payloads CONFIRMED, build 11) · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · real-time safety of the Swift kernel
(mitigated: C2 gate in CI; block-thunk retain/release accepted, ADR 0023) ·
personal data in a public repo · the user's device-test time · macOS runner queues (measured 12-06: median wait
0.1 min, push-to-green 6.4 min, `reports/ci-budget.md`).

## Fable log (date · agent · purpose · Fable bar)
- 2026-11-30 · architect · Phase 0B plan + persistence · Fable 1% → 2% weekly.
- 2026-12-02 · s4 · **use 1/2 of Phase 1**, general-purpose (audio-engineer role) · PlatterModel + DSP kernel · 5%.
- 2026-12-05 · s9 · **use 2/2 of Phase 1**, general-purpose as `principal-engineer` · Gate 0b review · 8%.
- 2026-12-06 · s11 (slice 2.3, opus): no Fable.
- Other sessions (opus): no Fable. Starts: s5-s9 Fable 8%; s10 (12-05..06, slices 2.1-2.2) session 20% / Fable 9%.
- Budget (ADR 0010): Phase 1 used 2/2; Phases 2-4 escalation only after 2 failed attempts; amber 70%, red 90%.
