# Backlog (deferred findings, by target phase)

Items found in QA or review and deliberately deferred. Read it when planning the target phase; remove an item when
it ships. Source in brackets.

## Phase 5 (player, queue, polish)
- **Missing, found at the phase report:** scratching a paused record (ADR 0026 #4, ADR 0020 "Phase 5"): the engine is
  stopped after the brake and `ScratchTouchView` sends nothing. Proposed as slice 5.6. [phase 5 report]
- Background callbacks per second and starved frames across lock and unlock go to the log (heartbeat): the self-test resets
  the counters. The self-test calls "dalla pausa" a play that loads a new track on a stopped engine: name it. [5.5 device]
- SPEC 7 items with no decision yet: tonearm in the player; brake, start and slip controls in Giradischi. [phase 5 report]
- Memory in the self-test: 141, 169, 176 MB (IPA #50, #52, #53; limit 200): find out why it grows. [5.5 device]
- Reading the self-test report over the cable from Windows needs an Installation Request: decide at the gate. [5.3b]
- "Annulla" under the tab bar at XXXL (screenshot 53); progress track grey on the warm palette; Italian thousands
  separator. [4.2 QA]
- "Da rivedere": repeated "Usa questa" per candidate (tap the row instead?); "Da verificare · 72%" repeats the first
  candidate's percent; "Cerca online" has no hint that it gates the other candidates. [4.3 QA]
- Empty Libreria has no "go to Home" button (needs a tab-selection action from the shell). Album page shows the
  title twice (bar + heading). Search results: Album/Artisti sections not yet seen in a screenshot. [4.4 QA]
- The widget is still the S0.1b probe. [review 12-09]
- Home library (screenshot 58): the sort button sits alone above the large title. [5.0 QA]
- Player: "−0:00" with nothing loaded could read "--:--". Engine limits of the window (ADR 0036): a crossing
  within ~20 ms of a window change, repeat-one drops scratch-back into the previous track. [5.0 QA, review]
- UI smoke: a simulator system banner can cover the top of a screenshot (03): dismiss notifications before shots.
  [5.0 QA]
- UI states 5.2: the XXXL Barra classica shot (100) shows an empty queue, not a track; shots 101-102 are almost the
  same (type a query with results); the disabled S/M/L control is low-contrast (104); the "Impostazioni" tab label
  touches the edge at XXXL (100, 30, 31, 82). [5.2 QA]
- 5.2b QA (nits): pinned section letter under a half-faded row at the top of a scrolled list (90, 91, 100; iOS 26
  scroll edge, predates 5.2b); Barra classica buttons ~28 px from the edge at XXXL (100); large gap between
  "Brani" and the "A" letter on Home (92). [5.2b QA]
- Device numbers of IPA #50 without a target, or close to it: launch window 7.9% dropped (max 196 ms), idle 2.1% (max
  135 ms), memory 180 MB after an hour of music (limit 200), touch to audio 31.9 ms (limit 32). [5.4a device]
- Loudness normalization (SPEC 8: ReplayGain / Sound Check tags, else measured at import): Phase 7 (user, 12-20).
- 5.3a QA (nits): a quick-action button can touch the screen edge (111, 112: add a few points of margin if the thumb
  misses it); XXXL player title centred beside the heart, not on the screen (72); sleep sheet has a wide gap under its
  title (113, 115); the running timer shows no time left outside its sheet (114); queue sheet "Modifica" and "Fine"
  look alike (71). [5.3a QA]
- Playback speed (SPEC 7.3): Phase 7, with the settings (user, 12-20). The other player items came in slice 5.5.
- UI smoke shard "rest" takes ~20 min with the 5.2 states, "heavy" ~17: move a state test to "heavy" if one shard
  nears its 30-min limit. [5.2 CI]
- 5.3b QA (nits): the preamp note describes the automatic mode also when Manuale is chosen (122); faint slider tracks on
  the light theme (118); spare space under the Dissolvenza slider (123); negative dB with a hyphen, not a minus sign.
  [5.3b QA]
- UI smoke run 50536093669: the app aborted twice (one per shard, first minutes) in `AURemoteIO::Cleanup` /
  `_ReportRPCTimeout` while the engine was created: Simulator audio server; the same app code passed in the next run.
  If it comes back, create the engine off the first tap. [5.3b CI]
- The decoder's 20 ms timer runs also on a paused engine, now from the launch on (ADR 0042): suspend it when nothing is
  loaded or everything is decoded, if the battery says so. [5.4b]
- 5.4a QA (nits): "promemoria non programmato" starts in lower case (02; also in English); Avanzate and Autotest keep the
  system page colours, not the theme (measurement pages, 124). The accessibility audit also lists low contrast on
  text hidden under another layer ("coperto" in 130, 131): read only the lines without it. [5.4a QA]
- 5.5 QA (nits): "Timer di spegnimento" breaks on two lines in the player menu (132); Track info opens at half height also
  at accessibility sizes, where two rows fit (138); "Numero" could read "Traccia" (133); shot 136 can be taken before the
  share sheet appears: wait for it in the test. [5.5 QA]

## After C4 closes
- `MaintenanceTask` (BackgroundProbes) submits a no-op background task at every background entry: keep it until C4
  is read, then decide. [review 12-09]

## Slice 4.5 (measure on the device)
- Track list: during the first load only the first page (200 rows) shows until every page is in (then the full
  list, A–Z strip and rotor appear at once). Measure the gap with the real library; if it is visible, add a
  "loading more" footer or apply pages again. [review 12-09]
- After a restore, audio files the restored database does not list stay in `Audio/` (orphans): a cleanup pass.
  "Ripristino completato" shows only in Settings: an app-level toast could come with the Phase 7 settings polish.
  [slice 4.5, ADR 0033]
