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
/// - Open: `phase = .expanding` inserts the player (chrome at opacity 0, scratch disc hidden); the
///   flight starts as soon as the landing rect is known (first layout of the player, or the one
///   reported earlier). Completion: `.expanded`, the scratch disc shows, the flying disc hides.
/// - Close: `.collapsing` hides the scratch disc and shows the flying disc on the landing rect,
///   then flies it to the mini; completion: `.collapsed`, the player is removed.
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
    /// Where the mini-vinyl may live: below the top safe inset, above the tab bar.
    private(set) var safeRect: CGRect = .zero
    /// Mini-vinyl position, 0...1 over the free area (`MiniVinylLayout`), persisted.
    private(set) var miniNormalized: DiscPoint

    let player: SpikePlayer
    let vinyl: VinylLab
    let disc: DiscModel
    let lab: ShellLab

    @ObservationIgnored private weak var mainWindow: UIWindow?
    @ObservationIgnored private var windowSize: CGSize = .zero
    @ObservationIgnored private var windowInsets: UIEdgeInsets = .zero
    @ObservationIgnored private var tabBarTop: CGFloat?
    @ObservationIgnored private var overlay: OverlayWindowController?
    @ObservationIgnored private var pendingFlight = false
    @ObservationIgnored private let haptics: UIImpactFeedbackGenerator
    /// A mini drag (or its snap) is in progress; the generation tells a stale snap completion.
    @ObservationIgnored private(set) var miniDragActive = false
    @ObservationIgnored private var dragGeneration = 0
    /// SwiftUI variant: window rect of the flying disc at the latest frame and at the start of the
    /// running transition (first-moving-frame detection).
    @ObservationIgnored private var flyingRectAtFrame: CGRect?
    @ObservationIgnored private var flyingRectAtStart: CGRect?

    init(player: SpikePlayer, vinyl: VinylLab, disc: DiscModel) {
        self.player = player
        self.vinyl = vinyl
        self.disc = disc
        lab = ShellLab()
        haptics = UIImpactFeedbackGenerator(style: .light)
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.miniXKey) != nil, defaults.object(forKey: Self.miniYKey) != nil {
            miniNormalized = DiscPoint(
                x: defaults.double(forKey: Self.miniXKey), y: defaults.double(forKey: Self.miniYKey))
        } else {
            miniNormalized = MiniVinylAnchor.bottomTrailing.normalized
        }
    }

    // MARK: Derived state

    var isPlayerLayerPresent: Bool { phase != .collapsed }
    var isScratchDiscHidden: Bool { phase != .expanded }
    var isPlaying: Bool { player.isPlaying }

    var miniLayout: MiniVinylLayout {
        MiniVinylLayout(
            safeRect: LayoutRect(
                x: Double(safeRect.minX), y: Double(safeRect.minY), width: Double(safeRect.width),
                height: Double(safeRect.height)),
            diameter: Double(Self.miniDiameter), margin: Double(Self.miniMargin))
    }

    /// Mini-vinyl center (global coordinates).
    var miniCenter: CGPoint {
        let point = miniLayout.position(normalized: miniNormalized)
        return CGPoint(x: point.x, y: point.y)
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
        overlay?.layoutChanged()
    }

    /// The player's disc touch square (global): landing rect = the drawn disc inside it.
    func setDiscSquare(_ square: CGRect) {
        guard square.width > 0, square.height > 0, square.minX.isFinite, square.minY.isFinite else { return }
        let diameter = ScratchTouchView.drawnDiscDiameter(forSide: min(square.width, square.height))
        let rect = CGRect(
            x: square.midX - diameter / 2, y: square.midY - diameter / 2, width: diameter, height: diameter)
        if rect != landingRect {
            landingRect = rect
            overlay?.layoutChanged()
        }
        if pendingFlight { startOpenFlight() }
    }

    // MARK: Variant

    func setVariant(_ newVariant: OverlayVariant) {
        if newVariant != variant && phase != .collapsed { forceCollapsed() }
        if newVariant != variant { DiagLog.log("shell: overlay \(newVariant.rawValue)") }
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
        lab.cancelTransition()
        pendingFlight = false
        phase = .collapsed
        discAtPlayer = false
        chromeOpacity = 0
    }

    // MARK: Transitions

    /// Mini -> player (tap, VoiceOver action).
    func openPlayer() {
        guard phase == .collapsed else { return }
        let start = CACurrentMediaTime()
        if miniDragActive { endMiniDrag() }
        lab.beginTransition(.open, variant: variant, start: start)
        flyingRectAtStart = flyingRectAtFrame
        phase = .expanding
        overlay?.phaseChanged()
        if landingRect != nil {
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
            withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
                discAtPlayer = true
                chromeOpacity = 1
            } completion: { [weak self] in
                MainActor.assumeIsolated { self?.finishOpen() }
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

    private func finishOpen() {
        guard phase == .expanding else { return }
        phase = .expanded
        lab.completeTransition(timestamp: CACurrentMediaTime())
        overlay?.handOffToPlayer()
    }

    /// Player -> mini ("Riduci", handle drag, "Chiudi").
    func closePlayer() {
        guard phase == .expanded else { return }
        let start = CACurrentMediaTime()
        lab.beginTransition(.close, variant: variant, start: start)
        flyingRectAtStart = flyingRectAtFrame
        phase = .collapsing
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
        phase = .collapsed
        lab.completeTransition(timestamp: CACurrentMediaTime())
        overlay?.phaseChanged()
    }

    func togglePlayback() {
        player.toggle()
    }

    // MARK: Mini-vinyl drag and snap

    /// The drag offset that keeps the whole disc inside the safe rect.
    func clampedDrag(_ translation: CGSize) -> CGSize {
        let center = miniCenter
        let point = miniLayout.clamp(position: DiscPoint(
            x: Double(center.x + translation.width), y: Double(center.y + translation.height)))
        return CGSize(width: CGFloat(point.x) - center.x, height: CGFloat(point.y) - center.y)
    }

    /// Clamped absolute center for the UIKit variant's pan.
    func clampedMiniCenter(_ point: CGPoint) -> CGPoint {
        let clamped = miniLayout.clamp(position: DiscPoint(x: Double(point.x), y: Double(point.y)))
        return CGPoint(x: clamped.x, y: clamped.y)
    }

    func miniDragBegan() {
        guard !miniDragActive else { return }
        miniDragActive = true
        dragGeneration &+= 1
        haptics.prepare()
        lab.beginDrag(variant: variant, at: CACurrentMediaTime())
    }

    /// Release at `center` (global) with `velocity` (pt/s): the anchor to snap to, already stored
    /// and persisted. The caller animates (SwiftUI: inside `withAnimation`, see `settleMini`).
    @discardableResult
    func releaseMini(at center: CGPoint, velocity: CGVector) -> Int {
        let anchor = miniLayout.nearestAnchor(
            position: DiscPoint(x: Double(center.x), y: Double(center.y)),
            velocity: DiscPoint(x: Double(velocity.dx), y: Double(velocity.dy)))
        setMiniNormalized(anchor.normalized)
        return dragGeneration
    }

    /// SwiftUI variant: release + snap animation; the @GestureState offset resets with the same
    /// spring, so the disc moves continuously from the release point to the anchor.
    func settleMini(releasedAt center: CGPoint, velocity: CGVector) {
        let anchor = miniLayout.nearestAnchor(
            position: DiscPoint(x: Double(center.x), y: Double(center.y)),
            velocity: DiscPoint(x: Double(velocity.dx), y: Double(velocity.dy)))
        let generation = dragGeneration
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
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
            withAnimation(Self.flightAnimation) { setMiniNormalized(anchor.normalized) }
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
        let rect = view.convert(view.bounds, to: nil)
        if lab.needsMovingFrame, let start = flyingRectAtStart, rect != start {
            lab.markMovingFrame(timestamp: targetTimestamp)
        }
        flyingRectAtFrame = rect
    }
}
