# Backlog (deferred findings, by target phase)

Items found in QA or review and deliberately deferred. Read it when planning the target phase; remove an item when
it ships. Source in brackets.

## Phase 5 (player, queue, polish)
- Reading the self-test report over the cable from Windows needs an Installation Request: decide at the gate. [5.3b]
- 179 ms stall at first play; 128 MB while playing (measured in Phase 3). [phase-3]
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
- Device numbers of IPA #49 to settle in 5.4: mini drag 2/1395 (both in the snap; 75/2889 before), touch to audio 32.1 ms
  (p95 16.5 + output 15.6; 60 Hz limits 17 / 32, ADR 0017 #4), vinyl session 1.78% dropped with a 433 ms frame (measure scratching alone),
  idle frames up to 118 ms, launch window 6.8%, memory 160 MB while playing. [5.3b device]
- Loudness normalization (SPEC 8: ReplayGain / Sound Check tags, else measured at import) has no slice yet. Decide at
  the Phase 5 gate. [5.3b plan]
- 5.3a QA (nits): a quick-action button can touch the screen edge (111, 112: add a few points of margin if the thumb
  misses it); XXXL player title centred beside the heart, not on the screen (72); sleep sheet has a wide gap under its
  title (113, 115); the running timer shows no time left outside its sheet (114); queue sheet "Modifica" and "Fine"
  look alike (71). [5.3a QA]
- SPEC 7.3 player items with no slice yet: AirPlay button, playback speed, share, go to album / artist, track info.
  Decide at the Phase 5 gate. [5.3 plan]
- UI smoke shard "rest" takes ~20 min with the 5.2 states, "heavy" ~17: move a state test to "heavy" if one shard
  nears its 30-min limit. [5.2 CI]
- 5.3b QA (nits): the preamp note describes the automatic mode also when Manuale is chosen (122); faint slider tracks on
  the light theme (118); spare space under the Dissolvenza slider (123); negative dB with a hyphen, not a minus sign.
  [5.3b QA]
- UI smoke run 50536093669: the app aborted twice (one per shard, first minutes) in `AURemoteIO::Cleanup` /
  `_ReportRPCTimeout` while the engine was created: Simulator audio server; the same app code passed in the next run.
  If it comes back, create the engine off the first tap. [5.3b CI]
- Test race, not the app: `PlaybackEngineStarvationTests.testAFailingNeighbourDoesNotReleaseAJumpEarly` removes a file
  "before the decoder reads it"; on a fast runner the decoder sometimes wins (CI 50552869168). Make the order certain
  (e.g. a file that opens and cannot be decoded). [5.4 CI]
- 5.4a QA (nits): "promemoria non programmato" starts in lower case (02; also in English); Avanzate and Autotest keep the
  system page colours, not the theme (measurement pages, 124). The accessibility audit also lists low contrast on
  text hidden under another layer ("coperto" in 130, 131): read only the lines without it. [5.4a QA]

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
