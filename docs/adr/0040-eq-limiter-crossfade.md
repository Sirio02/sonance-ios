# ADR 0040 — EQ and limiter in our render path; crossfade tied to the platter

Status: Accepted (2026-12-19, plan of slice 5.3b approved by the user; #7-#10 with the execution plan, #11 from the code
review). Implemented in 5.3b, device test passed; details in `docs/design/platter-dsp.md` 14. Amends ADR 0016, 0036.

## Context
- SPEC 8: 10-band EQ with preamp and presets, anti-clipping limiter, equal-power crossfade 0-12 s, real bypass. SPEC 19
  #4: no peak above -1 dBFS in a crossfade. Until 5.3a: `AVAudioUnitEQ`, no limiter, a kernel that read one track.
- No Mac: pure Swift is tested on Linux and covered by the Release codegen check; an Apple node is not.

## Decision
1. **EQ and limiter are pure Swift in `SonanceDSP`**, run by `RenderState.render`: kernel -> EQ -> limiter -> gate. No
   Apple EQ node. Coefficients are computed off the audio thread, published lock-free, faded over 20 ms. EQ flat and no
   fade running: output bit-identical.
2. **Limiter:** ceiling -1 dBFS, stereo-linked, instant attack, gradual release, no lookahead. Active with the EQ on or
   around a fade (50 ms ramp). The preamp is automatic by default, so it rarely works.
3. **Crossfade is a function of the platter position:** both tracks are read from the same platter. A scratch moves both,
   going back rewinds the fade.
4. **The track changes in the middle of the fade**: timeline, title, disc, queue. Length 0-12 s, at most half of the
   shorter track. The render state remembers how the track was entered (by hand, gapless, through a fade).
5. **Every automatic change fades, inside an album too** (user, 12-19); off by default. No fade: manual skip, repeat one,
   «Fine del brano», end of the queue, or the next head not decoded in time (gapless then, never a hole).
6. Crossfade on: scratching back past the start of a track started by hand gives silence, not the previous track.
7. **A fade is armed only by playing (or scratching) into its start.** A seek inside the zone leaves that change gapless.
   Once armed, length and pair are fixed until the platter leaves the zone.
8. **A seek or skip forgets how the track was entered:** «back to the start» after a fade stays in the track.
9. **The queue changes during a fade:** the lost partner fades out in a few milliseconds, the current track returns to
   full gain, no click.
10. **⏮ counts its 3 s rule (SPEC 7.3) from the track change**, not from position 0; with repeat one from 0.
11. **The disc's angle goes on over a track change** (`DiscRotation`): each track has its own playhead, so SPEC 7.2 alone
    would turn the record in the middle of a fade. Inside a track the law is unchanged.

## Consequences
- The render path grows: codegen check, Linux tests and device Diagnostics are all mandatory for it.
- The next head is decoded earlier; both windows of a fade are protected while it is armed.
- Loudness normalization (SPEC 8) is not part of this: BACKLOG, Phase 5 gate.
