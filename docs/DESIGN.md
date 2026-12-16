# Design system

Sonance's visual and motion language. Decisions: ADR 0024 (brief), 0025 (mark), 0026 (this system), 0027
(disc v1, mini-vinyl ring). Code: `src/SonanceCore/Sources/DesignTokens.swift` (colours, contrast),
`MotionTokens.swift`, `DiscLabelLayout.swift`, `TiltSheen.swift` (Linux tests); SwiftUI mapping in
`App/Sources/Design/` (`Theme.swift`, `BrandFont.swift`); brand sources in `tools/brand/`.
Principles from SPEC 4.1: calm before density, the vinyl is the heart, one disc, tactile, measurable fluidity.

## Brand
- **Mark "Risonanza":** terracotta label + spindle hole, five rings fading outward. App icon light / dark / tinted
  (`App/Resources/Assets.xcassets/AppIcon.appiconset`), home logo (mark + wordmark, no motto), splash (mark +
  wordmark + motto), default vinyl label. Sources and PNG 1x/2x/3x in `assets/brand/`; regenerate with
  `powershell -File tools/brand/New-BrandAssets.ps1 -Png` (Edge headless, nothing installed).
- **Clear space** around the mark = the label radius; minimum size 29 px (only label + inner rings read below 40).
- **Motto:** "Let it spin.", in English in every language (user decision 12-16, ADR 0037): on the splash and on the
  brand disc of the empty queue.

## Colour (OKLCH, degrees; hex = sRGB after gamut mapping)
| Brand token | OKLCH | Hex |
|---|---|---|
| espresso | 0.26 0.016 50 | #2B221D |
| ink | 0.19 0.012 50 | #18120F |
| cream | 0.945 0.018 80 | #F3ECE0 |
| terracotta | 0.60 0.13 42 | #BF623D |
| amber | 0.76 0.11 70 | #DEA45F |

**Roles per theme** (`ThemePalette`): background, surface, textPrimary, textSecondary, accent, onAccent, separator.

| Theme | Character | Background | Text | Accent | Notes |
|---|---|---|---|---|---|
| **Notte** (default) | warm dark | ink | cream 0.93 | terracotta 0.70 | text 15:1 |
| **Crema** | warm light | cream | espresso | terracotta 0.53 | text 13:1, accent 4.7:1 |
| **Aura** | dark, tinted by the cover | L 0.21, cover hue, C ≤ 0.05 | L 0.94 | cover accent, L 0.72-0.86 | lifted to AA; no colour → Notte |
| **Carbone** | neutral true black (OLED) | #000 | 0.95 grey | terracotta 0.70 | text 18:1 |

- Contract, tested on Linux: textPrimary ≥ 7:1 on background; textPrimary, textSecondary and accent ≥ 4.5:1 on
  background and surface; onAccent ≥ 4.5:1 on accent. Aura is swept over 36 hues × 4 chromas × 3 accents.
- **Pressing** (the disc colour) stays as in SPEC 7.2: `PaletteExtractor` (disc L 0.20-0.40, C ≤ 0.11; accents
  L 0.50-0.82, C ≤ 0.14). Aura reads the same `PressingPalette`, so disc, Aura and label always agree.
- System colours only where the system draws (alerts, share sheet). Liquid Glass stays off our own components
  (ADR 0004).

## Typography
- **Fraunces** (OFL, `assets/fonts/Fraunces-Variable.ttf`, axes opsz 9-144, wght, SOFT, WONK) for the brand voice
  only: SOFT 100, WONK 0, opsz = point size. The file's default instance is 9pt Black (wght 900, WONK 1), so
  code always sets all four axes (`BrandFont`). Bundled with `UIAppFonts`; `OFL.txt` ships beside it.
  **SF Pro Rounded** (system) for everything else.

| Role | Face | Size / weight | Dynamic Type |
|---|---|---|---|
| Wordmark, splash | Fraunces | 54-96 / 400 | fixed (artwork) |
| Screen title (Home, Libreria…) | Fraunces | 34 / 500 | relative to `.largeTitle` |
| Player title | Fraunces | 26 / 500 | relative to `.title2`, 2 lines max |
| Section header (content: Home, Libreria) | Fraunces | 22 / 500 | relative to `.title3` |
| Body, rows, buttons | SF Pro Rounded | system styles | native |
| Disc label ring (I-09) | Fraunces | 9.5-11 / 600, tracking +0.6 | fixed: decorative, hidden from VoiceOver |

- Settings form groups keep the system style (small header above grouped rows), not the Fraunces section header.
- Fraunces text never below 17 pt except the label ring; numbers in rows use SF Pro Rounded monospaced digits.

## Motion
| Token | Value | Use |
|---|---|---|
| `flight` | spring 0.28 s, bounce 0 (from 0.30 in 3.3; p95 ≤ 333 ms on device) | mini-vinyl ↔ player |
| `standard` | spring 0.35 s, bounce 0 | panels, sheets, tab indicator |
| `emphasis` | spring 0.45 s, bounce 0.15 | like heart, snap of the mini-vinyl |
| `quick` | ease-out 0.18 s | press states, small fades |
| `splash` | 1.8 s total: rings propagate once from the label (0.12 s stagger), wordmark fades in 0.4 s | launch |

- Animate transforms and opacity only; never bounds or texture renders during a flight (ADR 0018).
- The splash never waits for loading and is skipped by a tap or when data is ready.
- **Reduce Motion:** flights and the splash become 0.2 s cross-fades (built in 3.4 for the flight: the chrome
  fades over 0.2 s, the disc dips out in 0.1 s where it is and back in at the other end in 0.1 s; ADR 0028); tilt sheen (I-08) rests; the playing disc
  does not spin on its own (progress shows playback), but it still follows the finger 1:1. Direct response is
  never reduced.

## Haptics
Open player: light impact · mini-vinyl snap: soft impact · scrub ticks: selection · like: soft impact ·
hand down on the disc: none (the sound is the feedback). All respect the system Vibrations setting.

## Mini-vinyl
72 pt disc with a **progress ring** (chosen 12-06 from `docs/design/mini-vinyl-mockup.html`, ADR 0027): 3 pt
track in textPrimary at 22 %, progress arc in the theme accent, round cap, from 12 o'clock. The tonearm variant
was dropped (asymmetric in the left corners, little travel at 72 pt).

## The disc
- **Hand on a paused disc** (ADR 0026): the record sounds under the hand, like a real deck with the motor off;
  on release it coasts on slipmat friction to a stop. Playback never starts by itself; play is tap-tap or the
  play control. A flick spins it and it decays. Implemented with the product scratch (Phase 5); `DiscView` v1
  (3.3) must not block it.
- **Typographic label** (I-09, `StandardDiscSkin`): label radius 0.335 of the disc; cover (or the Risonanza mark)
  at 0.60 of the label radius; band in `DiscLabelColors` (pressing hue, L 0.89, text AA by test; classic black =
  cream / espresso / terracotta); title on the top arc, artist on the bottom arc (Fraunces 600 at 0.19 of the label
  radius, ~10 pt on the player disc, tracking 0.06 em, at most 120° per line, ellipsis beyond); "Lato A" up the
  left edge and "33⅓" down the right one (400, 0.78 of the size, at most 56° each), as on a printed label. Drawn once per pressing off the main thread; it rotates with the disc.
- **Tilt sheen** (I-08, `TiltSheenSource`): Core Motion gravity at 30 Hz → `TiltSheenFilter` (2 Hz low-pass; roll
  counter-rotates the highlight so it stays still in the room, faded out when the phone lies flat; pitch shifts
  it up to 0.12 radius against a baseline that adapts in a few seconds). Only the full player's disc, only
  while the app is active; Reduce Motion or the Labs switch = rest. One transform of a highlight layer 1.4×
  the disc inside a clipped host, eased toward the sensor pose every display frame (60 ms time constant): the
  sensor delivers ~17 Hz on the test iPhone, so raw samples moved the highlight in visible steps.

## Accessibility
AA contrast by test (above) · Dynamic Type on every text role but artwork · Reduce Motion as above · VoiceOver
baseline on the disc: label, value (position / duration), play/pause action · UI strings in Italian (source) and
English: `App/Resources/Localizable.xcstrings` (product strings; Labs, Diagnostics and signing stay Italian,
ADR 0028). Visual states are screenshotted by `StatesUITests` and inspected by the `qa-engineer`.
