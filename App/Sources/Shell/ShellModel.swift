import Foundation
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore
import SwiftUI
import UIKit

/// The player's presentation.
enum PlayerPhase: String, Sendable {
    case collapsed
    case expanding
    case expanded
    case collapsing
}

/// State of the shell (SwiftUI overlay, ADR 0018): player phase, the places of the tab bar, of the well and of the
/// mini-vinyl in it (`MiniVinylLayout`), the landing rect of the flight, and the open / close transitions.
///
/// Coordinates are those of the main window (SwiftUI `.global` in the root hosting controller).
///
/// The player (`VinylScreen`) stays mounted at opacity 0 while collapsed: its disc reports the
/// landing rect at launch and an open only animates (no view tree to build in the open's first
/// frame). Everything costly or system-wide is driven by `playerHooks` and changes only when a
/// transition ENDS (`playerHooks.isActive` = `coversContent`, from `.expanded` until
/// `.collapsed`): engine attach (rising edge), the progress timer,
/// status bar / home indicator / deferred gestures, the tabs' accessibility. A transition start
/// changes only the animated values and the scratch disc visibility, in one update.
///
/// - Open: `.expanding`, the flight starts in the command handler toward the cached landing rect
///   (or the estimate); a landing rect reported mid-flight retargets with the same spring.
///   Completion of the latest animation: `.expanded`, the scratch disc shows, the flying disc hides.
/// - Close: `.collapsing` hides the scratch disc and shows the flying disc on the landing rect,
///   then flies it to the mini; completion: `.collapsed`.
/// - Transition start = `CACurrentMediaTime()` in the handler that issues the command (for the
///   mini's tap: after the double tap failed; that wait is not part of the transition).
@MainActor
@Observable
final class ShellModel {
    /// Diameter of the drawn mini disc.
    static let miniDiameter: CGFloat = CGFloat(MiniVinylLayout.diameter)
    static var flightAnimation: Animation {
        .spring(duration: MotionToken.flight.duration, bounce: MotionToken.flight.bounce)
    }

    private(set) var phase: PlayerPhase = .collapsed
    /// The flying disc rests on the landing rect (animated).
    private(set) var discAtPlayer = false
    /// Player chrome opacity (animated with the flight).
    private(set) var chromeOpacity: Double = 0
    /// Flying disc opacity: 1, except during a Reduce Motion cross-fade (the disc dips out at one
    /// end and in at the other instead of flying).
    private(set) var discOpacity: Double = 1
    /// The player's drawn disc in global coordinates (`nil` until the player was laid out once).
    private(set) var landingRect: CGRect?
    /// Where the flying disc view is laid out (its frame). Changed only while
    /// collapsed (never during a flight): the flight itself is scale + offset from this base.
    private(set) var discBase: CGRect = .zero
    /// The capsule of the tabs and the well of the record, from the window; empty until the window is known.
    private(set) var capsuleRect: CGRect = .zero
    private(set) var wellRect: CGRect = .zero
    /// Where the disc rests: the centre of the well.
    private(set) var miniCenter: CGPoint = .zero
    /// The area of the quick actions of the mini-vinyl.
    private(set) var quickActionArea: LayoutRect = LayoutRect(x: 0, y: 0, width: 0, height: 0)

    /// A tab the shell must show (slice 5.4, the self-test): `ShellRoot` selects it and clears the request.
    var requestedTab: ShellTab?
    /// The album or artist page Libreria must show (the player's title and artist): `LibraryTab` opens it and clears the request.
    var requestedDestination: LibraryDestination?
    /// The in-app self-test (Officina), slice 5.4.
    let selfTest: SelfTestModel = SelfTestModel()

    /// The software keyboard is on screen; it covers the bar and the mini-vinyl. For the log of the long frames.
    @ObservationIgnored private var keyboardVisible = false

    let player: PlayerModel
    let vinyl: VinylLab
    let disc: DiscModel
    let lab: ShellLab
    /// What the player screen needs from the shell (read by `VinylScreen` in small observed slots).
    let playerHooks: VinylScreenHooks
    /// The lists' scroll reports (`reportsScrollToShell()`), one instance for the app's lifetime.
    @ObservationIgnored private(set) var scrollReporter: ShellScrollReporter?

    @ObservationIgnored private var windowSize: CGSize = .zero
    @ObservationIgnored private var windowInsets: UIEdgeInsets = .zero
    /// Where the flying disc must be at the start of the running transition (mini rect for an
    /// open, landing rect for a close): first moving frame = first frame that differs from it by
    /// more than `movingTolerance`.
    @ObservationIgnored private var flightStartRect: CGRect?
    static let movingTolerance: CGFloat = 0.5
    /// Token of the newest open animation (initial flight or a retarget); only its completion
    /// finishes the open.
    @ObservationIgnored private var openAnimationToken = 0
    /// The running transition is a Reduce Motion cross-fade (decided once, when it starts: a setting
    /// toggled mid-transition does not change its kind).
    @ObservationIgnored private var transitionIsCrossFade = false
    /// Incremented per transition: a cross-fade step whose token is stale does nothing.
    @ObservationIgnored private var crossFadeToken = 0
    /// Player prewarm behind the splash (slice 5.2): `pending` until the player reported its disc while the splash
    /// is up, `running` for `prewarmDuration`, then `done` (once per process).
    @ObservationIgnored private var prewarmState: PrewarmState = .pending
    private enum PrewarmState {
        case pending
        case running
        case done
    }
    /// How long the hidden player is drawn behind the splash, seconds (a few frames are enough).
    static let prewarmDuration: Double = 0.25
    /// Chrome opacity while prewarming: not 0, so SwiftUI and Core Animation really draw it (the opaque splash
    /// covers it).
    static let prewarmOpacity: Double = 0.02
    /// Keyboard notification observers, removed in `deinit` (block observers are not removed automatically).
    @ObservationIgnored nonisolated(unsafe) private var keyboardObservers: [NSObjectProtocol] = []

    init(player: PlayerModel, vinyl: VinylLab, disc: DiscModel) {
        self.player = player
        self.vinyl = vinyl
        self.disc = disc
        lab = ShellLab()
        playerHooks = VinylScreenHooks()
        // Any scrolling is the Diagnostics "scorrimento" window (not "riposo").
        scrollReporter = ShellScrollReporter { [weak self] (scrolling: Bool) in self?.lab.setScrolling(scrolling) }
        playerHooks.onReduce = { [weak self] in self?.closePlayer() }
        playerHooks.onShowInLibrary = { [weak self] in self?.showInLibrary($0) }
        playerHooks.onShowRecord = { [weak self] in self?.showInDiscover($0) }
        playerHooks.onDiscSquare = { [weak self] square in self?.setDiscSquare(square) }
        applyHooks()
        observeKeyboard()
        lab.idleContext = { [weak self] in self?.hitchContext ?? "" }
    }

    /// What was on screen at an idle hitch (`ShellLab` log line).
    private var hitchContext: String {
        var parts: [String] = ["player \(phase.rawValue)"]
        if keyboardVisible { parts.append("tastiera") }
        if player.isPlaying { parts.append("in riproduzione") }
        if ImportCoordinator.shared.progress.isRunning { parts.append("import") }
        if case .running = RecognitionCoordinator.shared.activity { parts.append("riconoscimento") }
        return parts.joined(separator: " · ")
    }

    deinit {
        for observer: NSObjectProtocol in keyboardObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func observeKeyboard() {
        let center: NotificationCenter = NotificationCenter.default
        let willShow: NSObjectProtocol = center.addObserver(
            forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.setKeyboardVisible(true) }
        }
        let willHide: NSObjectProtocol = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main
        ) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.setKeyboardVisible(false) }
        }
        keyboardObservers = [willShow, willHide]
    }

    private func setKeyboardVisible(_ visible: Bool) { keyboardVisible = visible }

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

    /// The mini disc's square (global).
    private var miniRect: CGRect {
        let center: CGPoint = miniCenter
        let side: CGFloat = Self.miniDiameter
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

    /// Fraction of the current track played (`nil` with an empty queue or an unknown duration).
    var playbackProgress: Double? {
        guard player.hasQueue else { return nil }
        let duration: Double = player.currentDuration
        guard duration > 0 else { return nil }
        return min(max(player.currentTime / duration, 0), 1)
    }

    // MARK: Geometry inputs

    /// The main window (from `WindowReader`, asynchronously after layout).
    func mainWindowChanged(_ window: UIWindow) {
        windowSize = window.bounds.size
        windowInsets = window.safeAreaInsets
        updateBarLayout()
    }

    /// Everything from the window alone: the same numbers for the bar, the mini-vinyl, the flight and the pages' end.
    private func updateBarLayout() {
        guard windowSize.width > 0, windowSize.height > 0 else { return }
        let window: LayoutRect = LayoutRect(
            x: 0, y: 0, width: Double(windowSize.width), height: Double(windowSize.height))
        let safeTop: Double = Double(windowInsets.top)
        let safeBottom: Double = Double(windowInsets.bottom)
        let well: CGRect = Self.rect(MiniVinylLayout.well(in: window, safeBottom: safeBottom))
        let capsule: CGRect = Self.rect(MiniVinylLayout.capsule(in: window, safeBottom: safeBottom))
        let center: DiscPoint = MiniVinylLayout.restingCenter(in: window, safeBottom: safeBottom)
        let area: LayoutRect = MiniVinylLayout.quickActionArea(in: window, safeTop: safeTop, safeBottom: safeBottom)
        if area != quickActionArea { quickActionArea = area }
        guard well != wellRect || capsule != capsuleRect else { return }
        wellRect = well
        capsuleRect = capsule
        miniCenter = CGPoint(x: CGFloat(center.x), y: CGFloat(center.y))
        refreshDiscBase()
    }

    private static func rect(_ place: LayoutRect) -> CGRect {
        CGRect(x: CGFloat(place.x), y: CGFloat(place.y), width: CGFloat(place.width), height: CGFloat(place.height))
    }

    /// Re-bases the flying disc on the current flight rect, only while collapsed
    /// and still (the visual does not change: offset and scale are relative to the base).
    private func refreshDiscBase() {
        guard phase == .collapsed else { return }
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
            if phase == .expanding {
                retargetOpenFlight(to: rect)
            } else {
                landingRect = rect
                refreshDiscBase()
            }
        }
        prewarmIfNeeded()
    }

    // MARK: Prewarm

    /// The first open after a launch cost more than the later ones (IPA #45: 430 ms against p95 319 ms): the
    /// player's chrome and scratch disc had never been drawn (opacity 0 while collapsed, the disc suspended). While
    /// the opaque splash covers everything, they are drawn once, at `prewarmOpacity`, for `prewarmDuration`, then
    /// put back. No phase change: no engine attach, no system chrome, no hit testing (the player layer takes touches
    /// only when expanded). Skipped without a splash (UI tests: it would show).
    private func prewarmIfNeeded() {
        guard prewarmState == .pending, phase == .collapsed, SplashGate.shouldShow else { return }
        prewarmState = .running
        withoutAnimation { chromeOpacity = Self.prewarmOpacity }
        playerHooks.scratchDiscHidden = false
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.prewarmDuration))
            self?.endPrewarm()
        }
    }

    /// Puts the player back to its collapsed state (also at once when an open starts first).
    private func endPrewarm() {
        guard prewarmState == .running else { return }
        prewarmState = .done
        if phase == .collapsed {
            withoutAnimation { chromeOpacity = 0 }
        }
        applyHooks()
        DiagLog.log("shell: player preparato dietro lo splash")
    }

    /// The landing rect moved during the open: the flight bends toward it with
    /// the same spring (SwiftUI merges the animations, keeping the velocity).
    private func retargetOpenFlight(to rect: CGRect) {
        if transitionIsCrossFade {
            // No flight to bend: the disc is invisible or already placed; move it at once.
            withoutAnimation { landingRect = rect }
            return
        }
        openAnimationToken &+= 1
        let token = openAnimationToken
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
            landingRect = rect
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.openAnimationFinished(token: token) }
        }
    }

    // MARK: Transitions

    /// Mini -> player (single tap, VoiceOver action). The flight starts at once toward the cached
    /// landing rect, else the estimate (retargeted when the player reports its disc).
    func openPlayer() {
        guard phase == .collapsed else { return }
        let start = CACurrentMediaTime()
        defer { Haptics.openPlayer() }  // after the flight was started: nothing waits for the haptic engine
        endPrewarm()
        lab.beginTransition(.open, start: start)
        flightStartRect = miniRect
        setPhase(.expanding)
        openAnimationToken &+= 1
        let token = openAnimationToken
        transitionIsCrossFade = UIAccessibility.isReduceMotionEnabled
        if transitionIsCrossFade {
            crossFade(toPlayer: true) { [weak self] in self?.openAnimationFinished(token: token) }
            return
        }
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
            discAtPlayer = true
            chromeOpacity = 1
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.openAnimationFinished(token: token) }
        }
    }

    /// Reduce Motion (DESIGN.md "Motion"): no flight. The chrome cross-fades over
    /// `MotionToken.reducedCrossFade`; the disc fades out where it is, moves while invisible and
    /// fades in at the other end (half the time each). Transforms and opacity only, as the flight.
    private func crossFade(toPlayer: Bool, completion: @escaping @MainActor @Sendable () -> Void) {
        let half = MotionToken.reducedCrossFade / 2
        crossFadeToken &+= 1
        let token = crossFadeToken
        withAnimation(.easeInOut(duration: MotionToken.reducedCrossFade)) {
            chromeOpacity = toPlayer ? 1 : 0
        }
        withAnimation(.easeIn(duration: half), completionCriteria: .logicallyComplete) {
            discOpacity = 0
        } completion: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, token == self.crossFadeToken else { return }  // superseded
                self.withoutAnimation { self.discAtPlayer = toPlayer }
                withAnimation(.easeOut(duration: half), completionCriteria: .logicallyComplete) {
                    self.discOpacity = 1
                } completion: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, token == self.crossFadeToken else { return }
                        completion()
                    }
                }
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
    }

    /// Player -> mini ("Riduci", handle drag, "Chiudi").
    func closePlayer() {
        guard phase == .expanded else { return }
        let start = CACurrentMediaTime()
        lab.beginTransition(.close, start: start)
        flightStartRect = flightRect
        setPhase(.collapsing)
        transitionIsCrossFade = UIAccessibility.isReduceMotionEnabled
        if transitionIsCrossFade {
            crossFade(toPlayer: false) { [weak self] in self?.finishClose() }
            return
        }
        withAnimation(Self.flightAnimation, completionCriteria: .logicallyComplete) {
            discAtPlayer = false
            chromeOpacity = 0
        } completion: { [weak self] in
            MainActor.assumeIsolated { self?.finishClose() }
        }
    }

    /// The player's title and artist: Libreria opens the page under the player, then the player closes on it. The short wait keeps the
    /// page's first layout out of the transition's frames.
    func showInLibrary(_ destination: LibraryDestination) {
        guard phase == .expanded else { return }  // the user left the player before the page was read
        requestedDestination = destination
        requestedTab = .library
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            self?.closePlayer()
        }
    }

    /// The title of a guest: Scopri opens the page of the record under the player, as `showInLibrary`.
    func showInDiscover(_ record: DiscoverSummary) {
        guard phase == .expanded else { return }
        DiscoverRouter.shared.requestedRecord = record
        requestedTab = .discover
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            self?.closePlayer()
        }
    }

    private func finishClose() {
        guard phase == .collapsing else { return }
        setPhase(.collapsed)
        lab.completeTransition(timestamp: CACurrentMediaTime())
        refreshDiscBase()
    }

    /// Mini-vinyl double tap, VoiceOver action "Play o pausa".
    func togglePlayback() {
        player.toggle()
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    // MARK: Frames

    /// A frame of the flying / mini disc (main window display link).
    func flyingDiscFrame(view: UIView, timestamp: Double, targetTimestamp: Double) {
        lab.recordFrame(timestamp: timestamp, targetTimestamp: targetTimestamp)
        guard lab.needsMovingFrame, let start = flightStartRect else { return }
        let rect = view.convert(view.bounds, to: nil)
        let tolerance = Self.movingTolerance
        if abs(rect.midX - start.midX) > tolerance || abs(rect.midY - start.midY) > tolerance
            || abs(rect.width - start.width) > tolerance {
            lab.markMovingFrame(timestamp: targetTimestamp)
        }
    }
}
