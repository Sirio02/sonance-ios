# ADR 0069 — Closing of the definitive edition (1.0.0): a new track's play, the memory peak, what stays as it is

Status: Accepted (2027-01-01, slice 10.7; plan approved by the user the same day). Recalibrates SPEC 12 (play to sound) for one more case after
ADR 0043; explains the number of SPEC 12 "memory"; follows ADR 0055 and ADR 0059.

## Context
- The closing slice began with a review of the whole code, area by area, and of documents and CI, and with the device log of IPA #76.
- **Play of a new track on a stopped engine:** 109, 115.7 and 109.8 ms (#72, #75, #76; one sample each) against 100. The log splits it: about
  45 ms to start the audio hardware, 13-24 ms to decode the head of the track, 15.6 ms of output latency, 3-5 ms for the session. A play from a
  pause is 36 ms, because the hardware is still warm.
- **Peak memory 178 MB** against 200 (#76; 151 in #75, 173 in #72). The log of three self-tests: at the end of every step the app holds 96-138 MB,
  20 of them decoded audio (40 during a crossfade). The maximum is reached inside the step that jumps and changes track ten times in 8 s, and in
  one run it was already 172 MB before the test, after the user had skipped ten tracks in 12 s.

## Decision
1. **A play of a new track on a stopped engine has its own limit: 120 ms** (user, 01-01). The engine is not changed: starting the hardware while
   the track is decoded would save about 15 ms and touch the start sequence in the last slice. The play from a pause stays at 100 ms, the first
   play after a launch at 150 ms (ADR 0043). `SelfTestRules.newTrackPlayLimit`. If the device measures more, the check fails: the limit does not
   move again without the user.
2. **The memory peak is a transient, not a growth, and one of its two parts is removed.**
   - Kept, by design (ADR 0055): during quick jumps the three decoded windows can be alive together, 60 MB instead of 20.
   - Removed: every quick change of track started one more 1024 px render of the disc, also when it was already out of date. Now one render at a
     time, the latest request wins; cached textures that are not on screen are dropped on a memory warning.
   - The limit stays 200 MB. The 10,000 tracks of SPEC 12 are covered by synthetic tests only: the library on the phone has 38 tracks.
3. **Known limits accepted for 1.0.0** (user, 01-01; each one is in `docs/BACKLOG.md` with the fix that was studied):
   - with the app in front and the music paused, the mini-vinyl's display link keeps its rate and the decoder's timer wakes every 20 ms; not with
     the screen off or the app in the background. The cost was not measured; both fixes touch the flight to the player or the timing of track events;
   - a restart of the engine that fails after a change of output leaves the player "playing" in silence until pause and play;
   - a restart of the system's audio services is not handled: the app must be opened again;
   - a file that exists and no longer opens stops the queue instead of being skipped;
   - touch prediction, the "immediate" tap mode, slip, pitch and `setRPM` stay in the code unused: they sit inside the scratch and the render path.
4. **SPEC 12 and 19 as they stand at 1.0.0:** one language (ADR 0060), no draggable mini-vinyl, no "Nero classico" choice, no themes (ADR 0060,
   0061), splash at most 2.4 s (ADR 0061 #12), text sizes up to XL checked (ADR 0059), no YouTube player (ADR 0051, 0065). The table with the
   measured values is `reports/phase-10.md`.

## Consequences
- The self-test has the same 19 checks; "Play di un brano nuovo" reads "<= 120 ms".
- The interruption rules of the engine changed in the same slice (a call with the headphones taken off, a pause during an interruption): they are
  corrections of defects, not decisions; see `docs/ARCHITECTURE.md`, "Audio path".
- Not measured: the memory peak after the change, until the self-test of the first 1.0.0 IPA. Found while writing the change: the log counted
  textures applied, not renders, and most of that burst came from the cache; the renders that overlapped were two or three, at about 4 MB a
  texture. The peak may therefore move little: the three decoded windows are its larger part. The report line of the disc now counts the renders.
- The 2 s in which the output is looked at again after an interruption are held by a UIKit background task (`BackgroundGrace`): a few
  seconds asked of the system and given back, not the scheduled background work that ADR 0054 excludes. Nothing is declared in the Info.plist.
- A 403 of a provider still means a failed query, as before: turned into "busy" it would have cost a track its candidates when the witness
  (iTunes) refuses for long. Only the host's rest is new. 500, 502 and 504 are busy answers.

## After the device trial of IPA #77 (2027-01-01)
Three self-tests on the phone: 16 of 19, then 18 of 19 twice. Nothing of the decision changes; the numbers it was waiting for:
- **Play of a new track on a stopped engine:** 118.0 and 108.4 ms against 120; the first play after a launch 117.1 ms against 150.
- **Memory peak:** 177, 157 and 184 MB against 200. 184 MB was reached by a self-test started in a launch that had already run one
  (130 MB held, peak 176 before its first step): the same transient of point 2, on an app already warm. The removal of the overlapping
  renders did not move the peak, as foreseen.
- **Touch to audio, total:** 32.1, 31.9 and 31.9 ms against 32 (software 16.2-16.5 ms of 17, output 15.6 ms). **Accepted as a known
  limit** (user, 01-01): the limit of ADR 0043 stays, the code is not touched, and the self-test may fail this check by 0.1 ms.
- **One close of the player at 529 ms** in the first self-test (no frame lost, the animation's completion late): it did not come back
  in 25 more closes. Kept in `docs/BACKLOG.md` as seen once, cause not found.
- The checklist of the closing (`docs/archive/checklist-10.7.md`) passed by hand. **IPA #77 is version 1.0.0.**
