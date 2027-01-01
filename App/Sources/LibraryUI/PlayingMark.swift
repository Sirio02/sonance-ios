import QuartzCore
import SonanceCore
import SwiftUI
import UIKit

/// The track being played, in the lists: three small bars over the cover or in place of the number, the title in the
/// accent, a soft light behind the row. Small views that read the player themselves: a track change redraws them, not
/// the list.
enum PlayingMark {
    @MainActor
    static func isCurrent(_ trackID: Int64?) -> Bool {
        guard let trackID: Int64 = trackID else { return false }
        return PlayerModel.shared.nowPlaying?.id == trackID
    }
}

struct PlayingTitle: View {
    let trackID: Int64?
    let title: String
    var version: String? = nil
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        let current: Bool = PlayingMark.isCurrent(trackID)
        VersionedTitle.text(title, version: version, tone: theme.textSecondary)
            .font(.body)
            .fontWeight(current ? .semibold : .regular)
            .foregroundStyle(current ? theme.accent : color)
            .lineLimit(2)
    }
}

/// A title with its version, "Titolo · Remix" (ADR 0066): the version is quieter, whatever colour the title has.
enum VersionedTitle {
    static func text(_ title: String, version: String?, tone: Color) -> Text {
        guard let version else { return Text(verbatim: title) }
        var tail: AttributedString = AttributedString(" · " + version)
        tail.swiftUI.foregroundColor = tone
        return Text(AttributedString(title) + tail)
    }
}

/// Over the cover of a list row, in the same square: `file` and `points` are those of its `CoverThumbnail`.
struct PlayingCoverOverlay: View {
    let trackID: Int64
    let file: String?
    let points: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        if PlayingMark.isCurrent(trackID) {
            ZStack {
                // Dark enough for every accent over a white cover.
                HandSquare(key: file, points: points).fill(theme.background.opacity(0.74))
                PlayingBars()
            }
            .accessibilityHidden(true)
        }
    }
}

/// The number of an album row, or the bars.
struct PlayingNumber: View {
    let trackID: Int64?
    let number: Int?
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if PlayingMark.isCurrent(trackID) {
                PlayingBars()
            } else {
                Text(number.map { (n: Int) -> String in String(n) } ?? "–")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(minWidth: 26, alignment: .trailing)
    }
}

/// A light in the accent that fades before the row's edges: wherever the row stops, under the bar too, no line shows.
struct PlayingRowBackground: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        let light: Color = theme.accent.opacity(0.13)
        theme.background
            .overlay {
                if PlayingMark.isCurrent(trackID) {
                    LinearGradient(
                        stops: [
                            Gradient.Stop(color: theme.accent.opacity(0), location: 0),
                            Gradient.Stop(color: light, location: 0.4),
                            Gradient.Stop(color: light, location: 0.6),
                            Gradient.Stop(color: theme.accent.opacity(0), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
            }
    }
}

/// Three bars in the accent: they move while the music plays, rest when it is paused, behind another tab and with Reduce
/// Motion. Decorative: the row says "In riproduzione".
struct PlayingBars: View {
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayingBarsLayers(
            isMoving: PlayerModel.shared.isPlaying && isTabVisible && !reduceMotion, color: theme.palette.accent)
            .frame(width: 18, height: 16)
            // Beside a text on its baseline (the rows of Scopri) the bars stand on the line, not under it.
            .alignmentGuide(.firstTextBaseline) { (d: ViewDimensions) -> CGFloat in d[.bottom] }
            .alignmentGuide(.lastTextBaseline) { (d: ViewDimensions) -> CGFloat in d[.bottom] }
            .accessibilityHidden(true)
    }
}

/// Core Animation and not SwiftUI: the render server moves the bars, so a playing row costs the main thread nothing.
private struct PlayingBarsLayers: UIViewRepresentable {
    let isMoving: Bool
    let color: OKLCH

    func makeUIView(context: Context) -> PlayingBarsView { PlayingBarsView(frame: .zero) }

    func updateUIView(_ uiView: PlayingBarsView, context: Context) {
        uiView.show(isMoving: isMoving, color: CGColor.token(color))
    }
}

/// Each bar is a line with round ends and a hair of curve (the hand line's third rule), drawn from its foot up to
/// `strokeEnd`. The animation exists only in a window: a row that left the screen has none.
final class PlayingBarsView: UIView {
    private struct Bar {
        let width: CGFloat
        /// Heights as fractions, the first and the last one the height at rest.
        let levels: [Double]
        let seconds: Double
    }

    private static let bars: [Bar] = [
        Bar(width: 2.3, levels: [0.45, 0.9, 0.3, 0.7, 0.45], seconds: 1.7),
        Bar(width: 2.8, levels: [0.85, 0.4, 1, 0.55, 0.85], seconds: 1.9),
        Bar(width: 2.5, levels: [0.6, 0.25, 0.8, 0.45, 0.6], seconds: 1.5),
    ]
    private static let key: String = "bars"

    private let lines: [CAShapeLayer]
    private var isMoving: Bool = false

    override init(frame: CGRect) {
        lines = PlayingBarsView.bars.map { (bar: Bar) -> CAShapeLayer in
            let line: CAShapeLayer = CAShapeLayer()
            line.fillColor = nil
            line.lineCap = .round
            line.lineWidth = bar.width
            line.strokeEnd = CGFloat(bar.levels[0])
            return line
        }
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for line: CAShapeLayer in lines { layer.addSublayer(line) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(isMoving moves: Bool, color: CGColor) {
        for line: CAShapeLayer in lines { line.strokeColor = color }
        guard moves != isMoving else { return }
        isMoving = moves
        restart()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restart()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let step: CGFloat = bounds.width / CGFloat(lines.count)
        for (index, line) in lines.enumerated() {
            let half: CGFloat = PlayingBarsView.bars[index].width / 2
            let x: CGFloat = step * (CGFloat(index) + 0.5)
            let path: CGMutablePath = CGMutablePath()
            path.move(to: CGPoint(x: x, y: bounds.height - half))
            path.addQuadCurve(
                to: CGPoint(x: x, y: half),
                control: CGPoint(x: x + (index == 1 ? -0.7 : 0.7), y: bounds.height / 2))
            line.path = path
            line.contentsScale = traitCollection.displayScale
        }
    }

    private func restart() {
        let isShown: Bool = window != nil
        for (index, line) in lines.enumerated() {
            let bar: Bar = PlayingBarsView.bars[index]
            let rest: CGFloat = CGFloat(bar.levels[0])
            let now: CGFloat = line.presentation()?.strokeEnd ?? rest
            line.removeAnimation(forKey: PlayingBarsView.key)
            guard isShown else { continue }
            if isMoving {
                let motion: CAKeyframeAnimation = CAKeyframeAnimation(keyPath: "strokeEnd")
                motion.values = bar.levels.map { (level: Double) -> NSNumber in NSNumber(value: level) }
                motion.timingFunctions = Array(
                    repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: bar.levels.count - 1)
                motion.duration = bar.seconds
                motion.repeatCount = Float.infinity
                // Behind another app the animations of a layer are thrown away: these are still there on the way back.
                motion.isRemovedOnCompletion = false
                line.add(motion, forKey: PlayingBarsView.key)
            } else if abs(now - rest) > 0.01 {
                let settle: CABasicAnimation = CABasicAnimation(keyPath: "strokeEnd")
                settle.fromValue = NSNumber(value: Double(now))
                settle.toValue = NSNumber(value: Double(rest))
                settle.duration = MotionToken.quick
                settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                line.add(settle, forKey: PlayingBarsView.key)
            }
        }
    }
}
