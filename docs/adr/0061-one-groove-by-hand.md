# ADR 0061 — One groove, drawn by hand: the identity of the definitive edition

Status: Accepted (2026-12-30, gate A of Phase 10: three rounds on a private concept board). Follows ADR
0059 and 0060. Supersedes ADR 0025 (the mark "Risonanza"), the theme table of ADR 0026, the progress ring of ADR 0027 as drawn, the pressing
ranges of SPEC 7.2 as quoted in `docs/DESIGN.md` v1, and "Lato A" / "33⅓" on the label (ADR 0037). Numbers and tables: `docs/DESIGN.md` v2.

## Decision
1. **One idea.** A record has one continuous line. That line is the mark, writes the splash, draws the icons, underlines the active tab and rings
   the mini-vinyl. Everything drawn by us looks drawn by one hand: **never childish**, always ink on paper, no wobble for its own sake.
2. **The mark is "Solco e anello".** A cream groove winds from the outside toward the centre and thickens as it goes; where it ends the same hand goes
   on in terracotta, closes a ring that overlaps itself, and sets down a dot. No needle, no filled label. One implementation in code (`BrandMark`)
   replaces the two drawings of today (`SplashView`, `DiscSkin`); the app icon, the Home header and the brand disc use it.
3. **The hand line has three rules.** A stroke starts light and ends firm; a round shape never closes, it is a groove; a straight line has a hair of
   curve. Icons are our own glyphs on a 24 pt grid built from those rules. SF Symbols stay only where the system draws the control (menus, context
   menus, swipe actions, the share sheet; superseded by ADR 0062 #11: our glyphs in menus and swipe actions too).
4. **Geometry is pure code.** Centre lines (few control points, Catmull-Rom) and their widths live in `SonanceCore`; the same package turns a line
   into a filled outline (polygons), so a glyph is one `Path` fill, tests run on Linux, and the splash can draw any part of a line.
5. **The motto is type, not drawing.** "Let it spin." is set in **Sacramento** (OFL, bundled, the file's licence beside it), always the same: on the
   splash and wherever the motto appears. Fraunces stays the brand voice, SF Pro Rounded the rest.
6. **The record decides the colour.** One theme: the background, surface and text of Notte. The **accent is the colour of the record on the disc**:
   icons that are on, the active tab, progress, outlines of cards, charts, the heart. Nothing playing: terracotta.
7. **The house press.** The cover gives the hue; the house gives lightness and chroma, so every record sits beside cream and ink. A white cover
   gives a **white ("latte") record**, a black or grey one a black record. The accent derived from the record always reaches AA on background and
   surface, by test.
8. **The record's label shows title and artist only**, larger; the side and the speed are gone.
9. **The thin "now" circle of ADR 0058 stays**, drawn as a hand would: slightly unsteady and never closed; dark on a light record.
10. **The tab bar is a floating capsule with the record docked at its right end**: same height, same margin, one gap. Content scrolls underneath and
    fades into the background behind the bar. The mini-vinyl does not move (ADR 0060) and no longer covers content. Its progress is a hand-drawn arc
    in the accent.
11. **The fourth tab is "Ascolti"**: statistics first, then Suono, Archivio, Informazioni. Name, glyph and content change together in slice 10.4.
12. **The splash is one line**: it falls from the top, the motto writes itself, the line leaves from the last letter, becomes the groove and draws
    the ring; then the thread is pulled away. At most 2.4 s, opaque, skipped by a tap, a still frame with Reduce Motion (slice 10.3).

## Consequences
- Aura (ADR 0026) is deleted as a theme: its job, tinting by the record, is now the accent alone, on a background that never changes.
- `PaletteExtractor` keeps finding the dominant colour; the pressing ranges change and a light record becomes possible, so the disc skin must draw
  grooves, sheen, patina and label for a light body too. Device check: a white cover and a black cover.
- A third copy of the mark's numbers lives in `tools/brand/New-BrandAssets.ps1` (it writes the SVG sources of the icon). The constants are few; a
  test in `SonanceCore` pins the same numbers and `docs/DESIGN.md` is the reference for both.
- SF Symbols and our glyphs coexist. The line between them is decision 3; a review finding is "a system glyph on our own control".
- The concept board is a private page of the user, not a file of the repo (ADR 0059 #8).
