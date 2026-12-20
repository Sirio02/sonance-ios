# ADR 0043 — Short IO buffer only in the foreground; the first play has its own limit

Status: Accepted (2026-12-20, plan of slice 5.5 approved by the user). Closes ADR 0017 #6; recalibrates SPEC 12 (play to
sound) for one case. Device run 2026-12-20, below.

## Context
- IPA #52, iPhone 15: first play after a launch 121-166 ms (5 launches), play from pause at most 93 ms; target 100.
  Session 2-10 ms, wait for the data 0-23, engine start 46-66, output about 16; about 35-70 ms are not in those steps. The
  IO buffer is the system's (21 ms) until the player opens: that it explains part of the rest is a **hypothesis**.
- The 2.5 ms buffer, asked for when the player opens, stayed for the whole hour with the screen locked: 1,797,587
  callbacks in 74 minutes, about 400 a second. ADR 0017 #6 had left the buffer outside the player open.

## Decision
1. **App in front: 2.5 ms, asked for as soon as the engine exists,** so also before the first start. **In the background
   or with the screen locked: the system's.** `PlayerModel` owns the choice (`IOBufferPolicy`, pure); "Taratura" still
   changes the foreground value. The render path does not change.
2. **First play after a launch: at most 150 ms** (user, 12-20). Starting the audio hardware takes about 60 ms, and doing it
   earlier would take the sound away from other apps (ADR 0042 #2). Every other play stays at 100 ms.
3. If the device still measures more than 150 ms, the criterion is reported as not passed: the limit does not move again
   without the user.

## Consequences
- The buffer changes while music plays, at every lock and unlock. Small to large was never tried on the device: the
  checklist asks to listen for clicks, and starved frames are counted.
- Bluetooth and AirPlay choose their own buffer: the request is a hint.

## Device (IPA #53, 2026-12-20)
- First play after a launch 73, 104, 104 ms (3 launches; 121-166 before): within the limit, so the hypothesis holds.
- A new track on an engine stopped for 13 s: 104.9 ms against 100. Same work as a first play; the limit does not move.
- Lock and unlock, 12 minutes in the background: nothing heard by the user. Starved frames and callbacks per second in the
  background were NOT measured: the self-test resets those counters.
