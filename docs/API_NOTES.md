# API notes

Verified facts about every external or Apple API before Sonance uses it (SPEC 3, point 5).
One section per API: endpoint or signature, availability, limits, gotchas, date checked, source.

## Metadata web APIs (spike S0.4, checked 2026-11-30 with `tools/api-probe/Invoke-ApiSmoke.ps1`)
Common: HTTPS + JSON; send `User-Agent: Sonance/<version> ( https://github.com/Sirio02/sonance-ios )` on every
call (URL as contact, never an email); one rate limiter per host; retry 429/503 with backoff and `Retry-After`.

### MusicBrainz
- `GET https://musicbrainz.org/ws/2/recording?query=recording:"<title>" AND artist:"<artist>"&fmt=json&limit=10`
- Limit: 1 request/s per client (documented); responses carry `X-RateLimit-Limit/Remaining/Reset`.
- `recordings[].score` (0-100) ranks matches; `recordings[].releases[].release-group.id` feeds the cover lookup.

### Cover Art Archive
- `GET https://coverartarchive.org/release-group/<mbid>` (or `/release/<mbid>`); 307 redirect to archive.org.
- 404 when the group has no art: try the next release group (the probe tries up to 5).
- Slow: 1.8-2.3 s per call observed. Background only, cache on disk.
- `images[].front == true` is the cover. `thumbnails` keys vary: `small`/`large` (250/500) always seen,
  `1200` not always present; fall back to `image` (original).

- Editions of an album (12-21, live): `GET /ws/2/release?release-group=<mbid>&inc=recordings+media+artist-credits`
  `&status=official&fmt=json&limit=100`. `releases[].media[].tracks[]` carries `position`, `title`, `length` (ms),
  `recording.id`; `media[].format` tells CD / Vinyl / DVD-Video / DVD-Audio. A page stops early on big groups (37 of 71
  editions, 440 KB, 0.7 s): enough to choose one.
- Release group by name: `GET /ws/2/release-group?query=releasegroup:"<title>" AND artist:"<artist>"&fmt=json&limit=10`;
  `release-groups[].score`, `title`, `primary-type`, `secondary-types`, `artist-credit[].name`.

### Deezer: not used (ADR 0045)

### Wikidata and Wikimedia Commons (12-21, live; for slice 6.2)
- `GET https://musicbrainz.org/ws/2/artist/<mbid>?inc=url-rels&fmt=json`: relation of type `wikidata`. Or without
  MusicBrainz: `www.wikidata.org/w/api.php?action=query&list=search&srsearch=haswbstatement:P434=<mbid>`.
- Used (live 12-22): `ws/2/artist?recording=<mbid>&inc=aliases+url-rels` (or `release-group=`) gives the artists of a
  recording with aliases and the Wikidata link in one request.
- `action=wbgetclaims&entity=<Q>&property=P18`: `claims.P18[0].mainsnak.datavalue.value` is the Commons file name.
- `commons.wikimedia.org/w/api.php?action=query&titles=File:<name>&prop=imageinfo&iiprop=url|size|mime|extmetadata`
  `&iiurlwidth=500&iiextmetadatafilter=Artist|LicenseShortName|LicenseUrl|Attribution|AttributionRequired`:
  `thumburl` (host `thumb.wikimedia.org`), `descriptionurl`, author as HTML. Ask for the width, never build the URL (960 works: 50-200 KB).
- The SPARQL service answers many artists at once but took 5.6 s for two: not used.
- A User-Agent with a contact URL is required. Numeric limits: NOT CONFIRMED.

### LRCLIB
- `GET https://lrclib.net/api/get?artist_name=&track_name=&album_name=&duration=<s>`: `track_name` and `artist_name`
  required, album recommended, duration matched within 2 s; 404 `TrackNotFound`; `instrumental: true` has null lyrics
  (docs read 12-21). Fallback `GET /api/search?artist_name=&track_name=` (at most 20 results; the
  artist is optional). Live 12-22: `/api/get` answers 400 above 3600 s; an artist who changed name is mostly under the
  new one only, and the search does not know the old one.
- `syncedLyrics` is LRC text (`[mm:ss.xx] line`); `plainLyrics` when unsynced. No limit published: stay polite.

## MetricKit and BGProcessingTask delivery conditions (S0.1b)
The app has no background task since slice 9.0 (ADR 0054): the `BGTaskScheduler` lines are history.
Checked 2026-12-01 (scout, Apple docs and developer forums).
- `MXMetricManager` (iOS 13+): daily metric payloads at most once a day; diagnostic payloads delivered
  immediately (iOS 15+); test on a physical device. CONFIRMED.
  https://developer.apple.com/documentation/metrickit/mxmetricmanager
- Delivery gated by "Share iPhone Analytics" / "Share With App Developers": NOT CONFIRMED (Apple is silent).
- Delivery to development-signed (`get-task-allow`) builds: crash diagnostics CONFIRMED (slice 2.2, one payload 3 s
  after relaunch); hang payloads and first-metric delay NOT CONFIRMED.
- `BGTaskScheduler.submit(_:)`: submitting an identifier that is already pending replaces the earlier request;
  max 10 processing requests pending. CONFIRMED.
  https://developer.apple.com/documentation/backgroundtasks/bgtaskscheduler/submit(_:)
  -> the spike now submits only when nothing is pending, so backgrounding does not push `earliestBeginDate` forward.
- After a force-quit, scheduling follows overall app usage; DTS: "no documented behaviour for this stuff at all".
  Forum statement only, NOT CONFIRMED. https://developer.apple.com/forums/thread/793189
- `UIApplication.backgroundRefreshStatus`: state of Background App Refresh, off in Low Power Mode. CONFIRMED.
  Whether it also gates `BGProcessingTask`: NOT CONFIRMED (reported in Diagnostics anyway).
- Italian Settings labels: "Privacy e sicurezza > Analisi e miglioramenti > Condividi analisi iPhone" seen in
  Apple Italian privacy text; others not verified on device.

## Touch, display link and audio session latency (spike S0.3a, 2026-12-04)
Apple pages could not be fetched by the scout (bodies empty): entries are from the architect's knowledge of the
SDK and are checked by CI type-check (signatures) and by the device report (clocks). Anything not settled by one of
those is marked NOT CONFIRMED.
- `UIEvent.coalescedTouches(for: UITouch) -> [UITouch]?`, `predictedTouches(for:) -> [UITouch]?`, iOS 9+. Coalesced
  are in time order and end with the state of the main touch (WWDC 2015 "Advanced Touch Input on iOS"); `nil` when
  the touch does not belong to the event: fall back to the main touch. Predicted touches are estimates: never use
  their timestamps for velocity or latency (S0.3a folds their rotation into the last real timestamp).
- `UITouch.timestamp`: seconds since system startup (Apple's property description). Same base as
  `CACurrentMediaTime()` and `mach_absolute_time()` x timebase is NOT CONFIRMED by Apple text: the S0.3a report
  checks it (`negativeCount` must be 0 and `drain` must be a few ms).
- `CADisplayLink(target:selector:)`, `add(to: .main, forMode: .common)`, `timestamp`, `targetTimestamp` (iOS 10+),
  `duration`, `preferredFrameRateRange` (iOS 15+). Dropped frames = round(delta timestamp / duration) - 1. Retains its
  target: invalidate on disappear (or use a weak proxy).
- SwiftUI `defersSystemGestures(on: Edge.Set)` and `persistentSystemOverlays(_: Visibility)`, iOS 16+: the first makes
  the home-indicator / top-edge system swipe need a second swipe; the second hides the home indicator.
- `AVAudioSession.setPreferredIOBufferDuration(_:)` is a hint: request it before activating (QA1631), read
  `ioBufferDuration` after activation; it can be changed while active but may not take effect until a reconfigure.
  `outputLatency` (s) is per route. Port types: `.builtInSpeaker`, `.headphones`, `.lineOut`, `.usbAudio`,
  `.bluetoothA2DP`, `.bluetoothLE`, `.bluetoothHFP`, `.airPlay`, `.HDMI`, `.carAudio`.
- `AudioTimeStamp.mHostTime` in the `AVAudioSourceNode` render block: host-clock ticks (convert with
  `mach_timebase_info`, QA1643). Whether it is the output time of the buffer's first frame or the render time is NOT
  CONFIRMED: the report shows `present - drain` (about one buffer if it is the output time, about 0 otherwise).
- `UIAccessibility.isReduceMotionEnabled` (iOS 8+) / SwiftUI `@Environment(\.accessibilityReduceMotion)`.
- SwiftUI `accessibilityAdjustableAction(_:)` (VoiceOver swipe up/down; disc = skip +-10 s) and
  `Text.lineLimit(_:reservesSpace:)` (iOS 16+; fixed-height status so the disc never recenters mid-gesture).
- Drawing and layers used by the S0.3a disc (signatures checked by the CI iOS type-check, all long-standing; some
  no longer used since ADR 0018, e.g. `preferredRange`):
  `UIGraphicsImageRenderer` + `UIGraphicsImageRendererFormat.preferredRange`, `CGImage(width:height:...provider:...)`
  with `CGDataProvider(data:)`, `CGContext.drawRadialGradient`, `CAGradientLayer.type = .conic` (iOS 12+),
  `CAShapeLayer` masks, `CALayer.setAffineTransform` inside `CATransaction.setDisableActions(true)`,
  `minificationFilter = .trilinear`. Info.plist `CADisableMinimumFrameDurationOnPhone = true` unlocks 120 Hz
  `CADisplayLink` rates on ProMotion iPhones (no effect at 60 Hz; "not verified", ADR 0007).
- Off-main disc texture (S0.3a, build 5): `CGContext(data:width:height:bitsPerComponent:bytesPerRow:space:bitmapInfo:)`
  + `makeImage()`, Core Text (`CTFontCreateUIFontForLanguage`, `CTLineCreateWithAttributedString`; `CTLineDraw`
  and `CTFontGetAscent` no longer used), `Task.detached(priority:)`. CoreGraphics bitmap contexts are safe off the main thread (UIKit
  drawing is not); the CGImage crosses actors in an `@unchecked Sendable` box. Signatures checked by CI type-check.

## Root overlay and shared transition (spike S0.3b, 2026-12-05)
Brief A (shared disc). Same sourcing as the S0.3a section: architect/agent knowledge of the SDK, signatures checked
by the CI iOS type-check, behaviour by the device report; anything else is NOT CONFIRMED.
- `CALayer.shadowPath` (+ `shadowColor`, `shadowOpacity`, `shadowRadius`, `shadowOffset`): with an explicit path
  Core Animation does not derive the shadow from the layer's alpha, which avoids an offscreen pass (Apple's
  `shadowPath` documentation recommends it for performance). The mini / flying disc uses a layer with no contents
  and an oval `CGPath(ellipseIn:transform:)`; that a contents-less layer draws its shadow from `shadowPath` alone is
  long-standing behaviour, NOT CONFIRMED by Apple text.
- `CADisplayLink.isPaused`: a paused link does not call its target; it stays on its run loop (still `invalidate()`
  it to break the target retain). `DiscView` pauses its link while `isHidden` (overriding `UIView.isHidden`
  with `didSet`). SwiftUI `.opacity(0)` / `.hidden()` on a representable do NOT set `isHidden`: NOT CONFIRMED.
- `UIView.didMoveToWindow()`: start / stop per-view display links (as in S0.3a); `window` is `nil` after removal.
- SwiftUI `onChange(of:initial:_:)` (iOS 17+): `initial: true` also runs the action when the view appears; used to
  push the persisted pressing into `DiscModel` (never from `updateUIView`, so no state changes during a view update).
- `UserDefaults.standard.string(forKey:)`: `DiscModel` reads `vinyl.pressing`, the key `@AppStorage` writes for a
  `String`-raw-value enum (stored as its raw value string: `@AppStorage` documented behaviour for `RawRepresentable`).
- Animating a disc between sizes: a `UIView` bounds change inside a `UIView` / `UIViewPropertyAnimator` animation
  calls `layoutSubviews` once with the final bounds, and sublayer changes made there with actions disabled jump to
  the final size; animating `transform` (UIKit) or `scaleEffect` (SwiftUI) scales the layer tree on the GPU with no
  layout and no texture work. How SwiftUI animates the frame of a `UIViewRepresentable` (one final-size layout
  vs per-frame frames) is NOT CONFIRMED: brief B animates scale/position, not size.
Brief B (shell, both overlay variants), same sourcing. ADR 0018 kept the SwiftUI overlay; the entries for the UIKit
window are kept as a record and marked.
- SwiftUI `onGeometryChange(for:of:action:)` (iOS 16+ back-deployed from the iOS 18 SDK): the player reports its
  disc square with `frame(in: .global)`, the tab bar its top edge. `.global` = the main window's coordinates for
  views of the root hosting controller (not inside sheets/covers).
- `withAnimation(_:completionCriteria:_:completion:)` + `AnimationCompletionCriteria.logicallyComplete` (iOS 17):
  the completion is called when the animation is logically done (for a spring, before the last sub-pixel
  settling). Whether the completion closure is `@MainActor` / `@Sendable` in the Swift 6 SDK: NOT CONFIRMED, so
  it hops with `MainActor.assumeIsolated` (runtime check; it is called on main). Same for
  `UIViewPropertyAnimator.addCompletion` and `UIAccessibilityCustomAction(name:actionHandler:)` handlers (these two:
  **Not used since ADR 0018 (variant removed).**)
- `Animation.spring(duration:bounce:)` (iOS 17): `duration` is perceptual, the motion settles later; UIKit
  `UIViewPropertyAnimator(duration:dampingRatio:animations:)` fits the curve into `duration`. The two variants'
  0.3 s are therefore not the same curve: compare the measured totals, not the nominal duration. (UIKit animator:
  **Not used since ADR 0018 (variant removed).**)
- `@GestureState(resetTransaction:)`, `DragGesture(minimumDistance:coordinateSpace:)`, `DragGesture.Value.velocity`
  (CGSize, iOS 17): the gesture-state reset uses the snap spring, so release -> anchor is continuous.
  `onTapGesture(count: 2)` declared before `onTapGesture`: the single tap waits for the double tap to fail (a
  system delay, not measured by the transition timer). Removed in round 2, back since ADR 0018: double tap =
  play/pause. The tap lift -> command measurement existed only in the UIKit variant.
- Whether SwiftUI animates `scaleEffect` / `offset` of a `UIViewRepresentable` by updating the hosting layer every
  frame or with Core Animation animations: NOT CONFIRMED. The first-moving-frame probe reads
  `UIView.convert(_:to: nil)` at each display-link frame (exact if per frame, otherwise the commit frame).
- **Not used since ADR 0018 (variant removed).** `UIWindow(windowScene:)`, `windowLevel = UIWindow.Level(rawValue: .normal + 1)`, `isHidden = false` without
  `makeKeyAndVisible()` (the window never becomes key). A window whose `hitTest(_:with:)` returns `nil` lets UIKit
  offer the touch to the window below: widely used, NOT CONFIRMED by Apple text.
- **Not used since ADR 0018 (variant removed).** Status bar / home indicator with two full-screen windows: which window's root controller decides is NOT
  CONFIRMED; the overlay root forwards `prefersStatusBarHidden`, `preferredStatusBarStyle`,
  `prefersHomeIndicatorAutoHidden`, `preferredScreenEdgesDeferringSystemGestures` (via `childFor...`) to the main
  window's topmost controller and calls `setNeedsStatusBarAppearanceUpdate()` /
  `setNeedsUpdateOfHomeIndicatorAutoHidden()` / `setNeedsUpdateOfScreenEdgesDeferringSystemGestures()`.
- **Not used since ADR 0018 (variant removed).** `UIWindow.convert(_:from:)` / `convert(_:to:)` with another `UIWindow` (rects and points between windows).
- **Not used since ADR 0018 (variant removed).** `UIViewPropertyAnimator.stopAnimation(true)` leaves the views at their current on-screen values and does NOT call
  the completions; `CALayer.presentation()` gives the in-flight values (first moving frame of the UIKit flight).
- **Not used since ADR 0018 (variant removed).** Modal detection: `UIViewController.presentedViewController` searched in the main window's controller tree
  (`children`). That SwiftUI presents `.sheet` / `.fullScreenCover` / alerts / `ShareLink` as UIKit modal
  presentations from its hosting controllers is observed behaviour, NOT CONFIRMED by Apple text; the device test
  (Taratura sheet, "Apri il vinile" cover, share sheet) checks it.
- **Not used since ADR 0018 (variant removed).** `UIPanGestureRecognizer` (`translation(in:)`, `velocity(in:)`), `UITapGestureRecognizer.numberOfTapsRequired`,
  `require(toFail:)`, `cancelsTouchesInView = false` + `delaysTouchesEnded = false` (the view still gets
  `touchesEnded` at the lift, whose `UITouch.timestamp` starts the tap -> command measurement).
- Accessibility: SwiftUI `accessibilityAction(named:_:)` / `accessibilityAction(_:)` (in use). UIKit
  `accessibilityActivate()` override, `accessibilityCustomActions`, and VoiceOver reaching elements of a second window
  above the main one (NOT CONFIRMED; the overlay window hid under modals so it never competed with one):
  **Not used since ADR 0018 (variant removed).**
- `UIImpactFeedbackGenerator(style: .light)`, `prepare()`, `impactOccurred()`: snap tick.
- `ContentUnavailableView(_:systemImage:description:)` (iOS 17), `View.dynamicTypeSize(_:)` with a range,
  `background(_:ignoresSafeAreaEdges:)`, `accessibilityAddTraits(.isSelected)` on the tab bar buttons.
Review fixes (S0.3b):
- A system-cancelled SwiftUI gesture (call, Control Center, backgrounding) resets its `@GestureState` but does not
  call `onEnded` (documented `GestureState` behaviour: reset when the gesture ends or is cancelled). The mini uses a
  `fingerDown` `@GestureState` + `onChange(of:)` to end the session; the order of `onEnded` vs that `onChange` on
  a normal release is NOT CONFIRMED (both orders are handled).
- SwiftUI `Spring(duration:bounce:)` + `value(target:initialVelocity:time:)` (iOS 17): the in-flight position of
  the snap when the disc is re-grabbed. That `Animation.spring(duration:bounce:)` renders exactly this `Spring`
  from the transaction time is NOT CONFIRMED (error expected below one frame of motion).
- `withTransaction(_:_:)` with `Transaction.disablesAnimations = true`: the grab point replaces the running snap
  animation without animating.
Round 2 (after device test 1):
- SwiftUI skips a child's `body` when its stored inputs compare equal; references compare by identity and closures
  never compare equal (observed behaviour of SwiftUI's diffing, NOT CONFIRMED by Apple text). The player therefore
  gets references only (`VinylScreenHooks`), and the values that change at a transition start are read in a small
  child view (`ScratchDiscSlot`).
- `UserDefaults.set([Double], forKey:)` / `array(forKey:) as? [Double]`: the shell measurements
  (`ShellMeasurementRecord.encoded()`), saved after each transition / drag, every 600 frames and when
  `scenePhase` leaves `.active` (the app can be killed in the background without further callbacks).
- `statusBarHidden(_:)`, `persistentSystemOverlays(_:)`, `defersSystemGestures(on:)` with values that change at the
  END of a transition (the mounted, collapsed player must not hide the status bar).

## S0.6 recognition services (checked 2026-12-05, scout, official pages unless noted)
Common rules from the S0.4 section apply (generic User-Agent with the repo URL, one limiter per host, backoff).

### MusicBrainz (usable with conditions)
- About 1 request/s per IP; over-rate answers HTTP 503 (musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting).
- User-Agent `App/<ver> ( contact-url )` is accepted: the repo URL is enough, no email.
- Recording search fields: `recording`, `artist`, `dur` (milliseconds), `status`, `primarytype`, `secondarytype`
  (musicbrainz.org/doc/MusicBrainz_API/Search). Lucene range syntax `dur:[a TO b]` CONFIRMED by the probe
  (`reports/spike-0.md`) and used in `MusicBrainzProvider`.
- Lookup `inc=`: releases, release-groups, isrcs, artist-credits, media, tags; `fmt=json`.
- License: core data CC0, supplementary data CC BY-NC-SA 3.0 (musicbrainz.org/doc/MusicBrainz_License).
- Cover Art Archive: no key, no published limit, 503 when overused; image license NOT CONFIRMED.

### iTunes Search (matching yes, artwork display no)
- About 20 calls/min, "subject to change" (performance-partners.apple.com/search-api).
- Fielded: `entity=song`, `attribute=songTerm|artistTerm`, `limit` default 50 max 200, `country` default US.
- Terms: content is promotional, shown next to a store badge, not for entertainment; no caching of previews.
  **Consequence:** use it only as a matching witness (title/artist/duration), never as the artwork source.
- `trackTimeMillis` was seen in S0.4 responses; not restated on the terms page. Personal-use clause NOT CONFIRMED.

### AcoustID (usable with conditions)
- Free for non-commercial use; application key from acoustid.org/new-application, meant to ship with the app
  (acoustid.org/webservice). Still kept out of the public repo (CI secret or local build setting).
- 3 requests/s per user; HTTP 429 with error 14. Lookup: `fingerprint`, `duration` (seconds),
  `meta=recordings+releasegroups+compress`.
- **From 2027-01-01 lookups need a per-user user key** (error 21 otherwise): each user registers once and types it
  into Settings. Data license NOT CONFIRMED.
- Chromaprint: library LGPL 2.1, parts MIT (github.com/acoustid/chromaprint LICENSE.md). Obligations for a
  privately sideloaded static build NOT CONFIRMED. Algorithm (non-official blog oxygene.sk, 2011): 11025 Hz mono,
  4096-sample frames, 2/3 overlap, 12 chroma bins, 16 filters, 32-bit subfingerprints. A clean-room Swift port
  needs the official source as reference for exact compatibility.

### ShazamKit (device test decides)
- Catalog matching needs the ShazamKit App Service on the App ID
  (developer.apple.com/help/account/configure-app-services/shazamkit). Whether a Personal Team (free signing,
  ADR 0014) can enable it: NOT CONFIRMED; the membership comparison page does not mention App Services.
- File matching is documented: `SHSignatureGenerator.append(_:at:)` with `AVAudioPCMBuffer`, `signature()`;
  also `SHSignatureGenerator.generateSignature(from: AVAsset)`; iOS 15+.
- `SHError` codes include matchAttemptFailed, signatureInvalid, signatureDurationInvalid, invalidAudioFormat,
  internalError, audioDiscontinuity; **no throttle code**. Limits unpublished and "constantly revised"
  (Apple forums 694291, 860174). Display terms NOT CONFIRMED.
- Used by `App/Sources/Spike/ShazamLab.swift` (iOS 26 target): `SHSignatureGenerator()` + `append(_:at:)` +
  `signature()`; `SHSession().result(from:) async -> SHSession.Result` (`.match(SHMatch)`, `.noMatch`,
  `.error(Error, SHSignature)`, iOS 17+); `SHMatch.mediaItems.first?.title/.artist`. Input: 12 s read with
  `AVAudioFile`, converted by `AVAudioConverter` (`downmix = true`) to 44.1 kHz mono Float32. Accepted buffer
  formats (sample rates, channel count) NOT CONFIRMED; `signature()` does not throw (Xcode 26.6 build, 12-05).
  No entitlement key is added: the App Service is server-side per App ID (NOT CONFIRMED).
- Picking: SwiftUI `fileImporter(isPresented:allowedContentTypes:allowsMultipleSelection:onCompletion:)` with
  `[.audio]`; URLs are security-scoped (`startAccessingSecurityScopedResource()` for the whole run).
- Measured 2026-12-05 (probe run): MusicBrainz search answers 503 `{"error": "...currently busy..."}` with
  `Retry-After: 1`, `X-RateLimit-Who: search-shed`, `X-RateLimit-Zone: search` even at < 1 req/s: global load
  shedding, not our quota. The app must queue and retry later, never fail an import on it.

## Slice 2.2 diagnostics (checked 2026-12-06 by the CI build, Xcode 26.6 / Swift 6 strict, target iOS 26.0)
- `task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), …)` → `task_vm_info_data_t.phys_footprint` (bytes, what
  Jetsam counts). `mach_task_self_` compiles in Swift 6 language mode without an isolation error (CI 12-06).
- `task_vm_info_data_t.ledger_phys_footprint_peak` (`Int64`, bytes): highest footprint since the launch. Compiles
  in Swift 6 (CI run 51665680539).
- `CADisplayLink(target:selector:)` + `timestamp` / `targetTimestamp` (`DiagnosticsHUD.FrameSampler`): a frame is
  dropped when its interval exceeds 1.5 × (`targetTimestamp` − `timestamp`). The link retains its target until
  `invalidate()`.
- `UNUserNotificationCenter.requestAuthorization(options:) async throws -> Bool`, `notificationSettings() async`,
  `add(_:) async throws`, `removePendingNotificationRequests(withIdentifiers:)`,
  `UNCalendarNotificationTrigger(dateMatching:repeats:)` (signing reminder 24 h before expiry). Local
  notifications need no entitlement; delivery on a free-signed build NOT CONFIRMED until the device check.
- `SecItemCopyMatching` / `SecItemUpdate` / `SecItemAdd`, `kSecClassGenericPassword`,
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, app keychain without an access group (the profile has
  `keychain-access-groups` with a wildcard; the shared group fails with -34018, ADR 0014).
- SwiftUI `ShareLink(_:item:)` with a file `URL` (the log file) and with a `String` (the report).

## CI and toolchain (slice 2.3, checked on `macos-26` / Xcode 26.6, 2026-12-06, ADR 0023)
- `@_silgen_name("sonance_render_entry")` on a Swift definition gives it that exact symbol (`_sonance_render_entry`
  in the Mach-O); callers in Swift call it directly, so the linker keeps it. Underscored attribute: no stability
  promise, checked again by the codegen check on every push (it fails when the entry is missing).
- `Unmanaged.passUnretained(_:)` + `_withUnsafeGuaranteedRef(_:)` (stdlib, underscored): the body gets the
  instance with no retain/release in a Release build (confirmed by the codegen check, run 47644836182).
  `unowned(unsafe)` stored references did emit a retain/release pair per use.
- `UnsafeMutableAudioBufferListPointer` (CoreAudio overlay) is not inlined into client code: calling it costs a
  metadata accessor, a `_read` coroutine and indirect calls. `MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)`
  gives the offset of the first `AudioBuffer` (computed off the audio thread).
- `@_noLocks` / `@_noAllocation`: error "called function is not available in this module and can have
  unpredictable performance" for any callee whose body is not visible (C functions included), in Debug too.
- `otool -tV <binary>`: arm64 listing, labels as `name:` lines, calls as `bl <symbol>` or
  `bl 0x… ; symbol stub for: _name`. `xcrun swift-demangle` keeps one output line per input line.
- `xcrun xcresulttool export attachments --path <xcresult> --output-path <dir>` (Xcode 16+): writes the attachments
  plus a `manifest.json`.
- `xcrun simctl list devices available -j`: runtimes keyed `com.apple.CoreSimulator.SimRuntime.iOS-26-x`.
- GitHub Actions: `github.run_number` is per workflow and restarts if the workflow file is renamed. Secrets are not
  passed to workflows triggered from forks; an unset secret expands to an empty string.

## Slice 3.3 disc skin, tilt sheen, brand font (recorded 2026-12-06 before first use; target iOS 26.0)
Long-standing APIs from Apple's documentation (developer.apple.com/documentation/coremotion,
/coretext, /uikit/uifontdescriptor, /swiftui/scaledmetric); compile-checked by the CI build of this slice.
- **Core Motion** (iOS 4.0+): `CMMotionManager()` (one per app; Apple recommends a single instance),
  `isDeviceMotionAvailable`, `deviceMotionUpdateInterval` (seconds; 1/30 here), `startDeviceMotionUpdates(to:
  OperationQueue, withHandler: (CMDeviceMotion?, Error?) -> Void)`, `stopDeviceMotionUpdates()`.
  `CMDeviceMotion.gravity: CMAcceleration` (x right, y toward the top of the screen, z out of the screen, in g;
  portrait upright = (0, -1, 0)), `CMLogItem.timestamp` (seconds since boot). No permission prompt for device
  motion (only `CMMotionActivityManager` / pedometer need `NSMotionUsageDescription`). Handler on `.main` here:
  ~30 small callbacks/s, the work is one layer transform.
- **Core Text glyph layout** (iOS 3.2+, thread-safe): `CTLineCreateWithAttributedString`,
  `CTLineCreateTruncatedLine(_:_ width: Double, _: CTLineTruncationType, _ token: CTLine?)`,
  `CTLineGetTypographicBounds`, `CTLineGetGlyphRuns -> CFArray of CTRun`, `CTRunGetGlyphCount`,
  `CTRunGetGlyphs(_:CFRange,_:UnsafeMutablePointer<CGGlyph>)`, `CTRunGetPositions(... CGPoint)`,
  `CTRunGetAdvances(... CGSize)`, `CTRunGetAttributes` (the run's `kCTFontAttributeName` = `CTFont`),
  `CTFontDrawGlyphs(_:_ glyphs:_ positions:_ count:_ context:)`. `kCTKernAttributeName` (points) = tracking.
- **Fonts from data** (iOS 13+): `CTFontManagerCreateFontDescriptorFromData(CFData) -> CTFontDescriptor?` (no
  registration, usable off the main thread), `CTFontDescriptorCreateCopyWithAttributes`,
  `CTFontCreateWithFontDescriptor`. `kCTFontVariationAttribute`: dictionary axis tag (4CC as `NSNumber`) ->
  value. `UIAppFonts` (Info.plist, file names relative to the bundle) registers the font for UIKit/SwiftUI.
- **Fraunces axes** (read from the file's `fvar`, 2026-12-06): `opsz` 9-144 default 9, `wght` 100-900
  **default 900**, `SOFT` 0-100 default 0, `WONK` 0-1 **default 1**. The default instance is "9pt Black": every
  use must set all four axes (wght per role, SOFT 100, WONK 0, opsz = point size). Family name "Fraunces".
  4CC: `opsz` 0x6F70737A, `wght` 0x77676874, `SOFT` 0x534F4654, `WONK` 0x574F4E4B.
- **UIKit / SwiftUI fonts:** `UIFontDescriptor(fontAttributes: [.family: "Fraunces",
  UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [...]])`,
  `UIFont(descriptor:size:)`, SwiftUI `Font(UIFont)` (iOS 13+). Dynamic Type: `@ScaledMetric(relativeTo:)`
  (iOS 14+) scales the size; the font is rebuilt from the scaled size.
- **Also new in 3.3** (UIKit / SwiftUI, long-standing): `UIAccessibility.reduceMotionStatusDidChangeNotification`
  (iOS 8+), `UserDefaults.didChangeNotification` (posted on the thread that changed the defaults; observed with
  `queue: .main`), `UIApplication.didBecomeActiveNotification` / `willResignActiveNotification`,
  `UINavigationBar.appearance().largeTitleTextAttributes` / `titleTextAttributes` (iOS 11+ / 5+; honoured by
  SwiftUI `NavigationStack` titles), `UIFontMetrics(forTextStyle:).scaledValue(for:)` (iOS 11+),
  SwiftUI `.preferredColorScheme(_:)` (iOS 13+), `.scrollContentBackground(.hidden)` (iOS 16+),
  `.listRowBackground(_:)` / `.listRowSeparatorTint(_:)` (iOS 13+ / 15+), `@Bindable` (iOS 17+).

## SQLite C API (slice 4.0, ADR 0029, recorded 2026-12-08 before first use; target iOS 26.0)
Source: sqlite.org C/C++ interface reference; every function below is far older than SQLite 3.37 (iOS 26 and
Ubuntu noble's 3.45 are newer). Reached through `src/CSQLite` (`module.modulemap`, `link "sqlite3"`): the Apple SDKs
ship `sqlite3.h` + `libsqlite3.tbd`; Linux CI installs `libsqlite3-dev` when the image lacks the header.
- Open/close: `sqlite3_open_v2(_:_:flags:nil)` (READWRITE | CREATE), `sqlite3_extended_result_codes`,
  `sqlite3_close_v2` (safe with unfinalized statements: closes when the last one is finalized), `sqlite3_busy_timeout`.
- Statements: `sqlite3_prepare_v2`, `sqlite3_step`, `sqlite3_reset`, `sqlite3_clear_bindings`, `sqlite3_finalize`,
  `sqlite3_exec` (multi-statement scripts, no callback), `sqlite3_get_autocommit`, `sqlite3_changes`,
  `sqlite3_last_insert_rowid`, `sqlite3_libversion`.
- Binding (1-based): `sqlite3_bind_int64/double/null`, `sqlite3_bind_text` / `sqlite3_bind_blob` with an explicit byte
  count and `SQLITE_TRANSIENT`, `sqlite3_bind_zeroblob(_, _, 0)` for an empty `Data` (a nil base address would
  bind NULL), `sqlite3_bind_parameter_count`.
- Columns (0-based): `sqlite3_column_type/int64/double/text/blob/bytes/count/name`; read `_bytes` after `_text` /
  `_blob` (the documented order).
- Errors: `sqlite3_extended_errcode`, `sqlite3_errmsg` (SQL fragments and column names, never bound values).
- Gotcha, Swift: `SQLITE_TRANSIENT` is a C macro Swift does not import; built as
  `unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)` (GRDB idiom) inside a function,
  because a global stored function pointer is not Sendable under Swift 6.
- Gotcha, PRAGMAs: `journal_mode=WAL` is persistent per file and returns the mode actually set (in-memory DBs answer
  `memory`); `foreign_keys` is per connection and a no-op inside a transaction (so not inside a migration).
- FTS5: detected by creating a temp virtual table. Simulator value from `DatabaseEngineTests`; device value NOT
  CONFIRMED until the first install after C4 (Diagnostics report line "Database").

## Library text keys and app wiring (slice 4.1, recorded 2026-12-08; target iOS 26.0)
- `StringProtocol.precomposedStringWithCanonicalMapping` (NFC; Foundation, iOS 2.0+) and
  `StringProtocol.folding(options: String.CompareOptions, locale: Locale?) -> String` (iOS 2.0+): both exist in
  swift-corelibs-foundation, so `SearchKey` (SonanceCore) builds and is tested on Linux. Diacritic folding is applied
  only to Latin and Greek bases (`.diacriticInsensitive` alone would merge distinct Japanese/Cyrillic/Indic names).
  Source: Apple Foundation reference; Linux behaviour CONFIRMED by the Linux CI tests of slice 4.1.
- `FileManager.url(for:in:appropriateFor:create:)` (iOS 4.0+) for Application Support, `URL.appending(path:directoryHint:)`
  (iOS 16+). A `CocoaError`'s description includes `NSFilePath`: Diagnostics shows only its domain and code.
- `Task.detached(priority:operation:)` (Swift 5.5+) opens the library off the main actor at launch.

## Import UI (slice 4.2, recorded 2026-12-08; target iOS 26.0)
- SwiftUI `fileImporter(isPresented:allowedContentTypes:allowsMultipleSelection:onCompletion:)` with `UTType.folder`
  (single) and `UTType.audio` (multiple): one modifier whose types and selection mode follow a `@State` (two
  `fileImporter`s on one view are a known SwiftUI trap). NOT CONFIRMED on device until the first run.
- `View.swipeActions(edge:allowsFullSwipe:content:)` (iOS 15), `Text(_:format: .byteCount(style:))` (iOS 15),
  `ViewThatFits(in:)` (iOS 16), `ContentUnavailableView(_:systemImage:)` (iOS 17). The UI tests use `-import.demo`.

## Import pipeline (slice 4.2, ADR 0030; recorded 2026-12-08; target iOS 26.0)
Availability from the Apple documentation JSON (developer.apple.com, 2026-12-08); all of these compiled in the CI
Release build of `dcfd891` (Xcode 26.6, Swift 6 strict). Device behaviour is NOT CONFIRMED until the post-C4 run.
- CryptoKit `SHA256()` (iOS 13), `update(data:)` and `finalize() -> SHA256.Digest` (iOS 13): incremental hash while
  copying to `Staging/` (`ImportWorker`), so a file is read once for copy + content hash.
- `FileHandle(forReadingFrom:)` / `(forWritingTo:)` (iOS 4), `seek(toOffset:) throws` (iOS 13), `read(upToCount:)
  throws -> Data?` (iOS 13.4): throwing variants only; nil or empty `Data` = end of file. Partial key = size +
  first/last 1 MiB.
- `NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt:options:error:byAccessor:)` (iOS 5): synchronous,
  called off the main actor; needed for files of File Provider / SMB sources.
- `URL.startAccessingSecurityScopedResource() -> Bool` (iOS 8), balanced by `stop…` in `ImportAccess.end()`.
  `bookmarkData(options:includingResourceValuesForKeys:relativeTo:)` (iOS 8) with `options: []`
  (`.withSecurityScope` is macOS only: on iOS a bookmark of a scoped URL carries the scope) and
  `URL(resolvingBookmarkData:options:relativeTo:bookmarkDataIsStale:)` to resume a batch after a relaunch; a
  bookmark that no longer resolves fails the rest of the batch as unreadable. Stale bookmarks are not refreshed
  (NOT CONFIRMED whether iOS needs it for SMB shares).
- `AVURLAsset(url:)` + `load(.hasProtectedContent)` (async `load(_:isolation:)`, iOS 15; `hasProtectedContent` iOS
  4.2): DRM files go to the Inbox as `drm`.
- `AVAudioFile(forReading:)` (iOS 8), `length`, `processingFormat`, `framePosition`, `read(into:frameCount:) throws`
  (iOS 8): validation opens the file and decodes its tail (truncated files are rejected).
- ImageIO `CGImageSourceCreateWithData`, `CGImageSourceCreateThumbnailAtIndex(_:_:_:) -> CGImage?` (iOS 4) with
  `kCGImageSourceCreateThumbnailFromImageAlways`, `…WithTransform`, `kCGImageSourceShouldCacheImmediately`,
  `kCGImageSourceThumbnailMaxPixelSize`: the cover is decoded small for the palette, never at full size.
- `URLResourceValues.isExcludedFromBackup: Bool?` (iOS 8), set with `setResourceValues` on `Audio/`, `Staging/`
  and every stored file (ADR 0022 #2).
- `URLResourceValues.volumeAvailableCapacityForImportantUsage: Int64?` (iOS 11, key
  `.volumeAvailableCapacityForImportantUsageKey`): a storage error is shown as "Spazio esaurito" only below 200 MB.

## Recognition network (slice 4.3, ADR 0031; recorded 2026-12-08; target iOS 26.0)
Availability from the Apple documentation JSON (2026-12-08). `SonanceServices` also builds on Linux CI.
- `URLSession.data(for:delegate:) async throws -> (Data, URLResponse)` (iOS 15) on a session made from
  `URLSessionConfiguration.ephemeral` (iOS 7): no cookies, no URL cache, 20 s request timeout. On Linux the type
  lives in `FoundationNetworking` (`#if canImport(FoundationNetworking)`); whether `URLSession` is `Sendable` there
  differs by release, so the session sits in a small box with an explained `@unchecked Sendable`. `URLError.Code.dnsLookupFailed`
  compiles on Linux (CI green since slice 4.3).
- `URLComponents` (iOS 8) and RFC 3986 percent-encoding for query values; Lucene special characters escaped in
  MusicBrainz search terms.
- `ContinuousClock` (iOS 16): per-host spacing keeps counting while the device sleeps.
- CryptoKit `SHA256.hash(data:)` (iOS 13): metadata-cache key of a URL (the URL itself is never stored).
- SwiftUI: `ContentUnavailableView` (iOS 17), `confirmationDialog` (iOS 15), `textInputAutocapitalization` (iOS 15),
  `onChange(of:initial:_:)` two-parameter form (iOS 17), `@AppStorage` (iOS 14) for the "Metadati online" switches.
- `UIApplication.beginBackgroundTask(withName:expirationHandler:) -> UIBackgroundTaskIdentifier` (iOS 7; the handler
  is `@MainActor @Sendable` in the iOS 26 SDK) and `endBackgroundTask(_:)` (iOS 4): `ImportCoordinator` asks for
  the short background time while a batch runs; on expiry it requests the pause and ends the task inside the
  handler (the grace period ends when the handler returns).

## Library browsing (slice 4.4, ADR 0032; recorded 2026-12-08; target iOS 26.0)
Availability from the Apple documentation JSON (2026-12-08).
- ImageIO `CGImageDestinationCreateWithData(_:_:_:_:)` (iOS 4) + `CGImageDestinationAddImage` / `Finalize`, type
  `UTType.jpeg.identifier` (UniformTypeIdentifiers, iOS 14), `kCGImageDestinationLossyCompressionQuality` 0.85:
  embedded covers saved as 600 px JPEG. Thumbnails: `CGImageSourceCreateThumbnailAtIndex` with
  `kCGImageSourceThumbnailMaxPixelSize` = points × display scale, decoded off the main actor, kept in `NSCache`.
- `UIImage` conforms to `Sendable` (documentation relationships, 2026-12-08): decoded images cross actors.
- SwiftUI: `accessibilityRotor(_:entries:)` with `AccessibilityRotorEntry(_:id:in:)` and
  `accessibilityRotorEntry(id:in:)` (iOS 15/16): the A–Z letters as a VoiceOver rotor. NOT CONFIRMED on the device:
  that the rotor reaches rows `List` has not rendered yet (check in 4.5 with VoiceOver).
- `sensoryFeedback(_:trigger:)` (iOS 17) for the A–Z strip ticks; `ContentUnavailableView.search(text:)` (iOS 17);
  `searchable(text:prompt:)`, `ScrollViewReader.scrollTo(_:anchor:)`, `contentMargins(_:_:for:)` (iOS 17).
- Swift 6.2 `@concurrent` on async functions that must leave the caller's actor (list page conversion, decoding).
- XCTest (UI tests only): `XCUIElementAttributes.hasKeyboardFocus` (Xcode 7+), used as the predicate
  `hasKeyboardFocus == true` on `searchFields`. On iOS 26 tapping a toolbar `.searchable` field presents a second,
  focused search field (seen in CI run 48367615242): type into the focused one.

## Backup and restore (slice 4.5, ADR 0033; recorded 2026-12-12; target iOS 26.0)
Existence and availability checked by the compiler (deployment target 26.0, CI) and by tests where noted.
- SQLite `VACUUM INTO ?` (SQLite 3.27, 2019; the system SQLite of iOS 26 is newer): consistent snapshot of the
  live WAL database in one read transaction; `user_version` travels with it (`SnapshotTests`, Linux and macOS CI).
- `FileManager.replaceItemAt(_:withItemAt:backupItemName:options:) -> URL?` (iOS 4 as `replaceItemAtURL`): the
  restored database and repaired audio files replace the live ones atomically on the same volume.
- `UIApplication.isIdleTimerDisabled` (iOS 2): on while a backup or a restore copy runs, off when it ends.
- `UIApplication.beginBackgroundTask(withName:expirationHandler:)`: as in the import (above), for the copy.
- `NSFileCoordinator` reading and writing on the folder the user picks (`fileImporter` with `[.folder]`, iOS 14):
  NOT CONFIRMED on an SMB share or a file provider; device check of 4.5.

## Player and queue (slice 5.0, ADR 0036; recorded 2026-12-14; target iOS 26.0)
Existence and availability checked by the compiler (deployment target 26.0, CI run 49381005549).
- MediaPlayer: `MPRemoteCommandCenter.nextTrackCommand` / `previousTrackCommand` (iOS 7.1),
  `changePlaybackPositionCommand` with `MPChangePlaybackPositionCommandEvent.positionTime` (iOS 9.1);
  `MPNowPlayingInfoPropertyPlaybackQueueIndex` / `PlaybackQueueCount` (iOS 5), `MPMediaItemPropertyAlbumTitle`.
  NOT CONFIRMED on the device: the lock-screen scrubber appears once `changePlaybackPositionCommand` has a target
  (checklist 5.0 #13).
- SwiftUI: `contextMenu(menuItems:)` (iOS 13) on the track rows; `List` `onMove(perform:)` / `onDelete(perform:)`
  with `EditButton()` (iOS 13) in the queue sheet; `Menu` with `Section` and `Toggle` items (iOS 14/15);
  `sensoryFeedback(.selection, trigger:)` (iOS 17) for the scrub ticks; `accessibilityAdjustableAction` (iOS 13).
- Foundation `DateComponentsFormatter` with `unitsStyle = .full` (iOS 8): the spoken track position.
- `JSONEncoder` / `JSONDecoder` of the Core `QueueSnapshot` (Codable, stdlib + Foundation, Linux-tested round trip).

## Disc of the track and splash (slice 5.1, ADR 0037; recorded 2026-12-15; target iOS 26.0)
To be confirmed by the compiler (deployment target 26.0) at the slice's CI run.
- QuartzCore: `CATransition` with `type = .fade` and `CAMediaTimingFunction(name: .easeInEaseOut)` (iOS 2) added to
  the disc layer before its `contents` changes: the GPU cross-fades the two textures. NOT CONFIRMED on the device:
  the per-frame rotation (layer transform) keeps running smoothly during the 0.4 s fade (checklist 5.1).
- UIKit `UIAccessibility.isReduceMotionEnabled` (iOS 8): no fade, short splash.
- ImageIO `CGImageSourceCreateThumbnailAtIndex` (already used, ADR 0032 #5) now also decodes the label cover and the
  palette computed at the first play (`CoverImage`).

## Product mini-vinyl (slice 5.2, ADR 0038; recorded 2026-12-16; target iOS 26.0)
Compiled by CI run 49891261270 (Release build green); behaviour to confirm on the device (checklist 5.2).
- SwiftUI `onScrollPhaseChange(_:)` (iOS 18): `ScrollPhase.decelerating` = a fling, drives the disc's translucency.
- SwiftUI `@Entry` in `EnvironmentValues` (iOS 18) for `\.miniVinylInsets` and the scroll reporter.
- SwiftUI `onLongPressGesture(minimumDuration:maximumDistance:perform:)` (iOS 13): used in 5.2, removed in 5.2b (the
  menu showed only on lift, because the long press waited for the tap gestures to fail).
- 5.2b: one `DragGesture(minimumDistance: 0, coordinateSpace: .global)` (`Value.time`, `.location`, iOS 13) feeds the
  pure `MiniVinylPress` machine (tap, double tap, move, hold → menu, slide → select); `sensoryFeedback(_:trigger:
  condition:)` (iOS 17) for the selection tick. Confirmed by hand on the device (IPA #47, 12-19).
- SwiftUI `SensoryFeedback.impact(weight:)` (iOS 17), `accessibilityAction(.escape)` (iOS 13),
  `AnyTransition.scale(scale:)`.
- UIKit `UIApplication.willResignActiveNotification` / `didBecomeActiveNotification`: inactive time is not paced.

## Ratings, lock screen, sleep timer (slice 5.3a, ADR 0039; recorded 2026-12-19; target iOS 26.0)
Compiled by CI run 50412800537 (Release build green); behaviour to confirm on the device (checklist 5.3a).
- MediaPlayer: `MPRemoteCommandCenter.skipForwardCommand` / `skipBackwardCommand` with `preferredIntervals` (iOS 7.1),
  `likeCommand` (`MPFeedbackCommand.isActive`, `localizedTitle`, iOS 7.1), `MPRemoteCommand.isEnabled`,
  `MPMediaItemArtwork(boundsSize:requestHandler:)` (iOS 10). NOT CONFIRMED: the system shows `likeCommand`; headset
  double / triple press with the track commands disabled.
- AVFAudio: `AVAudioMixerNode.outputVolume` of `mainMixerNode` (iOS 8), changed every 50 ms from the main actor.
- Darwin `clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)`: seconds that also run while the device sleeps.
- SwiftUI: `accessibilityActions(_:)` (iOS 16), `sensoryFeedback(.success, trigger:)` (iOS 17), `AppStorage` with a
  `RawRepresentable` String enum (iOS 14).
- SQLite: `ALTER TABLE ... ADD COLUMN` with `NOT NULL DEFAULT` and `CHECK` on a STRICT table (3.37+).

## Equalizer screen, output stage (slice 5.3b, ADR 0040; recorded 2026-12-19; target iOS 26.0)
Compiled by CI run 50532253521 (all jobs green); behaviour to confirm on the device (checklist 5.3b).
- AVFAudio: `AVAudioUnitEQ` is no longer used; `AVAudioSourceNode` connects straight to `mainMixerNode`
  (`connect(_:to:fromBus:toBus:format:)`). Offline test: a source node at 44.1 kHz into a 48 kHz mixer works.
- SwiftUI: `accessibilityAdjustableAction(_:)` (iOS 13), `gesture(_:including:)` with `GestureMask` (iOS 13),
  `GestureState` to see a cancelled drag (no `onEnded` then), `DynamicTypeSize.isAccessibilitySize` (iOS 15),
  `Slider(value:in:step:onEditingChanged:)`.
- Foundation: `UserDefaults.removePersistentDomain(forName:)` in tests; `FormatStyle` `.number.precision(_:)`.
- XCTest UI: `XCUIElement.adjust(toNormalizedSliderPosition:)`.

## Self-test (slice 5.4; recorded 2026-12-19; target iOS 26.0)
Compiled and run by CI (50621031256: audit, self-test to its result). On the device (checklist 5.4): the scroll by
`contentOffset`, the idle timer and `outputLatency`.
- XCTest UI: `XCUIApplication.performAccessibilityAudit(for:_:)` (iOS 17), `XCUIAccessibilityAuditIssue`
  (`element`, `auditType`, `compactDescription`); returning true from the handler ignores the issue.
- UIKit: `UIView.hitTest(_:with:)` with a nil event to find the list under a point; `UIScrollView.contentOffset` set per
  frame on SwiftUI's `List` (no `onScrollPhaseChange` expected); `UIApplication.isIdleTimerDisabled`.
- AVFAudio: `AVAudioSession.outputLatency` added to the first buffer's host time (play to sound).
- AVFAudio (slice 5.4b, ADR 0042): `AVAudioEngine()`, `prepare()` and
  `AVAudioSession.setCategory` off the main thread, before the engine is shared. NOT CONFIRMED
  on the device: how much of the first play this takes away (checklist 5.4b).

## Player menu, output button, IO buffer (slice 5.5, ADR 0043; recorded 2026-12-20; target iOS 26.0)
From the SDK and Apple's documentation as remembered; compiled by CI run 50662289900 (all jobs green). To confirm on the
device (checklist 5.5): everything about sound and outputs.
- AVKit: `AVRoutePickerView` (iOS 11): `tintColor`, `activeTintColor`, `prioritizesVideoDevices` (iOS 13). It opens the
  system's list by itself. NOT CONFIRMED: its own VoiceOver label ("AirPlay") in Italian.
- UIKit: `UIActivityViewController(activityItems:applicationActivities:)`, `completionWithItemsHandler`
  (activity type nil and not completed = closed by the user). Hosted in a SwiftUI `.sheet`.
- SwiftUI: `NavigationStack(path:)`, `navigationDestination(for:destination:)`, `NavigationLink(value:label:)` (iOS 16);
  `sheet(item:)`; `LabeledContent` (iOS 16).
- Foundation: `URL.temporaryDirectory` (iOS 16), `FileManager.copyItem(at:to:)` (a clone on APFS),
  `ByteCountFormatStyle` (`.byteCount(style:)`).
- `AVAudioSession.setPreferredIOBufferDuration` while music plays, at lock and unlock. NOT CONFIRMED: no click from 2.5 ms to
  the system's buffer; whether a request on an inactive session has any effect on other apps.

## Slice 5.6 (hand on a paused record, ADR 0044)
- `AVAudioSession.isOtherAudioPlaying: Bool` (iOS 6): true for any other audio, also a mixable (ambient) app. Apple suggests
  `secondaryAudioShouldBeSilencedHint`, which ignores mixable apps; here the wider one is wanted: our activation is not
  mixable, so it would silence those too. Source: Apple docs, read 2026-12-20. NOT CONFIRMED: its value on the device just
  after another app stops.

## Slice 9.0 (memory of the decoded windows, play over another app, ADR 0054, 0055; read 2026-12-26)
- `madvise(_:_:_:)` with `MADV_FREE_REUSABLE` (7) and `MADV_FREE_REUSE` (8), `<sys/mman.h>`, public header; the `madvise(2)` man page does not
  describe them. In Apple's published kernel source (`apple-oss-distributions/xnu`: `bsd/kern/kern_mman.c`, `osfmk/vm/vm_map.c`,
  `osfmk/arm/pmap/pmap.c`) the first leads to `vm_map_reusable_pages`, and the pmap debits `phys_footprint` for each internal page at once.
  The range must be aligned to pages. NOT CONFIRMED on the device (`selftest: memory`, `audio=` against `now=`).
- `mmap(nil, _, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)`: failure is `MAP_FAILED` (-1), a macro Swift may not import, hence the
  comparison with the bit pattern.
- `AVAudioSession.setActive(false, options: .notifyOthersOnDeactivation)` (iOS 6): the interrupted app is told it may play again; whether it
  does is its own choice. NOT CONFIRMED: an activation off the main actor leaves the screen free while other code reads the session.
- `BGTaskScheduler.cancelAllTaskRequests()` (iOS 13): used once at launch for the requests of IPA #63 and before.

## Own artist photo (ADR 0045 #7)
- PhotosUI: `View.photosPicker(isPresented:selection:matching:preferredItemEncoding:)` and
  `PhotosPickerItem.loadTransferable(type:)` with `Data` (iOS 16). The picker runs in another process: no photo-library
  permission and no usage string. NOT CONFIRMED: how long a picture that is only in iCloud takes.
- SwiftUI: `MagnifyGesture` (iOS 17), `simultaneously(with:)`, `accessibilityAdjustableAction` (iOS 13).

## Playlists (slices 7.1-7.2, ADR 0048; from memory, to be proved by the compiler and the UI tests)
- SwiftUI: `EnvironmentValues.editMode: Binding<EditMode>?`, `EditMode.isEditing`; `DynamicViewContent.onMove(perform:)` and
  `onDelete(perform:)`, nil = not allowed (iOS 13); `@FocusState`, `focused(_:)`, `submitLabel(_:)`, `onSubmit` (iOS 15).
- SwiftUI: `MutableCollection.move(fromOffsets:toOffset:)`, `remove(atOffsets:)` (iOS 13).
- UIKit: `UIAccessibility.post(notification: .announcement, argument:)`: VoiceOver reads the text without moving the focus.

## Statistics, postcard, even volume (slices 7.3-7.4, ADR 0049, 0050; from memory, to be proved by the compiler)
- Swift Charts (iOS 16): `Chart`, `BarMark`, `AxisMarks`, `AxisValueLabel`, `chartXScale(domain:)`; `chartXSelection(value:)` (iOS 17).
  Accessibility: `AXChartDescriptorRepresentable`, `accessibilityChartDescriptor(_:)` (iOS 15).
- `NSPhotoLibraryAddUsageDescription`: "Save Image" in the share sheet needs it, the app is closed by iOS without it. Confirmed on the
  device (IPA #61, 12-24).
- ImageIO: `CGImageDestinationCreateWithURL`, IPTC caption and TIFF description. Core Text: `CTLineGetBoundsWithOptions`, `CTLineDraw`.
- `UIApplication.significantTimeChangeNotification`: midnight, another time zone, a clock set by hand.
- `AVAudioFile.read(into:frameCount:)` over a whole file, off the main actor, for the loudness. NOT CONFIRMED: seconds per track on
  the device.
- `AVAudioPlayer(data:)` with `numberOfLoops = -1` and `setVolume(_:fadeDuration:)` for the run-out groove, beside the paused engine. Confirmed
  by ear on the device (IPA #61, 12-24).

## Settings (slice 7.5)
- `UIPrefersShowingLanguageSettings` (Info.plist, Boolean): the Language row of the app in iOS Settings even with one language on the
  phone. Source: Apple Developer Forums thread 721302 only, not in the reference. Confirmed on the device (IPA #61, 12-24).
- `UIApplication.openSettingsURLString` (iOS 8): opens Sonance's own page in iOS Settings.

## Discover (Phase 8, ADR 0051; read and tried on 2026-12-24)
**Internet Archive** (no key; tried with plain GET requests)
- Search: `https://archive.org/advancedsearch.php?q=<Lucene>&fl[]=<field>&sort[]=downloads desc&rows=<n>&page=<n>&output=json` →
  `response.numFound`, `response.docs[]`. Fields used: identifier, title, creator, licenseurl, date, downloads, item_size, subject. `creator`
  and `subject` are a string or an array, or missing. Sorted paging stops at 10,000 results.
- Query that works: `mediatype:audio AND licenseurl:*creativecommons.org* AND collection:netlabels AND (subject:jazz)`. Counts: all
  61,667 · without ND 25,764 · hip-hop 1,461 · ambient 14,604 · jazz 1,510 · techno 5,020 · rock 3,812 · folk 1,512 · lo-fi 1,422 ·
  electronic 11,341 · punk 1,481 · classical 450 · reggae or dub 1,445 · experimental 15,707 · funk 456 · soul 170 · indie 1,438 · world 423.
- `licenseurl` is `http://` or `https://`, 1.0 to 4.0, and can be `publicdomain/mark/1.0/`.
- Item: `https://archive.org/metadata/<identifier>` → `metadata`, `files[]` (name, format, size, length as "04:29" or "264.71", title, artist,
  track, source = original | derivative). 0.7-3.1 s each. Of 20 popular items 18 have original MP3 ("VBR MP3", "320Kbps MP3",
  "192Kbps MP3"), 17 with title and artist on every file; one has no audio, one only derivatives. Some hold the same track in
  FLAC and MP3; some are collections of 48-94 tracks, up to 1.5 GB. Take one format per track.
- Files: `https://archive.org/download/<identifier>/<file name, percent-encoded>`: a redirect to a data server, then 200, or 206 with
  `Range`. About 10 MB for a 4-minute VBR MP3. Cover: the original JPEG/PNG of the item (names vary: front, cover, `__ia_thumb.jpg`);
  thumbnail `https://archive.org/services/img/<identifier>` (below).
- Manners (`archive.org/developers/bots.html`): a descriptive User-Agent; honour 429 and `Retry-After`. No number published: 1 request/s.
- Terms (`archive.org/about/terms`, read in a browser on 12-24): still the text of 31 Dec 2014. Access is "granted for scholarship and
  research purposes only", and also: "If a Creative Commons or other license has been declared for particular material on the Archive,
  to the extent you trust the declaration and declarer [...], you may use the content according to the terms and conditions of the
  applicable license". It forbids "to collect or store personal data about anyone": the item's `uploader` (an email) and `reviews`
  are never decoded nor cached, and the `fav-<user>` collections are skipped.
- **Tried for slice 8.0 (12-24, 400 items of 8 years, 31 opened):**
  - No random order (`__random` answers `{"error": "[UNSUPPORTED_SORT] ..."}` with status **200**). A sorted search past place 10,000 answers
    507. `publicdate` exists on every item and no year has more than 5,128 records, so year + page reaches all of them. `rows=0` counts.
  - `format:("VBR MP3" OR ...)` works: 58,408 records. With `item_size` up to 1 GB: hip-hop 1,550 · jazz 1,352 · house 2,197 · ambient
    13,369 · reggae or dub 1,309 · classical or piano 847 · funk or soul 547 · world 536. Words: Latin
    accents are ignored, Cyrillic and Japanese marks are not; "don't" is one word; a bare `NOT` is an error. `"MP3"` alone also matches
    "64Kbps MP3".
  - 13% have no `creator`: the title says it ("[ABC012] Artist - Title"); after `DiscoverNames` 2% are left without. Some titles are
    UTF-8 read as Latin-1. 5 of 31 have only WAV or FLAC, with an MP3 made by the site (`source: derivative`, `original: <file>`).
  - A missing item answers `{}` with 200. An item answer is 3-55 KB. `services/img/<id>`: a JPEG of 12-24 KB in 0.7-2 s. At most 180 px wide, not always
    square, `Cache-Control: max-age=300` (12-25): the app reuses its copy without asking.
  - **Speed (one evening, from the PC at home):** a search 0.7-11 s, an item 0.7-4 s (median 1.1), a whole track of 5-12 MB **5-25 s (median 14),
    once 65 s**; the server alone takes 2-13 s to begin.

**Apple APIs of the pages** (slice 8.1; compiled for iOS 26 and exercised by the UI tests, run 51688178787)
- `URLSessionDataDelegate` with a session-wide delegate: `didReceive data` counts the bytes, `didCompleteWithError` always comes, also after
  `cancel()`. `URLRequest(url:cachePolicy: .returnCacheDataElseLoad)` with `URLCache(memoryCapacity:diskCapacity:directory:)`.
- `UIImage.preparingThumbnail(of:)`, `AnyLayout`, `.refreshable`, `.onSubmit(of: .search)`, `DynamicProperty` with `@AppStorage` inside.

Apple APIs used by the guest tracks (slice 8.2), compiled for iOS 26 in run 51758817089; behaviour on a device NOT CONFIRMED:
- `URLSessionDownloadTask` + `URLSessionDownloadDelegate` (`didWriteData`, `didFinishDownloadingTo`: the file is gone when it returns, so it is
  moved there and then), `NWPath.isExpensive` / `isConstrained`, `UIApplication.beginBackgroundTask(withName:expirationHandler:)`.

Apple APIs used to add a record (slice 8.3), behaviour on a device NOT CONFIRMED: `withObservationTracking(_:onChange:)` (iOS 17: fires once,
before the change is visible, so the keeper reads again in a new task), `AccessibilityNotification.Announcement(_:).post()` (iOS 17).

**YouTube** (not used; `developers.google.com/youtube/terms/developer-policies`, `.../required-minimum-functionality`)
- No "background player, meaning a player that is not displayed in the page, tab, or screen that the user is viewing"; no separated audio,
  no download, nothing in front of the player; at least 200 x 200 px; `Referer: https://<bundle id>`.
- Exactly one API project per API client; no credentials in open source projects; each embedded video's Made for Kids status must be looked
  up; stored data at most 30 days. Quota since 2026-06-01: 100 `search.list` calls a day in a bucket of their own, 10,000 units for the
  rest (SPEC 11 says 100 units a search: outdated).

**Audius** (backlog; `audius.co/documents/ApiTerms.pdf`, 2 July 2025): "you may only use session-based caching [...] any cached content [...]
must become inaccessible and unavailable upon termination of the respective session". `api.audius.co/v1/tracks/search?query=` and
`/v1/tracks/<id>/stream` answer without a key (MP3, about 320 kbps, ranges).

**Jamendo** (not used; `devportal.jamendo.com/api_terms_of_use`, 17 Sept 2013): "Applications must not be specifically designed to cache the
content nor offering an offline access to the content". Quote read through a summary, not verbatim.
