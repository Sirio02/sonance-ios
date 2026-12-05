import SonanceCore
import SwiftUI
import UIKit

/// Variant A (SwiftUI overlay): the top layer of the root `ZStack`, full window, window
/// coordinates. One disc is the mini-vinyl AND the disc that flies: a `DiscLayerView` sized as the
/// player's landing disc, placed on it, and moved / shrunk with `scaleEffect` + `offset` only (no
/// frame or bounds animation, no layout per frame, no texture work). The ring and the touch
/// target exist only while collapsed.
///
/// Drag: `DragGesture` + `@GestureState` offset (reset with the snap spring, so release -> anchor
/// is continuous), added to `ShellModel.miniRestCenter` (the in-flight point when the disc is
/// re-grabbed during a snap). A system-cancelled drag never calls `onEnded`: the `fingerDown`
/// gesture state going back to false without a release ends the session.
/// Tap = open the player (after the double-tap wait), double tap = play/pause.
struct MiniVinylOverlay: View {
    let shell: ShellModel

    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.3, bounce: 0)))
    private var drag: CGSize = .zero
    @GestureState private var fingerDown = false

    /// Touch target and ring: >= 44 pt, a little larger than the 72 pt disc.
    private static let targetSide: CGFloat = 80

    var body: some View {
        let base = shell.flightRect
        let baseCenter = CGPoint(x: base.midX, y: base.midY)
        let center = shell.miniRestCenter
        let side = max(base.width, 1)
        let miniOffset = CGSize(
            width: center.x - baseCenter.x + drag.width, height: center.y - baseCenter.y + drag.height)
        let atPlayer = shell.discAtPlayer
        let model = shell
        ZStack {
            FlyingDiscRepresentable(
                model: shell.disc, isHidden: shell.phase == .expanded
            ) { view, timestamp, target in
                model.flyingDiscFrame(view: view, timestamp: timestamp, targetTimestamp: target)
            }
            .frame(width: side, height: side)
            .scaleEffect(atPlayer ? 1 : ShellModel.miniDiameter / side)
            .offset(atPlayer ? .zero : miniOffset)
            .position(baseCenter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if shell.phase == .collapsed {
                target
                    .offset(miniOffset)
                    .position(baseCenter)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// Progress ring + hit area + the one VoiceOver element of the mini-player.
    private var target: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: shell.playbackProgress ?? 0)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: Self.targetSide, height: Self.targetSide)
        .contentShape(Circle())
        .gesture(dragGesture)
        .onChange(of: fingerDown) { _, down in
            // After a normal release `onEnded` already cleared the finger: no-op.
            if !down { shell.miniDragCancelled() }
        }
        .onTapGesture(count: 2) { shell.togglePlayback() }
        .onTapGesture { shell.openPlayer() }
        .accessibilityElement()
        .accessibilityLabel(Text("Mini-player"))
        .accessibilityValue(Text(shell.isPlaying ? "in riproduzione" : "in pausa"))
        .accessibilityHint(Text("Apre il player"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { shell.openPlayer() }
        .accessibilityAction(named: Text("Apri player")) { shell.openPlayer() }
        .accessibilityAction(named: Text("Play o pausa")) { shell.togglePlayback() }
        .accessibilityAction(named: Text("Sposta in alto a sinistra")) { shell.moveMini(to: .topLeading) }
        .accessibilityAction(named: Text("Sposta in alto a destra")) { shell.moveMini(to: .topTrailing) }
        .accessibilityAction(named: Text("Sposta in basso a sinistra")) { shell.moveMini(to: .bottomLeading) }
        .accessibilityAction(named: Text("Sposta in basso a destra")) { shell.moveMini(to: .bottomTrailing) }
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

/// The variant A disc: a `DiscLayerView` (not hit-testable) whose frames go to the shell with the
/// view itself (to detect the first moving frame of a transition).
struct FlyingDiscRepresentable: UIViewRepresentable {
    let model: DiscModel
    let isHidden: Bool
    let onFrame: @MainActor (DiscLayerView, Double, Double) -> Void

    func makeUIView(context: Context) -> DiscLayerView {
        let view = DiscLayerView(model: model)
        view.isUserInteractionEnabled = false
        view.showsShadow = true
        return view
    }

    func updateUIView(_ uiView: DiscLayerView, context: Context) {
        uiView.isHidden = isHidden
        let handler = onFrame
        uiView.onFrame = { [weak uiView] timestamp, target in
            guard let uiView else { return }
            handler(uiView, timestamp, target)
        }
    }
}
