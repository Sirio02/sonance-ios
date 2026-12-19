---
name: s53b-crossfade
description: Slice 5.3b step 4 (2026-12-19) crossfade tied to the platter; non-obvious choices (held table, eager entrance check, middle never crossed during a jump), CI suspects
metadata:
  type: project
---

Written 2026-12-19, never compiled then; the logic (deck, render loop, feeder planning) was ported to Python and
simulated over about 25 scenarios. Choices that are easy to undo by mistake:
- A partner missing from the new table: the render thread goes on with the table it acknowledged last and acknowledges
  that one again until the 3 ms release ends. The feeder cannot write meanwhile, so it needs no "legacy partner".
- A fade arms only when a pass starts below the zone start and ends at or above it. The check runs right after the
  pass, also at the end of the buffer; deferring it to the next callback would look like "landed inside".
- While a jump fades out nothing crosses the middle: its target is written in the old timeline. Landing below frame 0
  means a carried target or a slip ghost: `CrossfadeDeck.landed` sends it back.
- `lastLanding`, not the playhead, decides that: the playhead has already moved one step (backwards under a hand).
- The middle seen from the incoming track has 0.001 frame of slack, or a resting platter could flip for ever.
- Feeder near the zone wants ONE window from before the zone to the end of the track, and a head of F + 1 s.

**Why:** ADR 0040 #3-#9; rule is 0 starved frames and no click.
**How to apply:** if the codegen check fails, suspect `squareRoot()` (must be `fsqrt`, not a call to `sqrt`) and the
tuple returned by the closure in `renderCrossfading`. See [[s53b-eq-limiter]], [[s02-boundary-mechanism]].
