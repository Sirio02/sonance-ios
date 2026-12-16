# ADR 0038 — Product mini-vinyl: clearance, parking, sizes, Barra classica, transition

Status: Proposed (2026-12-16, slice 5.2; plan approved by the user on 12-16 in `reports/slice-5.2-piano.md`).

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
2. **Top anchors rest under the large title**: the mini's safe rect starts 96 pt (bar 44 + large title 52) below
   the top safe inset, so a title or a toolbar button is never covered.
3. **One modifier for every list**: `.miniVinylClearance()` reads `\.miniVinylInsets` (top / bottom margins of the
   scroll content and the disc's exclusion square, global) set once at the root by `MiniVinylInsetsProvider`,
   and reports flings (`ScrollPhase.decelerating`) to the shell, which turns the collapsed disc translucent. The
   insets change only when the disc lands, is resized or the style changes, never per frame.
4. **Barra classica** (`MiniPlayerStyle`): a bar above the tab bar takes its own room (no clearance); its artwork
   square is the collapsed end of the shared flight, so the transition stays one disc.
5. Size, style and parked edge are persisted in `UserDefaults` (`shell.mini.size / .style / .parked`), written only
   by `ShellModel`.

To be completed at the end of the slice (vinyl-ui, app-ui, CI): long-press quick actions, swipe track change zones,
first-open prewarm, Diagnostics pacing windows (launch / idle / drag / transition), UI smoke in two jobs.

## Consequences
- Every new scrolling screen must use `.miniVinylClearance()` (code review item).
- 96 pt assumes default Dynamic Type; at XXXL the large title is taller (checked on screenshots).
