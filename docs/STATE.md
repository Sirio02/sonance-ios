# STATE

Updated: 2026-12-05 · Phase: **2 — Foundations** · Current task: **slice 2.2 (Diagnostics / de-spike)**, code on branch `wip/slice-2.2` (build 11 IPA ready), waiting
for the device checklist `docs/checklist-2.2.md`. Slice 2.1 done 2026-12-05, on `main`.

## Done
- **Phase 1 closed** (s1-s9, 11-30..12-05): all spikes passed, Gate 0b GO with conditions. Summary
  `reports/phase-1.md`; per-spike details `reports/spike-0.md`; decisions ADR 0013-0020. PUBLIC repo
  `github.com/Sirio02/sonance-ios` (the user's repo `sonance` is an unrelated PWA: read-only, never modify).
  Build 9 on the device; `main` is the reference branch.
- **Slice 2.0** (s9, 12-05): `.claude/rules/audio.md` (render path, path-scoped), `.claude/rules/review-checklist.md`
  (SPEC 16, with `/code-review`), `docs/SIDELOAD_WINDOWS.md` (Italian), ADR 0006 status note, CLAUDE.md pointer,
  agent `principal-engineer` (loads from the next session).
- **Slice 2.1 S0.6** (s10, 12-05, branch `slice-2.1`, build 10 on the device): ADR 0021. Name + duration pipeline
  (MusicBrainz split-free + fielded, iTunes witness) auto-accepts 74/97 real files, 0 wrong songs; ShazamKit
  error 202 on 50/50 (free signing); no fingerprint for now (user). Probe `tools/api-probe/Invoke-RecognitionProbe.ps1`
  (real names only in git-ignored `tmp/`), `ShazamLab` in the spike app, `docs/API_NOTES.md` S0.6 section.

## First step on resume (recommended: Opus 5.5, effort high; no Fable in Phase 2, ADR 0010)
1. Ask the user to paste `/usage`; note it in the Fable log.
2. Sideloadly auto-refresh: enabled 12-05; ask whether the expiry in Sideloadly moved past 12-12 21:42 without a
   manual re-sign (ADR 0006, `docs/SIDELOAD_WINDOWS.md` §4). Record the result in both.
3. **Slice 2.2 state (branch `wip/slice-2.2`, CI green, IPA build 11):** done in code:
   - `SonanceDiagnostics` (LogRing, SigningCountdown, ExitMarker, PersistenceProbe, Linux tests);
   - app glue in `App/Sources/Diagnostics` (HUD, sentinels in 4 places, reminder, crash-test button);
   - Settings → Avanzate → Laboratori (`App/Sources/Settings`);
   - fixtures moved to SonanceAudioTests;
   - copy-then-replace for shared tracks (C4 vanished-track cause);
   - ADR 0022 storage root **Proposed**; checklist `docs/checklist-2.2.md` (Italian).
   Device run 12-06 (build 11, from the log): points 1, 2, 6, 7 pass; reinstall keeps all 4 places; MetricKit
   delivered 1 diagnostic payload 3 s after the crash test (point 8 done). C3 lost: soak/scratch numbers were
   memory-only; build 12 logs them (heartbeat, vinyl close). Next: install build 12 (= C4 'newer build' row),
   redo point 4, share the log. **User decision 12-06: C3 not re-measured; no clicks or gaps heard in the 10 min
   soak with scratching (build 11) → C3 passed by ear, numbers not recorded.** Future soaks are logged. Then: ADR 0022 survival table → Accepted;
   C3 result in ADR 0020 / spike report; `/code-review` + checklist; merge to `main`. Point 9 (expiry) comes
   after the auto-refresh check. Not done: Files visibility of `Documents/Logs` (needs
   `LSSupportsOpeningDocumentsInPlace`, deferred to Phase 4 with the inbox, ADR 0022; the log is shared from
   Avanzate instead). Original plan of the slice:
   (ADR 0020 table): `SonanceDiagnostics`, labs behind Settings → Advanced (ShazamLab included), `SonanceFixtures`
   out of the app, signing countdown, unclean-exit marker, storage-root ADR, C3 + C4 checklist.
   Then 2.3 CI complete → 2.4 close (ADR 0012 with the ADR 0021 seams, `docs/DATA_SOURCES.md`).
4. Loop for code slices: commit → push branch → watch CI (`gh run rerun <id> --failed` on runner-capacity
   cancellations) → IPA (`gh workflow run build-ipa.yml --ref <branch>`, bump `CURRENT_PROJECT_VERSION`, now 11).
5. Gate conditions C1-C4 and open items by phase: ADR 0020. Phase 2 items: callback codegen check (2.3), vanished
   track (2.2; hypothesis `SpikePlayer` deletes before copy), `SonanceFixtures` out of the app (2.2), runner queue
   speed (2.3), 10 min soak at 2.5 ms scratching (2.2).
6. Signing expires **2026-12-12 21:42** (re-signed 12-05 with build 10). Sideloadly's "N app ids remaining" is the App ID quota.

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
0020 Gate 0b: stack A GO with conditions C1-C4, Phase 2 in 5 slices, no new agents, reviewer = /code-review + checklist ·
0021 recognition: name + duration on MusicBrainz, iTunes witness, Inbox below threshold, no ShazamKit, no fingerprint yet ·
0022 storage root (Proposed): library in Application Support, audio out of backups, Documents inbox in Phase 4

## ASSUNTO (defaults applied, not confirmed by the user)
- Library formats are mixed MP3/M4A/FLAC (the 4 real files tried were M4A). Parser corpus synthetic until the user
  exports real file names.
- Slip mode ships in the core, off by default. Test device is 60 Hz (iPhone 15, iOS 26.2.1): 120 Hz "not verified".
- ADR 0017 gesture thresholds (reduction > 50 pt, swipe > 60 pt, gap 28 pt): agent's choice, validated by the 60 s test.

## Decided by the user
- 12-06: C3 accepted by ear (no clicks/gaps in the 10 min soak with scratching), no re-measure.
- 12-05: S0.6: no audio fingerprint for now, unusable names go to the Inbox; AcoustID reconsidered in Phase 4.
- 12-05: Gate 0b GO with conditions; S0.6 as Phase 2 slice 2.1; Phase 2 plan approved as is; the 2 Idea Lab
  proposals from the review discarded.
- 12-05: S0.5 closed; the library is **mostly untagged** → recognition (SPEC 9.2 steps 2-3) is the main path.
  The user's PWA repo `sonance` may be read (never modified) for its recognition attempt ("works rather badly").
- 12-05: S0.3b: SwiftUI overlay (ADR 0018); double tap = play/pause on the mini-vinyl kept (user's choice, build 8).
- 12-04: latency criterion recalibrated for 60 Hz (ADR 0017); dials handLead -0.5, predicted off, tap deferred.
- 12-02: Smart App Control on, Linux CI (ADR 0015). 12-01: dedicated free Apple ID in Sideloadly (ADR 0006, 0014).

## Open questions for the user
- GitHub "Keep my email private" + "Block command line pushes that expose my email" on?
- Export of real file names (optional, local only). Era UI name (Phase 3+). Idea Lab: 5 proposals, none approved.

## Standing reminders for the user
- No iOS 27, auto-updates off, Developer Mode on until the spikes end · no "Apple Devices" app · global Background
  App Refresh as the user likes (Sonance's switch on) · usage credits off, advisor off · re-sign by 12-12 21:42.

## NON CONFERMATO and risks
Hang payloads via MetricKit (crash payloads CONFIRMED on the free-signed build 11, 12-06) · Deezer ToS for metadata (before Phase 6).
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
- s10 (opus, 12-05, slice 2.1): no Fable. Start: session 20% / Fable 9% (reset 12-06 01:00).

Budget (ADR 0010): Phase 1 used 2/2. Phases 2-4: escalation only after 2 failed attempts with other models. Amber at 70%, red at 90% of the Fable bar.
