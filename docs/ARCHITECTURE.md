# Architecture

Map of the code as it is, organised by product area, with pointers to the ADRs that decided it. Not a spec: when this file and an
ADR disagree, the ADR wins. Updated at 1.0.0 (slice 10.7).

## Build, targets and CI
- `project.yml` (XcodeGen, never edit the `.xcodeproj`) → targets `Sonance` (app; no extension, no entitlements, ADR 0054),
  `SonanceTests`, `SonanceUITests`. iOS 26.0, Xcode 26.6 / Swift 6.3 (ADR 0002-0003). `MARKETING_VERSION` 1.0.0 (ADR 0069).
- `src/Package.swift` = local package **SonanceKit** (ADR 0016), no third-party dependencies. Pure modules build and test on
  Linux CI (ADR 0015); `SonanceAudio` is added only on Apple platforms.
- Strings: Italian only (`developmentLanguage: it`, `App/Resources/Localizable.xcstrings`); the motto stays English (ADR 0059, 0060).
- `.github/workflows/ci.yml`, every push: iOS Release build + render codegen check (C2), app unit tests, package tests on Linux
  and macOS, personal-data gate. On dispatch also the UI smoke in five shards with state screenshots (`StatesUITests`), inspected
  before a build goes to the phone. A new UI test falls into the shard `rest`.
- `build-ipa.yml`: unsigned IPA, build number = run number (ADR 0006, 0023). Budget in `reports/ci-budget.md`.

## Modules

| Module | Platform | Holds | Depends on |
|---|---|---|---|
| `SonanceCore` | pure, Linux | platter physics, gestures, design tokens and hand-drawn geometry, disc pressing, splash, tag parsers, ReplayGain, loudness, queue, sleep timer, listening rules, trim, interruption resume, library helpers, recognition, lyrics, `Discover/`, `Mailbox/`, backup types | none |
| `SonanceDSP` | pure, Linux | render-thread kernel, variable-rate reader, crossfade, output stage (10-band EQ, `AnalogStage`, peak limiter), loudness meter, command ring, state mailbox, latency histograms | Core |
| `SonanceDiagnostics` | pure, Linux | log ring, unclean-exit marker, persistence sentinels, signing countdown, background load and playback, self-test thresholds | none |
| `SonanceData` | pure, Linux | SQLite wrapper, migrator, engine info (ADR 0029), library schema, `LibraryStore` actor, `CreditLine` | `CSQLite`, Core |
| `SonanceServices` | pure, Linux | `HTTPTransport`, `ProviderQueue`, web providers, recognition and enrichment engines, `MailboxClient`, `VideoSearchClient` | Core |
| `SonanceFixtures` | pure, tests only | synthetic WAV / FLAC / MP3 / M4A / PNG writers with invented tags | Core |
| `SonanceAudio` | Apple | `AVAudioEngine` graph, `PlaybackEngine`, PCM feeder, session and routes, system tag readers, `LoudnessProbe`, `GrooveProbe` | DSP, Core |
| `App/` | iOS | SwiftUI shell, vinyl, player, library, every page | all but Fixtures |

## Map of `App/Sources`
- `SonanceApp.swift`: launch and wiring between the shared models. `Shell/`: root, tab bar, mini-vinyl, splash, keep-awake.
- `Vinyl/`: disc model, texture, views, touch, player screen. `Player/`: queue and engine owner, transport, sound, sleep timer.
- `Library/`: database host, likes, downsampling. `LibraryUI/`: Home, Libreria, album and artist pages, search, edit, deletion.
- `Playlists/`, `Lyrics/`, `Statistics/`, `Listens/` (the Ascolti tab), `Settings/` (sound, backup, credits, Officina).
- `Import/` (pipeline), `ImportUI/`, `Recognition/`, `ReviewUI/`, `Discover/`, `Mailbox/`, `VideoSearch/`, `Trim/`.
- `Backup/`, `Storage/` (space, Keychain), `Diagnostics/`, `SelfTest/`.
- `TV/` (ADR 0070, the trial behind Officina): `TVLinkSession` (one connection to the television, on its own queue: the captured
  sound, the record's state, pings, the television's numbers), `TVTrialModel.shared` and `TVTrialView`. The messages and the
  arithmetic of the delay are pure, in Core (`TVLinkMessage`, `TVLinkDelay`; `docs/design/tv-link.md`).
- `Design/`: tokens mapped to SwiftUI, glyphs, frames, shared controls.

The television's own app is not Swift: `tv/` (Kotlin, Android views, no library), built by the job `tv-app` of the CI and put on
the stick with `tools/tv/Install-TV.ps1`.

## Audio path and engine (ADR 0008, 0016; rules in `docs/design/render-path.md`)
```
UI thread                     render thread (AVAudioSourceNode)                 decoder thread
ScratchController ──ring──▶ ScratchKernel: PlatterModel → VariableRateReader ◀── FeedExchange ◀── PCMFeeder
        ▲                         │                                                (AVAudioFile → PCM slots)
        └──── PlatterStateMailbox ◀┘ → OutputStage (EQ → Analogico → limiter) → gate → main mixer → output
```
- The kernel is **always** in the path: at rate 1 it copies samples bit-exactly (true bypass, SPEC 4.1 #8).
- The render block touches only `RenderState` (preallocated, no locks, no allocation); C2 checks the generated code on every push
  (ADR 0023). Clock master = frames rendered by the kernel. Gapless = one timeline.
- **Warm-up** (ADR 0042): the engine is built off the main actor right after the launch and takes the restored entry, paused
  (`PlayerModel.warmUp`). A load opens the current file first, the next two follow.
- **IO buffer** (ADR 0043): owned by `PlayerModel` (`foregroundIOBuffer`, `IOBufferPolicy`): short in front, the system's in the background.
- **Hand on a paused record** (ADR 0044): `ScratchTouchView.wakeForHand` → `PlaybackEngine.handDown` (engine on, motor off, gate
  closed) → `handEngaged` (gate open) → `handUp` (rest, gate closed, engine off after 5 s). `takesHand` says whether commands reach
  the sound; `isPlaying` stays false. `handStopped` ends it at once (background, headphones unplugged).
- **Routes and interruptions:** an old output that goes away (headphones unplugged) pauses at once, no audible brake. After an
  interruption the engine plays again only if the system asks, the music was playing and the user decided nothing meanwhile, and never
  onto the built-in speaker when it was on an external output at the start (`InterruptionResume`, Core, pure). A headset still
  coming back from the call is looked at again for 2 s, kept alive by a UIKit background task (`BackgroundGrace`).
- **Crossfade** (ADR 0040): a second voice of the same kernel, read at a position tied to the platter; `CrossfadeDeck` (render thread)
  remembers the armed fade and how the track was entered; the track changes in the middle. `PlaybackEngine.setCrossfade(seconds:)`,
  stored in `sound.crossfadeSeconds`. The disc's angle goes on over the change (`DiscRotation`). Details: `docs/design/platter-dsp.md` 14.
- **Equalizer and limiter** (ADR 0040): ours, in the render block; out of the path (bit-identical) when the EQ is flat and no fade
  runs. `EqualizerExchange` carries coefficients computed on the main thread (the last one wins, 20 ms fade). `PlaybackEngine.setEQ`;
  app side `EqualizerModel` (presets, custom curve, automatic preamp = the peak of the whole curve), Ascolti → Suono.
- **"Analogico"** (ADR 0067): `AnalogStage` between EQ and limiter (warm tone, hiss and ticks that follow the platter's speed),
  switched by `AnalogSwitch` from the main thread with a 50 ms ramp, no delay. `PlaybackEngine.isAnalog`; app side `AnalogModel`,
  never on together with the equalizer.
- **Even volume** (ADR 0050, 0067): a gain per track applied by the decoder in `PCMFeeder.read`. `LoudnessCoordinator` (app) measures
  with `LoudnessProbe` over `LoudnessMeter` (DSP), stores in `track_loudness`; `LoudnessRules` (Core) gives the gain. Off at first.
- **Output capture** (ADR 0070, trial): `PlaybackEngine.startOutputCapture` gives out the finished sound as 16-bit frames counted from
  0 (`OutputCapture.read`, one thread of the app). `.renderRing`: the render block copies into `CaptureRing` after the gate, then may
  silence the phone; `.mixerTap`: a tap on the main mixer, the phone stays audible. A new render state starts a new `generation`.
- **Trim as the engine sees it** (ADR 0064): `PlaybackEngine.Source` = file + cut. `Track.startFrame` is added in `PCMFeeder.read`
  only, which also stops at the end of the cut and fades the cut edges (20 ms, a function of the frame alone). Everything else, the
  render thread first, counts from the cut.
- **Turntable:** `TurntableSettings` (start 0.6 s, brake 0.8 s, slip off, speed 1, all fixed, ADR 0060, 0062) through
  `applyTurntable()`. The kernel and the feeder keep the slip path; the app never turns it on (left in on purpose, ADR 0069).
- Known limits accepted for 1.0.0 (a failed restart after an output change, a restart of the system's audio services, a file that
  no longer opens): ADR 0069 #3 and `docs/BACKLOG.md`.

## Disc, player screen and shell (ADR 0017, 0018, 0061; `docs/DESIGN.md`)
### Disc
- **One disc:** `DiscModel` (cover, pressing, angle, speed) feeds `DiscView` (mini-vinyl, flying disc) and `ScratchTouchView`
  (player), which share `DiscLayers`. Transitions are transforms of the same object, never a screen change. `Vinyl/VinylDials.swift`
  holds the dials.
- **Disc of the track** (ADR 0037): `PlayerModel.onDiscTracks` → `DiscModel.setTrack` (current; nil = empty queue = brand disc) and
  `prepare` (next, rendered ahead into the 4-texture cache). `PressingResolver` (Core) picks the source from `DiscTrack`.
- Texture renders run one at a time and the newest request wins (a result nobody waits for any more stays in the cache); a memory
  warning keeps only the texture on screen. A change of content cross-fades (0.4 s; none with Reduce Motion).
- `DiscArtwork.render` decodes the cover through `CoverImage` (the one ImageIO cover decode, also for thumbnails) off main.
- **Pressing:** `PaletteExtractor` (deterministic) → `HousePress` (cover colour → `RecordPress`: body, accent, light or dark; white,
  black and colour kinds) → `PressingPalette` → `DiscSkin` (ADR 0012; `StandardDiscSkin` = `DiscArtwork` grooves +
  `DiscLabelRenderer`). `PaletteCodec` v2 stores it; a v1 palette is marked `isOutdated` and read again from the cover where drawn.
- **Label:** cover circle at 0.42 of the label, title on the top arc, artist on the bottom arc in capitals, a hand-drawn edge.
- **Groove of the track** (ADR 0058, always on): `GrooveProbe` reads the volume of a file, `GrooveShape` (Core) winds it on the disc,
  `GrooveSource` keeps it in `Caches/Groove`, `DiscArtwork.drawGroove` writes it into the texture, `DiscLayers.setNow` moves the
  open circle on "now" (`GrooveShape.nowCircle`). A guest's shape stays in memory.
- **Patina:** `DiscPatina` (Core) from the listens, drawn into the texture; off during the self-test. Highlight: `TiltSheenSource`.
- **Run-out groove:** `LockedGroove` (app), outside engine and queue: `RunOutSpin` turns the disc, an `AVAudioPlayer` makes the "tup".
- `Vinyl/VinylLab.swift` is the engine adapter the disc uses (it follows `PlayerModel.onEngineCreated`) and collects the disc's
  measurements for the report. It is live code despite its name.

### Gestures and player screen
- `ScratchTouchView` (UIView, coalesced touches, no predicted) → `DiscTouchTracker` + `ScratchGestureInterpreter` + `TapClassifier`
  (Core) → `ScratchController`. Gesture zones with a gap. A track swipe, a tap on the title, the loudspeaker and the drag that
  reduces the player wait a moment after a scratch (`DiscModel.isHandNear`, `TrackSwipeClassifier.quietAfterScratch`).
- `VinylScreen` places `PlayerTitleBand`, `PlayerProgress` (scrub), `PlayerTransport` (`PlayerControls.swift`) and `QueueSheet`
  around the disc. **No menu** (ADR 0062): the artist name opens the artist, the title the album (`PlayerLinks.swift`,
  `ShellModel.showInLibrary` → `requestedDestination` → `LibraryTab`'s path); add-to-playlist is an icon; `HeartMark` likes;
  `RoutePickerButton` opens the system's output picker.
- **Time line:** `ProgressLine` (Core; `point(at:width:)` is the cut and the knob). `PlayerProgressLine` keeps both outlines of the
  last width behind a lock and moves only a clip.
- **The sound in the player** (ADR 0068): `PlayerSoundCorner` (`Player/PlayerSoundSigns.swift`, top bar) is a loudspeaker door,
  filled with the record's colour while one of the four is on, that gives its place to four signs (equalizer, crossfade, even volume, "Analogico"); same stored
  values as Ascolti → Suono. They go back after a few seconds (not under VoiceOver) or at a touch elsewhere (`PlayerSoundScrim`,
  their place left free by `SoundSignsFrameKey`). `SoundSection.toggledCrossfade` and `rememberCrossfade` keep the last length.
- **One theme, the record's accent** (ADR 0061 #6): `ThemeStore` has one palette; `setRecord(_:)` swaps its accent for the playing
  record's and stores it, so the next launch opens in the last colour. The player's icons take `theme.accent`.

### Lyrics and karaoke (ADR 0046)
- Core: `LRCParser`, `LyricsTimeline` (active line, seek), `LyricsRules`, `HeardPosition`, `RecordingKind` (live, remix), `LyricsSong`.
  `LyricsProvider` (LRCLIB); `track_lyrics`, `LibraryStore+Lyrics`.
- `App/Sources/Lyrics/`: `LyricsLibrary` (tracks with words, lookup and store), `LyricsModel`, `LyricsView.swift` (karaoke, plain
  text, notices, full screen, the driver of the lookup and the 30 Hz line check, only while shown).
- The disc is the same scratch disc, smaller and suspended: no hand reaches the engine. A cut adds its start to the position heard.

### Shell
- Root = SwiftUI `ZStack`: four tabs (Home, Libreria, Scopri, Ascolti) + own bar, player layer (`VinylScreen`), `MiniVinylOverlay`
  on top. Tap = open, double tap = play/pause.
- **Floating bar and docked mini-vinyl** (ADR 0038, 0060, 0061 #10): `ShellBar` (`Shell/SonanceTabBar.swift`) draws the fade, the
  capsule of the tabs and the face of the round well; the overlay draws the 54 pt disc and its progress above the player layer. It
  cannot be moved. Pure in Core: `MiniVinylLayout`, `TabBarMetrics`, `MiniVinylQuickActions` (arc, hit test, `MiniVinylPress` for
  tap / double tap / hold-slide-release; a move past 10 pt before the hold calls the press off).
- A page never knows the bar: the root page of each tab's `NavigationStack` calls `.endsAboveTabBar()` (`Shell/ShellPage.swift`),
  which sets `additionalSafeAreaInsets.bottom` on the stack's navigation controller. Search fields sit under the title
  (`navigationBarDrawer`): the bottom field of iOS 26 ignores that inset. Scroll views use `.reportsScrollToShell()`.
- The player is prewarmed behind the splash (`ShellModel`); `ShellLab` measures launch / transition / scroll / idle apart.
- **Splash as one line** (ADR 0061 #12): `SplashTimeline.state(at:)` and `SplashGeometry` (a 390 x 844 canvas) are pure; timing in
  `MotionToken.SplashLine`, `CubicBezier`. One time value runs linearly 0 → 2.4 s; `SplashStage` draws paths only. Motto
  (Sacramento) and wordmark are Core Text glyph outlines (`SplashLettering`). Tap skips; Reduce Motion shows the finished picture;
  `-skipSplash YES` in UI tests.
- `KeepAwake`: the one place that keeps the screen on (backup, self-test, lyrics).

## Queue, plays, playlists, statistics, Ascolti
- **Player and queue** (ADR 0036): `PlayerModel` (@MainActor, `.shared`) owns the pure `PlaybackQueue` (Core `Playback/`: order,
  repeat, shuffle with artist spread, play next, snapshot) and the `PlaybackEngine`, which gets a 3-entry window extended at each
  gapless crossing (`onTrackChange` → `setUpcoming`). Queue saved as `Library/queue.json` (`QueueStorage`).
  `PlayerModel+System` = Now Playing, remote commands, session notifications.
- `LibraryHost.onChange` → `PlayerModel.libraryChanged`: the engine window's rows are read again after a correction, the rest when
  their turn comes.
- **Likes, lock screen, sleep timer** (ADR 0039, 0062): `Library/TrackRatings.swift` holds the liked IDs (`LibraryStore+Ratings`; an
  old dislike stays in the database, unread). `Player/NowPlayingArtwork` makes the lock-screen image off main; previous and next
  there. `SleepTimer` (Core) + `SleepTimerModel` + `SleepTimerSheet`: the fade is `PlaybackEngine.outputVolume`, the stop
  `pauseAtOnce()`; "Fine del brano" gives the engine no following track.
- **History** (ADR 0048): `ListenMeter` (Core) turns seconds of music into a listen or a skip; `ListenRecorder` stores it
  (`play_event`, `LibraryStore+Plays`). Self-test and demo never count.
- **Playlists:** `AutoPlaylistRules` (Core) computes the seven automatic lists at every read, never stored; their covers are
  hand-drawn emblems (`PlaylistEmblemLibrary` → `Design/PlaylistEmblems.swift`, ADR 0062). Manual ones: `playlist`,
  `playlist_item`, `LibraryStore+Playlists`; `PlaylistCoverView` shows the user's picture (`Library/Covers/playlist-*.jpg`,
  in the backup), else a collage of album covers.
  `PlaylistLibrary` is the only door for edits; its `revision` reloads playlist pages alone. `PlaylistDemo` serves UI tests.
- **Statistics** (ADR 0049): `ListeningPeriodRules` (Core), `LibraryStore+Stats`, `StatisticsView` (Swift Charts; `ListeningBarShape`
  clips each bar). One `StatisticsModel` per tab: one period, one read, only while on screen. `YearRecord` and `StillDisc` draw off
  main with Core Graphics; the year's record shows only on its own page (Ascolti → Disco dell'anno, opened by a card).
- **Ascolti tab** (ADR 0061 #11): `Listens/` = `ListensTab` (stack, `ListensPage` values mixed with `LibraryDestination` in one
  path), cards, tiles, `PeriodChips`, pages Statistics, Disco dell'anno, Suono, Archivio, Informazioni, Officina.

## Library data
- Storage (ADR 0022): library in Application Support, audio excluded from backups. Database
  `Application Support/Library/sonance.sqlite`, system SQLite through `src/CSQLite`, own wrapper, WAL, FTS5, migrations keyed by
  `user_version` (ADR 0029). A shipped migration is never edited. Linux CI installs `libsqlite3-dev`.
- `Library/LibraryHost` opens it off the main actor at launch (a failed open is shown and can be retried). `LibraryHost.revision`
  bumps on every change (recognition bumps coalesced to one per 5 s) and visible models reload.
- **Migrations** (`LibrarySchema`): 1 core (`artist`, `album`, `track`, `track_artist`, `track_search`) · 2 import queue · 3
  recognition (cache, candidates, aliases) · 4 `artist_key` · 5 `isrc`, `enriched_at` · 6 ratings · 7 `confirmed_by` · 8 album
  tracklists · 9 `artist_image` · 10 `track_lyrics` · 11 `artist_photo_choice` · 12 lyrics `song` · 13 `play_event` · 14 playlists ·
  15 `track_loudness` · 16 `track_origin` · 17 `id_floor` · 18 trim · 19 producers, alias roles, candidate guests.
- `track.content_hash` is unique: dedup key and stored file name. Sort and dedup keys come from `SearchKey` (NFC, case and diacritic
  folding). `track_search` (FTS5, `unicode61 remove_diacritics 2`, prefix 2/3) is rewritten by the store in the same transaction.
- `LibraryStore` actor, one writer, keyset paging; files by area: core, `+Browse`, `+Write`, `+Statements`, `+Import`,
  `+Recognition`, `+Correction`, `+Origin`, `+Trim`, `+Tracklist`, `+ArtistImage`, `+ArtistPhotoChoice`, `+Lyrics`, `+Ratings`,
  `+Plays`, `+Playlists`, `+Stats`, `+Loudness`, `+Storage`, `+Backup`, `+Audit`.
- **Library UI** (ADR 0032): `TrackListModel` pages the store into light `TrackRow`s (200, then 2,000 per page off main) for Home's
  list (sorts title / artist / recent, A-Z index, VoiceOver rotor); `BrowseModel` loads albums and artists; all read through
  `LibraryData` (store, or the invented `LibraryDemo` with `-library.demo 1|empty`, which has a history too). `LibraryTab` (Brani |
  Album | Artisti | Playlist), detail pages (`LibraryDetail`), pushed by value (`LibraryDestination`). An album's cover can be chosen
  by the user from the phone's photos (album page menu).
- **Search:** `SearchModel` + `SearchResultsView` (`SearchView.swift`): FTS5 tracks + folded album / artist keys, 150 ms debounce.
- Pictures: `CoverThumbnail` decodes at display size off main (`Library/ImageDownsampling.swift`) into `CoverCache`; `HandCut` cuts
  covers and artist photos to the hand frame before caching (`CoverLoader.framed`). Covers live in `Covers/`.

## Import and recognition
- **Tags** (ADR 0019): AVFoundation first, our parsers fill the gaps and alone read WAV INFO, MusicBrainz IDs and ISRC
  (`MusicIdentifiers`, ADR 0034 #3).
- **Import** (ADR 0030), `Import/`: sources (`ImportSource`: folder or SMB share with a bookmark, picked files, an opened or shared
  URL, the `Documents/` inbox of iTunes File Sharing) are listed into an `import_batch` of `import_item`s; one serial `Importer`
  actor (`+Drain`, `+Item`) drains them: probe (size + partial key) → dedup (full SHA-256 confirms) → hashed copy in `Staging/` →
  decoder validation → tags + cover → move to `Audio/<sha256>.<ext>` → track + item in one transaction → album palette.
- A batch ID is never reused (`id_floor`); originals are deleted in groups, only after a database checkpoint. Rejected files go to the Inbox with a reason;
  storage or database errors stop the batch as `.failed` (retried once per batch and foreground). Resumable after a kill; paused
  in the background (`ImportCoordinator`). Progress is a coalesced `AsyncStream<ImportProgress>` with counts only.
- UI `ImportUI/`: "Importa" in Home's bar, progress / summary / failed cards, Inbox list.
- **Recognition** (ADR 0021, 0031, 0034, 0035), `Recognition/`: one serial `Recognizer` drains `pending` tracks (oldest first, due by
  `rec_next_at`): file name → `NameParser` → alias ("ricorda questa scelta") or `RecognitionEngine` (MusicBrainz split-free and
  fielded, iTunes as witness) → verdict and candidates in one transaction, never over a user's confirmation
  (`applyRecognitionIfPending`). Below the threshold → review.
- Web: one `ProviderQueue` (per-host spacing, Retry-After, User-Agent). 429 and 503 are retried with back-off; 500, 502 and 504
  answer "busy" at once and rest the host; a 403 rests the host too and stays a failed query. Busy is never "not found": it or
  offline pauses the drain (doubling up to 30 min); a track deferred 8 times goes to review. Answers cached by URL hash (`StoreResponseCache`). Every online source is always on (ADR 0060); a
  new one goes into `docs/DATA_SOURCES.md` first.
- Accepted matches (automatic, confirmed or from an alias) fetch the Cover Art Archive front cover, which never replaces one the
  user chose meanwhile (`setDownloadedCover`). A run that leaves only deferred
  tracks wakes at the earliest `rec_next_at`; after `pending`, it enriches `tagged` tracks without album or cover, once each
  (`enriched_at`; `EnrichmentEngine`, `EnrichmentRules`; `applyEnrichment` fills only what is missing, never tag title or artists).
- `RecognitionCoordinator` (@MainActor) starts it with the library, kicks it after imports and at foreground, stops it in the
  background, holds the review actions and publishes `RecognitionActivity` for Home's `RecognitionStatusCard`. Aliases are keyed by
  `ParsedName.aliasKey`, with `legacyAliasKey` for older choices. UI `ReviewUI/` ("Da rivedere").
- Measures (SPEC 19 #5): `NameParserEvaluation`, `RecognitionPrecision` (Core) and `recognitionAudit()` (Data) are run by the
  package tests only; no page of the app calls them.
- **Album tracklist** (ADR 0045): `AlbumTracklist.match` (Core) + the stored edition give an `AlbumPage` with missing tracks in
  place; only owned ones play. `AlbumCatalog` → `AlbumCatalogProvider` when `needsLookup`, at visible priority, cancelled on leaving.
  Misses are stored; busy and offline are not.
- **Artist photos** (ADR 0045): `ArtistCatalog` → `ArtistImageProvider` (MusicBrainz → Wikidata → Commons from recognized
  recordings; `ArtistImageRules`); files in `Library/Artists/`, a cache in no backup. The user's own (`ArtistPhotoMenu`, `PhotoCrop`)
  is `Library/Covers/own-artist-*.jpg` + `artist_photo_choice`.
- **Editing a track** (ADR 0047): `correctTrack` (`TrackCorrection`, one transaction, any track); `TrackEditSheet` (`TrackDraft`),
  opened by lists through `TrackEditor`; `RecognitionCoordinator.correct` saves and remembers the choice.
- **Credits, version, a new lookup** (ADR 0066): `VersionLabel.shown` (Core), `CreditLine` ("A, B feat. C", producers apart),
  `GuestBracket` (catalog "feat." guests become featured credits). `cleanCredits` makes the first credit `primary` for every writer.
  `TrackLookup` (words of a form → proposals, writes nothing) + `TrackLookupModel` serve the edit sheet and review
  (`ProposalRow`). `correctTrack(... catalog:)` takes the proposal's recording while title, main artist and album are still its own.

## Discover and guests (ADR 0051, 0052, 0053)
- Core `Discover/`: `DiscoverRules` (what is shown: Creative Commons licence, one MP3 per track, no podcasts or huge collections),
  `DiscoverNames`, `CreativeCommonsLicense`, `DiscoverDraw`, `DiscoverGenre`. `DiscoverProvider` (Internet Archive) through
  `ProviderQueue`; the cache keeps finished records, never the site's answer (it holds an email).
- App: `DiscoverCatalog` is the only door (behind `DiscoverSource`); `DiscoverModel` holds draw, search, shelf and record;
  `DiscoverPicture` loads pictures with its own session. Nothing is asked before a tap; what nobody waits for is cancelled.
- **Guests:** `Playback/GuestTrack.swift` holds the pure rules (negative ID, `GuestDemand`). `GuestShelf` makes the rows and brings
  one file at a time (`GuestFetcher`, `GuestFiles.folder`). `PlayerModel.guestWait` = the guest on the disc is not here yet,
  `guestRequest` = it comes after the music that plays; `wantsSound` drives the play button, `libraryTrackID` what can be liked.
- **Adding a record:** `DiscoverKeeper` holds records on their way (`Library/Discover/<hash>/`, one per attempt, `KeptRecord`); when
  complete `Importer.importRecord` takes the folder (`DiscoverImportSource`). `track_origin` says where a track comes from
  (`OriginCreditView`). `PlaybackQueue.replaceTracks` swaps guests now owned, except the one on the disc.
- Test flags: `-discover.demo 1|offline|busy|empty`, `-discover.demoDownload slow|half|late|broken`, `-discover.demoMetered 1`.

## "Aggiungi da link" (`Mailbox`, ADR 0063)
- The user's personal bot delivers audio files. App and bot share token and chat and talk through two lists of bot commands:
  requests (`aa`, written by the app only) and results (`ab`, by the bot only). Contract 1 in Core `Mailbox/` (`MailboxEntry`,
  `MailboxRules`, `MailboxFileName`, `MailboxCredentials`, which never prints). No server of ours.
- `MailboxClient` (behind `MailboxService`) over `HTTPTransport`, not `ProviderQueue`; `MailboxError` carries no text or address.
- `App/Sources/Mailbox/`: `MailboxModel.shared`, `MailboxKeychain` (this device only), `MailboxImport`, `MailboxSheet` (from Home),
  `MailboxParts`, `MailboxText`. Polled every 2 s with a request open and the app in front; no local copy of the queue.
- **Hand-over:** `Library/Mailbox/<request ID>/<name>` → `Importer.importDelivered` → request removed → folder deleted. A restart in
  between finds the file again; duplicates are caught by bookmark or SHA-256; `.settled` marks a file already judged.
- Nothing of it is in the backup settings or the report. `-mailbox.demo unlinked|empty|states|troubles`.

## "Cerca su YouTube" (`VideoSearch`, ADR 0065)
- Services: `VideoSearch.swift` (`VideoSearchKey`, never prints; `VideoHit`; `VideoSearchDay`, the Pacific day;
  `VideoSearchLedger`, the count and last searches) and `VideoSearchClient`, not through `ProviderQueue` (a repeat would be counted).
- App: `VideoSearchStore.shared`, `VideoSearchModel`, `VideoSearchViews` (the row under the search results, the page, the key page).
  A result is only opened or its link copied. Ledger in `videosearch.ledger`, not backed up. A search once sent runs to its end.
- `Storage/KeychainItem` is the one door to a Keychain secret (this key and the mailbox token).
- `-videosearch.demo noKey|results|last|over`.

## Trim (ADR 0064)
- `Playback/TrackTrim.swift` (Core): two instants of the file, nil = its own edge; at least 10 s remain, steps of 0.1 s.
  `SilenceFinder` proposes a cut, nothing is cut by itself. The file is untouched. Library tracks only.
- **Two lengths:** `TrackRecord.durationMs` and `TrackRow.fileMs` are the file's (recognition, tracklist, lyrics); `playedMs` and
  `TrackRow.durationMs` are what plays. `LibraryStore.playedMsSQL` is the same rule in SQL, checked against Swift by a test.
- Store: `setTrim` (`updated_at` unmoved). Player: `trackCut` reloads the window; the lyrics, groove and disc follow. UI `Trim/`.

## Backup, restore, storage, deletion
- **Backup** (ADR 0033): `BackupEngine` writes `Sonance backup <date>/` into a picked folder: `library.sqlite` (`VACUUM INTO`),
  `Covers/`, optional `Audio/`, whitelisted `settings.json` (`BackupSettings`), `manifest.json` last. Pure types in Core `Backup/`.
- **Restore** stages into `Library/Restore/` (`ready` last); `RestoreGate` keeps import and recognition closed meanwhile;
  `RestoreApplier` applies at the next launch before the store opens (and settles write-ahead files parked by a run that was
  killed). A staged restore can be called off ("Annulla il ripristino"); no review choice is stored while one waits.
  `BackupCoordinator` drives it, UI `Settings/BackupView`. Import skips `Sonance backup*` folders and relinks a missing audio file.
- **Storage:** `Storage/LibraryStorage` (space, audio without a track, removing files).
- **Deleting** (ADR 0056): `TrackDeletion` (one alert at the root) → `deleteTracks` in one transaction (checkpointed) →
  `PlayerModel.tracksDeleted` → marks in memory → `LibraryHost.noteChange` → files removed. Selection in `TrackSelection`.
  A deleted ID is never given again (`id_floor`, `LibraryStore.newID(in:)`).

## Diagnostics, Officina, self-test, signing (SPEC 16.1)
- `DiagnosticsCenter` (exit marker, sentinels), `DiagLog` (`Documents/Logs`), `DiagnosticsReport` (shareable, no personal data),
  `MetricsSubscriber` (MetricKit payloads as files, the newest five of a kind). SPEC 12/19 measurements come from here: `PlayLatencyMeter`, `BackgroundPlayback`,
  `BackgroundLoad`, `Diagnostics/PlaybackProbes.swift` (engine counters, background heartbeat, the demo queue's tone).
- **Officina** (`Settings/OfficinaView`, ADR 0060): the only door to self-test, report and log. 2 s press on the version row of
  Ascolti → Informazioni, or that row's accessibility action.
- **Self-test** (ADR 0041), `SelfTest/`: `SelfTestModel` runs the automatic steps (play, EQ, fades, jumps, simulated and paused
  scratch, karaoke, transitions, scrolling), then 60 s of scratch with a real finger: 19 checks. `SelfTestRules` (pure) holds every
  threshold; "Play di un brano nuovo" has its own limit of 120 ms (ADR 0069). Result in `Documents/Logs/autotest.txt` and in the
  report. Queue, sound and shell totals are put aside and restored (`beginSelfTest` / `endSelfTest`, `ShellLab.beginIsolated`). The
  simulated finger enters at `ScratchGestureInterpreter` (no UIKit delivery).
- **Signing notice:** Home's card shows in the last 24 h (`SigningCountdown.needsNotice`, `SigningNoticeModel`); countdown and
  reminder under Ascolti → Informazioni. `-signing.demo <hours>`.

## Design system and brand (ADR 0024-0026, 0061, 0062; `docs/DESIGN.md`)
- Tokens in Core: `DesignTokens.swift` (OKLCH colours, the one theme, WCAG contrast), `LayoutTokens.swift`, `MotionTokens.swift`.
  `Design/Theme.swift` (`ThemeStore`, `\.theme`), `BrandFont` (Fraunces).
- **Hand-drawn geometry, pure:** `HandLine` (strokes as filled outlines, can be drawn in time), `GlyphLibrary` (+`Signs`, 24 grid),
  `HandFrames`, `BrandMarkGeometry` (groove, ring, dot on 1024).
- **Drawing:** `HandPath`, `GlyphView` / `GlyphButton`, `GlyphLabel.swift` (`TextGlyph`, `GlyphImages` for menus, swipes, bars),
  `HandFrames` views, `BrandMarkView`, `SectionHeader`, `CardStyle`, `ChoiceChips`, `ButtonStyles`, `RollingNumber`. No SF Symbol
  in `App/Sources` (ADR 0062 #11). `Haptics` is the one place that fires feedback.
- Pages: `PageMetrics`, `UnitText` (Core). Section titles are rows, none pins. `PlayingBars` are Core Animation layers that move only
  while music plays, the tab shows and Reduce Motion is off.
- Brand sources and exports in `assets/brand/`; Fraunces and Sacramento (the motto only) in `assets/fonts/` with their licences,
  bundled; app icon in `App/Resources/Assets.xcassets`.
- **The mark has copies of its numbers:** `BrandMarkGeometry` and `tools/brand/New-BrandAssets.ps1` (a Core test checks the script's
  palette literals).

## Tools
- `tools/ci/`: `Test-PersonalData.ps1` (privacy gate), `Test-RenderCodegen.ps1` (C2, with fixtures), `Measure-CiBudget.ps1`.
- `tools/api-probe/` (web source probes), `tools/brand/` (brand generator, Edge headless SVG → PNG).
- Scripts are PowerShell, LF endings. Old checklists and the guide for other users: `docs/archive/`.
