# Backlog (deferred findings, by target phase)

Items found in QA or review and deliberately deferred. Read it when planning the target phase; remove an item when
it ships. Source in brackets.

## Phase 5 (player, queue, polish)
- 179 ms stall at first play; 128 MB while playing (measured in Phase 3). [phase-3]
- Dark-theme bordered button text on its pill ~3.6:1 and "Usa questa" on tint ~3.9:1 (need 4.5:1): one token
  change for the class. [4.2, 4.3 QA]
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
- Shell open: one open of 430 ms on IPA #43 (slice 3.3 max 324 ms); on #44 p95 319 ms over 26 opens. Likely the
  first open after launch with the heavier player: measure first vs later opens in 5.2. [5.0 device]
- UI smoke: a simulator system banner can cover the top of a screenshot (03): dismiss notifications before shots.
  [5.0 QA]
- Mini-vinyl at rest mid-list can cover a row's trailing end (e.g. the «Stile» value in Impostazioni, shots 40 and
  103): inherent to a floating disc, scrolling clears it. A disc in the middle band (middle anchors, parked
  mid-height) leaves the A–Z strip whole, so it may sit over a few letters. [5.2 QA, review]
- UI states 5.2: the XXXL Barra classica shot (100) shows an empty queue, not a track; shots 101-102 are almost the
  same (type a query with results); the disabled S/M/L control is low-contrast (104); the "Impostazioni" tab label
  touches the edge at XXXL (100, 30, 31, 82). [5.2 QA]
- With the bottom band measured from the list's frame, a list under the iOS 26 search field may keep a little extra
  room at its end (never covered): check on the device. UI smoke shard "rest" now takes ~20 min with the 5.2 states,
  "heavy" ~17: move a state test to "heavy" if one shard nears its 30-min limit. [5.2 CI]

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
