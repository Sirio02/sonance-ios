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

/// State of the shell (SwiftUI overlay, ADR 0018): player phase, mini-vinyl position, the
/// geometry the flight needs (safe rect, landing rect), and the open / close transitions.
///
/// Coordinates are those of the main window (SwiftUI `.global` in the root hosting controller).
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
/// - Transition start = `CACurrentMediaTime()` in the handler that issues the command (for the
///   mini's tap: after the double tap failed; that wait is not part of the transition).
@MainActor
@Observable
final class ShellModel {
    static let miniMargin: CGFloat = 12
    /// Space kept below the window's top safe inset, where the mini-vinyl never rests: navigation bar
    /// (44) + large title (52) + Libreria's section picker (52), so a top anchor sits under the title and the
    /// picker, never over them (slice 5.2, CI screenshot 93). Same on every screen: the disc never jumps.
    static let miniTopReserve: CGFloat = 148
    /// Space kept above the tab bar: the iOS 26 search field of Home and Libreria sits there (CI screenshots 90,
    /// 91: about 75 pt from its top to the tab bar). Same on every screen.
    static let miniBottomReserve: CGFloat = 80
    /// Breathing room between the drawn mini disc and scrolling content (ring + gap), for the clearance.
    static let clearanceOutset: CGFloat = 12
    static var flightAnimation: Animation {
        .spring(duration: MotionToken.flight.duration, bounce: MotionToken.flight.bounce)
    }
    /// Snap of the mini-vinyl to an anchor (token `emphasis`, DESIGN.md). The drag offset resets
    /// with the same spring (`MiniVinylOverlay`), and `catchSnapInFlight` evaluates it.
    nonisolated static var snapAnimation: Animation {
        .spring(duration: MotionToken.emphasis.duration, bounce: MotionToken.emphasis.bounce)
    }
    /// `UserDefaults` keys of the normalized mini position (the `@AppStorage` storage).
    static let miniXKey = "shell.mini.x"
    static let miniYKey = "shell.mini.y"
    /// `UserDefaults` keys of the size (`MiniVinylSize` raw value), the style (`MiniPlayerStyle`) and the
    /// parked edge (`MiniVinylEdge` raw value, absent = not parked). Written only through `ShellModel`.
    static let miniSizeKey = "shell.mini.size"
    static let miniStyleKey = "shell.mini.style"
    static let miniParkedKey = "shell.mini.parked"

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
    /// Where the mini-vinyl may live: below the top safe inset, above the tab bar.
    private(set) var safeRect: CGRect = .zero
    /// Mini-vinyl position, 0...1 over the free area (`MiniVinylLayout`), persisted.
    private(set) var miniNormalized: DiscPoint
    /// Where the disc was caught when grabbed during a snap (the in-flight
    /// position); the drag offset is added to it, so the disc stays under the finger.
    private(set) var miniGrabCenter: CGPoint?

    /// Mini-vinyl size (Impostazioni -> Giradischi), persisted.
    private(set) var miniSize: MiniVinylSize
    /// Floating mini-vinyl or "Barra classica" (Impostazioni -> Giradischi), persisted.
    private(set) var miniStyle: MiniPlayerStyle
    /// The mini-vinyl rests half past this side edge ("parcheggio"; `nil` = at an anchor), persisted with
    /// `miniNormalized.y` as its height.
    private(set) var miniParked: MiniVinylEdge?
    /// A list is flinging (fast scroll): the collapsed mini-vinyl turns translucent meanwhile (SPEC 7.6).
    private(set) var miniTranslucent = false
    /// The "Barra classica" artwork square (global), reported by the bar: the flight starts and ends there.
    private(set) var classicBarArtwork: CGRect?

    /// A tab the shell must show (slice 5.4, the self-test): `ShellRoot` selects it and clears the request.
    var requestedTab: ShellTab?
    /// The album or artist page Libreria must show (the player's menu): `LibraryTab` opens it and clears the request.
    var requestedDestination: LibraryDestination?
    /// The in-app self-test (Impostazioni -> Avanzate), slice 5.4.
    let selfTest: SelfTestModel = SelfTestModel()
    /// The mini's place before the self-test moved it; nothing is stored meanwhile.
    @ObservationIgnored private var selfTestPlace: (normalized: DiscPoint, parked: MiniVinylEdge?)?

    /// The software keyboard is on screen (search field): the collapsed mini-vinyl hides meanwhile.
    private(set) var keyboardVisible = false

    let player: PlayerModel
    let vinyl: VinylLab
    let disc: DiscModel
    let lab: ShellLab
    /// What the player screen needs from the shell (read by `VinylScreen` in small observed slots).
    let playerHooks: VinylScreenHooks
    /// The lists' scroll reports (`miniVinylClearance()`), one instance for the app's lifetime.
    @ObservationIgnored private(set) var scrollReporter: MiniVinylScrollReporter?

    @ObservationIgnored private var windowSize: CGSize = .zero
    @ObservationIgnored private var windowInsets: UIEdgeInsets = .zero
    @ObservationIgnored private var tabBarTop: CGFloat?
    @ObservationIgnored private let haptics: UIImpactFeedbackGenerator
    /// The mini's place changed since it was last stored (`saveMiniPlace`).
    @ObservationIgnored private var miniPlaceUnsaved = false
    @ObservationIgnored private var miniSaveTask: Task<Void, Never>?
    /// A mini drag session (gesture + its snap) is in progress; the generation tells a stale snap
    /// completion. `miniFingerDown`: the gesture itself (finger on the mini).
    @ObservationIgnored private(set) var miniDragActive = false
    @ObservationIgnored private(set) var miniFingerDown = false
    @ObservationIgnored private var dragGeneration = 0
    /// The running snap (from, to, start), to compute the in-flight position.
    @ObservationIgnored private var snapFrom: CGPoint?
    @ObservationIgnored private var snapTo: CGPoint?
    @ObservationIgnored private var snapStartedAt: Double = 0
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
        haptics = UIImpactFeedbackGenerator(style: .light)
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.miniXKey) != nil, defaults.object(forKey: Self.miniYKey) != nil {
            miniNormalized = DiscPoint(
                x: defaults.double(forKey: Self.miniXKey), y: defaults.double(forKey: Self.miniYKey))
        } else {
            miniNormalized = MiniVinylAnchor.bottomTrailing.normalized
        }
        miniSize = defaults.string(forKey: Self.miniSizeKey).flatMap(MiniVinylSize.init(rawValue:)) ?? .default
        miniStyle = defaults.string(forKey: Self.miniStyleKey).flatMap(MiniPlayerStyle.init(rawValue:)) ?? .vinyl
        miniParked = defaults.string(forKey: Self.miniParkedKey).flatMap(MiniVinylEdge.init(rawValue:))
        scrollReporter = MiniVinylScrollReporter { [weak self] activity in self?.setScrollActivity(activity) }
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
        if miniParked != nil { parts.append("parcheggiato") }
        if usesClassicBar { parts.append("barra classica") }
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

    private func setKeyboardVisible(_ visible: Bool) {
        if keyboardVisible != visible { keyboardVisible = visible }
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
            diameter: miniSize.diameter, margin: Double(Self.miniMargin))
    }

    /// The "Barra classica" is on: no floating disc while collapsed, the flight uses the bar's artwork.
    var usesClassicBar: Bool { miniStyle == .classicBar }

    /// Side of the collapsed disc: the mini-vinyl's size, or the bar's artwork with the "Barra classica".
    var miniDiameter: CGFloat {
        if usesClassicBar, let artwork = classicBarArtwork { return artwork.width }
        return CGFloat(miniSize.diameter)
    }

    /// Mini-vinyl resting center (global coordinates): its anchor, its parking place, or the bar's artwork.
    var miniCenter: CGPoint {
        if usesClassicBar, let artwork = classicBarArtwork { return CGPoint(x: artwork.midX, y: artwork.midY) }
        let layout = miniLayout
        let point = miniParked.map { layout.parkedPosition(edge: $0, normalizedY: miniNormalized.y) }
            ?? layout.position(normalized: miniNormalized)
        return CGPoint(x: point.x, y: point.y)
    }

    /// Space every list keeps at its end (`\.miniVinylListMargin`, ADR 0038 #3): a disc resting in a bottom corner
    /// clears the last row. Depends only on the size and the style, never on the disc's position, so a landing
    /// never re-lays out the lists (the drag regression of IPA #46); 0 with the "Barra classica", which takes its
    /// own room above the tab bar.
    var listEndMargin: CGFloat {
        guard !usesClassicBar else { return 0 }
        return CGFloat(MiniVinylLayout.listEndMargin(
            diameter: miniSize.diameter, margin: Double(Self.miniMargin), bottomReserve: Double(Self.miniBottomReserve),
            outset: Double(Self.clearanceOutset)))
    }

    /// The base the drag offset is added to (the grab point during a re-grab).
    var miniRestCenter: CGPoint { miniGrabCenter ?? miniCenter }

    /// The mini disc's square around `center` (global).
    private func miniRect(center: CGPoint) -> CGRect {
        let side = miniDiameter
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
        updateSafeRect()
    }

    func setTabBarTop(_ top: CGFloat) {
        guard top.isFinite, top != tabBarTop else { return }
        tabBarTop = top
        updateSafeRect()
    }

    private func updateSafeRect() {
        guard windowSize.width > 0, windowSize.height > 0 else { return }
        let top = windowInsets.top + Self.miniTopReserve
        let bottom = (tabBarTop ?? (windowSize.height - windowInsets.bottom - 49)) - Self.miniBottomReserve
        let rect = CGRect(
            x: windowInsets.left, y: top, width: max(0, windowSize.width - windowInsets.left - windowInsets.right),
            height: max(0, bottom - top))
        guard rect != safeRect else { return }
        safeRect = rect
        refreshDiscBase()
    }

    /// Re-bases the flying disc on the current flight rect, only while collapsed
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
        endPrewarm()
        if miniDragActive || miniFingerDown { abortMiniDrag() }
        lab.beginTransition(.open, start: start)
        flightStartRect = miniRect(center: miniCenter)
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

    /// The player's menu: Libreria opens the page under the player, then the player closes on it. The short wait keeps the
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

    /// "Vai al disco": Scopri opens the page of the record under the player, as `showInLibrary`.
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

    // MARK: Mini-vinyl drag and snap

    /// The drag offset (from `miniRestCenter`) that keeps the disc inside the safe rect, except that it may
    /// be pushed half past a side edge (to park, `MiniVinylLayout.dragArea`).
    func clampedDrag(_ translation: CGSize) -> CGSize {
        let center = miniRestCenter
        let point = miniLayout.clampForDrag(position: DiscPoint(
            x: Double(center.x + translation.width), y: Double(center.y + translation.height)))
        return CGSize(width: CGFloat(point.x) - center.x, height: CGFloat(point.y) - center.y)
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
        lab.beginDrag(at: now)
        catchSnapInFlight(now: now)
    }

    /// If a snap is still moving, the disc is frozen where it is on screen (the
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
        let spring = Spring(duration: MotionToken.emphasis.duration, bounce: MotionToken.emphasis.bounce)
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

    /// The drag gesture ended without `onEnded` (system cancel: call, Control
    /// Center, backgrounding): the @GestureState offset springs back to the resting center and
    /// the session ends without a snap tick.
    func miniDragCancelled() {
        guard miniFingerDown else { return }
        miniFingerDown = false
        if miniGrabCenter != nil {
            withAnimation(Self.snapAnimation) { miniGrabCenter = nil }
        }
        if miniDragActive { endMiniDrag() }
    }

    /// Clears any drag session (an open while the finger is on the mini).
    func abortMiniDrag() {
        miniFingerDown = false
        snapFrom = nil
        snapTo = nil
        miniGrabCenter = nil
        dragGeneration &+= 1
        if miniDragActive { endMiniDrag() }
    }

    /// Release + snap animation; the @GestureState offset resets with the same
    /// spring, so the disc moves continuously from the release point to the anchor.
    /// A release pushed or thrown against a side edge parks the disc there, at the release height.
    func settleMini(releasedAt center: CGPoint, velocity: CGVector) {
        let layout = miniLayout
        let released = DiscPoint(x: Double(center.x), y: Double(center.y))
        let speed = DiscPoint(x: Double(velocity.dx), y: Double(velocity.dy))
        let parking: MiniVinylEdge? = layout.parkingEdge(position: released, velocity: speed)
        let normalized: DiscPoint
        if let parking {
            normalized = DiscPoint(x: parking == .leading ? 0 : 1, y: layout.normalized(position: released).y)
            snapTo = layout.parkedPosition(edge: parking, normalizedY: normalized.y).cgPoint
        } else {
            let anchor = layout.nearestAnchor(position: released, velocity: speed)
            normalized = anchor.normalized
            snapTo = layout.position(of: anchor).cgPoint
        }
        miniFingerDown = false
        let generation = dragGeneration
        snapFrom = center
        snapStartedAt = CACurrentMediaTime()
        withAnimation(Self.snapAnimation, completionCriteria: .logicallyComplete) {
            miniGrabCenter = nil
            setMiniParked(parking)
            setMiniNormalized(normalized)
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
        scheduleMiniSave()
    }

    /// VoiceOver "sposta in un angolo".
    func moveMini(to anchor: MiniVinylAnchor) {
        guard phase == .collapsed else { return }
        withAnimation(Self.snapAnimation) {
            miniGrabCenter = nil
            setMiniParked(nil)
            setMiniNormalized(anchor.normalized)
        }
        scheduleMiniSave()
    }

    /// A tap on the parked disc: back to the nearest anchor on its side (no-op when not parked).
    func unparkMini() {
        guard phase == .collapsed, let edge = miniParked else { return }
        moveMini(to: miniLayout.unparkAnchor(edge: edge, normalizedY: miniNormalized.y))
    }

    private func setMiniNormalized(_ point: DiscPoint) {
        miniNormalized = point
        miniPlaceUnsaved = true
    }

    private func setMiniParked(_ edge: MiniVinylEdge?) {
        guard edge != miniParked else { return }
        miniParked = edge
        miniPlaceUnsaved = true
    }

    /// Stores the place once the disc has been still for a moment: every `UserDefaults` write notifies all its
    /// observers, so none happens while the disc moves (5.3b). `saveMiniPlace` stores it at once in the background.
    private func scheduleMiniSave() {
        miniSaveTask?.cancel()
        miniSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, !self.miniDragActive else { return }  // a newer snap schedules its own
            self.saveMiniPlace()
        }
    }

    /// Writes the mini's place if it changed since the last write.
    func saveMiniPlace() {
        guard miniPlaceUnsaved, selfTestPlace == nil else { return }
        miniPlaceUnsaved = false
        let defaults = UserDefaults.standard
        defaults.set(miniNormalized.x, forKey: Self.miniXKey)
        defaults.set(miniNormalized.y, forKey: Self.miniYKey)
        if let edge = miniParked {
            defaults.set(edge.rawValue, forKey: Self.miniParkedKey)
        } else {
            defaults.removeObject(forKey: Self.miniParkedKey)
        }
    }

    // MARK: Self-test (slice 5.4)

    /// From now on the mini's moves are the self-test's: its place is put back by `endSelfTest`.
    func beginSelfTest() {
        saveMiniPlace()
        selfTestPlace = (normalized: miniNormalized, parked: miniParked)
    }

    func endSelfTest() {
        guard let place = selfTestPlace else { return }
        abortMiniDrag()
        withoutAnimation {
            miniParked = place.parked
            miniNormalized = place.normalized
        }
        miniSaveTask?.cancel()
        miniPlaceUnsaved = false
        selfTestPlace = nil
    }

    /// The disc under a simulated finger: the same view update as a drag offset, without UIKit's touch delivery.
    /// Between `miniDragBegan` and `settleMini`.
    func simulateMiniDrag(to center: CGPoint) {
        guard miniDragActive else { return }
        let point: DiscPoint = miniLayout.clampForDrag(position: DiscPoint(x: Double(center.x), y: Double(center.y)))
        withoutAnimation { miniGrabCenter = point.cgPoint }
    }

    // MARK: Settings and content

    /// Impostazioni -> Giradischi -> Dimensione. The normalized position keeps the disc at its anchor.
    func setMiniSize(_ size: MiniVinylSize) {
        guard size != miniSize else { return }
        withAnimation(Self.snapAnimation) { miniSize = size }
        UserDefaults.standard.set(size.rawValue, forKey: Self.miniSizeKey)
    }

    /// Impostazioni -> Giradischi -> Stile del mini-player.
    func setMiniStyle(_ style: MiniPlayerStyle) {
        guard style != miniStyle else { return }
        miniStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: Self.miniStyleKey)
        if style == .vinyl { classicBarArtwork = nil }
    }

    /// The "Barra classica" reports its artwork square (global) after layout; ignored while a transition
    /// runs (the flight's end must not move under it).
    func setClassicBarArtwork(_ rect: CGRect?) {
        guard phase == .collapsed, rect != classicBarArtwork else { return }
        if let rect, !(rect.width > 0 && rect.minX.isFinite && rect.minY.isFinite) { return }
        classicBarArtwork = rect
    }

    /// From the lists' scroll phase (`miniVinylClearance()`): a fling makes the collapsed disc translucent; any
    /// scrolling is the Diagnostics "scorrimento" window (not "riposo").
    func setScrollActivity(_ activity: MiniVinylScrollActivity) {
        lab.setScrolling(activity.scrolling)
        guard activity.flinging != miniTranslucent else { return }
        miniTranslucent = activity.flinging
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

private extension DiscPoint {
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}
