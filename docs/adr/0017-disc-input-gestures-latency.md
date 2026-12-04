# 0017 — Disc input, gesture arbitration and the 60 Hz latency criterion

Status: Accepted (Phase 1, S0.3a, 2026-12-04). Recalibrates the latency budget of ADR 0007 and SPEC 12 / 19 #1 for
60 Hz devices (approved by the user 2026-12-04). Settles the gesture conflict of SPEC 7.3 and the Audio <-> UI
contract of SPEC 8. Evidence: `reports/spike-0.md` S0.3a (iPhone 15, iOS 26.2.1, IPA `0.1.0 (4)` and `(5)`).

## Context
SPEC 8 proposed `UIView` touches (coalesced, `UITouch.timestamp`) plus `CADisplayLink` instead of a SwiftUI
`DragGesture`, to be validated in S0.3a. SPEC 7.3 proposed: the disc zone is the hand, a short tap is play/pause,
track change and reduction live outside the disc. ADR 0007 set "<= 15 ms software, from the newest touch of the
batch to the first rendered sample it influences, total <= 30 ms with hardware latency" without a measurement.

Measured on the device (speaker, screen on):

| IO buffer | software `present` p50 / p95 / max | `drain` p95 | touch age p50 | `outputLatency` | total p95 |
|---|---|---|---|---|---|
| 5 ms | 19.0 / 21.2 / 33.0 ms | 13.8 ms | 8.7 ms | 15.6 ms | 36.9 ms |
| 2.5 ms | 15.2 / 16.2 / 26.2 ms | 11.2 ms | 8.6 ms | 15.6 ms | 31.9 ms |

- `drain` = render-callback start minus touch timestamp; `present` = the callback's `mHostTime` minus touch
  timestamp. `present - drain` p50 = 5.2 ms at 2.5 ms (about two buffers): `mHostTime` is the output time of the
  buffer's first frame. `UITouch.timestamp` and `mach_absolute_time` share a clock: 0 negative samples in about
  7,000. Both facts were NOT CONFIRMED in `docs/API_NOTES.md` and are now measured.
- About 8.6 ms of the software figure is iOS delivering the touch to the app (60 Hz batches, 120 Hz digitizer,
  2 coalesced samples per batch): not controllable. The app's own share is the callback wait (<= one buffer) plus
  the output offset.
- The 60 s false-positive test failed once with the title band adjacent to the disc (a scratch on the lower rim is
  a horizontal motion), then passed twice with a neutral gap.

## Decision
1. **Input.** A `UIView` hosted in `UIViewRepresentable` handles `touchesBegan/Moved/Ended/Cancelled`, always
   consumes `coalescedTouches(for:)`, passes `UITouch.timestamp` unchanged, one finger only. `CADisplayLink` draws and
   retries a deferred `end`. **Predicted touches are off** (chosen by ear; they stay as an option in the code,
   folded into the last real timestamp, never a future one). The gesture logic is pure and tested on Linux:
   `DiscTouchTracker`, `TapClassifier`, `ScratchGestureInterpreter` (`SonanceCore`).
2. **Gesture arbitration on the player.**
   - Disc zone = hand and scratch. Hit area = the disc plus 10% of the radius beyond the rim. Dead zone near the
     spindle (15% of the radius): no rotation from unstable angles.
   - Tap on the disc (< 150 ms and < 8 pt) = play/pause with the motor curves. Default strategy **deferred**:
     nothing reaches the audio until a threshold is crossed; then `begin` plus one move carrying the rotation since
     first contact (no jump); held still for 150 ms = the hand grabs the record. *Immediate* stays as an option.
     All movement, engaged or not, counts toward the tap distance.
   - Track change = horizontal swipe (> 60 pt, mostly horizontal) on the title band, outside the disc, separated
     from it by a neutral gap of at least 28 pt. Reduction = drag down (> 50 pt) from the handle zone at the top.
     Vertical system gestures are deferred on the player. Every gesture has a button alternative.
   - If the engine stops mid-gesture (pause, interruption, route change), the hand is ended once and the rest of the
     gesture is ignored.
3. **Hand tuning (by ear).** `handLead` -0.5, flick threshold 2.5x, flick deceleration 4/s, release 0.2 s
   (`ScratchController.setHandTuning`, `setReleaseTime`).
4. **Latency criterion at 60 Hz** (replaces the 15 / 30 ms figures of ADR 0007 for 60 Hz devices): software
   `present` p95 <= **17 ms** with a 2.5 ms IO buffer, and `present` p95 + `outputLatency` <= **32 ms** on the
   built-in speaker. Wired output is expected to be lower (not measured). Bluetooth/AirPlay: not guaranteed, stated
   in the UI. The original 15 / 30 ms stay the target for 120 Hz devices ("not verified", no device).
5. **Measurement.** The UI marks the end of every delivered touch batch (`ScratchController.markTouchBatch`, newest
   real touch). Each marker gives one `drain` and one `present` sample in lock-free histograms (0.25 ms bins).
   Latency comes only from markers, so display-link grabs and cancels never pollute it. The Diagnostics report shows
   p50/p95/max, the sample counts, the negatives and `present - drain`.
6. **IO buffer policy.** 2.5 ms is requested while the player with the disc is on screen. Elsewhere (lists, screen
   locked, background) a larger buffer saves battery. The value and a glitch-free switch are decided in Phase 3/5
   with the Diagnostics. Cost at 2.5 ms: longest scratch callback 0.15 ms (6% of the buffer), 0 late callbacks,
   0 starved frames.
7. **Disc rendering.** An asymmetric procedural texture (grooves, grain, dust, micro-scratches, off-centre label mark),
   rendered once off the main thread (about 47 ms in the background, 0.04 ms to apply), rotated by the GPU, under a
   fixed highlight. Angle = playhead extrapolated from the published platter state and compensated for
   `outputLatency`. Rotation readable at 1x and while scratching (user); 0 dropped frames in each 60 s test.
8. **Pressing.** `PaletteExtractor` (OKLab histogram, OKLCH harmonization with capped lightness and chroma),
   tested on code-generated fixtures. Near-white, near-black or low-chroma covers fall back to classic black.

## Consequences
- The Phase 3 player reuses `ScratchTouchView`, the interpreter and the disc layers; the spike screen goes away.
- Scratching a paused record does not reach the audio yet, because the engine is stopped after the brake. Phase 3/5
  decides whether to keep the engine running while a hand is on the record.
- Haptics (SPEC 7.3) are not part of the spike.
- The contract of SPEC 8 grows by `markTouchBatch(timestamp:)` and `setHandTuning(lead:flickThreshold:flickDeceleration:)`.
