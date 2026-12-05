import QuartzCore
import SonanceCore
import UIKit

/// A window that only takes the touches that land on `passthroughTarget` (the mini-vinyl);
/// everywhere else `hitTest` returns `nil` and UIKit offers the touch to the window below.
final class PassthroughWindow: UIWindow {
    weak var passthroughTarget: UIView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event), let target = passthroughTarget,
              !target.isHidden, hit.isDescendant(of: target)
        else { return nil }
        return hit
    }
}

/// Root of the overlay window: transparent, portrait, and it does not take over the status bar,
/// the home indicator or the deferred system gestures: it forwards the main window's choices
/// (the player hides the status bar and the home indicator).
final class OverlayRootViewController: UIViewController {
    weak var mainWindow: UIWindow?

    override func loadView() {
        let root = UIView()
        root.backgroundColor = .clear
        view = root
    }

    /// The topmost controller of the main window (its presented modal, if any).
    private var forwarded: UIViewController? {
        var current: UIViewController? = mainWindow?.rootViewController
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    override var prefersStatusBarHidden: Bool {
        guard let target = forwarded else { return false }
        return (target.childForStatusBarHidden ?? target).prefersStatusBarHidden
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard let target = forwarded else { return .default }
        return (target.childForStatusBarStyle ?? target).preferredStatusBarStyle
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        guard let target = forwarded else { return false }
        return (target.childForHomeIndicatorAutoHidden ?? target).prefersHomeIndicatorAutoHidden
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        guard let target = forwarded else { return [] }
        return (target.childForScreenEdgesDeferringSystemGestures ?? target).preferredScreenEdgesDeferringSystemGestures
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    /// Re-reads the forwarded appearance (call when the player phase changes).
    func refreshSystemAppearance() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    }
}

/// The mini-vinyl container of the overlay window: records the lift timestamp of the last touch
/// (tap lift -> command delay) and is the VoiceOver element "Mini-player".
final class MiniOverlayView: UIView {
    private(set) var lastTouchEnd: Double?
    var onActivate: (@MainActor () -> Void)?

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { lastTouchEnd = touch.timestamp }
        super.touchesEnded(touches, with: event)
    }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

/// Variant B (dedicated UIKit window): a `PassthroughWindow` on the main window's scene at level
/// `.normal + 1`, never key. The mini-vinyl is a `DiscLayerView` inside a container sized as the
/// player's landing disc and scaled down with `transform` (as in variant A, no bounds animation);
/// pan with `UIPanGestureRecognizer`, snap and flight with `UIViewPropertyAnimator` (0.3 s,
/// damping 1). Landing rects come from the main window and are converted window -> window.
///
/// Modals: while the main window presents anything (sheet, fullScreenCover, alert, share sheet)
/// the overlay window hides. Detection: `presentedViewController` anywhere in the main window's
/// controller tree, checked at every frame of the visible disc (reacts at the `present` call,
/// before the modal animates in) and every 100 ms by a task (to come back after the dismissal,
/// when the disc is hidden and has no frames).
@MainActor
final class OverlayWindowController: NSObject {
    private weak var shell: ShellModel?
    private weak var mainWindow: UIWindow?
    private var window: PassthroughWindow?
    private var rootController: OverlayRootViewController?
    private let container: MiniOverlayView
    private var disc: DiscLayerView?
    private let ringView: UIView
    private let ringTrack: CAShapeLayer
    private let ringProgress: CAShapeLayer
    private var animator: UIViewPropertyAnimator?
    private var dragStartCenter: CGPoint = .zero
    /// Side of the container (= landing disc diameter in this window).
    private var flightSide: CGFloat = 0
    private var hiddenForModal = false
    /// A layout change arrived during a drag, snap or flight: applied when it ends.
    private var layoutDirty = false
    /// The scratch disc took over: the overlay disc is parked (hidden) until the next close.
    private var parked = false
    /// Frames to wait after the hand-off before hiding (the SwiftUI scratch disc shows first).
    private var handOffFrames = 0
    private var modalTask: Task<Void, Never>?
    private var frameCount = 0
    /// Model position and scale at the start of a flight (first-moving-frame detection).
    private var flightProbe: (position: CGPoint, scale: CGFloat)?

    init(shell: ShellModel) {
        self.shell = shell
        container = MiniOverlayView(frame: .zero)
        ringView = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        ringTrack = CAShapeLayer()
        ringProgress = CAShapeLayer()
        super.init()
    }

    // MARK: Install

    func install(scene: UIWindowScene, mainWindow: UIWindow) {
        guard window == nil, let shell else { return }
        self.mainWindow = mainWindow
        let overlayWindow = PassthroughWindow(windowScene: scene)
        overlayWindow.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        overlayWindow.backgroundColor = .clear
        let root = OverlayRootViewController()
        root.mainWindow = mainWindow
        overlayWindow.rootViewController = root
        let rootView: UIView = root.view

        let discView = DiscLayerView(model: shell.disc)
        discView.isUserInteractionEnabled = false
        discView.showsShadow = true
        discView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        discView.onFrame = { [weak self] timestamp, target in
            self?.discFrame(timestamp: timestamp, targetTimestamp: target)
        }
        container.addSubview(discView)
        disc = discView

        configureRing()
        rootView.addSubview(ringView)
        rootView.addSubview(container)
        configureGestures()
        configureAccessibility()

        overlayWindow.passthroughTarget = container
        overlayWindow.isHidden = false  // visible, never key (no makeKeyAndVisible)
        window = overlayWindow
        rootController = root
        layoutChanged()
        startModalWatch()
        DiagLog.log("shell: overlay window installed")
    }

    func uninstall() {
        shell?.abortMiniDrag()  // a stopped snap never calls its completion
        modalTask?.cancel()
        modalTask = nil
        animator?.stopAnimation(true)
        animator = nil
        disc?.removeFromSuperview()  // leaves the window: its display link stops
        disc = nil
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        rootController = nil
        DiagLog.log("shell: overlay window removed")
    }

    private func configureRing() {
        let bounds = ringView.bounds
        let path = UIBezierPath(
            arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 1.5,
            startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true
        ).cgPath
        ringTrack.path = path
        ringTrack.fillColor = nil
        ringTrack.strokeColor = UIColor(white: 1, alpha: 0.25).cgColor
        ringTrack.lineWidth = 3
        ringProgress.path = path
        ringProgress.fillColor = nil
        ringProgress.strokeColor = UIColor.white.cgColor
        ringProgress.lineWidth = 3
        ringProgress.lineCap = .round
        ringProgress.strokeEnd = 0
        ringView.layer.addSublayer(ringTrack)
        ringView.layer.addSublayer(ringProgress)
        ringView.isUserInteractionEnabled = false
        ringView.backgroundColor = .clear
    }

    private func configureGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        single.require(toFail: double)
        // The view still sees touchesEnded at the lift (for the tap -> command delay).
        for tap in [single, double] {
            tap.cancelsTouchesInView = false
            tap.delaysTouchesEnded = false
        }
        container.addGestureRecognizer(pan)
        container.addGestureRecognizer(double)
        container.addGestureRecognizer(single)
    }

    private func configureAccessibility() {
        container.isAccessibilityElement = true
        container.accessibilityLabel = "Mini-player"
        container.accessibilityHint = "Apre il player"
        container.accessibilityTraits = .button
        container.onActivate = { [weak self] in self?.shell?.openPlayer() }
        let actions: [(String, MiniVinylAnchor?)] = [
            ("Apri player", nil), ("Play o pausa", nil),
            ("Sposta in alto a sinistra", .topLeading), ("Sposta in alto a destra", .topTrailing),
            ("Sposta in basso a sinistra", .bottomLeading), ("Sposta in basso a destra", .bottomTrailing),
        ]
        container.accessibilityCustomActions = actions.enumerated().map { index, entry in
            UIAccessibilityCustomAction(name: entry.0) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let shell = self?.shell else { return }
                    if let anchor = entry.1 {
                        shell.moveMini(to: anchor)
                    } else if index == 0 {
                        shell.openPlayer()
                    } else {
                        shell.togglePlayback()
                    }
                }
                return true
            }
        }
        updateAccessibilityValue()
    }

    private func updateAccessibilityValue() {
        container.accessibilityValue = (shell?.isPlaying ?? false) ? "in riproduzione" : "in pausa"
    }

    // MARK: Geometry

    private func toOverlay(_ point: CGPoint) -> CGPoint {
        guard let window else { return point }
        return window.convert(point, from: mainWindow)
    }

    private func toOverlay(_ rect: CGRect) -> CGRect {
        guard let window else { return rect }
        return window.convert(rect, from: mainWindow)
    }

    private func toMain(_ point: CGPoint) -> CGPoint {
        guard let window else { return point }
        return window.convert(point, to: mainWindow)
    }

    /// Container sized as the landing disc (transform reset first: bounds only, no texture work).
    private func applyFlightSide(_ side: CGFloat) {
        let newSide = max(side, 1)
        guard abs(newSide - flightSide) > 0.5 else { return }
        container.transform = .identity
        container.bounds = CGRect(x: 0, y: 0, width: newSide, height: newSide)
        disc?.frame = container.bounds
        flightSide = newSide
    }

    /// Safe rect, landing rect or mini position changed: re-place the resting mini (not during a
    /// drag, a snap or a flight).
    func layoutChanged() {
        guard let shell, shell.phase == .collapsed, animator == nil, !shell.miniDragActive else {
            layoutDirty = true
            return
        }
        applyRest()
    }

    /// After a drag, snap or flight: applies a layout change that arrived meanwhile.
    private func applyPendingLayout() {
        guard layoutDirty else { return }
        layoutDirty = false
        layoutChanged()
    }

    private func applyRest() {
        guard let shell else { return }
        layoutDirty = false
        applyFlightSide(toOverlay(shell.flightRect).width)
        let center = toOverlay(shell.miniCenter)
        container.transform = .identity
        container.center = center
        container.transform = restTransform
        ringView.center = center
        container.isUserInteractionEnabled = true
        updateVisibility()
    }

    private var restTransform: CGAffineTransform {
        let scale = ShellModel.miniDiameter / max(flightSide, 1)
        return CGAffineTransform(scaleX: scale, y: scale)
    }

    // MARK: Flight

    func phaseChanged() {
        rootController?.refreshSystemAppearance()
        updateVisibility()
    }

    func flyToPlayer(landing: CGRect, completion: @escaping @MainActor @Sendable () -> Void) {
        guard window != nil else {
            completion()
            return
        }
        stopAnimator()
        container.isUserInteractionEnabled = false
        // Re-size first if the landing size changed (the visual size stays the mini's).
        let rect = toOverlay(landing)
        if abs(rect.width - flightSide) > 0.5 {
            let center = container.center
            applyFlightSide(rect.width)
            container.center = center
            container.transform = restTransform
        }
        updateVisibility()
        flightProbe = (container.layer.position, container.transform.a)
        let target = CGPoint(x: rect.midX, y: rect.midY)
        let flight = UIViewPropertyAnimator(duration: ShellModel.flightDuration, dampingRatio: 1) { [container] in
            container.center = target
            container.transform = .identity
        }
        run(flight, completion: completion)
    }

    /// The scratch disc is showing: park the overlay disc after two frames (never a frame with
    /// neither disc on screen).
    func handOffToPlayer() {
        handOffFrames = 2
        rootController?.refreshSystemAppearance()
    }

    func flyToMini(from landing: CGRect, completion: @escaping @MainActor @Sendable () -> Void) {
        guard let shell, window != nil else {
            completion()
            return
        }
        stopAnimator()
        handOffFrames = 0
        parked = false
        container.isUserInteractionEnabled = false
        let rect = toOverlay(landing)
        applyFlightSide(rect.width)
        container.transform = .identity
        container.center = CGPoint(x: rect.midX, y: rect.midY)
        updateVisibility()  // the disc shows on the landing rect, above the player
        flightProbe = (container.layer.position, container.transform.a)
        let target = toOverlay(shell.miniCenter)
        let scaled = restTransform
        let flight = UIViewPropertyAnimator(duration: ShellModel.flightDuration, dampingRatio: 1) { [container] in
            container.center = target
            container.transform = scaled
        }
        run(flight) { [weak self] in
            guard let self else { return }
            self.ringView.center = target
            self.container.isUserInteractionEnabled = true
            completion()
            self.rootController?.refreshSystemAppearance()
        }
    }

    /// VoiceOver "sposta in un angolo": animate to the stored position.
    func animateMiniToRest() {
        guard let shell, shell.phase == .collapsed else { return }
        stopAnimator()
        let target = toOverlay(shell.miniCenter)
        let move = UIViewPropertyAnimator(
            duration: ShellModel.flightDuration, dampingRatio: 1
        ) { [container, ringView] in
            container.center = target
            ringView.center = target
        }
        run(move) {}
    }

    private func run(_ newAnimator: UIViewPropertyAnimator, completion: @escaping @MainActor @Sendable () -> Void) {
        animator = newAnimator
        newAnimator.addCompletion { [weak self, weak newAnimator] _ in
            MainActor.assumeIsolated {
                if let self, let finished = newAnimator, self.animator === finished { self.animator = nil }
                completion()
                self?.applyPendingLayout()
            }
        }
        newAnimator.startAnimation()
    }

    /// Stops a running animator, leaving the views where they are on screen.
    private func stopAnimator() {
        guard let running = animator else { return }
        animator = nil
        running.stopAnimation(true)
    }

    // MARK: Gestures

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let shell, let rootView = rootController?.view else { return }
        switch recognizer.state {
        case .began:
            guard shell.phase == .collapsed else { return }
            stopAnimator()
            dragStartCenter = container.center
            shell.miniDragBegan()
        case .changed:
            guard shell.miniDragActive else { return }
            let translation = recognizer.translation(in: rootView)
            let wanted = CGPoint(x: dragStartCenter.x + translation.x, y: dragStartCenter.y + translation.y)
            let clamped = toOverlay(shell.clampedMiniCenter(toMain(wanted)))
            container.center = clamped
            ringView.center = clamped
        case .ended, .cancelled, .failed:
            guard shell.miniDragActive else { return }
            let velocity = recognizer.velocity(in: rootView)
            let generation = shell.releaseMini(
                at: toMain(container.center), velocity: CGVector(dx: velocity.x, dy: velocity.y))
            let target = toOverlay(shell.miniCenter)
            let snap = UIViewPropertyAnimator(
                duration: ShellModel.flightDuration, dampingRatio: 1
            ) { [container, ringView] in
                container.center = target
                ringView.center = target
            }
            run(snap) { [weak shell] in
                shell?.snapFinished(generation: generation)
            }
        default:
            break
        }
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        guard let shell, shell.phase == .collapsed else { return }
        if let lift = container.lastTouchEnd {
            shell.lab.recordTapToCommand(variant: .uikitWindow, seconds: CACurrentMediaTime() - lift)
        }
        shell.openPlayer()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        shell?.togglePlayback()
    }

    // MARK: Frames, visibility, modals

    private func discFrame(timestamp: Double, targetTimestamp: Double) {
        guard let shell else { return }
        shell.lab.recordFrame(
            variant: .uikitWindow, surface: .overlayWindow, timestamp: timestamp, targetTimestamp: targetTimestamp)
        if shell.lab.needsMovingFrame, let probe = flightProbe {
            let layer: CALayer = container.layer.presentation() ?? container.layer
            let tolerance = ShellModel.movingTolerance
            let moved = abs(layer.position.x - probe.position.x) > tolerance
                || abs(layer.position.y - probe.position.y) > tolerance
                || abs(layer.affineTransform().a - probe.scale) * max(flightSide, 1) > tolerance
            if moved {
                shell.lab.markMovingFrame(timestamp: targetTimestamp)
                flightProbe = nil
            }
        }
        if handOffFrames > 0 {
            handOffFrames -= 1
            if handOffFrames == 0 && shell.phase == .expanded {
                parked = true
                updateVisibility()
            }
        }
        checkModal()
        frameCount &+= 1
        if frameCount % 30 == 0 {
            updateRing()
            updateAccessibilityValue()
        }
    }

    private func updateRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringProgress.strokeEnd = CGFloat(shell?.playbackProgress ?? 0)
        CATransaction.commit()
    }

    private func updateVisibility() {
        guard let shell else { return }
        if shell.phase == .collapsing || shell.phase == .collapsed { parked = false }
        let discHidden = hiddenForModal || parked
        if container.isHidden && !discHidden {
            // Shown again (after a modal or a parked phase): the pause is not a frame interval.
            shell.lab.surfaceResumed(variant: .uikitWindow)
        }
        container.isHidden = discHidden
        disc?.isHidden = discHidden  // pauses its display link
        ringView.isHidden = discHidden || shell.phase != .collapsed
        window?.isHidden = hiddenForModal  // out of the accessibility tree under a modal
    }

    private func startModalWatch() {
        modalTask?.cancel()
        modalTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let controller = self else { return }
                controller.checkModal()
            }
        }
    }

    private func checkModal() {
        let modal = Self.hasModal(mainWindow?.rootViewController)
        guard modal != hiddenForModal else { return }
        hiddenForModal = modal
        updateVisibility()
        DiagLog.log("shell: overlay \(modal ? "hidden under a modal" : "shown again")")
    }

    /// A modal presented by any controller of the tree (SwiftUI presents sheets and covers as
    /// UIKit modals from its hosting controllers).
    private static func hasModal(_ controller: UIViewController?) -> Bool {
        guard let controller else { return false }
        if controller.presentedViewController != nil { return true }
        return controller.children.contains { hasModal($0) }
    }
}
