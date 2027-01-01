# 0017 — Disc input, gesture arbitration and the 60 Hz latency criterion

Status: Accepted (S0.3a, 2026-12-04; recalibration approved by the user). Supersedes the 60 Hz latency figures of
ADR 0007 / SPEC 12 / SPEC 19 #1; settles SPEC 7.3 (gesture conflict) and SPEC 8 (contract). Evidence:
`reports/spike-0.md` S0.3a (iPhone 15, iOS 26.2.1, IPA 0.1.0 (4) and (5)).

## Context
Measured on the speaker, screen on. IO 5 ms: software `present` p95 21.2 ms, total 36.9 ms. IO 2.5 ms: p50/p95/max
15.2/16.2/26.2 ms, total 31.9 ms (`outputLatency` 15.6 ms). About 8.6 ms is iOS delivering the touch to the app
(60 Hz batches, 120 Hz digitizer): not controllable. `present - drain` p50 5.2 ms shows `mHostTime` = output time of
the buffer's first frame; 0 negative samples in about 7,000 confirm `UITouch.timestamp` shares the host clock.
The 60 s false-positive test failed once with the title band adjacent to the disc, then passed twice with a gap.

## Decision
1. **Input:** `UIView` in `UIViewRepresentable`, `touches*` overrides, always `coalescedTouches(for:)`, timestamps
   unchanged, one finger; `CADisplayLink` draws and retries a deferred `end`. Predicted touches **off** (by ear).
   Pure, Linux-tested logic: `DiscTouchTracker`, `TapClassifier`, `ScratchGestureInterpreter` (`SonanceCore`).
2. **Gestures:** disc (+10% of the radius beyond the rim, 15% spindle dead zone) = hand and scratch. Tap < 150 ms
   and < 8 pt = play/pause. Strategy **deferred** (begin once a threshold is crossed, carrying the rotation since
   first contact; held still 150 ms = grab); immediate stays as an option. Track change = horizontal swipe > 60 pt on
   the title band, behind a neutral gap >= 28 pt; reduction = drag down > 50 pt from the top handle. Vertical
   system gestures deferred; every gesture has a button. If the engine stops mid-gesture, the hand ends once.
3. **Tuning (by ear):** `handLead` -0.5, flick 2.5x, flick deceleration 4/s, release 0.2 s.
4. **Criterion at 60 Hz:** software `present` p95 <= **17 ms** with a 2.5 ms IO buffer; `present` p95 +
   `outputLatency` <= **32 ms** on the built-in speaker. Bluetooth/AirPlay not guaranteed (stated in the UI).
   15 / 30 ms stay the target for 120 Hz devices ("not verified").
5. **Measurement:** `ScratchController.markTouchBatch(timestamp:)` after each delivered batch (newest real touch);
   one `drain` + one `present` sample per marker, lock-free 0.25 ms histograms (`docs/design/platter-dsp.md` §13).
6. **IO buffer:** 2.5 ms while the player disc is on screen (scratch callback max 0.15 ms, 0 late, 0 starved);
   a larger buffer elsewhere, value and glitch-free switch decided in Phase 3/5 with the Diagnostics.
7. **Disc:** asymmetric procedural texture rendered once off the main thread (47 ms background, 0.04 ms apply),
   GPU rotation under a fixed highlight, angle from the extrapolated playhead minus `outputLatency`. Readable at 1x
   and while scratching; 0 dropped frames per 60 s test. Pressing: `PaletteExtractor` (OKLab/OKLCH), low-chroma
   covers fall back to classic black.

## Consequences
Phase 3 reuses the touch view, interpreter and disc layers. Scratching a paused record does not reach the audio
yet (engine stopped after the brake): Phase 3/5. Haptics not in the spike. Contract of SPEC 8 gains
`markTouchBatch` and `setHandTuning`.
