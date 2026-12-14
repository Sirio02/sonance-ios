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
/// transition is timed from the open command, so that wait is not part of it). VoiceOver: actions.
struct MiniVinylOverlay: View {
    let shell: ShellModel
    @Environment(\.theme) private var theme

    @GestureState(resetTransaction: Transaction(animation: ShellModel.snapAnimation))
    private var drag: CGSize = .zero
    @GestureState private var fingerDown = false

    /// Touch target and ring: >= 44 pt, a little larger than the 72 pt disc.
    private static let targetSide: CGFloat = 80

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
        let model = shell
        // Only the collapsed mini hides while the keyboard is up; an open or a close is never affected.
        let hiddenByKeyboard: Bool = shell.keyboardVisible && shell.phase == .collapsed
        let discOpacity: Double = hiddenByKeyboard ? 0 : shell.discOpacity
        ZStack {
            FlyingDiscRepresentable(
                model: shell.disc, isHidden: shell.phase == .expanded
            ) { view, timestamp, target in
                model.flyingDiscFrame(view: view, timestamp: timestamp, targetTimestamp: target)
            }
            .frame(width: side, height: side)
            .opacity(discOpacity)  // < 1 during a Reduce Motion cross-fade or while the keyboard is up
            .animation(.easeOut(duration: MotionToken.quick), value: hiddenByKeyboard)
            .scaleEffect(atPlayer ? landing.width / side : ShellModel.miniDiameter / side)
            .offset(atPlayer ? playerOffset : miniOffset)
            .position(baseCenter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if shell.phase == .collapsed {
                // Fades in after a landing (and with the disc's dip under Reduce Motion), never pops.
                target
                    .opacity(hiddenByKeyboard ? 0 : 1)
                    .animation(.easeOut(duration: MotionToken.quick), value: hiddenByKeyboard)
                    .allowsHitTesting(!hiddenByKeyboard)
                    .accessibilityHidden(hiddenByKeyboard)
                    .offset(miniOffset)
                    .position(baseCenter)
                    .transition(.opacity.animation(.easeOut(duration: MotionToken.quick)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// "Mini-player: titolo, artista" (SPEC 7.6), or "Mini-player" with an empty queue.
    private var miniLabel: Text {
        guard let row: TrackRow = shell.player.nowPlaying else { return Text("Mini-player") }
        if let artist: String = row.artist {
            return Text("Mini-player: \(row.title), \(artist)")
        }
        return Text("Mini-player: \(row.title)")
    }

    /// Progress ring + hit area + the one VoiceOver element of the mini-player. Built in three steps (ring and
    /// gestures, the element, its actions): one modifier chain is too slow for the type checker.
    private var target: some View {
        described
            .accessibilityAction { shell.openPlayer() }
            .accessibilityAction(named: Text("Apri player")) { shell.openPlayer() }
            .accessibilityAction(named: Text("Play o pausa")) { shell.togglePlayback() }
            .accessibilityAction(named: Text("Brano precedente")) { shell.player.previous() }
            .accessibilityAction(named: Text("Brano successivo")) { shell.player.next() }
            .accessibilityAction(named: Text("Sposta in alto a sinistra")) { shell.moveMini(to: .topLeading) }
            .accessibilityAction(named: Text("Sposta in alto a destra")) { shell.moveMini(to: .topTrailing) }
            .accessibilityAction(named: Text("Sposta in basso a sinistra")) { shell.moveMini(to: .bottomLeading) }
            .accessibilityAction(named: Text("Sposta in basso a destra")) { shell.moveMini(to: .bottomTrailing) }
    }

    private var described: some View {
        // Split out of the modifier chain: the ternary inside it is too slow for the type checker.
        let playbackValue: Text = shell.isPlaying ? Text("in riproduzione") : Text("in pausa")
        return interactiveRing
            .accessibilityElement()
            .accessibilityLabel(miniLabel)
            .accessibilityIdentifier("miniVinyl")  // UI smoke test (not shown to the user)
            .accessibilityValue(playbackValue)
            .accessibilityHint(Text("Apre il player"))
            .accessibilityAddTraits(.isButton)
    }

    private var interactiveRing: some View {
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
        }
        .frame(width: Self.targetSide, height: Self.targetSide)
        .contentShape(Circle())
        .gesture(dragGesture)
        .onTapGesture(count: 2) { shell.togglePlayback() }
        .onTapGesture { shell.openPlayer() }
        .onChange(of: fingerDown) { _, down in
            // After a normal release `onEnded` already cleared the finger: no-op.
            if !down { shell.miniDragCancelled() }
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

/// The shell's disc: a `DiscView` (not hit-testable) whose frames go to the shell with the
/// view itself (to detect the first moving frame of a transition).
struct FlyingDiscRepresentable: UIViewRepresentable {
    let model: DiscModel
    let isHidden: Bool
    let onFrame: @MainActor (DiscView, Double, Double) -> Void

    func makeUIView(context: Context) -> DiscView {
        let view = DiscView(model: model)
        view.isUserInteractionEnabled = false
        view.showsShadow = true
        return view
    }

    func updateUIView(_ uiView: DiscView, context: Context) {
        uiView.isHidden = isHidden
        let handler = onFrame
        uiView.onFrame = { [weak uiView] timestamp, target in
            guard let uiView else { return }
            handler(uiView, timestamp, target)
        }
    }
}
