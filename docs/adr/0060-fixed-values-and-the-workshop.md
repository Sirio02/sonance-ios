# ADR 0060 — Fixed values, the hidden workshop, no even volume

Status: Accepted (2026-12-30, slice 10.1; the user's answers of the same day). Follows ADR 0059. Supersedes the settings of ADR 0026 (themes), 0028
(English), 0038 (mini-vinyl place, size, classic bar), 0039 (lock-screen buttons), 0031 #7 (source switches), 0050 (even volume, motor times, slip
switch), 0057 (import trial), 0058 #7 (groove switch), and the Labs of Phase 1. The features themselves stay unless said otherwise.

## Decision
1. **Fixed values.** No stored key is read for these any more, so a value switched in the past cannot apply.

| Was a setting | Now |
|---|---|
| Theme | Notte. Crema and Carbone are deleted; the Aura computation stays compiled until gate A decides on the accent |
| Language | Italian; the English catalog is deleted; the motto stays English |
| Pressing | from the cover; classic black only as the fallback of a cover without a usable colour |
| Motor | start 0.6 s, brake 0.8 s, slip off (the DSP kernel keeps its slip path, nothing sends the command) |
| Locked groove, groove of the track, patina, tilt sheen | on (Reduce Motion still rests the sheen and the locked groove) |
| Mini-player | the mini-vinyl, 72 pt, bottom right; it cannot be moved, parked, resized or replaced by a bar |
| Lock-screen buttons | previous and next |
| Online sources | all on |

2. **A finger that moves on the mini-vinyl** cancels the press beyond 10 pt (it started a drag beyond 4 pt). Tap, double tap, hold for the quick actions
   and slide onto one are unchanged.
3. **The workshop ("Officina").** A press of 2 seconds on the version row of Impostazioni, or its accessibility action, opens a page with the self-test,
   the report and the log. Nothing else of the diagnostics has a visible entry. Deleted for good: the performance HUDs, the Labs, the soak probe, the
   import trial with its fake files, the real-corpus audit, the deliberate crash, and in the player "Strumenti di misura" and "Taratura" (their dials are
   constants at the old defaults, IO buffer included).
4. **Self-test:** 9 automatic steps and the 60 s scratch, 19 checks (they were 10 and 21: the two drag checks went with the drag). The reference of #66,
   "20 of 21", reads "18 of 19" from the next IPA.
5. **Even volume is removed with its whole chain** (the user: "eliminato del tutto"): the measuring coordinator, the probe, the rules, the store methods
   and the per-track gain of the decoder feed. With the switch off, as it was by default, that gain was 1 and the multiply was skipped: the samples are the
   same as before. Migration 15 and its table stay, never read. ReplayGain and iTunNORM are still parsed and stored at import; nothing uses them now.
6. **Welcome** is deleted. The signing countdown and its reminder move under "Informazioni"; the notice on Home in the last 24 hours stays.
7. **Backup.** The settings a backup carries are the equalizer, the crossfade and `theme.pressing`. A backup made by an older version restores: keys that no
   longer exist are dropped when the restore is staged and when it is applied, and are never written.

## Consequences
- Values left in the preferences by older versions stay there, ignored; no cleanup is written.
- The app target no longer links `SonanceFixtures`; the test targets do.
- Touch prediction and the "immediate" tap mode remain in `SonanceCore` as tested code the app no longer uses.
- To measure on the device with the first IPA: the long press inside a form row; tap, hold and flight of the fixed disc; a restore of a backup of #66.
