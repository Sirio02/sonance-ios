# Design system (v2, the definitive edition; final at 1.0.0)

Sonance's visual and motion language. Decisions: ADR 0059 (one user), 0060 (fixed values), **0061 (this identity)**; still valid from before:
ADR 0024 (brief), 0018 and 0028 (flight), 0037 (disc of the track), 0058 (groove of the track). v1 of this file is in git history (before 10.2).
Code: `src/SonanceCore/Sources/` (`DesignTokens.swift` colours and contrast, `LayoutTokens.swift`, `MotionTokens.swift`, `HandLine.swift`,
`BrandMarkGeometry.swift`, `GlyphLibrary.swift`, `HousePress.swift`, `DiscLabelLayout.swift`), all tested on Linux; SwiftUI mapping in
`App/Sources/Design/`; brand sources in `tools/brand/`. Principles (SPEC 4.1): calm before density, the vinyl is the heart, one disc, tactile,
measurable fluidity. **Idea: one groove, drawn by hand** — professional, never childish.

## The hand line
Every line we draw comes from one generator (`HandLine`): a centre line through a few control points (uniform Catmull-Rom, 8 samples per span) and a
width that grows linearly along its length. Three rules:
1. **Light start, firm end.** Icon strokes go from 1.25 to 2.05 pt on the 24 pt grid; the mark from 8.5 to 30 on its 1024 grid.
2. **A round shape never closes.** A circle is an arc of 335-342° whose radius shrinks 5-14 % along the way: a groove.
3. **A straight line has a hair of curve**: its midpoint is moved sideways by `0.22 · min(length / 14, 1)` pt (0.16 inside corners).
A line becomes one filled outline: per pair of samples a quad between the two half-widths, plus a disc at every sample (round joins and caps), all
wound the same way, filled non-zero. No stroke, no blur, no texture. A "blob" is a closed curve through `n` points at radius
`r · (1 + rough · (0.035 sin(2t + 1.1 + φ) + 0.022 sin(3t + 4 + φ) + 0.012 sin(5t + 2)))`.

## Brand
- **Mark "Solco e anello"** on a 1024 grid, y down, angles clockwise on screen from the east:
  - **Groove** (cream): eight half turns, outside in, counter-clockwise on screen. Half turn `k = 7…0` has radius `165 + 38k` and its centre at
    `(531, 512)` for odd `k`, `(493, 512)` for even `k`; it starts at the east for odd `k`, at the west for even `k`. The line starts at `(962, 512)`
    and ends at `(658, 512)`. Width 8.5 → 30.
  - **Ring** (terracotta): centre `(512, 512)`, radius 104 shrinking to 87.4 (−16 %), from −14° through −500° (it overlaps itself). Width 16 → 34.
  - **Dot** (terracotta): blob at `(511, 511)`, `r` 22, `φ` 1.0, `rough` 1.4, 8 points.
- Uses: app icon (the mark at 85 % on ink, the same in the light and in the dark appearance; tinted: greyscale on black), Home header (32 pt
  beside the wordmark), splash, brand disc of the empty queue. On a light ground: ink groove, terracotta ring. Clear space = the ring's radius; minimum 24 pt. Regenerate the icon with
  `powershell -File tools/brand/New-BrandAssets.ps1 -Png` (Edge headless, nothing installed); the script carries the same numbers.
- **Wordmark:** "Sonance" in Fraunces 500. **Motto:** "Let it spin." in **Sacramento** (OFL, `assets/fonts/`), English always, never drawn by hand.

## Colour (OKLCH, degrees; hex = sRGB after gamut mapping)
| Token | OKLCH | Hex | Role |
|---|---|---|---|
| ink | 0.19 0.012 50 | #18120F | background |
| surface | 0.24 0.014 50 | #251D19 | cards, the tab bar, wells |
| cream | 0.93 0.020 80 | #EFE7D9 | text primary, the groove of the mark |
| sand | 0.75 0.022 70 | #B7AC9F | text secondary, icons that are off |
| separator | 0.32 0.014 50 | #39312C | hairlines, outlines at rest |
| terracotta | 0.60 0.13 42 | #BF623D | the ring of the mark, the label of a light record |
| accent at rest | 0.70 0.12 45 | #DC855C | the accent when nothing plays |

- **One theme.** Background, surface, text and separator never change. `ThemePalette.accent` is **the accent of the record on the disc**; `onAccent`
  is ink. What takes the accent: glyphs that are on, the active tab and its underline, progress (bar, mini-vinyl arc), the outline of the card of
  what plays (accent at 30 % over separator), charts and rank numbers, the full heart, links. Text stays cream and sand.
- **House press** (`HousePress`, from the dominant colour of the cover found by `PaletteExtractor`):

| Cover | Record body | Accent |
|---|---|---|
| mostly near-white (`L` > 0.86, `C` < 0.05) | "latte" 0.909 0.025 83 (#E9E0CF), a light record | cream |
| mostly near-black or without colour (`L` < 0.22 or `C` < 0.015) | 0.214 0.010 53 (#1D1815) | 0.853 0.030 81 (#D9CDB9) |
| a colour | `L` clamped to 0.40-0.54, `C` to 0.035-0.085, the cover's hue | `L` 0.79, `C` ≤ 0.058, same hue |
| no cover, nothing playing | classic black as above | accent at rest |

- Contract, tested on Linux: text primary ≥ 7:1 on background; text primary, text secondary and **every accent the house press can give** (swept
  over 36 hues × chromas × lightnesses) ≥ 4.5:1 on background and surface, lifted if needed; onAccent ≥ 4.5:1 on accent.
- When the record changes, the accent cross-fades in 0.5 s. System colours only where the system draws. Liquid Glass stays off our components.

## Typography
| Role | Face | Size / weight | Dynamic Type |
|---|---|---|---|
| Wordmark, splash | Fraunces | 54 / 500 | fixed (artwork) |
| Motto | Sacramento | 54 on the splash | fixed (artwork) |
| Big number (Ascolti) | Fraunces | 60 / 400, tracking −1 | relative to `.largeTitle`, capped at XL |
| Screen title | Fraunces | 28-34 / 500 | relative to `.largeTitle` |
| Page title (album, artist, playlist) · section header | Fraunces | 26 / 500 · 22 / 500 | relative to `.title2` · `.title3` |
| Player: title | SF Pro Rounded | `.headline` (17 / 600) | native |
| Length that is left (Taglia) | Fraunces | 52 / 400, tracking −1 | relative to `.largeTitle`, capped at XL |
| Rank number (Ascolti) | Fraunces | 26 / 400 | relative to `.title2` |
| Body, rows, buttons, tab labels | SF Pro Rounded | system styles; tab label 10.5 / 600 | native (tab bar capped at XXXL) |
| Record label | Fraunces 600 | see The disc | fixed: decorative, hidden from VoiceOver |

Fraunces always with all four axes set (`BrandFont`: SOFT 100, WONK 0, opsz = size). Numbers in rows: SF Pro Rounded, monospaced digits.

## Layout
Spacing 4 · 8 · 12 · 16 · 20 · 24. Radii: covers have none (see Frames), control 14, tile 18 (a small card in a row of three), card 22, capsule = half the height. Touch targets ≥ 44 pt.
- **Page margin 16** (`PageMetrics.margin`), the same as the tab bar's: titles, search field, lists, cards and capsule share one left edge.
- **Inner pages** (`cardForm()`, `cardRows()`): cards in surface on ink with separator hairlines, never the system's grey. All the hairlines of a
  card start where its text does. The last line of a card, when it is a button as words, ends as far from the edge as the title begins (`endsCard()`).
- **A number and its unit never part**: `UnitText.glued` puts a no-break space beside every digit of a count, a time or a year.

## Lists
- **Nothing stays behind while a page scrolls.** Section titles are ordinary rows (`SectionTitle`, `SectionHeader`), never the header of a
  `Section`, which a plain list pins at the top.
- **Home:** the mark (32) and the wordmark stand at the top left of the bar, on the row of the two buttons, without glass; the search field under
  them. No other header.
- **A-Z index:** 22 pt right of the track rows, which leave the room for it from the start. On Home it comes in (`quick`) when the first letter
  reaches the top: it never stands beside the header. A letter brings its title to the top of the list.
  No system scroll bar beside it.
- **The row that plays:** three bars in the accent (round ends, 2.3 · 2.8 · 2.5 pt wide, a hair of curve) in place of the number or over the cover;
  they move while the music plays, rest when it is paused, behind another tab and with Reduce Motion. Title in the accent; behind the row a light of
  the accent at 13 % that fades before its edges.

## Buttons
- **The action of the page:** accent fill, ink text, height 48. One per page.
- **Every other button:** surface fill, a 1 pt line in the accent at 60 %, cream text; as wide as the page (48) or as its words inside a card (44).
- **Disabled, both:** surface fill, separator line, sand text. No opacity: the words stay readable.
- At large text a button grows with its words (8 above and below before the least height): they never reach the outline.
- The search field is the system's (`searchable`): its glass and its colour are not ours to set.

## Chips
**One choice out of a few that are always in sight** (`ChoiceChips`): Libreria's sections, the periods of Ascolti, the equalizer's preamp. Never the
system's segmented control. Capsules 8 apart, subheadline 600, 14 at the sides and 8 above and below the word, touch height 44, from the left
edge. Chosen = cream with ink text; the others = sand on one step above their ground (surface on the page, separator on a card). Disabled: sand,
only the chosen one keeps its ground. They hold words, so they stay geometric. The row scrolls only when it does not fit: four short names fit up to
the XL text. More choices than fit, or long names (the presets): a menu. In a form ("Modifica", "Taglia") nothing hides beyond the margin:
the chips break into two rows, then one under the other (`wraps`).

## Icons
**Every icon the app draws is a house glyph** (`GlyphLibrary`, 24 pt grid): one hand, one weight, one sign for one meaning. No SF Symbol in
`App/Sources` (`grep -rnE "systemImage|systemName" App/Sources` finds comments only).

| Family | Glyphs |
|---|---|
| Player | play, pausa, precedente, successivo, casuale, ripeti, ripeti uno, timer (a moon), timer attivo, uscita audio, testo (a balloon), coda, riproduci dopo, aggiungi a playlist, mi piace, piaciuto, togli mi piace, equalizzatore (three sliders), dissolvenza (two records that overlap), volume uniforme (four bars and the line they reach), analogico (a record and its arm) |
| Library | home, libreria, scopri, ascolti, album, artisti (a microphone), brano o file (a note), cartella, importa, inbox, archivio, suono (a loudspeaker and two waves), regola, foto, modifica, duplica, taglia (a line and the stroke that divides it) |
| Actions | più, meno, togli, annulla (a cross), elimina, condividi, ripristina, aggiorna, ordina, scegli da un menu, fatto o scelto, da scegliere (the empty ring), schermo intero, esci dallo schermo intero, altro |
| Notices | promemoria, firma valida, in scadenza, attenzione, da rivedere, senza rete, informazioni, cerca, da link, giù, avanti |

- **Fills.** Three glyphs are filled: play, the liked heart and the moon of a running timer. The last two are the line of the empty sign plus its
  own inside, never a second drawing. Everything else says "on" with its colour or its pill. "Altro" is three dots that grow. A sign that is
  struck out breaks its own line on both sides of the stroke.
- **Sizes.** 24 pt in bars, pills and round buttons; 22 beside a body text (`TextGlyph`, `Label(_:glyph:)`: it grows with the text style and its
  middle falls on the middle of the capital letters); 15 beside a caption (the badges of a row); 16 for the chevron at the end of a row. Player's
  transport: 36, play and pausa 40 in their circle. Empty pages 40-56, in sand.
- **A firmer hand** (`isFirm`, 0.5 pt more on the grid) for the active tab and beside a semibold text.
- **Where the system draws from an image** (menus, context menus, swipe actions, the buttons of a navigation bar) the same glyph is a template
  image (`GlyphImages`): `Label(_:menuGlyph:)`, `Button(_:menuGlyph:)`, `Label(_:barGlyph:)`. It takes the tint; the glyph of a
  destructive item of a menu is drawn in the red of its text, because a template keeps the accent there.
- **AirPlay:** the system's picker lies over our glyph with a clear tint: it takes the touch, opens the list and speaks to VoiceOver. Its circle
  is filled with the accent while the output is an AirPlay device (ADR 0068 #7).
- **Rows that open a page:** `DisclosureRow` in the label and `houseDisclosure()` on the link, instead of the list's own chevron.
- **What stays the system's:** the back button, the search field (lens, clear button), the tick of the chosen item in a menu, the handles and
  the red buttons of a list in edit mode, switches and sliders, the share sheet, the photo and file pickers, alerts, the keyboard, the status
  bar, the lock screen.
- A new glyph follows the three rules of the hand line and is added to the library with its test (inside the grid, finite, non-empty, as large
  as the others).

## Frames
**A cover sits in a square and an artist in a circle, both drawn by hand** (`HandFrames`, unit box; `HandSquare`, `HandCircle`, `HandCut` in the
app). The edge is felt more than seen: four corners a little different, sides with a hair of bow, a circle that is not a compass's.
- **Drift by size**, in parts of the side: square 0.018 up to 64 pt, 0.012 up to 200, 0.008 above; circle 0.018, 0.014, 0.010. Common corner
  radius 0.075, 0.058, 0.048. The outline touches the four sides of its box, so margins stay true, and keeps at least 97 % of the picture.
- **Three drawings of each**, chosen by the item (`HandFrames.variant(for:)`: a cover's file, an artist's name): a column is not one stamp repeated, and
  an album keeps its square on every page.
- **The line.** A cover has only a rim inside its edge (OKLCH 0.39 0.016 55, blended "lighten"): an edge light, closed, whose width breathes once
  around between 0.6 and 1.2 pt at every size, so no end shows as a chip. It shows on a dark cover and on a missing one, never on a light one. A circle's line is a groove: it never closes and grows along the way. A small circle has a sand line on its edge (0.6 → 1.25, 50 %); from 80 pt
  it runs around the circle (0.7 → 1.7, 60 %, from 2.8 to 1.6 pt away). No line around a cover: in a list it is noise.
- **Drawn once:** the frame is cut into the thumbnail off the main actor and cached with it; on screen it is a plain image, no mask.
- **The round buttons of the player** (play, the six modes) stand on the same circles, a fixed one each (play, timer and queue 0, shuffle and output 1, repeat
  and lyrics 2), 68 and 44 pt, on or off.
- **Stay geometric:** the disc and its label, the square of the lock screen, the frame that crops a chosen photo.

## Tab bar and mini-vinyl
- **Capsule**: surface fill, 1 pt separator outline, height 70, left margin 16, right edge 96 from the screen's right; bottom edge 8 pt inside the
  bottom safe area (never less than 12 from the screen's bottom). Four equal cells: glyph 24, label, and under the active one a hand line 18 pt
  long (width 1.6 → 2.8). Active = accent and a firmer hand (the lines of the glyph 0.5 pt wider, so it stands out with a cream accent too),
  others = sand. Cross-fade 0.18 s between tabs; all four pages stay alive.
- **The record's well**: a 70 pt circle (surface, separator outline) 10 pt right of the capsule, right margin 16, same centre line. Inside, the
  mini-vinyl at 54 pt; around it the progress as a hand arc (radius 32, width 2.0 → 3.2, from 12 o'clock, clockwise) in the accent. Tap, double
  tap and hold as before (ADR 0038, 10 pt slop of ADR 0060); the touch target is the whole well.
- Pages scroll under the bar; a gradient from clear to ink sits behind it: it starts 24 pt above the bar's top edge, is 90 % there and opaque
  8 pt lower, so nothing shows between the capsule and the well. Each page's content ends 24 pt above the bar: a row at rest is never dimmed.
- The flight to the player starts and ends in the well (ADR 0018, 0028: transforms and opacity only).

## Player (slice 10.5, ADR 0062)
- No menu. Title row: add to playlist (house glyph) · title (opens the album, for a guest the record) over artist (opens the artist page) ·
  heart. Both links are 44 pt high and answer a press with a fade only; with no destination they are plain text. A guest has neither side
  button; the title stays centred.
- Transport: previous · play · next, glyphs of 36 and 40 pt in 68 pt targets. No ±10 s, no speed.
- **Time line** (`ProgressLine`, slice 10.5): one hand line across the width that never moves, through five points at most 0.9 pt off the
  middle. What is left is a thread (1.25 → 2.05, white at 40 %: 3.8:1 on ink); what was heard is the same line gone over firmer (2.8 → 4.8,
  white). Only the cut and the knob move: the cut is a place in x, so the centre of the knob is exactly the time. Knob: a blob, `rough` 0.55,
  radius 6.2, 10 under the finger; it changes at once. The time bubble holds text: it stays a geometric capsule.
- Ground: the theme's ink. A black record keeps its edge by its rim light. Nothing changes on it with "Analogico" (ADR 0068).
- **Colour** (ADR 0068 #7): every icon of the player is in the accent of the record on the disc: "Riduci", "Suono", "Aggiungi a playlist", the empty
  heart, previous and next, the six pills, the two tools beside the small disc of the lyrics and the buttons over the full-screen words. Play and a mode that is on are a circle filled with
  the accent, their sign in `onAccent` (ink); so is the output pill while the music goes to an AirPlay device. Titles, times, the time line and the
  full-screen words stay white.
- **The sound** (slice 10.6f, ADR 0068): "Suono" at the right end of the top bar, 24 pt in a 44 pt target. A tap and it goes (opacity, scale 0.6)
  while the four signs come out of its place, the nearest first, 35 ms apart (inserted and removed, each with its own transition; 22 pt in 44 pt targets: equalizzatore, dissolvenza, volume uniforme,
  analogico; `standard`, opacity, scale 0.6 and an offset towards the door); the position of the track gives them its place. They go back in,
  the other way round, at a touch anywhere else, which goes no further, or after 6 s without a touch (never by themselves under VoiceOver:
  each sign has the action "Chiudi"). Off: white at 50 %. On: the accent and a firmer hand, grown with `emphasis` while one ring leaves, as the
  heart; off again it fades. Reduce Motion: cross-fades. Inert while a measurement runs; the door does not open with a hand on the disc or
  right after it lifted; the signs take the touch 0.3 s after the door's tap; no closing layer under VoiceOver. **While one of the four is
  on the loudspeaker is lit** as a mode that is on (a hand circle filled with the accent, the sign in `onAccent`), and VoiceOver says which.
- Brand label (no track): the motto straight under the mark, Sacramento at 0.32 of the label's radius, baseline at 0.71.
- Quick actions of the mini-vinyl: 8 pt above the bar, 8 pt from the sides of the screen.

## Covers of the automatic playlists (slice 10.5, ADR 0062 #10)
Each automatic playlist has one emblem in the hand line on a ground of its own (`PlaylistEmblemLibrary`, grid of 120). Strokes 2.6 → 4.7, at
least 18 of air on every side, cream (#EFE7D9) with exactly one warm part (OKLCH 0.80 0.10 65, #EBB077). Ground: one hue at four lightnesses
(gradient 0.33 → 0.24 from the top left, the lower stop at 0.8 of the chroma; fields 0.365, lines 0.38) and one large faint theme. The colours
are fixed: they do not follow the record. No text. Emblem and warm part reach 4.5:1 on every colour of their ground, by test. A new list needs
an idea and a hue of its own, and must read at 48 pt.

| Playlist | Emblem (warm part) | Ground | Hue / chroma | Top | Bottom |
|---|---|---|---|---|---|
| Ascoltati di recente | a record read as a clock (the last quarter) | petrol, grooves | 215 / 0.045 | #153B44 | #06232A |
| Più ascoltati | one groove gone over many times (the centre) | rust, grooves from a corner | 35 / 0.085 | #592214 | #391006 |
| Preferiti | the house heart as a groove (the inner turn) | wine, grooves from below | 10 / 0.075 | #55232C | #361119 |
| Dell'anno | one turn around the sun (the planet) | olive gold, twelve rays | 85 / 0.06 | #43330A | #2A1D01 |
| Artisti preferiti | a microphone (its foot) | plum, a stage light | 325 / 0.06 | #452A46 | #2B172C |
| Appena aggiunti | a record with a plus in its opening | green, spines on a shelf | 150 / 0.05 | #223D27 | #102515 |
| Mai ascoltati | a record, the arm still on its rest (the pivot) | night blue, a plain platter | 275 / 0.045 | #2E344D | #1A1E30 |

## Ascolti (the fourth tab, slice 10.4)
- One scroll, 12 between the cards. Top to bottom: title · period chips (7 giorni, Mese, Anno, Sempre) · "Hai ascoltato" ·
  "I più ascoltati" · "Disco dell'anno" · three tiles (Suono, Archivio, Informazioni).
- **Chips:** see "Chips". The statistics page uses the same ones and shares the period.
- **Hai ascoltato:** label 11 / 700, upper case, tracking 1.2, sand; the big number in cream (one line, shrinks to half at most); listens and different
  tracks in sand; the chart, 132 high here and 180 on the statistics page, under two lines: the highest bar (or the one under
  the finger) in sand, its time in cream. The digits roll to the new period (`standard`); with Reduce Motion
  they change at once.
- **The bars** are drawn by hand (`ListeningBarShape`), in the accent: a round, slightly uneven top and flanks that drift inwards by 1 pt at most, flat
  on the axis; seven drawings, one per place in the chart. **The height is exact:** the highest point is the value in every drawing. The hand grows with
  the bar's width: none up to 9 pt (the days of a month, 24 months: a plain half round top, as unevenness there looks like a fault), whole from
  22 pt (a week). Radius of the top: half the width when plain, 0.27 of it when whole, about 8 pt at most; a bar under 40 pt drifts less. Width: 0.6
  of the column up to 7 bars, 0.7 above, 36 pt fixed under 4. A zero is an empty place, without a mark: a mark would read as a few minutes. Grid and
  labels stay geometric.
- **I più ascoltati:** three rows of 52: rank number in the accent, cover 40 with radius 8, title and artist, listens at the right (under the artist at
  the accessibility sizes). "Mostra tutto" opens the statistics page.
- **Disco dell'anno:** the disc at 64, title, listens and hours; there from 10 listens in the year, whatever the period. Its card is the
  one way to its page: Statistics does not show it again.
- **Tiles:** radius 18, 10 apart, equal height, glyph 24 in the accent, name, one detail. Above the default text size they become three rows
  ("Equalizzatore" is wider than a third of the page), with a chevron; the glyph grows with the text. Informazioni says the days of the signature: orange in the last 3, red in the last one.
- **Statistics page:** the same cards: the three totals as rank numbers in cream with the chart, then one card per
  ranking with serif numbers in the accent, five rows and "Mostra tutto".
- **Nothing heard yet:** "0 min", «Metti un disco: qui comparirà quello che ascolti.» and a record at rest (84) at the right of the card. No chart, no
  ranking, no record of the year; the tiles as always. An empty period with older plays says «Nessun ascolto in questo periodo», without the disc.
- **Colours of the year's record:** each swatch is a small disc with its arc where the big one has it, so black records are told apart by place.

## Aggiungi da link (slice 10.6)
A sheet from the "Importa" menu in Home's bar (glyph "da link"), one inset list on ink, cards 12 apart.
- **Not linked:** the glyph at 44 in the accent, two centred sentences (what it is, in cream; when it works, in sand), then one card: token (hidden,
  "Incolla"), chat, "Collega". What is wrong stands under its own field: warning glyph 18 in the accent, words in cream, subheadline.
- **Linked:** a card with the address, "Incolla" and "Aggiungi"; then, when there is something to say, the connection, the last arrival (tick or
  warning, name without extension); then one card of requests, newest first; at the bottom "Scollega" in sand, without a ground, behind a question.
- **A request:** its state in body cream, one sentence of advice only when it helps, the address without scheme on one line cut in the
  middle; a cross at the right and a swipe take it away, but not while it enters the library. Only a failure has a sign (warning). "Riprova" as
  words in the accent, only where asking again can end differently.
- **The three steps** are three strokes of the pen, 36 long, 7 apart: gone over in the accent (1.6 → 2.8) up to the one that runs, a thread (1.25
  → 1.7, sand at 40 %) after it, "Passo 2 di 3" beside. The three stay whole while the file arrives and enters. Nothing moves by itself.
- Everything holds text, so everything but the glyphs and the strokes is geometric.

## Taglia (slice 10.6b, ADR 0064)
A sheet from the long press on a track. Top to bottom: cover 64, title and artist · the length that is left (Fraunces 52 / 400) and how much
shorter that is · the whole track · the two cuts as chips · the seconds around the chosen one · "Ascolta" (the action of the page) · "Togli il
silenzio" on a whole track, "Ripristina" on a cut one.
- **One line, twice** (`TrimWave`): it swings where there is sound and is straight where there is silence, level at every turn. What stays is in the
  accent, what goes is a dim thread (sand at 62 %, 0.72 of the width). Whole track: 108 high, a turn every 2.6 pt, 1.25 wide. Close: 132 high on
  surface, radius 22, 28 pt a second (a tenth is 2.8), 1.6 wide, a mark every second and the time every five.
- **A cut** (`TrimHandle`): a hand line across (1.4 → 2.6) and a blob under it: 7.5 cream when chosen, 6.2 sand when not, 10 under the finger, with
  the time in a capsule above. On the close strip it is a needle that stays still while the line runs under it, a tenth at a time.
- **The trial:** a white dot runs on both strips. The handles glide (0.35 s) when a button moves them, not with Reduce Motion.
- The strips keep their height at every text size; the page scrolls, never from a strip. Haptics: a tick on round seconds, close strip only.

## Cerca su YouTube (slice 10.6c, ADR 0065)
- **The row:** last in the library's search, on surface, radius 14: search glyph in the accent, the words in semibold, under them the searches left. Off (no
  accent, no chevron) when none is left, with the hour they come back.
- **The page:** YouTube's logo at the left (44 with its own clear space, 22 the mark), the count at the right: a hand ring of 20 that shortens, in the accent like
  the number for the last ten. Results: picture 120 x 67.5, whole, square corners, nothing on it; title in subheadline up to three lines; channel · length in sand; at the
  end the "two sheets" glyph in the accent, a tick for two seconds after the copy with "Link copiato" in place of the channel.
- An empty field shows the last five searches and "Togli la chiave". The key page is the one of "Aggiungi da link": glyph 44, two sentences, one card.
- The logo and the pictures are the only things of the app that are not ours: never recoloured, cut or framed.

## Titles and credits (slice 10.6d, ADR 0066)
- **Version:** after the title, " · Remix", in the secondary colour and the title's own size; never on the record's label. **Guests:** "A, B feat. C".
- **Producer:** in the player only, a second line under the artist, "prod. X", smaller, in the same faded white; the two lines are one target.
- **The form:** five chips for the version (a second tap takes it away); over the name of every artist after the first, a small menu with the role.
- **A proposal:** cover 56 in a hand frame, title, artist, album · year (iTunes: title and artist only), "Usa questa" in the accent.

## Television (Phase 11, ADR 0070)
The companion on the Fire TV is the player seen from the sofa: the same record, the same hand, one screen and nothing to touch. Drawn at
1920 x 1080 with 2 px for a point of the phone; nothing nearer than 96 px to the sides and 54 px to the top and bottom (5 %). The numbers
are those of the drawings and are checked again on the television.
- **Ground: the record's colour**, top to bottom. A coloured record: OKLCH 0.31 0.055 → 0.23 0.042 at the record's hue. A black one: 0.17 →
  0.13 (hue 53), almost ink. A light one: 0.86 0.028 83 → 0.80 0.03 80, and then the words are ink, the second colour ink at 66 % and the
  accent #5A4A3E: the one light screen of Sonance. Otherwise words are white, the second colour white at 70 %, the accent the record's.
- **Faces:** Fraunces for titles as on the phone; **Nunito** (OFL) for everything SF Pro Rounded sets on the phone, which cannot ship
  outside Apple's systems; Sacramento for the motto.
- **With words:** the record on the left (centre 500, 424; radius 316), title under it (Fraunces 500, 54, one line, ellipsis) and artist
  (Nunito 600, 32). The words on the right (x 1010-1824, y 146-910) as on the phone: Nunito 700, 52 on 1.2, 24 apart, nine lines around the
  sung one, which is whole; the others at 60 %; long lines wrap; the column fades over its first and last 17 %.
- **Words without times:** Nunito 600, 44, at 86 %, none lit; the text moves with the track.
- **Without words:** a larger record (centre 500, 474; radius 352) and nothing under it. On the right the title (Fraunces 500, 96, up to
  three lines, growing upwards), the artist (Nunito 700, 46), album and year (600, 32), and under them **the groove of the track** as one
  line (`TrimWave`: 150 px high at y 690, a turn every 2.6 pt): what was heard in the accent, the rest a thread at 40 %. The times stand
  under its two ends; there is no time line at the bottom.
- **Bottom:** the time line of the player (`ProgressLine`, y 966, from margin to margin), elapsed time on the left and what is left on the
  right (Nunito 600, 28, fixed-width digits), and in the middle the next track: the glyph "successivo" (34) in the accent, "Dopo", title,
  artist.
- **The signs of the sound** that are on, and only those: top right, 48 px, 30 apart, in the accent with the firmer hand.
- **Pause** (a call on the phone too): the record stops, the sung line stays lit, the glyph "pausa" and "In pausa" stand before the elapsed
  time. After five minutes the screen goes back to waiting: no still picture is left on a television.
- **A new track:** ground, record, titles and words cross-fade in 0.5 s (`colour`), with the crossfade of the sound.
- **The link is lost:** the sound stops, the words go to 35 %, and in place of the next track: the glyph "senza rete" and «Collegamento con
  il telefono perso. Riprovo…». Back within 30 s it goes on by itself; after that, waiting.
- **The remote:** a key brings previous, pause (or play) and next in place of the next track for 2 s, three hand circles of 50 px; the one
  pressed is filled with the accent.
- **Waiting:** ink; the brand record (radius 380) on the left, and on the right the wordmark (Fraunces 132), the motto (Sacramento 84, the
  accent at rest), «Apri Sonance sull'iPhone e tocca il segno del televisore nel lettore.» in sand.
- **On the phone:** one new glyph, "televisore": a screen that does not close (corners 3.6, 5.4 · 20.4, 5.2 · 20.5, 16.6 · 3.5, 16.7 ·
  3.6, 6.2) and its foot (8.2, 20.2 → 15.8, 20.2, bow 0.3, 1.5 → 2.05). It stands in the top bar of the player, right of "Riduci", only
  while a television with Sonance answers on the home network. Off: the accent on a faint circle. On: a hand circle filled with the accent,
  the sign in `onAccent`, as a mode that is on. One touch sends the sound there, another brings it back.

## Motion
| Token | Value | Use |
|---|---|---|
| `flight` | spring 0.28 s, bounce 0 (p95 ≤ 333 ms on device) | mini-vinyl ↔ player |
| `standard` | spring 0.35 s, bounce 0 | panels, sheets |
| `emphasis` | spring 0.45 s, bounce 0.15 | the heart filling, a sign of the sound going on |
| `quick` | ease-out 0.18 s | press states, tab cross-fade |
| `colour` | ease-in-out 0.5 s | the accent when the record changes |
| `splash` | 2.4 s: the thread falls 0.10-0.75 · the motto 0.75-1.30 · one pen draws the way up, the groove and the ring 1.30-2.20 · meanwhile the thread is pulled away 1.95-2.40, the wordmark fades in 2.00-2.40, the dot pops 2.10-2.35; then 0.25 s still and a 0.3 s fade | launch |

- **Heart** (slice 10.5): fills with `emphasis`, one ring leaves it like a groove, soft impact. Numbers roll, they do not jump
  (`rollsNumber`). Three bars move on the row that plays. The cover does not open into its album page: a zoom transition also brings a
  drag down that closes the page, against the scrolling of its list; to be tried on a device first.
- Animate transforms and opacity only; never bounds or texture renders during a flight. The splash never waits for loading; a tap skips it.
- **Reduce Motion:** flights and the splash become 0.2 s cross-fades (the splash shows its last frame), the tilt sheen rests, the disc does not spin
  on its own but still follows the finger 1:1. Direct response is never reduced.

## Haptics (`Haptics`, one place)
Open player: light impact · like: soft impact · a sign of the sound on or off: soft impact · scrub ticks: selection · hand down on the disc: none (the sound is the feedback).

## The disc
- **Hand on a paused disc** (ADR 0044): the record sounds under the hand; on release it coasts to a stop. Playback never starts by itself.
- **Pressing**: the house press above. A light record draws its grooves, patina and run-out darker than the body (ink at low alpha) instead of
  lighter; a black record keeps cream bands and a rim so it reads on the ink background.
- **Label** (`StandardDiscSkin`, `DiscLabelLayout`): radius 0.335 of the disc, its edge slightly uneven (a blob, `rough` ≤ 0.5: under 2 % of the
  radius; device check: it must read as a hand-cut label, not as a wobbling disc). Cover (or the mark) at 0.42 of the label radius. **Title** on the
  top arc: Fraunces 600, 0.21 of the label radius, as written, at most 150°. **Artist** on the bottom arc: 0.15, upper case, tracking 0.18 em, at
  most 150°. Ellipsis beyond. Nothing else: no side, no speed. Colours from `DiscLabelColors` (text AA by test); a light record has a terracotta
  label with cream text.
- **The "now" circle** (ADR 0058 #4): 0.7 pt, the accent (0.42 0.029 59, #5A4A3E, on a light record), drawn as a blob with `rough` 0.22 on 18 points
  and open by 1 % of its length. It does not spin with the record.
- **Tilt sheen** (I-08) as before. **Patina** (I-05): twice as bright since slice 10.6c, hairlines at 30-60 %, scuffs at 20-36 %, worn arcs at 4-7 %; same marks.

## Accessibility
AA contrast by test (above) · Dynamic Type on every text role but artwork, checked up to XL (ADR 0059) · Reduce Motion as above · VoiceOver: every
glyph button has a label, the selected tab has `.isSelected`, the well reads as the mini-player with its actions · UI in Italian only.
