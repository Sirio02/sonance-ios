---
name: s03a-latency-tuning
description: S0.3a audio side: latency samples only from touchBatch markers (review fix 2026-12-04), drain/present histograms, setHandTuning, IO buffer/route API; what is unverified
metadata:
  type: project
---

S0.3a audio side on `wip/s0.3a`. After the independent review (2026-12-04) latency samples come ONLY from
`ScratchCommand.touchBatch(timestamp:)` markers (`ScratchController.markTouchBatch`, UI calls it once per touch
handler with the newest real touch), never from hand commands (they carry synthetic times; one sample per callback
was biased low). Kernel keeps up to 8 per drain in `TouchBatchTimestamps` (oldest kept, overflow counted);
markers are low priority in the ring (`push(_:keepingFree:)`, reserve max(4, capacity/8)), dropped silently.
`LatencyStatistics`: `count` = markers, `drainCount`/`presentCount` = histogram samples, `overflowCount`.

**Why:** S0.3a criterion software latency <= 15 ms; a verdict needs `presentCount > 0` (offline present is empty).
**How to apply:** if CI fails, suspects: Atomic-in-pointer subscripts, `AudioTimeStampFlags.hostTimeValid`, and
whether offline manual rendering really has no valid host time (macOS test asserts presentCount == 0).
Lead switches mid-gesture are within the 0.02/sample rate bound only up to +0.25 — keep spike dials in
[-0.5, +0.25]. On device, `present - drain` ~ one IO buffer tells whether mHostTime is output time
(platter-dsp.md section 13). Builds on [[s02-boundary-mechanism]].
