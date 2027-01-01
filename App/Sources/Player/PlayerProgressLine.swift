import SonanceCore
import SwiftUI
import Synchronization

/// The time line of the player drawn by the hand (`ProgressLine`, docs/DESIGN.md "Player"). The two outlines are built
/// once per width; a step of the time or of the finger only moves the clip of the firm one and the knob.
struct PlayerProgressLine: View {
    let fraction: Double
    let width: CGFloat
    let isScrubbing: Bool

    var body: some View {
        let place: HandPoint = ProgressLine.point(at: fraction, width: Double(width))
        let radius: CGFloat = CGFloat(isScrubbing ? ProgressLine.scrubKnobRadius : ProgressLine.knobRadius)
        ZStack(alignment: .leading) {
            ProgressLineShape(isHeard: false)
                .fill(Color.white.opacity(0.4))
            ProgressLineShape(isHeard: true)
                .fill(Color.white)
                .clipShape(ProgressCut(x: CGFloat(place.x)))
            ProgressKnobShape()
                .fill(Color.white)
                .frame(width: radius * 2, height: radius * 2)
                .offset(x: CGFloat(place.x) - radius, y: CGFloat(place.y))
        }
    }
}

/// The whole line in the middle of the rectangle's height, light or gone over.
private struct ProgressLineShape: Shape {
    let isHeard: Bool

    func path(in rect: CGRect) -> Path {
        let drawn: ProgressOutlines.Drawn = ProgressOutlines.drawn(width: rect.width)
        let line: Path = isHeard ? drawn.heard : drawn.rest
        return line.offsetBy(dx: rect.minX, dy: rect.midY)
    }
}

/// What lies left of `x`, with room for the round start of the line.
private struct ProgressCut: Shape {
    let x: CGFloat

    func path(in rect: CGRect) -> Path {
        let room: CGFloat = 4
        return Path(CGRect(x: rect.minX - room, y: rect.minY, width: max(x, 0) + room, height: rect.height))
    }
}

private struct ProgressKnobShape: Shape {
    func path(in rect: CGRect) -> Path {
        ProgressOutlines.knob.applying(HandFit(box: CGSize(width: 2, height: 2), in: rect).transform)
    }
}

/// The outlines of the last width asked for: `Shape.path(in:)` runs on any thread, so they have a lock.
private enum ProgressOutlines {
    struct Drawn: Sendable {
        let width: CGFloat
        let rest: Path
        let heard: Path
    }

    static let knob: Path = Path(handOutline: [ProgressLine.knob], scale: 1)
    private static let last: Mutex<Drawn?> = Mutex<Drawn?>(nil)

    static func drawn(width: CGFloat) -> Drawn {
        let found: Drawn? = last.withLock { (kept: inout Drawn?) -> Drawn? in kept }
        if let found: Drawn = found, found.width == width { return found }
        let made: Drawn = Drawn(
            width: width,
            rest: Path(handOutline: ProgressLine.rest(width: Double(width)), scale: 1),
            heard: Path(handOutline: ProgressLine.heard(width: Double(width)), scale: 1))
        last.withLock { (kept: inout Drawn?) -> Void in kept = made }
        return made
    }
}
