# Architecture

Map of the code as it is, with pointers to the ADRs that decided it. Not a spec: when this file and an ADR
disagree, the ADR wins (precedence in `CLAUDE.md`). Updated after slice 4.4 and the 12-09 review.

## Build and targets
- `project.yml` (XcodeGen, never edit the `.xcodeproj`) → targets `Sonance` (app; no extension, no
  entitlements, ADR 0054), `SonanceTests`, `SonanceUITests`. iOS 26.0, Xcode 26.6 / Swift 6.3 (ADR 0002-0003).
- `src/Package.swift` = local package **SonanceKit** (ADR 0016). Pure modules build and test on Linux CI
  (ADR 0015); Apple-only modules are added to the package only on Apple platforms.
- Strings: Italian source (`developmentLanguage: it`), English in `App/Resources/Localizable.xcstrings` (ADR 0028).
- CI: `.github/workflows/ci.yml` (Linux and macOS package tests, C2 codegen gate, privacy gate, app tests, UI smoke + state
  screenshots `StatesUITests` on dispatch, inspected by the `qa-engineer` agent),
  `build-ipa.yml` (unsigned IPA; build number = run number). ADR 0023, budget in `reports/ci-budget.md`.

## Modules

| Module | Platform | Role | Depends on |
|---|---|---|---|
| `SonanceCore` | pure, Linux | platter physics, touch → rotation, gestures, mini-vinyl layout, palette, design tokens + contrast, tag parsers, ReplayGain, library helpers (`SearchKey`, `RecognitionState`, `FTSQuery`, `PaletteCodec`); disc pressing source (`PressingResolver`, `PressingMode`, `PressingTint`, ADR 0037); playback queue (`PlaybackQueue`, `QueueSnapshot`, ADR 0036); recognition (`NameFold`, `NameParser`, `RecognitionScorer`, ADR 0031); `Discover/` (ADR 0051) | none (libm only) |
| `SonanceDSP` | pure, Linux | render-thread kernel, variable-rate reader, crossfade geometry and deck, output stage (10-band equalizer, peak limiter; ADR 0040), command ring, state mailbox, latency histograms | Core |
| `SonanceDiagnostics` | pure, Linux | log ring, unclean-exit marker, persistence sentinels, signing countdown | none |
| `SonanceData` | pure, Linux | SQLite wrapper, migrator, engine probe (ADR 0029); library schema + `LibraryStore` actor (one writer, FTS5 search, keyset paging; files by area: core, `+Browse`, `+Write`, `+Statements`, `+Import`, `+Recognition`); import queue (migration 2: `import_batch`, `import_item`, `track.partial_key`), Inbox, compilation grouping; recognition (migration 3: `metadata_cache`, `recognition_candidate`, `name_alias`, `track.source_folder`/`rec_attempts`/`rec_next_at`, `album.cover_file`); browsing (migration 4: `track.artist_key`; album/artist reads, ADR 0032) | `CSQLite`, Core |
| `SonanceServices` | pure, Linux | HTTP transport, per-host `ProviderQueue` (spacing, Retry-After, back-off, User-Agent), MusicBrainz / iTunes / Cover Art Archive providers, `AlbumCatalogProvider` (album editions) and `ArtistImageProvider` (artist photos, ADR 0045), `RecognitionEngine`, `RecognitionRules` (per-track retry delay, version text) (ADR 0031), `DiscoverProvider` (ADR 0051) | Core |
| `SonanceFixtures` | pure, Linux, tests only | synthetic WAV/FLAC/MP3/M4A/PNG writers with invented tags | Core |
| `SonanceAudio` | Apple | `AVAudioEngine` graph, decoder, route/IO, system tag readers; extendable track window with `onTrackChange` / `onQueueEnd` (ADR 0036) | DSP, Core |
| `App/` | iOS | SwiftUI shell, vinyl views, player and queue (`App/Sources/Player`), library UI (Home, Libreria, search), import, recognition, Diagnostics UI, Settings, labs | all of the above |


## Audio path (ADR 0008, 0016, rules in `.claude/rules/audio.md`)
```
UI thread                     render thread (AVAudioSourceNode)                 decoder thread
ScratchController ──ring──▶ ScratchKernel: PlatterModel → VariableRateReader ◀── FeedExchange ◀── PCMFeeder
        ▲                         │                                                (AVAudioFile → PCM slots)
        └──── PlatterStateMailbox ◀┘ → OutputStage (EQ → limiter) → gate → main mixer → output
```
- The kernel is **always** in the path: at rate 1 it copies samples bit-exactly (true bypass, SPEC 4.1 #8).
- The render block touches only `RenderState` (preallocated, no locks, no allocation); C2 checks the generated
  code on every push (ADR 0023). Clock master = frames rendered by the kernel. Gapless = one timeline.
- **Equalizer and limiter (slice 5.3b, ADR 0040):** both ours, in the render block; out of the path (bit-identical)
  when the EQ is flat and no fade runs. `EqualizerExchange` carries coefficients computed on the main thread (the last
  one wins, 20 ms fade). `PlaybackEngine.setEQ`; the app side is `EqualizerModel` (presets, custom curve, preamp:
  automatic = the peak of the whole curve), Impostazioni → Suono and the player's ⋯ menu.
- **Crossfade (slice 5.3b, ADR 0040):** a second voice of the same kernel, read at a position tied to the platter;
  `CrossfadeDeck` (render thread) remembers the armed fade and how the track was entered; the track changes in the
  middle. `PlaybackEngine.setCrossfade(seconds:)`, stored in `sound.crossfadeSeconds`. The disc's angle goes on over the
  change (`DiscRotation`, Core). Details: `platter-dsp.md` 14.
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
- **Disc of the track (slice 5.1, ADR 0037):** `PlayerModel.onDiscTracks` → `DiscModel.setTrack` (current;
  nil = empty queue = brand disc) and `prepare` (next, rendered ahead at utility priority into the 4-texture
  cache). `PressingResolver` (Core) picks the source from the mode (`PressingMode`, Impostazioni → Giradischi,
  `disc.pressingMode`) and the track (`DiscTrack`: cover file, album palette); `DiscArtwork.render` decodes the
  cover through `CoverImage` (the one ImageIO cover decode, also for list thumbnails and the palette computed at a
  first play) off main. A content change cross-fades the layer (`CATransition` 0.4 s; none with Reduce Motion).
  Laboratory fixtures only via `setLabFixture` (Taratura). `SplashHost`/`SplashView` (cold launch, tap to skip,
  `-skipSplash YES` in UI tests) sit on top of `ShellRoot`.
- **Product mini-vinyl (slices 5.2-5.2b, ADR 0038):** placement is pure in Core (`MiniVinylLayout` +
  `MiniVinylPlacement`: sizes S/M/L, parking, `listEndMargin`; `MiniVinylQuickActions`: arc, hit test and the
  `MiniVinylPress` machine for tap / double tap / move / hold-slide-release; `TrackSwipeClassifier`). `ShellModel`
  owns size / style / parked edge (`shell.mini.*`), the reserved bands (148 pt under the top inset, 80 pt above the
  tab bar) and the fling translucency. Every scroll view under the shell uses `.miniVinylClearance()`
  (`Shell/MiniVinylClearance.swift`): one fixed end space from `\.miniVinylListMargin` (size and style only, so
  moving the disc moves nothing) and the scroll report (any scrolling / fling). `ClassicMiniBar` (Barra classica,
  ⏮ ⏯ ⏭) sits above the tab bar and is the flight's collapsed end. The player is prewarmed behind the splash;
  `ShellLab` paces launch / transition / drag / scroll / idle apart (record v2) and logs one line per drag session.

## Data and services
- Tags: AVFoundation first, own parsers fill the gaps and are the only reader for WAV INFO (ADR 0019) and for the
  MusicBrainz recording / release-group IDs and the ISRC (Picard names, `MusicIdentifiers`, ADR 0034 #3).
- Recognition (Phase 4): name + duration on MusicBrainz, iTunes as witness, Inbox below threshold (ADR 0021);
  every web source listed in `docs/DATA_SOURCES.md` first. Probes in `tools/api-probe/` (PowerShell).
- Storage: library in Application Support, audio excluded from backups (ADR 0022, Accepted 12-11, C4 closed).
- Database: system SQLite through `src/CSQLite`, own wrapper in `SonanceData`, WAL, FTS5, migrations keyed by
  `user_version` (ADR 0029). Linux CI installs `libsqlite3-dev` (the image lacks the headers).
- Library DB: `Application Support/Library/sonance.sqlite`, opened at launch off the main actor by
  `App/Sources/Library/LibraryHost` (Diagnostics line "Libreria"). Schema v1: `artist`, `album`, `track`
  (`content_hash` unique = dedup key and stored file name), `track_artist` (primary/featured, ordered),
  `track_search` (FTS5, `unicode61 remove_diacritics 2`, prefix 2/3) kept in sync by the store in the same
  transaction. Keys for dedup/sort from `SearchKey` (NFC, case and diacritic folding).
- Import (ADR 0030): `App/Sources/Import/`. Sources (`ImportSource`: folder/SMB share with a bookmark, picked
  files, an opened/shared URL, the `Documents/` inbox filled by iTunes File Sharing) are listed into an
  `import_batch` of `import_item`s; one serial `Importer` actor (`Importer.swift` + `+Drain`, `+Item`) drains the queue off the main actor: probe (size +
  partial key) → dedup (full SHA-256 confirms) → hashed copy in `Staging/` → decoder validation → tags + cover →
  move to `Audio/<sha256>.<ext>` → track + item done in one transaction → album palette. Rejected files go to the
  Inbox with a reason; storage/database errors stop the batch as `.failed` (retried once per batch and
  foreground). Resumable after a kill (`start()`), paused in the background (`ImportCoordinator`, background
  task). Progress is a coalesced `AsyncStream<ImportProgress>` with counts only. UI: `App/Sources/ImportUI/`
  (Importa menu, progress/summary/failed cards, Inbox list).
- Recognition (ADR 0021, 0031): `App/Sources/Recognition/`. One serial `Recognizer` actor drains `pending` tracks
  (oldest first, due by `rec_next_at`): file name → `NameParser` → alias ("ricorda questa scelta") or
  `RecognitionEngine` (MusicBrainz split-free + fielded, iTunes witness) through one `ProviderQueue` → verdict and
  candidates stored in one transaction, never over a user's confirmation (`applyRecognitionIfPending`). A busy or
  offline answer pauses the whole drain (busy 20 s, offline 1 min, doubling to 30 min; ADR 0034 #7); a track deferred 8 times goes to review. Accepted MusicBrainz
  matches fetch the Cover Art Archive front cover into `Covers/` (excluded from backup) and the album palette.
  Provider answers are cached in `metadata_cache` by URL hash (`StoreResponseCache`). `RecognitionCoordinator`
  (@MainActor) starts it with the library, kicks it after each import batch and at foreground, stops it in the
  background, and holds the review actions; switches in `RecognitionSettings`. It publishes a
  `RecognitionActivity` (running N of M, paused until, background, disabled) and the average seconds per track for
  the Home card `ImportUI/RecognitionStatusCard` ("Riprova ora" never before a provider's Retry-After). Aliases are
  keyed by `ParsedName.aliasKey` (whole version bracket kept), with `legacyAliasKey` for choices saved before 4.5b. UI: `App/Sources/ReviewUI/`
  ("Da rivedere" list and detail), Settings "Metadati online".
  Slice 4.5c (ADR 0034): a MusicBrainz match confirmed in review or applied from an alias fetches its cover too; a
  run that leaves only deferred tracks wakes up at the earliest `rec_next_at` (`nextRecognitionDue`, card state
  "waiting"); after the pending tracks the same run enriches `tagged` tracks without album or cover, once each
  (`track.enriched_at`, schema v5): album release group known → cover only, else `EnrichmentEngine` (Services:
  `rid:` trusted, else `isrc:` + fielded scored, automatic accept only) and `EnrichmentRules.release` (the tag album
  must match a release); `LibraryStore.applyEnrichment` fills only what is missing, never the tag title/artists.
  Slice 4.5d (ADR 0034 #7-8): queue retries 503 shedding within a budget, «providers» log line; a catalog title's
  «(feat. …)» guests become featured credits when a match is applied (`GuestBracket`, Core).
- Library UI (ADR 0032): `App/Sources/LibraryUI/`. `TrackListModel` pages the store into light `TrackRow`s
  (200, then 2,000 per page off the main actor) for Home's track list (sorts title/artist/recent, A–Z index,
  VoiceOver rotor); `BrowseModel` loads albums and artists; all read through `LibraryData` (store, or the invented
  `LibraryDemo` with `-library.demo 1|empty`). `LibraryHost.revision` bumps on every library change (recognition
  bumps coalesced to one per 5 s) and visible models reload. `LibraryTab` (Brani | Album | Artisti | Playlist),
  album/artist pages (`LibraryDetail`), search (`SearchModel` + `SearchResultsView` in `SearchView.swift`: FTS5
  tracks + folded album/artist keys, 150 ms debounce). Shared pieces: `PlayableTrackButton` (tap-to-play rows),
  `LibraryErrorView`, `libraryList(identifier:)`, `Design/CardStyle.swift` (cards and their button).
  `CoverThumbnail`: ImageIO decode at display size off the main actor (`Library/ImageDownsampling.swift`, shared
  with the import's cover code), `NSCache` ~24 MB, blank pressed disc when
  there is no cover; embedded covers saved at import in `Covers/`. A tap plays through `PlayerModel` (below).
- Player and queue (ADR 0036): `App/Sources/Player/`. `PlayerModel` (@MainActor, `.shared`) owns the pure
  `PlaybackQueue` (SonanceCore `Playback/`: play order, repeat, shuffle with artist spread, play next, snapshot) and
  the `PlaybackEngine`, which gets a 3-entry window extended at each gapless crossing (`onTrackChange` →
  `setUpcoming`); rows from the tapped list or `LibraryStore.tracks(ids:)`; queue saved as `Library/queue.json`
  (`QueueStorage`). The engine is built off the main actor right after the launch and takes the restored entry, paused
  (`warmUp`, ADR 0042); a load opens the current file first, the next two follow. `PlayerModel+System` = Now Playing, remote commands, session notifications. UI:
  `PlayerTitleBand`, `PlayerProgress` (scrub), `PlayerTransport` (`PlayerControls.swift`) and `QueueSheet`, placed
  by `VinylScreen` around the disc.
- Ratings, lock screen, sleep timer (slice 5.3a, ADR 0039): `Library/TrackRatings.swift` holds the liked / disliked ID
  sets (store: `LibraryStore+Ratings`, migration 6), read by small views (`LibraryUI/RatingViews.swift`) and by the
  shuffle (`PlaybackQueue.setShuffle(_:disliked:)`, weight 0.25). `Player/NowPlayingArtwork.swift` makes the lock-screen
  image off main; `LockScreenButtons` chooses tracks or ±10 s. `SleepTimer` (Core, pure) + `Player/SleepTimerModel`
  (clock, waiting) + `SleepTimerSheet`: the fade is `PlaybackEngine.outputVolume` (main mixer), the stop
  `pauseAtOnce()`; "Fine del brano" gives the engine no following track.
- Backup and restore (ADR 0033): `App/Sources/Backup/`. `BackupEngine` exports into a picked folder
  `Sonance backup <date>/` (`LibraryStore.snapshot(to:)` = `VACUUM INTO` in `Staging/`, then `library.sqlite`,
  `Covers/`, optional `Audio/`, whitelisted `settings.json`, `manifest.json` last; pure types `BackupManifest`,
  `BackupValidator`, `RestorePlanner`, `BackupNaming` in SonanceCore). Restore stages into `Library/Restore/`
  (`ready` last); `RestoreGate` keeps import and recognition closed while it exists; `RestoreApplier` applies it
  at the next launch before the store opens (settings first in `SonanceApp.init`, audio moved or replaced by size,
  covers, database swapped with `replaceItemAt`). `BackupCoordinator` (@MainActor) drives it; UI in
  `Settings/BackupView.swift`. Import skips `Sonance backup*` folders at any depth and relinks a missing audio file.
- Real corpus (SPEC 19 #5, ADR 0031 #3): `NameParserEvaluation` and `RecognitionPrecision` (SonanceCore, shared
  with the synthetic corpus test) run on the device over `Documents/sonance-corpus.tsv` and
  `LibraryStore.recognitionAudit()` (`Diagnostics/RealCorpusAudit.swift`, `Settings/RealCorpusView.swift`); the
  report carries counts only, failing names stay on screen or go out through an explicit share.

## Player menu and IO buffer (slice 5.5, ADR 0043)
- `Player/PlayerTrackMenu.swift`: the current track's items in the player's menu. "Vai all'album / all'artista" goes
  `VinylScreenHooks.onShowInLibrary` → `ShellModel.showInLibrary` → `requestedDestination`, which `LibraryTab` turns into
  its navigation path before the player closes. Library pages are pushed by value (`LibraryDestination`), one
  `libraryDestinations()` per stack.
- `TrackInfoSheet`, `SharedTrackFile` (a temporary copy named "Artist - Title", deleted when the share ends),
  `TrackFileText` (SonanceCore, pure). `RoutePickerButton` = the system's output picker in the transport row.
- `LibraryHost.onChange` → `PlayerModel.libraryChanged`: the rows of the engine window are read again after a recognition or
  a correction, the rest when their turn comes.
- The IO buffer belongs to `PlayerModel` (`foregroundIOBuffer`, `IOBufferPolicy`): short in front, the system's in the
  background.

## Hand on a paused record (slice 5.6, ADR 0044)
- `ScratchTouchView.wakeForHand` → `PlaybackEngine.handDown` (starts the engine, motor off, gate closed) → `handEngaged`
  (gate open) → `handUp` (rest, gate closed, engine off after 5 s). `takesHand` says whether commands reach the sound;
  `isPlaying` stays false. `handStopped` ends it at once (background, headphones unplugged).
- `BackgroundLoad` (SonanceDiagnostics, pure): callbacks per second while playing in the background, in log and report.

## Album tracklist and confirmations (slices 6.0-6.1, ADR 0045, 0035)
- `AlbumDetailView` reads `LibraryData.albumPage`: the owned tracks, the stored edition (`LibraryStore+Tracklist`,
  migration 8) and `AlbumTracklist.match` (Core, pure) give an `AlbumPage` with the missing tracks in their place.
  `AlbumPage.tracks` holds the owned ones only: it is all that "Riproduci" and a tap can play.
- When `AlbumTracklist.needsLookup` says so, the page's own task asks `AlbumCatalog` -> `AlbumCatalogProvider`, through
  the recognizer's `ProviderQueue` at visible priority. Leaving the page cancels it. Misses are stored; busy, offline
  and odd answers are not.
- `track.confirmed_by` (migration 7): how a "Da rivedere" track was confirmed. Counts in the Diagnostics line and in the
  real-corpus report (end to end, ADR 0035 #5b).

## Artist photos (slice 6.2, ADR 0045)
- `ArtistDetailView` asks `ArtistCatalog` (same queue as the recognizer) for the photo of the open artist:
  `ArtistImageProvider` goes MusicBrainz -> Wikidata -> Commons, starting from recognized recordings and albums
  (`LibraryStore.artistEvidence`). `ArtistImageRules` (Core, pure) says when to ask.
- Answer in `artist_image` (migration 9), file in `Library/Artists/artist-*.jpg`: a cache, in no backup, pruned at
  launch. `CoverImage` decodes it like a cover (by the prefix); `ArtistAvatar` shows it, or the monogram.

- The user's own photo (ADR 0045 #7): `ArtistPhotoMenu` (picker, framing with `PhotoCrop` from Core) ->
  `ArtistCatalog.choose` -> `Library/Covers/own-artist-*.jpg` and `artist_photo_choice` (migration 11).

## Editing a track (slice 6.6, ADR 0047)
- Data: `LibraryStore+Correction` (`correctTrack`, `TrackCorrection`): one transaction, any track. App:
  `LibraryUI/TrackEditSheet.swift` (`TrackDraft` is the form's pure state). Lists open it through `TrackEditor` and one sheet
  at the root, the player through `PlayerTrackActions`; `RecognitionCoordinator.correct` saves and remembers the choice.

## Listening history and playlists (slices 7.0-7.2, ADR 0048)
- `ListenMeter` (Core, pure) turns playing time into a listen or a skip; `Player/ListenRecorder` follows the queue entry of
  `PlayerModel` and stores it (`play_event`, migration 13, `LibraryStore+Plays`). Self-test and demo never count.
- `AutoPlaylistRules` (Core, pure): the seven automatic lists, computed from facts and events at every read, never stored.
- Manual playlists: `playlist`, `playlist_item` (migration 14), `LibraryStore+Playlists`. Own covers are files of
  `Library/Covers/playlist-*.jpg`: in the backup, spared by the launch clean-up (`playlistCoverFiles()`).
- App: `Playlists/PlaylistLibrary` is the only door for edits; its `revision` reloads the playlist pages without touching the
  track lists. `PlaylistDemo` stands in for the store in UI tests. The photo picker and crop (`PhotoPickFlow`) are shared
  with the artist's photo.

## Lyrics and karaoke (slices 6.3-6.5, ADR 0046)
- Core (pure): `LRCParser`, `LyricsTimeline` (active line, seek), `LyricsRules`, `HeardPosition`,
  `RecordingKind` (live, remix: one reading for search and store), `LyricsSong`. Services: `LyricsProvider` (LRCLIB).
  Data: `track_lyrics` (migrations 10 and 12), `LibraryStore+Lyrics`.
- App (`App/Sources/Lyrics/`): `LyricsLibrary` (observed set of tracks with words, lookup and store), `LyricsModel` (open,
  full screen, content, active line), `LyricsView` (karaoke, plain text, notices, full screen). `LyricsDriver` runs the
  lookup and the 30 Hz line check, only while the player is on screen with the lyrics open.
- The disc is the same `ScratchDiscView`, smaller and suspended: no hand reaches the engine.

## Diagnostics (SPEC 16.1)
`DiagnosticsCenter` (exit marker, sentinels), `DiagnosticsHUD` (frame time, IO buffer, render-callback
histograms), `DiagLog` (`Documents/Logs`), `DiagnosticsReport` (shareable text, no personal data), MetricKit
crash payloads. Measurements for SPEC 12/19 come from here.
- **Self-test (slice 5.4, `App/Sources/SelfTest/`, Impostazioni → Avanzate → Autotest):** `SelfTestModel` runs the
  automatic steps (play, EQ, fades, jumps, simulated scratch, transitions, mini drags, scrolling), then two guided ones
  with a real finger; `SelfTestRules` (`SonanceDiagnostics`, pure) holds every threshold and gives pass / fail / not
  measured. Result in `Documents/Logs/autotest.txt` and in the report. The user's queue, sound, mini place and shell
  totals are put aside and restored (`beginSelfTest` / `endSelfTest`, `ShellLab.beginIsolated`); nothing is saved
  meanwhile. The simulated finger enters at `ScratchGestureInterpreter` (no UIKit delivery, no latency marker).
- `PlayLatencyMeter` (play to sound, starts of a stopped engine), `BackgroundPlayback` (pure: longest uninterrupted
  background run), `VinylLab.scratchPacing` (frames with the hand on the disc).

## Statistics, sound, turntable, settings (slices 7.3-7.5, ADR 0049, 0050)
- Statistics: `ListeningPeriodRules` (Core, pure: bounds and buckets in the user's calendar), `LibraryStore+Stats`,
  `Statistics/StatisticsView` (Swift Charts). `YearRecord`, `StillDisc` and `DiscPostcard` draw off the main actor with Core
  Graphics; the postcard is a JPEG in the temporary folder, shared by the system sheet.
- Even volume: `LoudnessMeter` (DSP, pure, BS.1770) and `LoudnessProbe` (Audio) measure whole files; `LoudnessRules` (Core)
  chooses the gain from tags or measure (`track_loudness`, migration 15). `LoudnessCoordinator` measures one track at a time with
  the switch on and the app in front. The gain goes into the samples in `PCMFeeder.read`, never on the render thread.
- Turntable: `TurntableSettings` (start, brake, slip) and `PlayerModel.speed` through `applyTurntable()`. With slip on the
  feeder keeps a window around the platter's ghost playhead too. `ListenMeter` counts seconds of music, so speed counts.
- Run-out groove: `LockedGroove` (App), outside engine and queue: `RunOutSpin` turns the disc, an `AVAudioPlayer` makes the "tup".
  Patina: `DiscPatina` (Core, pure) from the listens, drawn into the disc texture; off during the self-test.
- Settings: `Storage/LibraryStorage` (space, audio without a track), `CreditsView`, `RestoreToast`, language in iOS settings.

## Discover (phase 8, ADR 0051)
- `SonanceCore/Sources/Discover/`, pure: `DiscoverRules` (what is shown: licence, no podcasts or huge collections, one MP3 per track, order,
  cover), `DiscoverNames` (artist and title out of the labels' titles), `CreativeCommonsLicense`, `DiscoverDraw` (random year or
  page, a shelf that mixes artists and labels; downloads are never asked for), `DiscoverGenre` (the shelves).
- `DiscoverProvider` (SonanceServices): `draw`, `search`, `record` and the addresses of files, thumbnails and pages, through the shared
  `ProviderQueue`. The cache keeps the size of a genre and the finished `DiscoverRecord`, never the site's answer (it holds an email).
- `App/Sources/Discover/` (slice 8.1): `DiscoverCatalog` is the only door to the provider (behind `DiscoverSource`: tests and demo answer
  without a network); `DiscoverModel.swift` holds draw, search, shelf and record; `DiscoverPicture` loads the pictures with a session of
  its own, not the queue, and asks again while it is on screen. Nothing is asked before a tap. The queue sends one request at a time to a site, so what nobody waits for (the
  preparation of the next draws, a shelf or a search page left behind) is cancelled when a page asks. Switch: `metadata.archive`, under
  "Cerca online". `-discover.demo 1|offline|busy|empty|off` shows invented records.
- **Guests** (slice 8.2, ADR 0052): `GuestTrack.swift` (SonanceCore) holds the pure rules: who is a guest (negative ID), which file is
  downloaded now (`GuestDemand`), what leaves the temporary folder. In the app `GuestShelf` makes the rows, brings one file at a time
  through `GuestFetcher` into `GuestFiles.folder` and stores the picture of the disc (`CoverImage` knows it by its prefix).
  `PlayerModel`: `guestWait` = the guest on the disc is not here yet, `guestRequest` = it comes after the music that plays now;
  `wantsSound` is what the play button shows, `libraryTrackID` what can be liked. `DiscoverRouter` brings the tab to a record or a new draw.
  `-discover.demoDownload slow|half|late|broken` simulates the site.
- **Adding a record** (slice 8.3, ADR 0053): `DiscoverKeeper` holds the records on their way, each in `Library/Discover/<hash>/`, one per attempt
  (`KeptRecord`), and asks `GuestShelf` for one track at a time (`keep`, `onSettled`). When all are here `Importer.importRecord` takes the
  folder through `DiscoverImportSource`: `recordFacts` puts the page's data over the tags, `finish` removes the folder. `track_origin`
  (migration 16, `LibraryStore+Origin`) says where a track comes from; `OriginCreditView` shows it on the album and in the track's info.
  `GuestShelf.onOwned` tells the player which guests are in the library now: `PlaybackQueue.replaceTracks` swaps them in the queue, not the
  one on the disc. `DiscoverLibrary` is the keeper's door to the library (live, demo, tests). `-discover.demoMetered 1` simulates a cellular network.

## Deleting tracks (slice 9.1, ADR 0056)
- `TrackDeletion` (one alert at the root) asks, then: `LibraryStore.deleteTracks` in one transaction, `PlayerModel.tracksDeleted`, the marks in memory,
  `LibraryHost.noteChange`, `LibraryStorage.removeFiles`. Choosing several: `TrackSelection` in `TrackListScaffold`.
- Migration 17: `id_floor` and its triggers; every insert of a track, album or artist takes its ID from `LibraryStore.newID(in:)`.

## Spike code still in the app (read before deleting anything)
- **Live, not throwaway:** `Vinyl/VinylLab.swift` is the engine adapter the disc uses (`DiscModel`,
  `ScratchTouchView`, `ShellModel`; it follows `PlayerModel.onEngineCreated`) and the measurement bench of the
  player's "Strumenti di misura". `Spike/PlaybackProbes.swift` holds the soak and
  heartbeat probes (`PlayerModel.probes`) and the synthetic tone of the demo queue.
  `Diagnostics/MetricsSubscriber.swift` supplies the MetricKit crash payloads.
- **Lab-only** (Impostazioni → Avanzate → Laboratori): `Settings/LabsView.swift`, `Vinyl/VinylDials.swift`,
  `Shell/ShellLab.swift`. `VinylScreen` is the product player since slice 5.0 (its S0.3a tools sit in its menu).
  `DiscView` v1 with `DiscSkin` (3.3) is product code.
- Removed on 12-09: `TagLab`, `ShazamLab` (no fingerprint, user decision 12-05), the share-receive chain. On 12-26: widget, Live Activity,
  `MaintenanceTask`, App Group and shared keychain (ADR 0054).

## Design system and brand (ADR 0024-0026, `docs/DESIGN.md`)
Tokens (OKLCH colours, four themes, WCAG contrast) in `SonanceCore/DesignTokens.swift`, motion in
`MotionTokens.swift`; `App/Sources/Design/` maps them to SwiftUI (`ThemeStore` + `\.theme` environment, chosen in
Impostazioni → Aspetto) and holds `BrandFont` (Fraunces). Brand sources and PNG exports in `assets/brand/`,
Fraunces in `assets/fonts/` (bundled), app icon in `App/Resources/Assets.xcassets`.

## Tools
`tools/ci/` (privacy gate `Test-PersonalData.ps1`, codegen gate, CI budget), `tools/api-probe/`, `tools/brand/`
(brand generator, Edge headless SVG → PNG). Scripts are PowerShell, LF endings.
