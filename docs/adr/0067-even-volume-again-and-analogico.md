# ADR 0067 — Even volume again, "Analogico", Acoustic and Unplugged

Status: Accepted (2027-01-01, slice 10.6e). Asked by the user after IPA #74. Changes ADR 0060 #5; takes ADR 0050 #1-#4 back; adds to ADR 0040.

## Context
- ADR 0060 removed the even volume. The user wants it back, as a choice, independent of the equalizer.
- The user wants the sound of a record player as an effect, not together with the equalizer. Name and strength chosen by the user: "Analogico",
  the strong one of three samples ("marcato"), the noise the same on every track.

## Decision
1. **Versions:** the form offers Live, Remix, Cover, Acoustic, Unplugged, Demo. Tracks already marked "Acustica" stay as they are.
2. **Even volume is back as in ADR 0050 #1-#4** (gain per track in the decoder, −14 LUFS, never a peak above −1 dBFS). Off at first, under a new key
   (`sound.alignedVolume`): a value left by an old release must not switch it on. No migration: the table of migration 15 was still there.
3. **The track on the disc and the next ones are measured first.** When the measure of the track on the disc arrives it is loaded again at its place, so the
   switch is heard at once. A cut track is measured whole. Tracks of Scopri are left out: they are not in the library.
4. **"Analogico" is a stage of ours in the render block** (`AnalogStage`), between equalizer and limiter: so it also covers crossfades and scratching.
   Bass in mono below 150 Hz and a narrower side, +3 dB at 170 Hz, −6 dB above 5.5 kHz, low pass at 10.5 kHz, high pass at 28 Hz, a light saturation,
   hiss −54 dBFS, rumble −50 dBFS, about 12 ticks and 0.8 pops a second. Fixed values, no settings.
   - Off: bit-identical. 50 ms ramp both ways. No delay (biquads only). The limiter works while it is on.
   - **The noise belongs to the groove:** loudness and ticks follow the platter's speed, so a held or paused record is silent. It is not tied to wear.
   - Checked against the sample the user chose: same level and same seven bands within 0.1 dB.
5. **Never on together with the equalizer:** turning one on turns the other off; the curve stays stored. Not a disabled switch: that would send the user to
   another page first. Both on in a backup: the equalizer stays.
6. **The self-test measures with "Analogico" off** and puts it back. Both switches are in the backup.
7. **The player wears a light veil while it is on:** still grain, warm edges (DESIGN). Not on the whole app and nothing that moves: flicker disturbs reading
   and covers, and keeps the screen working.

## Consequences
- The render path costs more while "Analogico" is on (14 to 23 biquads a frame): starved frames and temperature to be looked at on the device.
- Not done: wow and flutter (not heard, or a risk for the scratch), noise by wear, strength to choose.
