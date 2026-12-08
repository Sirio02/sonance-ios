# Architecture

Map of the code as it is, with pointers to the ADRs that decided it. Not a spec: when this file and an ADR
disagree, the ADR wins (precedence in `CLAUDE.md`). Updated at slice 4.1 (2026-12-08).

## Build and targets
- `project.yml` (XcodeGen, never edit the `.xcodeproj`) → targets `Sonance` (app), `SonanceWidget` (static widget
  + Live Activity, ADR 0014), `SonanceTests`, `SonanceUITests`. iOS 26.0, Xcode 26.6 / Swift 6.3 (ADR 0002-0003).
- `src/Package.swift` = local package **SonanceKit** (ADR 0016). Pure modules build and test on Linux CI
  (ADR 0015); Apple-only modules are added to the package only on Apple platforms.
- Strings: Italian source (`developmentLanguage: it`), English in `App/Resources/Localizable.xcstrings` (ADR 0028).
- CI: `.github/workflows/ci.yml` (Linux tests, C2 codegen gate, privacy gate, app tests, UI smoke + state
  screenshots `StatesUITests` on dispatch, inspected by the `qa-engineer` agent),
  `build-ipa.yml` (unsigned IPA; build number = run number). ADR 0023, budget in `reports/ci-budget.md`.

## Modules

| Module | Platform | Role | Depends on |
|---|---|---|---|
| `SonanceCore` | pure, Linux | platter physics, touch → rotation, gestures, mini-vinyl layout, palette, design tokens + contrast, tag parsers, ReplayGain, library helpers (`SearchKey`, `RecognitionState`, `FTSQuery`, `PaletteCodec`) | none (libm only) |
| `SonanceDSP` | pure, Linux | render-thread kernel, variable-rate reader, command ring, state mailbox, latency histograms | Core |
| `SonanceDiagnostics` | pure, Linux | log ring, unclean-exit marker, persistence sentinels, signing countdown | none |
| `SonanceData` | pure, Linux | SQLite wrapper, migrator, engine probe (ADR 0029); library schema + `LibraryStore` actor (one writer, FTS5 search, keyset paging); import queue (migration 2: `import_batch`, `import_item`, `track.partial_key`), Inbox, compilation grouping | `CSQLite`, Core |
| `SonanceFixtures` | pure, Linux, tests only | synthetic WAV/FLAC/MP3/M4A/PNG writers with invented tags | Core |
| `SonanceAudio` | Apple | `AVAudioEngine` graph, decoder, route/IO, system tag readers | DSP, Core |
| `App/` | iOS | SwiftUI shell, vinyl views, Diagnostics UI, Settings, spike labs | all of the above |
| `Widget/`, `Shared/` | iOS | widget + Live Activity, values shared without an App Group (ADR 0014) | — |

Planned (ADR 0012, created by their first user): `SonanceServices` (recognition providers, queue, artwork) in
Phase 4; `SonanceData` grows recognition caches (4.3).

## Audio path (ADR 0008, 0016, rules in `.claude/rules/audio.md`)
```
UI thread                     render thread (AVAudioSourceNode)                 decoder thread
ScratchController ──ring──▶ ScratchKernel: PlatterModel → VariableRateReader ◀── FeedExchange ◀── PCMFeeder
        ▲                         │                                                (AVAudioFile → PCM slots)
        └──── PlatterStateMailbox ◀┘ → 10-band EQ (bypassed when flat) → main mixer → output
```
- The kernel is **always** in the path: at rate 1 it copies samples bit-exactly (true bypass, SPEC 4.1 #8).
- The render block touches only `RenderState` (preallocated, no locks, no allocation); C2 checks the generated
  code on every push (ADR 0023). Clock master = frames rendered by the kernel. Gapless = one timeline.
- Future effects go into `AudioEffectSlot` between kernel and EQ (Phase 5, ADR 0012).

## Disc and shell (ADR 0017, 0018)
- **One disc:** `DiscModel` (cover, pressing, angle, speed) feeds `DiscView`, shared by the scratch view,
  the mini-vinyl and the flying disc. Transitions are transforms of the same object, never a screen change.
- Root = SwiftUI `ZStack`: 4 tabs + own tab bar (`SonanceTabBar`), player layer (`VinylScreen`), and the
  `MiniVinylOverlay` on top. Tap = open, double tap = play/pause.
- Touch: `ScratchTouchView` (UIView, coalesced touches, no predicted) → `DiscTouchTracker` +
  `ScratchGestureInterpreter` + `TapClassifier` (Core) → `ScratchController`. Gesture zones with a gap.
- Pressing: `PaletteExtractor` (Core, deterministic) → `PressingPalette` (OKLCH) → `DiscSkin` (ADR 0012;
  v1 `StandardDiscSkin` = `DiscArtwork` grooves + `DiscLabelRenderer` I-09 label) → one texture per pressing.
- `DiscView` (display disc: mini-vinyl, flying disc) and `ScratchTouchView` (player) share `DiscLayers`; the
  player's highlight follows `TiltSheenSource` (I-08).

## Data and services
- Tags: AVFoundation first, own parsers as fallback and only reader for WAV INFO (ADR 0019).
- Recognition (Phase 4): name + duration on MusicBrainz, iTunes as witness, Inbox below threshold (ADR 0021);
  every web source listed in `docs/DATA_SOURCES.md` first. Probes in `tools/api-probe/` (PowerShell).
- Storage: library in Application Support, audio excluded from backups (ADR 0022, Proposed until C4).
- Database: system SQLite through `src/CSQLite`, own wrapper in `SonanceData`, WAL, FTS5, migrations keyed by
  `user_version` (ADR 0029). Linux CI installs `libsqlite3-dev` (the image lacks the headers).
- Library DB: `Application Support/Library/sonance.sqlite`, opened at launch off the main actor by
  `App/Sources/Library/LibraryHost` (Diagnostics line "Libreria"). Schema v1: `artist`, `album`, `track`
  (`content_hash` unique = dedup key and stored file name), `track_artist` (primary/featured, ordered),
  `track_search` (FTS5, `unicode61 remove_diacritics 2`, prefix 2/3) kept in sync by the store in the same
  transaction. Keys for dedup/sort from `SearchKey` (NFC, case and diacritic folding).
- Import (ADR 0030): `App/Sources/Import/`. Sources (`ImportSource`: folder/SMB share with a bookmark, picked
  files, an opened/shared URL, the `Documents/` inbox filled by iTunes File Sharing) are listed into an
  `import_batch` of `import_item`s; one serial `Importer` actor drains the queue off the main actor: probe (size +
  partial key) → dedup (full SHA-256 confirms) → hashed copy in `Staging/` → decoder validation → tags + cover →
  move to `Audio/<sha256>.<ext>` → track + item done in one transaction → album palette. Rejected files go to the
  Inbox with a reason; storage/database errors stop the batch as `.failed` (retried once per batch and
  foreground). Resumable after a kill (`start()`), paused in the background (`ImportCoordinator`, background
  task). Progress is a coalesced `AsyncStream<ImportProgress>` with counts only. UI: `App/Sources/ImportUI/`
  (Importa menu, progress/summary/failed cards, Inbox list).

## Diagnostics (SPEC 16.1)
`DiagnosticsCenter` (exit marker, sentinels), `DiagnosticsHUD` (frame time, IO buffer, render-callback
histograms), `DiagLog` (`Documents/Logs`), `DiagnosticsReport` (shareable text, no personal data), MetricKit
crash payloads. Measurements for SPEC 12/19 come from here.

## Spike code still in the app
`App/Sources/Spike/*`, `Vinyl/VinylLab.swift`, `VinylDials.swift`, `Shell/ShellLab.swift` are reachable only from
Impostazioni → Avanzate → Laboratori. They are replaced by product code as each phase lands; `DiscView` v1 with
`DiscSkin` (3.3) is the first product version of the disc (the player screen around it is still the spike).
Since 4.2 shared files go to the import pipeline, so `TagLab` gets no input (kept as a record, retired in Phase 5).

## Design system and brand (ADR 0024-0026, `docs/DESIGN.md`)
Tokens (OKLCH colours, four themes, WCAG contrast) in `SonanceCore/DesignTokens.swift`, motion in
`MotionTokens.swift`; `App/Sources/Design/` maps them to SwiftUI (`ThemeStore` + `\.theme` environment, chosen in
Impostazioni → Aspetto) and holds `BrandFont` (Fraunces). Brand sources and PNG exports in `assets/brand/`,
Fraunces in `assets/fonts/` (bundled), app icon in `App/Resources/Assets.xcassets`.

## Tools
`tools/ci/` (privacy gate `Test-PersonalData.ps1`, codegen gate, CI budget), `tools/api-probe/`, `tools/brand/`
(brand generator, Edge headless SVG → PNG). Scripts are PowerShell, LF endings.
