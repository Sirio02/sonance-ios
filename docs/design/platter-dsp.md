# PlatterModel and the SonanceDSP kernel

Status: design + implementation of the local half of spike S0.2 (2026-12-02). Since then built and tested on
Linux and macOS CI (ADR 0015, 0016); the "Unverified" notes below are historical. Implements ADR 0008; respects ADR 0002, 0007, 0012 and
SPEC 7.2, 7.3, 8, 19 #1, #2, #17. The `AVAudioEngine` integration is out of scope and plugs into section 8.

## 1. Layout

One SwiftPM package, `src/Package.swift` (name `SonanceKit`, tools 6.0, Swift 6 language mode, no dependencies):

| Target | Path | Contents |
|---|---|---|
| `SonanceCore` | `src/SonanceCore/Sources` | `PlatterMath`, `PlatterConfig`, `PlatterModel`, `PlatterSnapshot`. No imports at all. |
| `SonanceDSP` | `src/SonanceDSP/Sources` | `PCMWindow`, `VariableRateReader`, `ScratchKernel`, `CrossfadeGeometry`, `CrossfadeDeck`, `OutputStage` (`Equalizer`, `PeakLimiter`), `ScratchCommand` + `ScratchCommandRing`, `PlatterStateMailbox`, `ScratchController`. Imports `SonanceCore` and `Synchronization` only. |
| `SonanceAudio` | `src/SonanceAudio/Sources` | Apple only (section 12): `PlaybackEngine`, `AudioGraph`, `RenderState`, `PCMFeeder`, `FeedExchange`, `EngineControls`. Declared in the manifest only when the host is not Linux or Windows. |
| tests | `src/*/Tests` | XCTest. `SonanceAudioTests` run on macOS CI with manual rendering. |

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

API: `apply(_ command)`, `drain(_ ring)` (collects `drainedTouchBatches`, section 13),
`render(window:left:right:frameCount:)`, `snapshot`. All buffers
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
- ADR 0016 replaced the hand-off by "kernel always in the path"; the seam above stays the documented
  fallback. Track boundaries and the engine are in sections 11 and 12.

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

Update for the S0.2 CI half (sections 11-12, written without a local compiler): the timeline primitives
(`rebase`, timeline jump, `render(..., lowerBoundary:upperBoundary:)`) and `SonanceAudio` are not compiled
yet; first CI run pending. See section 12, "Least certain".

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
- ~~0 underruns in 10 min (S0.2 exit criterion)~~ **verified 2026-12-03**: 0 starved frames in 19:54, max callback
  0.40 ms on an 85.33 ms buffer (screen locked, rate 1, Release IPA). Still open: CPU of the 13-tap path at 6x.
- Touch delivery on the 60 Hz device: batch interval, coalesced sample rate, touch age; hence the real value
  of the table in section 3 and the best `handLead`, `handTimeConstant`. 120 Hz paths are "not verified".
- Software latency <= 15 ms by the ADR 0007 definition, measured with Diagnostics.
- Audible quality: anti-alias droop above 2x, flick deceleration, 0.1% alignment drift, linear motor curves.
- Reverse blip of about -0.16x for a few ms after an abrupt stop from 2x with no decelerating touches
  (follower settling); expected inaudible, to confirm by ear.

## 11. Track boundaries: timelines and `rebase` (S0.2 CI half)

Every queue entry has its own coordinates: frame 0 is its first frame, at its own sample rate, and its PCM
windows are addressed in them. The platter carries an opaque `timeline` tag (the entry id) next to the
playhead. Three primitives were added to the kernel; the 50 original tests run unchanged.

- **`PlatterModel.rebase(origin:timeline:sourceSampleRate:)`**: every frame-valued quantity `x` (playhead,
  slip ghost, hand truth and target, a pending seek in the old coordinates) becomes
  `(x - origin) * newRate / oldRate`; the rate (seconds per second), the motor, the hand plan and the
  release are untouched. Nothing audible changes when the new coordinates address the same audio. With
  equal rates and a whole `origin` an aligned playhead stays aligned, so the concatenation is bit-exact.
- **Timeline jump**: `seek(toFrame:timeline:sourceSampleRate:)` / `ScratchCommand.jump`: the usual
  de-clicked jump (fade out 3 ms, switch at zero gain, fade in); the switch lands exactly on the target
  frame of the other track and carries the hand state over through `rebase`. `ScratchCommand.load` is the
  hard version (`prepare` in another timeline) for a queue loaded while the output is inaudible.
- **`ScratchKernel.render(window:left:right:frameCount:lowerBoundary:upperBoundary:) -> Int`**: renders like
  `render` but returns before the first frame whose playhead is `>= upperBoundary` or `< lowerBoundary`,
  and right after any jump completed (seek, slip return, timeline jump). That frame is silent anyway (jump
  fade at 0); the window passed in may not hold the new position, so the caller picks a window again before
  the fade-in reads it (review finding 4: a seek outside the window no longer counts as starved frames). The
  plain `render` loops over these early returns with the same window. The stop depends on the playhead only,
  so the output is independent of the block size.

**Crossing.** The render callback passes `upperBoundary = N` (frames of the current entry) only when the next
entry's PCM is already published around the landing frame, and `lowerBoundary = 0` only when the previous
entry's tail is. When the kernel stops there it calls
`rebase(origin: N, timeline: next, sourceSampleRate: nextRate)` (forward) or
`rebase(origin: -Nprev / k, timeline: previous, ...)` with `k = prevRate / rate` (backward, scratching back
over the start) and renders the rest of the quantum with the neighbour's window. 0 gap, 0 overlap: the
crossing happens at the exact frame where the playhead reaches the boundary, in time, whatever the rates.
Track boundaries are still not misses: no fade, no starved frame.

**Guard frames.** Interpolation near a boundary needs audio on the other side (Hermite support 2 frames,
anti-alias kernel up to 6). Every window that starts at frame 0 carries 16 head-guard frames (the previous
track's last frames) and every window that reaches the end carries 16 tail-guard frames (the next track's
first frames), both **resampled to this track's rate with the kernel's own reader** (exact copies when the
rates are equal), with four frames of this track placed beyond the neighbour's edge as interpolation context.
At 1x on whole frames the guards are never read (bit-exact concatenation); while scratching across, or at a
sample-rate change, they make the read continuous. A guard is shown to the kernel only when the crossing is
armed: without the neighbour the start of a track is true silence and its end is presented as a missing edge
(`trackFrameCount = Int.max`), so a late decoder gives the usual position-based fade and starved frames, never
a click.

**Sample-rate change (44.1 <-> 48 kHz).** The engine output rate is fixed while it runs. Tracks at another rate
are read by the kernel at `step = rate * sourceRate / outputRate` (the reader resamples, section 4); the
crossing rescales the playhead by `newRate / oldRate`, which keeps the time exact, and the guards are in each
side's rate. Proved on Linux with a tone whose phase runs on across a 44.1 -> 48 and a 48 -> 44.1 boundary:
output = the tone read at the record's position within 2e-3, the record's clock advances by exactly one
output frame per frame (except the documented 0.1% alignment nudge), gain 1 throughout, and the section 9
bound holds. In the app, the engine's source node is rebuilt at the first track's rate when a queue is loaded
while stopped, so the common case (an album at one rate) is bit-exact in the kernel and Apple's converter in
the mixer does the hardware rate; only a mid-queue rate change goes through the Catmull-Rom path.

**Repeat.** With repeat on, the last entry's next is the first; a single-track queue is its own neighbour,
which loops gaplessly with the same mechanism (`rebase(origin: N, timeline: same id)`).

**MP3.** No MP3 encoder exists on macOS, so MP3 gapless (LAME/Xing header) cannot be generated in CI. It is
left to device verification with the user's own files; MP3 without a gapless header keeps its padding
(SPEC 8, documented limit).

## 12. Engine integration (`SonanceAudio`, ADR 0016)

**Graph.** `AVAudioSourceNode` (non-interleaved stereo Float32) -> main mixer. No player node, no hand-off. Equalizer
and limiter run inside the source node's block (section 14; until 5.3a the EQ was an `AVAudioUnitEQ` node).

**Render callback** (`RenderState`, in memory allocated once and reached through a raw pointer; ring, mailbox,
exchange and controls through `unowned(unsafe)` references, no reference counting): load the published table
(acquire) -> drain the command ring -> read the gate atomics -> render in passes, crossing boundaries
(section 11; with the crossfade in play `renderCrossfading`, section 14) -> equalizer -> limiter -> output gate
-> publish the mailbox (with the timeline) -> acknowledge the table (release)
-> Diagnostics. No allocation, lock, Objective-C message, existential or `print`; every spot is commented.

**Output gate.** A 20 ms linear ramp after the kernel, exactly 1 (bit-transparent) or 0 at rest. Needed because a
stopped record outputs a constant sample (rate 0 holds the last value): pause = motor brake, then the gate
closes, then the engine pauses; play = engine start, gate opens, motor start. This is the SPEC 8 anti-click
fade on play/pause, applied only where the brake leaves a DC level. Every `setGate` stores both the target and a
snap request (`gateOpen` first, `gateSnap` with release; the callback exchanges the snap with acquire, then
reads the target), so a stale request never survives: `.none` ramps, `.toTarget` jumps (a settled load while
stopped, an interruption), `.fromSilence` restarts at 0 and ramps (every `play()` or configuration-change
restart of a stopped engine, whatever gain the last callback left).

**Decoder (`PCMFeeder`)**, off the render thread (a serial queue polled every 20 ms; in tests a synchronous mode
runs before every offline block). Reads `AVAudioFile` (Float32, non-interleaved) in 32k-frame chunks into
**3 preallocated slots** of 60 s at 48 kHz each (23 MB per slot, in memory only while used: a slot the published
table does not name is given back to the system in the first round with nothing to publish, slice 9.0). Windows: 60 s of the track, 20 s behind the playhead; refill when less than
15 s is left ahead or 5 s behind. It keeps, in priority order: windows that hold the playhead and are not yet
replaced by a safe one (the section 8 contract; and, after decoding, the published window that holds the
playhead best whenever the new table would not hold it with margin, so a failed decode or a missing free slot
never retires the playing window), a window around each target (the playhead and a pending seek
or track change), the next track's head when that window reaches the end, the previous track's tail for 10 s
after a crossing. Guard frames are read through separate `AVAudioFile` readers, so window decodes stay
sequential. A file that ends before its header says becomes shorter (the end is where decoding ends).

**Exchange (`FeedExchange`).** Two tables of descriptors (window = entry, slot, frames, channels, guards;
entry = id, rate, frames, next, previous) and two atomics. The feeder writes the spare table and publishes
(release); each callback loads (acquire), uses that table for the whole callback and acknowledges at the end.
The feeder writes a slot or the spare table only when `acknowledged == published` and never into a slot the
published table names. The render side chooses, per pass, the window with the largest margin around the
playhead. While the engine is stopped the main thread may force the acknowledgement (no callback can run).
Giving a slot's pages back (`giveBackUnusedSlots`, `MADV_FREE_REUSABLE`) destroys its contents, so it follows the
rule for writing it. The next track's head is decoded one round after the last window of its track (when the change is
still far), in the slot that window freed: two whole windows in memory at a track's end, not three.

**Clock.** Rendered frames drive the platter; the mailbox carries the timeline and a host time
(`mach_absolute_time` seconds): the quantum's `mHostTime` plus `frames / outputSampleRate`, the moment the frame
after the quantum (the one the snapshot describes) reaches the output. The UI knows the track and extrapolates.

**API.** `PlaybackEngine` (main actor): `load(urls, startIndex, repeatAll, playing)`, `play()` / `pause()`
through the motor, `seek(toSeconds:)`, `skip(to:)`, `setMotorTimes`, `setEQ(gains:preamp:)` /
`setEQPreset(_:)`, `setCrossfade(seconds:)`, `controller` (`ScratchController`), `platterState` (mailbox read),
`currentTrack`, `currentTime`, `statistics`, `resetStatistics()`. `seek` names its track (a timeline jump in the
same timeline), so a seek racing a gapless crossing lands in the intended track. A rebuild for a new rate copies
the old render state's platter and kernel configuration (pitch, RPM, slip, motor and release times) into the new
one. `AVAudioEngineConfigurationChange` restarts the engine if the deck was playing (gate from silence). iOS:
`.playback` session, interruptions (pause, resume on `shouldResume`), route change "old device unavailable"
(motor off and the 20 ms gate fade, then the engine pauses: no audible brake on the speaker).

**Diagnostics (S0.2 device criterion).** Starved frames (kernel, mailbox), render callbacks, longest callback
(`mach_absolute_time`, real-time safe) against the duration of the buffer it filled, callbacks longer than their
buffer. All atomics, read on the main thread; the app shows them in a 10-minute soak readout and in the report.
Since slice 5.0b a load, skip or seek no longer starves while the decoder catches up (see "Held targets" below):
the counter must stay at 0 through queue use too. `onStarved` reports every growth with the engine's last event
(load, loadAt, skip, seek, setUpcoming, crossing, queueEnd, scratch, start) and the time since it; the app logs it
and sums it per event in the report.

**Held targets (slice 5.0b).** The jump of `load`, `skip(to:)` and `seek(toSeconds:)` is held on the main actor
until the feeder has published PCM at the target (`PCMFeeder.isReady`: a window with margins around the target,
the next track's head when the target is near the end, and on the device a table acknowledged by a callback).
The feeder plans a held target first with a short window (1 s behind, 5 s ahead), then the full one. On a running
engine the old track keeps playing meanwhile and the reads already answer with the target; on a stopped engine the
command goes to the ring at once and only `play()` (or a configuration-change restart) waits. A hold gives up
after 1 s or on a decode failure (`releasedUnready`). `setUpcoming` keeps the following tracks whose files match
the first new URLs in order (same id, PCM kept) and returns the tracks for all URLs.

**Tests** (`SonanceAudioTests`, macOS CI, offline manual rendering, synthetic fixtures generated in a temporary
directory and deleted):

| Test | Checks |
|---|---|
| `testFlatEQAtRateOneIsBitExactAgainstAVAudioFile` | stereo Float32 CAF, engine output = AVAudioFile's decode bit for bit; silence after the queue; EQ bypassed; 0 starved |
| `testMonoIntegerWAVIsBitExactOnBothChannels` | 16-bit mono WAV at 44.1 kHz feeds both channels bit-exactly |
| `testSeekLandsBitExactAfterTheDeclick` | the switch frame is silent and, after the fade-in, the output is the PCM from the target frame |
| `testGaplessLosslessQueueIsAnExactConcatenation` | three CAF tracks of odd lengths = exact concatenation; repeat wraps gaplessly |
| `testGaplessAACMatchesAVAudioFileDecodeOfEachFile` | two AAC m4a written by AVAudioFile: each keeps its exact length, output = concatenation of their decodes |
| `testSampleRateChangeBetweenTracksHasNoClick` | 44.1 -> 48 and 48 -> 44.1 kHz in a 48 kHz engine: one unbroken tone (within 2e-3), section 9 bound |
| `testLongOfflineRenderHasNoStarvedFrames` | 4 simulated minutes, 3 tracks, repeat, 4 s windows: 0 starved frames and bit-exact against the cyclic concatenation |
| `testScratchThroughTheControllerMatchesTheKernelAndHasNoClick` | a baby scratch sent through `ScratchController` between render blocks: engine output = a bare kernel's output bit for bit, and that output meets the section 9 bound |
| `testBassBoostEngagesTheEQAndFlatRestoresTheBypass` | the preset puts the EQ in the path with a sane level; flat restores the bypass |
| `testPlayAfterALoadWhileStoppedFadesIn` | DC track loaded while stopped, then `play()`: the gate starts at 0 and fades in (no snap) |
| `testTheFeederKeepsThePlayingWindowWhenTheRefillCannotDecode` | 2 slots, previous tail kept 3 s: the refill finds no free slot, the playing window stays; 0 starved, bit-exact |
| `testASeekOutsideTheWindowThatCompletesMidBufferIsNotAMiss` | 4 s windows, seek 0.5 s -> 15 s completing 144 frames into a buffer: 0 starved, bit-exact after the fade-in |
| `PlaybackEngineStarvationTests` (5.0b) | background feeding, 4 s windows, one callback right after each action: skip into an undecoded track, seeks outside the window and near the end, load while running (at 0 and at a position), queue end then load, play right after a load while stopped, repeat one then off: 0 starved; `setUpcoming` keeps a same-file next track; `onStarved` attribution (synchronous and background) |

Linux (`SonanceCoreTests` / `SonanceDSPTests`, new): `PlatterRebaseTests` (time, rate and motor kept; alignment
kept; a gesture follows the same trajectory in seconds across a rebase at 48, 44.1 and 96 kHz; pending seek
carried; timeline jump lands exactly and coupled; a same-timeline jump is a plain seek) and `TrackBoundaryTests`
(bit-exact three-track concatenation for block sizes 1, 7, 256, 4096; the rate-change tone; scratching back
into the previous track; timeline jump de-click and stop; infinite boundaries = the original `render`).

**Least certain** (not compiled before the first CI run): the `AVAudioSourceNode` render-block closure
signature and its sendability under the iOS 26 / macOS 26 SDK; `unowned(unsafe)` stored properties in a struct
kept in raw memory; Swift 6 isolation of `PlaybackEngine` (`nonisolated(unsafe)` observers, `deinit`);
`AVAudioFile.close()` in the fixtures; whether the main mixer and the EQ (then an Apple node) are bit-transparent in manual
rendering (the bit-exact tests will say); whether AAC written by AVAudioFile reports its exact length.

**Device (S0.2 exit criterion, not verifiable in CI):** 0 underruns in 10 minutes (soak readout), CPU of the
always-on kernel, no retain/release or allocation in the callback (Release build), background playback,
interruptions and route changes, configuration-change restart, MP3 gapless with the user's files.

## 13. Latency measurement and live tuning (S0.3a)

**Definition (ADR 0007).** Software latency = from the timestamp of the most recent touch of the delivered
batch (coalesced touches included) to the first rendered sample it influences. Commands act on the first frame
of the callback that drains them (section 3), so that sample is the first frame of that callback's buffer.

**Batch marker (one sample per delivered batch).** The UI calls `ScratchController.markTouchBatch(timestamp:)`
once at the end of every `touchesBegan` / `Moved` / `Ended` / `Cancelled` handler that sent hand commands, after
them, with the timestamp of the newest *real* touch of the batch. It pushes `ScratchCommand.touchBatch(timestamp:)`.
Latency samples come only from markers, never from `handBegin` / `handMove` / `handEnd`: those can carry synthetic
times (a held-still grab stamped with `CACurrentMediaTime()`, an `end` sent with the display-link time when the
view leaves the window), and one sample per callback from the newest hand command was biased low (with a ~21 ms
system IO buffer one callback can drain two 16.7 ms batches; the older, larger one was never recorded).

- **Ring.** A marker is low priority: `ScratchCommandRing.push(_:keepingFree:)` stores it only if
  `max(4, capacity / 8)` slots (64 of 512) stay free after it, so markers are the first thing a filling ring
  refuses and never cost a hand command its slot. A refused (or non-finite) marker is dropped: not counted in
  `droppedCommands`, never retried (it is a measurement, not state).
- **Kernel.** `apply(.touchBatch)` does nothing to the platter. `drain(_:)` collects the finite marker
  timestamps in `drainedTouchBatches` (`TouchBatchTimestamps`: 8 Doubles inline, `count`, `overflow`, `total`,
  NaN outside `0..<count`), in ring order. Past 8 markers in one drain the **oldest** 8 are kept (largest
  latencies: conservative) and the rest only counted. No allocation: real-time safe.

**Two numbers per drained marker** (`RenderState`, after the render, Diagnostics step 7; up to 8 per callback):

| Name | Value | Meaning |
|---|---|---|
| `drain` | `mach_absolute_time()` at callback start (s) - touch timestamp | main-thread delivery + wait for the next callback |
| `present` | `mHostTime` of the buffer (s) - touch timestamp | **the criterion value** (<= 15 ms): when the first influenced frame is due at the output |

Total (SPEC 19 #1, <= 30 ms on speaker / wired) = `present` + `AVAudioSession.outputLatency` (`routeInfo`).
`UITouch.timestamp` is seconds of system uptime; `mach_absolute_time` x timebase is the same clock (uptime that
stops in sleep, like `CACurrentMediaTime`). Apple's text does not say so explicitly (docs/API_NOTES.md): on
device, `negativeCount == 0` and a `drain` of a few ms confirm it.

**mHostTime caveat (to confirm on device).** The `AVAudioSourceNode` block receives the output unit's timestamp;
the working assumption (also behind the mailbox clock, section 12) is that `mHostTime` is when the buffer's
first frame reaches the output hardware, *before* `outputLatency`. If it is instead the time the render was
requested, `present - drain` is about 0 instead of about one IO buffer; then the honest criterion value is
`drain` + one IO buffer, and the report says so. `present` is not recorded when the timestamp has no valid host
time (`kAudioTimeStampHostTimeValid` clear or 0: offline manual rendering).

**Histograms** (`LatencyHistogram`, SonanceDSP, Linux-tested). 256 bins of 0.25 ms (0-64 ms) + an overflow bin,
`Atomic<UInt64>` each in memory allocated once, plus the maximum and a separate negative counter; NaN / Inf are
ignored. The render thread only increments (relaxed); the main thread copies, computes nearest-rank percentiles
resolved to the upper edge of their bin and capped by the maximum (never below the true value, at most 0.25 ms
above; a rank in the overflow bin reads the maximum), and resets. A reset racing a callback can keep that one
sample.

**`LatencyStatistics`.** `count` = markers drained (stored + overflowed, its own atomic); `drainCount` /
`presentCount` = samples in each histogram (negative values excluded); `negativeCount` = `present < 0`;
`overflowCount` = markers past the 8 of one callback (in `count`, in no histogram). **A verdict needs
`presentCount > 0`**: with no valid host time (offline) `present` is empty and its percentiles read 0, which
must never be shown as a pass.

**Scratch window.** A callback belongs to it if it drained a marker or the record was not coupled to the
motor (hand, release, flick) at its start or end. Its longest duration and the buffer it filled are kept apart
from the S0.2 maximum: this measures the 13-tap anti-alias path (up to 6x) on device.

**Live tuning.** `ScratchCommand.setHandTuning(lead:flickThreshold:flickDeceleration:)` (and
`ScratchController.setHandTuning`, `PlaybackEngine.setHandTuning`): the kernel copies the platter config, sets the
finite values and calls `configure` (sanitized: lead -0.5...1, threshold 0.5...100, deceleration 0.5...100 1/s).
Only those fields change, so the motion state is untouched; the lead acts from the next touch segment, the flick
settings from the next release. Switching the lead -0.5 -> 0 -> +0.25 -> -0.5 at peak hand velocity during a
baby scratch keeps the rate step below 0.02 per sample (Python port: 0.010; +1 would reach 0.021, so dials past
+0.25 can exceed the section 9 bound mid-gesture). `PlaybackEngine.setReleaseTime` forwards the existing command.
Settings travel with the platter config across a render-state rebuild (section 12).

**IO buffer and route.** `PlaybackEngine.setPreferredIOBufferDuration(_:)` (clamped 1-100 ms, `nil` = system)
asks the session at once and again in `play()` before activation (QA1631); failures go to `lastError`. `nil`
after a request restores the session's earlier preference, or 1024 frames at the hardware rate if it had none.
`routeInfo` reads `ioBufferDuration`, `outputLatency`, hardware rate and the first output port
(speaker / wired = headphones, line out, USB / bluetooth / AirPlay / other); `latencyGuaranteed` only for speaker
and wired. Manual rendering and macOS report the engine's rate and last buffer, no latency, route `.unknown`.

**Tests.** Linux `LatencyAndTuningTests`: marker storage (oldest kept, overflow counted, NaN out of range);
markers do nothing to the platter; one sample per drained marker, two batches in one drain give two, hand
commands alone give none, non-finite ignored, fresh per drain; 12 markers in one drain keep the oldest 8;
markers through the controller; markers never take the room of hand commands, a dropped marker is not a dropped
command and is not retried; `push(_:keepingFree:)` limits; tuning applied and sanitized with nothing else changed; flick threshold
changes the release classification; lead switches mid-gesture meet the section 9 bound and really move the
trajectory (hundreds of frames); bin index, nearest-rank percentiles (exact values and the one-bin property),
overflow, negative and non-finite values, reset, degenerate settings, reset race. macOS
`LatencyStatisticsTests`: offline, a grab without a marker counts 0 but opens the scratch window, two markers in
one callback count 2 (`drainCount` 2, `presentCount` 0: no host time offline), 10 markers in one callback give
`drainCount` +8 and `overflowCount` 2, callbacks without markers add nothing, the release is in the scratch
window, reset clears all; route defaults, buffer
request clamping and `nil`, tuning dials are not touches.

**Unverified (device):** the clock identity and the meaning of `mHostTime` (above); that offline manual
rendering really passes no valid host time (the macOS test asserts `presentCount == 0`); the real `present` on the
iPhone 15 with a 5 ms buffer; whether a buffer change while the session is active takes effect without a
route or configuration change; `UnsafeMutablePointer<Atomic<UInt64>>` codegen on arm64 (Linux CI compiles it).

## 14. Equalizer, limiter and crossfade (slice 5.3b, ADR 0040)

**Equalizer.** Ten peaking biquads (ISO octaves, 1 octave wide) and a preamp. `EqualizerTable` computes the
coefficients on the main thread; `EqualizerExchange` hands them over through one atomic (two slots, the last value
wins, nobody waits). A change fades between the two filters over 20 ms. Flat: the samples are not touched.

**Limiter.** Ceiling -1 dBFS, stereo-linked, instant attack, 150 ms release, no lookahead. It has two reasons to work,
the EQ and the crossfade, and comes in and out over 50 ms: the render loop announces a fade that much earlier.

**Crossfade.** `CrossfadeGeometry` is pure arithmetic: for a fade of F seconds at the end of A into B, the progress is
the platter's position in the zone, the gains are `sqrt(1 - s)` and `sqrt(s)` with `s` the smoothstep of the progress.
F is a whole number of frames of A, at most half of either track. The platter's timeline is A up to the middle and B
from there on (`rebase` with the start of the zone as origin). The kernel's second `render` reads both tracks, each
with its own availability gain, under the shared jump fade.

`CrossfadeDeck` is the memory: phase (idle, outgoing, incoming, releasing), the armed pair, how the current track was
entered (by hand, gapless, faded) and the same for the track before it. Rules that are easy to break:
- A fade arms only when a pass starts outside the zone and ends inside it, with one window of each track over the whole
  zone; otherwise the change is gapless (`fadesSkipped` if the platter was playing in).
- Landing from a jump or a load is always "by hand": one voice, and nothing behind frame 0 while the setting is on.
- While a jump fades out, the platter never crosses the middle: the target is written in the old timeline.
- The middle has 0.001 frames of slack seen from B, or a resting platter could change timeline for ever.

**A partner that leaves the queue.** The callback goes on with the table it acknowledged last, and acknowledges that one
again, until the partner's 3 ms release ends; then it takes the new table. The feeder writes nothing meanwhile, so no
slot is read that the table in use does not name.

**Decoder.** With a fade of F seconds it looks F further ahead, wants one window from before the zone to the end of A
and a head of B of F + 1 s, and never drops the two windows of `FeedExchange.neededFade` until the platter is 1 s past
the fade. After that A's tail is kept for 10 s + F at low priority. At most a third of a window lies behind the
playhead (it matters above 48 kHz).

**Setting 0 and no fade behind the track:** the single-voice loop of section 12 runs as before.

**Limits.** A scratch that comes back into the zone after A's tail was dropped plays B alone. With slip mode, a ghost
that returns past the middle of A stays in A and the change is gapless. A held jump during a fade can wait for a free
slot (3 in all) up to the 1 s limit.

**Tests.** Linux: `EqualizerTests`, `PeakLimiterTests`, `CrossfadeTests`. macOS: `PlaybackEngineCrossfadeTests`.
