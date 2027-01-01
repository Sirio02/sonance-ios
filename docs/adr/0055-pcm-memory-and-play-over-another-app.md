# ADR 0055 — Memory of the decoded windows; a play over another app

Status: Accepted (2026-12-26, plan of Phase 9 approved by the user). Amends ADR 0042 (#2 stays: only a play activates the session). Device
numbers to come with IPA #64.

## Context
- **Memory.** 191 MB at the end of the report of IPA #63, limit 200. The self-test log goes up by 20-25 MB a step (114 at the first play, 139 after
  the fades, 159 after the jumps): the size of one 60 s window (about 21 MB). The code says why: the three slots of `PCMSlotPool` were one
  allocation, freed only with the engine, so a slot written once stayed in memory for good.
- **Play over another app.** `AVAudioSession.setActive(true)` takes 776 ms when it stops another app, on the main actor: the screen froze for
  784-820 ms (5.6 device).

## Decision
1. **A slot nobody uses gives its memory back.** Slots are page-aligned `mmap` memory; `madvise(MADV_FREE_REUSABLE)` returns the pages,
   `MADV_FREE_REUSE` comes before the next write. Only the feeder does it, in a round that publishes nothing, when the render thread has
   acknowledged the latest table and that table does not name the slot: the rule that already allowed writing it. The render thread does nothing
   new, and the page faults of the re-use fall on the decoder.
2. **The head of the next track is decoded one round later**, into the slot just freed, unless the change is less than half of
   `refillAheadSeconds` away: every end of a track used to hold three whole windows.
3. Window lengths and the reach of a scratch do not change. Rejected: shorter windows (more decoding, more risk of starving).
4. **A play that finds another app playing activates the session off the main actor** (`PlaybackSession`, `takeSession`). `play()` stays
   synchronous and `isPlaying` is true at once. The ordinary play has no hop. A pause, stop, interruption or load meanwhile wins: the session is
   given back and the other app is told. A late failure comes by `onPlayFailed`. Rejected: `async play()`, a hop for every play.

## Consequences
- Expected, not measured: about 149 MB steady and 170 at the changes of track, from 191. `selftest: memory` now logs `audio=` (decoded audio in
  memory): if `audio=` falls and `now=` does not, the advice does not work on iOS and the choice is wrong.
- `MADV_FREE_REUSABLE` is in the public headers, but its man page does not describe it: the effect on `phys_footprint` comes from Apple's published
  kernel source. If the system refuses it once, the pool goes on as before.
- Over another app the sound still comes after about 0.9 s: only the freeze goes. That play is outside the 100 ms of SPEC 12.
- Not covered: a slow activation while `isOtherAudioPlaying` is false still blocks, as before.
