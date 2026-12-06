import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore

/// The one disc of the app (SPEC 4.1 / 7.6): the mini-vinyl, the disc that flies during the
/// transition and the player's scratch disc all draw the same `CGImage` at the same angle, so the
/// hand-off between them shows no jump.
///
/// - Texture: one `DiscSkin` render (ADR 0012; v1 = `StandardDiscSkin`, I-09 label) per pressing
///   at the "player" pixel size, the largest size
///   requested so far (256...1024 px; 1024 when something needs a texture before any request).
///   Rendered off the main thread, applied on the main actor; a result superseded by a newer
///   request is dropped (generation check). The last few pressings are kept, so switching back
///   does not render again. Resizing a view never asks for a new texture: views scale the layer.
/// - A render is not started while a scratch gesture is active (it keeps a core busy for tens of
///   ms): it runs when the last gesture ends.
/// - Angle: `audioAngle(engine:at:)` is the audio playhead heard at a given host time (SPEC 7.2);
///   `drawnAngle` is the angle the scratch view last drew (it follows the finger and, with Reduce
///   Motion, does not rotate on its own), the starting point of any other disc.
///
/// Texture observers are plain closures, called on the main actor: UIViews get the new image
/// without going through SwiftUI. Only `pressing` is observable (it changes rarely).
@MainActor
@Observable
final class DiscModel {
    private(set) var pressing: PressingChoice

    /// The current texture (`nil` until the first render lands).
    @ObservationIgnored private(set) var image: CGImage?
    /// Pixel size of the textures rendered from now on (0 = nothing requested yet).
    @ObservationIgnored private(set) var texturePixels = 0
    /// Angle last drawn by the scratch view (radians, clockwise, wrapped). Written per frame:
    /// not observed.
    @ObservationIgnored var drawnAngle: Double = 0
    /// Tilt sheen pose the player's disc last drew (I-08): the disc that flies out of the player
    /// starts from it, so the highlight does not jump at the hand-off. Written per frame: not observed.
    @ObservationIgnored var drawnSheen = SheenPose.rest

    private let lab: VinylLab
    /// Draws the texture (ADR 0012). Part of the cache key.
    private let skin: any DiscSkin = StandardDiscSkin()
    @ObservationIgnored private var observers: [ObjectIdentifier: TextureObserver] = [:]
    /// Views with a gesture in progress (a render waits until it is empty).
    @ObservationIgnored private var gestureOwners: Set<ObjectIdentifier> = []
    @ObservationIgnored private var renderDeferred = false
    /// Key (pressing + pixels) of the newest requested texture.
    @ObservationIgnored private var requestedKey = ""
    /// Incremented per request: a background result whose generation is not the newest is stale.
    @ObservationIgnored private var renderGeneration = 0
    /// Rendered pressings at `texturePixels`, newest last.
    @ObservationIgnored private var cache: [CachedArtwork] = []

    /// Texture cap (as in S0.3a) and floor, in pixels.
    static let maximumPixels = 1_024
    static let minimumPixels = 256
    /// Pressings kept in the cache (~4 MB each at 1024 px).
    static let cacheCapacity = 3
    /// `@AppStorage` key of the pressing (shared with the Taratura picker).
    static let pressingKey = "vinyl.pressing"

    private struct TextureObserver {
        weak var owner: AnyObject?
        let handler: @MainActor (CGImage) -> Void
    }

    private struct CachedArtwork {
        let choice: PressingChoice
        let rendered: RenderedArtwork
    }

    /// `lab` gives the engine (for the angle), the output latency and receives the pressing
    /// summary for the Diagnostics report.
    init(lab: VinylLab) {
        self.lab = lab
        let stored = UserDefaults.standard.string(forKey: Self.pressingKey)
        pressing = stored.flatMap { PressingChoice(rawValue: $0) } ?? .vivid
    }

    // MARK: Pressing and texture

    func setPressing(_ choice: PressingChoice) {
        guard choice != pressing else { return }
        pressing = choice
        renderIfNeeded()
    }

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
    /// `owner` is alive. One registration per owner: registering again replaces the handler.
    func addTextureObserver(_ owner: AnyObject, handler: @escaping @MainActor (CGImage) -> Void) {
        observers[ObjectIdentifier(owner)] = TextureObserver(owner: owner, handler: handler)
        if let image {
            handler(image)
        } else if texturePixels == 0 {
            // Something must be drawn before the player ever asked for a size: render at the cap.
            requestTexture(pixels: Self.maximumPixels)
        } else {
            renderIfNeeded()
        }
    }

    func removeTextureObserver(_ owner: AnyObject) {
        observers[ObjectIdentifier(owner)] = nil
    }

    /// Marks a gesture of `owner` as active or finished. A render requested meanwhile waits
    /// until no gesture is active.
    func setGestureActive(_ active: Bool, for owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        if active {
            gestureOwners.insert(key)
        } else {
            gestureOwners.remove(key)
            if gestureOwners.isEmpty && renderDeferred {
                renderDeferred = false
                renderIfNeeded()
            }
        }
    }

    var isGestureActive: Bool { !gestureOwners.isEmpty }

    /// Palette and texture are computed off the main thread (SPEC 7.2) and applied on the main
    /// actor; the previous texture stays until the new one is ready, and a result superseded by a
    /// newer request (pressing or size changed again) is dropped.
    private func renderIfNeeded() {
        let pixels = texturePixels
        guard pixels > 0 else { return }
        // The render keeps a CPU core busy for tens of ms: not started in the middle of a gesture.
        guard gestureOwners.isEmpty else {
            renderDeferred = true
            return
        }
        let choice = pressing
        let key = "\(skin.identifier)-\(choice.rawValue)-\(pixels)"
        guard key != requestedKey else { return }
        requestedKey = key
        renderGeneration &+= 1
        let generation = renderGeneration
        if let hit = cache.first(where: { $0.choice == choice }) {
            apply(hit.rendered, choice: choice, pixels: pixels, cached: true)
            return
        }
        let fixture: PressingFixture? = choice.fixture
        let label = choice.labelText(side: String(localized: "Lato A · 33⅓"))
        let skin = skin
        Task { [weak self] in
            let rendered: RenderedArtwork = await Task.detached(priority: .userInitiated) {
                DiscArtwork.render(fixture: fixture, label: label, skin: skin, pixels: pixels)
            }.value
            guard let self, generation == self.renderGeneration else { return }  // stale: dropped
            self.store(rendered, choice: choice)
            self.apply(rendered, choice: choice, pixels: pixels, cached: false)
        }
    }

    private func store(_ rendered: RenderedArtwork, choice: PressingChoice) {
        guard rendered.image != nil else { return }
        cache.removeAll { $0.choice == choice }
        cache.append(CachedArtwork(choice: choice, rendered: rendered))
        if cache.count > Self.cacheCapacity { cache.removeFirst(cache.count - Self.cacheCapacity) }
    }

    /// Main actor: hands the image to every observer (the measured "apply" time covers all of
    /// them) and reports the pressing to the lab.
    private func apply(_ rendered: RenderedArtwork, choice: PressingChoice, pixels: Int, cached: Bool) {
        let started = CACurrentMediaTime()
        if let newImage = rendered.image {
            image = newImage
            notifyObservers(newImage)
        }
        let applyMilliseconds = (CACurrentMediaTime() - started) * 1_000
        ThemeStore.shared.setPressing(rendered.palette)  // Aura follows the disc (SPEC 7.2 "Coerenza")
        lab.setPressing(
            rendered.palette, choice: choice, pixels: pixels, renderMilliseconds: rendered.milliseconds,
            applyMilliseconds: applyMilliseconds, imageMissing: rendered.image == nil, cached: cached)
    }

    private func notifyObservers(_ newImage: CGImage) {
        observers = observers.filter { $0.value.owner != nil }
        let handlers: [@MainActor (CGImage) -> Void] = observers.values.map { $0.handler }
        for handler in handlers {
            handler(newImage)
        }
    }

    // MARK: Angle

    /// Angle of the audio playhead heard at `time` (host clock, seconds): the published platter
    /// state extrapolated with its rate, minus the output latency (what reaches the ear).
    func audioAngle(engine: PlaybackEngine?, at time: Double) -> Double? {
        guard let engine else { return nil }
        let state = engine.platterState
        guard state.generation > 0 else { return nil }
        let sampleRate = engine.currentTrack?.sampleRate ?? engine.sampleRate
        guard sampleRate > 0 else { return nil }
        // Clamped: a stopped engine leaves a stale host time; the disc must not run away.
        let elapsed = min(max(time - state.hostTime - lab.outputLatency(now: time), -0.05), 0.25)
        let frames = state.platter.playhead + state.platter.rate * elapsed * sampleRate
        let degrees = PlatterMath.angleDegrees(playheadSeconds: frames / sampleRate, rpm: PlatterMath.rpm33)
        return degrees * Double.pi / 180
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
