# ADR 0038 — Product mini-vinyl: clearance, parking, sizes, Barra classica, transition

Status: Accepted (2026-12-16, slice 5.2; amended 2026-12-17, slice 5.2b, after the device test of IPA #46; plan approved by the user on 12-16 in `reports/slice-5.2-piano.md`).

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
   - **List end space** (5.2b): `listEndMargin` = 80 + 12 + diameter + 12 (M = 176 pt): the room of a disc resting
     in a bottom corner, measured from the list's bottom edge. It does not depend on the disc's position.
2. **Reserved bands, the same on every screen** (the disc never jumps on a tab change): the mini's safe rect starts
   148 pt below the top safe inset (bar 44 + large title 52 + Libreria's section picker 52) and ends 80 pt above
   the tab bar (the iOS 26 search field of Home and Libreria). CI screenshots 90, 91 and 93 showed the disc over
   the search field and the picker with 96 / 0 pt.
3. **Moving the disc moves nothing** (5.2b; the user, after IPA #46: a top-anchored disc opened a large empty band
   above the Home list). `.miniVinylClearance()` gives every list one fixed end space (`\.miniVinylListMargin`,
   set at the root by `MiniVinylInsetsProvider`; it changes only with the size or the style), no top space; the
   A–Z strip has a fixed height that ends where that space starts (never under a bottom-corner disc, never moving).
   A disc elsewhere floats over the rows; scrolling clears them and a fling makes it translucent. The modifier
   reports the scroll phase: any scrolling = the Diagnostics "scorrimento" window, a fling = translucency.
   The 5.2 design (margins following the disc's band, measured per scroll view, strip cut around the disc)
   re-laid out every list at each landing inside the snap animation: likely the 7.56% drag drops of IPA #46.
4. **Barra classica** (`MiniPlayerStyle`): a bar above the tab bar takes its own room (no end space): cover,
   title, artist, ⏮ ⏯ ⏭ (previous / next added in 5.2b at the user's request); its artwork square is the collapsed
   end of the shared flight, so the transition stays one disc.
5. Size, style and parked edge are persisted in `UserDefaults` (`shell.mini.size / .style / .parked`), written only
   by `ShellModel`.

6. **Long press = press, slide, release** (5.2b; in 5.2 the menu appeared only on lift): after 0.45 s with the
   finger still down an arc of three 48 pt buttons (Precedente, Coda, Successivo) appears around the disc, turned
   toward the middle of the screen (pure placement, `MiniVinylQuickActions`: rotate in 2° steps, widen, clamp last).
   Sliding onto a button highlights it (selection haptic); release on it = the action; release without moving keeps
   the menu open for taps; release elsewhere after moving closes it. One `DragGesture(minimumDistance: 0)` feeds the
   pure `MiniVinylPress` machine, which also tells tap / double tap (0.3 s) and a move (> 4 pt before the hold), so
   no recognizer waits for another to fail; hit test `action(at:hitRadius:)` (32 pt). Reduce Motion fades the
   arc; "Coda" opens the queue sheet from the overlay. Five buttons since slice 5.3a, with «Mi piace» and the sleep
   timer (ADR 0039 #7).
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
- A disc resting mid-list or at a top anchor can sit over a row or the first A–Z letters until the list scrolls:
  accepted by the user (12-17) over moving the interface.
