# ADR 0042 — The engine is ready before the first play

Status: Accepted (2026-12-20, slice 5.4b; implementation choice inside the plan of 5.4). Amends ADR 0036 #5 ("the engine
is created only at the first play"). Device run pending (IPA #52; #51 was cancelled).

## Context
- SPEC 12: play to sound within 100 ms. IPA #50 on the iPhone 15: first play after a launch 340 and 203 ms; a new track
  on a stopped engine 113-115 ms; play from pause 72-89 ms.
- From the log: engine creation 113 and 30 ms on the main actor, opening the window's three files 18 ms. The rest (first
  activation of the session, output unit, decoding, start) was not split. A spike probe also wrote to the keychain and
  reloaded the widget on the main actor at every play, before a start that was waiting for its data.

## Decision
1. **Warm-up** (`PlayerModel.warmUp`) once per launch, at the first activation of the app, never for a background launch:
   `PlaybackEngine.prepared()` sets the session category and builds `AVAudioEngine` and its output unit off the main
   actor; then the restored entry is loaded, paused. A play that comes first waits for that engine.
2. **The session is never activated before a play.** Activating it early would save time, but it stops another app's
   music or recording, and can call wireless headphones over from another device, just for opening Sonance. No property of
   the session tells all these cases apart (review 12-20). The activation time is in the log of every measured play.
3. **A load opens the current file only;** the next two follow through `setUpcoming` once the current one has its data.
   The window (ADR 0036 #3) is the same a moment later.
4. The keychain and widget probe runs off the main actor.
5. **"First play" in the measurements** = the first sound of the launch, no longer "the engine did not exist". Every
   measured play logs its steps: session, wait for the data, start.
6. In the Simulator the warm-up runs only with `-audio.warmUp YES` (the self-test UI test): its audio server sometimes
   aborts the app while an engine is created (CI run 50536093669).

7. **A move before the first render is a load, not a jump** (`PlaybackEngine.jump`): the de-clicked jump fades out of the
   old place for 3 ms, and the decoder no longer keeps that window (144 starved frames, found by CI 50636650329).

The render path does not change.

## Consequences
- The decoder's 20 ms timer runs from the launch on, not from the first play, while the app is not suspended.
- Memory before the first play grows by the decoded window of the restored track (up to about 23 MB).
- If the first play is still over 100 ms, the log says which step to work on.
