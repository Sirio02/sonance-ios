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
/// - What it shows (slice 5.1, ADR 0037): the current track (`setTrack`, nil = empty queue = the brand disc), in the
///   colours of its cover (`PressingResolver`). Each decision becomes a `DiscRenderRequest`.
/// - Texture: one `DiscSkin` render (ADR 0012: `StandardDiscSkin`, I-09 label with the cover at its centre)
///   per request at the "player" pixel size, the largest size requested so far (256...1024 px; 1024 when
///   something needs a texture before any request). Cover decode and render run off the main thread, ONE AT A TIME
///   (each holds megabytes), the result is applied on the main actor. Requests made meanwhile do not queue up: the
///   newest wins, and a result that is no longer the one asked for is kept in the cache without being shown.
///   The last few textures are cached (key: skin + request + pixels; all but the one on screen go at a memory warning),
///   and the NEXT track's texture is rendered ahead (`prepare`), so a gapless crossing applies it from the cache. Resizing
///   a view never asks for a new texture: views scale the layer.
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
/// - Groove of the track (I-01): the volume shape comes from the caches or, a few seconds late,
///   from the file; the disc is then drawn again with it, and the views show a circle on «now» (`nowRadius`).
/// - Locked groove (I-04): while it turns by itself (`beginRunOut`) the angle comes from `RunOutSpin`, not from the engine.
///
/// Texture observers are plain closures, called on the main actor: UIViews get the new image
/// without going through SwiftUI.
@MainActor
@Observable
final class DiscModel {
    /// The current track (nil = empty queue).
    @ObservationIgnored private(set) var track: DiscTrack?
    /// The player has said what is on the disc. Until then an empty disc means "not known yet" (at launch the queue is read
    /// before its first row is), and the accent saved by the last launch stays (`tellTheme`).
    @ObservationIgnored private var isTrackKnown = false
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

    /// The groove of the track (I-01, ADR 0058): the volume shapes of the two tracks at hand, by track ID.
    @ObservationIgnored private var grooves: [Int64: GrooveShape] = [:]
    /// Tracks at hand that have none: not asked again while they are.
    @ObservationIgnored private var grooveless: Set<Int64> = []
    /// Tracks at hand whose shape is not in the caches: their file has to be read, which takes seconds.
    @ObservationIgnored private var grooveUncached: Set<Int64> = []
    /// The shapes being asked for: one in the caches (false) and, beside it, one in a file (true), which takes seconds.
    @ObservationIgnored private var grooveReadings: [Bool: GrooveReading] = [:]
    @ObservationIgnored private var grooveTicket = 0
    /// The disc has just taken a track whose shape may be ready in the caches: the render waits, as for the patina.
    @ObservationIgnored private var grooveAwaited = false
    /// Gives the shape of a track; the second argument: the file may be read. Tests pass their own.
    @ObservationIgnored private let shapes: @MainActor (Int64, Bool) async -> GrooveShape?
    /// How far the current track is, 0...1 (`SonanceApp`); nil = nothing to show.
    @ObservationIgnored var nowFraction: (() -> Double?)?
    /// Whose groove the views show (nil = none), which is not always the current track's: a slide or a hand on the disc
    /// holds the old texture.
    @ObservationIgnored private var shownGroove: Int64?
    @ObservationIgnored private var heldGroove: Int64?
    @ObservationIgnored private var lastNowRadius: Double?
    /// The views ask for `nowRadius` once in as many frames.
    static let nowEveryFrames = 6

    /// The locked groove (I-04).
    @ObservationIgnored private var runOut = RunOutSpin()
    /// Latest time an angle was asked for (the display links ask for the next frame's).
    @ObservationIgnored private var angleAskedFor: Double = 0
    /// A hand landed on the disc while it turned by itself (`LockedGroove`: silence).
    @ObservationIgnored var onRunOutTouched: (() -> Void)?

    private let lab: VinylLab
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
    /// The texture of `requestedKey` is not there yet: its render runs, or waits for its turn.
    @ObservationIgnored private var isRequestOpen = false
    /// A render is running, for the current track or ahead for the next one: never two together.
    @ObservationIgnored private var isRendering = false
    /// Rendered textures at `texturePixels`, least recently used first.
    @ObservationIgnored private var cache: [CachedArtwork] = []
    /// Host time of the last cross-fade started (a newer one within `fadeDuration` interrupts it).
    @ObservationIgnored private var lastFadeStart: Double = -1_000
    /// Removed in `deinit` (a block observer is not removed by itself).
    @ObservationIgnored nonisolated(unsafe) private var memoryObserver: NSObjectProtocol?

    /// Texture cap (as in S0.3a) and floor, in pixels.
    static let maximumPixels = 1_024
    static let minimumPixels = 256
    /// Textures kept in the cache (~4 MB each at 1024 px): the one on screen, the next track's, two more.
    static let cacheCapacity = 4
    /// Cross-fade of the texture on a track change (SPEC 7.2: ≈ 400 ms), seconds.
    static let fadeDuration: Double = 0.4

    private struct TextureObserver {
        weak var owner: AnyObject?
        let handler: @MainActor (CGImage, RecordPress, Bool) -> Void
    }

    private struct GrooveReading {
        let trackID: Int64
        let ticket: Int
        let task: Task<Void, Never>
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
    /// summary for the Diagnostics report.
    init(
        lab: VinylLab,
        listens: @escaping @MainActor (Int64) async -> Int? = { (trackID: Int64) in
            await PatinaSource.listens(of: trackID)
        },
        shapes: @escaping @MainActor (Int64, Bool) async -> GrooveShape? = { (trackID: Int64, mayRead: Bool) in
            await GrooveSource.shape(of: trackID, mayRead: mayRead)
        }
    ) {
        self.lab = lab
        self.listens = listens
        self.shapes = shapes
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.dropSpareTextures() }
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
    }

    // MARK: What the disc shows

    /// The current track (nil = empty queue: the brand disc «Sonance · Let it spin.»).
    func setTrack(_ track: DiscTrack?) {
        let isFirst: Bool = !isTrackKnown
        isTrackKnown = true
        guard track != self.track else {
            // The queue is really empty, and the brand disc may be on screen already.
            if isFirst, let shown: DiscRenderRequest = appliedKey?.request { tellTheme(shown) }
            return
        }
        let isTaken: Bool = track?.trackID != self.track?.trackID
        let isCut: Bool = !isTaken && track?.trim != self.track?.trim
        self.track = track
        if isTaken { takePatina() }
        if isCut { forgetGroove(of: track?.trackID) }
        if isTaken || isCut { takeGroove() }
        renderIfNeeded()  // waits for the patina and the groove, if they are being read
    }

    /// The next track of the queue: its texture is rendered into the cache without being applied, after the
    /// current one, so the crossing finds it ready. Nil = nothing to prepare.
    func prepare(_ track: DiscTrack?) {
        guard track != nextTrack else { return }
        let isAnother: Bool = track?.trackID != nextTrack?.trackID
        let isCut: Bool = !isAnother && track?.trim != nextTrack?.trim
        nextTrack = track
        if isAnother { readNextPatina() }
        // The track on the disc again (a queue of one that repeats): `setTrack` has just forgotten its groove.
        if isCut && track?.trackID != self.track?.trackID { forgetGroove(of: track?.trackID) }
        if isAnother || isCut { readGrooves() }
        prepareIfNeeded()
    }

    /// What the disc shows now (also before any texture exists).
    var currentRequest: DiscRenderRequest {
        return Self.request(track: track, patinaLevel: patinaLevel, groove: groove(of: track))
    }

    /// The request for `track` (`PressingResolver`): brand label for an empty queue, else title and
    /// artist around the cover (or the brand mark without one). `patinaLevel` 0: a clean disc (lock screen, postcard).
    nonisolated static func request(
        track: DiscTrack?, patinaLevel: Int = 0, groove: GrooveShape? = nil
    ) -> DiscRenderRequest {
        let decision: PressingDecision = PressingResolver.resolve(track: track?.pressingInput)
        let label: DiscLabelText
        if decision.brandLabel || track == nil {
            label = DiscLabelText.brand
        } else {
            label = DiscLabelText(title: track?.title ?? "", artist: track?.artist ?? "")
        }
        return DiscRenderRequest(
            source: decision.source, palette: decision.palette,
            coverFile: decision.showsCover ? track?.coverFile : nil, label: label,
            patina: track.flatMap { (t: DiscTrack) -> DiscPatina? in
                DiscPatina(trackID: t.trackID, level: patinaLevel)
            },
            groove: groove, grooveTrackID: groove == nil ? nil : track?.trackID)
    }

    // MARK: Patina

    /// Clean discs until it is put back (the self-test).
    func suspendPatina(_ suspended: Bool) {
        guard suspended != isPatinaSuspended else { return }
        isPatinaSuspended = suspended
        // The self-test reads no files: those still to be read wait for its end.
        stopReadingGroove()
        readGrooves()
        // The disc is drawn again now.
        nextPatina = nil
        takePatina(asked: true)
        readNextPatina()
        renderIfNeeded()
    }

    private var showsPatina: Bool { !isPatinaSuspended }

    /// The disc takes `track`: its level is the one read ahead, else it is asked for now. `asked`: by
    /// `suspendPatina`, which shows it also while the music plays.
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

    // MARK: Groove of the track (I-01, ADR 0058)

    private func groove(of track: DiscTrack?) -> GrooveShape? {
        guard let id: Int64 = track?.trackID else { return nil }
        return grooves[id]
    }

    /// The disc takes `track`: its shape is the one read ahead, or may come from the caches in a few milliseconds. When the
    /// file has to be read the disc is drawn as always, and again when the shape is there.
    private func takeGroove() {
        grooveAwaited = false
        // A guest whose file was not here yet when it was the next track.
        if let id: Int64 = track?.trackID, GuestTrack.isGuest(id) { grooveless.remove(id) }
        readGrooves()
        guard let id: Int64 = track?.trackID, grooveReadings[false]?.trackID == id else { return }
        grooveAwaited = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.patinaPatience))
            guard let self, self.grooveAwaited, self.track?.trackID == id else { return }
            self.grooveAwaited = false
            self.renderIfNeeded()
        }
    }

    /// Asks for the shapes of the track on the disc and of the next one, and forgets the others. First the caches for both,
    /// so that the next disc can be drawn ahead, then the files.
    private func readGrooves() {
        let wanted: [Int64] = [track, nextTrack].compactMap { (item: DiscTrack?) -> Int64? in item?.trackID }
        grooves = grooves.filter { (item: (key: Int64, value: GrooveShape)) -> Bool in wanted.contains(item.key) }
        grooveless.formIntersection(wanted)
        grooveUncached.formIntersection(wanted)
        let missing: [Int64] = wanted.filter { (id: Int64) -> Bool in grooves[id] == nil && !grooveless.contains(id) }
        askGroove(missing.first { (id: Int64) -> Bool in !grooveUncached.contains(id) }, fromFile: false)
        // One file at a time, the track on the disc first: it takes the turn of the next one, which may be a guest whose file is
        // not here yet. A reading that is still the one wanted goes on: another next track does not start it again.
        let unread: Int64? = missing.first { (id: Int64) -> Bool in grooveUncached.contains(id) }
        askGroove(isPatinaSuspended ? nil : unread, fromFile: true)
    }

    private func askGroove(_ asked: Int64?, fromFile: Bool) {
        guard grooveReadings[fromFile]?.trackID != asked else { return }
        grooveReadings.removeValue(forKey: fromFile)?.task.cancel()
        guard let id: Int64 = asked else { return }
        grooveTicket &+= 1
        let ticket: Int = grooveTicket
        let shapes = self.shapes
        grooveReadings[fromFile] = GrooveReading(trackID: id, ticket: ticket, task: Task { [weak self] in
            let shape: GrooveShape? = await shapes(id, fromFile)
            self?.grooveRead(shape, of: id, fromFile: fromFile, ticket: ticket)
        })
    }

    /// The user cut the track: its groove is another one, also the one being read right now.
    private func forgetGroove(of trackID: Int64?) {
        guard let trackID else { return }
        grooves.removeValue(forKey: trackID)
        grooveless.remove(trackID)
        grooveUncached.remove(trackID)
        for fromFile: Bool in [false, true] where grooveReadings[fromFile]?.trackID == trackID {
            askGroove(nil, fromFile: fromFile)
        }
    }

    private func stopReadingGroove() {
        askGroove(nil, fromFile: false)
        askGroove(nil, fromFile: true)
    }

    private func grooveRead(_ shape: GrooveShape?, of id: Int64, fromFile: Bool, ticket: Int) {
        guard grooveReadings[fromFile]?.ticket == ticket else { return }
        grooveReadings[fromFile] = nil
        if let shape {
            grooves[id] = shape
        } else if fromFile {
            grooveless.insert(id)
        } else {
            grooveUncached.insert(id)
        }
        if id == track?.trackID {
            grooveAwaited = false
            renderIfNeeded()
        }
        readGrooves()
        prepareIfNeeded()
    }

    /// Where «now» is on the disc, in disc radii; nil without the groove of a track on it. While the disc still shows another
    /// track than the one playing, the circle stays where it was: the new position says nothing about that groove.
    func nowRadius() -> Double? {
        guard let shownGroove else { return nil }
        if shownGroove == track?.trackID {
            lastNowRadius = nowFraction?().map { (fraction: Double) -> Double in GrooveShape.radius(at: fraction) }
        }
        return lastNowRadius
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
    /// `owner` is alive. The second argument is the record it shows (the colour of the circle on «now», the strength of the
    /// highlight), the third asks for a cross-fade (`fadeDuration`) from the image shown.
    /// One registration per owner: registering again replaces the handler.
    func addTextureObserver(_ owner: AnyObject, handler: @escaping @MainActor (CGImage, RecordPress, Bool) -> Void) {
        observers[ObjectIdentifier(owner)] = TextureObserver(owner: owner, handler: handler)
        if let image {
            handler(image, imageRecord, false)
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

    /// A hand is on the disc or has just left it: what another finger does outside the disc meanwhile is a hand that missed,
    /// not a wish (SPEC 19 #1).
    var isHandNear: Bool {
        if isGestureActive { return true }
        guard let end: Double = lastGestureEndedAt else { return false }
        return CACurrentMediaTime() - end < TrackSwipeClassifier.quietAfterScratch
    }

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
            shownGroove = heldGroove
            notifyObservers(held, animated: false)
        }
    }

    /// Asks for the texture of what the disc shows now. Cover, palette and texture are computed off the main thread
    /// (SPEC 7.2) and applied on the main actor; the previous texture stays until the new one is ready.
    private func renderIfNeeded() {
        let pixels = texturePixels
        guard pixels > 0, !patinaAwaited, !grooveAwaited else { return }
        // The render keeps a CPU core busy for tens of ms: not started in the middle of a gesture.
        guard gestureOwners.isEmpty else {
            renderDeferred = true
            return
        }
        let key = TextureKey(skin: skin.identifier, request: currentRequest, pixels: pixels)
        if key != requestedKey {
            requestedKey = key
            isRequestOpen = true
            if !cache.contains(where: { $0.key == key }) { lab.pressingCounters.cacheMisses += 1 }
        }
        answerRequest()
        prepareIfNeeded()
    }

    /// Shows the texture of the open request, from the cache or with a render. While another render runs the request waits:
    /// `finishedRender` comes back here, and only the newest request is left by then.
    private func answerRequest() {
        // Awaited: the disc has taken another track, whose request comes in a moment.
        guard isRequestOpen, let key: TextureKey = requestedKey, !patinaAwaited, !grooveAwaited else { return }
        guard gestureOwners.isEmpty else {
            renderDeferred = true
            return
        }
        if let index: Int = cache.firstIndex(where: { $0.key == key }) {
            let hit: CachedArtwork = cache.remove(at: index)
            cache.append(CachedArtwork(key: key, rendered: hit.rendered, prepared: false))  // most recently used
            isRequestOpen = false
            lab.pressingCounters.cacheHits += 1
            if hit.prepared { lab.pressingCounters.preparedUsed += 1 }
            apply(hit.rendered, key: key, cached: true)
            return
        }
        guard !isRendering else { return }
        render(key, ahead: false)
    }

    private func render(_ key: TextureKey, ahead: Bool) {
        isRendering = true
        lab.pressingCounters.renders += 1
        let request: DiscRenderRequest = key.request
        let pixels: Int = key.pixels
        let skin = skin
        let priority: TaskPriority = ahead ? .utility : .userInitiated
        Task { [weak self] in
            let rendered: RenderedArtwork = await Task.detached(priority: priority) {
                DiscArtwork.render(request, skin: skin, pixels: pixels)
            }.value
            self?.finishedRender(rendered, key: key, ahead: ahead)
        }
    }

    private func finishedRender(_ rendered: RenderedArtwork, key: TextureKey, ahead: Bool) {
        isRendering = false
        recordRender(rendered)
        if key.pixels == texturePixels {  // else the size grew meanwhile: useless
            // A render ahead answers too when its track has come to the disc meanwhile.
            let isAnswer: Bool = isRequestOpen && key == requestedKey
            // Not the answer: kept all the same (going back to that track needs no render).
            store(rendered, key: key, prepared: ahead && !isAnswer)
            if isAnswer {
                isRequestOpen = false
                if ahead { lab.pressingCounters.preparedUsed += 1 }
                apply(rendered, key: key, cached: ahead)
            }
        }
        answerRequest()
        // A next track that cannot be drawn is tried again at the next occasion, not at once and for ever.
        if ahead && rendered.image == nil { return }
        prepareIfNeeded()
    }

    /// Renders the next track's texture into the cache, once the disc has its own and never during a gesture.
    private func prepareIfNeeded() {
        let pixels = texturePixels
        guard pixels > 0, !patinaAwaited, !grooveAwaited, !isRequestOpen, !isRendering,
            gestureOwners.isEmpty, let next: DiscTrack = nextTrack
        else { return }
        var level: Int = 0
        if showsPatina {
            guard let ready = nextPatina, ready.trackID == next.trackID else { return }  // being read: it comes back here
            level = ready.level
        }
        // The same for the groove. One that has to be read from the file comes later: the disc is drawn without it, then again.
        if grooves[next.trackID] == nil, !grooveless.contains(next.trackID), !grooveUncached.contains(next.trackID) { return }
        let key = TextureKey(
            skin: skin.identifier,
            request: Self.request(track: next, patinaLevel: level, groove: groove(of: next)),
            pixels: pixels)
        guard key != requestedKey, !cache.contains(where: { $0.key == key }) else { return }
        lab.pressingCounters.preparedRenders += 1
        render(key, ahead: true)
    }

    private func recordRender(_ rendered: RenderedArtwork) {
        if rendered.coverMissing { lab.pressingCounters.coverDecodeFailures += 1 }
        lab.pressingCounters.renderMaxMilliseconds = max(lab.pressingCounters.renderMaxMilliseconds, rendered.milliseconds)
    }

    /// Adds a texture, evicting the least recently used ones beyond `cacheCapacity`, never the one on screen.
    private func store(_ rendered: RenderedArtwork, key: TextureKey, prepared: Bool) {
        guard rendered.image != nil else { return }
        var ungrooved: TextureKey?
        if key.request.groove != nil {
            // The groove was read late: the same disc drawn before it is of no more use (the shape is in the caches from now on).
            var request: DiscRenderRequest = key.request
            request.groove = nil
            request.grooveTrackID = nil
            ungrooved = TextureKey(skin: key.skin, request: request, pixels: key.pixels)
        }
        cache.removeAll { $0.key == key || $0.key == ungrooved }
        cache.append(CachedArtwork(key: key, rendered: rendered, prepared: prepared))
        while cache.count > Self.cacheCapacity {
            guard let index: Int = cache.firstIndex(where: { $0.key != appliedKey }) else { break }
            cache.remove(at: index)
        }
    }

    /// A memory warning: only the newest texture stays, the one on screen or held for the end of a slide (`heldTexture`). The
    /// others are drawn again when they are needed.
    private func dropSpareTextures() {
        let before: Int = cache.count
        cache.removeAll { $0.key != appliedKey }
        DiagLog.log("vinyl: memory warning, textures \(before) -> \(cache.count)")
    }

    /// Main actor: hands the image to every observer (the measured "apply" time covers all of
    /// them) and reports the pressing to the lab.
    private func apply(_ rendered: RenderedArtwork, key: TextureKey, cached: Bool) {
        let started = CACurrentMediaTime()
        var faded = false
        if let newImage = rendered.image {
            // A new content (track, cover, patina, groove) over an existing image fades; a size-only re-render does not.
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
                heldGroove = key.request.grooveTrackID
            } else {
                shownGroove = key.request.grooveTrackID
                notifyObservers(newImage, animated: faded)
            }
        }
        let applyMilliseconds = (CACurrentMediaTime() - started) * 1_000
        lab.pressingCounters.applyMaxMilliseconds = max(lab.pressingCounters.applyMaxMilliseconds, applyMilliseconds)
        tellTheme(key.request)
        lab.setPressing(
            rendered.palette, source: key.request.source, pixels: key.pixels,
            renderMilliseconds: rendered.milliseconds, applyMilliseconds: applyMilliseconds,
            imageMissing: rendered.image == nil, cached: cached, faded: faded)
    }

    /// The record of `image`.
    private var imageRecord: RecordPress { appliedKey?.request.palette.record ?? HousePress.press(cover: nil) }

    /// The app's accent follows the record on the disc (ADR 0061 #6). The brand disc says "nothing plays" only when the queue
    /// is known to be empty: at launch it is on screen while the restored track is still being read.
    private func tellTheme(_ shown: DiscRenderRequest) {
        guard isTrackKnown else { return }
        if shown.source != .brand {
            ThemeStore.shared.setRecord(shown.palette.record)
        } else if track == nil {
            ThemeStore.shared.setRecord(nil)
        }
    }

    private func notifyObservers(_ newImage: CGImage, animated: Bool) {
        observers = observers.filter { $0.value.owner != nil }
        let record: RecordPress = imageRecord
        let handlers: [@MainActor (CGImage, RecordPress, Bool) -> Void] = observers.values.map { $0.handler }
        for handler in handlers {
            handler(newImage, record, animated)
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
