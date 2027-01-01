# 0008 — One physical platter model and a pure-Swift DSP kernel

Status: Accepted as design direction (Gate 0a, 2026-11-30). Validated in S0.2 / S0.3a; realized by ADR 0016, 0017.

## Context
The user wants a DJ feel with motor brake/start, backspin and slip mode all in the core. Modelling each as a
separate case of a position/velocity contract multiplies states. The riskiest code (the scratch sampler) would
otherwise be testable only through CI.

## Decision
- `PlatterModel` (pure, in `SonanceCore`): state = angle and angular velocity; inputs = motor torque, hand
  coupling, friction. Scratch, release, flick, backspin, brake/start, pitch and 33/45/78 rpm are parameters of
  this one model. Slip mode adds a second "ghost" playhead that keeps running while the hand is on the disc.
- `ScratchController.begin/move/end` (SPEC 8) remains the input interface from the UI.
- `SonanceDSP` (pure Swift, no Foundation, no AVFoundation): bidirectional variable-rate reader, Hermite
  interpolation, anti-alias at high speed, de-click ramps, gains. `AVAudioSourceNode` only calls it.
- Kernel rules: no allocation, no locks, no classes, no existentials, no Swift runtime calls on the render path;
  state shared with the main thread through `Synchronization` atomics.
- Tests run locally in seconds: rotation-to-audio mapping (1 turn = 60/rpm s), bounded sample-to-sample delta
  on direction change and release ("no click" as a mathematical property), bit-exact bypass.

## Consequences
- The model and the kernel are designed in one pass, on paper first (`docs/design/platter-dsp.md`); the integration with `AVAudioEngine` follows.
- If the Swift kernel shows underruns on device (Diagnostics counter), fall back to a C target with the same API.
- The Era's wow/flutter and dust derive from the platter angle, so they stay coherent with scratch (ADR 0012).
