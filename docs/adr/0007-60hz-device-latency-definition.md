# 0007 — 60 Hz test device and definition of scratch latency

Status: Accepted (Gate 0a, 2026-11-30). Recalibrates SPEC 12 and SPEC 19 #1, #2. The latency figures for 60 Hz
devices are superseded by ADR 0017 (measured in S0.3a: software p95 <= 17 ms, total <= 32 ms on the speaker).

## Context
The test device (iPhone 15) has a 60 Hz display, so the 120 fps criteria cannot be measured. At 60 Hz touches
are delivered in batches roughly every 16.7 ms. "Software latency <= 15 ms from `UITouch.timestamp`" is
unreachable by construction if measured from the oldest touch of a batch, and an audio follower that chases
position targets arriving every 16.7 ms produces audible steps.

## Decision
- Fluidity is verified at 60 fps with < 1% dropped frames. ProMotion code paths are written but reported as
  "not verified" until someone tests on a 120 Hz iPhone.
- Software latency is measured from the timestamp of the most recent touch in the delivered batch (coalesced
  touches included) to the first rendered sample it influences. Budget: <= 15 ms, plus hardware latency read
  from `AVAudioSession`, total <= 30 ms on the built-in speaker or wired output.
- The audio side follows velocity, not position: the hand is coupled to the platter model (ADR 0008).
  Coalesced touches are always consumed; predicted touches are evaluated in S0.3a.

## Consequences
- The Diagnostics module records batch size and touch age so the definition can be audited.
- Whether touch sampling is faster than the display refresh on this device is measured in S0.3a, not assumed.
- Bluetooth latency is not guaranteed and is stated in the UI.
