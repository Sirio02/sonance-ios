import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore
import UIKit

/// The one disc of the app (SPEC 4.1 / 7.6): the mini-vinyl, the disc that flies during the
/// transition and the player's scratch disc all draw the same `CGImage` at the same angle, so the
/// hand-off between them shows no jump.
///
/// - What it shows (slice 5.1, ADR 0037): the current track (`setTrack`, nil = empty queue = the brand disc) in
///   the user's pressing mode (`setMode`, persisted), decided by `PressingResolver`; or a laboratory fixture
///   (`setLabFixture`, Strumenti di misura → Taratura, not persisted). Each decision becomes a `DiscRenderRequest`.
/// - Texture: one `DiscSkin` render (ADR 0012; v1 = `StandardDiscSkin`, I-09 label with the cover at its centre)
///   per request at the "player" pixel size, the largest size requested so far (256...1024 px; 1024 when
///   something needs a texture before any request). Cover decode and render run off the main thread, the
///   result is applied on the main actor; a result superseded by a newer request is dropped (generation check).
///   The last few textures are cached (key: skin + request + pixels), and the NEXT track's texture is rendered
///   ahead (`prepare`), so a gapless crossing applies it from the cache. Resizing a view never asks for a new
///   texture: views scale the layer.
/// - A render (current or prepared) is not started while a scratch gesture is active (it keeps a core busy for
///   tens of ms): it runs when the last gesture ends.
/// - Track change: observers are told to cross-fade (`fadeDuration`) when the content changed, there was an image
///   before and Reduce Motion is off; never for the first image or a size-only re-render.
/// - Angle: `audioAngle(engine:at:)` is the audio playhead heard at a given host time (SPEC 7.2);
///   `drawnAngle` is the angle the scratch view last drew (it follows the finger and, with Reduce
///   Motion, does not rotate on its own), the starting point of any other disc.
///
/// - Patina (I-05): the marks of the listens. The level is read when the disc takes the track and stays for as long as
///   the track is on it; the next track's is read ahead. A take waits for the library at most `patinaPatience`.
/// - Locked groove (I-04): while it turns by itself (`beginRunOut`) the angle comes from `RunOutSpin`, not from the engine.
///
/// Texture observers are plain closures, called on the main actor: UIViews get the new image
/// without going through SwiftUI. Only `mode` and `labFixture` are observable (they change rarely).
@MainActor
@Observable
final class DiscModel {
    /// The product pressing (Impostazioni → Giradischi → Pressing), persisted under `modeKey`.
    private(set) var mode: PressingMode
    /// Laboratory override (Taratura); nil = the track. Never persisted.
    private(set) var labFixture: PressingChoice? = nil

    /// The current track (nil = empty queue).
    @ObservationIgnored private(set) var track: DiscTrack?
    /// The track after it, rendered ahead into the cache.
    @ObservationIgnored private var nextTrack: DiscTrack?
    /// The current texture (`nil` until the first render lands).
    @ObservationIgnored private(set) var image: CGImage?
    /// Pixel size of the textures rendered from now on (0 = nothing requested yet).
    @ObservationIgnored private(set) var texturePixels = 0
    /// Angle last drawn by the scratch view (radians, clockwise, wrapped). Written per frame:
    /// not observed.
    @ObservationIgnored var drawnAngle: Double = 0
    /// Keeps the angle going over a track change; shared, so every disc shows the same angle.
    @ObservationIgnored private var rotation = DiscRotation()
    /// Tilt sheen pose the player's disc last drew (I-08): the disc that flies out of the player
    /// starts from it, so the highlight does not jump at the hand-off. Written per frame: not observed.
    @ObservationIgnored var drawnSheen = SheenPose.rest

    /// Marks of the track on the disc (0 = clean), fixed when it was taken.
    @ObservationIgnored private var patinaLevel: Int = 0
    /// The library has been asked for `patinaLevel` a moment ago: the render waits for the answer, briefly.
    @ObservationIgnored private var patinaAwaited = false
    /// Incremented at every take: an answer for an earlier one is dropped.
    @ObservationIgnored private var patinaTicket = 0
    /// The level of `nextTrack`, once read.
    @ObservationIgnored private var nextPatina: (trackID: Int64, level: Int)?
    /// The self-test measures the disc as it comes out of the sleeve.
    @ObservationIgnored private(set) var isPatinaSuspended = false
    /// How many times a track was listened to; nil = unknown. Tests pass their own.
    @ObservationIgnored private let listens: @MainActor (Int64) async -> Int?
    /// Longest wait for the library when the disc takes a track, milliseconds: it usually answers in a few. Then the
    /// disc is drawn clean.
    static let patinaPatience = 30

    /// The locked groove (I-04).
    @ObservationIgnored private var runOut = RunOutSpin()
    /// Latest time an angle was asked for (the display links ask for the next frame's).
    @ObservationIgnored private var angleAskedFor: Double = 0
    /// A hand landed on the disc while it turned by itself (`LockedGroove`: silence).
    @ObservationIgnored var onRunOutTouched: (() -> Void)?

    private let lab: VinylLab
    private let defaults: UserDefaults
    /// Draws the texture (ADR 0012). Part of the cache key.
    private let skin: any DiscSkin = StandardDiscSkin()
    @ObservationIgnored private var observers: [ObjectIdentifier: TextureObserver] = [:]
    /// Views with a gesture in progress (a render waits until it is empty).
    @ObservationIgnored private var gestureOwners: Set<ObjectIdentifier> = []
    /// Host time the last scratch gesture ended (`nil` = none yet): the track swipe waits a moment after it.
    @ObservationIgnored private(set) var lastGestureEndedAt: Double?
    /// Called when a hand lands on the disc, before its touch is handled: must be cheap (`SonanceApp`: the sleep fade).
    @ObservationIgnored var onHandLanded: (() -> Void)?
    /// Called when the last hand left the disc (`SonanceApp`: the lock screen's time is sent again).
    @ObservationIgnored var onHandLifted: (() -> Void)?
    /// A track-change slide is running (slice 5.2): a new texture is held back, then shown without the fade while
    /// the disc is off screen (`holdTextureChanges` / `releaseTextureChanges`).
    @ObservationIgnored private var textureHeld = false
    @ObservationIgnored private var heldTexture: CGImage?
    @ObservationIgnored private var holdToken = 0
    /// A hold never outlives this, seconds (a slide that never ends must not freeze the pressing).
    static let maximumHold: Double = 1.0
    @ObservationIgnored private var renderDeferred = false
    /// Key of the newest requested texture of the current track.
    @ObservationIgnored private var requestedKey: TextureKey?
    /// Key of the texture on screen.
    @ObservationIgnored private var appliedKey: TextureKey?
    /// Incremented per request: a background result whose generation is not the newest is stale.
    @ObservationIgnored private var renderGeneration = 0
    /// A render of the current request is running (the next track's render waits for it).
    @ObservationIgnored private var renderInFlight = false
    /// Key of the next track's render in flight (one at a time).
    @ObservationIgnored private var preparingKey: TextureKey?
    /// Rendered textures at `texturePixels`, least recently used first.
    @ObservationIgnored private var cache: [CachedArtwork] = []
    /// Host time of the last cross-fade started (a newer one within `fadeDuration` interrupts it).
    @ObservationIgnored private var lastFadeStart: Double = -1_000

    /// Texture cap (as in S0.3a) and floor, in pixels.
    static let maximumPixels = 1_024
    static let minimumPixels = 256
    /// Textures kept in the cache (~4 MB each at 1024 px): the one on screen, the next track's, two more.
    static let cacheCapacity = 4
    /// `UserDefaults` key of the pressing mode (raw value; carried by the backup, `BackupSettings`).
    static let modeKey = "disc.pressingMode"
    /// Cross-fade of the texture on a track change (SPEC 7.2: ≈ 400 ms), seconds.
    static let fadeDuration: Double = 0.4

    private struct TextureObserver {
        weak var owner: AnyObject?
        let handler: @MainActor (CGImage, Bool) -> Void
    }

    private struct TextureKey: Equatable {
        let skin: String
        let request: DiscRenderRequest
        let pixels: Int
    }

    private struct CachedArtwork {
        let key: TextureKey
        let rendered: RenderedArtwork
        /// Rendered ahead by `prepare` and not shown yet.
        let prepared: Bool
    }

    /// `lab` gives the engine (for the angle), the output latency and receives the pressing
    /// summary for the Diagnostics report. `defaults` holds the pressing mode (tests pass their own suite).
    init(
        lab: VinylLab, defaults: UserDefaults = .standard,
        listens: @escaping @MainActor (Int64) async -> Int? = { (trackID: Int64) in
            await PatinaSource.listens(of: trackID)
        }
    ) {
        self.lab = lab
        self.defaults = defaults
        self.listens = listens
        let stored: String? = defaults.string(forKey: Self.modeKey)
        mode = stored.flatMap { (raw: String) -> PressingMode? in PressingMode(rawValue: raw) } ?? .default
    }

    // MARK: What the disc shows

    /// The current track (nil = empty queue: the brand disc «Sonance · Let it spin.»).
    func setTrack(_ track: DiscTrack?) {
        guard track != self.track else { return }
        let isTaken: Bool = track?.trackID != self.track?.trackID
        self.track = track
        if isTaken { takePatina() }
        renderIfNeeded()  // waits for the patina, if it is being read
    }

    /// The next track of the queue: its texture is rendered into the cache without being applied, after the
    /// current one, so the crossing finds it ready. Nil = nothing to prepare.
    func prepare(_ track: DiscTrack?) {
        guard track != nextTrack else { return }
        let isAnother: Bool = track?.trackID != nextTrack?.trackID
        nextTrack = track
        if isAnother { readNextPatina() }
        prepareIfNeeded()
    }

    /// The product pressing mode; persisted, and the current disc is drawn again in it.
    func setMode(_ newMode: PressingMode) {
        guard newMode != mode else { return }
        mode = newMode
        defaults.set(newMode.rawValue, forKey: Self.modeKey)
        renderIfNeeded()
    }

    /// Laboratory override for the 5.4 measurements (Taratura); nil = back to the track. Not persisted.
    func setLabFixture(_ choice: PressingChoice?) {
        guard choice != labFixture else { return }
        labFixture = choice
        renderIfNeeded()
    }

    /// What the disc shows now (also before any texture exists).
    var currentRequest: DiscRenderRequest {
        let side: String = String(localized: "Lato A · 33⅓")
        if let choice: PressingChoice = labFixture {
            let fixture: PressingFixture? = choice.fixture
            return DiscRenderRequest(
                source: .lab, palette: fixture == nil ? PressingPalette.classicBlack() : nil, coverFile: nil,
                labFixture: fixture, label: choice.labelText(side: side))
        }
        return Self.request(mode: mode, track: track, side: side, patinaLevel: patinaLevel)
    }

    /// The request for `track` in `mode` (`PressingResolver`): brand label for an empty queue, else title and
    /// artist around the cover (or the brand mark without one). `patinaLevel` 0: a clean disc (lock screen, postcard).
    nonisolated static func request(
        mode: PressingMode, track: DiscTrack?, side: String, patinaLevel: Int = 0
    ) -> DiscRenderRequest {
        let decision: PressingDecision = PressingResolver.resolve(mode: mode, track: track?.pressingInput)
        let label: DiscLabelText
        if decision.brandLabel || track == nil {
            label = DiscLabelText.brand(side: side)
        } else {
            label = DiscLabelText(title: track?.title ?? "", artist: track?.artist ?? "", side: side)
        }
        return DiscRenderRequest(
            source: decision.source, palette: decision.palette,
            coverFile: decision.showsCover ? track?.coverFile : nil, labFixture: nil, label: label,
            patina: track.flatMap { (t: DiscTrack) -> DiscPatina? in
                DiscPatina(trackID: t.trackID, level: patinaLevel)
            })
    }

    // MARK: Patina

    /// The switch in the settings changed (`PatinaSource.key`): the disc is drawn again now.
    func patinaSettingChanged() {
        nextPatina = nil
        takePatina(asked: true)
        readNextPatina()
        renderIfNeeded()
    }

    /// Clean discs until it is put back (the self-test).
    func suspendPatina(_ suspended: Bool) {
        guard suspended != isPatinaSuspended else { return }
        isPatinaSuspended = suspended
        patinaSettingChanged()
    }

    private var showsPatina: Bool { !isPatinaSuspended && PatinaSource.isOn(defaults) }

    /// The disc takes `track`: its level is the one read ahead, else it is asked for now. `asked`: by the user, who
    /// expects to see it also while the music plays.
    private func takePatina(asked: Bool = false) {
        patinaTicket &+= 1
        patinaAwaited = false
        patinaLevel = 0
        guard showsPatina, let id: Int64 = track?.trackID else { return }
        if let ready = nextPatina, ready.trackID == id {
            patinaLevel = ready.level
            return
        }
        let ticket: Int = patinaTicket
        patinaAwaited = true
        let listens = self.listens
        Task { [weak self] in
            let count: Int? = await listens(id)
            self?.patinaRead(DiscPatina.level(listens: count ?? 0), ticket: ticket, asked: asked)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.patinaPatience))
            guard let self, self.patinaTicket == ticket, self.patinaAwaited else { return }
            self.patinaAwaited = false
            self.renderIfNeeded()
        }
    }

    private func patinaRead(_ level: Int, ticket: Int, asked: Bool) {
        guard ticket == patinaTicket else { return }
        if patinaAwaited {
            patinaAwaited = false
            patinaLevel = level
            renderIfNeeded()
        } else if level != patinaLevel, asked || !(engine?.isPlaying ?? false) {
            // A late answer (at launch the library is still opening): never in the middle of the music.
            patinaLevel = level
            renderIfNeeded()
        }
    }

    private func readNextPatina() {
        guard showsPatina, let id: Int64 = nextTrack?.trackID else { return }
        nextPatina = nil
        let listens = self.listens
        Task { [weak self] in
            let count: Int? = await listens(id)
            guard let self, self.nextTrack?.trackID == id else { return }
            self.nextPatina = (trackID: id, level: DiscPatina.level(listens: count ?? 0))
            self.prepareIfNeeded()
        }
    }

    // MARK: Texture

    /// A view would like a texture at least `pixels` wide. Only a LARGER size than the current
    /// one renders again (capped at `maximumPixels`); call it for the player-sized disc, never per
    /// animation frame of a smaller one.
    func requestTexture(pixels: Int) {
        let wanted = min(Self.maximumPixels, max(Self.minimumPixels, pixels))
        guard wanted > texturePixels else { return }
        if texturePixels > 0 { cache.removeAll() }  // smaller textures: not reused
        texturePixels = wanted
        renderIfNeeded()
    }

    /// Calls `handler` with every new texture (and at once with the current one, if any) while
    /// `owner` is alive. The second argument asks for a cross-fade (`fadeDuration`) from the image shown.
    /// One registration per owner: registering again replaces the handler.
    func addTextureObserver(_ owner: AnyObject, handler: @escaping @MainActor (CGImage, Bool) -> Void) {
        observers[ObjectIdentifier(owner)] = TextureObserver(owner: owner, handler: handler)
        if let image {
            handler(image, false)
        } else if texturePixels == 0 {
            // Something must be drawn before the player ever asked for a size: render at the cap.
            requestTexture(pixels: Self.maximumPixels)
        } else {
            renderIfNeeded()
        }
    }

    /// Marks a gesture of `owner` as active or finished. A render requested meanwhile waits
    /// until no gesture is active.
    func setGestureActive(_ active: Bool, for owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        if active {
            if gestureOwners.isEmpty {
                stopRunOutUnderHand()
                onHandLanded?()
            }
            gestureOwners.insert(key)
        } else {
            gestureOwners.remove(key)
            guard gestureOwners.isEmpty else { return }
            lastGestureEndedAt = CACurrentMediaTime()
            onHandLifted?()
            if renderDeferred {
                renderDeferred = false
                renderIfNeeded()
            } else {
                prepareIfNeeded()
            }
        }
    }

    /// A scratch gesture is active on some disc surface (the hand is on the disc).
    var isGestureActive: Bool { !gestureOwners.isEmpty }

    /// Track-change slide (slice 5.2): until `releaseTextureChanges`, a new texture is kept back (observers keep
    /// the old disc while it slides out). Released automatically after `maximumHold`.
    func holdTextureChanges() {
        textureHeld = true
        holdToken &+= 1
        let token = holdToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.maximumHold))
            guard let self, self.holdToken == token else { return }
            self.releaseTextureChanges()
        }
    }

    /// The disc is off screen: the held texture (if any) is shown at once, without the fade; later ones fade.
    func releaseTextureChanges() {
        guard textureHeld else { return }
        textureHeld = false
        holdToken &+= 1
        if let held = heldTexture {
            heldTexture = nil
            notifyObservers(held, animated: false)
        }
    }

    /// Cover, palette and texture are computed off the main thread (SPEC 7.2) and applied on the main
    /// actor; the previous texture stays until the new one is ready, and a result superseded by a
    /// newer request (track, mode or size changed again) is not applied.
    private func renderIfNeeded() {
        let pixels = texturePixels
        guard pixels > 0, !patinaAwaited || labFixture != nil else { return }
        // The render keeps a CPU core busy for tens of ms: not started in the middle of a gesture.
        guard gestureOwners.isEmpty else {
            renderDeferred = true
            return
        }
        let key = TextureKey(skin: skin.identifier, request: currentRequest, pixels: pixels)
        guard key != requestedKey else {
            prepareIfNeeded()
            return
        }
        requestedKey = key
        renderGeneration &+= 1
        let generation = renderGeneration
        if let index: Int = cache.firstIndex(where: { $0.key == key }) {
            let hit: CachedArtwork = cache.remove(at: index)
            cache.append(CachedArtwork(key: key, rendered: hit.rendered, prepared: false))  // most recently used
            renderInFlight = false
            lab.pressingCounters.cacheHits += 1
            if hit.prepared { lab.pressingCounters.preparedUsed += 1 }
            apply(hit.rendered, key: key, cached: true)
            prepareIfNeeded()
            return
        }
        lab.pressingCounters.cacheMisses += 1
        renderInFlight = true
        let request: DiscRenderRequest = key.request
        let skin = skin
        Task { [weak self] in
            let rendered: RenderedArtwork = await Task.detached(priority: .userInitiated) {
                DiscArtwork.render(request, skin: skin, pixels: pixels)
            }.value
            self?.finishedRender(rendered, key: key, generation: generation)
        }
    }

    private func finishedRender(_ rendered: RenderedArtwork, key: TextureKey, generation: Int) {
        recordRender(rendered)
        guard key.pixels == texturePixels else { return }  // the size grew meanwhile: useless
        guard generation == renderGeneration else {
            // Stale: not applied, but kept (going back to that track or mode needs no render).
            store(rendered, key: key, prepared: false)
            return
        }
        renderInFlight = false
        store(rendered, key: key, prepared: false)
        apply(rendered, key: key, cached: false)
        prepareIfNeeded()
    }

    /// Renders the next track's texture into the cache, one at a time, after the current render and never
    /// during a gesture or with a laboratory fixture on the disc.
    private func prepareIfNeeded() {
        let pixels = texturePixels
        guard pixels > 0, labFixture == nil, !patinaAwaited, !renderInFlight, preparingKey == nil,
            gestureOwners.isEmpty, let next: DiscTrack = nextTrack
        else { return }
        var level: Int = 0
        if showsPatina {
            guard let ready = nextPatina, ready.trackID == next.trackID else { return }  // being read: it comes back here
            level = ready.level
        }
        let side: String = String(localized: "Lato A · 33⅓")
        let key = TextureKey(
            skin: skin.identifier,
            request: Self.request(mode: mode, track: next, side: side, patinaLevel: level), pixels: pixels)
        guard key != requestedKey, !cache.contains(where: { $0.key == key }) else { return }
        preparingKey = key
        lab.pressingCounters.preparedRenders += 1
        let request: DiscRenderRequest = key.request
        let skin = skin
        Task { [weak self] in
            let rendered: RenderedArtwork = await Task.detached(priority: .utility) {
                DiscArtwork.render(request, skin: skin, pixels: pixels)
            }.value
            self?.finishedPrepare(rendered, key: key)
        }
    }

    private func finishedPrepare(_ rendered: RenderedArtwork, key: TextureKey) {
        if preparingKey == key { preparingKey = nil }
        recordRender(rendered)
        if key.pixels == texturePixels {
            if key == requestedKey && appliedKey != key && renderInFlight {
                // The track changed to this one while it was being prepared: the current render of the same
                // request is still running; this result is as good, and earlier.
                renderGeneration &+= 1  // the duplicate is now stale
                renderInFlight = false
                store(rendered, key: key, prepared: false)
                lab.pressingCounters.preparedUsed += 1
                apply(rendered, key: key, cached: true)
            } else {
                store(rendered, key: key, prepared: true)
            }
        }
        prepareIfNeeded()  // the next track may have changed meanwhile
    }

    private func recordRender(_ rendered: RenderedArtwork) {
        if rendered.coverMissing { lab.pressingCounters.coverDecodeFailures += 1 }
        lab.pressingCounters.renderMaxMilliseconds = max(lab.pressingCounters.renderMaxMilliseconds, rendered.milliseconds)
    }

    /// Adds a texture, evicting the least recently used ones beyond `cacheCapacity`, never the one on screen.
    private func store(_ rendered: RenderedArtwork, key: TextureKey, prepared: Bool) {
        guard rendered.image != nil else { return }
        cache.removeAll { $0.key == key }
        cache.append(CachedArtwork(key: key, rendered: rendered, prepared: prepared))
        while cache.count > Self.cacheCapacity {
            guard let index: Int = cache.firstIndex(where: { $0.key != appliedKey }) else { break }
            cache.remove(at: index)
        }
    }

    /// Main actor: hands the image to every observer (the measured "apply" time covers all of
    /// them) and reports the pressing to the lab.
    private func apply(_ rendered: RenderedArtwork, key: TextureKey, cached: Bool) {
        let started = CACurrentMediaTime()
        var faded = false
        if let newImage = rendered.image {
            // A new content (track, mode, fixture) over an existing image fades; a size-only re-render does not.
            let contentChanged: Bool = appliedKey != nil && appliedKey?.request != key.request
            faded = image != nil && contentChanged && !UIAccessibility.isReduceMotionEnabled && !textureHeld
            if faded {
                if started - lastFadeStart < Self.fadeDuration { lab.pressingCounters.fadesInterrupted += 1 }
                lastFadeStart = started
                lab.pressingCounters.fades += 1
            }
            image = newImage
            appliedKey = key
            if textureHeld {
                heldTexture = newImage  // shown when the sliding disc is off screen
            } else {
                notifyObservers(newImage, animated: faded)
            }
        }
        let applyMilliseconds = (CACurrentMediaTime() - started) * 1_000
        lab.pressingCounters.applyMaxMilliseconds = max(lab.pressingCounters.applyMaxMilliseconds, applyMilliseconds)
        ThemeStore.shared.setPressing(rendered.palette)  // Aura follows the disc (SPEC 7.2 "Coerenza")
        lab.setPressing(
            rendered.palette, source: key.request.source, mode: mode, pixels: key.pixels,
            renderMilliseconds: rendered.milliseconds, applyMilliseconds: applyMilliseconds,
            imageMissing: rendered.image == nil, cached: cached, faded: faded)
    }

    private func notifyObservers(_ newImage: CGImage, animated: Bool) {
        observers = observers.filter { $0.value.owner != nil }
        let handlers: [@MainActor (CGImage, Bool) -> Void] = observers.values.map { $0.handler }
        for handler in handlers {
            handler(newImage, animated)
        }
    }

    // MARK: Angle

    /// Angle of the audio playhead heard at `time` (host clock, seconds): the published platter
    /// state extrapolated with its rate, minus the output latency (what reaches the ear). It goes on over a track
    /// change, whatever the playheads of the two tracks say (`DiscRotation`), and over a locked groove (`RunOutSpin`),
    /// during which the disc turns without the audio.
    func audioAngle(engine: PlaybackEngine?, at time: Double) -> Double? {
        angleAskedFor = max(angleAskedFor, time)
        if let turning: Double = runOut.angle(at: time) { return turning }
        guard let platter: Double = platterAngle(engine: engine, at: time) else { return nil }
        return platter + runOut.offset(at: time)
    }

    private func platterAngle(engine: PlaybackEngine?, at time: Double) -> Double? {
        guard let engine else { return nil }
        let state = engine.platterState
        guard state.generation > 0 else { return nil }
        // The rate of the track the platter is in, which is not `currentTrack` while a jump is waiting.
        let timeline: UInt64 = state.platter.timeline
        let heard: PlaybackEngine.Track? = engine.tracks.first { (t: PlaybackEngine.Track) -> Bool in t.id == timeline }
        let sampleRate: Double = heard?.sampleRate ?? engine.currentTrack?.sampleRate ?? engine.sampleRate
        guard sampleRate > 0 else { return nil }
        let sample = DiscRotation.Sample(
            timeline: timeline, seconds: state.platter.playhead / sampleRate, rate: state.platter.rate,
            hostTime: state.hostTime)
        let degrees: Double = rotation.degrees(sample, at: time - lab.outputLatency(now: time))
        return degrees * Double.pi / 180
    }

    // MARK: Locked groove (I-04)

    /// The disc turns by itself from the angle and at the speed it has now. Returns that speed (1 = 33 1/3 rpm).
    func beginRunOut() -> Double {
        let now: Double = CACurrentMediaTime()
        let rate: Double = LockedGrooveRules.rate(platter: engine?.platterState.platter.rate ?? 1)
        runOut.begin(angle: audioAngle(engine: engine, at: now) ?? drawnAngle, at: now, rate: rate)
        return rate
    }

    /// The angle is the audio's again, without a jump; `coast`: how slowly the turn runs down (`LockedGrooveRules`).
    func endRunOut(coast: Double) {
        guard runOut.isTurning else { return }
        // Not before the frame already drawn: the disc would step back.
        let time: Double = max(CACurrentMediaTime(), angleAskedFor)
        runOut.end(at: time, audio: platterAngle(engine: engine, at: time) ?? 0, coast: coast)
    }

    private func stopRunOutUnderHand() {
        if runOut.isTurning {
            endRunOut(coast: 0)
            onRunOutTouched?()
        } else {
            runOut.halt(at: max(CACurrentMediaTime(), angleAskedFor))
        }
    }

    /// Seconds the sound takes to come out of the current output.
    func outputLatency() -> Double { lab.outputLatency(now: CACurrentMediaTime()) }

    /// The position the listener hears at `time`, seconds in the current track (the karaoke, ADR 0046): the platter's
    /// state carried on with its rate, minus the output latency.
    func heardSeconds(player: PlayerModel, at time: Double) -> Double {
        let known: Double = player.currentTime
        guard let engine: PlaybackEngine = player.engine, let track = engine.currentTrack, track.sampleRate > 0 else {
            return known
        }
        let state = engine.platterState
        let published: Double = state.platter.playhead / track.sampleRate
        // A jump the render thread has not reached yet, or another track: the player knows where it is going.
        guard state.generation > 0, state.platter.timeline == track.id, abs(published - known) < 0.05 else { return known }
        return HeardPosition.seconds(
            published, rate: state.platter.rate, hostTime: state.hostTime, now: time,
            outputLatency: lab.outputLatency(now: time))
    }

    /// The engine the lab is attached to (`nil` until a vinyl surface attached the player).
    var engine: PlaybackEngine? { lab.engine }

    /// Wraps an angle in radians into `(-pi, pi]` (non-finite gives 0).
    static func wrap(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        let twoPi = Double.pi * 2
        var value = angle.truncatingRemainder(dividingBy: twoPi)
        if value > Double.pi { value -= twoPi } else if value <= -Double.pi { value += twoPi }
        return value
    }
}
