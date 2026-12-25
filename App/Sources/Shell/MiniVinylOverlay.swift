import SonanceCore
import SwiftUI
import UIKit

/// The SwiftUI overlay (ADR 0018): the top layer of the root `ZStack`, full window, window
/// coordinates. One disc is the mini-vinyl AND the disc that flies: a `DiscView` laid out on
/// `ShellModel.discBase` (the landing disc, re-based only while collapsed) and moved / scaled
/// with `scaleEffect` + `offset` only, toward the mini or toward the current landing rect (no
/// frame or bounds animation, no layout per frame, no texture work; a landing rect that moves
/// mid-flight only changes the target transform). The ring and the touch target exist only while
/// collapsed.
///
/// Press (slice 5.2b, ADR 0038 #6): ONE `DragGesture(minimumDistance: 0)` fed to the pure `MiniVinylPress` state
/// machine owns tap, double tap, the disc move and the press-and-slide quick actions, so no recognizer waits for
/// another to fail (IPA #46: the long press next to the taps fired only on release). A 0.45 s timer started at
/// touch-down shows the actions with the finger still down; sliding highlights a button (selection haptic), release
/// on it performs it. The move: `@GestureState` offset (reset with the snap spring, so release -> anchor is
/// continuous), non-zero only once the machine says the disc moves, added to `ShellModel.miniRestCenter` (the
/// in-flight point when the disc is re-grabbed during a snap). A system-cancelled press never calls `onEnded`: the
/// `fingerDown` gesture state going back to false with the machine still busy ends it.
/// Double tap = play/pause; single tap = open the player once the double-tap interval passed (the
/// transition is timed from the open command, so that wait is not part of it), or bring a parked disc back.
/// VoiceOver: actions.
///
/// Slice 5.2: the size follows `ShellModel.miniDiameter` (the ring and the touch target with it); a parked disc
/// keeps its ring, half of it past the edge, with a touch target whose visible half is still >= 44 pt; while a list
/// flings the collapsed disc turns translucent (never under the finger); with the "Barra classica" there is no
/// floating disc while collapsed, but the open / close flight still starts / ends on the bar's artwork.
///
/// Drag cost (SPEC 19 #15: 0 dropped frames): the drag offset re-evaluates this body per touch event, so what does not
/// move with the finger has stable inputs and is skipped: the flying disc's representable (references and a Bool,
/// no closure) and `MiniVinylTarget` (ring, VoiceOver element and its actions).
struct MiniVinylOverlay: View {
    let shell: ShellModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @GestureState(resetTransaction: Transaction(animation: ShellModel.snapAnimation))
    private var drag: CGSize = .zero
    @GestureState private var fingerDown = false
    @State private var menu = MiniQuickMenu()
    /// The press state machine (a plain reference: the gesture callbacks mutate it, no view observes it).
    @State private var press = MiniPressBox()
    /// "Barra classica", collapsed, fade-out finished: the flying disc is invisible, its display link is paused
    /// (no work and no ShellLab frames for a view nobody sees). Cleared at once when an open starts.
    @State private var linkPausedByBar = false

    /// Opacity of the collapsed disc while a list flings (SPEC 7.6 "semi-trasparente").
    static let translucentOpacity: Double = 0.35

    var body: some View {
        let landing = shell.flightRect
        let storedBase = shell.discBase
        let base = storedBase.width > 0 ? storedBase : landing
        let baseCenter = CGPoint(x: base.midX, y: base.midY)
        let center = shell.miniRestCenter
        let side = max(base.width, 1)
        let miniOffset = CGSize(
            width: center.x - baseCenter.x + drag.width, height: center.y - baseCenter.y + drag.height)
        let playerOffset = CGSize(width: landing.midX - baseCenter.x, height: landing.midY - baseCenter.y)
        let atPlayer = shell.discAtPlayer
        let collapsed: Bool = shell.phase == .collapsed
        // Only the collapsed mini hides while the keyboard is up; an open or a close is never affected.
        let hiddenByKeyboard: Bool = shell.keyboardVisible && collapsed
        // "Barra classica": the bar shows the track; the disc only flies (from / to the bar's artwork).
        let hiddenByBar: Bool = shell.usesClassicBar && collapsed
        let hidden: Bool = hiddenByKeyboard || hiddenByBar
        let translucent: Bool = shell.miniTranslucent && collapsed && !fingerDown && !menu.shown
        let restingOpacity: Double = hidden ? 0 : (translucent ? Self.translucentOpacity : 1)
        let discOpacity: Double = shell.discOpacity * restingOpacity
        ZStack {
            FlyingDiscRepresentable(
                model: shell.disc, shell: shell, isHidden: shell.phase == .expanded || linkPausedByBar)
                .frame(width: side, height: side)
                .opacity(discOpacity)  // < 1 during a Reduce Motion cross-fade, a fling, or hidden (keyboard, bar)
                .animation(.easeOut(duration: MotionToken.quick), value: restingOpacity)
                .scaleEffect(atPlayer ? landing.width / side : shell.miniDiameter / side)
                .offset(atPlayer ? playerOffset : miniOffset)
                .position(baseCenter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if collapsed && !hiddenByBar {
                // Fades in after a landing (and with the disc's dip under Reduce Motion), never pops.
                interactiveTarget
                    .opacity(hiddenByKeyboard ? 0 : (translucent ? Self.translucentOpacity : 1))
                    .animation(.easeOut(duration: MotionToken.quick), value: restingOpacity)
                    .allowsHitTesting(!hiddenByKeyboard)
                    .accessibilityHidden(hiddenByKeyboard)
                    .offset(miniOffset)
                    .position(baseCenter)
                    .transition(.opacity.animation(.easeOut(duration: MotionToken.quick)))
            }

            if menu.shown && collapsed && !hidden, let placement = menu.placement {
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
        .onChange(of: hiddenByBar, initial: true) { _, byBar in
            barHidingChanged(byBar)
        }
        .onChange(of: hidden) { _, isHidden in
            if isHidden { setQuickActions(false) }
        }
    }

    // MARK: Barra classica

    /// Pauses the flying disc's link once the 0.18 s fade to the bar has finished (checked again then: an open may
    /// have started meanwhile); resumes it at once when the bar no longer hides it (an open starts, or the style
    /// changes), and ShellLab drops the interval spent paused.
    private func barHidingChanged(_ byBar: Bool) {
        let model = shell
        guard byBar else {
            if linkPausedByBar {
                linkPausedByBar = false
                model.lab.frameSourceResumed()
            }
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MotionToken.quick + 0.05))
            guard model.usesClassicBar, model.phase == .collapsed else { return }
            linkPausedByBar = true
        }
    }

    // MARK: Quick actions

    private func setQuickActions(_ shown: Bool) {
        if !shown && menu.highlighted != nil { menu.highlighted = nil }
        guard shown != menu.shown else { return }
        if shown {
            // Same guard as the hold timer: a late "keep menu" release must not arm a menu that is hidden now and
            // would pop up by itself when the keyboard goes away.
            guard shell.phase == .collapsed, !shell.keyboardVisible, !shell.usesClassicBar else { return }
            // Fixed while open: the disc does not move under a menu (the hit test and the buttons share it).
            menu.placement = Self.quickActionPlacement(shell: shell, center: shell.miniRestCenter)
        }
        let animation: Animation = reduceMotion
            ? .easeOut(duration: MotionToken.quick)
            : .spring(duration: MotionToken.standard.duration, bounce: 0.25)
        withAnimation(animation) { menu.shown = shown }
        if shown { menu.shownCount &+= 1 }
    }

    /// The arc of the quick actions around the disc at `center` (global), inside the safe rect.
    private static func quickActionPlacement(shell: ShellModel, center: CGPoint) -> MiniVinylQuickActionPlacement {
        let area: CGRect = shell.safeRect
        return MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: Double(center.x), y: Double(center.y)),
            discDiameter: Double(shell.miniDiameter + 8),
            area: LayoutRect(
                x: Double(area.minX), y: Double(area.minY), width: Double(area.width), height: Double(area.height)),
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

    /// Tap: open the player, or bring a parked disc back to its side's nearest anchor.
    private func tapped() {
        if menu.shown {
            setQuickActions(false)
        } else if shell.miniParked != nil {
            shell.unparkMini()
        } else {
            shell.openPlayer()
        }
    }

    // MARK: Target

    /// The ring and VoiceOver element (`MiniVinylTarget`, stable inputs) with the one press gesture.
    private var interactiveTarget: some View {
        let ring: CGFloat = max(44, shell.miniDiameter + 8)
        let parked: Bool = shell.miniParked != nil
        // Parked: half of the target is past the edge; the visible half stays >= 44 pt wide.
        let hit: CGFloat = parked ? max(ring, 88) : ring
        return MiniVinylTarget(shell: shell, menu: menu, ring: ring, hit: hit, parked: parked)
            .gesture(pressGesture)
            .onChange(of: fingerDown) { _, down in
                // After a release `onEnded` already left the machine idle: no-op. Otherwise the system took the touch.
                if !down { pressCancelled() }
            }
            // Removed mid-press (an open, the bar): no gesture-state change will come, the next press must start idle.
            .onDisappear { pressCancelled() }
    }

    /// Per touch event while the disc moves, only the `drag` offset changes (the body's one per-event input): the
    /// machine query is a few comparisons, `onChanged` mutates nothing observed until the menu is up.
    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($drag) { (value: DragGesture.Value, state: inout CGSize, _: inout Transaction) in
                let moves: Bool = press.machine.movesDisc(translation: Self.discPoint(value.translation))
                state = moves ? shell.clampedDrag(value.translation) : .zero
            }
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
        if box.machine.moved(translation: Self.discPoint(value.translation), over: over) {
            shell.miniDragBegan()
        }
        if box.machine.mode == .menu, menu.highlighted != box.machine.highlighted {
            menu.highlighted = box.machine.highlighted
        }
    }

    private func pressEnded(_ value: DragGesture.Value) {
        let box: MiniPressBox = press
        let time: Double = value.time.timeIntervalSinceReferenceDate
        let translation: DiscPoint = Self.discPoint(value.translation)
        let over: MiniVinylQuickAction? = actionUnderFinger(value.location)
        // A move first seen at the release still starts (and then ends) a drag session.
        if box.machine.moved(translation: translation, over: over) { shell.miniDragBegan() }
        let release: MiniVinylPress.Release = box.machine.touchUp(translation: translation, over: over, at: time)
        if menu.highlighted != nil { menu.highlighted = nil }
        switch release {
        case .ignored:
            break
        case .tap:
            scheduleSingleTap(endedAt: time)
        case .doubleTap:
            shell.togglePlayback()
        case .settle:
            shell.lab.dragReleased()
            let offset: CGSize = shell.clampedDrag(value.translation)
            let center: CGPoint = shell.miniRestCenter
            let released = CGPoint(x: center.x + offset.width, y: center.y + offset.height)
            let velocity = CGVector(dx: value.velocity.width, dy: value.velocity.height)
            shell.settleMini(releasedAt: released, velocity: velocity)
        case .perform(let action):
            perform(action)
        case .keepMenu:
            setQuickActions(true)
        case .closeMenu:
            setQuickActions(false)
        }
    }

    private func pressCancelled() {
        switch press.machine.cancel() {
        case .moving:
            shell.lab.dragReleased()
            shell.miniDragCancelled()
        case .menu:
            setQuickActions(false)
        case .idle, .pressing:
            break
        }
    }

    /// Shows the quick actions if press `id` is still held without moving after `MiniVinylPress.holdDuration`.
    private func startHoldTimer(press id: UInt) {
        let box: MiniPressBox = press
        let model: ShellModel = shell
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MiniVinylPress.holdDuration))
            guard model.phase == .collapsed, !model.keyboardVisible, !model.usesClassicBar else { return }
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

/// The quick-actions state of the mini-vinyl (a reference, so `MiniVinylTarget`'s inputs stay equal while dragging).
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
    /// Incremented by each "Mi piace" toggle (haptic trigger: the menu closes, the toggle must be felt).
    var likeToggles = 0

    init() {}

    /// Likes or unlikes the current track; nothing with an empty queue.
    func toggleLike(player: PlayerModel) {
        guard let trackID: Int64 = player.libraryTrackID else { return }
        TrackRatings.shared.toggleLike(trackID)
        likeToggles &+= 1
    }
}

/// The haptics and the sheets of the quick actions, outside the overlay's own chain: the menu's counters and flags
/// are read here, not in the body that the drag offset re-evaluates.
private struct MiniQuickMenuEffects: ViewModifier {
    @Bindable var menu: MiniQuickMenu
    let player: PlayerModel

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .medium), trigger: menu.shownCount)
            // A tick on each new button under the sliding finger, none when it leaves to empty space.
            .sensoryFeedback(.selection, trigger: menu.highlighted) {
                (_: MiniVinylQuickAction?, newValue: MiniVinylQuickAction?) -> Bool in
                newValue != nil
            }
            .sensoryFeedback(.success, trigger: menu.likeToggles)
            .sheet(isPresented: $menu.showQueue) { QueueSheet(player: player) }
            .sheet(isPresented: $menu.showSleepTimer) { SleepTimerSheet(player: player) }
    }
}

/// Progress ring + hit area + the one VoiceOver element of the mini-player. Built in steps (ring, the element,
/// its actions): one modifier chain is too slow for the type checker. A parked disc adds "Richiama il mini-player"
/// (a different branch: the actions change only when it parks or comes back).
private struct MiniVinylTarget: View {
    let shell: ShellModel
    let menu: MiniQuickMenu
    let ring: CGFloat
    let hit: CGFloat
    let parked: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        if parked {
            actions
                .accessibilityAction(named: Text("Richiama il mini-player")) { shell.unparkMini() }
        } else {
            actions
        }
    }

    /// "Mini-player: titolo, artista" (SPEC 7.6), or "Mini-player" with an empty queue.
    private var miniLabel: Text {
        guard let row: TrackRow = shell.player.nowPlaying else { return Text("Mini-player") }
        if let artist: String = row.artist {
            return Text("Mini-player: \(row.title), \(artist)")
        }
        return Text("Mini-player: \(row.title)")
    }

    /// "Mi piace", or "Togli Mi piace" when the current track is liked. Read here, not in the overlay's body: this
    /// view is skipped while the disc is dragged.
    private var likeLabel: Text {
        guard let trackID: Int64 = shell.player.libraryTrackID else { return Text("Mi piace") }
        return TrackRatings.shared.isLiked(trackID) ? Text("Togli Mi piace") : Text("Mi piace")
    }

    private var actions: some View {
        playbackActions
            .accessibilityActions {
                if shell.player.libraryTrackID != nil {
                    Button { menu.toggleLike(player: shell.player) } label: { likeLabel }
                }
            }
            .accessibilityAction(named: Text("Coda")) { menu.showQueue = true }
            .accessibilityAction(named: Text("Timer di spegnimento")) { menu.showSleepTimer = true }
            .accessibilityAction(named: Text("Sposta in alto a sinistra")) { shell.moveMini(to: .topLeading) }
            .accessibilityAction(named: Text("Sposta in alto a destra")) { shell.moveMini(to: .topTrailing) }
            .accessibilityAction(named: Text("Sposta in basso a sinistra")) { shell.moveMini(to: .bottomLeading) }
            .accessibilityAction(named: Text("Sposta in basso a destra")) { shell.moveMini(to: .bottomTrailing) }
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
        return ringView
            .accessibilityElement()
            .accessibilityLabel(miniLabel)
            .accessibilityIdentifier("miniVinyl")  // UI smoke test (not shown to the user)
            .accessibilityValue(playbackValue)
            .accessibilityHint(Text("Apre il player"))
            .accessibilityAddTraits(.isButton)
    }

    private var ringView: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let id: Int64 = shell.player.awaitedGuestID,
                case .arriving(let fraction, _) = shell.player.guests.state(of: id) {
                GuestProgressRing(fraction: fraction, color: theme.accent, lineWidth: 3)
                    .frame(width: ring, height: ring)
            } else {
                progressRing
            }
        }
        .frame(width: hit, height: hit)
        .contentShape(Circle())
    }

    private var progressRing: some View {
        ZStack {
            // Mockup A, chosen 12-06 (docs/design/mini-vinyl-mockup.html): track + accent arc.
            Circle()
                .stroke(theme.textPrimary.opacity(0.22), lineWidth: 3)
            Circle()
                .trim(from: 0, to: shell.playbackProgress ?? 0)
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: ring, height: ring)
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
        return Image(systemName: symbol(on: on))
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(ink.opacity(enabled ? 1 : 0.35))
            .frame(width: side, height: side)
            .background(Circle().fill(fill))
            .overlay(Circle().stroke(theme.textPrimary.opacity(0.12), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
            .contentShape(Circle())
            .scaleEffect(grow)
            .animation(.easeOut(duration: MotionToken.quick), value: lit)
    }

    private func symbol(on: Bool) -> String {
        switch action {
        case .previous: "backward.fill"
        case .like: on ? "heart.fill" : "heart"
        case .queue: "list.bullet"
        case .sleep: on ? "moon.fill" : "moon"
        case .next: "forward.fill"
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
/// first moving frame of a transition). Inputs are references and a Bool (no closure), so SwiftUI skips
/// `updateUIView` while only the mini's drag offset changes.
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
