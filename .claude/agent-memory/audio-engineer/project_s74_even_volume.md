---
name: s74-even-volume
description: Slice 7.4 (2026-12-23) gain per entry in PCMFeeder.read, LoudnessMeter/LoudnessProbe; choices easy to undo, app-side caveats, CI suspects
metadata:
  type: project
---

Written 2026-12-23, never compiled then; the meter's numbers were checked with a Python prototype. Easy to undo by mistake:
- The guard keys (`PreviousKey`, `NextKey`) hold the gain too: same file with another gain = stale guard.
- The high pass numerator is 1,-2,1 times a0(48 kHz)/a0(rate). libebur128 leaves 1,-2,1 at every rate (0.2 dB off at 8 kHz).
- A read error half way in `LoudnessProbe` throws: a partial peak could allow too much boost.
- Helper in the meter tests is `metered`, not `measure`: XCTestCase has its own `measure`.

**Why:** ADR 0050 #1-#5; the render path must not change.
**How to apply:** a gain that changes for the next track during a crossfade gives the fade up (ADR 0040 #9), so the app must
not refresh the window only because a value was just measured. See [[s53b-crossfade]], [[s02-boundary-mechanism]].
