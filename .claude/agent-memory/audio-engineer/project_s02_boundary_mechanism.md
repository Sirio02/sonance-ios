---
name: s02-boundary-mechanism
description: How Sonance crosses track boundaries gaplessly (timeline tag, rebase, guard frames) (S0.2, merged and verified 2026-12-03)
metadata:
  type: project
---

S0.2 CI half (merged to main 2026-12-03, CI 73/73, device soak 0 starved frames) chose per-track coordinates: the
platter carries a `timeline` (queue entry id); the kernel renders up to a boundary and stops; RenderState rebases
x -> (x - origin) * newRate/oldRate into the neighbour; 16 guard frames resampled into each window hide the
interpolation edge. Engine rate follows the first track while stopped.

**Why:** keeps the kernel bit-exact at rate 1 across 44.1/48 kHz changes with no shared timeline.
**How to apply:** build on this mechanism for S0.3a (touch → controller) and crossfade (second deck); details in
platter-dsp.md §11-12. Review fixes already applied: gate snap modes, playing-window protection, unplug path,
hand back after any completed jump, settings kept across rebuild, hostTime at quantum end, seek via jump.
