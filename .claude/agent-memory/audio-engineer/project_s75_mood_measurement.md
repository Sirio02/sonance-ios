---
name: s75-mood-measurement
description: Slice 7.5 (2026-12-24) mood trial (MoodAnalyzer, MoodProbe, MoodGrouping, App/Sources/Mood); why the constants are what they are
metadata:
  type: project
---

Written 2026-12-24, never compiled then; only a trial, the user decides from the page whether mood playlists get built.
- Tempo constants (log(1 + 10 x power), preference at 100 BPM, 0.7 octaves) were tuned on 33 synthetic rhythms: with a
  stronger compression or a centre at 120, slow songs with eighth notes read double. Drum and bass reads half on purpose.
- The onset floor (0.4) is there because held notes that beat against each other gave a very regular false tempo.
- The reference tracks in `MoodGrouping` are invented values, never checked on real music.
- numpy is not installed on this PC: prototypes in pure Python, with multiprocessing, about 1 s per signal at 11 kHz.

**Why:** SPEC 10 "Per mood"; the user asked for a measure first.
**How to apply:** change a constant or the excerpt only with `MoodProbe.version` raised. See [[s74-even-volume]].
