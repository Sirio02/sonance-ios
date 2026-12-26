# Backlog (deferred findings, by target phase)

Items found in QA or review and deliberately deferred. Read it when planning the target phase; remove an item when
it ships. Source in brackets.

## Phase 6 (discover data)
- CI time: the UI shards took 28 (heavy) and 26 (rest) minutes of test on 12-21; timeout raised from 30 to 40. Third
  shard "phase7" since 12-24. macOS jobs waited 15 min for a runner and were cancelled twice that evening: rerun
  only the failed jobs. [6.1 CI]
- "Modifica dati" (ADR 0047) edits one track: no whole album or artist at once, no year, track number or cover. [6.6]
- Lyrics: no editor (writing or timing a text by tapping along), no landscape karaoke. [6.4, ADR 0046]

## Phase 5 (player, queue, polish)
- UI smoke flakes seen in 5.6: `testAuditDarkTheme` "no queue" (cause seen 12-24: the Simulator lost the tap on the
  Home shuffle, so there was no queue; the test now checks that the music starts and taps once more), launch and screenshot timeouts of the Simulator; `testTabBarNavigates` "not selected" (the recording
  shows Impostazioni open: the Simulator answered the query too late). [5.6 CI]
- `testLikeAndSleepTimer` "the player did not reduce", cause found: when it fails, the accessibility frame of "Riduci"
  is the whole top bar (0, 62, 402 x 59; runs 50550036122 and 50690123009), so the test taps its centre, the text
  "Brano N di M", not the chevron. Not the sheet. Again in run 51013560449. Tried in 6.2: the top bar is an
  accessibility container of its own; if it fails again with that, the cause is elsewhere. [5.6 CI, 6.2 CI]
- Self-test, guided part: once a tap in the middle of "Salta" did nothing (run 51020570750, 1 s after the banner moved
  to the bottom); cause not found. The UI test taps again and leaves the attachment `selftest-tocco-perso`. [6.4 CI]
- UI smoke, run 51071469078, `testAuditLightTheme`: the app was aborted by AudioToolbox (`_ReportRPCTimeout` in
  `AURemoteIO::Initialize`, from `AVAudioEngine.mainMixerNode`): the Simulator's audio service did not answer in time. Not our
  code; seen four times (also runs 51189119423, `testAuditDarkTheme`, and 51760832319 and 51825324185,
  `testLyrics`, which opens the app six times and so meets it more often: rerun). A crash report with the same frames on the iPhone would be another matter. [6.5 CI]
- Memory in the self-test: 141, 169, 176, 169 MB (IPA #50, #52, #53, #54; limit 200): no steady growth. [5.6 device]
  See Phase 8 below: that maximum is read too rarely.
- A play that takes the sound from another app blocks the main actor for 784-820 ms (session activation 776; other
  plays at most 69): activate the session off the main actor, keeping "only a play activates it" (ADR 0042 #2).
  [5.6 device]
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
- 5.3a QA (nits): a quick-action button can touch the screen edge (111, 112: add a few points of margin if the thumb
  misses it); XXXL player title centred beside the heart, not on the screen (72); sleep sheet has a wide gap under its
  title (113, 115); the running timer shows no time left outside its sheet (114); queue sheet "Modifica" and "Fine"
  look alike (71). [5.3a QA]
- UI smoke shard "rest" takes ~20 min with the 5.2 states, "heavy" ~17: move a state test to "heavy" if one shard
  nears its 30-min limit. [5.2 CI]
- 5.3b QA (nits): the preamp note describes the automatic mode also when Manuale is chosen (122); faint slider tracks on
  the light theme (118); spare space under the Dissolvenza slider (123); negative dB with a hyphen, not a minus sign.
  [5.3b QA]
- UI smoke run 50536093669: the app aborted twice (one per shard, first minutes) in `AURemoteIO::Cleanup` /
  `_ReportRPCTimeout` while the engine was created: Simulator audio server; the same app code passed in the next run.
  If it comes back, create the engine off the first tap. [5.3b CI] It came back once in 5.6 (run 50690123009, second
  attempt, `testClassicBar`, `createdEngine` after "Riproduci"; that code is not in the 5.6 diff). [5.6 CI]
- The decoder's 20 ms timer runs also on a paused engine, now from the launch on (ADR 0042): suspend it when nothing is
  loaded or everything is decoded, if the battery says so. [5.4b]
- 5.4a QA (nits): Avanzate and Autotest keep the
  system page colours, not the theme (measurement pages, 124). The accessibility audit also lists low contrast on
  text hidden under another layer ("coperto" in 130, 131): read only the lines without it. [5.4a QA]
- 5.5 QA (nits): "Timer di spegnimento" breaks on two lines in the player menu (132); Track info opens at half height also
  at accessibility sizes, where two rows fit (138); shot 136 can be taken before the
  share sheet appears: wait for it in the test. [5.5 QA]

## After C4 closes
- `MaintenanceTask` (BackgroundProbes) submits a no-op background task at every background entry: keep it until C4
  is read, then decide. [review 12-09]

## Slice 4.5 (measure on the device)
- Track list: during the first load only the first page (200 rows) shows until every page is in (then the full
  list, A–Z strip and rotor appear at once). Measure the gap with the real library; if it is visible, add a
  "loading more" footer or apply pages again. [review 12-09]

## Phase 8, first IPA
- Self-test memory: since 8.0 the maximum is the peak iOS keeps, when the test raised it, and the log has the value of every step
  ("selftest: memory"). With the first report see what the 30-40 MB swing is (first suspect: the three PCM slots of the engine, about
  21 MB each at 44.1 kHz). The number will read higher than before for the same memory. Margin in #62: 17 MB. [7.6 device, 8.0]
  #63: 174 MB in the self-test, 191 MB when the report was made (163-177 before): margin 9 MB, cause not known; the steps are in the log file, not
  in the report. [8.3 device]
- Unclean exits: 24 in #62 on 12-24, 28 in #63, the last on 12-25 at 22:07 (still #62). Cause not known: read the launches in the log file. [8.3 device]
- 8.3 QA (nits, older than 8.3): the toast "Ripristino completato" touches the sort button of Home for its few seconds (175); shot 116 does not
  prove the heart it is named after, the mini-vinyl covers it; no shot shows the Internet Archive entry of "Fonti e licenze" (174 stops above it)
  nor the origin of a track at the largest text size (138 stops above it). [8.3 QA]
- Fable review of 8.3, left as it is (`reports/slice-8.3-fable.md`): **F8** a file the import refuses is copied again at every "Aggiungi i brani
  mancanti", with one more Inbox entry: downloading it again would bring the same bytes and cost traffic; **N1** a folder whose `record.json` is
  being written at launch (milliseconds); **N2** a download given up when the file was already whole is not marked ready; **N3** with the
  source off a record says "In coda"; **N5** `PlayerModel.fileURL(of:)` asks the shared shelf (only tests have another).
- **F3**, to measure on the device: the log line "free space read in" (over 8 ms on the main actor) while a record is added with the player open.
- **O1, for gate 8:** artist photo and lyrics are looked up by name also for music of Scopri: a namesake may bring the wrong photo.

## Phase 9
- First-launch pages (SPEC 6: at most 3, can be skipped: import, how the record works, online metadata yes/no): never built. [8 plan]

## CI, seen once
- `PlaybackEngineStarvationTests.testASeekWhileTheFirstStartWaitsStillPlays` failed with 2,927 starved frames (macOS job, run 51756184631,
  12-25). The audio package is the same as on `main`, where it passed: a slow runner is likely, not proven. It passed in run
  51760832319, same audio code. Again: look into it.

## Discover, later
- Audius as a second source, for the session only (its terms), after seeing whether Discover is used. [ADR 0051]

## Phase 7 (from the plan, not in it)
- Playlists with combinable rules («smart»). [ADR 0048]
- Speed that keeps the pitch: it does not go with the scratch. [ADR 0050]
- After a restore, orphan audio files can only be deleted (Impostazioni → Spazio), not taken back: their names are hashes, so an
  untagged one could not be recognized. [7.5]
