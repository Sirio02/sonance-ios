---
name: s90-memory-and-takeover
description: Slice 9.0 (2026-12-26) PCM slots given back to iOS (MADV_FREE_REUSABLE) and session activation off the main actor over another app; choices easy to undo, CI and device suspects
metadata:
  type: project
---

Written 2026-12-26, never compiled then. Easy to undo by mistake:
- Giving a slot back destroys it, so it follows the rule for writing it (acknowledged == published, not named). Only the
  feeder does it, in a round that publishes nothing.
- `MADV_FREE_REUSABLE`/`REUSE` read in Apple's xnu source: the only pair that moves `phys_footprint` at once. `MADV_FREE` does not.
- The next track's head waits one round after the last window of its track, and a new window prefers a slot that still
  has memory: otherwise three whole windows (63 MB) exist at every track end and iOS keeps that peak.
- `play()` stays synchronous; only a stopped engine with `isOtherAudioPlaying` goes through `takeSession`. `isPlaying` is
  the wish, read after every await; a withdrawn play gives the session back.
- `resumeAfterInterruption` is cleared by a pause in flight, not by `play()`: a play refused during a call must still resume.

**Why:** SPEC 12 memory 200 MB (read 191), main actor blocked 776 ms.
**How to apply:** CI suspects: `MADV_*` import, `mmap` result, footprint test margins, `Mutex` in the fake session. Device:
`audio=` in `selftest: memory`; whether other `AVAudioSession` reads block the main actor during the activation. See
[[s50b-held-jumps]], [[s53b-crossfade]].
