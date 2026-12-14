---
name: s50b-held-jumps
description: Slice 5.0b (2026-12-14) starved-frame fix: held jumps/starts until the window is published, short jump windows, onStarved attribution; unverified on CI when written
metadata:
  type: project
---

Device after 5.0 showed 11547 starved frames; cause: every app jump (skip, seek, load while running, load after
queue end) and play() after a load while stopped landed before the background decoder published PCM (the docs even
said "do not seek during the soak"). Fix (outside the render path): PlaybackEngine holds the jump/start
(`HeldTarget`, 4 ms poll, 1 s timeout, `releasedUnready`) until `PCMFeeder.isReady` (Mutex-shared target + copy of
the published table); feeder decodes a short window first (jumpBehind 1 s / jumpAhead 5 s) and re-reads the target
under the lock when publishing. setUpcoming keeps following tracks with the same URL. `onStarved(StarvedEvent)`.

**Why:** device rule is 0 starved frames (audio.md); render path unchanged on purpose.
**How to apply:** if CI fails, suspects: Mutex.withLock closure inference, timing of background tests
(PlaybackEngineStarvationTests), sync-mode jumps now delayed a block when not ready. Builds on [[s02-boundary-mechanism]].
