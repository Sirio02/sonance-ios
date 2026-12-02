# PlatterModel and the SonanceDSP kernel

Status: design + implementation of the local half of spike S0.2 (2026-12-02). Not compiled yet: no Swift
toolchain on the development PC (see "Unverified"). Implements ADR 0008; respects ADR 0002, 0007, 0012 and
SPEC 7.2, 7.3, 8, 19 #1, #2, #17. The `AVAudioEngine` integration is out of scope and plugs into section 8.

## 1. Layout

One SwiftPM package, `src/Package.swift` (name `SonanceKit`, tools 6.0, Swift 6 language mode, no dependencies):

| Target | Path | Contents |
|---|---|---|
| `SonanceCore` | `src/SonanceCore/Sources` | `PlatterMath`, `PlatterConfig`, `PlatterModel`, `PlatterSnapshot`. No imports at all. |
| `SonanceDSP` | `src/SonanceDSP/Sources` | `PCMWindow`, `VariableRateReader`, `ScratchKernel`, `ScratchCommand` + `ScratchCommandRing`, `PlatterStateMailbox`, `ScratchController`. Imports `SonanceCore` and `Synchronization` only. |
| tests | `src/*/Tests` | XCTest. |

`cd src && swift build && swift test` on Linux, Windows, macOS. `project.yml` can later consume it as one local
package (`packages: SonanceKit: { path: src }`, products `SonanceCore`, `SonanceDSP`). XCTest was chosen over
swift-testing: it ships in every Swift 6 toolchain on the three platforms and needs no macro plugin.

## 2. One model, two bodies

Units: `playhead` in **source frames** (Double), `rate` dimensionless (seconds of audio per second; 1 = normal,
negative = reverse). One `stepFrame()` = one output frame (`dt = 1 / outputSampleRate`), and
`playhead += rate * sourceSampleRate / outputSampleRate`. The angle is never stored:

    angleDegrees = (playhead / sourceSampleRate * rpm * 6) mod 360        one turn = 60 / rpm s of audio

`rpm` (33 1/3, 45, 78) only changes this mapping and the hand mapping; the playback speed is `pitch`.

The physical picture is a record on a slipmat on a motor-driven platter:

- **Motor** (`motorRate`): constant torque toward `motorOn ? pitch : 0`. Per frame it moves by at most
  `slew * dt` and lands on the target exactly. `slew = pitch / startTime` when speeding up,
  `pitch / brakeTime` when slowing down, so start and brake take exactly the configured 0-3 s (a linear pitch
  ramp, like a direct-drive deck). A time of 0 is replaced by `minimumRampTime` (5 ms): the rate never steps.
- **Record** (`rate`), three modes:
  - `coupled`: `rate = motorRate` (stuck to the platter).
  - `hand`: follows the hand (section 3); the motor keeps turning underneath.
  - `releasing`: slipmat friction, i.e. constant deceleration toward the motor, `rate` moves by
    `releaseSlew * dt` until it equals `motorRate`, then `coupled`.
- **Release**: normal release `releaseSlew = max(1, |motorRate - rate|) / releaseTime`, so the record is back
  on the motor within `releaseTime` (default 0.2 s, SPEC bound 0.3 s) from any speed. **Flick / backspin**: if
  the release speed is `>= flickThreshold` (2.5x, either direction), `releaseSlew = flickDeceleration`
  (4 rate units/s): from +5x it coasts 1 s, from -5x it runs backwards and recovers in 1.5 s.
  The rate is continuous across the release in every case; the UI velocity only classifies the gesture.
- **Slip**: while the hand is on, `ghostPlayhead` advances with `motorRate`. On release the model raises
  `pendingJump`; the kernel fades out, calls `completeJump()` (playhead = ghost, record coupled), fades in.
  `seek(toFrame:)` uses the same mechanism.
- **Alignment**: once coupled at exactly 1x with equal sample rates, the playhead drifts by at most 0.001
  frame per frame (0.1%, about 1.7 cents) onto a whole frame, in at most 500 frames. From then on the reader
  output is a bit-exact copy of the PCM (`isAligned`), which makes the hand-off out transparent.
- **Limits**: `lowerLimit` / `upperLimit` pin the playhead (`isAtLimit`); rotation pushed against a stop is
  dropped, so reversing responds at once.
- Rate clamp: `|rate| <= maximumRate` (6). Every config field is range-checked (`sanitized()`); non-finite
  commands are ignored.

## 3. From 60 Hz touches to a per-sample rate

Problem (ADR 0007): touches arrive in batches every 16.7 ms. Chasing positions gives 60 Hz pitch steps;
extrapolating positions gives correction bursts (simulated: +-0.8x ripple on a 4 Hz baby scratch).

Chosen: **position constraint through a planned C1 target and a critically damped follower.**

1. `handBegin`: `handTruth = handTarget = playhead + rate * tau` (tau = `handTimeConstant`, 4 ms). With this
   anchor the critically damped stop has no overshoot: the record comes to rest 4 ms of audio after the
   touch, with no jump and no reverse blip.
2. `handMove(deltaTurns, timestamp)` (every coalesced touch, in order):
   `handTruth += deltaTurns * 60 / rpm * sourceSampleRate` (exact accumulation: no drift, 1 turn = 60/rpm s).
   Velocity estimate `V = delta / span` over timestamp spans `>= velocityWindow` (8 ms), with the span capped
   at 1.5 touch intervals (a resting finger sends no events). Zero or backward timestamps never divide.
   Then a new **segment** starts: from the current target state `(handTarget, targetVelocity)` to the aim
   `P = handTruth + handLead * V * D` with end velocity `V`, over `D` = measured interval between batches.
3. Per frame, target velocity = derivative of the cubic Hermite segment
   `v = 6u(1-u) * (P - x0)/D + (3u^2 - 4u + 1) * v0 + (3u^2 - 2u) * V`, `u = t / D`; after `D` a linear tail
   `V * (2 - t/D)` to zero; after `2D` zero (**finger still = record still = silence**). The target position
   is the running integral of `v`.
4. Follower: `rate += (w^2 * e + 2w * (v - rate)) * dt`, `w = 1 / tau`, `e = (handTarget - playhead)` in
   seconds. Critically damped, velocity feed-forward, `w * dt = 0.005`: stable, no overshoot.

The target velocity is continuous by construction and the follower removes the remaining corners, so the
rate has no steps: measured largest change per sample 0.005 (0.5% of 1x) during a baby scratch.

`handLead` trades smoothness for latency (simulation, 4 Hz +-2.26x scratch, touches delivered 4-12 ms late):

| `handLead` | curve | rate ripple | delay vs finger at 60 Hz | at 120 Hz |
|---|---|---|---|---|
| **-0.5 (default)** | quadratic B-spline of the touches | 0.03-0.06x | 1.5 D + delivery = 29-37 ms | 16-25 ms |
| -0.25 | in between | 0.14-0.17x | 25-33 ms | 14-22 ms |
| 0 | Hermite to the latest touch | 0.26-0.34x | 22-30 ms | 12-20 ms |
| +0.25 | predicts | 0.4-0.5x, overshoots turns | 18-26 ms | 10-18 ms |

With -0.5 a stop lands exactly on the hand position (aim + tail = truth). Quality comes first (CLAUDE.md), so
the smoothest setting is the default; S0.3a tunes it by ear on the device.

**Latency budget (ADR 0007):** the definition is "latest touch timestamp -> first rendered sample it
influences". Commands are drained at the top of every render callback and act on the first frame of that
callback (the follower accelerates immediately), so the software part is main-thread delivery + at most one
IO buffer (about 5 ms) <= 15 ms. The table above is the different, perceptual figure (time for the audio
to reach where the finger was); it is reported so nobody confuses the two.

If the hand outruns the clamp, rotation beyond `maximumLag` (0.25 s of audio) is dropped at the next touch.

## 4. Reader (`VariableRateReader`, stateless)

- **Interpolation**: 4-point Hermite (Catmull-Rom) at `position` (Double, absolute track frame, any sign).
  On a whole frame the stored sample is returned untouched; with gain exactly 1 the output is bit-identical
  to the PCM, forwards (rate 1) and backwards (rate -1).
- **Direction**: the reader has no direction state; reverse is just a decreasing position.
- **Anti-alias for `a = |step| > 1`**: triangular kernel sampled at 13 fixed taps (weights `7 - |j|`, sum 49)
  spaced `h / 7`, half-width `h = min(a * min(1, a - 1), 6)` source frames: 0 at 1x (continuous with plain
  Hermite), `h = a` from 2x (nulls on the frequencies that would fold to DC). Weights are constant and
  offsets continuous in the rate, so the output is continuous in position *and* rate (no kernel switching).
  Measured: at 4x a tone at 0.25 or 0.45 fs is below 1%; 480 Hz keeps 99%. It is a mitigation, not a
  brick wall: about -8 dB at the new Nyquist, first side lobe -26 dB, and treble droop above 2x.
- **Cost**: `|step| <= 1`: 4 loads + about 12 flops per sample and channel. Above 1x: 13 Hermite evaluations,
  about 200 flops, i.e. about 20 Mflop/s for stereo 48 kHz, well under 1% of one core, only while scratching
  fast. A polyphase windowed sinc can replace it behind the same function if listening tests ask for it.
- **Missing PCM**: frames outside the track are true silence (read as 0, no fade). A window edge inside the
  track is missing PCM: `edgeGain` is a smoothstep of the position that reaches 0 `reach` (8) frames before
  the edge, `edgeFadeFrames` (1024) long. Being a function of position only, it cannot click at any speed:
  `|dgain| <= 1.5 * |dx| / 1024`. Empty window = silence.

## 5. Kernel (`ScratchKernel`, one value type on the render thread)

Per frame: (1) jump fade: if `pendingJump`, a linear phase goes down by `1/declickFrames` (144 = 3 ms), the
jump happens at zero, then it rises; applied through a smoothstep. (2) availability gain: follows `edgeGain`
down immediately, rises at most `1/declickFrames` per frame (PCM that arrives late fades in).
(3) `out = read(position, step) * gain` for each channel (mono source feeds both). (4) `platter.stepFrame()`.
`starvedFrames` counts window misses for Diagnostics. Rendering in any block size gives identical output.

API: `apply(_ command)`, `drain(_ ring)`, `render(window:left:right:frameCount:)`, `snapshot`. All buffers
are caller-owned; nothing allocates.

## 6. Threading

| Owner | State | Crossing |
|---|---|---|
| main thread | `ScratchController` (carry of undelivered rotation, deferred `end`) | pushes `ScratchCommand` values |
| shared | `ScratchCommandRing`: fixed-size SPSC ring, 512 slots, two `Atomic<Int>` | wait-free push / pop |
| render thread | `ScratchKernel` (the `PlatterModel`, gains). Single owner: no torn state | |
| shared | `PlatterStateMailbox`: sequence lock over `Atomic<UInt64>` fields | writer never waits; reader retries |
| decoder thread | PCM buffers | publishes `PCMWindow` views (integration, section 8) |

Everything the UI sends is a command in one ordered ring (touches, motor, pitch, rpm, slip, seek, prepare),
so there is no separate set of parameter atomics to keep consistent. A full ring never blocks: moves are
carried into the next move, an `end` is retried. The UI reads `playhead`, `rate`, flags and the host time of
the publication and extrapolates `playhead + rate * (now - hostTime)`; the angle is `PlatterMath.angleDegrees`.
Atomics come from `Synchronization` (iOS 18+, fine for target iOS 26; SPEC 8 asked for this decision).

## 7. Extension points (ADR 0012)

Era wow/flutter and dust read `angleTurns`, `rate` and `motorRate` from the snapshot (`AudioEffectSlot` after
the kernel); pitch fader = `setPitch`; backspin = flick; 33/45/78 = `setRPM`; cut fader = a gain after the kernel.

## 8. Hand-off seam for the integration (opus)

- **In** (touch-down, or pause/play with a brake/start time): compute the frame the player node will play at
  the first sample of the next render quantum, send `.prepare(frame:motorOn:)` then the gesture. At pitch 1
  and equal sample rates the kernel output is bit-identical to the player node from that sample, so the swap
  (or a few-ms crossfade) is exact by construction. Otherwise use the SPEC 8 mini-crossfade.
- **Out**: wait for `isAligned` in the mailbox (<= `releaseTime` + 10 ms after a normal release), schedule the
  player node at `playhead + frames until its start time`, crossfade a few ms. With pitch != 1 or a sample
  rate mismatch there is no alignment: use `mode == coupled` and the crossfade.
- **PCM window**: the render callback passes a `PCMWindow` each quantum. Windows are addressed by absolute
  track frame, so replacing a window by an overlapping one is inaudible. Contract: never retire a window
  that contains the playhead unless the new one also contains it with `reach + edgeFadeFrames` of margin
  (otherwise the fade-out has nothing to read). Suggested: two buffers and an atomic index.
- **Clock**: the kernel is driven by rendered frames only (engine sample time is the master). The integration
  supplies `hostTime` to the mailbox for display extrapolation and subtracts `outputLatency` on the UI side.
- **Sample rates**: `PlatterConfig.sourceSampleRate` / `outputSampleRate`; the reader resamples (44.1 <-> 48).
- Keep the kernel in an `UnsafeMutablePointer<ScratchKernel>` and capture ring and mailbox once.

## 9. Properties proved by tests

`SonanceCoreTests`: one turn = 60/rpm s at 33 1/3, 45, 78 (free play and by hand, paused exact, playing
within 2%) · angle = playhead * rpm * 6 mod 360 with error < 1 degree at pitch 1.08 / 0.92 / 1 · a quarter turn
of the hand turns the disc 90 +- 1 degrees, both directions · motor start / brake last the configured time
+- 2 frames (0, 0.25, 0.6, 3 s), monotonic, exact landing · pitch ramp · return to exactly 1x within
`releaseTime` (0.1, 0.2, 0.3 s) from hold, -1.5x, +2x, monotonic · re-alignment to a whole frame in <= 502 frames,
then exactly 1 frame per frame · flick and backspin durations `|r0 - 1| / deceleration`, monotonic, reverse
travel > 1 s · grab without overshoot or reverse blip · 60 / 120 Hz touches with 4-18 ms delivery: rate step
per sample < 0.02, steady hand ripple < 2% · baby scratch peaks within 15% of ideal · finger still = rate 0 ·
rate clamp and lag shedding · slip ghost advances with the motor (and not when paused), return lands on it ·
seek waits for `completeJump` · limits · NaN / Inf / huge / zero-dt / backward-timestamp inputs stay finite
and clamped · garbage config is sanitized.

`SonanceDSPTests`: bit-exact copy at rate 1 aligned for block sizes 1, 7, 256, 4096, stereo, including -0.0 ·
bit-exact from frame 0 of a track · bit-exact again after scratch + release · exact mirror at rate -1 ·
Hermite exact on lines, < -60 dB error on 1 kHz · reader continuous in the rate (Lipschitz in the kernel width) ·
anti-alias levels · **no click**: for every pair of consecutive output samples

    |y[n] - y[n-1]| <= L * (|x[n] - x[n-1]| + |h[n] - h[n-1]|) + P * |g[n] - g[n-1]| + 1e-5

with `x` position, `h` kernel half-width, `g` gain, `L = 2 * max |s[k+1] - s[k]|` (Lipschitz constant of the
Catmull-Rom interpolant of the source) and `P = 1.25 * max |s|`; plus, while audible, `|dx| <= 6.002` and
`|drate| < 0.02` per sample; and when either gain is 0 only the gain term is allowed (a position jump is legal
only in silence). Checked on direction reversal + release (60 and 120 Hz touches), flick and backspin through
the full anti-alias range, motor brake / start (including 0 s) and pitch change, slip return, seek ·
fade to silence before a missing edge (monotonic, bounded, silent `reach` frames before it), fast reverse into
missing PCM, late PCM fades in, track boundaries are not misses · extreme commands give finite, bounded output ·
degenerate buffers · ring FIFO / overflow / wrap-around, controller carry and deferred end, mailbox round trip.

Thresholds were cross-checked with a throwaway Python port of the model and reader (double precision).

## 10. Unverified

Compile: **verified 2026-12-02** on Linux CI (Swift 6.3.3, job `swift-test-linux`, ADR 0015): `swift build
--build-tests` with no errors, all 50 XCTest tests pass with no threshold changed, so the compile items and the
Float32 equality asserts below are closed for Linux. Still open: arm64/iOS codegen (the package is not in the app yet).
History: a static desk check
(opus, 2026-12-02) found no certain error; the compiler still has to settle: type-checker time on the Hermite
velocity expression in `PlatterModel.stepFrame` and on `PlatterModelTests` line 50; `UnsafePointer(left)` into an
Optional parameter (`TestSupport`); `Atomic` with a default value inside a class; test discovery for two test
modules in Swift 6 mode. Original list:
- `Atomic<Int>` / `Atomic<UInt64>` as `let` stored properties of a `final class` and the ordering spellings
  (`.relaxed`, `.acquiring`, `.releasing`, `.sequentiallyConsistent`).
- `swiftLanguageModes: [.v6]` and `platforms: [.iOS(.v18), .macOS(.v15)]` with tools 6.0.
- `PCMWindow: @unchecked Sendable` holding `UnsafePointer<Float>?`; `ScratchCommandRing: @unchecked Sendable`.
- Trailing closures of the test helper `driveHand` (forward-scan matching to `hand:`); implicit
  `UnsafeMutablePointer` -> `UnsafePointer` conversions in tests; `XCTAssertEqual(ring.pop(), .setPitch(..))`.
- `import XCTest` + `import Foundation` on Linux (Swift 6.3.3, ADR 0015).
- Float32 vs the Python double-precision port: bounds have slack (1e-5), but equality-style asserts
  (first silent frame, exact landings) have only been reasoned, not run.

Device (S0.2 CI half, S0.3a):
- Real-time safety: no retain/release, exclusivity check or allocation in the callback (class references to
  ring and mailbox, `Optional<ScratchCommand>` return, kernel storage); Atomic codegen on arm64; debug builds
  of the package are not real-time safe (build it optimized even in Debug app builds).
- 0 underruns in 10 min (S0.2 exit criterion); CPU of the 13-tap path at 6x.
- Touch delivery on the 60 Hz device: batch interval, coalesced sample rate, touch age; hence the real value
  of the table in section 3 and the best `handLead`, `handTimeConstant`. 120 Hz paths are "not verified".
- Software latency <= 15 ms by the ADR 0007 definition, measured with Diagnostics.
- Audible quality: anti-alias droop above 2x, flick deceleration, 0.1% alignment drift, linear motor curves.
- Reverse blip of about -0.16x for a few ms after an abrupt stop from 2x with no decelerating touches
  (follower settling); expected inaudible, to confirm by ear.
