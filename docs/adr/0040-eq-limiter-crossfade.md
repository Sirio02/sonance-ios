# ADR 0040 — EQ and limiter in our render path; crossfade tied to the platter

Status: Accepted (2026-12-19, plan of slice 5.3b approved by the user; #7-#10 approved with the execution plan the
same day). Implemented in slice 5.3b (details in `docs/design/platter-dsp.md`, section 14). Amends ADR 0016 (graph) and
0036 (track change).

## Context
- SPEC 8 asks for a 10-band EQ with preamp and presets, an anti-clipping limiter, an equal-power crossfade 0-12 s,
  and a real bypass when none is used. SPEC 19 #4: no peak above -1 dBFS during a crossfade.
- Until 5.3a the EQ was `AVAudioUnitEQ` after the source node, there was no limiter, and the kernel read one track.
- There is no Mac: what is pure Swift is tested on Linux and covered by the Release codegen check; a node is not.

## Decision
1. **EQ and limiter are pure Swift in `SonanceDSP`**, run by `RenderState.render` in the order kernel -> EQ ->
   limiter -> gate. The Apple EQ node goes away. Coefficients are computed off the audio thread and published
   lock-free; each change fades over 20 ms. EQ off or flat and no fade running: both stages are skipped, output
   bit-identical.
2. **Limiter:** ceiling -1 dBFS, stereo-linked, instant attack, gradual release, no lookahead (no delay added to a
   scratch). Active while the EQ is on or around a fade (ceiling ramp 50 ms). The preamp is automatic by default, so
   the limiter rarely works.
3. **Crossfade is a function of the platter position:** the second track is read at a position tied to the same
   platter. A scratch moves both tracks, going back rewinds the fade. (The 5.3a outline stopped the fade under a
   hand: dropped.)
4. **The track changes in the middle of the fade** (equal gains): timeline, title, disc and queue together. Length
   0-12 s, at most half of the shorter track, so three tracks never sound together. The render state remembers how the
   track was entered (by hand, gapless, through a fade).
5. **Every automatic track change fades, inside an album too** (user, 12-19); off by default. No fade: manual skip,
   repeat one, sleep timer «Fine del brano», end of the queue, or the next track's head not decoded when the fade
   starts (that change stays gapless, never a hole).
6. With the crossfade on, scratching back past the start of a track that was started by hand gives silence, not the
   previous track.
7. **A fade is armed only by playing (or scratching) into its start.** A seek that lands inside the fade zone leaves
   that change gapless: the real end of the track is heard, and a seek never throws the user into the next track.
   Once armed, the length and the pair of tracks are fixed until the platter leaves the zone.
8. **A seek or skip forgets how the track was entered:** «back to the start» after a fade stays in the track (its
   position 0 lies before the middle of the fade, which would otherwise cross back).
9. **The queue changes during a fade** (next track removed, repeat one, «Fine del brano»): the outgoing partner is
   faded out in a few milliseconds and the current track returns to full gain, without a click.
10. **⏮ counts its 3 s rule (SPEC 7.3) from the track change**, not from position 0: after a 12 s fade the new track
    appears at 6 s, and «previous» would otherwise never go back an entry. With repeat one it counts from 0.
11. **The disc's angle goes on over a track change** (`DiscRotation`). SPEC 7.2 derives it from the playhead, but each
    track has its own: alone, that would turn the record by an unrelated angle in the middle of the fade, under the
    finger too. Each stretch of a timeline carries an offset; inside a track the law is unchanged.

## Consequences
- The render path grows: codegen check, Linux tests and device Diagnostics are all mandatory for it.
- During a fade the next track's head must be decoded earlier (feeder refill), and the previous track's tail must stay
  for the whole fade: both windows are protected while the fade is armed.
- Loudness normalization (SPEC 8) is not part of this: BACKLOG, Phase 5 gate.
