import SonanceCore
import SwiftUI

/// Our heart (docs/DESIGN.md "Motion"). Given: the inside grows with `emphasis` and one ring leaves it like a groove. Taken
/// back: it just fades. Reduce Motion: a cross-fade both ways. It animates a change of `liked` only: for another track give
/// it another identity.
struct HeartMark: View {
    let liked: Bool
    let size: CGFloat
    /// The outline of an empty heart.
    var emptyColor: Color = .white
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Likes given while this mark is on screen: each one draws its own ring.
    @State private var rings: Int = 0

    var body: some View {
        ZStack {
            HeartFillShape()
                .fill(theme.accent)
                .scaleEffect(liked || reduceMotion ? 1 : 0.2)
                .animation(growth, value: liked)
                .opacity(liked ? 1 : 0)
            GlyphShape(glyph: .heart)
                .fill(liked ? theme.accent : emptyColor)
        }
        .frame(width: size, height: size)
        .animation(fade, value: liked)
        .background {
            if rings > 0 {
                PenRing(color: theme.accent, side: size * 1.25)
                    .id(rings)
            }
        }
        .onChange(of: liked) { (_: Bool, isLiked: Bool) in
            if isLiked && !reduceMotion { rings += 1 }
        }
        .accessibilityHidden(true)
    }

    private var growth: Animation {
        guard liked else { return .easeOut(duration: MotionToken.quick) }
        return .spring(duration: MotionToken.emphasis.duration, bounce: MotionToken.emphasis.bounce)
    }

    private var fade: Animation {
        reduceMotion ? .easeInOut(duration: MotionToken.reducedCrossFade) : .easeOut(duration: MotionToken.quick)
    }
}

/// One turn of the pen that does not close, drawn once: it widens and fades, then stays invisible. The heart's, and the
/// signs' of the sound.
struct PenRing: View {
    let color: Color
    let side: CGFloat
    @State private var hasLeft: Bool = false

    /// The box `GlyphLibrary.progressArc` is drawn in.
    private static let box: CGSize = CGSize(width: 70, height: 70)

    var body: some View {
        HandStrokeShape(GlyphLibrary.progressArc, box: Self.box, to: 0.94)
            .fill(color)
            .rotationEffect(.degrees(130))
            .frame(width: side, height: side)
            .scaleEffect(hasLeft ? 1.5 : 0.7)
            .opacity(hasLeft ? 0 : 0.9)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: MotionToken.heartRing)) { hasLeft = true }
            }
    }
}
