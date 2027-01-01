# 0024 — Brand brief and Phase 3 strong ideas

Status: **Accepted** (slice 3.0, 2026-12-06, user's answers). Implements SPEC 4.3 and SPEC 5 for Phase 3.
Register: `docs/IDEAS.md`.

## Decision
1. **Brand brief** (input to slices 3.1-3.2):
   - references: **contemporary living room** (cream, terracotta, soft serif, lots of space; SPEC 4.2 as is);
   - theme names stay **Notte, Crema, Aura, Carbone**;
   - boldness: **restrained with one flourish**: calm everywhere, one memorable moment (the splash is the
     candidate), no motion that costs frames.
2. **I-08 Tilt sheen, approved.** The fixed conic highlight of `DiscLayerView` follows device attitude
   (Core Motion device motion, ~30 Hz, low-pass filtered), only while the full player is on screen and the screen
   is on. Mini-vinyl and lock-screen artwork stay static. One GPU-transformed layer, no per-frame redraw.
   Reduce Motion = rest position. Lands with `DiscView` v1 (slice 3.3); sensor cost measured in Diagnostics.
3. **I-09 Typographic label, approved.** The label keeps the cover at its centre, smaller, inside a ring with
   title and artist set on a curve in the brand serif (OFL licence, bundled) plus a small "Lato A · 33⅓" line;
   ring colour harmonised with the pressing. The same label system yields the splash label, the default label
   for tracks without a cover and the per-artist placeholder (SPEC 5 items 1 and 4). Composed once per album
   inside `DiscSkin` (ADR 0012), off the main thread; it rotates with the disc at no per-frame cost. Decorative
   for VoiceOver: the readable title stays in the player. Typography in 3.2, rendering in 3.3.
4. **I-10 Accessible disc, discarded** by the user. The baseline still holds: the disc has a VoiceOver label,
   value and play/pause action (review checklist #7); nothing beyond that is designed for now.

## Consequences
- 3.1 logo concepts follow the brief; the three concepts may use the label motif of I-09.
- 3.2 picks a serif that composes well on a curve at small sizes (label ring ≈ 9-11 pt equivalent).
- 3.3 budget: tilt sheen and label add no dropped frames at rest and keep the transition at p95 ≤ 333 ms.
- New Apple APIs (Core Motion, Core Text glyph layout) go into `docs/API_NOTES.md` before their first use.
