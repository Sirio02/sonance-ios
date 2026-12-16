# ADR 0038 — Product mini-vinyl: clearance, parking, sizes, Barra classica, transition

Status: Accepted (2026-12-16, slice 5.2; plan approved by the user on 12-16 in `reports/slice-5.2-piano.md`).

## Context
- SPEC 7.6 / SPEC 19 #15: the mini-vinyl is draggable anywhere in the safe area with snapping and a persistent
  position, S/M/L (64-88 pt, default 72), long press = quick actions, translucent during a fast scroll, optional
  "parking" at a screen edge (half visible, tap to recall), «Barra classica» always available, tap → player with a
  shared transition ≤ 350 ms, 0 dropped frames while dragging. "Open: how not to cover actions at the bottom / right
  of lists" is ours to propose.
- Before 5.2 (S0.3b, 3.3, ADR 0018/0027): six anchors, spring snap, ring, tap / double tap, VoiceOver actions; lists
  had one fixed 96 pt bottom margin, so a disc at the top covered titles and one at the bottom the search bar's end
  (BACKLOG). IPA #45: open p95 319 ms but max 430 ms (first open), drag 0.93% dropped frames, idle 2.41%.

## Decision
1. **Placement is pure** (`SonanceCore/MiniVinylPlacement.swift`, Linux tests), on top of `MiniVinylLayout`:
   - `MiniVinylSize` S/M/L = 64/72/88 pt; the normalized position keeps the anchor across sizes.
   - **Parking**: a drag may push the disc up to half past a side edge (`dragArea`); a release parks there when
     the center is pushed past the free area by ≥ the radius, or a horizontal throw (|vx| > 2|vy|) would carry it a
     whole safe width past the edge (a normal throw to the other corner still snaps). The parked height is the
     release height; a tap returns it to the nearest anchor on its side.
   - **Clearance**: a disc resting in the top or bottom quarter of the free height asks scrolling content for the
     space from the safe edge to the disc's far side + 12 pt; in the middle band (middle anchors) none — no margin
     keeps rows from passing under a mid-screen disc, the scroll translucency does.
2. **Reserved bands, the same on every screen** (the disc never jumps on a tab change): the mini's safe rect starts
   148 pt below the top safe inset (bar 44 + large title 52 + Libreria's section picker 52) and ends 80 pt above
   the tab bar (the iOS 26 search field of Home and Libreria). CI screenshots 90, 91 and 93 showed the disc over
   the search field and the picker with 96 / 0 pt.
3. **One modifier for every list**: `.miniVinylClearance()` reads `\.miniVinylInsets` (the band and the disc's
   exclusion square, global) set once at the root by `MiniVinylInsetsProvider`, measures the margin against the
   scroll view's own visible band (frame minus its safe-area insets: bars, picker, search field counted once; the
   top with the large title expanded),
   and reports flings (`ScrollPhase.decelerating`) to the shell, which turns the collapsed disc translucent. The
   insets change only when the disc lands, is resized or the style changes, never per frame.
4. **Barra classica** (`MiniPlayerStyle`): a bar above the tab bar takes its own room (no clearance); its artwork
   square is the collapsed end of the shared flight, so the transition stays one disc.
5. Size, style and parked edge are persisted in `UserDefaults` (`shell.mini.size / .style / .parked`), written only
   by `ShellModel`.

6. **Long press** (0.45 s, ≤ 4 pt) opens an arc of three 48 pt buttons (Precedente, Coda, Successivo) around the
   disc, turned toward the middle of the screen; placement is pure (`MiniVinylQuickActions`: rotate in 2° steps,
   then widen the radius, clamp last), so it fits at every anchor, parked and at every size. A tap outside, an
   open, the keyboard or a drag dismiss it; Reduce Motion fades it; "Coda" opens the queue sheet from the overlay.
   «Mi piace» and sleep join in 5.3.
7. **Swipe track change** (SPEC 7.3) only in the title band of the player (the player has no separate cover band):
   pure `TrackSwipeClassifier` (≥ 60 pt, or ≥ 32 pt with ≥ 600 pt/s; horizontal > 1.5 × vertical), refused while a
   hand is on the disc and for 0.35 s after it lifts (SPEC 19 #1). The disc slides out, takes the new pressing off
   screen and slides in; buttons and Reduce Motion keep the 0.4 s colour fade (ADR 0037).
8. **First open = later opens**: the player (chrome + scratch disc) is shown for 0.25 s at opacity 0.02 behind the
   splash only, so its first real frame is not paid by the first open.
9. **Diagnostics**: pacing windows launch (until 1 s after the splash, ≤ 8 s) / transition / drag / scroll / idle,
   inactive time excluded; idle frames ≥ 100 ms logged with their context (≤ 20 per launch); every transition kind
   reported as all / first after launch / later. Shell measurement record v2 (v1 still read).
10. **CI**: the UI smoke runs as two parallel shards (an explicit heavy list and "the rest", where new tests land).

## Consequences
- Every new scrolling screen must use `.miniVinylClearance()` (code review item).
- 96 pt assumes default Dynamic Type; at XXXL the large title is taller (checked on screenshots).
