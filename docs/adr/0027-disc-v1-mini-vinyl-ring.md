# 0027 — DiscView v1: DiscSkin, typographic label, tilt sheen, mini-vinyl ring

Status: **Accepted** (slice 3.3, 2026-12-06; the mini-vinyl style chosen by the user from the mockup).
Details in `docs/DESIGN.md` ("Mini-vinyl", "The disc").

## Decision
1. **Mini-vinyl = progress ring** (SPEC 7.6 "scegli in Fase 3 con mockup"): option A of
   `docs/design/mini-vinyl-mockup.html`, chosen by the user over the miniature tonearm. Ring in theme tokens.
2. **`DiscSkin`** (ADR 0012) is the texture provider of `DiscModel`: `render(DiscSkinRequest) -> CGImage?`,
   off the main thread, once per pressing and size; the skin's identifier is part of the cache key. v1 =
   `StandardDiscSkin` (procedural grooves + I-09 label). `DiscLayerView` is renamed `DiscView`.
3. **I-09 label** drawn with Core Text glyph by glyph on two arcs; placement is pure (`ArcText`, Linux tests),
   label colours derive from the pressing and are AA by test (`DiscLabelColors`). Fraunces is read from the
   bundle as a descriptor (no main-thread registration needed off main) and every use sets all four axes,
   because the file's default instance is 9pt Black.
4. **I-08 tilt sheen**: `TiltSheenSource` (Core Motion device motion, 30 Hz, main queue) runs only while the
   full player's disc wants it, the app is active, Reduce Motion is off and the Labs switch is on. The filter
   is pure (`TiltSheenFilter`). The highlight moves by one layer transform.
5. **Motion tokens in code** (`MotionToken`, Core): flight 0.28 s; the mini-vinyl snap uses `emphasis`
   (0.45 s, bounce 0.15) for the animation, the drag reset and the in-flight catch alike.
6. **Themes in SwiftUI**: `ThemeStore` (persisted, Notte default; Aura follows the disc's pressing) feeds a
   `\.theme` environment at the root; first users: tab bar, Home, placeholders, Impostazioni, mini ring.

## Consequences
- Device checks before the slice closes: transition p95 <= 333 ms with 0.28 s, no dropped frames at rest with
  the sheen on, sensor cost (Labs switch on/off), label legibility on the player disc.
- The player screen and Settings rows still use system / spike styling; they are themed when rebuilt.
- Reduce Motion cross-fade for the flight (DESIGN.md) is not built yet: open item for 3.4.
- English localization of the new strings waits for the string catalog (none in the project yet).
