import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore
import SwiftUI
import UIKit

/// How the mini-vinyl and the flying disc are hosted (spike S0.3b, decided by ADR 0018).
/// Persisted by raw value in `@AppStorage("shell.overlay")`: raw values must never change.
enum OverlayVariant: String, CaseIterable, Identifiable, Sendable {
    /// A layer of the root SwiftUI `ZStack` (same window as the content).
    case swiftUI
    /// A dedicated pass-through `UIWindow` above the main window.
    case uikitWindow

    var id: String { rawValue }

    var label: String {
        switch self {
        case .swiftUI: "SwiftUI"
        case .uikitWindow: "Finestra UIKit"
        }
    }

    /// For compact log lines.
    var shortLabel: String {
        switch self {
        case .swiftUI: "SwiftUI"
        case .uikitWindow: "UIKit"
        }
    }

    /// The display link that measures this variant's disc.
    var surface: FrameSurface {
        switch self {
        case .swiftUI: .mainWindow
        case .uikitWindow: .overlayWindow
        }
    }
}

/// Where a `DiscLayerView` display link runs.
enum FrameSurface: String, Sendable {
    case mainWindow
    case overlayWindow

    var label: String {
        switch self {
        case .mainWindow: "finestra principale"
        case .overlayWindow: "finestra overlay"
        }
    }
}

/// The player's presentation.
enum PlayerPhase: String, Sendable {
    case collapsed
    case expanding
    case expanded
    case collapsing
}

/// State of the shell shared by both overlay variants: player phase, mini-vinyl position, the
/// geometry the flight needs (safe rect, landing rect), and the open / close transitions.
///
/// Coordinates are those of the main window (SwiftUI `.global` in the root hosting controller);
/// the UIKit variant converts them into its own window.
///
/// The player (`VinylScreen`) stays mounted at opacity 0 while collapsed: its disc reports the
/// landing rect at launch and an open only animates (no view tree to build in the open's first
/// frame). Everything costly or system-wide is driven by `playerHooks` and changes only when a
/// transition ENDS (`playerHooks.isActive` = `coversContent`, from `.expanded` until
/// `.collapsed`): engine attach + dials / IO buffer (rising edge), player HUD and status timers,
/// status bar / home indicator / deferred gestures, the tabs' accessibility. A transition start
/// changes only the animated values and the scratch disc visibility, in one update.
///
/// - Open: `.expanding`, the flight starts in the command handler toward the cached landing rect
///   (or the estimate); a landing rect reported mid-flight retargets with the same spring.
///   Completion of the latest animation: `.expanded`, the scratch disc shows, the flying disc hides.
/// - Close: `.collapsing` hides the scratch disc and shows the flying disc on the landing rect,
///   then flies it to the mini; completion: `.collapsed`.
/// - Transition start = `CACurrentMediaTime()` in the handler that issues the command (the same
///   for both variants; the UIKit variant also records tap lift -> command).
@MainActor
@Observable
final class ShellModel {
    static let miniDiameter: CGFloat = 72
    static let miniMargin: CGFloat = 12
    /// Flight and snap: SwiftUI spring (perceptual duration 0.3 s, no bounce); the UIKit variant
    /// uses `UIViewPropertyAnimator(duration: 0.3, dampingRatio: 1)`.
    static let flightDuration: Double = 0.3
    static var flightAnimation: Animation { .spring(duration: 0.3, bounce: 0) }
    /// `UserDefaults` keys of the normalized mini position (the `@AppStorage` storage).
    static let miniXKey = "shell.mini.x"
    static let miniYKey = "shell.mini.y"

    private(set) var phase: PlayerPhase = .collapsed
    private(set) var variant: OverlayVariant = .swiftUI
    /// SwiftUI variant: the flying disc rests on the landing rect (animated).
    private(set) var discAtPlayer = false
    /// Player chrome opacity (animated with the flight).
    private(set) var chromeOpacity: Double = 0
    /// The player's drawn disc in global coordinates (`nil` until the player was laid out once).
    private(set) var landingRect: CGRect?
    /// SwiftUI variant: where the flying disc view is laid out (its frame). Changed only while
    /// collapsed (never during a flight): the flight itself is scale + offset from this base.
    private(set) var discBase: CGRect = .zero
    /// Where the mini-vinyl may live: below the top safe inset, above the tab bar.
    private(set) var safeRect: CGRect = .zero
    /// Mini-vinyl position, 0...1 over the free area (`MiniVinylLayout`), persisted.
    private(set) var miniNormalized: DiscPoint
    /// SwiftUI variant: where the disc was caught when grabbed during a snap (the in-flight
    /// position); the drag offset is added to it, so the disc stays under the finger.
    private(set) var miniGrabCenter: CGPoint?

    let player: SpikePlayer
    let vinyl: VinylLab
    let disc: DiscModel
    let lab: ShellLab
    /// What the player screen needs from the shell (read by `VinylScreen` in small observed slots).
    let playerHooks: VinylScreenHooks

    @ObservationIgnored private weak var mainWindow: UIWindow?
    @ObservationIgnored private var windowSize: CGSize = .zero
    @ObservationIgnored private var windowInsets: UIEdgeInsets = .zero
    @ObservationIgnored private var tabBarTop: CGFloat?
    @ObservationIgnored private var overlay: OverlayWindowController?
    @ObservationIgnored private var pendingFlight = false
    @ObservationIgnored private let haptics: UIImpactFeedbackGenerator
    /// A mini drag session (gesture + its snap) is in progress; the generation tells a stale snap
    /// completion. `miniFingerDown`: the gesture itself (finger on the mini).
    @ObservationIgnored private(set) var miniDragActive = false
    @ObservationIgnored private(set) var miniFingerDown = false
    @ObservationIgnored private var dragGeneration = 0
    /// SwiftUI variant: the running snap (from, to, start), to compute the in-flight position.
    @ObservationIgnored private var snapFrom: CGPoint?
    @ObservationIgnored private var snapTo: CGPoint?
    @ObservationIgnored private var snapStartedAt: Double = 0
    /// SwiftUI variant: where the flying disc must be at the start of the running transition
    /// (mini rect for an open, landing rect for a close): first moving frame = first frame that
    /// differs from it by more than `movingTolerance` (the same rule as the UIKit variant).
    @ObservationIgnored private var flightStartRect: CGRect?
    static let movingTolerance: CGFloat = 0.5
    /// SwiftUI variant: token of the newest open animation (initial flight or a retarget); only its
    /// completion finishes the open.
    @ObservationIgnored private var openAnimationToken = 0

    init(player: SpikePlayer, vinyl: VinylLab, disc: DiscModel) {
        self.player = player
        self.vinyl = vinyl
        self.disc = disc
        lab = ShellLab()
        playerHooks = VinylScreenHooks()
        haptics = UIImpactFeedbackGenerator(style: .light)
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.miniXKey) != nil, defaults.object(forKey: Self.miniYKey) != nil {
            miniNormalized = DiscPoint(
                x: defaults.double(forKey: Self.miniXKey), y: defaults.double(forKey: Self.miniYKey))
        } else {
            miniNormalized = MiniVinylAnchor.bottomTrailing.normalized
        }
        playerHooks.onReduce = { [weak self] in self?.closePlayer() }
        playerHooks.onDiscSquare = { [weak self] square in self?.setDiscSquare(square) }
        applyHooks()
    }

    /// The single place the phase changes: the hooks follow it.
    private func setPhase(_ newPhase: PlayerPhase) {
        guard newPhase != phase else { return }
        phase = newPhase
        applyHooks()
    }

    private func applyHooks() {
        let hooks = playerHooks
        let expanded = phase == .expanded
        if hooks.scratchDiscHidden == expanded { hooks.scratchDiscHidden = !expanded }
        if hooks.isActive != coversContent { hooks.isActive = coversContent }
    }

    // MARK: Derived state

    /// The player covers the tabs (from the end of an open to the end of a close): tabs out of the
    /// accessibility tree, status bar and home indicator hidden.
    var coversContent: Bool { phase == .expanded || phase == .collapsing }
    var isPlaying: Bool { player.isPlaying }

    var miniLayout: MiniVinylLayout {
        MiniVinylLayout(
            safeRect: LayoutRect(
                x: Double(safeRect.minX), y: Double(safeRect.minY), width: Double(safeRect.width),
                height: Double(safeRect.height)),
            diameter: Double(Self.miniDiameter), margin: Double(Self.miniMargin))
    }

    /// Mini-vinyl resting center (global coordinates).
    var miniCenter: CGPoint {
        let point = miniLayout.position(normalized: miniNormalized)
        return CGPoint(x: point.x, y: point.y)
    }

    /// SwiftUI variant: the base the drag offset is added to (the grab point during a re-grab).
    var miniRestCenter: CGPoint { miniGrabCenter ?? miniCenter }

    /// The mini disc's square around `center` (global).
    private func miniRect(center: CGPoint) -> CGRect {
        let side = Self.miniDiameter
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    /// Landing rect, or an estimate before the player was ever laid out (only used if the player
    /// does not report its geometry in time).
    var flightRect: CGRect {
        if let landingRect { return landingRect }
        let width = max(windowSize.width, 1)
        let diameter = ScratchTouchView.drawnDiscDiameter(forSide: width)
        let center = CGPoint(x: width / 2, y: max(windowSize.height, 1) * 0.42)
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }

    /// Fraction of the current track played (`nil` without an engine).
    var playbackProgress: Double? {
        guard let engine = vinyl.engine else { return nil }
        let duration = engine.currentDuration
        guard duration > 0 else { return nil }
        return min(max(engine.currentTime / duration, 0), 1)
    }

    // MARK: Geometry inputs

    /// The main window (from `WindowReader`, asynchronously after layout).
    func mainWindowChanged(_ window: UIWindow) {
        if mainWindow !== window {
            mainWindow = window
            applyOverlay()
        }
        windowSize = window.bounds.size
        windowInsets = window.safeAreaInsets
        updateSafeRect()
    }

    func setTabBarTop(_ top: CGFloat) {
        guard top.isFinite, top != tabBarTop else { return }
        tabBarTop = top
        updateSafeRect()
    }

    private func updateSafeRect() {
        guard windowSize.width > 0, windowSize.height > 0 else { return }
        let top = windowInsets.top
        let bottom = tabBarTop ?? (windowSize.height - windowInsets.bottom - 49)
        let rect = CGRect(
            x: windowInsets.left, y: top, width: max(0, windowSize.width - windowInsets.left - windowInsets.right),
            height: max(0, bottom - top))
        guard rect != safeRect else { return }
        safeRect = rect
        refreshDiscBase()
        overlay?.layoutChanged()
    }

    /// SwiftUI variant: re-bases the flying disc on the current flight rect, only while collapsed
    /// and still (the visual does not change: offset and scale are relative to the base).
    private func refreshDiscBase() {
        guard phase == .collapsed, !miniFingerDown else { return }
        let target = flightRect
        guard target != discBase else { return }
        discBase = target
    }

    /// The player's disc touch square (global): landing rect = the drawn disc inside it.
    func setDiscSquare(_ square: CGRect) {
        guard square.width > 0, square.height > 0, square.minX.isFinite, square.minY.isFinite else { return }
        let diameter = ScratchTouchView.drawnDiscDiameter(forSide: min(square.width, square.height))
        let rect = CGRect(
            x: square.midX - diameter / 2, y: square.midY - diameter / 2, width: diameter, height: diameter)
        if rect != landingRect {
            if phase == .expanding && variant == .swiftUI {
                retargetOpenFlight(to: rect)
            } else {
                landingRect = rect
                refreshDiscBase()
                overlay?.layoutChanged()
            }
        }
        if pendingFlight { startOpenFlight() }
    }

    /// SwiftUI variant: the landing rect moved during the open: the flight bends toward it with
    /// the same spring (SwiftUI merges the animations, keeping the velocity).
    private func retargetOpenFlight(to rect: CGRect) {
        openAnimationToken &+= 1
        let token = openAnimationToken
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
            landingRect = rect
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.openAnimationFinished(token: token) }
        }
    }

    // MARK: Variant

    func setVariant(_ newVariant: OverlayVariant) {
        if newVariant != variant {
            if phase != .collapsed { forceCollapsed() }
            abortMiniDrag()
            DiagLog.log("shell: overlay \(newVariant.rawValue)")
        }
        variant = newVariant
        applyOverlay()
    }

    /// Installs the overlay window for the UIKit variant (once the main window is known), removes
    /// it otherwise.
    private func applyOverlay() {
        if variant == .uikitWindow, let window = mainWindow, let scene = window.windowScene {
            guard overlay == nil else { return }
            let controller = OverlayWindowController(shell: self)
            overlay = controller
            controller.install(scene: scene, mainWindow: window)
        } else if variant != .uikitWindow, let controller = overlay {
            controller.uninstall()
            overlay = nil
        }
    }

    private func forceCollapsed() {
        abortMiniDrag()
        lab.cancelTransition()
        pendingFlight = false
        setPhase(.collapsed)
        discAtPlayer = false
        chromeOpacity = 0
        refreshDiscBase()
    }

    // MARK: Transitions

    /// Mini -> player (tap, VoiceOver action).
    func openPlayer() {
        guard phase == .collapsed else { return }
        let start = CACurrentMediaTime()
        if miniDragActive || miniFingerDown { abortMiniDrag() }
        lab.beginTransition(.open, variant: variant, start: start)
        flightStartRect = miniRect(center: miniCenter)
        setPhase(.expanding)
        overlay?.phaseChanged()
        // SwiftUI: always at once (cached landing rect, else the estimate, retargeted later).
        if landingRect != nil || variant == .swiftUI {
            startOpenFlight()
        } else {
            // First open: the player reports its disc after its first layout (normally the next
            // frame); the estimate is only a fallback.
            pendingFlight = true
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.pendingFlight else { return }
                DiagLog.log("shell: landing rect late, estimated")
                self.startOpenFlight()
            }
        }
    }

    private func startOpenFlight() {
        pendingFlight = false
        guard phase == .expanding else { return }
        switch variant {
        case .swiftUI:
            openAnimationToken &+= 1
            let token = openAnimationToken
            withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
                discAtPlayer = true
                chromeOpacity = 1
            } completion: { [weak self] in
                MainActor.assumeIsolated { self?.openAnimationFinished(token: token) }
            }
        case .uikitWindow:
            withAnimation(Self.flightAnimation) {
                chromeOpacity = 1
            }
            if let overlay {
                overlay.flyToPlayer(landing: flightRect) { [weak self] in self?.finishOpen() }
            } else {
                finishOpen()
            }
        }
    }

    private func openAnimationFinished(token: Int) {
        guard token == openAnimationToken else { return }  // a retarget is still running
        finishOpen()
    }

    private func finishOpen() {
        guard phase == .expanding else { return }
        setPhase(.expanded)
        lab.completeTransition(timestamp: CACurrentMediaTime())
        overlay?.handOffToPlayer()
    }

    /// Player -> mini ("Riduci", handle drag, "Chiudi").
    func closePlayer() {
        guard phase == .expanded else { return }
        let start = CACurrentMediaTime()
        lab.beginTransition(.close, variant: variant, start: start)
        flightStartRect = flightRect
        setPhase(.collapsing)
        switch variant {
        case .swiftUI:
            withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
                discAtPlayer = false
                chromeOpacity = 0
            } completion: { [weak self] in
                MainActor.assumeIsolated { self?.finishClose() }
            }
        case .uikitWindow:
            withAnimation(Self.flightAnimation) {
                chromeOpacity = 0
            }
            if let overlay {
                overlay.flyToMini(from: flightRect) { [weak self] in self?.finishClose() }
            } else {
                finishClose()
            }
        }
    }

    private func finishClose() {
        guard phase == .collapsing else { return }
        setPhase(.collapsed)
        lab.completeTransition(timestamp: CACurrentMediaTime())
        refreshDiscBase()
        overlay?.phaseChanged()
    }

    func togglePlayback() {
        player.toggle()
    }

    // MARK: Mini-vinyl drag and snap

    /// The drag offset (from `miniRestCenter`) that keeps the whole disc inside the safe rect.
    func clampedDrag(_ translation: CGSize) -> CGSize {
        let center = miniRestCenter
        let point = miniLayout.clamp(position: DiscPoint(
            x: Double(center.x + translation.width), y: Double(center.y + translation.height)))
        return CGSize(width: CGFloat(point.x) - center.x, height: CGFloat(point.y) - center.y)
    }

    /// Clamped absolute center for the UIKit variant's pan.
    func clampedMiniCenter(_ point: CGPoint) -> CGPoint {
        let clamped = miniLayout.clamp(position: DiscPoint(x: Double(point.x), y: Double(point.y)))
        return CGPoint(x: clamped.x, y: clamped.y)
    }

    /// A new drag gesture on the mini (idempotent while the finger stays down). Every gesture is
    /// a new session: a re-grab during the snap ends the previous session there and bumps the
    /// generation, so the old snap's completion does nothing.
    func miniDragBegan() {
        guard !miniFingerDown else { return }
        let now = CACurrentMediaTime()
        miniFingerDown = true
        if miniDragActive { lab.endDrag(at: now) }
        miniDragActive = true
        dragGeneration &+= 1
        haptics.prepare()
        lab.beginDrag(variant: variant, at: now)
        if variant == .swiftUI { catchSnapInFlight(now: now) }
    }

    /// SwiftUI variant: if a snap is still moving, the disc is frozen where it is on screen (the
    /// snap's spring evaluated at `now`, the same `Spring` the animation uses), without animation,
    /// so the new drag starts under the finger. Otherwise the grab point is the resting center.
    private func catchSnapInFlight(now: Double) {
        let elapsed = now - snapStartedAt
        guard let from = snapFrom, let to = snapTo, elapsed >= 0, elapsed < 1.0 else {
            snapFrom = nil
            snapTo = nil
            if miniGrabCenter != nil { withoutAnimation { miniGrabCenter = nil } }
            return
        }
        let spring = Spring(duration: Self.flightDuration, bounce: 0)
        let progress: Double = spring.value(target: 1.0, initialVelocity: 0.0, time: elapsed)
        let point = CGPoint(
            x: from.x + (to.x - from.x) * CGFloat(progress), y: from.y + (to.y - from.y) * CGFloat(progress))
        snapFrom = nil
        snapTo = nil
        withoutAnimation { miniGrabCenter = point }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    /// SwiftUI variant: the drag gesture ended without `onEnded` (system cancel: call, Control
    /// Center, backgrounding): the @GestureState offset springs back to the resting center and
    /// the session ends without a snap tick.
    func miniDragCancelled() {
        guard miniFingerDown else { return }
        miniFingerDown = false
        if miniGrabCenter != nil {
            withAnimation(Self.flightAnimation) { miniGrabCenter = nil }
        }
        if miniDragActive { endMiniDrag() }
    }

    /// Clears any drag session (variant switch, forced collapse, overlay removal).
    func abortMiniDrag() {
        miniFingerDown = false
        snapFrom = nil
        snapTo = nil
        miniGrabCenter = nil
        dragGeneration &+= 1
        if miniDragActive { endMiniDrag() }
    }

    /// Release at `center` (global) with `velocity` (pt/s): the anchor to snap to, already stored
    /// and persisted. The caller animates (SwiftUI: inside `withAnimation`, see `settleMini`).
    @discardableResult
    func releaseMini(at center: CGPoint, velocity: CGVector) -> Int {
        let anchor = miniLayout.nearestAnchor(
            position: DiscPoint(x: Double(center.x), y: Double(center.y)),
            velocity: DiscPoint(x: Double(velocity.dx), y: Double(velocity.dy)))
        miniFingerDown = false
        setMiniNormalized(anchor.normalized)
        return dragGeneration
    }

    /// SwiftUI variant: release + snap animation; the @GestureState offset resets with the same
    /// spring, so the disc moves continuously from the release point to the anchor.
    func settleMini(releasedAt center: CGPoint, velocity: CGVector) {
        let anchor = miniLayout.nearestAnchor(
            position: DiscPoint(x: Double(center.x), y: Double(center.y)),
            velocity: DiscPoint(x: Double(velocity.dx), y: Double(velocity.dy)))
        miniFingerDown = false
        let generation = dragGeneration
        snapFrom = center
        snapTo = miniLayout.position(of: anchor).cgPoint
        snapStartedAt = CACurrentMediaTime()
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
            miniGrabCenter = nil
            setMiniNormalized(anchor.normalized)
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.snapFinished(generation: generation) }
        }
    }

    /// The snap landed: haptic tick, end of the drag window (if no newer drag started).
    func snapFinished(generation: Int) {
        guard miniDragActive, generation == dragGeneration else { return }
        haptics.impactOccurred()
        endMiniDrag()
    }

    private func endMiniDrag() {
        miniDragActive = false
        lab.endDrag(at: CACurrentMediaTime())
    }

    /// VoiceOver "sposta in un angolo".
    func moveMini(to anchor: MiniVinylAnchor) {
        guard phase == .collapsed else { return }
        switch variant {
        case .swiftUI:
            withAnimation(Self.flightAnimation) {
                miniGrabCenter = nil
                setMiniNormalized(anchor.normalized)
            }
        case .uikitWindow:
            setMiniNormalized(anchor.normalized)
            overlay?.animateMiniToRest()
        }
    }

    private func setMiniNormalized(_ point: DiscPoint) {
        miniNormalized = point
        UserDefaults.standard.set(point.x, forKey: Self.miniXKey)
        UserDefaults.standard.set(point.y, forKey: Self.miniYKey)
    }

    // MARK: Frames

    /// SwiftUI variant: a frame of the flying / mini disc (main window display link).
    func flyingDiscFrame(view: UIView, timestamp: Double, targetTimestamp: Double) {
        lab.recordFrame(variant: .swiftUI, surface: .mainWindow, timestamp: timestamp, targetTimestamp: targetTimestamp)
        guard lab.needsMovingFrame, let start = flightStartRect else { return }
        let rect = view.convert(view.bounds, to: nil)
        let tolerance = Self.movingTolerance
        if abs(rect.midX - start.midX) > tolerance || abs(rect.midY - start.midY) > tolerance
            || abs(rect.width - start.width) > tolerance {
            lab.markMovingFrame(timestamp: targetTimestamp)
        }
    }
}

private extension DiscPoint {
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}
