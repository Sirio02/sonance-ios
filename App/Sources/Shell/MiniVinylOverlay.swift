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
/// Drag: `DragGesture` + `@GestureState` offset (reset with the snap spring, so release -> anchor
/// is continuous), added to `ShellModel.miniRestCenter` (the in-flight point when the disc is
/// re-grabbed during a snap). A system-cancelled drag never calls `onEnded`: the `fingerDown`
/// gesture state going back to false without a release ends the session.
/// Double tap = play/pause; single tap = open the player once the double tap failed (the
/// transition is timed from the open command, so that wait is not part of it), or bring a parked disc back;
/// long press = quick actions (`MiniVinylQuickActions`). VoiceOver: actions.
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
    /// "Barra classica", collapsed, fade-out finished: the flying disc is invisible, its display link is paused
    /// (no work and no ShellLab frames for a view nobody sees). Cleared at once when an open starts.
    @State private var linkPausedByBar = false

    /// Opacity of the collapsed disc while a list flings (SPEC 7.6 "semi-trasparente").
    static let translucentOpacity: Double = 0.35
    /// Hold before the quick actions show, seconds.
    static let longPressDuration: Double = 0.45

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

            if menu.shown && collapsed && !hidden {
                MiniVinylQuickActions(
                    shell: shell, center: center, reduceMotion: reduceMotion,
                    onAction: { (action: MiniVinylQuickAction) in perform(action) },
                    onDismiss: { setQuickActions(false) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .sensoryFeedback(.impact(weight: .medium), trigger: menu.shownCount)
        .sheet(isPresented: $menu.showQueue) { QueueSheet(player: shell.player) }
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
        guard shown != menu.shown else { return }
        let animation: Animation = reduceMotion
            ? .easeOut(duration: MotionToken.quick)
            : .spring(duration: MotionToken.standard.duration, bounce: 0.25)
        withAnimation(animation) { menu.shown = shown }
        if shown { menu.shownCount &+= 1 }
    }

    private func perform(_ action: MiniVinylQuickAction) {
        setQuickActions(false)
        switch action {
        case .previous: shell.player.previous()
        case .next: shell.player.next()
        case .queue: menu.showQueue = true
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

    /// The ring and VoiceOver element (`MiniVinylTarget`, stable inputs) with the gestures, in the order of 3.3:
    /// drag (4 pt), double tap, tap, then the long press (fails past 4 pt, so a drag never shows the menu).
    private var interactiveTarget: some View {
        let ring: CGFloat = max(44, shell.miniDiameter + 8)
        let parked: Bool = shell.miniParked != nil
        // Parked: half of the target is past the edge; the visible half stays >= 44 pt wide.
        let hit: CGFloat = parked ? max(ring, 88) : ring
        return MiniVinylTarget(shell: shell, menu: menu, ring: ring, hit: hit, parked: parked)
            .gesture(dragGesture)
            .onTapGesture(count: 2) { shell.togglePlayback() }
            .onTapGesture { tapped() }
            .onLongPressGesture(minimumDuration: Self.longPressDuration, maximumDistance: 4) {
                setQuickActions(true)
            }
            .onChange(of: fingerDown) { _, down in
                if down {
                    // A drag after the long press moves the disc: the quick actions go away.
                    setQuickActions(false)
                } else {
                    // After a normal release `onEnded` already cleared the finger: no-op.
                    shell.miniDragCancelled()
                }
            }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($drag) { value, state, _ in
                state = shell.clampedDrag(value.translation)
            }
            .updating($fingerDown) { _, state, _ in
                state = true
            }
            .onChanged { _ in
                shell.miniDragBegan()  // no-op after the first event of the drag
            }
            .onEnded { value in
                let offset = shell.clampedDrag(value.translation)
                let center = shell.miniRestCenter
                let released = CGPoint(x: center.x + offset.width, y: center.y + offset.height)
                let velocity = CGVector(dx: value.velocity.width, dy: value.velocity.height)
                shell.settleMini(releasedAt: released, velocity: velocity)
            }
    }
}

/// The quick-actions state of the mini-vinyl (a reference, so `MiniVinylTarget`'s inputs stay equal while dragging).
@MainActor
@Observable
final class MiniQuickMenu {
    var shown = false
    /// Incremented each time the actions show (haptic trigger).
    var shownCount = 0
    /// The queue sheet, from the quick action or the VoiceOver action "Coda".
    var showQueue = false

    init() {}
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

    private var actions: some View {
        described
            .accessibilityAction { shell.openPlayer() }
            .accessibilityAction(named: Text("Apri player")) { shell.openPlayer() }
            .accessibilityAction(named: Text("Play o pausa")) { shell.togglePlayback() }
            .accessibilityAction(named: Text("Brano precedente")) { shell.player.previous() }
            .accessibilityAction(named: Text("Brano successivo")) { shell.player.next() }
            .accessibilityAction(named: Text("Coda")) { menu.showQueue = true }
            .accessibilityAction(named: Text("Sposta in alto a sinistra")) { shell.moveMini(to: .topLeading) }
            .accessibilityAction(named: Text("Sposta in alto a destra")) { shell.moveMini(to: .topTrailing) }
            .accessibilityAction(named: Text("Sposta in basso a sinistra")) { shell.moveMini(to: .bottomLeading) }
            .accessibilityAction(named: Text("Sposta in basso a destra")) { shell.moveMini(to: .bottomTrailing) }
    }

    private var described: some View {
        // Split out of the modifier chain: the ternary inside it is too slow for the type checker.
        let playbackValue: Text = shell.isPlaying ? Text("in riproduzione") : Text("in pausa")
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
        .frame(width: hit, height: hit)
        .contentShape(Circle())
    }
}

/// The quick actions of a long press on the mini-vinyl (slice 5.2): three round buttons on a short arc around the
/// disc (`MiniVinylQuickActionPlacement`, opening toward the middle of the screen), over a transparent layer that
/// dismisses them on a tap anywhere else. Each button pops from its own center (Reduce Motion: a fade). VoiceOver:
/// three buttons plus the escape gesture; the same actions are on the mini-player element itself.
private struct MiniVinylQuickActions: View {
    let shell: ShellModel
    let center: CGPoint
    let reduceMotion: Bool
    let onAction: @MainActor (MiniVinylQuickAction) -> Void
    let onDismiss: @MainActor () -> Void
    @Environment(\.theme) private var theme

    static let buttonSide: CGFloat = 48

    var body: some View {
        let area: CGRect = shell.safeRect
        let placement: MiniVinylQuickActionPlacement = MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: Double(center.x), y: Double(center.y)),
            discDiameter: Double(shell.miniDiameter + 8),
            area: LayoutRect(
                x: Double(area.minX), y: Double(area.minY), width: Double(area.width), height: Double(area.height)),
            buttonDiameter: Double(Self.buttonSide))
        let appear: AnyTransition = reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }
                .accessibilityHidden(true)
            ForEach(MiniVinylQuickAction.allCases, id: \.self) { (action: MiniVinylQuickAction) in
                let point: DiscPoint = placement.point(for: action)
                button(action)
                    .position(x: CGFloat(point.x), y: CGFloat(point.y))
                    .transition(appear)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { onDismiss() }
    }

    private func button(_ action: MiniVinylQuickAction) -> some View {
        Button {
            onAction(action)
        } label: {
            Image(systemName: Self.symbol(action))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .frame(width: Self.buttonSide, height: Self.buttonSide)
                .background(Circle().fill(theme.surface))
                .overlay(Circle().stroke(theme.textPrimary.opacity(0.12), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(action))
        .accessibilityIdentifier("miniVinyl.quick.\(action.rawValue)")
    }

    private static func symbol(_ action: MiniVinylQuickAction) -> String {
        switch action {
        case .previous: "backward.fill"
        case .queue: "list.bullet"
        case .next: "forward.fill"
        }
    }

    private static func label(_ action: MiniVinylQuickAction) -> Text {
        switch action {
        case .previous: Text("Brano precedente")
        case .queue: Text("Coda")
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
