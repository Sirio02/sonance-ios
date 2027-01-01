# 0018 — Root overlay, own tab bar and the shared transition

Status: Accepted (S0.3b, 2026-12-05; variant judged by the user). Settles SPEC 7.6 "Architettura" (SwiftUI overlay vs
dedicated UIKit window) and ADR 0004's tab bar test. Evidence: `reports/spike-0.md` S0.3b (iPhone 15, iOS 26.2.1,
IPA 0.1.0 (6), (7) and (8)). Build 8 (final: double tap back, variant B removed): open/close p95 349.4/349.8 ms
(n 17 each, cumulative), drag 0/2186, transitions 0/694 dropped frames.

## Context
Both variants were built over the same shared disc (`DiscModel` texture + audio angle, `DiscLayerView` layers):
A = SwiftUI `ZStack` (tabs < player < mini-vinyl); B = `PassthroughWindow` at `.normal + 1` on the same scene with
`UIViewPropertyAnimator`. Test 1 (build 6): A open 364 / 381 ms, close 332 ms; B open 347 ms, close 334 ms; the
excess over the ~0.28 s animation was the start delay (player built and AVAudioSession touched in the first frame).
B also had to detect modals to hide itself and adds a second accessibility tree. The user judged A smoother.
Test 2 (build 7, A only, player pre-mounted, flight started in the tap handler): open p50/p95 332.8/349.4 ms,
close 331.7/349.8 ms (n 12 each, frame-quantized), 0/489 dropped frames in transitions, **0/1981 dropped frames
in 33 s of drag** (24 sessions), S0.3a 60 s test still PASS with 0/3607 dropped frames.

## Decision
1. **Root overlay = SwiftUI** (`App/Sources/Shell/`): our tab bar (4 tabs kept alive in a `ZStack`), player layer,
   mini-vinyl layer. The UIKit-window variant is removed (history keeps it).
2. **One disc:** `DiscModel` owns the texture (rendered once per pressing at player size, off-main) and the audio
   angle; mini, flying and player discs read the same values. The flight animates **transform only** (offset +
   scale of a player-sized `DiscLayerView`), never bounds, never a texture render. Spring 0.3 s, no bounce,
   `.logicallyComplete` completion; hand-off to the scratch disc at completion.
3. **Player pre-mounted** (opacity 0, scratch view suspended); heavy state (engine attach, dials, 2.5 ms IO buffer,
   HUD timers, status bar, accessibility of the tabs) changes only at the end of a transition.
4. **Mini-vinyl gestures:** tap = open, double tap = play/pause (single tap waits for the double tap to fail;
   user decision after trying both), drag + flick to the nearest anchor (`MiniVinylLayout`) with a light haptic,
   position persisted normalized. VoiceOver: one element with open, play/pause and four "move to corner" actions.
5. **Measurement definition:** start = command handler time (`CACurrentMediaTime()`), first moving frame = the
   `targetTimestamp` of the first frame the disc is seen moved (an upper bound, ~3 frames of observation lag),
   end = animation completion. The double-tap wait is outside it. Persisted across launches (`ShellLab`).

## Consequences
- SPEC 19 #15 transition criterion passes **at the edge** (p95 349.8 <= 350 ms, upper-bound measurement). Phase 3
  tunes the spring (e.g. 0.27-0.28 s) for margin and re-measures; the perceived tap-to-open also includes the
  double-tap wait.
- Idle pacing showed 10/3390 (build 7) and 32/5454 cumulative (build 8, max 153.8 ms) dropped frames around
  foreground return and playback start/pause: not a criterion, investigated in Phase 3.
- The 2.5 ms IO buffer stays after a collapse (ADR 0017 §6, Phase 3/5).
- Still for Phase 3: quick actions (long press), parking, scroll transparency, swipe between tabs, "Barra classica".
