---
name: s03a-latency-tuning
description: S0.3a audio side (2026-12-04, uncompiled at write time): drain/present latency histograms, setHandTuning, IO buffer/route API; what is unverified
metadata:
  type: project
---

S0.3a audio side written 2026-12-04 on `wip/s0.3a` without a compiler (first CI run pending at write time):
kernel records `drainedTouchTimestamp`; RenderState records `drain` (callback start - touch) and `present`
(mHostTime - touch, the ADR 0007 criterion) into `LatencyHistogram` (SonanceDSP, 0.25 ms x 256 bins,
`UnsafeMutablePointer<Atomic<UInt64>>`); scratch-window callback maximum; `setHandTuning`; IO buffer + route API.

**Why:** S0.3a criterion software latency <= 15 ms; the user picks `handLead` / flick dials by ear.
**How to apply:** if CI fails, first suspects are Atomic-in-pointer subscripts and `AudioTimeStampFlags.hostTimeValid`.
Lead switches mid-gesture are within the 0.02/sample rate bound only up to +0.25 (Python port: +1 reaches
0.021) — keep spike dials in [-0.5, +0.25] or latch the lead at `handBegin`. On device, `present - drain`
~ one IO buffer tells whether mHostTime is output time (platter-dsp.md section 13). Builds on [[s02-boundary-mechanism]].
