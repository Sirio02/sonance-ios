# 0025 — Logo "Risonanza", motto "Lascialo girare."

Status: **Accepted** (slice 3.1, 2026-12-06, user's choice). Implements SPEC 5 (process) on the ADR 0024 brief.

## Context
Three concepts generated from code (`tools/brand/New-LogoConcepts.ps1`, now `New-BrandAssets.ps1`), rendered with Edge headless
(`tools/brand/Export-SvgPng.ps1`, nothing installed) and checked at 1024, 180, 120, 60, 40 and 29 px, light and
dark: A "Risonanza" (terracotta label, rings that fade outward like resonance), B "Riflesso" (two light wedges
twisting into an S), C "Etichetta" (label with strobe dots and the name on a curve). B and C live in git history
(commit 85f00bc).

## Decision
1. **Mark = A "Risonanza".** Glyph: terracotta label with spindle hole; five rings, stroke and opacity falling
   outward (26 → 10, 1.0 → 0.24 at 1024). It is the app icon (glyph only, opaque background, light and dark),
   the home-logo glyph next to the wordmark, and the brand disc of the splash.
2. **Motto = "Lascialo girare." / "Let it spin."** Used on the splash only (home-logo has no motto, SPEC 5).
3. **Splash flourish** (the "one flourish" of ADR 0024): the rings propagate out of the label once, then the
   wordmark settles; 1.6-2.2 s, skippable, never blocks loading; Reduce Motion = static mark.
4. Colours and wordmark are provisional: the OKLCH tokens and the OFL serif come in slice 3.2, then the final
   SPEC 5 exports (splash, home-logo, app-icon, vinyl-label; SVG + PNG 1x/2x/3x in `assets/brand/`).

## Consequences
- The vinyl-label default (SPEC 5 item 4) and the I-09 label ring (ADR 0024) reuse the terracotta label of A.
- Small sizes: below 40 px only the label and the two inner rings read; acceptable for Settings/Spotlight.
- `Export-SvgPng.ps1` is the PNG path for every brand export (Edge found via App Paths or `EdgeCore`).
