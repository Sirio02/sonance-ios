# ADR 0044 — A hand on a paused record wakes the engine

Status: Accepted (2026-12-20, slice 5.6 approved by the user). Builds ADR 0026 #4, found missing at the Phase 5 report.

## Context
- ADR 0026 #4: a hand on a paused disc sounds under the hand, the release coasts to a stop, nothing plays by itself.
- The player stops `AVAudioEngine` after the brake (battery), so the hand had nothing to drive. Keeping it running with the
  motor off would cost battery for the whole pause and keep the audio session for nothing.
- `PlatterModel` already does the rest: hand, release toward a motor at 0, coasting of a flick.

## Decision
1. **The engine starts at the touch** (`PlaybackEngine.handDown`), motor off, gate closed; the gate opens when the hand
   takes hold (`handEngaged`). The start (about 10-60 ms, main actor) falls in the time that tells a tap from a scratch. A
   tap then plays on a running engine. `isPlaying` never changes. The render path does not change.
2. **After the finger leaves** (`handUp`) the record comes to rest, the gate closes, and after 5 s without another hand the
   engine stops.
3. **Refused, and the disc does not answer:** while another app plays (only a play takes its sound away, ADR 0042 #2), with
   nothing loaded, or while the record's PCM is not decoded yet (a moment after a load).
4. **Stopped at once** by the app leaving the screen and by unplugged headphones; also by a pause, a call, a route change
   that stops the engine.
5. The gesture that woke the engine leaves no latency sample: it waited for the hardware, not for the scratch path.
6. Diagnostics: wake time and refusals in the log and in the vinyl report; the self-test turns a paused record by a known
   angle and checks that the audio followed and the player stayed paused.

## Consequences
- A touch on a paused record activates the audio session: on Bluetooth it can wake the speaker.
- A play within 5 s of a hand finds the engine running: it is not timed by "play -> suono".
- Not measured yet: the wake time on the iPhone, and whether the start can be heard.
