import QuartzCore
import SonanceCore
import SwiftUI
import UIKit

// The two strips of the page "Taglia" (docs/DESIGN.md "Taglia"): layers that are drawn once and then only moved. A step of
// the cut moves clips, handles and the rail under the needle; no path is built again.

/// What a strip shows.
struct TrimStripLook: Equatable {
    var wave: TrimWave
    var fileMs: Int
    var trim: TrackTrim
    var side: TrimSide
    var grip: TrimModel.Grip?
    var isSounding: Bool
    var palette: ThemePalette
    var reduceMotion: Bool

    @MainActor
    init(_ model: TrimModel, fileMs: Int, theme: ThemeColors, reduceMotion: Bool) {
        wave = model.wave
        self.fileMs = fileMs
        trim = model.trim
        side = model.side
        grip = model.grip
        isSounding = model.trial != nil
        palette = theme.palette
        self.reduceMotion = reduceMotion
    }

    func place(of side: TrimSide) -> Int { TrimStrip.place(of: side, in: trim, fileMs: fileMs) }
}

/// The whole track with its two handles.
struct TrimWholeStrip: UIViewRepresentable {
    static let height: CGFloat = 134
    /// Left and right of the line: room for half a handle's target.
    static let inset: CGFloat = 12

    let model: TrimModel
    let look: TrimStripLook

    func makeUIView(context: Context) -> TrimWholeView { TrimWholeView(model: model, look: look, dotRadius: 5) }

    func updateUIView(_ uiView: TrimWholeView, context: Context) { uiView.show(look) }
}

/// The seconds around the chosen cut, under a needle that stays still.
struct TrimCloseStrip: UIViewRepresentable {
    static let height: CGFloat = 132

    let model: TrimModel
    let look: TrimStripLook

    func makeUIView(context: Context) -> TrimCloseView { TrimCloseView(model: model, look: look, dotRadius: 6) }

    func updateUIView(_ uiView: TrimCloseView, context: Context) { uiView.show(look) }
}

// MARK: - What both share

/// One finger from the moment it lands, the dot that runs while a trial sounds.
class TrimStripView: UIView, UIGestureRecognizerDelegate {
    let model: TrimModel
    private(set) var look: TrimStripLook
    let dot: CAShapeLayer = CAShapeLayer()
    private var link: CADisplayLink?

    init(model: TrimModel, look: TrimStripLook, dotRadius: Double) {
        self.model = model
        self.look = look
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = false
        dot.path = CGPath.handOutline(
            [HandLine.blob(center: HandPoint(x: 0, y: 0), radius: dotRadius, phase: 2, rough: 0.55)], scale: 1)
        dot.fillColor = UIColor.white.cgColor
        dot.zPosition = 1
        dot.isHidden = true
        layer.addSublayer(dot)
        // It begins as the finger lands, so neither the page scrolls nor the sheet follows the finger down.
        let press: UILongPressGestureRecognizer = UILongPressGestureRecognizer(
            target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0
        press.delegate = self
        addGestureRecognizer(press)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: For the subclasses

    /// Adds the layers, once. Not an initializer: the subclasses inherit the one above.
    func setUp() {}
    /// Shows `look`; `old` is what was shown before, nil when everything has to be drawn.
    func redraw(from old: TrimStripLook?) {}
    /// Where an instant of the file is; nil when it is out of sight.
    func dotPlace(ms: Int) -> CGPoint? { nil }
    func fingerDown(at x: CGFloat) {}
    func fingerMoved(to x: CGFloat) {}

    // MARK: Showing

    func show(_ new: TrimStripLook) {
        guard new != look else { return }
        let old: TrimStripLook = look
        look = new
        if bounds.width > 0 { redraw(from: old) }
        followTrial()
    }

    private var drawnSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawnSize, bounds.width > 0 else { return }
        drawnSize = bounds.size
        redraw(from: nil)
    }

    /// Something else comes in the same place: it takes over without a jump.
    static func fade(_ layer: CALayer, seconds: Double) {
        let fade: CATransition = CATransition()
        fade.type = .fade
        fade.duration = seconds
        layer.add(fade, forKey: "fade")
    }

    // MARK: The finger

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        let x: CGFloat = press.location(in: self).x
        switch press.state {
        case .began: fingerDown(at: x)
        case .changed: fingerMoved(to: x)
        case .ended, .cancelled, .failed: model.letGo()
        default: break
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return otherGestureRecognizer is UIPanGestureRecognizer
    }

    // MARK: The dot

    override func didMoveToWindow() {
        super.didMoveToWindow()
        followTrial()
    }

    private func followTrial() {
        if look.isSounding && window != nil {
            guard link == nil else { return }
            let made: CADisplayLink = CADisplayLink(target: self, selector: #selector(step(_:)))
            made.add(to: .main, forMode: .common)
            link = made
        } else {
            // Also breaks the cycle: the link holds its target.
            link?.invalidate()
            link = nil
            moveDot(to: nil)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let place: Double? = model.trialPlace
        moveDot(to: place.flatMap { (seconds: Double) -> CGPoint? in dotPlace(ms: Int((seconds * 1_000).rounded())) })
    }

    private func moveDot(to point: CGPoint?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.isHidden = point == nil
        if let point: CGPoint = point { dot.position = point }
        CATransaction.commit()
    }
}

/// A cut: a hand line across the groove and, under it, the knob the thumb takes.
@MainActor
private struct TrimHandle {
    let layer: CALayer = CALayer()
    private let line: CAShapeLayer = CAShapeLayer()
    private let knob: CAShapeLayer = CAShapeLayer()
    private static let knobRadius: CGFloat = 10

    init(top: Double, bottom: Double, phase: Double) {
        let stroke: HandStroke = HandStroke(
            spans: [HandLine.bowed(HandPoint(x: 0.3, y: top), HandPoint(x: 0, y: bottom), bow: 0.5)],
            startWidth: 1.4, endWidth: 2.6)
        line.path = CGPath.handOutline(HandLine.outline(stroke), scale: 1)
        knob.path = CGPath.handOutline(
            [HandLine.blob(
                center: HandPoint(x: 0, y: 0), radius: Double(TrimHandle.knobRadius), phase: phase, rough: 0.55)],
            scale: 1)
        knob.position = CGPoint(x: 0, y: bottom + 4)
        layer.addSublayer(line)
        layer.addSublayer(knob)
    }

    func set(isChosen: Bool, isHeld: Bool, palette: ThemePalette) {
        let color: CGColor = CGColor.token(isChosen ? palette.textPrimary : palette.textSecondary)
        line.fillColor = color
        knob.fillColor = color
        let radius: CGFloat = isHeld ? 10 : (isChosen ? 7.5 : 6.2)
        knob.setAffineTransform(CGAffineTransform(
            scaleX: radius / TrimHandle.knobRadius, y: radius / TrimHandle.knobRadius))
        layer.zPosition = isChosen ? 0.5 : 0
    }
}

extension CAShapeLayer {
    /// The line of the groove: what stays in the accent, what goes a dim thread.
    fileprivate static func groove(width: CGFloat) -> CAShapeLayer {
        let layer: CAShapeLayer = CAShapeLayer()
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        return layer
    }
}

extension CGPath {
    /// One line through the turns, level at each of them, as a groove under a lens.
    fileprivate static func swing(_ points: [HandPoint]) -> CGPath {
        let path: CGMutablePath = CGMutablePath()
        guard let first: HandPoint = points.first else { return path }
        path.move(to: CGPoint(x: first.x, y: first.y))
        for index in 1..<points.count {
            let from: HandPoint = points[index - 1]
            let to: HandPoint = points[index]
            let middle: Double = (from.x + to.x) / 2
            path.addCurve(
                to: CGPoint(x: to.x, y: to.y), control1: CGPoint(x: middle, y: from.y),
                control2: CGPoint(x: middle, y: to.y))
        }
        return path
    }
}

/// The dim thread of what is cut away.
@MainActor
private func trimThread(_ palette: ThemePalette) -> CGColor { CGColor.token(palette.textSecondary, alpha: 0.62) }

// MARK: - The whole track

final class TrimWholeView: TrimStripView {
    /// The part of the height the line takes; the knobs hang below.
    private static let grooveHeight: CGFloat = 108
    private static let glideSeconds: Double = 0.35

    /// The same line three times, each behind its own window: before the cut, what stays, after it.
    private let windows: [CALayer] = [CALayer(), CALayer(), CALayer()]
    private let lines: [CAShapeLayer] = [
        CAShapeLayer.groove(width: 0.9), CAShapeLayer.groove(width: 1.25), CAShapeLayer.groove(width: 0.9),
    ]
    private let handles: [TrimSide: TrimHandle] = [
        .start: TrimHandle(top: 1, bottom: Double(TrimWholeView.grooveHeight) + 6, phase: 0.6),
        .end: TrimHandle(top: 1, bottom: Double(TrimWholeView.grooveHeight) + 6, phase: 1.6),
    ]
    private let bubble: TrimBubble = TrimBubble()
    /// From the finger to the handle it took.
    private var hold: (side: TrimSide, offset: CGFloat)?

    override func setUp() {
        for (window, line) in zip(windows, lines) {
            window.masksToBounds = true
            window.anchorPoint = .zero
            window.addSublayer(line)
            layer.addSublayer(window)
        }
        for side: TrimSide in TrimSide.allCases {
            if let handle: TrimHandle = handles[side] { layer.addSublayer(handle.layer) }
        }
        bubble.isHidden = true
        addSubview(bubble)
    }

    private var scale: TrimScale {
        TrimScale.whole(width: Double(bounds.width), inset: Double(TrimWholeStrip.inset), fileMs: look.fileMs)
    }

    private func x(of side: TrimSide) -> CGFloat { CGFloat(scale.x(ms: look.place(of: side))) }

    override func redraw(from old: TrimStripLook?) {
        // A button, or VoiceOver, moved the cut: the handles glide. Under a finger they are where it is.
        let glides: Bool = old != nil && old?.trim != look.trim && look.grip == nil && !look.reduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(!glides)
        if glides {
            CATransaction.setAnimationDuration(TrimWholeView.glideSeconds)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        }
        if old == nil || old?.wave != look.wave || old?.fileMs != look.fileMs {
            let line: CGPath = CGPath.swing(look.wave.whole(width: Double(bounds.width - TrimWholeStrip.inset * 2)))
            for each: CAShapeLayer in lines { each.path = line }
            if old != nil { TrimStripView.fade(layer, seconds: 0.25) }
        }
        if old == nil || old?.palette != look.palette {
            let thread: CGColor = trimThread(look.palette)
            lines[0].strokeColor = thread
            lines[1].strokeColor = CGColor.token(look.palette.accent)
            lines[2].strokeColor = thread
        }
        let start: CGFloat = x(of: .start)
        let end: CGFloat = x(of: .end)
        let edges: [(from: CGFloat, to: CGFloat)] = [
            (from: 0, to: start), (from: start, to: end), (from: end, to: bounds.width),
        ]
        for (index, edge) in edges.enumerated() {
            windows[index].position = CGPoint(x: edge.from, y: 0)
            windows[index].bounds = CGRect(
                x: 0, y: 0, width: max(edge.to - edge.from, 0), height: TrimWholeView.grooveHeight)
            lines[index].position = CGPoint(
                x: TrimWholeStrip.inset - edge.from, y: TrimWholeView.grooveHeight / 2)
        }
        for side: TrimSide in TrimSide.allCases {
            let isChosen: Bool = side == look.side
            handles[side]?.layer.position = CGPoint(x: side == .start ? start : end, y: 0)
            handles[side]?.set(isChosen: isChosen, isHeld: isChosen && look.grip == .whole, palette: look.palette)
        }
        CATransaction.commit()
        showBubble(at: look.side == .start ? start : end)
    }

    private func showBubble(at x: CGFloat) {
        guard look.grip == .whole else {
            bubble.isHidden = true
            return
        }
        bubble.say(TrimStrip.clock(ms: look.place(of: look.side)), palette: look.palette)
        let half: CGFloat = bubble.bounds.width / 2
        bubble.center = CGPoint(x: min(max(x, half), max(bounds.width - half, half)), y: -16)
        bubble.isHidden = false
    }

    override func dotPlace(ms: Int) -> CGPoint? {
        return CGPoint(x: scale.x(ms: ms), y: Double(TrimWholeView.grooveHeight / 2))
    }

    override func fingerDown(at x: CGFloat) {
        hold = nil
        let start: CGFloat = self.x(of: .start)
        let end: CGFloat = self.x(of: .end)
        guard let side: TrimSide = TrimStrip.side(
            at: Double(x), start: Double(start), end: Double(end), chosen: look.side)
        else { return }
        hold = (side: side, offset: (side == .start ? start : end) - x)
        model.grab(side, on: .whole)
    }

    override func fingerMoved(to x: CGFloat) {
        guard let hold else { return }
        model.move(hold.side, to: scale.ms(x: Double(x + hold.offset)))
    }
}

/// The time over the handle under the finger. It holds text: a plain capsule.
private final class TrimBubble: UIView {
    private let label: UILabel = UILabel()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        label.textAlignment = .center
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func say(_ text: String, palette: ThemePalette) {
        backgroundColor = UIColor(palette.textPrimary)
        label.textColor = UIColor(palette.background)
        guard label.text != text else { return }
        label.text = text
        label.sizeToFit()
        let size: CGSize = CGSize(width: label.bounds.width.rounded(.up) + 16, height: 24)
        bounds = CGRect(origin: .zero, size: size)
        layer.cornerRadius = size.height / 2
        label.frame = bounds
    }
}

// MARK: - Around the cut

final class TrimCloseView: TrimStripView {
    private static let middle: CGFloat = 69

    private struct Piece {
        let ruler: UIView
        /// The same line on both rails.
        let cut: CAShapeLayer
        let kept: CAShapeLayer
    }

    /// The marks of the seconds, then the line twice: what goes on one side of the needle, what stays on the other.
    private let ruler: UIView = UIView()
    private let cutWindow: CALayer = CALayer()
    private let keptWindow: CALayer = CALayer()
    private let cutRail: CALayer = CALayer()
    private let keptRail: CALayer = CALayer()
    private let needle: TrimHandle = TrimHandle(top: 30, bottom: Double(TrimCloseStrip.height) - 14, phase: 0.6)
    private var pieces: [Int: Piece] = [:]
    /// The cut under the needle when the finger landed, where that was, and the instant.
    private var hold: (side: TrimSide, x: CGFloat, ms: Int)?

    override func setUp() {
        clipsToBounds = true
        layer.cornerRadius = CGFloat(Radius.card)
        layer.cornerCurve = .continuous
        ruler.isUserInteractionEnabled = false
        addSubview(ruler)
        for (window, rail) in [(cutWindow, cutRail), (keptWindow, keptRail)] {
            window.masksToBounds = true
            window.anchorPoint = .zero
            window.addSublayer(rail)
            layer.addSublayer(window)
        }
        layer.addSublayer(needle.layer)
    }

    private var scale: TrimScale {
        TrimScale.needle(width: Double(bounds.width), atMs: look.place(of: look.side))
    }

    override func redraw(from old: TrimStripLook?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if old == nil || old?.palette != look.palette {
            backgroundColor = UIColor(look.palette.surface)
            needle.set(isChosen: true, isHeld: false, palette: look.palette)
        }
        if old == nil || old?.wave != look.wave || old?.fileMs != look.fileMs || old?.palette != look.palette {
            for index: Int in Array(pieces.keys) { remove(index) }
        }
        let at: Int = look.place(of: look.side)
        if let old: TrimStripLook = old {
            let isFar: Bool = abs(at - old.place(of: old.side)) > 2 * TrackTrim.stepMs
            let isElsewhere: Bool = old.side != look.side || (isFar && look.grip == nil)
            if isElsewhere || old.wave != look.wave { TrimStripView.fade(layer, seconds: 0.18) }
        }
        let origin: CGFloat = CGFloat(scale.origin)
        let center: CGFloat = bounds.width / 2
        let wanted: Range<Int> = TrimStrip.pieces(around: at, width: Double(bounds.width), fileMs: look.fileMs)
        for index: Int in Array(pieces.keys) where !wanted.contains(index) { remove(index) }
        for index: Int in wanted where pieces[index] == nil { add(index) }
        ruler.frame = CGRect(x: origin, y: 0, width: 0, height: 0)
        let keepsLeft: Bool = look.side == .end
        place(keptWindow, keptRail, from: keepsLeft ? 0 : center, origin: origin)
        place(cutWindow, cutRail, from: keepsLeft ? center : 0, origin: origin)
        needle.layer.position = CGPoint(x: center, y: 0)
        CATransaction.commit()
    }

    /// Half of the strip as a window on the rail.
    private func place(_ window: CALayer, _ rail: CALayer, from x: CGFloat, origin: CGFloat) {
        window.position = CGPoint(x: x, y: 0)
        window.bounds = CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height)
        rail.position = CGPoint(x: origin - x, y: TrimCloseView.middle)
    }

    private func add(_ index: Int) {
        let x: CGFloat = CGFloat(index * TrimStrip.pieceSeconds) * CGFloat(TrimStrip.closePointsPerSecond)
        let line: CGPath = CGPath.swing(look.wave.piece(index, fileMs: look.fileMs))
        let cut: CAShapeLayer = CAShapeLayer.groove(width: 1.15)
        cut.strokeColor = trimThread(look.palette)
        let kept: CAShapeLayer = CAShapeLayer.groove(width: 1.6)
        kept.strokeColor = CGColor.token(look.palette.accent)
        for each: CAShapeLayer in [cut, kept] {
            each.path = line
            each.position = CGPoint(x: x, y: 0)
        }
        cutRail.addSublayer(cut)
        keptRail.addSublayer(kept)
        let marks: UIView = makeRuler(index)
        marks.frame.origin.x = x
        ruler.addSubview(marks)
        pieces[index] = Piece(ruler: marks, cut: cut, kept: kept)
    }

    private func remove(_ index: Int) {
        guard let piece: Piece = pieces.removeValue(forKey: index) else { return }
        piece.ruler.removeFromSuperview()
        piece.cut.removeFromSuperlayer()
        piece.kept.removeFromSuperlayer()
    }

    private func makeRuler(_ index: Int) -> UIView {
        let view: UIView = UIView(frame: .zero)
        let path: CGMutablePath = CGMutablePath()
        for tick: TrimTick in TrimStrip.ticks(inPiece: index, fileMs: look.fileMs) {
            path.move(to: CGPoint(x: tick.x, y: 8))
            path.addLine(to: CGPoint(x: tick.x, y: tick.isLabelled ? 15 : 12))
            guard tick.isLabelled else { continue }
            let label: UILabel = UILabel()
            label.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = UIColor(look.palette.textSecondary)
            label.text = TrimStrip.minute(second: tick.second)
            label.sizeToFit()
            label.center = CGPoint(x: tick.x, y: 23)
            view.addSubview(label)
        }
        let marks: CAShapeLayer = CAShapeLayer()
        marks.path = path
        marks.lineWidth = 1
        marks.lineCap = .round
        marks.strokeColor = CGColor.token(look.palette.textSecondary, alpha: 0.6)
        view.layer.addSublayer(marks)
        return view
    }

    override func dotPlace(ms: Int) -> CGPoint? {
        return CGPoint(x: scale.x(ms: ms), y: Double(TrimCloseView.middle))
    }

    override func fingerDown(at x: CGFloat) {
        hold = (side: look.side, x: x, ms: look.place(of: look.side))
        model.grab(look.side, on: .close)
    }

    /// The wave goes with the finger: to the right, an earlier instant comes under the needle.
    override func fingerMoved(to x: CGFloat) {
        // A second finger chose the other cut: this one has nothing under it any more.
        guard let hold, hold.side == model.side else {
            self.hold = nil
            return
        }
        let seconds: Double = Double(x - hold.x) / TrimStrip.closePointsPerSecond
        model.move(hold.side, to: hold.ms - Int((seconds * 1_000).rounded()))
    }
}
