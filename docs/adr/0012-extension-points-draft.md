# 0012 — Extension points for extra ideas (draft)

Status: Draft (Gate 0a, 2026-11-30). To be completed and accepted in Phase 2. Nothing here is implemented
as a feature; these are seams to keep open.

## Context
Extras are not implemented before the end of Phase 7 (SPEC 18.2), but their architectural impact is decided now.

## Extension points
| Seam | Enables |
|---|---|
| `PlatterModel` parameters (rpm, motor torque, friction, pitch) | pitch fader, backspin, 33/45/78, Era wow/flutter |
| `AudioEffectSlot` after the sampler, reading platter state, true bypass | vinyl mode, Era, night mode, signature sounds, cut fader |
| `EraProfile` (audio chain + theme tokens + disc skin + rpm) and `Track.eraOverride` | Era, per-track override |
| `DiscModel` / `DiscView`, root overlay, `DiscSkin` | mini-vinyl, disc ritual, patina, waveform grooves |
| `Palette` in the database and in theme tokens | pressing, Aura, themes |
| `ImportSource` protocol | Files, open-in/share, Wi-Fi Transfer, cache for free streaming sources |
| `ArtworkProvider` | lock screen as vinyl |
| `Album.sideBreaks` | Side A / Side B |
| `SigningCapabilities` (filled by ADR 0014: Live Activity yes, static widget, no shared container) | widget, Live Activity |
| `Track.envelope` (loudness envelope computed at import) | waveform grooves, groove haptics, loudness |

## Consequences
- With every slot empty the audio path is a true bypass (SPEC 4.1 #8), verified by a bit-exact test.
- Idea Lab proposals (plan section 5) are not approved; each needs the user's explicit OK and its own ADR.
