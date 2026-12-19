# ADR 0041 — In-app self-test; measurements of SPEC 19 for Phase 5

Status: Accepted (2026-12-19: the plan of slice 5.4 approved by the user, `reports/slice-5.4-piano.md`; #5-#7 are
implementation choices). Implemented in 5.4; device run pending.

## Context
- SPEC 19 is measured on the user's iPhone only, through long manual checklists. No Mac, no Instruments.
- The 12-19 reports showed 1.78% dropped frames in the vinyl session with a 433 ms frame, and a total touch-to-sound
  latency of 32.1 ms. Reports and backlog compared the latency with the wrong limits (15 / 30 ms).

## Decision
1. **A self-test in the app** (Impostazioni → Avanzate → Autotest): an automatic part, then two steps with a real finger
   (60 s of scratching, 30 mini-vinyl drags), one shareable result: pass / fail / **not measured**. A step that did not
   run, or a small sample, is never a pass; if something else stops the music (a call, the headphones unplugged) the test
   ends there. In its windows every freeze counts, also over the 0.5 s that the normal counters take for a pause.
2. **The verdicts are pure** (`SelfTestRules`, tested on Linux). Import and recognition are left out; the library is only
   read.
3. **The user's data is put aside, not changed:** queue, position, sound settings, mini place and shell totals come back,
   and nothing is saved during the test, so an app killed midway starts again from the last state saved before it.
4. **A simulated finger proves drawing and audio, not latency:** touch-to-sound comes from the real finger only.
5. **The latency limits are those of ADR 0017 #4 for a 60 Hz device:** software p95 <= 17 ms, total <= 32 ms with the
   output latency, on a route with a guaranteed latency (not Bluetooth).
6. **A paused display link or an inactive app ends the frame sequence** of the vinyl session: the gap is no dropped frame.
   Whether this explains the 433 ms is NOT CONFIRMED until the device run. Frames with the hand on the disc are counted
   apart.
7. **Accessibility audit in CI** (XCTest) on the main screens in a dark and a light theme: a missing description fails,
   contrast and target size are reported and judged by eye.

## Open until the device run
- Mini drags: SPEC 19 #15 asks for 0 dropped frames, SPEC 12 for under 1%. The self-test uses 0; the user decides at the
  gate if the measured value sits between the two.
- If the total latency stays over 32 ms: try a smaller IO buffer.
