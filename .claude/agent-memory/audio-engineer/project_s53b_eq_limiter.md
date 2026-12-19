---
name: s53b-eq-limiter
description: Slice 5.3b step 2 (2026-12-19) EQ + limiter in SonanceDSP (OutputStage); why one atomic box and a weighted limiter; unverified on CI when written; what the crossfade step must handle
metadata:
  type: project
---

Written 2026-12-19, never compiled then. Choices that are easy to undo by mistake:
- `EqualizerExchange` fuses published/acknowledged into one atomic `box` with two slots. A literal FeedExchange
  protocol cannot give "last value wins" without the main thread polling for the acknowledgement.
- The limiter ramps a weight on its gain reduction, not a ceiling number: no step for input above 0 dBFS.
- The biquad state flush clears s0 and s1 together; clearing them one by one left a limit cycle (simulated).
- Bands at >= 0.9 Nyquist are neutral: RBJ octave bandwidth turns into broadband gain next to Nyquist.

**Why:** ADR 0040; sliders send bursts, also on a stopped engine.
**How to apply:** if CI fails, suspects: offline manual rendering with the source node rebuilt at 44.1 kHz into a
48 kHz mixer (`testEQSurvivesARateRebuild`), closures over `UnsafeMutableBufferPointer` in the tests. For the
crossfade: a jump straight into a fade leaves the limiter only partly active for up to 50 ms. See [[s02-boundary-mechanism]].
