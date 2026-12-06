# STATE

Updated: 2026-12-06 · Phase: **3 — Brand and design system** · Current task: **slice 3.0**, in progress on `wip/slice-3.0`.

## Done
- **Phase 1 closed** (11-30..12-05): spikes passed, Gate 0b GO with conditions. `reports/phase-1.md`,
  `reports/spike-0.md`, ADR 0013-0020. PUBLIC repo `github.com/Sirio02/sonance-ios`, `main` = reference (the
  user's repo `sonance` is an unrelated PWA: read-only, never modify).
- **Phase 2** (12-05..06, slices 2.0-2.4, no Fable): `reports/phase-2.md` (summary + Phase 3 plan), slice reports
  `reports/slice-2.2.md`, `reports/slice-2.3.md`, `reports/ci-budget.md`; ADR 0012, 0021, 0022 (Proposed), 0023.
  Key facts: recognition 74/97 auto-accepted, 0 wrong (ShazamKit unusable); Diagnostics module; CI gates C2
  codegen (every push + IPA), app tests, privacy (`PRIVATE_TERMS`, 4 terms); build = Build IPA run number
  (installed: **19**); update 11 → 19 and reinstall keep 4/4 places; C3 by ear. Closed by the user 12-06; C4
  signature-expiry test still open, due before Phase 4 (ADR 0020 amended).

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phases 2-4, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Sideloadly auto-refresh (enabled 12-05): around 12-11/12 ask whether the expiry moved past 12-13 13:43 without
   a manual re-sign (ADR 0006, `docs/SIDELOAD_WINDOWS.md` §4). Then `docs/checklist-2.2.md` point 9 (let it
   expire once, re-sign, read the sentinels) → ADR 0022 Accepted. Must be done before Phase 4.
3. **Slice 3.0** on `wip/slice-3.0`: `docs/ARCHITECTURE.md` and `docs/IDEAS.md` written (strong ideas I-08 tilt
   sheen, I-09 typographic label, I-10 accessible disc: proposed). Waiting: user's answers to the brand brief
   (references, theme names, how bold) and to I-08..I-10; then record them and plan 3.1 (logo concepts).
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → UI smoke + IPA at the end (`gh workflow run ci.yml --ref <branch>`,
   `gh workflow run build-ipa.yml --ref <branch>`; the build number is the run number, never bump it by hand).
   Before a push: `powershell -File tools/ci/Test-PersonalData.ps1`. Slice end: review, then fast-forward `main`.
5. Signing expires **12-13 13:43** (build 19 install, 12-06, Impostazioni → Firma).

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
0023 CI complete: C2 codegen gate (every push + IPA), build = Build IPA run number, privacy gate, UI smoke on dispatch

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats mixed MP3/M4A/FLAC (all real files seen so far are M4A). Parser corpus synthetic.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-06: Phase 2 closed, Phase 3 plan approved, `ARCHITECTURE.md`/`IDEAS.md` open slice 3.0; C4 expiry test
  deferred to before Phase 4 (ADR 0020). Standing OK: the agent fast-forwards `main` at every slice end; skills
  `ci-triage`/`adr`/`phase-report` are written on a procedure's third repeat. Private terms as the
  `PRIVATE_TERMS` secret (set by the agent on request, only the file structure shown); C2 on every push; GitHub
  native secret scanning; C3 accepted by ear (10 min soak with scratching, no re-measure).
- 12-05: S0.6: no audio fingerprint for now, unusable names go to the Inbox; AcoustID reconsidered in Phase 4.
- 12-05: Gate 0b GO with conditions, Phase 2 plan as is, 2 Idea Lab proposals discarded. Library **mostly
  untagged** → recognition is the main path; the PWA repo `sonance` may be read, never modified.
- 12-05: double tap = play/pause on the mini-vinyl (ADR 0018). 12-04: 60 Hz latency criterion (ADR 0017).
- 12-02: Smart App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on? (Commits so far all use
  the noreply address: the privacy job checks it.)
- Real file names export (optional). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on · no "Apple Devices" app · Sonance's Background App Refresh on ·
  usage credits off, advisor off · re-sign by 12-13 13:43 (Sideloadly "N app ids remaining" = App ID quota).

## NON CONFERMATO and risks
Hang payloads via MetricKit (crash payloads CONFIRMED, build 11) · Deezer ToS for metadata (before Phase 6).
Apple-side changes to free signing · library loss on Team ID change · Swift kernel real-time safety (C2 gate,
ADR 0023) · personal data in a public repo · the user's device-test time · CI speed (push-to-green 6.4 min).

## Fable log (date · agent · purpose · Fable bar)
- 11-30 · architect · Phase 0B plan · 1% → 2% weekly. 12-02 · s4 · Phase 1 use 1/2 (audio-engineer role) ·
  PlatterModel + DSP kernel · 5%. 12-05 · s9 · Phase 1 use 2/2 as `principal-engineer` · Gate 0b review · 8%.
- s12 (slice 3.0, 12-06): start session 36% / Fable 6% (weekly reset); no Fable.
- Other sessions (opus): no Fable. Starts: s5-s9 Fable 8%; s10 (slices 2.1-2.2) session 20% / Fable 9%; s11
  (slices 2.3-2.4, 12-06): no Fable, `/usage` not asked.
- Budget (ADR 0010): Phase 1 used 2/2; Phases 2-4 escalation only after 2 failed attempts; amber 70%, red 90%.
