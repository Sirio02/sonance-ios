import SonanceCore
import SwiftUI
import UIKit

/// The SwiftUI overlay (ADR 0018): the top layer of the root `ZStack`, full window, window
/// coordinates. One disc is the mini-vinyl AND the disc that flies: a `DiscView` laid out on
/// `ShellModel.discBase` (the landing disc, re-based only while collapsed) and moved / scaled
/// with `scaleEffect` + `offset` only, toward the mini or toward the current landing rect (no
/// frame or bounds animation, no layout per frame, no texture work; a landing rect that moves
/// mid-flight only changes the target transform). The progress arc and the touch target exist only
/// while collapsed.
///
/// The mini-vinyl has one size and one place, the well at the right end of the tab bar (`ShellModel.miniCenter`, ADR 0061
/// #10): it cannot be moved. The well itself is drawn by `ShellBar`, under the player.
///
/// Press (slice 5.2b, ADR 0038 #6): ONE `DragGesture(minimumDistance: 0)` fed to the pure `MiniVinylPress` state
/// machine owns tap, double tap and the press-and-slide quick actions, so no recognizer waits for another to fail (IPA
/// #46: the long press next to the taps fired only on release). A 0.45 s timer started at touch-down shows the actions
/// with the finger still down; sliding highlights a button (selection haptic), release on it performs it. A finger that
/// slides away before the actions show calls the press off: nothing happens. A system-cancelled press never calls
/// `onEnded`: the `fingerDown` gesture state going back to false with the machine still busy ends it.
/// Double tap = play/pause; single tap = open the player once the double-tap interval passed (the
/// transition is timed from the open command, so that wait is not part of it).
/// VoiceOver: actions.
struct MiniVinylOverlay: View {
    let shell: ShellModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @GestureState private var fingerDown = false
    @State private var menu = MiniQuickMenu()
    /// The press state machine (a plain reference: the gesture callbacks mutate it, no view observes it).
    @State private var press = MiniPressBox()

    /// Diameter of the well: the box of the progress arc, and the touch target (>= 44 pt).
    static let well: CGFloat = CGFloat(TabBarMetrics.wellDiameter)

    var body: some View {
        let landing = shell.flightRect
        let storedBase = shell.discBase
        let base = storedBase.width > 0 ? storedBase : landing
        let baseCenter = CGPoint(x: base.midX, y: base.midY)
        let center = shell.miniCenter
        let side = max(base.width, 1)
        let miniOffset = CGSize(width: center.x - baseCenter.x, height: center.y - baseCenter.y)
        let playerOffset = CGSize(width: landing.midX - baseCenter.x, height: landing.midY - baseCenter.y)
        let atPlayer = shell.discAtPlayer
        let collapsed: Bool = shell.phase == .collapsed
        ZStack {
            if menu.shown && collapsed {
                // Under the disc: the page and the tab bar step back, so the actions that open over the capsule read as
                // their own layer.
                QuickActionsScrim()
                    .transition(.opacity)
            }
            FlyingDiscRepresentable(model: shell.disc, shell: shell, isHidden: shell.phase == .expanded)
                .frame(width: side, height: side)
                .opacity(shell.discOpacity)  // < 1 during a Reduce Motion cross-fade
                .scaleEffect(atPlayer ? landing.width / side : ShellModel.miniDiameter / side)
                .offset(atPlayer ? playerOffset : miniOffset)
                .position(baseCenter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if collapsed {
                // Fades in after a landing (and with the disc's dip under Reduce Motion), never pops.
                interactiveTarget
                    .offset(miniOffset)
                    .position(baseCenter)
                    .transition(.opacity.animation(.easeOut(duration: MotionToken.quick)))
            }

            if menu.shown && collapsed, let placement = menu.placement {
                MiniVinylQuickActions(
                    menu: menu, player: shell.player, placement: placement, reduceMotion: reduceMotion,
                    onAction: { (action: MiniVinylQuickAction) in perform(action) },
                    onDismiss: { setQuickActions(false) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .modifier(MiniQuickMenuEffects(menu: menu, player: shell.player))
        .onChange(of: collapsed) { _, isCollapsed in
            if !isCollapsed { setQuickActions(false) }
        }
    }

    // MARK: Quick actions

    private func setQuickActions(_ shown: Bool) {
        if !shown && menu.highlighted != nil { menu.highlighted = nil }
        guard shown != menu.shown else { return }
        if shown {
            // Same guard as the hold timer: a late "keep menu" release must not arm a menu during a flight.
            guard shell.phase == .collapsed else { return }
            // Fixed while open: the hit test and the buttons share it.
            menu.placement = Self.quickActionPlacement(shell: shell)
        }
        let animation: Animation = reduceMotion
            ? .easeOut(duration: MotionToken.quick)
            : .spring(duration: MotionToken.standard.duration, bounce: 0.25)
        withAnimation(animation) { menu.shown = shown }
        if shown { menu.shownCount &+= 1 }
    }

    /// The arc of the quick actions around the well.
    private static func quickActionPlacement(shell: ShellModel) -> MiniVinylQuickActionPlacement {
        let center: CGPoint = shell.miniCenter
        return MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: Double(center.x), y: Double(center.y)),
            discDiameter: TabBarMetrics.wellDiameter,
            area: shell.quickActionArea,
            buttonDiameter: Double(MiniVinylQuickActions.buttonSide))
    }

    private func perform(_ action: MiniVinylQuickAction) {
        setQuickActions(false)
        switch action {
        case .previous: shell.player.previous()
        case .like: menu.toggleLike(player: shell.player)
        case .queue: menu.showQueue = true
        case .sleep: menu.showSleepTimer = true
        case .next: shell.player.next()
        }
    }

    /// Tap: open the player.
    private func tapped() {
        if menu.shown {
            setQuickActions(false)
        } else {
            shell.openPlayer()
        }
    }

    // MARK: Target

    /// The arc and VoiceOver element (`MiniVinylTarget`, stable inputs) with the one press gesture.
    private var interactiveTarget: some View {
        MiniVinylTarget(shell: shell, menu: menu, side: Self.well)
            .gesture(pressGesture)
            .onChange(of: fingerDown) { _, down in
                // After a release `onEnded` already left the machine idle: no-op. Otherwise the system took the touch.
                if !down { pressCancelled() }
            }
            // Removed mid-press (an open): no gesture-state change will come, the next press must start idle.
            .onDisappear { pressCancelled() }
    }

    /// Per touch event `onChanged` mutates nothing observed until the menu is up.
    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($fingerDown) { (_: DragGesture.Value, state: inout Bool, _: inout Transaction) in
                state = true
            }
            .onChanged { (value: DragGesture.Value) in pressChanged(value) }
            .onEnded { (value: DragGesture.Value) in pressEnded(value) }
    }

    private static func discPoint(_ size: CGSize) -> DiscPoint {
        DiscPoint(x: Double(size.width), y: Double(size.height))
    }

    /// The button under a global point while the actions are up; a disabled "Mi piace" (empty queue) is no button.
    private func actionUnderFinger(_ location: CGPoint) -> MiniVinylQuickAction? {
        guard menu.shown, let placement = menu.placement else { return nil }
        let action: MiniVinylQuickAction? = placement.action(
            at: DiscPoint(x: Double(location.x), y: Double(location.y)))
        if action == .like && shell.player.libraryTrackID == nil { return nil }
        return action
    }

    private func pressChanged(_ value: DragGesture.Value) {
        let box: MiniPressBox = press
        if box.machine.mode == .idle {
            let lateTap: Bool = box.machine.touchDown(at: value.time.timeIntervalSinceReferenceDate)
            if lateTap { tapped() }
            startHoldTimer(press: box.machine.pressID)
        }
        let over: MiniVinylQuickAction? = actionUnderFinger(value.location)
        box.machine.moved(translation: Self.discPoint(value.translation), over: over)
        if box.machine.mode == .menu, menu.highlighted != box.machine.highlighted {
            menu.highlighted = box.machine.highlighted
            // A tick on each new button under the sliding finger, none when it leaves to empty space.
            if menu.highlighted != nil { Haptics.tick() }
        }
    }

    private func pressEnded(_ value: DragGesture.Value) {
        let box: MiniPressBox = press
        let time: Double = value.time.timeIntervalSinceReferenceDate
        let translation: DiscPoint = Self.discPoint(value.translation)
        let over: MiniVinylQuickAction? = actionUnderFinger(value.location)
        let release: MiniVinylPress.Release = box.machine.touchUp(translation: translation, over: over, at: time)
        if menu.highlighted != nil { menu.highlighted = nil }
        switch release {
        case .ignored:
            break
        case .tap:
            scheduleSingleTap(endedAt: time)
        case .doubleTap:
            shell.togglePlayback()
        case .perform(let action):
            perform(action)
        case .keepMenu:
            setQuickActions(true)
        case .closeMenu:
            setQuickActions(false)
        }
    }

    private func pressCancelled() {
        if press.machine.cancel() == .menu { setQuickActions(false) }
    }

    /// Shows the quick actions if press `id` is still held without moving after `MiniVinylPress.holdDuration`.
    private func startHoldTimer(press id: UInt) {
        let box: MiniPressBox = press
        let model: ShellModel = shell
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MiniVinylPress.holdDuration))
            guard model.phase == .collapsed else { return }
            guard box.machine.holdElapsed(press: id) else { return }
            setQuickActions(true)
        }
    }

    /// Performs the single tap released at `time` unless a second touch-down came within the double-tap interval.
    private func scheduleSingleTap(endedAt time: Double) {
        let box: MiniPressBox = press
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MiniVinylPress.doubleTapInterval))
            guard box.machine.pendingTapExpired(endedAt: time) else { return }
            tapped()
        }
    }
}

/// The press state machine's box (a plain reference: written by the gesture callbacks and timers, observed by no
/// view, so a press never re-evaluates a body by itself).
@MainActor
final class MiniPressBox {
    var machine = MiniVinylPress()

    init() {}
}

/// The veil over the page and the tab bar while the quick actions are open. It takes no touch: the actions' own layer
/// dismisses them.
private struct QuickActionsScrim: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.background
            .opacity(0.66)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The quick-actions state of the mini-vinyl (a reference, so `MiniVinylTarget`'s inputs stay equal).
@MainActor
@Observable
final class MiniQuickMenu {
    var shown = false
    /// Incremented each time the actions show (haptic trigger).
    var shownCount = 0
    /// The button under the sliding finger (press-and-slide), highlighted.
    var highlighted: MiniVinylQuickAction?
    /// Where the buttons are while the actions are up (computed once when they show).
    var placement: MiniVinylQuickActionPlacement?
    /// The queue sheet, from the quick action or the VoiceOver action "Coda".
    var showQueue = false
    /// The sleep timer sheet, from the quick action or the VoiceOver action "Timer di spegnimento".
    var showSleepTimer = false

    init() {}

    /// Likes or unlikes the current track, felt because the menu closes on it; nothing with an empty queue.
    func toggleLike(player: PlayerModel) {
        guard let trackID: Int64 = player.libraryTrackID else { return }
        TrackRatings.shared.toggleLike(trackID)
        Haptics.like()
    }
}

/// The haptic of the opening menu and the sheets of the quick actions, outside the overlay's own chain: the menu's counter
/// and flags are read here, not in the overlay's body.
private struct MiniQuickMenuEffects: ViewModifier {
    @Bindable var menu: MiniQuickMenu
    let player: PlayerModel

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .medium), trigger: menu.shownCount)
            .sheet(isPresented: $menu.showQueue) { QueueSheet(player: player) }
            .sheet(isPresented: $menu.showSleepTimer) { SleepTimerSheet(player: player) }
    }
}

/// Progress arc + hit area + the one VoiceOver element of the mini-player. Built in steps (arc, the element,
/// its actions): one modifier chain is too slow for the type checker.
private struct MiniVinylTarget: View {
    let shell: ShellModel
    let menu: MiniQuickMenu
    /// Side of the well.
    let side: CGFloat
    @Environment(\.theme) private var theme

    /// "Mini-player: titolo, artista" (SPEC 7.6), or "Mini-player" with an empty queue.
    private var miniLabel: Text {
        guard let row: TrackRow = shell.player.nowPlaying else { return Text("Mini-player") }
        if let artist: String = row.artist {
            return Text("Mini-player: \(row.fullTitle), \(artist)")
        }
        return Text("Mini-player: \(row.fullTitle)")
    }

    /// "Mi piace", or "Togli Mi piace" when the current track is liked. Read here, not in the overlay's body.
    private var likeLabel: Text {
        guard let trackID: Int64 = shell.player.libraryTrackID else { return Text("Mi piace") }
        return TrackRatings.shared.isLiked(trackID) ? Text("Togli Mi piace") : Text("Mi piace")
    }

    var body: some View {
        playbackActions
            .accessibilityActions {
                if shell.player.libraryTrackID != nil {
                    Button { menu.toggleLike(player: shell.player) } label: { likeLabel }
                }
            }
            .accessibilityAction(named: Text("Coda")) { menu.showQueue = true }
            .accessibilityAction(named: Text("Timer di spegnimento")) { menu.showSleepTimer = true }
    }

    private var playbackActions: some View {
        described
            .accessibilityAction { shell.openPlayer() }
            .accessibilityAction(named: Text("Apri player")) { shell.openPlayer() }
            .accessibilityAction(named: Text("Play o pausa")) { shell.togglePlayback() }
            .accessibilityAction(named: Text("Brano precedente")) { shell.player.previous() }
            .accessibilityAction(named: Text("Brano successivo")) { shell.player.next() }
    }

    private var described: some View {
        // Split out of the modifier chain: the ternary inside it is too slow for the type checker.
        let playbackValue: Text = shell.player.playbackValue
        return arcView
            .accessibilityElement()
            .accessibilityLabel(miniLabel)
            .accessibilityIdentifier("miniVinyl")  // UI smoke test (not shown to the user)
            .accessibilityValue(playbackValue)
            .accessibilityHint(Text("Apre il player"))
            .accessibilityAddTraits(.isButton)
    }

    private var arcView: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let id: Int64 = shell.player.awaitedGuestID,
                case .arriving(let fraction, _) = shell.player.guests.state(of: id) {
                GuestProgressRing(fraction: fraction, color: theme.accent, lineWidth: 3)
                    .frame(width: Self.guestRing, height: Self.guestRing)
                    .frame(width: side, height: side)
            } else {
                progressArc
            }
        }
        .frame(width: side, height: side)
        .contentShape(Circle())
    }

    /// The ring of a track that is arriving runs where the progress will.
    private static let guestRing: CGFloat = CGFloat(TabBarMetrics.arcRadius * 2)

    /// The progress, drawn by the hand from 12 o'clock (ADR 0061 #10), with no track under it. Empty while nothing plays.
    private var progressArc: some View {
        HandStrokeShape(
            GlyphLibrary.progressArc, box: CGSize(width: side, height: side), to: shell.playbackProgress ?? 0)
            .fill(theme.accent)
            .frame(width: side, height: side)
    }
}

/// The quick actions of a long press on the mini-vinyl (slice 5.2; five since 5.3a): round buttons on an arc around the
/// disc (`MiniVinylQuickActionPlacement`, opening toward the middle of the screen), over a transparent layer that
/// dismisses them on a tap anywhere else. Each button pops from its own center (Reduce Motion: a fade). Slice 5.2b:
/// they show with the finger still down; the button under the sliding finger (`MiniQuickMenu.highlighted`, hit test
/// in `MiniVinylQuickActionPlacement.action(at:)`) is lit, and the press performs it on release. VoiceOver:
/// the buttons plus the escape gesture; the same actions are on the mini-player element itself.
private struct MiniVinylQuickActions: View {
    let menu: MiniQuickMenu
    let player: PlayerModel
    let placement: MiniVinylQuickActionPlacement
    let reduceMotion: Bool
    let onAction: @MainActor (MiniVinylQuickAction) -> Void
    let onDismiss: @MainActor () -> Void

    static let buttonSide: CGFloat = 48

    var body: some View {
        let appear: AnyTransition = reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }
                .accessibilityHidden(true)
            ForEach(MiniVinylQuickAction.allCases, id: \.self) { (action: MiniVinylQuickAction) in
                let point: DiscPoint = placement.point(for: action)
                MiniQuickActionButton(
                    action: action, menu: menu, player: player, reduceMotion: reduceMotion, onAction: onAction)
                    .position(x: CGFloat(point.x), y: CGFloat(point.y))
                    .transition(appear)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { onDismiss() }
    }
}

/// One quick action. Under the sliding finger it fills with the accent and grows a little (Reduce Motion: no growth).
/// The like and the sleep timer state are read only here: the button exists only while the menu is up.
private struct MiniQuickActionButton: View {
    let action: MiniVinylQuickAction
    let menu: MiniQuickMenu
    let player: PlayerModel
    let reduceMotion: Bool
    let onAction: @MainActor (MiniVinylQuickAction) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let on: Bool = isOn
        let enabled: Bool = action != .like || player.libraryTrackID != nil
        Button {
            onAction(action)
        } label: {
            face(on: on, enabled: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label(on: on))
        .accessibilityIdentifier("miniVinyl.quick.\(action.rawValue)")
    }

    /// The current track is liked, or the sleep timer is running.
    private var isOn: Bool {
        switch action {
        case .like:
            guard let trackID: Int64 = player.libraryTrackID else { return false }
            return TrackRatings.shared.isLiked(trackID)
        case .sleep:
            return player.sleep.isActive
        case .previous, .queue, .next:
            return false
        }
    }

    private func face(on: Bool, enabled: Bool) -> some View {
        let lit: Bool = menu.highlighted == action
        let fill: Color = lit ? theme.accent : theme.surface
        let ink: Color = lit ? theme.onAccent : theme.textPrimary
        let grow: CGFloat = lit && !reduceMotion ? 1.15 : 1
        let side: CGFloat = MiniVinylQuickActions.buttonSide
        return GlyphView(glyph(on: on))
            .foregroundStyle(ink.opacity(enabled ? 1 : 0.35))
            .frame(width: side, height: side)
            .background(Circle().fill(fill))
            .overlay(Circle().stroke(theme.textPrimary.opacity(0.12), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
            .contentShape(Circle())
            .scaleEffect(grow)
            .animation(.easeOut(duration: MotionToken.quick), value: lit)
    }

    private func glyph(on: Bool) -> Glyph {
        switch action {
        case .previous: .previous
        case .like: on ? .heartFilled : .heart
        case .queue: .queue
        case .sleep: on ? .timerRunning : .timer
        case .next: .next
        }
    }

    private func label(on: Bool) -> Text {
        switch action {
        case .previous: Text("Brano precedente")
        case .like: on ? Text("Togli Mi piace") : Text("Mi piace")
        case .queue: Text("Coda")
        case .sleep: on ? Text("Timer di spegnimento attivo") : Text("Timer di spegnimento")
        case .next: Text("Brano successivo")
        }
    }
}

/// The shell's disc: a `DiscView` (not hit-testable) whose frames go to the shell with the view itself (to detect the
/// first moving frame of a transition). Inputs are references and a Bool (no closure): SwiftUI skips `updateUIView`
/// when they did not change.
struct FlyingDiscRepresentable: UIViewRepresentable {
    let model: DiscModel
    let shell: ShellModel
    let isHidden: Bool

    func makeUIView(context: Context) -> DiscView {
        let view = DiscView(model: model)
        view.isUserInteractionEnabled = false
        view.showsShadow = true
        let shell = shell
        view.onFrame = { [weak view, weak shell] (timestamp: Double, target: Double) in
            guard let view, let shell else { return }
            shell.flyingDiscFrame(view: view, timestamp: timestamp, targetTimestamp: target)
        }
        return view
    }

    func updateUIView(_ uiView: DiscView, context: Context) {
        if uiView.isHidden != isHidden { uiView.isHidden = isHidden }
    }
}
